/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midind_bad.c — an indirect jump that targets two bytes into a
 * five-byte instruction. The target is inside a lifted function but is not an
 * instruction boundary, so it can never be a block label: the dispatcher must
 * not invent a case for it, and execution must stop at the reason-4 trap with
 * the exact guest address instead of running from a guessed offset.
 *
 * `midind_bad_label` names the first byte of `mov $0x11223344,%eax`; the jump
 * goes to label+2, i.e. into the immediate bytes 33 22 11. The lift itself
 * succeeds (the value is only known at run time), but the lifted run exits 132
 * with `guest trap at 0x<label+2> reason 4`. There is no native reference: the
 * native binary would really jump into the middle of an instruction, which is
 * the unsupported control-flow target this test is about.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midind_bad\n"
    ".type midind_bad,@function\n"
    "midind_bad:\n"
    "  lea midind_bad_label(%rip), %rax\n"
    "  add $2, %rax\n"
    "  jmp *%rax\n"
    "  ud2\n"
    ".globl midind_bad_label\n"
    ".type midind_bad_label,@notype\n"
    "midind_bad_label:\n"
    "  mov $0x11223344, %eax\n"
    "  ret\n"
    ".size midind_bad, . - midind_bad\n"
);

extern void midind_bad(void);

void _start(void)
{
    long rc;
    midind_bad();
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"(1L)
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
