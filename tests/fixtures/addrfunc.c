/* SPDX-License-Identifier: MIT */
/* addrfunc: a reachable ordinary function takes a callback's address with a
 * RIP-relative LEA and hands it to a pthread_once-like helper.
 *
 * This is the shape the general address-taken discovery pass exists for. The
 * callback has no direct call anywhere: `app_main` materialises its address
 * with `lea addrfunc_cb(%rip), %rdi` and `run_once` calls it through the
 * stored pointer after a once check. `_start` only calls `app_main` directly,
 * so the old entry-only startup scan cannot see the LEA; if the general pass
 * is missing, the indirect call has no dispatcher case and traps reason 4 at
 * addrfunc_cb instead of printing "A".
 *
 * With -DADDRFUNC_DATA the same function also takes the address of a data
 * object placed in .text (`lea addrfunc_data(%rip), %rdi`). It is an exact
 * STT_OBJECT start inside an executable section, not a function, and must
 * never become a dispatcher row or a lifted body.
 *
 * With -DADDRFUNC_AVX the callback starts with a VEX-encoded pair. The
 * function enters the reachable set only through the materialised address, so
 * the reachable lift must record it skipped (not abort the whole lift) and a
 * call through the pointer must trap reason 4 at its address: the skip is not
 * a silent no-op. -DADDRFUNC_AVX_DIRECT additionally emits a direct call to
 * the callback; a direct call target is a hard edge, so the same bytes must
 * abort the lift instead of being skipped.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 *        -fno-stack-protector -fcf-protection=none -fPIE ...
 *        [-DADDRFUNC_DATA | -DADDRFUNC_AVX]
 */
#define SYS_write 1
#define SYS_exit 60

static long xsys(long nr, long a, long b, long c)
{
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

typedef void (*fn_t)(void);

static fn_t once_fn;
static int once_done;

/* A stand-in for pthread_once without libc: the first caller stores the
 * callback and invokes it through the pointer, every later caller only sees
 * the done flag. */
__attribute__((noinline)) static void run_once(fn_t fn)
{
    if (!once_done) {
        once_fn = fn;
        once_done = 1;
        once_fn();
    }
}

__attribute__((noinline)) static void addrfunc_cb(void)
{
#ifdef ADDRFUNC_AVX
    /* Explicit .byte so the fixture's bytes do not depend on assembler flags.
     * vpermilps $1,%xmm1,%xmm0: a VEX form in the 0f 3a map, outside the
     * subset this lifter implements. */
    __asm__ volatile (
        ".byte 0xc4, 0xe3, 0x79, 0x04, 0xc1, 0x01\n"
        ::: "xmm0", "xmm1");
#endif
    xsys(SYS_write, 1, (long)"A", 1);
}

#ifdef ADDRFUNC_DATA
/* Deliberately in .text: a data symbol in an executable section is the
 * hardest negative case for a rule that only looks at section flags. */
__attribute__((used, section(".text"))) static const char addrfunc_data[] = "D";

__attribute__((noinline)) static int first_byte(const char *p)
{
    return p[0];
}
#endif

__attribute__((used)) static void app_main(void)
{
    run_once(addrfunc_cb);
#ifdef ADDRFUNC_AVX_DIRECT
    /* Also a direct call target: this must override the candidate mark from
     * the materialised address above and make the VEX bytes a hard error. */
    addrfunc_cb();
#endif
#ifdef ADDRFUNC_DATA
    if (first_byte(addrfunc_data) != 'D')
        xsys(SYS_exit, 1, 0, 0);
#endif
    xsys(SYS_exit, 0, 0, 0);
}

__asm__(
    ".text\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  call app_main\n"
    "  xor %edi, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    ".size _start, .-_start\n"
);
