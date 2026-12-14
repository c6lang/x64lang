/* SPDX-License-Identifier: MIT */
/* tests/fixtures/lockskip_jmp_bad.c — the sibling of lockskip_synth.c with the
 * one difference the prefix-skipped rule does not allow: the branch into the
 * byte after the LOCK prefix is an unconditional `jmp`, not a `jcc`.
 *
 * The bytes are the same shape (`f0 48 0f b1 3e`, target at the 0x48), and the
 * target is still a real instruction start, but the policy is deliberately
 * narrow: only a conditional branch has two successors whose second decoding
 * the compiler's own layout proves (chromium's libc.so.6 `je` and uya-agent's
 * `je` are both jcc), and lf_entry_inside applies exactly the same rule inside a
 * sized symbol. An unconditional jump into the middle of an instruction stays
 * the hard "direct branch target is not an instruction boundary" error.
 *
 * Never executed: the fixture exists to be refused.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    "lockskip_jmp_bad_entry:\n"
    "  test %edi, %edi\n"
    "  jmp 1f\n"                    /* unconditional: the rule must not apply */
    "  .byte 0xf0\n"
    "1:\n"
    "  cmpxchg %rdi, (%rsi)\n"
    "  mov (%rsi), %rax\n"
    "  ret\n"
);

extern long lockskip_jmp_bad_entry(int take, long *slot, long want);

void _start(void)
{
    long rc;
    long slot = 1;
    (void)lockskip_jmp_bad_entry(1, &slot, 1);
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"(0L)
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
