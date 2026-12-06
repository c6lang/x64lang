/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jumptable_bad.c — a relative-32 jump table whose only entries
 * name two bytes into the instruction they point at (the immediate byte of
 * `mov $0x11223344,%eax`), the negative of tests/fixtures/jumptable.c.
 *
 * The base is a real RIP-relative LEA and the entries pass every *static* test
 * the pass can apply -- they point inside a sized function of an executable
 * section -- so the lift must accept the shape and succeed. But the target is
 * not an instruction boundary of the containing function's decode, so it can
 * never become a block leader: the dispatcher must not invent a case for it,
 * and the lifted run must stop at the reason-4 trap naming the exact guest
 * address instead of executing from a guessed offset. This is the reason-4
 * answer midind_bad pins for an absolute target, in the relative-table spelling.
 *
 * There is no native reference: the native binary would really jump into the
 * middle of an instruction.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl jt_bad\n"
    ".type jt_bad,@function\n"
    "jt_bad:\n"
    "  lea jt_bad_table(%rip), %r10\n"
    "  movslq (%r10,%rdi,4), %rax\n"
    "  add %r10, %rax\n"
    "  jmp *%rax\n"
    "  nop\n"
    ".globl jt_bad_label\n"
    ".type jt_bad_label,@notype\n"
    "jt_bad_label:\n"
    "  mov $0x11223344, %eax\n"
    "  ret\n"
    ".size jt_bad, . - jt_bad\n"

    ".section .rodata\n"
    ".align 4\n"
    "jt_bad_table:\n"
    "  .long jt_bad_label + 2 - jt_bad_table\n"
    "  .long jt_bad_label + 2 - jt_bad_table\n"
    ".text\n"
);

extern long jt_bad(long);

void _start(void)
{
    long rc;
    (void)jt_bad(0);
    __asm__ volatile("syscall" : "=a"(rc) : "a"(60L), "D"(1L)
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
