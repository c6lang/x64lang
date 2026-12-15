/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jumptable_big.c — the relative-32 jump table from
 * tests/fixtures/jumptable.c inside a .rodata section that crosses the old
 * whole-section scan ceiling (LF_MAX_DATA_SCAN = 16 MiB, now the windowed
 * LF_DATA_SCAN_WINDOW scan).
 *
 * The table sits at the start of .rodata and JT_PAD_BYTES of padding follows
 * it, so -DJT_PAD_BYTES=16777199 / 16777200 / 17825776 give .rodata sizes
 * 0xffffff (16 MiB - 1), 0x1000000 (16 MiB) and 0x1100000 (17 MiB). The last
 * is the shape Chromium's .rodata has (0x1094908): the old scanner skipped
 * the entire section, the table labels never became dispatcher blocks, and
 * the indirect jump trapped reason 4 at jt_low. The windowed scanner seeds
 * both labels at every size.
 *
 * Both labels live inside one sized function so the direct backend can run
 * all four transfers; _start exits with 11 + 31 + 11 + 31 = 84.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none
 *        -DJT_PAD_BYTES=... ...
 */
#ifndef JT_PAD_BYTES
#define JT_PAD_BYTES 17825776
#endif
#define JT_STR_(x) #x
#define JT_STR(x) JT_STR_(x)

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
    ".globl jt_high\n"
    ".type jt_high,@notype\n"
    "jt_high:\n"
    "  mov $31, %eax\n"
    "  jmp .Ljt_done\n"
    ".Ljt_done:\n"
    "  ret\n"
    ".size jt_switch, . - jt_switch\n"

    ".section .rodata\n"
    ".align 4\n"
    "jt_table:\n"
    "  .long jt_low - jt_table\n"
    "  .long jt_high - jt_table\n"
    "  .long jt_low - jt_table\n"
    "  .long jt_high - jt_table\n"
    ".space " JT_STR(JT_PAD_BYTES) ", 0\n"
    ".text\n"
);

extern long jt_switch(long);

void _start(void)
{
    long sum = 0;
    sum += jt_switch(0);
    sum += jt_switch(1);
    sum += jt_switch(2);
    sum += jt_switch(3);
    __asm__ volatile("syscall" : : "a"(60L), "D"(sum) : "rcx", "r11", "memory");
    for (;;)
        ;
}
