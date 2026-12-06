/* SPDX-License-Identifier: MIT */
/* tests/fixtures/fini_zero.c — a crt-shaped zero-sized _fini entry.
 *
 * glibc/crti emit `_init` in `.init` and `_fini` in `.fini` with st_size 0.
 * They are real entries (the `call_fini` tail jump targets `_fini` in every
 * static glibc binary), so the lifter has to seed them even though the symbol
 * says "zero bytes". The narrowing rule (docs/semantics.md 1 and 12.3) only
 * accepts a zero-sized STT_FUNC whose section is exactly `.init` or `.fini`,
 * and it decodes the entry to the first ret to record the exact end.
 *
 * The fixture makes that shape with -nostdlib: the asm puts a three-instruction
 * `_fini` in its own executable section, keeps `.size _fini, 0`, and _start
 * calls it before exiting, so a native and a lifted run must both exit 0.
 *
 * The ambiguous sibling tests/fixtures/fini_bad.c is the same shape with no
 * ret/hlt: that one must stay a hard error.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
__asm__(
    ".section .fini,\"ax\",@progbits\n"
    ".globl _fini\n"
    ".type _fini,@function\n"
    "_fini:\n"
    "  sub $8, %rsp\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size _fini, 0\n"
    ".previous\n"
);

extern void _fini(void);

static long xsys(long nr, long a, long b, long c)
{
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

void _start(void)
{
    _fini();
    xsys(60, 0, 0, 0);
    for (;;)
        ;
}
