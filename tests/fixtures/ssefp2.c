/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ssefp2.c -- packed and scalar floating-point arithmetic, square roots, min/max and\n * shufps.
 *
 * Every instruction here is an exact IEEE-754 operation on its lanes, so the\n
 * lifted program must reproduce the native bit patterns exactly:\n
 *   - add/sub/mul/div in all four widths, register and aligned-m128 forms;\n
 *   - the square roots (0f 51): sqrtps/sqrtpd write the whole register,\n
 *     sqrtss/sqrtsd replace lane 0 and keep the destination's upper bits;\n
 *   - min/max (0f 5d/0f 5f): the second operand is returned when the\n
 *     comparison is false, which is how a NaN operand and an equal +0/-0 pair\n
 *     come out, so those rows pin the select rather than a host fmin;\n
 *   - shufps with four different masks: two bits per lane, lanes 0-1 from the\n
 *     destination and lanes 2-3 from the source.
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

static v2df DA __attribute__((aligned(16))) = {1.5, -3.0};
static v2df DB __attribute__((aligned(16))) = {2.25, 0.5};
static v2df SQ __attribute__((aligned(16))) = {2.0, 0.25};
static v2df VNAN __attribute__((aligned(16))) = {__builtin_nan(""), 1.0};
static v2df VZP __attribute__((aligned(16))) = {0.0, 0.0};
static v2df VZN __attribute__((aligned(16))) = {-0.0, -0.0};
static double SD = 2.0;
static double SNAN = __builtin_nan("");
static double SZP = 0.0;
static double SZN = -0.0;

static v4sf FA __attribute__((aligned(16))) = {1.5f, -3.0f, 1024.0f, 7.0f};
static v4sf FB __attribute__((aligned(16))) = {2.25f, 0.5f, 1024.0f, 0.0f};
static v4sf FSQ __attribute__((aligned(16))) = {2.0f, 0.25f, 1e30f, 0.0f};
static float SF = 2.0f;

static v2df R __attribute__((aligned(16)));
static v4sf RF __attribute__((aligned(16)));

static void rec_v(const char *tag, v2df r) { R = r; obytes(tag, &R, 16); }
static void rec_f(const char *tag, v4sf r) { RF = r; obytes(tag, &RF, 16); }

/* ---- add/sub/mul/div: register and memory forms -------------------------- */

#define FPOP(fn, insn, ty, rec, set, glob)                                    \
static void fn##_r(void)                                                      \
{                                                                             \
    ty a = set, b = glob;                                                     \
    __asm__ volatile (insn " %1, %0" : "+x"(a) : "x"(b));                     \
    rec(#fn "_r", a);                                                         \
}                                                                             \
static void fn##_m(void)                                                      \
{                                                                             \
    ty a = set;                                                               \
    __asm__ volatile (insn " %1, %0" : "+x"(a) : "m"(glob));                  \
    rec(#fn "_m", a);                                                         \
}

FPOP(addps, "addps", v4sf, rec_f, FA, FB)
FPOP(subps, "subps", v4sf, rec_f, FA, FB)
FPOP(mulps, "mulps", v4sf, rec_f, FA, FB)
FPOP(divps, "divps", v4sf, rec_f, FA, FB)
FPOP(addpd, "addpd", v2df, rec_v, DA, DB)
FPOP(subpd, "subpd", v2df, rec_v, DA, DB)
FPOP(mulpd, "mulpd", v2df, rec_v, DA, DB)
FPOP(divpd, "divpd", v2df, rec_v, DA, DB)

/* ---- square roots -------------------------------------------------------- */

FPOP(sqrtps, "sqrtps", v4sf, rec_f, FSQ, FSQ)
FPOP(sqrtpd, "sqrtpd", v2df, rec_v, SQ, SQ)

static void sqrtss_r(void)
{
    v4sf a = FA;
    float b = SF;
    __asm__ volatile ("sqrtss %1, %0" : "+x"(a) : "x"(b));
    rec_f("sqrtss_r", a);
}
static void sqrtss_m(void)
{
    v4sf a = FA;
    __asm__ volatile ("sqrtss %1, %0" : "+x"(a) : "m"(SF));
    rec_f("sqrtss_m", a);
}
static void sqrtsd_r(void)
{
    v2df a = DA;
    double b = SD;
    __asm__ volatile ("sqrtsd %1, %0" : "+x"(a) : "x"(b));
    rec_v("sqrtsd_r", a);
}
static void sqrtsd_m(void)
{
    v2df a = DA;
    __asm__ volatile ("sqrtsd %1, %0" : "+x"(a) : "m"(SD));
    rec_v("sqrtsd_m", a);
}

/* ---- min/max: ordered, unordered, equal and the two zeros ---------------- */

#define MINMAX(fn, insn, ty, rec, dst0, src0, tag)                            \
static void fn(void)                                                          \
{                                                                             \
    ty a = dst0, b = src0;                                                    \
    __asm__ volatile (insn " %1, %0" : "+x"(a) : "x"(b));                     \
    rec(tag, a);                                                              \
}

MINMAX(minpd_ord, "minpd", v2df, rec_v, DB, DA, "minpd_ord")
MINMAX(maxpd_ord, "maxpd", v2df, rec_v, DB, DA, "maxpd_ord")
MINMAX(minps_ord, "minps", v4sf, rec_f, FB, FA, "minps_ord")
MINMAX(maxps_ord, "maxps", v4sf, rec_f, FB, FA, "maxps_ord")
MINMAX(minpd_nan_src, "minpd", v2df, rec_v, DA, VNAN, "minpd_nan_src")
MINMAX(maxpd_nan_src, "maxpd", v2df, rec_v, DA, VNAN, "maxpd_nan_src")
MINMAX(minpd_nan_dst, "minpd", v2df, rec_v, VNAN, DA, "minpd_nan_dst")
MINMAX(maxpd_nan_dst, "maxpd", v2df, rec_v, VNAN, DA, "maxpd_nan_dst")
MINMAX(maxpd_zp_zn, "maxpd", v2df, rec_v, VZP, VZN, "maxpd_zp_zn")
MINMAX(minpd_zp_zn, "minpd", v2df, rec_v, VZP, VZN, "minpd_zp_zn")
MINMAX(maxpd_mem, "maxpd", v2df, rec_v, DA, DB, "maxpd_mem")
MINMAX(minps_mem, "minps", v4sf, rec_f, FA, FB, "minps_mem")

static void minsd_nan_src(void)
{
    v2df a = DA;
    double b = SNAN;
    __asm__ volatile ("minsd %1, %0" : "+x"(a) : "x"(b));
    rec_v("minsd_nan_src", a);
}
static void maxsd_nan_dst(void)
{
    v2df a = VNAN;
    double b = 1.0;
    __asm__ volatile ("maxsd %1, %0" : "+x"(a) : "x"(b));
    rec_v("maxsd_nan_dst", a);
}
static void maxsd_zeros(void)
{
    v2df a = VZP;
    double b = SZN;
    __asm__ volatile ("maxsd %1, %0" : "+x"(a) : "x"(b));
    rec_v("maxsd_zeros", a);
}
static void minsd_zeros(void)
{
    v2df a = VZP;
    double b = SZN;
    __asm__ volatile ("minsd %1, %0" : "+x"(a) : "x"(b));
    rec_v("minsd_zeros", a);
}
static void maxss_nan_src(void)
{
    v4sf a = FA;
    float b = __builtin_nanf("");
    __asm__ volatile ("maxss %1, %0" : "+x"(a) : "x"(b));
    rec_f("maxss_nan_src", a);
}
static void minss_mem(void)
{
    v4sf a = FA;
    __asm__ volatile ("minss %1, %0" : "+x"(a) : "m"(SF));
    rec_f("minss_mem", a);
}
static void maxss_mem(void)
{
    v4sf a = FA;
    __asm__ volatile ("maxss %1, %0" : "+x"(a) : "m"(SF));
    rec_f("maxss_mem", a);
}

/* ---- shufps: four masks, register and memory forms ----------------------- */

static void shufps_1b(void)
{
    v4sf a = FA, b = FB;
    __asm__ volatile ("shufps $0x1b, %1, %0" : "+x"(a) : "x"(b));
    rec_f("shufps_1b", a);
}
static void shufps_e4(void)
{
    v4sf a = FA, b = FB;
    __asm__ volatile ("shufps $0xe4, %1, %0" : "+x"(a) : "x"(b));
    rec_f("shufps_e4", a);
}
static void shufps_00(void)
{
    v4sf a = FA, b = FB;
    __asm__ volatile ("shufps $0x00, %1, %0" : "+x"(a) : "x"(b));
    rec_f("shufps_00", a);
}
static void shufps_ff(void)
{
    v4sf a = FA, b = FB;
    __asm__ volatile ("shufps $0xff, %1, %0" : "+x"(a) : "x"(b));
    rec_f("shufps_ff", a);
}
static void shufps_mem(void)
{
    v4sf a = FA;
    __asm__ volatile ("shufps $0x93, %1, %0" : "+x"(a) : "m"(FB));
    rec_f("shufps_mem", a);
}

void _start(void)
{
    /* gcc spills vector temporaries with aligned stores, and the kernel enters
     * the entry point with %rsp aligned but no call, so the prologue's own
     * `sub` would leave it misaligned. Realign before anything uses it. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");
    addps_r(); addps_m(); subps_r(); subps_m();
    mulps_r(); mulps_m(); divps_r(); divps_m();
    addpd_r(); addpd_m(); subpd_r(); subpd_m();
    mulpd_r(); mulpd_m(); divpd_r(); divpd_m();
    sqrtps_r(); sqrtps_m(); sqrtpd_r(); sqrtpd_m();
    sqrtss_r(); sqrtss_m(); sqrtsd_r(); sqrtsd_m();
    minpd_ord(); maxpd_ord(); minps_ord(); maxps_ord();
    minpd_nan_src(); maxpd_nan_src(); minpd_nan_dst(); maxpd_nan_dst();
    maxpd_zp_zn(); minpd_zp_zn(); maxpd_mem(); minps_mem();
    minsd_nan_src(); maxsd_nan_dst(); maxsd_zeros(); minsd_zeros();
    maxss_nan_src(); minss_mem(); maxss_mem();
    shufps_1b(); shufps_e4(); shufps_00(); shufps_ff(); shufps_mem();
    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
