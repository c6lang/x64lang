/* SPDX-License-Identifier: MIT */
/* tests/fixtures/lockskip_synth.c — the LOCK-prefix skip inside a body that no
 * symbol bounds, i.e. the shape chromium reaches at libc.so.6+0x978cc:
 *
 *     978cc:  74 01              je     978cf
 *     978ce:  f0 48 0f b1 3e     lock cmpxchg %rdi,(%rsi)
 *             ^ 978cf decodes as 48 0f b1 3e = cmpxchg %rdi,(%rsi)
 *
 * The sibling tests/fixtures/lockskip.c covers the same byte pattern inside a
 * *sized STT_FUNC* symbol: there lf_entry_inside vets the mid-entry against the
 * symbol end. This fixture is the other half, and it is the one chromium hits:
 * the containing body has no STT_FUNC symbol at all (the label below is a plain
 * local NOTYPE, so no size and no type), so discovery synthesises the entry
 * from the bytes and bounds it by the section end. The mid-instruction target
 * therefore has to be accepted by the *bound walk itself* (lf_bound_linear),
 * not by the symbol-entry rule.
 *
 * Both successors are real and both must survive the lift:
 *   - taken (goto 1): enters the byte right after the 0xf0, so the hardware
 *     executes the *unlocked* `cmpxchg` -- 4 bytes, not 5;
 *   - fall-through: executes the locked `lock cmpxchg` the containing body's
 *     linear decode walks as one instruction.
 * The two decodings converge on the byte after the 5-byte locked form (the
 * LOCK prefix changes neither the operand nor the encoding length), which is
 * exactly why the idiom is legal: the taken path skips only the atomicity.
 *
 * The shared counter makes double execution impossible to hide: the tail runs
 * once per call, so two calls leave it at 2 whether the taken edge entered the
 * prefix-skipped entry or not. The returned memory word proves the cmpxchg
 * really ran on both paths.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    /* A plain label: no .globl, no .type, no .size, so this body is exactly
     * the symbol-less shape a stripped libc gives the lifter. */
    "lockskip_synth_entry:\n"
    "  test %edi, %edi\n"
    "  je 1f\n"
    "  .byte 0xf0\n"                 /* the LOCK prefix the je jumps over */
    "1:\n"
    "  cmpxchg %rdi, (%rsi)\n"       /* 48 0f b1 3e from 1:, f0 48 0f b1 3e above */
    "  mov (%rsi), %rax\n"
    "  incl lockskip_synth_calls(%rip)\n"
    "  ret\n"
);

/* .bss, externally visible: neither the assembler reference nor the C reads can
 * be optimised away. */
int lockskip_synth_calls = 0;

extern long lockskip_synth_entry(int take, long *slot, long want);

/* One call: rdi = the new value, rsi = the slot, rax = the expected value. The
 * cmpxchg stores rdi when the slot already holds rax, so a matching `want`
 * always writes and the returned word is the value that was written. */
static long call(int take, long *slot, long want, long value)
{
    long out;
    __asm__ volatile("movq %[want], %%rax\n\t"
                     "call lockskip_synth_entry\n\t"
                     : "=a"(out)
                     : "D"(value), "S"(slot), [want] "r"(want)
                     : "rcx", "rdx", "r8", "r9", "r10", "r11", "memory");
    return out;
}

static void emit(const char *tag, long v)
{
    long rc;
    char buf[64];
    int n = 0;
    while (*tag != 0)
        buf[n++] = *tag++;
    buf[n++] = '=';
    if (v < 0) {
        buf[n++] = '-';
        v = -v;
    }
    char digits[24];
    int d = 0;
    do {
        digits[d++] = (char)('0' + (int)(v % 10));
        v /= 10;
    } while (v != 0);
    while (d > 0)
        buf[n++] = digits[--d];
    buf[n++] = '\n';
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(1L), "D"(1L), "S"(buf), "d"((long)n)
                     : "rcx", "r11", "memory");
}

void _start(void)
{
    long rc;
    long slot = 0x1111;
    /* take=1: the je is not taken, the locked form runs. */
    long a = call(1, &slot, 0x1111, 0x2222);
    emit("locked", a);
    /* take=0: the je is taken, the prefix-skipped entry runs (unlocked form). */
    long b = call(0, &slot, 0x2222, 0x3333);
    emit("unlocked", b);
    emit("slot", slot);
    emit("calls", (long)lockskip_synth_calls);
    int ok = a == 0x2222 && b == 0x3333 && slot == 0x3333
             && lockskip_synth_calls == 2;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
