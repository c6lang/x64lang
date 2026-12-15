/* tlsrepro: a glibc dynamic PIE that reads a non-zero-initialised __thread
 * variable through both TLS seeds the direct backend's .tdata copy must
 * provide, and exits 107 only when all three facts hold:
 *
 *  - c1: __errno_location() is a writable IE-TLS slot (glibc's errno),
 *  - c2: strerror_r(2, ...) produces text, which reaches the locale pointer
 *        _nl_find_msg dereferences at %fs + a TPOFF slot; that pointer lives in
 *        libc.so.6's .tdata and is NULL whenever the block was not copied -- the
 *        pre-fix backend dies right there with "bad guest address 0xa8",
 *  - c3: get_dtv() returns the __thread initializer 0x5678 from an
 *        initial-exec DSO (tlsdso.c), a dynamic TPOFF64 the backend resolves.
 *
 * The custom _start (built -nostartfiles) keeps the leg off __libc_start_main,
 * whose _rtld_global read is a separate, later wall; it lets this leg test the
 * .tdata copy alone. Native exit is also 107, so the same number is both the
 * oracle and the assertion. */
#include <errno.h>
#include <string.h>

extern int get_dtv(void);

static long sys_exit(long code)
{
    long r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(231L), "D"(code)
                     : "rcx", "r11", "memory");
    return r;
}

void _start(void)
{
    char buf[128];
    int *ep = __errno_location();
    *ep = 5;
    int c1 = (*ep == 5);
    strerror_r(2, buf, sizeof buf);
    int c2 = (buf[0] != 0);
    int c3 = (get_dtv() == 0x5678);
    sys_exit(100 + ((c1 ? 1 : 0) | (c2 ? 2 : 0) | (c3 ? 4 : 0)));
    __builtin_unreachable();
}