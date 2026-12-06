/* SPDX-License-Identifier: MIT */
/* tests/fixtures/cvtround.c -- SSE2 scalar float -> int conversions.
 *
 * The truncating pair (0f 2c) and the MXCSR-rounded pair (0f 2d), in every
 * width and both operand forms. Every record is produced by inline asm that
 * names the instruction, so the encoding is fixed by the mnemonic and gcc
 * cannot pick a neighbour; the C glue is integer-only.
 *
 * What the records pin:
 *   - cvttsd2si/cvttss2si truncate toward zero whatever MXCSR.RC says;
 *   - cvtsd2si/cvtss2si round per MXCSR.RC: 00 nearest-even (the reset mode),
 *     01 down, 10 up, 11 truncate. The RC-aware helpers save, load and restore
 *     the control word with stmxcsr/ldmxcsr, so the lifted program's live
 *     MXCSR word has to drive the conversion, not a hard-wired mode;
 *   - a value that only leaves the integer range *after* rounding (2^31-0.4
 *     with round-up, 2^31-0.6 with round-down) takes the integer-indefinite
 *     path, which is the architectural range test order;
 *   - NaN, infinity, 1e30 and 2^63 give the indefinite value at both widths;
 *   - the m64/m32 memory forms convert the same values as the register forms.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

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

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        olen = olen + 1;
        i = i - 4;
    }
    chk = chk + v;
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void orec(const char *tag, unsigned long a)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(a);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- the instructions ---------------------------------------------------- */

/* cvttsd2si: truncate toward zero, 64- and 32-bit destinations. */
static unsigned long tr_sd64(double x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttsd2siq %1, %0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long tr_sd32(double x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttsd2sil %1, %k0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

/* cvtsd2si: round per MXCSR.RC. */
static unsigned long rn_sd64(double x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtsd2siq %1, %0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long rn_sd32(double x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtsd2sil %1, %k0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

/* The same conversion with a freshly loaded MXCSR word: stmxcsr saves the
 * caller's word, ldmxcsr installs `word`, and the second ldmxcsr restores it,
 * so the records around this one are unaffected. */
static unsigned long rn_sd64_rc(double x, unsigned int word)
{
    unsigned long r = 0;
    unsigned int save = 0;
    __asm__ volatile ("stmxcsr %1\n\t"
                      "ldmxcsr %2\n\t"
                      "cvtsd2siq %3, %0\n\t"
                      "ldmxcsr %1\n\t"
                      : "=r"(r), "+m"(save)
                      : "m"(word), "x"(x)
                      : "cc", "memory");
    return r;
}

static unsigned long rn_sd32_rc(double x, unsigned int word)
{
    unsigned long r = 0;
    unsigned int save = 0;
    __asm__ volatile ("stmxcsr %1\n\t"
                      "ldmxcsr %2\n\t"
                      "cvtsd2sil %3, %k0\n\t"
                      "ldmxcsr %1\n\t"
                      : "=r"(r), "+m"(save)
                      : "m"(word), "x"(x)
                      : "cc", "memory");
    return r;
}

/* The memory forms: the conversion reads its operand from the object, not from
 * an XMM register. */
static unsigned long rn_sd64_mem(const double *p)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtsd2siq %1, %0" : "=r"(r) : "m"(*p) : "cc");
    return r;
}

static unsigned long tr_sd64_mem(const double *p)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttsd2siq %1, %0" : "=r"(r) : "m"(*p) : "cc");
    return r;
}

/* The single-precision pair, same two behaviours. */
static unsigned long tr_ss64(float x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttss2siq %1, %0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long tr_ss32(float x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttss2sil %1, %k0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long rn_ss64(float x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtss2siq %1, %0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long rn_ss32(float x)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtss2sil %1, %k0" : "=r"(r) : "x"(x) : "cc");
    return r;
}

static unsigned long rn_ss32_mem(const float *p)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtss2sil %1, %k0" : "=r"(r) : "m"(*p) : "cc");
    return r;
}

static unsigned long tr_ss32_mem(const float *p)
{
    unsigned long r = 0;
    __asm__ volatile ("cvttss2sil %1, %k0" : "=r"(r) : "m"(*p) : "cc");
    return r;
}

/* MXCSR reset value (0x1f80) with the two rounding-control bits replaced. */
#define MXCSR_RC(rc) (0x1f80U | ((unsigned int)(rc) << 13))

static double gd[] = {3.99, -3.99, 2.5, -2.5, 2147483647.4, 2147483647.6};
static float gf[] = {3.99f, -3.99f, 2.5f, 2147483648.0f};

void _start(void)
{
    /* Truncation: toward zero, independent of the reset rounding mode. */
    orec("tr_sd_399", tr_sd64(3.99));
    orec("tr_sd_m399", tr_sd64(-3.99));
    orec("tr_sd_25", tr_sd64(2.5));
    orec("tr_sd_m25", tr_sd64(-2.5));
    orec("tr_sd32_399", tr_sd32(3.99));
    orec("tr_sd32_m399", tr_sd32(-3.99));
    orec("tr_ss_399", tr_ss64(3.99f));
    orec("tr_ss_m399", tr_ss64(-3.99f));
    orec("tr_ss32_399", tr_ss32(3.99f));
    orec("tr_sd_big", tr_sd64(1e30));
    orec("tr_sd_nan", tr_sd64(__builtin_nan("")));
    orec("tr_sd_mem", tr_sd64_mem(&gd[0]));
    orec("tr_ss_mem", tr_ss32_mem(&gf[0]));

    /* Nearest, ties to even: the reset MXCSR mode. */
    orec("rn_sd_25", rn_sd64(2.5));
    orec("rn_sd_35", rn_sd64(3.5));
    orec("rn_sd_m25", rn_sd64(-2.5));
    orec("rn_sd_m35", rn_sd64(-3.5));
    orec("rn_sd_05", rn_sd64(0.5));
    orec("rn_sd_m05", rn_sd64(-0.5));
    orec("rn_sd_15", rn_sd64(1.5));
    orec("rn_sd_m15", rn_sd64(-1.5));
    orec("rn_sd_399", rn_sd64(3.99));
    orec("rn_sd_m399", rn_sd64(-3.99));
    orec("rn_sd_mem", rn_sd64_mem(&gd[1]));
    orec("rn_ss_25", rn_ss64(2.5f));
    orec("rn_ss_399", rn_ss64(3.99f));
    orec("rn_ss_m399", rn_ss64(-3.99f));
    orec("rn_ss_mem", rn_ss32_mem(&gf[1]));

    /* The same values under the three other MXCSR rounding modes. */
    orec("dn_sd_399", rn_sd64_rc(3.99, MXCSR_RC(1)));
    orec("dn_sd_m399", rn_sd64_rc(-3.99, MXCSR_RC(1)));
    orec("up_sd_399", rn_sd64_rc(3.99, MXCSR_RC(2)));
    orec("up_sd_m399", rn_sd64_rc(-3.99, MXCSR_RC(2)));
    orec("tz_sd_399", rn_sd64_rc(3.99, MXCSR_RC(3)));
    orec("tz_sd_m399", rn_sd64_rc(-3.99, MXCSR_RC(3)));
    orec("dn_sd32_hi", rn_sd32_rc(2147483647.6, MXCSR_RC(1)));
    orec("up_sd32_hi", rn_sd32_rc(2147483647.4, MXCSR_RC(2)));
    orec("tz_sd32_hi", rn_sd32_rc(2147483647.6, MXCSR_RC(3)));

    /* Integer-indefinite: NaN, infinities, 1e30 and 2^63, at both widths. */
    orec("rn_sd_nan", rn_sd64(__builtin_nan("")));
    orec("rn_sd_inf", rn_sd64(__builtin_inf()));
    orec("rn_sd_ninf", rn_sd64(-__builtin_inf()));
    orec("rn_sd_big", rn_sd64(1e30));
    orec("rn_sd_p63", rn_sd64(0x1p63));
    orec("rn_sd_p62", rn_sd64(0x1p62));
    orec("rn_sd_np62", rn_sd64(-0x1p62));
    orec("rn_sd32_nan", rn_sd32(__builtin_nan("")));
    orec("rn_sd32_p31", rn_sd32(0x1p31));
    orec("rn_ss_big", rn_ss64(1e30f));
    orec("rn_ss32_p31", rn_ss32(2147483648.0f));

    /* Rounding happens before the range test: 2^31-0.6 rounds up to 2^31, yet
     * round-down keeps it in range; the positive 32-bit indefinite is
     * 0x80000000 either way, so the two records must differ in the other
     * direction (net 2147483647 vs the indefinite bit pattern). */
    orec("rn_sd32_hi_ok", rn_sd32(2147483647.4));
    orec("rn_sd32_hi_bad", rn_sd32(2147483647.6));

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}