/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/smc_trap.c — a one-byte write into the program's own
 * executable text.
 *
 * The store is written with inline asm so -O1 cannot remove it. Natively the
 * write faults on the read-only text page, so the native process dies with
 * SIGSEGV (shell status 139); it never reaches exit_now(0). tests/expected/
 * m2/smc_trap.exit records exactly that native outcome (139).
 *
 * The lifted run must NOT replay that native signal: docs/m2-design.md 9.2
 * requires the M2 runtime store check to print
 *
 *   x64lang: self-modifying code at 0x...: write to 0x... width 1
 *
 * and exit 132. There is deliberately no native .err file: the kernel's
 * "Segmentation fault" line is the shell's, not this program's stdout/stderr,
 * and the diagnostic above is the M2 runtime's, not a native reference.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' -L<dir> \
 *       tests/fixtures/m2/smc_trap.c -o smc_trap
 */
#define SYS_exit 60

static __attribute__((noreturn)) void exit_now(long code)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

void _start(void)
{
    volatile unsigned char *p = (volatile unsigned char *)(unsigned long)_start;

    /* movb $0xc3, (%0): overwrite our own first byte with RET. */
    __asm__ volatile ("movb $0xc3, (%0)"
                      :
                      : "r"(p)
                      : "memory");
    exit_now(0);
}
