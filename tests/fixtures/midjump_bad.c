/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midjump_bad.c — a direct jump to a byte that is inside a sized
 * function but not on an instruction boundary.
 *
 * `midjump_bad_entry` jumps to `midjump_bad_target+2`, i.e. into the immediate
 * of the 5-byte `mov $0x11223344,%eax`. The containing symbol's own linear
 * decode walks that `mov` as one 5-byte instruction, so +2 is not the start of
 * any instruction even though the bytes there happen to decode into something.
 * The mid-entry rule must reject it with a hard error that names the exact
 * target address and the bytes at it; it must never silently seed a function
 * from a middle-of-an-instruction address.
 *
 * Never executed: the fixture exists to be refused.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midjump_bad_entry\n"
    ".type midjump_bad_entry,@function\n"
    "midjump_bad_entry:\n"
    "  jmp midjump_bad_target+2\n"
    ".size midjump_bad_entry, . - midjump_bad_entry\n"
    ".globl midjump_bad_target\n"
    ".type midjump_bad_target,@function\n"
    "midjump_bad_target:\n"
    "  mov $0x11223344, %eax\n"
    "  ret\n"
    ".size midjump_bad_target, . - midjump_bad_target\n"
);

extern void midjump_bad_entry(void);

void _start(void)
{
    midjump_bad_entry();
    for (;;)
        ;
}
