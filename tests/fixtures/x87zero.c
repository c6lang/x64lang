/* SPDX-License-Identifier: MIT */
/* x87zero.c -- every way an x87 arithmetic result can be zero, checked for the
 * *canonical* zero encoding.
 *
 * An x87 value is (sign, exponent field, 64-bit significand) and zero has
 * exactly one representation: exponent field 0 and significand 0, with only the
 * sign free (IEEE -0.0). A result that keeps the scale it was computed at --
 * 0 * 1e9 with the exponent field left at 0x401c - 0x3fff = 29 -- is an
 * *unnormal* zero: the special encoding fcomi/fucomi compare unequal to zero,
 * fdiv turns into #IA and fistp converts to the integer indefinite. musl's
 * fmt_fp digit loop is `y = (y - trunc(y)) * 1e9; while (y != 0) *big++ =
 * trunc(y)`; with an unnormal zero the comparison never becomes equal and the
 * loop writes past the buffer, which is the crash this fixture exists for.
 *
 * Each case below is the pair (f80 raw bytes, fucomi-against-+0 verdict, fistp
 * value). The fixture asserts the encoding itself -- exponent field 0, sign
 * preserved -- and the two consequences, and it prints the same record the
 * native run of this ELF prints, so tests/run.sh compares the model against the
 * real FPU byte for byte and tests/x87zero.mjs asserts the canonical encoding
 * under node alone.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static unsigned char obuf[2048];
static unsigned int olen = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf),
                        "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void och(unsigned char c)
{
    if (olen + 1 >= sizeof(obuf))
        oflush();
    obuf[olen++] = c;
}

static void ostr(const char *s)
{
    while (*s != 0)
        och((unsigned char)*s++);
}

static void ohex(unsigned long long v, int digits)
{
    int i = digits - 1;
    while (i >= 0) {
        unsigned d = (unsigned)((v >> (i * 4)) & 0xf);
        och((unsigned char)(d < 10 ? '0' + d : 'a' + d - 10));
        i--;
    }
}

static void odec(long long v)
{
    char tmp[24];
    int n = 0;
    unsigned long long u = v < 0 ? (unsigned long long)(-v) : (unsigned long long)v;
    if (v < 0)
        och('-');
    do {
        tmp[n++] = (char)('0' + (int)(u % 10));
        u /= 10;
    } while (u != 0);
    while (n > 0)
        och((unsigned char)tmp[--n]);
}

/* The raw f80 a store produced: the 64-bit significand and the sign/exponent
 * word, in the layout fstpt writes them. */
struct f80 {
    unsigned long long mant;
    unsigned short se;
};

/* fucomi against +0: does the model say the value equals zero? The compare
 * leaves its verdict in EFLAGS (the x87 status word has C0/C2/C3, not ZF), so
 * the answer is read back with sete -- exactly the bit a guest `jne` branches
 * on, and the condition musl's fmt_fp loop tests after its own fnstsw. */
static int cmp_zero(struct f80 *v)
{
    unsigned char eq = 0;
    __asm__ volatile ("fldt %1\n\t"
                      "fldz\n\t"
                      "fucomip %%st(1), %%st(0)\n\t"
                      "fstp %%st(0)\n\t"
                      "sete %0"
                      : "=q"(eq)
                      : "m"(*v)
                      : "cc", "st", "st(1)");
    return eq;
}

/* fistp of the value: the integer the model's conversion produces. The
 * integer indefinite is 0x8000000000000000. */
static long long fist_of(struct f80 *v)
{
    long long out = 0;
    __asm__ volatile ("fldt %1\n\t"
                      "fistpll %0"
                      : "=m"(out)
                      : "m"(*v)
                      : "st");
    return out;
}

static int failures = 0;

/* One case: print the record, then assert the canonical zero encoding and the
 * two consequences the guest depends on. */
static void case_zero(const char *name, struct f80 *v)
{
    int exp = (int)(v->se & 0x7fff);
    int eq = cmp_zero(v);
    long long fi = fist_of(v);

    ostr(name);
    ostr(" se=");
    ohex(v->se, 4);
    ostr(" mant=");
    ohex(v->mant, 16);
    ostr(" eq0=");
    odec(eq);
    ostr(" fist=");
    odec(fi);
    ostr("\n");

    if (v->mant != 0 || exp != 0) {
        ostr("FAIL: not a canonical zero\n");
        failures++;
    }
    if (eq != 1) {
        ostr("FAIL: fucomi says the zero is not equal to +0\n");
        failures++;
    }
    if (fi != 0) {
        ostr("FAIL: fistp of the zero is not 0\n");
        failures++;
    }
}

/* The musl fmt_fp digit loop, driven by the model: `y = (y - trunc(y)) * 1e9`
 * and the `while (y != 0)` that follows it. The count is what used to be
 * unbounded -- with an unnormal zero the compare never equals +0, so the loop
 * keeps writing digits past the buffer. A canonical zero ends it at once. */
static int fmt_fp_rounds(double y, double scale)
{
    int rounds = 0;
    struct f80 z;
    while (rounds <= 6) {
        __asm__ volatile ("fldl %1\n\t"
                          "fld %%st(0)\n\t"
                          "frndint\n\t"
                          "fsubp %%st, %%st(1)\n\t"
                          "fmull %2\n\t"
                          "fstpt %0"
                          : "=m"(z)
                          : "m"(y), "m"(scale)
                          : "st", "st(1)");
        if (cmp_zero(&z) == 1)
            return rounds;            /* y == 0: the loop ends here */
        rounds++;
        /* the next y is the value just computed */
        __asm__ volatile ("fldt %1\n\tfstpl %0" : "=m"(y) : "m"(z) : "st");
    }
    ostr("FAIL: the digit loop does not terminate: se=");
    ohex(z.se, 4);
    ostr(" mant=");
    ohex(z.mant, 16);
    ostr("\n");
    failures++;
    return rounds;
}

__attribute__((used)) void _start(void)
{
    static const double big = 1e9;
    static const double zero = 0.0;
    static const double negzero = -0.0;
    static const double five = 5.0;
    static const double frac = 2.75;
    struct f80 r;

    /* ---- 0.0 * 1e9: the shape that produced exponent 29 ---- */
    __asm__ volatile ("fldz\n\t"
                      "fmull %1\n\t"
                      "fstpt %0"
                      : "=m"(r)
                      : "m"(big)
                      : "st");
    case_zero("mul_zero_big", &r);

    /* ---- -0.0 * 1e9: the sign survives, the exponent is still 0 ---- */
    __asm__ volatile ("fldl %1\n\t"
                      "fmull %2\n\t"
                      "fstpt %0"
                      : "=m"(r)
                      : "m"(negzero), "m"(big)
                      : "st");
    case_zero("mul_negzero_big", &r);
    if (((r.se >> 15) & 1) != 1) {
        ostr("FAIL: -0.0 lost its sign\n");
        failures++;
    }

    /* ---- x - trunc(x) for an integer-valued x, then * 1e9 ---- */
    __asm__ volatile ("fldl %1\n\t"
                      "fld %%st(0)\n\t"
                      "frndint\n\t"
                      "fsubp %%st, %%st(1)\n\t"
                      "fmull %2\n\t"
                      "fstpt %0"
                      : "=m"(r)
                      : "m"(five), "m"(big)
                      : "st", "st(1)");
    case_zero("frac_of_int_times_big", &r);

    /* ---- the same for a non-integer x: the fraction is 0.75, not zero ---- */
    __asm__ volatile ("fldl %1\n\t"
                      "fld %%st(0)\n\t"
                      "frndint\n\t"
                      "fsubp %%st, %%st(1)\n\t"
                      "fmull %2\n\t"
                      "fstpt %0"
                      : "=m"(r)
                      : "m"(frac), "m"(big)
                      : "st", "st(1)");
    if (r.mant == 0 || (r.se & 0x7fff) == 0) {
        ostr("FAIL: 0.75 * 1e9 must not be zero\n");
        failures++;
    } else {
        ostr("frac_of_frac_times_big se=");
        ohex(r.se, 4);
        ostr(" mant=");
        ohex(r.mant, 16);
        ostr(" nonzero\n");
    }

    /* ---- the plain zeros: +0 and -0 through a load/store ---- */
    __asm__ volatile ("fldz\n\tfstpt %0" : "=m"(r) : : "st");
    case_zero("load_poszero", &r);
    __asm__ volatile ("fldl %1\n\tfstpt %0" : "=m"(r) : "m"(negzero) : "st");
    case_zero("load_negzero", &r);

    /* ---- 0 + 0 and 0 / 1e9, the other two arithmetic producers ---- */
    __asm__ volatile ("fldz\n\tfldz\n\tfaddp %%st, %%st(1)\n\tfstpt %0"
                      : "=m"(r) : : "st", "st(1)");
    case_zero("add_zero_zero", &r);
    __asm__ volatile ("fldz\n\tfdivl %1\n\tfstpt %0"
                      : "=m"(r) : "m"(big) : "st");
    case_zero("div_zero_big", &r);
    /* 1e9 / 1e9 = 1, a control: the normal path is untouched */
    __asm__ volatile ("fldl %1\n\tfdivl %1\n\tfstpt %0"
                      : "=m"(r) : "m"(big) : "st");
    if ((r.se & 0x7fff) != 0x3fff || r.mant != 0x8000000000000000ull) {
        ostr("FAIL: 1e9 / 1e9 is not exactly 1\n");
        failures++;
    } else {
        ostr("div_big_big se=");
        ohex(r.se, 4);
        ostr(" mant=");
        ohex(r.mant, 16);
        ostr(" one\n");
    }

    /* ---- the fmt_fp digit loop itself, two y values ---- */
    ostr("fmt_fp_rounds(0.0)=");
    odec(fmt_fp_rounds(zero, big));
    ostr("\n");
    ostr("fmt_fp_rounds(5.0)=");
    odec(fmt_fp_rounds(five, big));
    ostr("\n");
    ostr("fmt_fp_rounds(0.5)=");
    odec(fmt_fp_rounds(0.5, big));
    ostr("\n");

    ostr(failures == 0 ? "PASS: x87 zero canonical\n"
                       : "FAIL: x87 zero canonical\n");
    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(failures != 0))
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}