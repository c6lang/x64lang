/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ssecvt2.c -- the packed double <-> integer conversions 0f e6: cvttpd2dq, cvtpd2dq\n * and cvtdq2pd.
 *
 * cvttpd2dq (66 0f e6) truncates toward zero and cvtpd2dq (f2 0f e6) rounds\n
 * per MXCSR.RC in the reset nearest-even mode; both write two 32-bit integers\n
 * into the low 64 bits of the destination and zero the upper 64. A NaN, an\n
 * infinity or a value past the signed 32-bit range becomes the integer\n
 * indefinite 0x80000000, which is a different bit pattern from -2147483648's\n
 * truncation only in how it is reached. cvtdq2pd (f3 0f e6) widens two 32-bit\n
 * integers to two doubles and takes an m64 operand, which unlike the packed\n
 * m128 forms needs no alignment (probed on the host).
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

static v2df D1 __attribute__((aligned(16))) = {3.9, -3.9};
static v2df D2 __attribute__((aligned(16))) = {2.5, 3.5};
static v2df D3 __attribute__((aligned(16))) = {1e30, -1e30};
static v2df D4 __attribute__((aligned(16))) = {__builtin_nan(""), 1.0};
static v2df D5 __attribute__((aligned(16))) = {2147483647.6, -2147483648.6};
static v2df D6 __attribute__((aligned(16))) = {2147483647.4, 1.0};
static v2df R __attribute__((aligned(16)));

static void rec(const char *tag, v2df r) { R = r; obytes(tag, &R, 16); }

#define TRUNC(fn, tag, g)                                                     \
static void fn(void)                                                          \
{                                                                             \
    v2df a = g;                                                               \
    __asm__ volatile ("cvttpd2dq %1, %0" : "+x"(a) : "x"(a));                 \
    rec(tag, a);                                                              \
}
#define ROUND(fn, tag, g)                                                     \
static void fn(void)                                                          \
{                                                                             \
    v2df a = g;                                                               \
    __asm__ volatile ("cvtpd2dq %1, %0" : "+x"(a) : "x"(a));                 \
    rec(tag, a);                                                              \
}

TRUNC(trunc1, "cvttpd2dq_39", D1)
TRUNC(trunc2, "cvttpd2dq_25", D2)
TRUNC(trunc3, "cvttpd2dq_big", D3)
TRUNC(trunc4, "cvttpd2dq_nan", D4)
TRUNC(trunc5, "cvttpd2dq_lim", D5)
ROUND(round1, "cvtpd2dq_39", D1)
ROUND(round2, "cvtpd2dq_25", D2)
ROUND(round3, "cvtpd2dq_nan", D4)
ROUND(round4, "cvtpd2dq_lim", D5)
ROUND(round5, "cvtpd2dq_hi", D6)

static void trunc_mem(void)
{
    v2df a = D1;
    __asm__ volatile ("cvttpd2dq %1, %0" : "+x"(a) : "m"(D1));
    rec("cvttpd2dq_mem", a);
}
static void round_mem(void)
{
    v2df a = D1;
    __asm__ volatile ("cvtpd2dq %1, %0" : "+x"(a) : "m"(D1));
    rec("cvtpd2dq_mem", a);
}

/* cvtdq2pd: two 32-bit integers to two doubles, m64 and register forms. */
static long long I1 = 0x0000000700000007LL;
static long long I2 = 0x8000000080000000LL;

static void dq2pd_r(void)
{
    v2df a = D1;
    v2df b = D1;
    __asm__ volatile ("cvtdq2pd %1, %0" : "+x"(a) : "x"(b));
    rec("cvtdq2pd_r", a);
}
static void dq2pd_m(void)
{
    v2df a = D1;
    __asm__ volatile ("cvtdq2pd %1, %0" : "+x"(a) : "m"(I1));
    rec("cvtdq2pd_7", a);
}
static void dq2pd_neg(void)
{
    v2df a = D1;
    __asm__ volatile ("cvtdq2pd %1, %0" : "+x"(a) : "m"(I2));
    rec("cvtdq2pd_min", a);
}

void _start(void)
{
    /* gcc spills vector temporaries with aligned stores, and the kernel enters
     * the entry point with %rsp aligned but no call, so the prologue's own
     * `sub` would leave it misaligned. Realign before anything uses it. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");
    trunc1(); trunc2(); trunc3(); trunc4(); trunc5();
    round1(); round2(); round3(); round4(); round5();
    trunc_mem(); round_mem();
    dq2pd_r(); dq2pd_m(); dq2pd_neg();
    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
