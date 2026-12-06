/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jmpind_bad.c — an indirect jump through a null function
 * pointer.
 *
 * `jmp *%rax` with rax = 0 is the "no such target" case of the indirect-jump
 * dispatch: the address matches no block of any lifted function, so the module
 * must stop at the reason-4 trap naming that address (0), exactly as the IR
 * chain's dispatcher does. The native run dies with SIGSEGV because nothing is
 * mapped at 0, which is the reference status (139) the trap leg records; there
 * is no native stdout to compare.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl jmpind_bad\n"
    ".type jmpind_bad,@function\n"
    "jmpind_bad:\n"
    "  xor %eax,%eax\n"
    "  jmp *%rax\n"
    "  ud2\n"
    ".size jmpind_bad, . - jmpind_bad\n"
);

extern void jmpind_bad(void);

void _start(void)
{
    long rc;
    jmpind_bad();
    __asm__ volatile ("syscall"
                      :
                      : "a"(60L), "D"(1L)
                      : "rcx", "r11", "memory");
    (void)rc;
    for (;;)
        ;
}