/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ssepack.c -- packed integer interleave, psubd, the packed bitwise forms and the
 * compare family (0f c2 ib), every one in its register and memory form.
 *
 * What the records pin: unpcklpd/unpckhpd take one lane from each side
 * (the low or high qword) and keep the other lane's bit pattern, so a
 * lane-wise 64-bit copy that guessed the wrong side is visible. psubd
 * subtracts four 32-bit integers without borrow between them. The bitwise
 * forms are 128-bit operations on the raw pattern, including andnps/andnpd
 * which comput~(!dst & src) and so cannot be an and with the operands
 * swapped. The compares produce an all-ones or all-zero mask per lane from
 * the imm8 predicate, and the eight predicates are the architectural table
 * (eq, lt, le, unordered, neq, nlt, nle, ordered), with a quiet-NaN data
 * set so the unordered rows are distinguishable from the ordered ones.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

typedef double v2df __attribute__((vector_size(16)));
typedef float v4sf __attribute__((vector_size(16)));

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

/* ---- data ---------------------------------------------------------------- */

/* 16-byte aligned: every legacy packed m128 operand requires it. */
static v2df DA __attribute__((aligned(16))) = {1.5, -2.25};
static v2df DB __attribute__((aligned(16))) = {3.0, 4.5};
static v2df DN __attribute__((aligned(16))) = {__builtin_nan(""), 2.0};
static double SD __attribute__((aligned(16))) = 2.0;
static float SF __attribute__((aligned(16))) = 2.0f;
static v2df R __attribute__((aligned(16)));

/* ---- interleave and integer subtract ------------------------------------- */

static void rec_v(const char *tag, v2df r) { R = r; obytes(tag, &R, 16); }

static void unpcklpd_r(void)
{
    v2df a = DA, b = DB;
    __asm__ volatile ("unpcklpd %1, %0" : "+x"(a) : "x"(b));
    rec_v("unpcklpd_r", a);
}
static void unpckhpd_r(void)
{
    v2df a = DA, b = DB;
    __asm__ volatile ("unpckhpd %1, %0" : "+x"(a) : "x"(b));
    rec_v("unpckhpd_r", a);
}
static void unpcklpd_m(void)
{
    v2df a = DA;
    __asm__ volatile ("unpcklpd %1, %0" : "+x"(a) : "m"(DB));
    rec_v("unpcklpd_m", a);
}
static void unpckhpd_m(void)
{
    v2df a = DA;
    __asm__ volatile ("unpckhpd %1, %0" : "+x"(a) : "m"(DB));
    rec_v("unpckhpd_m", a);
}
static void psubd_r(void)
{
    v2df a = DA, b = DB;
    __asm__ volatile ("psubd %1, %0" : "+x"(a) : "x"(b));
    rec_v("psubd_r", a);
}
static void psubd_m(void)
{
    v2df a = DA;
    __asm__ volatile ("psubd %1, %0" : "+x"(a) : "m"(DB));
    rec_v("psubd_m", a);
}

/* ---- the high-half interleaves and the word compare ----------------------
 *
 * Byte- and word-valued data, one increasing run per operand, so every result
 * byte names the lane it came from: punpckhbw has to answer 18 a8 19 a9 .. 1f af
 * (the upper half of each operand) where the low-half form answers
 * 10 a0 11 a1 .., and a mask that mixed the two halves or read the wrong side
 * cannot print the same bytes. pcmpgtw is the signed word compare, with
 * negative words (0xffff, 0x8000, 0xf000) against positive ones so an unsigned
 * compare -- 0xffff > 0x0001 is true unsigned, false signed -- shows up. The
 * values and the expected bytes are the host probe in docs/semantics.md 2.30.
 */

typedef unsigned char v16ub __attribute__((vector_size(16)));
typedef unsigned short v8uw __attribute__((vector_size(16)));

static v16ub PA __attribute__((aligned(16))) = {
    0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
    0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f};
static v16ub PB __attribute__((aligned(16))) = {
    0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7,
    0xa8, 0xa9, 0xaa, 0xab, 0xac, 0xad, 0xae, 0xaf};
static v8uw WA __attribute__((aligned(16))) = {
    0x0007, 0xffff, 0x8000, 0x7fff, 0x0001, 0x0000, 0xf000, 0x0100};
static v8uw WB __attribute__((aligned(16))) = {
    0x0007, 0x0001, 0x7fff, 0x8000, 0xffff, 0x0000, 0x1000, 0xffff};
static v16ub PR __attribute__((aligned(16)));

static void rec_b(const char *tag, v16ub r) { PR = r; obytes(tag, &PR, 16); }
static void rec_w(const char *tag, v8uw r) { PR = (v16ub)r; obytes(tag, &PR, 16); }

static void punpcklbw_r(void)
{
    v16ub a = PA, b = PB;
    __asm__ volatile ("punpcklbw %1, %0" : "+x"(a) : "x"(b));
    rec_b("punpcklbw_r", a);
}
static void punpckhbw_r(void)
{
    v16ub a = PA, b = PB;
    __asm__ volatile ("punpckhbw %1, %0" : "+x"(a) : "x"(b));
    rec_b("punpckhbw_r", a);
}
static void punpckhbw_m(void)
{
    v16ub a = PA;
    __asm__ volatile ("punpckhbw %1, %0" : "+x"(a) : "m"(PB));
    rec_b("punpckhbw_m", a);
}
static void punpckhwd_r(void)
{
    v16ub a = PA, b = PB;
    __asm__ volatile ("punpckhwd %1, %0" : "+x"(a) : "x"(b));
    rec_b("punpckhwd_r", a);
}
static void punpckhwd_m(void)
{
    v16ub a = PA;
    __asm__ volatile ("punpckhwd %1, %0" : "+x"(a) : "m"(PB));
    rec_b("punpckhwd_m", a);
}
static void pcmpgtw_r(void)
{
    v8uw a = WA, b = WB;
    __asm__ volatile ("pcmpgtw %1, %0" : "+x"(a) : "x"(b));
    rec_w("pcmpgtw_r", a);
}
static void pcmpgtw_m(void)
{
    v8uw a = WA;
    __asm__ volatile ("pcmpgtw %1, %0" : "+x"(a) : "m"(WB));
    rec_w("pcmpgtw_m", a);
}

/* ---- the packed bitwise forms -------------------------------------------- */

#define BITOPS(fn, insn)                                                      \
static void fn##_r(void)                                                      \
{                                                                             \
    v2df a = DA, b = DB;                                                      \
    __asm__ volatile (insn " %1, %0" : "+x"(a) : "x"(b));                     \
    rec_v(#fn "_r", a);                                                       \
}                                                                             \
static void fn##_m(void)                                                      \
{                                                                             \
    v2df a = DA;                                                              \
    __asm__ volatile (insn " %1, %0" : "+x"(a) : "m"(DB));                    \
    rec_v(#fn "_m", a);                                                       \
}

BITOPS(andps, "andps")
BITOPS(andpd, "andpd")
BITOPS(andnps, "andnps")
BITOPS(andnpd, "andnpd")
BITOPS(orps, "orps")
BITOPS(orpd, "orpd")

/* ---- the compare family: all eight imm8 predicates ----------------------- */
/* cmpsd/cmppd operate on double lanes, cmpss/cmpps on float lanes; the scalar
 * forms write lane 0 only and keep the destination's other bits, which is why
 * the records start from a non-zero destination. */

/* dst < src for the ordered rows, and a NaN source for the unordered ones. */
#define DEFCMP(fn, insn, ty, p)                                               \
static void fn##p(void)                                                       \
{                                                                             \
    ty a = DA, b = DB;                                                        \
    __asm__ volatile (insn " $" #p ", %1, %0" : "+x"(a) : "x"(b));            \
    rec_v(#fn #p, a);                                                        \
    b = DN;                                                                   \
    __asm__ volatile (insn " $" #p ", %1, %0" : "+x"(a) : "x"(b));            \
    rec_v(#fn #p "_n", a);                                                   \
}

#define DEFCMPS(fn, insn, p)                                                  \
static void fn##p##_mem(void)                                                 \
{                                                                             \
    v2df a = DA;                                                              \
    __asm__ volatile (insn " $" #p ", %1, %0" : "+x"(a) : "m"(SD));           \
    rec_v(#fn #p "_m", a);                                                    \
}

DEFCMP(cmpsd, "cmpsd", v2df, 0) DEFCMP(cmpsd, "cmpsd", v2df, 1)
DEFCMP(cmpsd, "cmpsd", v2df, 2) DEFCMP(cmpsd, "cmpsd", v2df, 3)
DEFCMP(cmpsd, "cmpsd", v2df, 4) DEFCMP(cmpsd, "cmpsd", v2df, 5)
DEFCMP(cmpsd, "cmpsd", v2df, 6) DEFCMP(cmpsd, "cmpsd", v2df, 7)
DEFCMPS(cmpsd, "cmpsd", 1)
DEFCMP(cmppd, "cmppd", v2df, 0) DEFCMP(cmppd, "cmppd", v2df, 1)
DEFCMP(cmppd, "cmppd", v2df, 2) DEFCMP(cmppd, "cmppd", v2df, 3)
DEFCMP(cmppd, "cmppd", v2df, 4) DEFCMP(cmppd, "cmppd", v2df, 5)
DEFCMP(cmppd, "cmppd", v2df, 6) DEFCMP(cmppd, "cmppd", v2df, 7)
/* ---- the single-precision compares --------------------------------------- */

static v4sf FA __attribute__((aligned(16))) = {1.5f, -2.25f, 0.0f, 4.0f};
static v4sf FB __attribute__((aligned(16))) = {3.0f, 4.5f, 1.0f, -4.0f};
static v4sf FN __attribute__((aligned(16))) = {__builtin_nanf(""), 2.0f, 0.0f, 1.0f};
static v4sf RF __attribute__((aligned(16)));

static void rec_f(const char *tag, v4sf r) { RF = r; obytes(tag, &RF, 16); }

#define DEFCMPF(fn, insn, p)                                                  \
static void fn##p(void)                                                       \
{                                                                             \
    v4sf a = FA, b = FB;                                                      \
    __asm__ volatile (insn " $" #p ", %1, %0" : "+x"(a) : "x"(b));            \
    rec_f(#fn #p, a);                                                         \
    b = FN;                                                                   \
    __asm__ volatile (insn " $" #p ", %1, %0" : "+x"(a) : "x"(b));            \
    rec_f(#fn #p "_n", a);                                                    \
}

DEFCMPF(cmpss, "cmpss", 0) DEFCMPF(cmpss, "cmpss", 1)
DEFCMPF(cmpss, "cmpss", 2) DEFCMPF(cmpss, "cmpss", 3)
DEFCMPF(cmpss, "cmpss", 4) DEFCMPF(cmpss, "cmpss", 5)
DEFCMPF(cmpss, "cmpss", 6) DEFCMPF(cmpss, "cmpss", 7)
DEFCMPF(cmpps, "cmpps", 0) DEFCMPF(cmpps, "cmpps", 1)
DEFCMPF(cmpps, "cmpps", 2) DEFCMPF(cmpps, "cmpps", 3)
DEFCMPF(cmpps, "cmpps", 4) DEFCMPF(cmpps, "cmpps", 5)
DEFCMPF(cmpps, "cmpps", 6) DEFCMPF(cmpps, "cmpps", 7)

void _start(void)
{
    /* gcc spills v2df temporaries to the stack with aligned stores, and the
     * kernel enters the entry point with %rsp 16-byte aligned but no call: the
     * prologue's `sub` that makes room for those spills would leave it
     * misaligned. Realign here, before anything uses the stack. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");
    unpcklpd_r(); unpckhpd_r(); unpcklpd_m(); unpckhpd_m();
    psubd_r(); psubd_m();
    punpcklbw_r(); punpckhbw_r(); punpckhbw_m();
    punpckhwd_r(); punpckhwd_m();
    pcmpgtw_r(); pcmpgtw_m();
    andps_r(); andps_m(); andpd_r(); andpd_m();
    andnps_r(); andnps_m(); andnpd_r(); andnpd_m();
    orps_r(); orps_m(); orpd_r(); orpd_m();
    cmpsd0(); cmpsd1(); cmpsd2(); cmpsd3();
    cmpsd4(); cmpsd5(); cmpsd6(); cmpsd7();
    cmpsd1_mem();
    cmppd0(); cmppd1(); cmppd2(); cmppd3();
    cmppd4(); cmppd5(); cmppd6(); cmppd7();
    cmpss0(); cmpss1(); cmpss2(); cmpss3();
    cmpss4(); cmpss5(); cmpss6(); cmpss7();
    cmpps0(); cmpps1(); cmpps2(); cmpps3();
    cmpps4(); cmpps5(); cmpps6(); cmpps7();
    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
