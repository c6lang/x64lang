/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midjcc_bad.c — a conditional branch to a byte that is inside
 * a sized function but not on an instruction boundary.
 *
 * `midjcc_bad_entry` takes `je midjcc_bad_target+2`, i.e. into the immediate of
 * the 5-byte `mov $0x11223344,%eax`. The containing symbol's own linear decode
 * walks that `mov` as one instruction, so +2 is not the start of any
 * instruction even though the bytes there happen to decode into something.
 * The mid-entry rule must reject it with a hard error that names the exact
 * target address and the bytes at it; it must never silently seed a function
 * from a middle-of-an-instruction address, and the conditional branch must not
 * be turned into an unconditional jump to make the target go away.
 *
 * Never executed: the fixture exists to be refused.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midjcc_bad_entry\n"
    ".type midjcc_bad_entry,@function\n"
    "midjcc_bad_entry:\n"
    "  test %edi, %edi\n"
    "  je midjcc_bad_target+2\n"
    "  ret\n"
    ".size midjcc_bad_entry, . - midjcc_bad_entry\n"
    ".type midjcc_bad_target,@function\n"
    "midjcc_bad_target:\n"
    "  mov $0x11223344, %eax\n"
    "  ret\n"
    ".size midjcc_bad_target, . - midjcc_bad_target\n"
);

extern void midjcc_bad_entry(int take);

void _start(void)
{
    midjcc_bad_entry(1);
    for (;;)
        ;
}
