/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ssetsat.c -- the SSE2 saturating integer add/subtract family,
 * the eight encodings 66 0f d8/d9/dc/dd and 66 0f e8/e9/ec/ed:
 *
 *   66 0f d8  psubusb   66 0f d9  psubusw   66 0f dc  paddusb   66 0f dd  paddusw
 *   66 0f e8  psubsb    66 0f e9  psubsw    66 0f ec  paddsb    66 0f ed  paddsw
 *
 * These are the *clamping* members of the packed-integer set: the same lane
 * arithmetic as paddw/psubw (66 0f fd/f9, tests/fixtures/sse2pack.c) but with
 * the result pinned to the lane's range instead of wrapping. That single
 * difference is the whole reason each encoding needs its own lowering: a
 * saturating form built on a plain `add` prints 0x8000 where the CPU prints
 * 0x7fff, and nothing else about the run changes.
 *
 * Every record is the 16 result bytes of %xmm0 in memory order. What they pin:
 *
 *   - the bound, per signedness. paddusb of 0xff + 0x80 is 0xff (255), not 0x7f;
 *     paddsb of the same two bytes is 0x7f (127) because 0x80 is -128. A
 *     lowering that clamped the unsigned form at 127, or the signed form at
 *     255, shows up immediately as a byte diff.
 *   - both directions of the clamp. Each instruction runs twice with the
 *     operands swapped, so a one-sided clamp (max-only, or "subtract then
 *     abs") cannot pass: psubusb with the small value first gives 0, psubusb
 *     with the large value first gives a real difference.
 *   - which operand is which. The destination register is also the first
 *     source (the legacy two-operand form), so `_r` cases read %xmm0 as both;
 *     the `rev` cases swap them, which a symmetric test vector hides.
 *   - the memory operand is 16 bytes read at (%rdi). `POI` is loaded into the
 *     *other* register first, so a lowering that turned the rm field's base
 *     register number into an XMM number prints a pattern nobody asked for.
 *   - the m128 operand is the *aligned* one: -DMISALIGNED_PSUBUSW builds only
 *     the 8-mod-16 access, which the CPU takes #GP(0) for (Linux: SIGSEGV,
 *     shell status 139). That leg is run through insns.sh's trap_check.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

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
 * X and Y are the general pair: their byte lanes cover 0x00, 0x01, 0x7f, 0x80,
 * 0xfe, 0xff (the four values every saturating byte form needs, in both
 * operand positions) and their word lanes -- read little-endian off the same
 * bytes -- cover 0x0000, 0x0100, 0x7fff, 0x8000, 0xffff plus ordinary values.
 * No byte of X equals the byte of Y in the same lane except by design, so a
 * swapped or duplicated lane is visible in the result. */
static unsigned char X[16] __attribute__((aligned(16))) = {
    0x00, 0x01, 0x7f, 0x80, 0xff, 0xfe, 0x01, 0x81,
    0x8f, 0x90, 0x10, 0x00, 0x7f, 0xff, 0x00, 0x80
};
static unsigned char Y[16] __attribute__((aligned(16))) = {
    0xff, 0x01, 0x01, 0x7f, 0x80, 0xff, 0xfe, 0x01,
    0x81, 0x90, 0x0f, 0xff, 0x7f, 0x00, 0x80, 0x01
};
/* P and Q are the saturation pair: every lane of every one of the eight
 * instructions overflows or underflows at least once between them, in both
 * signednesses. As bytes P is {0x7f, 0x80, 0xff, 0x01} repeating and Q is
 * {0x01, 0x80, 0x80, 0x7f} repeating, so 0x7f+0x01 = 128 (over the signed byte
 * bound), 0x80+0x80 = -256 (under it), 0xff+0x80 = 383 (over the unsigned one)
 * and 0x01-0x7f borrows. As words P is {0x807f, 0x01ff} and Q is {0x8001,
 * 0x7fff}: 0x807f+0x8001 clamps the unsigned word add at 0xffff and the signed
 * one at -32768, and 0x01ff+0x7fff clamps the signed add at 32767. */
static unsigned char P[16] __attribute__((aligned(16))) = {
    0x7f, 0x80, 0xff, 0x01, 0x7f, 0x80, 0xff, 0x01,
    0x7f, 0x80, 0xff, 0x01, 0x7f, 0x80, 0xff, 0x01
};
static unsigned char Q[16] __attribute__((aligned(16))) = {
    0x01, 0x80, 0x80, 0x7f, 0x01, 0x80, 0x80, 0x7f,
    0x01, 0x80, 0x80, 0x7f, 0x01, 0x80, 0x80, 0x7f
};
/* Loaded into %xmm1 by the memory-form cases so the untouched register is
 * visibly the wrong answer: the instruction must read the 16 bytes at (%rdi). */
static unsigned char POI[16] __attribute__((aligned(16))) = {
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef,
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef
};
static unsigned char OUT[16] __attribute__((aligned(16)));
static unsigned char MIS[16] __attribute__((aligned(16)));

/* dst = dst OP src, register form: ModRM 0xc1 is mod = 3, reg = 0 (%xmm0,
 * destination and first source), rm = 1 (%xmm1, the second source). */
#define CASE(tag, opc, d, s)                                                    \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[sa]), %%xmm1\n\t"                          \
                          ".byte 0x66, 0x0f, " #opc ", 0xc1\n\t"                \
                          "movdqa %%xmm0, (%[out])\n\t"                         \
                          :                                                     \
                          : [da] "r"((const void *)(d)),                        \
                            [sa] "r"((const void *)(s)),                        \
                            [out] "r"(OUT)                                      \
                          : "xmm0", "xmm1", "memory");                          \
        obytes(tag, OUT, 16);                                                   \
    } while (0)

/* The same operation with the second operand in memory: ModRM 0x07 is mod = 0,
 * reg = 0, rm = 7, so the source is the 16 bytes at (%rdi) and %xmm1 (holding
 * POI) must not appear in the result at all. */
#define CASEM(tag, opc, d, s)                                                   \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[p]), %%xmm1\n\t"                           \
                          "movq %[sa], %%rdi\n\t"                               \
                          ".byte 0x66, 0x0f, " #opc ", 0x07\n\t"                \
                          "movdqa %%xmm0, (%[out])\n\t"                         \
                          :                                                     \
                          : [da] "r"((const void *)(d)),                        \
                            [sa] "r"((const void *)(s)),                        \
                            [p] "r"(POI), [out] "r"(OUT)                        \
                          : "xmm0", "xmm1", "rdi", "memory");                   \
        obytes(tag, OUT, 16);                                                   \
    } while (0)

#define FAMILY(name, opc)                                                       \
    CASE(#name "_xy", opc, X, Y);                                               \
    CASE(#name "_yx", opc, Y, X);                                               \
    CASE(#name "_pq", opc, P, Q);                                               \
    CASE(#name "_qp", opc, Q, P);                                               \
    CASEM(#name "_mem", opc, X, Y)

void _start(void)
{
    /* Entered without a call: realign before any 16-byte spill. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

#ifdef MISALIGNED_PSUBUSW
    /* 66 0f d9 on an address that is 8 mod 16: #GP(0) on hardware (see the
     * header), so the native run dies with SIGSEGV and prints nothing. */
    __asm__ volatile ("movdqa (%[x]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0xd9, 0x07\n\t"
                      :
                      : [x] "r"(X), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
    __builtin_unreachable();
#else
    /* ---- unsigned, clamped at 0 and at the lane's all-ones value --------- */
    FAMILY(psubusb, 0xd8);
    FAMILY(psubusw, 0xd9);
    FAMILY(paddusb, 0xdc);
    FAMILY(paddusw, 0xdd);
    /* ---- signed, clamped at -2^(w-1) and 2^(w-1)-1 ---------------------- */
    FAMILY(psubsb, 0xe8);
    FAMILY(psubsw, 0xe9);
    FAMILY(paddsb, 0xec);
    FAMILY(paddsw, 0xed);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
#endif
}
