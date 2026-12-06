/* SPDX-License-Identifier: MIT */
/* tests/fixtures/lockskip_bad.c — a conditional branch into the displacement of
 * a LOCK-prefixed instruction, i.e. inside the very instruction the
 * prefix-skipped rule looks at, but not at the byte after its prefix run.
 *
 * `lockskip_bad_entry` takes `je` to the first byte of the `disp32` of
 * `lock incl 0(%rip)` (the 0xf0, 0xff and 0x05 bytes come first). The containing
 * symbol's linear decode walks the whole 7-byte instruction, so that address is
 * not an instruction boundary; more importantly the skipped bytes are not a run
 * of legacy prefixes, so the prefix-skipped entry rule must NOT accept it. It
 * must stay a hard error naming the exact address and the bytes there, and it
 * must never seed a function from the middle of the displacement.
 *
 * The rule is about the prefix run, not about "inside a LOCK instruction":
 * accepting any offset inside the 7 bytes would lift a stream the hardware
 * never executes.
 *
 * Never executed: the fixture exists to be refused.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl lockskip_bad_entry\n"
    ".type lockskip_bad_entry,@function\n"
    "lockskip_bad_entry:\n"
    "  test %edi, %edi\n"
    "  je 1f\n"
    "  .byte 0xf0, 0xff, 0x05\n"     /* LOCK + incl + ModRM 05 (RIP+disp32) */
    "1:\n"                            /* -> inside the disp32, not after a prefix */
    "  .long 0\n"
    "  mov $1, %eax\n"
    "  ret\n"
    ".size lockskip_bad_entry, . - lockskip_bad_entry\n"
);

extern void lockskip_bad_entry(int take);

void _start(void)
{
    lockskip_bad_entry(1);
    for (;;)
        ;
}
