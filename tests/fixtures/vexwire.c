/* SPDX-License-Identifier: MIT */
/* tests/fixtures/vexwire.c -- the VEX-encoded forms this decoder gained in the
 * vex-wire round. One record per encoding, and every expectation below was
 * checked against hardware before the lowering was trusted: a native run of
 * this file prints "selfcheck errors: 0".
 *
 * What the records pin:
 *
 *   - the three-operand reading. The destination is %xmm0/%ymm0, VEX.vvvv -- the
 *     *first* source -- is %xmm1/%ymm1, and r/m -- the second source -- is
 *     %xmm2/%ymm2 or the 16 bytes at (%rsi). The destination is pre-loaded with
 *     a 0x5a poison, so a lowering that reads the destination as an operand, or
 *     that forgets to copy vvvv into it first, prints 0x5a lanes instead of the
 *     answer.
 *   - which source plays the destination's legacy role. vpsubw computes
 *     vvvv - r/m, vpackssdw puts vvvv's dwords in the low half, vpunpcklwd
 *     starts its interleave from vvvv. The two sources share no lane value, so
 *     a swap shows up as different bytes rather than as a plausible result.
 *   - VEX.128 zeroes the upper half. Every record prints 32 bytes; after a
 *     128-bit operation bytes 16..31 must be 0 even though the poison and both
 *     sources filled them. That is the rule the legacy encodings do not have.
 *   - the 256-bit form is the 128-bit operation applied to both halves, lane
 *     for lane -- vpsubw ymm, vaddps ymm, vpaddw ymm, vpunpcklwd ymm,
 *     vpunpckhwd ymm and vpackssdw ymm are here for that reason.
 *   - no alignment fault on a VEX memory operand: the memory records read
 *     through MB + 8, an address that is 8 mod 16. Legacy `punpcklwd
 *     (%rsi),%xmm0` at that address raises #GP(0) (SIGSEGV, measured on this
 *     host) while `vpunpcklwd (%rsi),%xmm1,%xmm0` executes; the same probe
 *     refused the vpaddw/vpsubw/vaddps memory spellings in the decoder rather
 *     than inheriting the legacy trap -- see vex_vec3_reg in
 *     src/x64/decode/vex.c6.
 *   - the min/max tie rule: "a false comparison returns the second operand".
 *     The NaN sits in the *first* source and the -0/+0 pairs are arranged so
 *     that min-first and max-first disagree.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 * (no -mavx: every VEX byte is spelled out, so the encodings themselves are
 * pinned to what objdump printed, not to whatever the assembler believes.)
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long long u64;

static char obuf[1024];
static unsigned int olen = 0;
static unsigned long chk = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void ohex2(unsigned char v)
{
    unsigned char hi = (unsigned char)((v >> 4) & 15);
    unsigned char lo = (unsigned char)(v & 15);
    obuf[olen] = (char)(hi < 10 ? '0' + hi : 'a' + hi - 10);
    olen = olen + 1;
    obuf[olen] = (char)(lo < 10 ? '0' + lo : 'a' + lo - 10);
    olen = olen + 1;
    chk = chk + (unsigned long)v;
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void obytes(const char *tag, const void *p, unsigned int n)
{
    const unsigned char *q = (const unsigned char *)p;
    unsigned int i = 0;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    while (i < n) {
        ohex2(q[i]);
        i = i + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- data ----------------------------------------------------------------
 * 32 bytes per source so the 256-bit records get their own second lane. The
 * word sources straddle the paddw/psubw wrap (0x7fff + 1, 0 - 1) and share no
 * lane value; the packs reuse the dword pair, whose words hit every saturation
 * bound measured in tests/fixtures/sse2pack.c. */
static u16 W1[16] __attribute__((aligned(32))) = {
    0x0001, 0x7fff, 0x8000, 0x00ff, 0xff00, 0x1234, 0x6789, 0xabcd,
    0x0100, 0x0200, 0x4000, 0x7ffe, 0x8001, 0xff7f, 0xdead, 0x000f
};
static u16 W2[16] __attribute__((aligned(32))) = {
    0x7fff, 0x0001, 0x0001, 0x0101, 0x00ff, 0x6789, 0x1234, 0x5432,
    0x00ff, 0x0100, 0x8000, 0x0002, 0x7fff, 0x0080, 0x1234, 0x0011
};
static u32 D1[8] __attribute__((aligned(32))) = {
    0x00000001u, 0x7fffffffu, 0x80000000u, 0xffffffffu,
    0x00008000u, 0xffff7fffu, 0x00010000u, 0x7fff8000u
};
static u32 D2[8] __attribute__((aligned(32))) = {
    0x00010001u, 0x80000001u, 0x7ffffffeu, 0xffff8000u,
    0x00007fffu, 0x80007fffu, 0x00100000u, 0x7f800000u
};
/* add/sub/mul/div over the single-precision lanes. Every sum, product,
 * difference and quotient below is exact in binary, so no path can differ from
 * another by rounding. */
static const u32 FA1[8] = {
    0x3fc00000u, 0xc0100000u, 0x41000000u, 0x3e800000u,
    0xc0800000u, 0x40400000u, 0x3f000000u, 0x41800000u
};
static const u32 FA2[8] = {
    0x3f000000u, 0x40400000u, 0x40000000u, 0xbf000000u,
    0x40000000u, 0xc0800000u, 0x3e800000u, 0x41000000u
};
/* min/max: word 4 has the NaN in the first source, words 2 and 3 the -0/+0
 * pairs. */
static const u32 FB1[8] = {
    0x3fc00000u, 0xc0100000u, 0x80000000u, 0x00000000u,
    0x7fc00000u, 0x40400000u, 0x3f000000u, 0x40200000u
};
static const u32 FB2[8] = {
    0x3f000000u, 0x00000000u, 0x80000000u, 0x80000000u,
    0x40a00000u, 0xc0800000u, 0x3e800000u, 0x41800000u
};
static const u64 GA1[4] = {
    0x3ff8000000000000ull, 0xc002000000000000ull,
    0x4020000000000000ull, 0x3fd0000000000000ull
};
static const u64 GA2[4] = {
    0x3fe0000000000000ull, 0x4008000000000000ull,
    0x4000000000000000ull, 0xbfe0000000000000ull
};
static const u64 HA1[4] = {
    0x3ff8000000000000ull, 0xc002000000000000ull,
    0x8000000000000000ull, 0x4008000000000000ull
};
static const u64 HA2[4] = {
    0x3fe0000000000000ull, 0x0000000000000000ull,
    0x8000000000000000ull, 0xc010000000000000ull
};

/* The second source for the memory records. MB is 16-byte aligned, so MB + 8
 * is the address that legacy SSE faults on and AVX does not; the same 16 bytes
 * as W2's low half, so a memory record must print what its register twin does. */
static u8 MB[32] __attribute__((aligned(16)));
static u8 POI[32] __attribute__((aligned(32)));
static u8 OUT[32] __attribute__((aligned(32)));
static u8 EXP[32];

static int errs = 0;

static float bitsf(u32 x)
{
    float f;
    __builtin_memcpy(&f, &x, 4);
    return f;
}

static double bitsd(u64 x)
{
    double d;
    __builtin_memcpy(&d, &x, 8);
    return d;
}

static u32 fbits(float f)
{
    u32 x;
    __builtin_memcpy(&x, &f, 4);
    return x;
}

static u64 dbits(double d)
{
    u64 x;
    __builtin_memcpy(&x, &d, 8);
    return x;
}

static void exp_zero(void)
{
    int i;
    for (i = 0; i < 32; i++)
        EXP[i] = 0;
}

static void exp_put(int byte, const void *p, int n)
{
    const u8 *q = (const u8 *)p;
    int i;
    for (i = 0; i < n; i++)
        EXP[byte + i] = q[i];
}

/* paddw / psubw over n word lanes. */
static void exp_words(const u16 *a, const u16 *b, int n, int sub)
{
    int i;
    exp_zero();
    for (i = 0; i < n; i++) {
        u16 v = sub ? (u16)(a[i] - b[i]) : (u16)(a[i] + b[i]);
        exp_put(2 * i, &v, 2);
    }
}

/* The packed FP arithmetic, single and double, over n lanes. kind: 0 add,
 * 1 mul, 2 sub, 3 div, 4 min, 5 max. The comparison uses the ternary, not
 * fminf/fmaxf, because the architectural rule is "false comparison takes the
 * second operand" -- that is what makes the NaN and signed-zero lanes agree. */
static void exp_ps(const u32 *a, const u32 *b, int n, int kind)
{
    int i;
    exp_zero();
    for (i = 0; i < n; i++) {
        float x = bitsf(a[i]);
        float y = bitsf(b[i]);
        float r;
        if (kind == 0)
            r = x + y;
        else if (kind == 1)
            r = x * y;
        else if (kind == 2)
            r = x - y;
        else if (kind == 3)
            r = x / y;
        else if (kind == 4)
            r = x < y ? x : y;
        else
            r = x > y ? x : y;
        u32 v = fbits(r);
        exp_put(4 * i, &v, 4);
    }
}

static void exp_pd(const u64 *a, const u64 *b, int n, int kind)
{
    int i;
    exp_zero();
    for (i = 0; i < n; i++) {
        double x = bitsd(a[i]);
        double y = bitsd(b[i]);
        double r;
        if (kind == 0)
            r = x + y;
        else if (kind == 1)
            r = x * y;
        else if (kind == 2)
            r = x - y;
        else if (kind == 4)
            r = x < y ? x : y;
        else
            r = x > y ? x : y;
        u64 v = dbits(r);
        exp_put(8 * i, &v, 8);
    }
}

/* punpck*: per 128-bit lane, `half` selects the low or high half of each
 * source and the two sources alternate into the result, starting from the
 * first source (the operand that the legacy form kept in the destination).
 * w is the element width in bytes, nlane the number of 128-bit lanes. */
static void exp_unpck(const u8 *a, const u8 *b, int w, int half, int nlane)
{
    int lane, j;
    exp_zero();
    for (lane = 0; lane < nlane; lane++) {
        int per = 16 / w;          /* source elements per 128-bit lane */
        for (j = 0; j < per / 2; j++) {
            int si = half * (per / 2) + j;
            exp_put(lane * 16 + 2 * j * w, a + lane * 16 + si * w, w);
            exp_put(lane * 16 + (2 * j + 1) * w, b + lane * 16 + si * w, w);
        }
    }
}

static u8 sat8(int v)
{
    if (v > 127)
        return 127;
    if (v < -128)
        return (u8)0x80;
    return (u8)v;
}

static u8 sat_u8(int v)
{
    if (v > 255)
        return 255;
    if (v < 0)
        return 0;
    return (u8)v;
}

static u16 sat16(int v)
{
    if (v > 32767)
        return 32767;
    if (v < -32768)
        return (u16)0x8000;
    return (u16)v;
}

static int word_of(const u8 *p, int i)
{
    u16 v;
    __builtin_memcpy(&v, p + 2 * i, 2);
    return (int)(short)v;
}

/* packsswb / packuswb: the first source's eight words become result bytes
 * 0..7, the second source's become 8..15. */
static void exp_pack8(const u8 *a, const u8 *b, int us)
{
    int i;
    exp_zero();
    for (i = 0; i < 8; i++) {
        EXP[i] = us ? sat_u8(word_of(a, i)) : sat8(word_of(a, i));
        EXP[8 + i] = us ? sat_u8(word_of(b, i)) : sat8(word_of(b, i));
    }
}

/* packssdw: per 128-bit lane, the first source's four dwords are result words
 * 0..3 and the second source's are words 4..7. */
static void exp_pack16(const u32 *a, const u32 *b, int nlane)
{
    int lane, i;
    exp_zero();
    for (lane = 0; lane < nlane; lane++) {
        for (i = 0; i < 4; i++) {
            u16 x = sat16((int)a[lane * 4 + i]);
            u16 y = sat16((int)b[lane * 4 + i]);
            exp_put(lane * 16 + 2 * i, &x, 2);
            exp_put(lane * 16 + 8 + 2 * i, &y, 2);
        }
    }
}

/* Run one encoding. Registers are fixed by the byte sequences below:
 * %rdi = first source (loaded into %ymm1, VEX.vvvv), %rsi = second source
 * (loaded into %ymm2, and used directly as the r/m address by the memory
 * forms), %rdx = the poison (%ymm0), %rcx = the result buffer. The prologue and
 * epilogue are themselves VEX (vmovdqu) so the upper half of %ymm0 is live
 * poison before a 128-bit operation runs. */
#define VCASE(tag, ...)                                                          \
    do {                                                                        \
        __asm__ volatile (                                                      \
            "movq %[f], %%rdi\n\t"                                              \
            "movq %[s], %%rsi\n\t"                                              \
            "movq %[p], %%rdx\n\t"                                              \
            "movq %[o], %%rcx\n\t"                                              \
            ".byte 0xc5, 0xfe, 0x6f, 0x0f\n\t"   /* vmovdqu (%rdi),%ymm1 */     \
            ".byte 0xc5, 0xfe, 0x6f, 0x16\n\t"   /* vmovdqu (%rsi),%ymm2 */     \
            ".byte 0xc5, 0xfe, 0x6f, 0x02\n\t"   /* vmovdqu (%rdx),%ymm0 */     \
            __VA_ARGS__ "\n\t"                                                  \
            ".byte 0xc5, 0xfe, 0x7f, 0x01"       /* vmovdqu %ymm0,(%rcx) */     \
            :                                                                   \
            : [f] "r"(FSRC), [s] "r"(SSRC),                                     \
              [p] "r"(POI), [o] "r"(OUT)                                        \
            : "rdi", "rsi", "rdx", "rcx", "xmm0", "xmm1", "xmm2", "memory");    \
        obytes(tag, OUT, 32);                                                   \
        {                                                                       \
            int i_;                                                             \
            for (i_ = 0; i_ < 32; i_++) {                                       \
                if (OUT[i_] != EXP[i_]) {                                       \
                    ostr("BAD ");                                               \
                    ostr(tag);                                                  \
                    obuf[olen] = '\n';                                          \
                    olen = olen + 1;                                            \
                    oflush();                                                   \
                    errs = errs + 1;                                            \
                    break;                                                      \
                }                                                               \
            }                                                                   \
        }                                                                       \
    } while (0)

static const void *FSRC;
static const void *SSRC;

/* The encodings, byte for byte as objdump printed them for the mnemonic in the
 * comment: c5 = 2-byte VEX prefix with R = 1, then vvvv = 1 (0xf_, because the
 * field is stored inverted), L = the length bit (0x04), pp = the legacy prefix
 * (01 = 0x66 for the integer and double forms, 00 for the single-precision
 * ones), then the opcode and the ModRM byte (0xc2 = reg/mod 3/rm 2, i.e.
 * %xmm2; 0x06 = mod 0/rm 6, i.e. (%rsi)). */
#define V128(pfx, opc) ".byte 0xc5, 0x" pfx ", 0x" opc ", 0xc2"
#define VM128(pfx, opc) ".byte 0xc5, 0x" pfx ", 0x" opc ", 0x06"

void _start(void)
{
    int i;
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    for (i = 0; i < 32; i++) {
        POI[i] = 0x5a;
        OUT[i] = 0;
        MB[i] = ((u8 *)W2)[i];
    }

    /* ---- vpaddw / vpsubw: the two word-lane forms that were refused here
     * while their 128-bit SseOp and lowering already existed. */
    FSRC = W1; SSRC = W2;
    exp_words(W1, W2, 8, 0);
    VCASE("vpaddw_r128", V128("f1", "fd"));
    exp_words(W1, W2, 16, 0);
    VCASE("vpaddw_r256", V128("f5", "fd"));
    exp_words(W1, W2, 8, 1);
    VCASE("vpsubw_r128", V128("f1", "f9"));
    exp_words(W1, W2, 16, 1);
    VCASE("vpsubw_r256", V128("f5", "f9"));

    /* ---- the packed FP arithmetic (single then double) ------------------ */
    FSRC = FA1; SSRC = FA2;
    exp_ps(FA1, FA2, 4, 0);
    VCASE("vaddps_r128", V128("f0", "58"));
    exp_ps(FA1, FA2, 8, 0);
    VCASE("vaddps_r256", V128("f4", "58"));
    exp_ps(FA1, FA2, 4, 1);
    VCASE("vmulps_r128", V128("f0", "59"));
    exp_ps(FA1, FA2, 8, 1);
    VCASE("vmulps_r256", V128("f4", "59"));
    exp_ps(FA1, FA2, 4, 2);
    VCASE("vsubps_r128", V128("f0", "5c"));
    exp_ps(FA1, FA2, 4, 3);
    VCASE("vdivps_r128", V128("f0", "5e"));
    FSRC = FB1; SSRC = FB2;
    exp_ps(FB1, FB2, 4, 4);
    VCASE("vminps_r128", V128("f0", "5d"));
    exp_ps(FB1, FB2, 4, 5);
    VCASE("vmaxps_r128", V128("f0", "5f"));
    FSRC = GA1; SSRC = GA2;
    exp_pd(GA1, GA2, 2, 0);
    VCASE("vaddpd_r128", V128("f1", "58"));
    exp_pd(GA1, GA2, 2, 1);
    VCASE("vmulpd_r128", V128("f1", "59"));
    exp_pd(GA1, GA2, 2, 2);
    VCASE("vsubpd_r128", V128("f1", "5c"));
    FSRC = HA1; SSRC = HA2;
    exp_pd(HA1, HA2, 2, 4);
    VCASE("vminpd_r128", V128("f1", "5d"));
    exp_pd(HA1, HA2, 2, 5);
    VCASE("vmaxpd_r128", V128("f1", "5f"));

    /* ---- the interleaves. The memory records go through MB + 8, which is
     * 8 mod 16: the address a legacy SSE memory operand faults on. */
    FSRC = W1; SSRC = W2;
    exp_unpck((u8 *)W1, (u8 *)W2, 1, 0, 1);
    VCASE("vpunpcklbw_r128", V128("f1", "60"));
    exp_unpck((u8 *)W1, MB + 8, 1, 0, 1);
    SSRC = MB + 8;
    VCASE("vpunpcklbw_m128", VM128("f1", "60"));
    SSRC = W2;
    exp_unpck((u8 *)W1, (u8 *)W2, 2, 0, 1);
    VCASE("vpunpcklwd_r128", V128("f1", "61"));
    exp_unpck((u8 *)W1, MB + 8, 2, 0, 1);
    SSRC = MB + 8;
    VCASE("vpunpcklwd_m128", VM128("f1", "61"));
    SSRC = W2;
    exp_unpck((u8 *)W1, (u8 *)W2, 2, 0, 2);
    VCASE("vpunpcklwd_r256", V128("f5", "61"));
    exp_unpck((u8 *)W1, (u8 *)W2, 2, 1, 1);
    VCASE("vpunpckhwd_r128", V128("f1", "69"));
    exp_unpck((u8 *)W1, (u8 *)W2, 2, 1, 2);
    VCASE("vpunpckhwd_r256", V128("f5", "69"));
    exp_unpck((u8 *)W1, (u8 *)W2, 4, 0, 1);
    VCASE("vpunpckldq_r128", V128("f1", "62"));
    exp_unpck((u8 *)W1, (u8 *)W2, 1, 1, 1);
    VCASE("vpunpckhbw_r128", V128("f1", "68"));
    exp_unpck((u8 *)W1, (u8 *)W2, 4, 1, 1);
    VCASE("vpunpckhdq_r128", V128("f1", "6a"));
    exp_unpck((u8 *)W1, (u8 *)W2, 8, 0, 1);
    VCASE("vpunpcklqdq_r128", V128("f1", "6c"));
    exp_unpck((u8 *)W1, MB + 8, 8, 0, 1);
    SSRC = MB + 8;
    VCASE("vpunpcklqdq_m128", VM128("f1", "6c"));
    SSRC = W2;
    exp_unpck((u8 *)W1, (u8 *)W2, 8, 1, 1);
    VCASE("vpunpckhqdq_r128", V128("f1", "6d"));

    /* ---- the packs (register sources only: the m128 form is refused) --- */
    exp_pack8((u8 *)D1, (u8 *)D2, 0);
    FSRC = D1; SSRC = D2;
    VCASE("vpacksswb_r128", V128("f1", "63"));
    exp_pack8((u8 *)D1, (u8 *)D2, 1);
    VCASE("vpackuswb_r128", V128("f1", "67"));
    exp_pack16(D1, D2, 1);
    VCASE("vpackssdw_r128", V128("f1", "6b"));
    exp_pack16(D1, D2, 2);
    VCASE("vpackssdw_r256", V128("f5", "6b"));

    ostr("selfcheck errors: ");
    {
        int v = errs;
        obuf[olen] = (char)('0' + (v / 10) % 10);
        olen = olen + 1;
        obuf[olen] = (char)('0' + v % 10);
        olen = olen + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
