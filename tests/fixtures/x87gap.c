/* SPDX-License-Identifier: MIT */
/* x87gap.c — the x87 forms the model refuses, under --lift-all.
 *
 * The x87 model is deliberately arithmetic-free: it carries the register moves,
 * the compares, fldt/fstpt, the environment and control words, fxam and
 * fxsave/fxrstor. The arithmetic forms a survey must step over are decoded and
 * named but lower to a deterministic reason-3 trap (docs/semantics.md 2.12);
 * what this fixture exercises is the other half, the forms still refused by
 * name (`flds`/`fstps` m32, the m16int arithmetic, the BCD and environment
 * forms). Those refusals are exact — the decoder names the form — so a
 * whole-image survey does not have to give up on such a function: --lift-all
 * records it skipped with the feature name "x87 FP (unmodelled)", leaves it out
 * of the lifted module, and a call into it becomes the dispatcher's reason-4
 * trap. No instruction is invented and a skipped function never runs.
 *
 * Three builds pin the three halves of that rule:
 *
 *   x87gap        gap_unmodelled exists but is never called. The lift must
 *                 report it exactly once (skip row + "; skipped" line), and the
 *                 lifted program must print byte-for-byte what the native
 *                 program prints, with the same exit status.
 *   x87gap_call   (-DX87GAP_CALL) calls it. The native run executes the real
 *                 FPU and prints 7; the lifted run must trap reason 4 at the
 *                 skipped address instead of running a guessed body.
 *   x87gap_entry  (-DX87GAP_ENTRY) puts the same bytes in `_start` itself. The
 *                 entry function is never skipped, so the lift must stay a
 *                 hard error carrying the decoder's own diagnostic and must
 *                 print no skip row.
 *
 * gap_unmodelled is `used` so the compiler keeps it in a build that never
 * calls it: the symbol is the point of the fixture.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[128];
static unsigned int olen = 0;

/* Two floats the unmodelled body loads and stores. They are never printed: the
 * point is which bytes the guest decodes, not the values. */
static float gvals[2] = {1.5f, -2.25f};

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void oputc(unsigned int c)
{
    obuf[olen] = (char)c;
    olen = olen + 1;
}

static void ostr(const char *s)
{
    while (*s != 0) {
        oputc((unsigned int)*s);
        s = s + 1;
    }
}

static void odec(int v)
{
    if (v >= 10)
        odec(v / 10);
    oputc((unsigned int)('0' + v % 10));
}

/* d9 /0 and d9 /3: `flds` and `fstps`, the m32 load and store-with-conversion.
 * They are the first instruction in this function that does not decode, so the
 * whole function is exactly one skip row. The leading `lea` decodes: the row
 * must point at the x87 opcode, not at the function start. */
__attribute__((noinline, used)) static int gap_unmodelled(void)
{
    __asm__ volatile (
        "lea %[buf], %%rax\n\t"    /* modelled: rip-relative address materialisation */
        ".byte 0xd9, 0x00\n\t"     /* flds (%rax)  -- unmodelled m32 load */
        ".byte 0xd9, 0x18\n\t"     /* fstps (%rax) -- unmodelled m32 store */
        : : [buf] "m"(gvals) : "rax", "memory");
    return 7;
}

/* f2 0f 5d c1 = minsd %xmm1,%xmm0. The SSE scalar/packed FP arithmetic family
 * is refused through the decoder's mandatory-prefix gate, so this function's
 * row exercises the *prefix* half of the classifier: only a 0x66/0xf2/0xf3
 * byte in front of the 0f map may be classified, and the row must point at the
 * 0f 5d opcode. */
__attribute__((noinline, used)) static double gap_fpmin(double a, double b)
{
    double r = 0.0;
    __asm__ volatile (
        "movsd %[a], %%xmm0\n\t"
        "movsd %[b], %%xmm1\n\t"
        ".byte 0xf2, 0x0f, 0x5d, 0xc1\n\t"    /* minsd %xmm1,%xmm0 */
        "movsd %%xmm0, %[r]\n\t"
        : [r] "=m"(r) : [a] "m"(a), [b] "m"(b)
        : "xmm0", "xmm1", "memory");
    return r;
}

#ifndef X87GAP_CALL
#define X87GAP_CALL 0
#endif
#ifndef X87GAP_CALL_FP
#define X87GAP_CALL_FP 0
#endif
#ifndef X87GAP_ENTRY
#define X87GAP_ENTRY 0
#endif

int _start(void)
{
    int total = 41;
#if X87GAP_ENTRY
    /* The same bytes, in the entry function: never a skip. The lift must fail
     * with the decoder's diagnostic for the m32 form. */
    __asm__ volatile (
        "lea %[buf], %%rax\n\t"
        ".byte 0xd9, 0x00\n\t"
        : : [buf] "m"(gvals) : "rax", "memory");
#endif
#if X87GAP_CALL
    total = gap_unmodelled();
#endif
#if X87GAP_CALL_FP
    total = 3 + (int)gap_fpmin(1.5, 2.25);
#endif
    ostr("x87gap:");
    odec(total);
    oputc('\n');
    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}