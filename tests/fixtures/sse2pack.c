/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sse2pack.c -- the SSE2 pack family (66 0f 63/67/6b) and the two
 * word-lane arithmetic forms (66 0f fd/f9), plus the dword subtract 66 0f fa,
 * each in its register and memory form.
 *
 * These six produce *data*, not just a control-flow effect, so every record is
 * the 16 result bytes in memory order. What the records pin, all of it measured
 * on hardware before the lowering was written:
 *
 *   - saturation instead of truncation. packuswb of the word 0x0100 (256) is the
 *     byte 255; packsswb of 0x0100 is 127; packssdw of the dword 0x7fffffff is
 *     32767. A lowering that truncated would print 0x00, 0x00 and 0xffff.
 *   - which side of the bound. packuswb clamps a *signed* source word, so -1 and
 *     0x8000 give 0 (an unsigned reading would give 255 and 32768->255);
 *     packsswb sends -32769 to -128 and +32767 to +127.
 *   - half order. The destination operand's lanes become the low half of the
 *     result and the xmm2/m128 source's lanes the high half. The two operand
 *     sets here are deliberately asymmetric, so a swapped pair is visible in the
 *     bytes instead of looking like a correct shuffle.
 *   - wrapping, not saturating, for paddw/psubw/psubd: 0x7fff + 1 is 0x8000 and
 *     0 - 1 is 0xffff. The pack forms above and these two differ only in that
 *     one detail, which is why they are in one fixture.
 *   - the memory operand is 16 bytes read from the address, not "the base
 *     register number used as an XMM number": the mem forms load through %rdi.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned short u16;
typedef unsigned int u32;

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
 * A's word lanes straddle every bound the three packs have: 1, -1, 32767,
 * -32768, 256, -256, 127, -129. B is the same set shifted and mirrored, and its
 * word 2 is 1: with A's 0x7fff that makes paddw's boundary (0x7fff + 1 = 0x8000,
 * a wrap, not a clamp) and with A's 0x007f/0x8001 pair psubw wraps the other way
 * (127 - (-32767) = 32894 -> 0x807e). No two lanes of A and B agree, which is
 * what makes a half-order swap visible in the bytes. */
static u16 A[8] __attribute__((aligned(16))) = {
    0x0001, 0xffff, 0x7fff, 0x8000, 0x0100, 0xff00, 0x007f, 0xff7f
};
static u16 B[8] __attribute__((aligned(16))) = {
    0x7ffe, 0xff7f, 0x0001, 0xffff, 0x00ff, 0x0101, 0x8001, 0x7f80
};
/* A as dwords is {0xffff0001, 0x80007fff, 0xff000100, 0x7fff007f}: one large
 * negative, one exactly at the negative bound, one large positive, one just
 * inside it -- the four rows packssdw needs. */
static u32 C[4] __attribute__((aligned(16))) = {
    0x00000001u, 0xffffffffu, 0x00008000u, 0xffff7fffu
};
static u32 D[4] __attribute__((aligned(16))) = {
    0x7fffffffu, 0xffff8000u, 0x00010000u, 0x80000000u
};
/* Loaded into %xmm1 by the memory-form cases so the source register is not
 * accidentally the right answer: the instruction must read the 16 bytes at
 * (%rdi), and a lowering that used the rm field as an XMM number prints this
 * pattern instead. */
static u16 POI[8] __attribute__((aligned(16))) = {
    0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead
};
static u16 OUT[8] __attribute__((aligned(16)));

/* Run one encoding with %xmm0 = A (or the dword set) and %xmm1 = B, print %xmm0.
 * ModRM 0xc1 is the register form: mod = 3, reg = 0 (the destination %xmm0,
 * which is also the first source), rm = 1 (the source %xmm1). */
#define CASE(tag, opc, dwordsrc)                                                \
    do {                                                                      \
        __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"                         \
                          "movdqa (%[b]), %%xmm1\n\t"                         \
                          ".byte 0x66, 0x0f, " #opc ", 0xc1\n\t"              \
                          "movdqa %%xmm0, (%[out])\n\t"                       \
                          :                                                   \
                          : [a] "r"(dwordsrc ? (const void *)C : (const void *)A),  \
                            [b] "r"(dwordsrc ? (const void *)D : (const void *)B),  \
                            [out] "r"(OUT)                                    \
                          : "xmm0", "xmm1", "memory");                        \
        obytes(tag, OUT, 16);                                                 \
    } while (0)

/* The same through a memory source: ModRM 0x07 is mod = 0, reg = 0, rm = 7, so
 * the source is the 16 bytes at (%rdi) and the destination is still %xmm0.
 * %rdi carries the address (base register number 7): a decoder or lowering that
 * used that number as an XMM number reads the untouched %xmm7 and prints
 * different bytes. */
#define CASEM(tag, opc, dwordsrc)                                               \
    do {                                                                      \
        __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"                         \
                          "movdqa (%[p]), %%xmm1\n\t"                         \
                          "movq %[b], %%rdi\n\t"                              \
                          ".byte 0x66, 0x0f, " #opc ", 0x07\n\t"              \
                          "movdqa %%xmm0, (%[out])\n\t"                       \
                          :                                                   \
                          : [a] "r"(dwordsrc ? (const void *)C : (const void *)A),  \
                            [b] "r"(dwordsrc ? (const void *)D : (const void *)B),  \
                            [p] "r"(POI), [out] "r"(OUT)                      \
                          : "xmm0", "xmm1", "rdi", "memory");                 \
        obytes(tag, OUT, 16);                                                 \
    } while (0)

void _start(void)
{
    /* The entry point is entered without a call, so realign before any
     * 16-byte spill (see tests/fixtures/ssepack.c). */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    /* ---- packsswb: 66 0f 63, eight words -> sixteen signed bytes --------- */
    CASE("packsswb_r", 0x63, 0);
    CASEM("packsswb_m", 0x63, 0);
    /* ---- packuswb: 66 0f 67, eight words -> sixteen unsigned bytes ------- */
    CASE("packuswb_r", 0x67, 0);
    CASEM("packuswb_m", 0x67, 0);
    /* ---- packssdw: 66 0f 6b, four dwords -> eight signed words ---------- */
    CASE("packssdw_r", 0x6b, 1);
    CASEM("packssdw_m", 0x6b, 1);
    /* packssdw over the word operands too: their dword lanes are the pairs
     * {A0,A1} etc., which straddle both bounds as signed 32-bit values. */
    CASE("packssdw_w", 0x6b, 0);
    CASEM("packssdw_ww", 0x6b, 0);
    /* ---- paddw / psubw: eight word lanes, wrapping ---------------------- */
    CASE("paddw_r", 0xfd, 0);
    CASEM("paddw_m", 0xfd, 0);
    CASE("psubw_r", 0xf9, 0);
    CASEM("psubw_m", 0xf9, 0);
    /* ---- psubd: four dword lanes, wrapping ------------------------------ */
    CASE("psubd_r", 0xfa, 1);
    CASEM("psubd_m", 0xfa, 1);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
