/* SPDX-License-Identifier: MIT */
/* tests/fixtures/lockskip.c — a `jcc` that lands just past a LOCK prefix, the
 * shape uya-agent reaches at 0x8b6602 (`74 01` = je +1 over the 0xf0 of
 * `lock incl 0x40b9f5(%rip)`, inside _dl_mcount).
 *
 * The branch has two real successors and both must survive the lift:
 *   - taken (goto 1): enters the byte right after the 0xf0, so the hardware
 *     executes the *unlocked* `incl` -- 6 bytes, not 7;
 *   - fall-through: executes the locked `lock incl` the containing symbol's
 *     linear decode walks as one instruction.
 * The target is therefore not an instruction boundary of the symbol's own
 * decode, but it is a real instruction start: the skipped byte is a legacy
 * prefix and the bytes from the target decode on their own to the symbol end.
 * The lifter must seed it as a separate entry (never rewrite the branch, never
 * run the prefix), and the emitted IR must keep `lock incl` as the only atomic
 * RMW: the taken path has no lock.
 *
 * The counter makes both paths observable: the taken call returns 1, the
 * fall-through call returns 2, and the shared counter ends at 2, so the exit
 * status 42 proves every call reached the right block.
 *
 * The invalid sibling tests/fixtures/lockskip_bad.c takes the same `je` into
 * the disp32 of the locked instruction; that has no prefix run and is not an
 * instruction start, so it must stay a hard error with the exact bytes.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl lockskip_entry\n"
    ".type lockskip_entry,@function\n"
    "lockskip_entry:\n"
    "  test %edi, %edi\n"
    "  je 1f\n"
    "  .byte 0xf0\n"                 /* the LOCK prefix the je jumps over */
    "1:\n"
    "  incl lockskip_counter(%rip)\n"
    "  mov lockskip_counter(%rip), %eax\n"
    "  ret\n"
    ".size lockskip_entry, . - lockskip_entry\n"
);

/* Zero-initialised and externally visible, so it lives in .bss and neither the
 * assembler reference nor the C reads can be optimised away. */
int lockskip_counter = 0;

extern int lockskip_entry(int take);

void _start(void)
{
    long rc;
    int a = lockskip_entry(0);   /* taken: the unlocked incl, returns 1 */
    int b = lockskip_entry(1);   /* fall-through: the locked incl, returns 2 */
    int ok = a == 1 && b == 2 && lockskip_counter == 2;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
