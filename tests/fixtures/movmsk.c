/* SPDX-License-Identifier: MIT */
/* tests/fixtures/movmsk.c — MOVMSKPS/MOVMSKPD (0F 50 / 66 0F 50), native vs
 * lifted.
 *
 * Each case loads 16 bytes into an XMM register with movups and spells the
 * instruction under test out with `.byte`. The destination register is seeded
 * with all-ones first, so the printed 64-bit value proves the mask width and
 * the zero extension: a 32-bit write clears the upper half instead of leaving
 * the seed in place, and REX.W still gets the mask zero-extended to 64 bits
 * (probed: `48 0f 50 c0` leaves 0xd in RAX, never a sign-extended -1).
 *
 * The lane patterns are sign-bit patterns, not numbers that happen to be
 * negative: +0.0/-0.0, -1.0/+1.0, -inf, positive and negative NaNs, and both
 * mask bits with every other lane zero. movmsk is a bit extraction; a model
 * that compared floats would disagree on the NaNs (unordered compare) and on
 * -0.0.
 *
 * The REX.R and REX.B cases check that the destination and source register
 * extensions are decoded rather than ignored: `44 0f 50 c0` writes r8d and
 * `41 0f 50 c0` reads xmm8.
 *
 * build: the flags tests/insns.sh uses (-nostdlib -static -no-pie -O1 ...)
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[512];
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

static void onib(unsigned long v)
{
    unsigned long d = v & 15UL;
    obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
    olen = olen + 1;
    chk = chk + d;
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        onib(v >> i);
        i = i - 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

/* tag and the full 64-bit destination. */
static void orec(const char *tag, unsigned long long v)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* Single-precision sign patterns, four 32-bit lanes each. */
static const unsigned int psp[6][4] = {
    {0x00000000U, 0x00000000U, 0x00000000U, 0x00000000U}, /* +0  +0  +0  +0 */
    {0x80000000U, 0x80000000U, 0x80000000U, 0x80000000U}, /* -0  -0  -0  -0 */
    {0x80000000U, 0x00000000U, 0x80000000U, 0x00000000U}, /* -0  +0  -0  +0 */
    {0x00000000U, 0x80000000U, 0x00000000U, 0x80000000U}, /* +0  -0  +0  -0 */
    {0xbf800000U, 0x3f800000U, 0xff800000U, 0x7fc00000U}, /* -1  +1  -inf +nan */
    {0x7f800001U, 0xffc00001U, 0x00000000U, 0x80000000U}  /* +nan -nan +0  -0 */
};

/* Double-precision sign patterns, two 64-bit lanes each. */
static const unsigned long long pdp[6][2] = {
    {0x0000000000000000ULL, 0x0000000000000000ULL}, /* +0  +0 */
    {0x8000000000000000ULL, 0x0000000000000000ULL}, /* -0  +0 */
    {0x0000000000000000ULL, 0x8000000000000000ULL}, /* +0  -0 */
    {0x8000000000000000ULL, 0x8000000000000000ULL}, /* -0  -0 */
    {0x8000000000000000ULL, 0x7ff8000000000000ULL}, /* -0  +nan */
    {0x7ff0000000000001ULL, 0xfff8000000000000ULL}  /* +nan -nan */
};

/* 0F 50 /r: movmskps r32, xmm0. RAX is seeded with all ones so the upper 32
 * bits of the record prove the 32-bit write clears them. */
#define MPS(tag, arr, bytes)                                                   \
    do {                                                                      \
        unsigned long long v = 0;                                             \
        __asm__ volatile ("movq $-1, %%rax\n\t"                               \
                          "movups %[a], %%xmm0\n\t"                           \
                          ".byte " bytes "\n\t"                               \
                          "movq %%rax, %[v]\n\t"                              \
                          : [v] "=r"(v)                                       \
                          : [a] "m"(arr)                                      \
                          : "rax", "xmm0", "cc", "memory");                   \
        orec(tag, v);                                                         \
    } while (0)

/* 66 0F 50 /r: movmskpd r32/r64, xmm0. */
#define MPD(tag, arr, bytes)                                                   \
    do {                                                                      \
        unsigned long long v = 0;                                             \
        __asm__ volatile ("movq $-1, %%rax\n\t"                               \
                          "movups %[a], %%xmm0\n\t"                           \
                          ".byte " bytes "\n\t"                               \
                          "movq %%rax, %[v]\n\t"                              \
                          : [v] "=r"(v)                                       \
                          : [a] "m"(arr)                                      \
                          : "rax", "xmm0", "cc", "memory");                   \
        orec(tag, v);                                                         \
    } while (0)

void _start(void)
{
    /* ---- movmskps, 32-bit destination --------------------------------- */
    MPS("mps.zero32", psp[0], "0x0f, 0x50, 0xc0");
    MPS("mps.all32", psp[1], "0x0f, 0x50, 0xc0");
    MPS("mps.alt5", psp[2], "0x0f, 0x50, 0xc0");
    MPS("mps.altA", psp[3], "0x0f, 0x50, 0xc0");
    MPS("mps.fp", psp[4], "0x0f, 0x50, 0xc0");
    MPS("mps.nan", psp[5], "0x0f, 0x50, 0xc0");

    /* ---- movmskps, 64-bit destination (REX.W) -------------------------- */
    MPS("mpsq.alt5", psp[2], "0x48, 0x0f, 0x50, 0xc0");
    MPS("mpsq.nan", psp[5], "0x48, 0x0f, 0x50, 0xc0");

    /* ---- movmskpd, 32- and 64-bit destinations ------------------------- */
    MPD("mpd.zero32", pdp[0], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpd.lo", pdp[1], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpd.hi", pdp[2], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpd.both", pdp[3], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpd.nanlo", pdp[4], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpd.nanhi", pdp[5], "0x66, 0x0f, 0x50, 0xc0");
    MPD("mpdq.both", pdp[3], "0x66, 0x48, 0x0f, 0x50, 0xc0");

    /* ---- REX.R destination: `44 0f 50 c0` = movmskps %xmm0,%r8d -------- */
    {
        unsigned long long v = 0;
        __asm__ volatile ("movq $-1, %%r8\n\t"
                          "movups %[a], %%xmm0\n\t"
                          ".byte 0x44, 0x0f, 0x50, 0xc0\n\t"
                          "movq %%r8, %%rax\n\t"
                          "movq %%rax, %[v]\n\t"
                          : [v] "=r"(v)
                          : [a] "m"(psp[2])
                          : "rax", "r8", "xmm0", "cc", "memory");
        orec("mps.r8", v);
    }

    /* ---- REX.B source: `41 0f 50 c0` = movmskps %xmm8,%eax ------------- */
    {
        unsigned long long v = 0;
        __asm__ volatile ("movq $-1, %%rax\n\t"
                          "movups %[a], %%xmm8\n\t"
                          ".byte 0x41, 0x0f, 0x50, 0xc0\n\t"
                          "movq %%rax, %[v]\n\t"
                          : [v] "=r"(v)
                          : [a] "m"(psp[2])
                          : "rax", "xmm8", "cc", "memory");
        orec("mps.xmm8", v);
    }

    /* ---- REX.B source for movmskpd: `66 41 0f 50 c0` ------------------- */
    {
        unsigned long long v = 0;
        __asm__ volatile ("movq $-1, %%rax\n\t"
                          "movups %[a], %%xmm8\n\t"
                          ".byte 0x66, 0x41, 0x0f, 0x50, 0xc0\n\t"
                          "movq %%rax, %[v]\n\t"
                          : [v] "=r"(v)
                          : [a] "m"(pdp[3])
                          : "rax", "xmm8", "cc", "memory");
        orec("mpd.xmm8", v);
    }

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
