/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midjcc.c — a conditional branch into the middle of another
 * sized function, the cross-function shape uya-agent exercises at
 * 0x8618b9 (`je __libc_message.cold`).
 *
 * `midjcc_entry` tests its argument and takes `je` straight to
 * `midjcc_target+6`: the second instruction of the target, after the 5-byte
 * `mov $0x7fffffff,%eax` prologue. That prologue must NOT run; the mid block
 * sets eax to 42 and returns. `midjcc_entry32` is the same shape with the
 * displacement forced past 127 bytes, so the assembler emits the `0f 84`
 * rel32 spelling the wide binary uses; its mid block is `midjcc_target32+205`
 * after 200 bytes of padding the branch skips.
 *
 * The conditional branch has two successors and both must survive the lift:
 * the taken edge becomes a call to the mid entry (the same call+ret tail shape
 * a jmp uses), the fall-through stays in `midjcc_entry` and returns 7 (9 for
 * the rel32 twin). The exit status proves it: 42 means every taken and
 * fall-through path ran the right block, never the skipped prologue.
 *
 * The invalid sibling tests/fixtures/midjcc_bad.c takes the same `je` two
 * bytes into the target's first instruction; that is not an instruction
 * boundary and must stay a hard error with the exact address and bytes.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midjcc_entry\n"
    ".type midjcc_entry,@function\n"
    "midjcc_entry:\n"
    "  test %edi, %edi\n"
    "  je 1f\n"
    "  mov $7, %eax\n"
    "  ret\n"
    ".size midjcc_entry, . - midjcc_entry\n"
    ".type midjcc_target,@function\n"
    "midjcc_target:\n"
    "  mov $0x7fffffff, %eax\n"
    "  nop\n"
    "1:\n"
    "  mov $42, %eax\n"
    "  ret\n"
    ".size midjcc_target, . - midjcc_target\n"
    ".globl midjcc_entry32\n"
    ".type midjcc_entry32,@function\n"
    "midjcc_entry32:\n"
    "  test %edi, %edi\n"
    "  je 2f\n"
    "  mov $9, %eax\n"
    "  ret\n"
    ".size midjcc_entry32, . - midjcc_entry32\n"
    ".type midjcc_target32,@function\n"
    "midjcc_target32:\n"
    "  mov $0x7ffffff0, %eax\n"
    "  .skip 200, 0x90\n"
    "2:\n"
    "  mov $43, %eax\n"
    "  ret\n"
    ".size midjcc_target32, . - midjcc_target32\n"
);

extern int midjcc_entry(int take);
extern int midjcc_entry32(int take);

void _start(void)
{
    long rc;
    int a = midjcc_entry(0);    /* taken: midjcc_target+6, 42 */
    int b = midjcc_entry(1);    /* fall-through: 7 */
    int c = midjcc_entry32(0);  /* taken: midjcc_target32+205, 43 */
    int d = midjcc_entry32(1);  /* fall-through: 9 */
    int ok = a == 42 && b == 7 && c == 43 && d == 9;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
