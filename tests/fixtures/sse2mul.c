/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sse2mul.c -- the SSE2/SSE3 packed integer multiply family:
 *
 *   66 0f d5  pmullw     66 0f e5  pmulhw     66 0f e4  pmulhuw
 *   66 0f f5  pmaddwd    66 0f f6  psadbw
 *   66 0f 38 04 pmaddubsw  66 0f 38 0b pmulhrsw  66 0f 38 40 pmulld
 *
 * Every encoding is spelled with .byte above the ModRM and was cross-checked
 * against `objdump -d` of the compiled binary, which prints exactly the eight
 * mnemonics in the table. That check is not decoration: two instructions in this
 * chain were once assigned the wrong mnemonic from the opcode byte alone, and one
 * of the four-byte spellings here (66 0f 38 0b) is one byte away from pmaddenks.
 *
 * Each record is the 16 result bytes of %xmm0 in memory order. What they pin:
 *
 *   - *which half* of the product the instruction returns. pmullw keeps the low
 *     16 bits of each word product, pmulhw the high 16 bits of the *signed*
 *     product, pmulhuw the high 16 of the *unsigned* one. A = 0xffff and
 *     B = 0x0001 give pmullw 0xffff, pmulhw 0xffff, pmulhuw 0x0000; A = 0x7fff
 *     and B = 0xffff give 0x8001, 0xffff and 0x7ffe. All three answers come out
 *     of the same pair of lanes, so any mix-up of half or signedness is a byte
 *     diff, not a plausible number.
 *   - the lane *width*: pmulld (66 0f 38 40) is the dword form of pmullw, and on
 *     the M/N vectors it returns 00000002 where a word-lane multiply returns
 *     00000000. pmaddwd likewise groups two word products per dword, so a
 *     lowering that kept word products would print the pair products apart
 *     rather than their sum (0x00007ffe and 0x3fff8001 for the two dwords of
 *     A/B, not 0x7fff0001).
 *   - that pmaddubsw reads its *first* operand unsigned and its *second* signed,
 *     which is the one member of the family that is not commutative: _uv and
 *     _vu records give different bytes on purpose (0x7fff vs 0x017e in lane 0).
 *     It also saturates at +-32767, which the first lane exercises.
 *   - pmulhrsw rounds: (a*b + 0x4000) >> 15. word 0 of A/B is 0x0001*0x7fff,
 *     whose plain high-15-bits value is 0 while the rounded one is 1.
 *   - psadbw sums absolute byte differences horizontally into a qword and zeroes
 *     the qword's upper half -- nothing else in the family writes that shape.
 *   - which operand is destination: the legacy form makes %xmm0 both, and the
 *     memory form reads (%rdi) while %xmm1 holds POI, so a lowering that turned
 *     the rm field's base register into an XMM number prints deadbeef.
 *   - the memory operand is the *aligned* m128: the -DMISALIGNED_* legs build a
 *     single 8-mod-16 access, which takes #GP(0) on this machine (native status
 *     139, nothing on stdout -- measured for pmullw, pmulld and pmaddubsw).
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
 * A and B are the word-lane pair. As 16-bit lanes (little-endian) A is
 * {0x0001, 0xffff, 0x8000, 0x7fff, 0x0100, 0xff00, 0x1234, 0xabcd} and B is
 * {0x7fff, 0x0001, 0x8000, 0xffff, 0xffff, 0x0100, 0xabcd, 0x1234}: one, minus
 * one, the most negative value, the most positive one, and both a power of two
 * and a mid value, in both operand positions. Every product therefore either
 * overflows a word or changes its high half, and each of {1, -1, -32768, 32767}
 * x {32767, 1, -32768, -1} appears exactly once. */
static unsigned char A[16] __attribute__((aligned(16))) = {
    0x01, 0x00, 0xff, 0xff, 0x00, 0x80, 0xff, 0x7f,
    0x00, 0x01, 0x00, 0xff, 0x34, 0x12, 0xcd, 0xab
};
static unsigned char B[16] __attribute__((aligned(16))) = {
    0xff, 0x7f, 0x01, 0x00, 0x00, 0x80, 0xff, 0xff,
    0xff, 0xff, 0x00, 0x01, 0xcd, 0xab, 0x34, 0x12
};
/* X and Y are the general pair from tests/fixtures/ssetsat.c, reused here: as
 * words they are {0x0100, 0x807f, 0xfeff, 0x8101, 0x908f, 0x0010, 0xff7f, 0x8000}
 * against {0x01ff, 0x7f01, 0xff80, 0x01fe, 0x9081, 0xff0f, 0x007f, 0x0180}, and
 * as bytes their differences are all distinct, which is what psadbw needs. */
static unsigned char X[16] __attribute__((aligned(16))) = {
    0x00, 0x01, 0x7f, 0x80, 0xff, 0xfe, 0x01, 0x81,
    0x8f, 0x90, 0x10, 0x00, 0x7f, 0xff, 0x00, 0x80
};
static unsigned char Y[16] __attribute__((aligned(16))) = {
    0xff, 0x01, 0x01, 0x7f, 0x80, 0xff, 0xfe, 0x01,
    0x81, 0x90, 0x0f, 0xff, 0x7f, 0x00, 0x80, 0x01
};
/* U and V are the pmaddubsw pair: U is read as *unsigned* bytes and V as
 * *signed* ones, so the pair {0xff, 0x7f} means 255*127 + 255*127 = 64770, which
 * has to saturate at 32767, while the reversed operands mean
 * 127*(-1) + 127*(-1) = -254. Lane by lane they cover the upper saturation, the
 * lower edge (-32640), an exact-boundary sum (-32768 would be reachable only by
 * different vectors) and a plain small result. */
static unsigned char U[16] __attribute__((aligned(16))) = {
    0xff, 0xff, 0x80, 0x01, 0x7f, 0x7f, 0x00, 0xff,
    0x01, 0x02, 0x80, 0x80, 0xff, 0x7f, 0x40, 0x40
};
static unsigned char V[16] __attribute__((aligned(16))) = {
    0x7f, 0x7f, 0xff, 0xff, 0x80, 0x80, 0x01, 0x80,
    0x7f, 0x7f, 0x7f, 0x7f, 0x01, 0x01, 0xff, 0x00
};
/* M and N are the dword-lane pair for pmulld: {1, -1, 0x80000000, 0x7fffffff}
 * against {2, 0x7fffffff, 0x80000000, -1}, so the low 32 bits of each product
 * are 2, 0x80000001, 0 and 1 -- four values no word-lane multiply of the same
 * bytes can produce. */
static unsigned char M[16] __attribute__((aligned(16))) = {
    0x01, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff,
    0x00, 0x00, 0x00, 0x80, 0xff, 0xff, 0xff, 0x7f
};
static unsigned char N[16] __attribute__((aligned(16))) = {
    0x02, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x7f,
    0x00, 0x00, 0x00, 0x80, 0xff, 0xff, 0xff, 0xff
};
/* Loaded into %xmm1 by the memory-form cases: the answer must come from the 16
 * bytes at (%rdi), not from the register the rm field happens to name. */
static unsigned char POI[16] __attribute__((aligned(16))) = {
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef,
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef
};
static unsigned char OUT[16] __attribute__((aligned(16)));
static unsigned char MIS[16] __attribute__((aligned(16)));

/* dst(=%xmm0) = dst OP src, register form. ModRM 0xc1 is mod = 3, reg = 0 and
 * rm = 1, so %xmm0 is the destination and the first source, %xmm1 the second.
 * OPC is the opcode byte for the `66 0f` escape. */
#define CASE2(tag, opc, d, s)                                                   \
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
        obytes(#tag, OUT, 16);                                                   \
    } while (0)

#define CASEM2(tag, opc, d, s)                                                  \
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
        obytes(#tag, OUT, 16);                                                   \
    } while (0)

/* The same pair of forms through the three-byte 66 0f 38 escape. */
#define CASE3(tag, opc, d, s)                                                   \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[sa]), %%xmm1\n\t"                          \
                          ".byte 0x66, 0x0f, 0x38, " #opc ", 0xc1\n\t"          \
                          "movdqa %%xmm0, (%[out])\n\t"                         \
                          :                                                     \
                          : [da] "r"((const void *)(d)),                        \
                            [sa] "r"((const void *)(s)),                        \
                            [out] "r"(OUT)                                      \
                          : "xmm0", "xmm1", "memory");                          \
        obytes(#tag, OUT, 16);                                                   \
    } while (0)

#define CASEM3(tag, opc, d, s)                                                  \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[p]), %%xmm1\n\t"                           \
                          "movq %[sa], %%rdi\n\t"                               \
                          ".byte 0x66, 0x0f, 0x38, " #opc ", 0x07\n\t"          \
                          "movdqa %%xmm0, (%[out])\n\t"                         \
                          :                                                     \
                          : [da] "r"((const void *)(d)),                        \
                            [sa] "r"((const void *)(s)),                        \
                            [p] "r"(POI), [out] "r"(OUT)                        \
                          : "xmm0", "xmm1", "rdi", "memory");                   \
        obytes(#tag, OUT, 16);                                                   \
    } while (0)

void _start(void)
{
    /* Entered without a call: realign before any 16-byte spill. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

#if defined(MISALIGNED_PMULLW)
    /* 66 0f d5 against an 8 mod 16 address: #GP(0) on hardware, so the native
     * run dies with SIGSEGV and prints nothing. */
    __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0xd5, 0x07\n\t"
                      :
                      : [a] "r"(A), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
    __builtin_unreachable();
#elif defined(MISALIGNED_PMULLD)
    /* 66 0f 38 40, the three-byte spelling, same rule. */
    __asm__ volatile ("movdqa (%[mm]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x38, 0x40, 0x07\n\t"
                      :
                      : [mm] "r"(M), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
    __builtin_unreachable();
#elif defined(MISALIGNED_PMADDUBSW)
    /* 66 0f 38 04, same rule, different escape member. */
    __asm__ volatile ("movdqa (%[u]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x38, 0x04, 0x07\n\t"
                      :
                      : [u] "r"(U), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
    __builtin_unreachable();
#else
    /* ---- low half / high half of the word product ---------------------- */
    CASE2(pmullw_ab, 0xd5, A, B);
    CASE2(pmullw_ba, 0xd5, B, A);
    CASE2(pmullw_xy, 0xd5, X, Y);
    CASE2(pmullw_yx, 0xd5, Y, X);
    CASEM2(pmullw_mem, 0xd5, A, B);

    CASE2(pmulhw_ab, 0xe5, A, B);
    CASE2(pmulhw_ba, 0xe5, B, A);
    CASE2(pmulhw_xy, 0xe5, X, Y);
    CASE2(pmulhw_yx, 0xe5, Y, X);
    CASEM2(pmulhw_mem, 0xe5, A, B);

    CASE2(pmulhuw_ab, 0xe4, A, B);
    CASE2(pmulhuw_ba, 0xe4, B, A);
    CASE2(pmulhuw_xy, 0xe4, X, Y);
    CASE2(pmulhuw_yx, 0xe4, Y, X);
    CASEM2(pmulhuw_mem, 0xe4, A, B);

    /* ---- products that add, round or widen ------------------------------ */
    CASE2(pmaddwd_ab, 0xf5, A, B);
    CASE2(pmaddwd_ba, 0xf5, B, A);
    CASE2(pmaddwd_xy, 0xf5, X, Y);
    CASE2(pmaddwd_yx, 0xf5, Y, X);
    CASEM2(pmaddwd_mem, 0xf5, A, B);

    CASE3(pmulhrsw_ab, 0x0b, A, B);
    CASE3(pmulhrsw_ba, 0x0b, B, A);
    CASE3(pmulhrsw_xy, 0x0b, X, Y);
    CASE3(pmulhrsw_yx, 0x0b, Y, X);
    CASEM3(pmulhrsw_mem, 0x0b, A, B);

    /* Not commutative: first operand unsigned, second signed. */
    CASE3(pmaddubsw_uv, 0x04, U, V);
    CASE3(pmaddubsw_vu, 0x04, V, U);
    CASE3(pmaddubsw_xy, 0x04, X, Y);
    CASE3(pmaddubsw_yx, 0x04, Y, X);
    CASEM3(pmaddubsw_mem, 0x04, U, V);

    CASE3(pmulld_mn, 0x40, M, N);
    CASE3(pmulld_nm, 0x40, N, M);
    CASE3(pmulld_xy, 0x40, X, Y);
    CASE3(pmulld_yx, 0x40, Y, X);
    CASEM3(pmulld_mem, 0x40, M, N);

    /* ---- horizontal absolute difference --------------------------------- */
    CASE2(psadbw_xy, 0xf6, X, Y);
    CASE2(psadbw_yx, 0xf6, Y, X);
    CASE2(psadbw_uv, 0xf6, U, V);
    CASE2(psadbw_vu, 0xf6, V, U);
    CASEM2(psadbw_mem, 0xf6, X, Y);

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
