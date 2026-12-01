/* Minimal host runtime for lifted modules, native x86_64 Linux.
 *
 * The lifted IR never calls libc: it calls __x64_syscall(nr, a1..a6), which is
 * where the guest's `syscall` instruction lands.  M0 implements exactly the
 * syscalls the fixtures need; everything else is ENOSYS, not silence.
 *
 *   write(1, buf, n)   -> nr 1
 *   exit(code)         -> nr 60
 *
 * __x64_bad_addr is the trap the lifted address decoder calls when a guest
 * address is outside both the loaded image and the emulated stack.
 *
 * build (as part of tests/run.sh):
 *   clang -nostdlib -static -Wl,-e,_start tests/runtime/x64_runtime.c out.ll
 */
typedef unsigned long u64;

/* Implemented by the lifted module itself: guest address -> host pointer.
 * The width is the access length, so the module can reject an access that
 * only partially fits the window. Everything crossing the host boundary
 * (syscall buffers) goes through it. */
extern void *x64_addr(u64 guest, u64 width);

#define SYS_write 1
#define SYS_exit  60

static long raw_syscall(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static long raw_syscall6(long nr, long a1, long a2, long a3, long a4, long a5, long a6)
{
    register long r10 __asm__("r10") = a4;
    register long r8  __asm__("r8")  = a5;
    register long r9  __asm__("r9")  = a6;
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3), "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}

static void write_str(const char *s)
{
    long n = 0;
    while (s[n])
        n++;
    raw_syscall(SYS_write, 1, (long)s, n);
}

static void write_hex(u64 v)
{
    char buf[19];
    buf[0] = '0';
    buf[1] = 'x';
    for (int i = 0; i < 16; i++) {
        unsigned d = (unsigned)((v >> (60 - 4 * i)) & 0xf);
        buf[2 + i] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
    }
    buf[18] = '\n';
    raw_syscall(SYS_write, 1, (long)buf, 19);
}

void *memcpy(void *dst, const void *src, u64 n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    for (u64 i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

void *memset(void *dst, int c, u64 n)
{
    unsigned char *d = (unsigned char *)dst;
    for (u64 i = 0; i < n; i++)
        d[i] = (unsigned char)c;
    return dst;
}

void __x64_bad_addr(u64 addr, u64 width)
{
    (void)width;                          /* the width is part of the trap ABI */
    write_str("x64lift: bad guest address ");
    write_hex(addr);
    raw_syscall(SYS_exit, 134, 0, 0);
}

long __x64_syscall(long nr, long a1, long a2, long a3, long a4, long a5, long a6)
{
    switch (nr) {
    case SYS_write:
        return raw_syscall(SYS_write, a1, (long)x64_addr((u64)a2, (u64)a3), a3);
    case SYS_exit:
        raw_syscall(SYS_exit, a1, 0, 0);
        return 0;
    default:
        write_str("x64lift: unimplemented guest syscall\n");
        raw_syscall(SYS_exit, 133, 0, 0);
        return -38;                          /* -ENOSYS, never reached */
    }
    (void)a4; (void)a5; (void)a6;
}

/* Control left the lifted code: fell off the end of a lifted function, or a
 * guest address was outside the modelled image/stack. A trap, not silence. */
void __x64_trap(u64 where, u64 what)
{
    write_str("x64lift: guest control flow trap at ");
    write_hex(where);
    if (what == 1)
        write_str("x64lift: reason: fell off the end of a lifted function\n");
    raw_syscall(SYS_exit, 132, 0, 0);
}
