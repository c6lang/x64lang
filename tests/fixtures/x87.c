/* SPDX-License-Identifier: MIT */
/* tests/fixtures/x87.c — the x87 forms the lifter models, on real code.
 *
 * The lifter models exactly the x87 forms a survey of the 7.6 MiB uya-agent
 * found (see x64.decode's enum X87Op) and no others. This fixture is the
 * other half of that contract: every modelled encoding is executed here on
 * the surveyed host, its *observable* state is printed, and the lifted
 * program must print the same bytes. Nothing is compared against a written
 * expectation -- the native run is the reference, so a wrong model cannot be
 * "fixed" by editing a table.
 *
 * The fixture therefore uses only modelled instructions: there is no fninit
 * in the surveyed binary, so the "reset" here is a hand-built environment
 * loaded with fldenv (cw 037f, sw 0000, tw ffff), which is the same state
 * fninit would leave in the three words the model carries.
 *
 * What is printed is what a guest can actually observe:
 *   - the environment (cw, sw with TOP, and the tag word) through fnstenv;
 *   - the control word through fnstcw, and its masking rule through fldcw;
 *   - the status word through fnstsw %ax, including IE/DE/SF;
 *   - the 80-bit payloads through fstpt, as (mantissa, sign/exponent) pairs,
 *     so an identity fldt/fstpt proves the model kept all 80 bits and a
 *     rounding or narrowing lifter cannot pass;
 *   - `fxam`'s C0..C3 through the status word, for every class including
 *     empty;
 *   - `fucomi`/`fucomip`'s CF/ZF/PF through setcc (captured in the same asm
 *     block as the compare, since nothing may run between them), and the
 *     IE/DE/SF they add to the status word;
 *   - the fxsave image's header, mxcsr fields, eight payload slots and the
 *     untouched 416..511 tail; fxrstor's restored state.
 *
 * Deliberately *not* printed: the fxsave FIP/FDP/FOP fields (they name the
 * last x87 instruction, which the model does not track and writes as zero)
 * and the fxsave XMM slots (the model's XMM state starts zeroed while the
 * native process has whatever the loader left, so they are not a property of
 * the instruction). Those are the two documented gaps in docs/semantics.md.
 *
 * Every payload slot is made deterministic before it is read: FNINIT does not
 * clear the data registers on hardware and the model starts them at zero, so
 * a register that no case wrote would differ between the two runs. Cases push
 * the values they read back, and the fxsave case primes all eight registers
 * first (eight pushes, then one pop, which leaves a rotation of the primed
 * values that only a stack indexed through TOP reproduces).
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

static char obuf[256];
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

static void orec(const char *tag, unsigned long a, unsigned long b)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(a);
    ohex(b);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- 80-bit payload scratch ---------------------------------------------
 *
 * x87 memory operands are 10 bytes, and the whole point of the model is that
 * those ten bytes survive a load/store unchanged, so the fixture keeps them in
 * a byte array and moves them in and out with fldt/fstpt only.
 */
static unsigned char vbuf[10] = {0};

static void setv(unsigned long mant, unsigned int se)
{
    int i = 0;
    while (i < 8) {
        vbuf[i] = (unsigned char)((mant >> (8 * i)) & 0xffUL);
        i = i + 1;
    }
    vbuf[8] = (unsigned char)(se & 0xffU);
    vbuf[9] = (unsigned char)((se >> 8) & 0xffU);
}

static unsigned long vmant(void)
{
    unsigned long m = 0;
    int i = 7;
    while (i >= 0) {
        m = (m << 8) | (unsigned long)vbuf[i];
        i = i - 1;
    }
    return m;
}

static unsigned long vse(void)
{
    return (unsigned long)vbuf[8] | ((unsigned long)vbuf[9] << 8);
}

static void x87_fldt(void)
{
    __asm__ volatile ("fldt %0" : : "m"(vbuf) : "memory");
}

/* fld1 and fldz are the two constant-load forms, and neither occurs in the
 * surveyed binary, so the lifter refuses them by name. The payloads they push
 * are just +1.0 and +0.0, which fldt can push exactly, so the fixture uses
 * that instead of an instruction the model does not claim to support. */
static void x87_push(unsigned long mant, unsigned int se)
{
    setv(mant, se);
    x87_fldt();
}

static void x87_push_one(void)
{
    x87_push(0x8000000000000000UL, 0x3fffU);
}

static void x87_push_zero(void)
{
    x87_push(0x0000000000000000UL, 0x0000U);
}

static void x87_fstpt(void)
{
    __asm__ volatile ("fstpt %0" : "=m"(vbuf) : : "memory");
}

/* cw, sw and tw in two numbers: cw | sw << 16, then tw. fnstenv is the only
 * way to see the tag word, and it also reports TOP through sw. */
static unsigned char ebuf[28] = {0};

static void dump_env(const char *tag)
{
    __asm__ volatile ("fnstenv %0" : "=m"(ebuf) : : "memory");
    unsigned long cw = (unsigned long)ebuf[0] | ((unsigned long)ebuf[1] << 8);
    unsigned long sw = (unsigned long)ebuf[4] | ((unsigned long)ebuf[5] << 8);
    unsigned long tw = (unsigned long)ebuf[8] | ((unsigned long)ebuf[9] << 8);
    orec(tag, cw | (sw << 16), tw);
}

/* The control and status words, read with the modelled instructions only:
 * fnstcw's memory form and fnstsw %ax (dd /7, the memory form of fnstsw, is
 * not modelled because the surveyed binary does not contain it). */
static unsigned long x87_cw(void)
{
    unsigned short cw = 0;
    __asm__ volatile ("fnstcw %0" : "=m"(cw) : : "memory");
    return (unsigned long)cw;
}

static unsigned long x87_sw(void)
{
    unsigned long v = 0;
    __asm__ volatile ("fnstsw %%ax" : "=a"(v) : "0"(0UL) : "memory");
    return v & 0xffffUL;
}

/* The reset state, built as an environment: cw 037f, sw 0000, every register
 * empty. fldenv restores exactly those three words (and TOP, which is in the
 * status word), so this is fninit as far as the model is concerned. */
static void x87_reset(void)
{
    int i = 0;
    while (i < 28) {
        ebuf[i] = 0;
        i = i + 1;
    }
    ebuf[0] = 0x7f;
    ebuf[1] = 0x03;
    ebuf[8] = 0xff;
    ebuf[9] = 0xff;
    __asm__ volatile ("fldenv %0" : : "m"(ebuf) : "memory");
}

/* Pop ST(0) and print its 80-bit payload plus the status word, so a case
 * records both the value and the exception flags its instruction left. RAX is
 * zeroed first: fnstsw %ax defines only the low 16 bits, and the record must
 * not carry whatever the accumulator happened to hold above them. */
static void dump_st(const char *tag)
{
    x87_fstpt();
    unsigned long sw = 0;
    __asm__ volatile ("fnstsw %%ax" : "=a"(sw) : "0"(0UL) : "memory");
    orec(tag, vmant(), vse() | ((sw & 0xffffUL) << 16));
}

/* The five flags Intel defines for fucomi, read with setcc. */
static unsigned char fof = 0;
static unsigned char fsf = 0;
static unsigned char fzf = 0;
static unsigned char fcf = 0;
static unsigned char fpf = 0;

static unsigned long flagbits(void)
{
    return (unsigned long)fof | ((unsigned long)fsf << 1)
           | ((unsigned long)fzf << 2) | ((unsigned long)fcf << 3)
           | ((unsigned long)fpf << 4);
}

#define XF5 "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
#define XFOUT [o] "=m"(fof), [s] "=m"(fsf), [z] "=m"(fzf), [c] "=m"(fcf), \
              [p] "=m"(fpf)

/* Compare ST(0) with ST(1) after pushing Y then X (so ST(0) = X), record the
 * flags and the status word. `pop` selects fucomip over fucomi. The compare,
 * the five setcc reads and fnstsw are one asm block: nothing may run between
 * the compare and the setcc that read its flags. */
static void cmp_case(const char *tag, unsigned long ym, unsigned int ys,
                     unsigned long xm, unsigned int xs, int pop)
{
    unsigned long sw = 0;
    setv(ym, ys);
    x87_fldt();
    setv(xm, xs);
    x87_fldt();
    if (pop != 0)
        __asm__ volatile ("fucomip %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL) : "cc", "memory");
    else
        __asm__ volatile ("fucomi %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL) : "cc", "memory");
    orec(tag, flagbits(), sw & 0xffffUL);
}

/* db f0+i / df f0+i  fcomi / fcomip: the same comparison as fucomi/fucomip
 * with the same five flags, but a *quiet* NaN also raises #IA here, where
 * fucomi leaves the status word alone for one. The record shape is identical,
 * so the differential compares the one bit that distinguishes the encodings
 * (IE = 0x01 in the status word) as well as the flags. */
static void fcm_case(const char *tag, unsigned long ym, unsigned int ys,
                     unsigned long xm, unsigned int xs, int pop)
{
    unsigned long sw = 0;
    setv(ym, ys);
    x87_fldt();
    setv(xm, xs);
    x87_fldt();
    if (pop != 0)
        __asm__ volatile ("fcomip %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL) : "cc", "memory");
    else
        __asm__ volatile ("fcomi %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL) : "cc", "memory");
    orec(tag, flagbits(), sw & 0xffffUL);
}

/* One fxam case: load the value, ask, record the status word with TOP masked
 * out (TOP is not part of the answer) and the low byte (the exception flags,
 * which fxam must not set). */
#define FXAM_CASE(tag, ...)                                                   \
    do {                                                                     \
        setv(__VA_ARGS__);                                                    \
        __asm__ volatile ("fldt %0\n\tfxam\n\t"                               \
                          : : "m"(vbuf) : "memory");                          \
        unsigned long sw = 0;                                                 \
        __asm__ volatile ("fnstsw %%ax" : "=a"(sw) : "0"(0UL) : "memory");    \
        orec(tag, sw & 0x4700UL, sw & 0x00ffUL);                              \
    } while (0)

/* ---- the payload table ---------------------------------------------------
 *
 * One entry per class the classifier distinguishes, plus the encodings that
 * exist only to be copied: a pseudo-denormal (exponent 0 with the integer bit
 * set) and an unnormal (a cleared integer bit with a normal exponent) are real
 * encodings a guest can load with fldt, so they must survive the copy even
 * though no arithmetic here would ever produce one.
 */
#define V_ZERO 0x0000000000000000UL, 0x0000U
#define V_NZERO 0x0000000000000000UL, 0x8000U
#define V_ONE 0x8000000000000000UL, 0x3fffU
#define V_NONE 0x8000000000000000UL, 0xbfffU
#define V_INF 0x8000000000000000UL, 0x7fffU
#define V_NINF 0x8000000000000000UL, 0xffffU
#define V_QNAN 0xc000000000000000UL, 0x7fffU
#define V_SNAN 0x8000000000000001UL, 0x7fffU
#define V_DENORM 0x0000000000000001UL, 0x0000U
#define V_UNNORM 0x4000000000000000UL, 0x3fffU
#define V_PDEN 0x8000000000000000UL, 0x0000U
#define V_MAX 0xffffffffffffffffUL, 0x7ffeU

void _start(void)
{
    /* ---- the state the program starts in ------------------------------
     *
     * No x87 instruction has run yet: the driver's initialisation must
     * already hold FNINIT's control word, an empty status word and the
     * all-empty tag word. */
    {
        orec("start", x87_cw(), x87_sw());
        dump_env("startenv");
    }

    /* ---- pushing, popping and the tag word ----------------------------
     *
     * fld1 then fldz: TOP walks down, the payloads land in physical registers
     * 7 and 6, and the tag word marks both occupied while the other six stay
     * empty. The status word carries TOP in bits 11..13. */
    x87_reset();
    x87_push_one();
    x87_push_zero();
    dump_env("push2");
    dump_st("push2st0");
    dump_st("push2st1");
    dump_env("push2after");

    /* fld %st(0) duplicates ST(0): the new register's tag becomes the class of
     * the value, so a duplicated zero is a zero, not a "valid". */
    x87_reset();
    x87_push_zero();
    __asm__ volatile (".byte 0xd9, 0xc0" : : : "memory");
    dump_env("fldst0");
    dump_st("fldst0st0");
    dump_st("fldst0st1");

    /* fxch %st(1) swaps payloads *and* tags: after fld1; fldz the registers
     * are 0.0 (tag "zero") and 1.0 (tag "valid"), and the exchange must swap
     * both. */
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile (".byte 0xd9, 0xc9" : : : "memory");
    dump_env("fxch");
    dump_st("fxchst0");
    dump_st("fxchst1");

    /* fxch %st(0) is the architectural no-op. */
    x87_reset();
    x87_push_one();
    __asm__ volatile (".byte 0xd9, 0xc8" : : : "memory");
    dump_env("fxch0");

    /* fstp %st(0): a pop that leaves the payload in the slot and marks it
     * empty. fstp %st(1) copies ST(0) into ST(1) and *then* pops, so the copy
     * outlives the pop -- three distinct pushes make both surviving registers
     * visible. */
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile (".byte 0xdd, 0xd8" : : : "memory");
    dump_env("fstp");
    x87_reset();
    setv(V_QNAN);
    x87_fldt();
    setv(V_ONE);
    x87_fldt();
    setv(V_NONE);
    x87_fldt();
    __asm__ volatile (".byte 0xdd, 0xd9" : : : "memory");
    dump_env("fstp1");
    dump_st("fstp1st0");
    dump_st("fstp1st1");

    /* ---- fabs: clear one bit, keep everything else --------------------
     *
     * -1.0 becomes +1.0, -0.0 becomes +0.0, and a negative NaN keeps its
     * mantissa and exponent while losing its sign. Nothing is rounded. */
    x87_reset();
    setv(V_NONE);
    x87_fldt();
    __asm__ volatile ("fabs" : : : "memory");
    dump_st("fabsneg1");
    x87_reset();
    setv(V_NZERO);
    x87_fldt();
    __asm__ volatile ("fabs" : : : "memory");
    dump_st("fabszero");
    x87_reset();
    setv(0xc000000000000000UL, 0xffffU);
    x87_fldt();
    __asm__ volatile ("fabs" : : : "memory");
    dump_st("fabsnan");

    /* ---- fldt/fstpt is the identity on all 80 bits --------------------
     *
     * Not a rounding, not a narrowing to double: the payload a guest stores
     * comes back bit for bit, including NaNs, the pseudo-denormal and the
     * largest finite value. */
    {
        int i = 0;
        while (i < 12) {
            unsigned long ms[12] = {
                0x0000000000000000UL, 0x0000000000000000UL,
                0x8000000000000000UL, 0x8000000000000000UL,
                0x8000000000000000UL, 0x8000000000000000UL,
                0xc000000000000000UL, 0x8000000000000001UL,
                0x0000000000000001UL, 0x4000000000000000UL,
                0x8000000000000000UL, 0xffffffffffffffffUL,
            };
            unsigned int ss[12] = {
                0x0000U, 0x8000U, 0x3fffU, 0xbfffU, 0x7fffU, 0xffffU,
                0x7fffU, 0x7fffU, 0x0000U, 0x3fffU, 0x0000U, 0x7ffeU,
            };
            x87_reset();
            setv(ms[i], ss[i]);
            x87_fldt();
            x87_fstpt();
            orec("ldst", vmant(), vse());
            i = i + 1;
        }
    }

    /* ---- fxam: the classification table ------------------------------ */
    x87_reset();
    FXAM_CASE("fxam0", V_ZERO);
    x87_reset();
    FXAM_CASE("fxamn0", V_NZERO);
    x87_reset();
    FXAM_CASE("fxam1", V_ONE);
    x87_reset();
    FXAM_CASE("fxamn1", V_NONE);
    x87_reset();
    FXAM_CASE("fxaminf", V_INF);
    x87_reset();
    FXAM_CASE("fxamninf", V_NINF);
    x87_reset();
    FXAM_CASE("fxamqnan", V_QNAN);
    x87_reset();
    FXAM_CASE("fxamsnan", V_SNAN);
    x87_reset();
    FXAM_CASE("fxamden", V_DENORM);
    x87_reset();
    FXAM_CASE("fxamunn", V_UNNORM);
    x87_reset();
    FXAM_CASE("fxampden", V_PDEN);
    x87_reset();
    FXAM_CASE("fxammax", V_MAX);
    /* An empty stack does not fault: fxam reports "empty" and the status word
     * keeps no exception flag. */
    x87_reset();
    {
        unsigned long sw = 0;
        __asm__ volatile ("fxam\n\tfnstsw %%ax" : "=a"(sw) : "0"(0UL) : "memory");
        orec("fxamempty", sw & 0x4700UL, sw & 0x00ffUL);
    }

    /* ---- fucomi/fucomip: CF/ZF/PF and the flags they add -------------
     *
     * Ordered, unordered, signaling-NaN, denormal and empty-stack cases. The
     * second number is the live status word, so IE (0x01), DE (0x02) and SF
     * (0x40) are recorded alongside the EFLAGS the compare produced. */
    x87_reset();
    cmp_case("fcm_11", V_ONE, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_12", V_ONE, 0x8000000000000000UL, 0x4000U, 0);
    x87_reset();
    cmp_case("fcm_21", 0x8000000000000000UL, 0x4000U, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_z", V_NZERO, V_ZERO, 0);
    x87_reset();
    cmp_case("fcm_inf", V_INF, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_ninf", V_NINF, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_qnan", V_QNAN, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_snan", V_SNAN, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_den", V_DENORM, V_ONE, 0);
    x87_reset();
    cmp_case("fcm_pden", V_PDEN, V_ONE, 0);
    x87_reset();
    cmp_case("fcmp_11", V_ONE, V_ONE, 1);
    x87_reset();
    cmp_case("fcmp_qnan", V_QNAN, V_ONE, 1);
    x87_reset();
    cmp_case("fcmp_snan", V_SNAN, V_ONE, 1);
    /* fucomi changes no TOP; fucomip pops exactly once. The environment dump
     * after each shows which. */
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile ("fucomi %%st(1),%%st" : : : "memory");
    dump_env("fcm_no");
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile ("fucomip %%st(1),%%st" : : : "memory");
    dump_env("fcm_yes");
    /* An empty stack is not a fault: the compare is unordered and the status
     * word gains IE and SF. */
    x87_reset();
    {
        unsigned long sw = 0;
        __asm__ volatile ("fucomi %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL) : "cc", "memory");
        orec("fcm_empty", flagbits(), sw & 0xffffUL);
    }

    /* ---- fcomi/fcomip: fucomi's flags, plus IE on a quiet NaN ----------
     *
     * The two encodings are separate in the decoder, so they are separate
     * records here: the flags must match fucomi's exactly, and the status word
     * must gain IE for a QNaN, which fucomi does not set. */
    x87_reset();
    fcm_case("fcomi_11", V_ONE, V_ONE, 0);
    x87_reset();
    fcm_case("fcomi_qnan", V_QNAN, V_ONE, 0);
    x87_reset();
    fcm_case("fcomi_snan", V_SNAN, V_ONE, 0);
    x87_reset();
    fcm_case("fcomi_den", V_DENORM, V_ONE, 0);
    x87_reset();
    fcm_case("fcomip_11", V_ONE, V_ONE, 1);
    x87_reset();
    fcm_case("fcomip_qnan", V_QNAN, V_ONE, 1);
    /* fcomi changes no TOP; fcomip pops exactly once -- the same pair the
     * fucomi records above pin, repeated for the fcomi spellings. */
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile ("fcomi %%st(1),%%st" : : : "memory");
    dump_env("fcomi_no");
    x87_reset();
    x87_push_one();
    x87_push_zero();
    __asm__ volatile ("fcomip %%st(1),%%st" : : : "memory");
    dump_env("fcomi_yes");

    /* ---- the control word: store, load, and the masking rule ---------
     *
     * fldcw does not store what it is handed: bit 6 is forced to one, bits 7
     * and 13..15 read back as zero. */
    {
        unsigned long cws[6] = {0x0000UL, 0x0040UL, 0x0080UL, 0x0c00UL,
                                0xffffUL, 0x037fUL};
        int i = 0;
        while (i < 6) {
            unsigned short got = 0;
            unsigned short in = (unsigned short)cws[i];
            x87_reset();
            __asm__ volatile ("fldcw %1\n\tfnstcw %0"
                              : "=m"(got) : "m"(in) : "memory");
            orec("fldcw", cws[i], (unsigned long)got);
            i = i + 1;
        }
    }

    /* ---- the environment: fnstenv stores, fldenv restores -------------
     *
     * cw sits at offset 0, sw at 4 and tw at 8 in the 64-bit-mode 28-byte
     * environment, and storing it masks every exception in the *live* control
     * word -- the rule the surveyed binary's own handler relies on. */
    {
        unsigned short cw = 0;
        unsigned short in = 0x0000U;
        x87_reset();
        __asm__ volatile ("fldcw %1\n\tfnstenv %2\n\tfnstcw %0"
                          : "=m"(cw) : "m"(in), "m"(ebuf) : "memory");
        orec("stenvmask", (unsigned long)cw, 0);
    }
    /* A hand-built environment: cw 0xffff must come back as 0x1f7f, sw 0xffff
     * keeps only its low 15 bits (TOP = 7 survives), tw 0xffff is all empty. */
    {
        int i = 0;
        while (i < 28) {
            ebuf[i] = 0;
            i = i + 1;
        }
        ebuf[0] = 0xff;
        ebuf[1] = 0xff;
        ebuf[4] = 0xff;
        ebuf[5] = 0xff;
        ebuf[8] = 0xff;
        ebuf[9] = 0xff;
        __asm__ volatile ("fldenv %0" : : "m"(ebuf) : "memory");
        orec("ldenv", x87_cw(), x87_sw());
        dump_env("ldenvtw");
    }
    /* cw 0x0b7f with TOP = 7 through the status word: both are restored. */
    {
        int i = 0;
        while (i < 28) {
            ebuf[i] = 0;
            i = i + 1;
        }
        ebuf[0] = 0x7f;
        ebuf[1] = 0x0b;
        ebuf[4] = 0x00;
        ebuf[5] = 0x38;
        ebuf[8] = 0xff;
        ebuf[9] = 0x3f;
        __asm__ volatile ("fldenv %0" : : "m"(ebuf) : "memory");
        orec("ldenv2", x87_cw(), x87_sw());
    }

    /* ---- the waiting spellings are just fwait plus the no-wait form ---
     *
     * `9b d9 /7` is fstcw: the decoder produces fwait and then the
     * instruction, which is the same operation. */
    {
        unsigned short cw = 0;
        x87_reset();
        __asm__ volatile (".byte 0x9b, 0xd9, 0x7c, 0x24, 0xf0" : : : "memory");
        __asm__ volatile ("fnstcw %0" : "=m"(cw) : : "memory");
        orec("fstcw", (unsigned long)cw, 0);
    }
    {
        unsigned long sw = 0;
        x87_reset();
        __asm__ volatile ("fwait\n\tfwait" : : : "memory");
        __asm__ volatile ("fnstsw %%ax" : "=a"(sw) : "0"(0UL) : "memory");
        orec("fwait", sw & 0xffffUL, 0);
    }

    /* ---- fxsave/fxrstor ----------------------------------------------
     *
     * The legacy 416-byte image: cw 0, sw 2, abridged tw 4, mxcsr 24,
     * mxcsr_mask 28, ST(i) at 32 + 16i in logical order with the six bytes
     * past the payload zeroed. The area is primed with 0xaa so a field the
     * instruction did not write keeps a recognisable value, and the last 96
     * bytes are checked to be *unchanged*: they belong to the XSAVE extended
     * state and writing zeros there would be a fabrication.
     *
     * Eight pushes leave the stack pointing at register 0, so one pop makes
     * TOP 1 and the eight primed payloads appear rotated -- a pattern only a
     * stack indexed through TOP produces. */
    {
        static unsigned char fxb[512];
        int i = 0;
        while (i < 512) {
            fxb[i] = 0xaa;
            i = i + 1;
        }
        x87_reset();
        i = 0;
        while (i < 8) {
            setv(0x8000000000000000UL | (unsigned long)i, 0x3fffU + (unsigned int)i);
            x87_fldt();
            i = i + 1;
        }
        __asm__ volatile (".byte 0xdd, 0xd8" : : : "memory");
        __asm__ volatile ("fxsave %0" : "=m"(fxb) : : "memory");
        unsigned long hdr = 0;
        i = 0;
        while (i < 8) {
            hdr = hdr | ((unsigned long)fxb[i] << (8 * i));
            i = i + 1;
        }
        unsigned long mx = 0;
        i = 24;
        while (i < 32) {
            mx = mx | ((unsigned long)fxb[i] << (8 * (i - 24)));
            i = i + 1;
        }
        orec("fxsavehdr", hdr, mx);
        i = 0;
        while (i < 8) {
            unsigned long mant = 0;
            int j = 7;
            while (j >= 0) {
                mant = (mant << 8) | (unsigned long)fxb[32 + 16 * i + j];
                j = j - 1;
            }
            unsigned long se = (unsigned long)fxb[32 + 16 * i + 8]
                               | ((unsigned long)fxb[32 + 16 * i + 9] << 8);
            unsigned long pad = (unsigned long)fxb[32 + 16 * i + 10]
                                | ((unsigned long)fxb[32 + 16 * i + 11] << 8);
            orec("fxsavest", mant, se | (pad << 16));
            i = i + 1;
        }
        unsigned long tail = 0;
        i = 416;
        while (i < 512) {
            if (fxb[i] != 0xaa)
                tail = tail + 1;
            i = i + 1;
        }
        orec("fxSavetail", tail, 0);
    }
    /* fxrstor reads the header and the payload slots back. The area carries a
     * valid mxcsr (an invalid one would fault) and the abridged tag word says
     * which physical registers are occupied: TOP 6, so slots 0 and 1 land in
     * registers 6 and 7, and bits 6 and 7 are the ones set. */
    {
        static unsigned char fxb[512];
        int i = 0;
        while (i < 512) {
            fxb[i] = 0;
            i = i + 1;
        }
        fxb[0] = 0x7f;
        fxb[1] = 0x0b;
        fxb[2] = 0x00;
        fxb[3] = 0x30;
        fxb[4] = 0xc0;
        fxb[24] = 0x80;
        fxb[25] = 0x1f;
        fxb[28] = 0xff;
        fxb[29] = 0xff;
        /* ST(0) = -1.0 in slot 0, ST(1) = the smallest denormal in slot 1. */
        fxb[32 + 7] = 0x80;
        fxb[32 + 8] = 0xff;
        fxb[32 + 9] = 0xbf;
        fxb[48] = 0x01;
        x87_reset();
        __asm__ volatile ("fxrstor %0" : : "m"(fxb) : "memory");
        orec("fxrstorhdr", x87_cw(), x87_sw());
        /* The abridged tag word can only say occupied or empty, so the expanded
         * tag word is the model's claim about the two bits fxrstor cannot
         * carry: this record pins it to the hardware's answer. */
        dump_env("fxrstortw");
        dump_st("fxrstorst0");
        dump_st("fxrstorst1");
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
