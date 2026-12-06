/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jumptable.c — a relative-32 jump table, the shape a PIE/DSO
 * compiler emits for a switch and the shape uya-agent's __strncmp_sse2 uses at
 * 0x88325a (table at 0xa12480):
 *
 *     lea    jt_table(%rip),%r10
 *     movslq (%r10,%rdi,4),%rax
 *     add    %r10,%rax
 *     jmp    *%rax
 *
 * The table holds *signed 32-bit offsets from its own base*, not absolute
 * addresses, so no relocation fills it and no 8-byte word in .rodata names a
 * case: the absolute-pointer scan sees nothing and nothing branches to the
 * labels. The case labels follow non-terminator instructions (`nop`, `mov`,
 * `add`), so no branch edge makes them block leaders either. Only
 * lf_seed_rel32_tables (src/x64/lift/discover.c6) puts them in the dispatcher;
 * without it the indirect jump traps reason 4 at the first case.
 *
 * jt_low sits inside jt_switch and is reached by indices 0, 1 and 3; jt_high
 * sits inside jt_tail and is reached by index 2 -- an indirect jump into a
 * *different* function's block, which glibc's shared string tails really do
 * (the sse2 table's high entries land inside __strncmp_sse42). _start adds
 * every result to the exit code, so 11 + 11 + 31 + 11 + 31 = 95 proves all
 * five transfers ran the block the table named.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl jt_switch\n"
    ".type jt_switch,@function\n"
    "jt_switch:\n"
    "  lea jt_table(%rip), %r10\n"
    "  movslq (%r10,%rdi,4), %rax\n"
    "  add %r10, %rax\n"
    "  jmp *%rax\n"
    "  nop\n"
    ".globl jt_low\n"
    ".type jt_low,@notype\n"
    "jt_low:\n"
    "  mov $11, %eax\n"
    "  jmp .Ljt_done\n"
    ".Ljt_done:\n"
    "  ret\n"
    ".size jt_switch, . - jt_switch\n"

    ".globl jt_tail\n"
    ".type jt_tail,@function\n"
    "jt_tail:\n"
    "  mov $7, %eax\n"
    "  nop\n"
    ".globl jt_high\n"
    ".type jt_high,@notype\n"
    "jt_high:\n"
    "  mov $31, %eax\n"
    "  ret\n"
    ".size jt_tail, . - jt_tail\n"

    ".section .rodata\n"
    ".align 4\n"
    "jt_table:\n"
    "  .long jt_low - jt_table\n"
    "  .long jt_low - jt_table\n"
    "  .long jt_high - jt_table\n"
    "  .long jt_low - jt_table\n"
    ".text\n"
);

extern long jt_switch(long);
extern long jt_tail(void);

void _start(void)
{
    long sum = 0;
    sum += jt_switch(0);
    sum += jt_switch(1);
    sum += jt_switch(2);
    sum += jt_switch(3);
    sum += jt_tail();
    __asm__ volatile("syscall" : : "a"(60L), "D"(sum) : "rcx", "r11", "memory");
    for (;;)
        ;
}
