/* SPDX-License-Identifier: MIT */
/* tests/fixtures/aesclmul.c -- the AES round family and the carry-less
 * multiply, i.e. what is left of the TLS/crypto chain after the SSE2 gaps:
 *
 *   66 0f 38 dc  aesenc       66 0f 38 dd  aesenclast
 *   66 0f 38 de  aesdec       66 0f 38 df  aesdeclast
 *   66 0f 3a 44 /r ib  pclmulqdq (four meaningful imm8 values: 00, 01, 10, 11)
 *
 * Every encoding is spelled with .byte above the ModRM and was cross-checked
 * against `objdump -d` of the compiled binary, which prints exactly these five
 * mnemonics. 0f 38 dc..df sits one byte from the SSE4.1 blend group (0x14..0x17)
 * and 0f 3a 44 next to the round/blend immediates, so the byte table alone is
 * not enough to name them.
 *
 * Each record is the 16 result bytes of %xmm0 in memory order. What they pin:
 *
 *   - which operand is the *state*. All five read the destination as the first
 *     source, but only the AES rounds transform it: SubBytes, ShiftRows and
 *     MixColumns apply to the destination and AddRoundKey xors the source, so
 *     `_sr` (state in %xmm0, key in %xmm1) and `_rs` (the other way round) are
 *     different records on purpose. A lowering that swapped them would still
 *     build and run.
 *   - the S-box. `aesenclast_sz` and `aesdeclast_sz` use an all-zero round key,
 *     so byte 0 of the result is S(0x00) = 0x63 and S^-1(0x00) = 0x52 with no
 *     mixing in the way -- the two constants any AES table implementation can be
 *     checked against by eye. `aesenc_sr`/`aesdec_sr` then add MixColumns (the
 *     field multiply by 2 and 3, and by 9/11/13/14 on the inverse side) and a
 *     non-zero key.
 *   - that `aesenc` and `aesenclast` differ by MixColumns: the last round omits
 *     it, so the same state and key give different bytes.
 *   - the four pclmulqdq immediates: imm8[0] selects the low or high qword of the
 *     *destination* and imm8[4] of the *source*, so 00/01/10/11 are four
 *     different 128-bit carry-less products of the same two vectors. `_rs_00`
 *     repeats 00 with the operands swapped: carry-less multiply is commutative,
 *     so that record must equal `_00` -- and it is checked precisely because a
 *     lowering that took the wrong halves would still produce a symmetric-looking
 *     answer for 00 and be wrong for 01/10.
 *   - that the immediate is two bits wide: 0x02 must repeat 0x00 and 0x21 must
 *     repeat 0x01, since imm8[3:1] and imm8[7:5] are ignored by hardware.
 *   - that the memory operand is the *aligned* m128: the -DMISALIGNED_* legs make
 *     one 8-mod-16 access, which takes #GP(0) on this machine (native status
 *     139, nothing on stdout).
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
 * ST is a state with one byte of each shape: 0x00 (the S-box's own first entry),
 * 0x11/0x22 (distinct columns), 0x88/0x99 (high bit set, so the field multiply
 * has to reduce), 0xaa/0xbb/0xcc/0xdd/0xee/0xff (the inverse S-box's corner
 * cases). RK is a round key with every nibble different, and Z is all zeros so
 * that the last-round records show the S-box with nothing mixed in. */
static unsigned char ST[16] __attribute__((aligned(16))) = {
    0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
    0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff
};
static unsigned char RK[16] __attribute__((aligned(16))) = {
    0x0f, 0x1e, 0x2d, 0x3c, 0x4b, 0x5a, 0x69, 0x78,
    0x87, 0x96, 0xa5, 0xb4, 0xc3, 0xd2, 0xe1, 0xf0
};
static unsigned char Z[16] __attribute__((aligned(16))) = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

static unsigned char OUT[16] __attribute__((aligned(16)));
static unsigned char POI[16] __attribute__((aligned(16))) = {
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef,
    0xde, 0xad, 0xbe, 0xef, 0xde, 0xad, 0xbe, 0xef
};
static unsigned char MIS[16] __attribute__((aligned(16)));

/* dst(=%xmm0) = dst OP src through the 66 0f 38 escape, register form. ModRM
 * 0xc1 is mod = 3, reg = 0, rm = 1: %xmm0 is the destination and the first
 * source, %xmm1 the second. */
#define AESR(tag, opc, d, s)                                                    \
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

/* The same through a memory second operand: (%rdi) holds the key. */
#define AESM(tag, opc, d, s)                                                    \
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

/* 66 0f 3a 44 /r ib -- pclmulqdq with an explicit imm8. */
#define CLR(tag, imm, d, s)                                                     \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[sa]), %%xmm1\n\t"                          \
                          ".byte 0x66, 0x0f, 0x3a, 0x44, 0xc1, " #imm "\n\t"    \
                          "movdqa %%xmm0, (%[out])\n\t"                         \
                          :                                                     \
                          : [da] "r"((const void *)(d)),                        \
                            [sa] "r"((const void *)(s)),                        \
                            [out] "r"(OUT)                                      \
                          : "xmm0", "xmm1", "memory");                          \
        obytes(#tag, OUT, 16);                                                   \
    } while (0)

#define CLM(tag, imm, d, s)                                                     \
    do {                                                                        \
        __asm__ volatile ("movdqa (%[da]), %%xmm0\n\t"                          \
                          "movdqa (%[p]), %%xmm1\n\t"                           \
                          "movq %[sa], %%rdi\n\t"                               \
                          ".byte 0x66, 0x0f, 0x3a, 0x44, 0x07, " #imm "\n\t"    \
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

#if defined(MISALIGNED_AESENC)
    /* 66 0f 38 dc against an 8 mod 16 address: #GP(0) on hardware, so the native
     * run dies with SIGSEGV and prints nothing. */
    __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x38, 0xdc, 0x07\n\t"
                      :
                      : [a] "r"(ST), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
#elif defined(MISALIGNED_PCLMULQDQ)
    __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"
                      "movq %[m], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x3a, 0x44, 0x07, 0x00\n\t"
                      :
                      : [a] "r"(ST), [m] "r"(MIS + 8)
                      : "xmm0", "rdi", "memory");
#else
    /* The four rounds, each with the state on both sides of the key: the AES
     * rounds transform only the destination, so _sr and _rs must differ. */
    AESR(aesenc_sr, 0xdc, ST, RK);
    AESR(aesenc_rs, 0xdc, RK, ST);
    AESR(aesenclast_sr, 0xdd, ST, RK);
    /* All-zero key: byte 0 is S(0x00) = 0x63 with no MixColumns in the way. */
    AESR(aesenclast_sz, 0xdd, ST, Z);
    AESR(aesdec_sr, 0xde, ST, RK);
    AESR(aesdec_rs, 0xde, RK, ST);
    AESR(aesdeclast_sr, 0xdf, ST, RK);
    /* All-zero key: byte 0 is S^-1(0x00) = 0x52. */
    AESR(aesdeclast_sz, 0xdf, ST, Z);
    /* The four imm8 selections of the carry-less multiply. */
    CLR(pclmul_00, 0x00, ST, RK);
    CLR(pclmul_01, 0x01, ST, RK);
    CLR(pclmul_10, 0x10, ST, RK);
    CLR(pclmul_11, 0x11, ST, RK);
    /* Commutative: swapping the operands with the same imm must not change the
     * answer, which is what makes 01 and 10 the pair that pins the halves. */
    CLR(pclmul_rs_00, 0x00, RK, ST);
    /* imm8[3:1] and imm8[7:5] are not part of the encoding: 0x02 must equal 0x00
     * and 0x21 must equal 0x01 if hardware ignores them, which is the rule the
     * lowering relies on when it masks the immediate down to two bits. */
    CLR(pclmul_02, 0x02, ST, RK);
    CLR(pclmul_21, 0x21, ST, RK);
    /* Memory forms. */
    AESM(aesenc_mem, 0xdc, ST, RK);
    CLM(pclmul_mem_01, 0x01, ST, RK);
#endif

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(chk & 0xff))
                      : "rcx", "r11", "memory");
    for (;;) {
    }
}
