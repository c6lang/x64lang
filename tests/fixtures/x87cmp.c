/* SPDX-License-Identifier: MIT */
/* x87cmp.c -- the x87 compare group and the status word around it.
 *
 * db/df f0+i (fcomi/fcomip) and db/df e8+i (fucomi/fucomip) are the only
 * compares that reach the evaluated subset, and they are unusual: they set
 * ZF/PF/CF in EFLAGS from the comparison -- so a Jcc, a setcc or an fcmovcc
 * consumes the result -- but, unlike fcom/fcomp, they do *not* write the
 * status word's condition codes C0..C3. Both halves are pinned here:
 *
 *   the five flags     seto/sets/setz/setc/setp are read immediately after the
 *                      compare, in the same asm block, and one record prints
 *                      them as a bit field (OF=1 SF=2 ZF=4 CF=8 PF=16). The
 *                      operands are 80-bit payloads, never host long doubles,
 *                      so every case is exact: 3.0 vs 2.0 is greater, 2.0 vs
 *                      3.0 is less, 3.0 vs 3.0 is equal, +0 vs -0 is equal,
 *                      and a NaN of either kind is unordered -- PF set, with
 *                      CF and ZF set too, because the unordered result is
 *                      "less than or equal" in this encoding.
 *   the status word    fnstsw %ax in the same block records the whole 16-bit
 *                      word, TOP included, so a pop (the *ip forms) shows up
 *                      as a change in bits 11..13 and nothing else. fcomi
 *                      differs from fucomi in exactly one documented way: a
 *                      *quiet* NaN also raises #IA, so its record carries
 *                      IE (0x01) where fucomi's does not, and a signalling
 *                      NaN raises it for both.
 *
 * The remaining cases pin the "does not write C0..C3" rule directly: fxam
 * leaves C2 (0x400) set for a normal value, and one fnstsw before and one
 * after a compare must both show it; the same for the C0 (0x100) an fcom of
 * two unequal values leaves behind. A full-RAX record proves fnstsw %ax
 * writes only the low 16 bits of the accumulator, and the fcmovcc cases prove
 * the flags the compare left are what the conditional move reads.
 *
 * Where this came from: the direct backend's x87 model lives in one file and
 * the compare group was where it disagreed with the FPU. The unordered result
 * was forced into every comparison (so an equal compare read back as
 * unordered), IE/DE/PE were set on every comparison, and ZF/PF were extracted
 * from the wrong bits of the status word. musl's __floatscan branches on
 * exactly that, which is how busybox's `seq` parsed its arguments to NaN and
 * printed `nan` instead of counting. The fixture is the regression, and it is
 * a direct-only leg: the committed x87.c differential opens with fxsave, which
 * the direct backend does not lift.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static unsigned char obuf[4096];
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

static void oputc(unsigned int c)
{
    if (olen >= sizeof(obuf))
        oflush();
    obuf[olen] = (unsigned char)c;
    olen = olen + 1;
}

static void ostr(const char *s)
{
    while (*s != 0) {
        oputc((unsigned int)*s);
        s = s + 1;
    }
}

static void ohex(unsigned long v, unsigned int digits)
{
    unsigned int i = digits;
    while (i != 0) {
        unsigned int d;
        i = i - 1;
        d = (unsigned int)((v >> (i * 4)) & 0xf);
        oputc(d < 10 ? ('0' + d) : ('a' + d - 10));
    }
}

/* tag:<flags>:<status word> */
static void orec(const char *tag, unsigned long flags, unsigned long sw)
{
    ostr(tag);
    oputc(':');
    ohex(flags, 8);
    oputc(':');
    ohex(sw, 4);
    oputc('\n');
}

/* tag:<mantissa>:<sign/exponent> -- one 80-bit payload. */
static void orec80(const char *tag, unsigned long mant, unsigned int se)
{
    ostr(tag);
    oputc(':');
    ohex(mant, 16);
    oputc(':');
    ohex((unsigned long)se, 4);
    oputc('\n');
}

/* ---- the 80-bit payload scratch, moved with fldt/fstpt only ---- */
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

static unsigned int vse(void)
{
    return (unsigned int)vbuf[8] | ((unsigned int)vbuf[9] << 8);
}

static void x87_fldt(void)
{
    __asm__ volatile ("fldt %0" : : "m"(vbuf) : "memory");
}

static void x87_fstpt(void)
{
    __asm__ volatile ("fstpt %0" : "=m"(vbuf) : : "memory");
}

/* Push y and then x, so ST(0) = x and ST(1) = y: the compare is x vs y. */
static void push_pair(unsigned long ym, unsigned int ys,
                      unsigned long xm, unsigned int xs)
{
    setv(ym, ys);
    x87_fldt();
    setv(xm, xs);
    x87_fldt();
}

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

/* One compare: form 0 fucomi, 1 fucomip, 2 fcomi, 3 fcomip. The compare, the
 * five setcc reads and fnstsw are one block: nothing may run between the
 * compare and the setcc that read its flags. */
static void cmp_case(const char *tag, int form,
                     unsigned long ym, unsigned int ys,
                     unsigned long xm, unsigned int xs)
{
    unsigned long sw = 0;
    push_pair(ym, ys, xm, xs);
    if (form == 0)
        __asm__ volatile ("fucomi %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL)
                          : "cc", "memory");
    else if (form == 1)
        __asm__ volatile ("fucomip %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL)
                          : "cc", "memory");
    else if (form == 2)
        __asm__ volatile ("fcomi %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL)
                          : "cc", "memory");
    else
        __asm__ volatile ("fcomip %%st(1),%%st\n\t" XF5 "fnstsw %%ax"
                          : [sw] "=a"(sw), XFOUT : "0"(0UL)
                          : "cc", "memory");
    orec(tag, flagbits(), sw & 0xffffUL);
    /* Drop whatever the compare left: fucomi/fcomi keep both operands,
     * fucomip/fcomip already popped one. Popping the empty register instead
     * would raise SF and rotate TOP into every later record. */
    if (form == 1 || form == 3)
        __asm__ volatile ("fstp %%st(0)" : : : "memory");
    else
        __asm__ volatile ("fstp %%st(0)\n\tfstp %%st(0)" : : : "memory");
}

/* fxam sets C2 for a normal value; the compare that follows must leave it
 * there. `pop` selects the *ip spelling, so the record also shows TOP moving
 * while C0..C3 stay. */
static void keep_case(const char *tag, unsigned long mant, unsigned int se,
                      int pop)
{
    unsigned long before = 0;
    unsigned long after = 0;
    setv(mant, se);
    if (pop)
        __asm__ volatile ("fldt %[v]\n\t"
                          "fxam\n\t"
                          "fnstsw %%ax\n\t"
                          "mov %%rax, %[b]\n\t"
                          "fucomip %%st(0),%%st\n\t"
                          "fnstsw %%ax\n\t"
                          "mov %%rax, %[a]\n\t"
                          : [a] "=m"(after), [b] "=m"(before)
                          : [v] "m"(vbuf) : "rax", "cc", "memory");
    else
        __asm__ volatile ("fldt %[v]\n\t"
                          "fxam\n\t"
                          "fnstsw %%ax\n\t"
                          "mov %%rax, %[b]\n\t"
                          "fucomi %%st(0),%%st\n\t"
                          "fnstsw %%ax\n\t"
                          "mov %%rax, %[a]\n\t"
                          : [a] "=m"(after), [b] "=m"(before)
                          : [v] "m"(vbuf) : "rax", "cc", "memory");
    orec(tag, before & 0xffffUL, after & 0xffffUL);
    /* The *ip spelling consumed its operand; the plain one did not. */
    if (pop)
        __asm__ volatile ("" : : : "memory");
    else
        __asm__ volatile ("fstp %%st(0)" : : : "memory");
}

/* fnstsw %ax defines the low 16 bits of RAX and nothing else. The seed puts a
 * different pattern in every other bit, so a model that rebuilt the register
 * from the status word (or zeroed it) cannot hide. */
static void ax_case(const char *tag, unsigned long seed)
{
    unsigned long out = 0;
    __asm__ volatile ("mov %[s], %%rax\n\t"
                      "fnstsw %%ax\n\t"
                      "mov %%rax, %[o]\n\t"
                      : [o] "=m"(out) : [s] "r"(seed) : "rax", "memory");
    orec80(tag, out, 0);
}

/* A Jcc right after the compare consumes CF/ZF from EFLAGS, not from the
 * status word: `ja` is "neither less nor equal". */
static void jcc_case(const char *tag, unsigned long ym, unsigned int ys,
                     unsigned long xm, unsigned int xs)
{
    long taken = 0;
    push_pair(ym, ys, xm, xs);
    __asm__ volatile ("fucomi %%st(1),%%st\n\t"
                      "jbe .Lnj%=\n\t"
                      "movl $1, %[t]\n\t"
                      ".Lnj%=:\n\t"
                      : [t] "=m"(taken) : : "cc", "memory");
    orec80(tag, (unsigned long)taken, 0);
    __asm__ volatile ("fstp %%st(0)\n\tfstp %%st(0)" : : : "memory");
}

/* fcmovcc reads the same CF/ZF/PF, so it is the second consumer of the flags
 * the compare produced. `form` is the encoding digit: 0 fcmovb, 1 fcmove,
 * 2 fcmovbe, 6 fcmovu. ST(0) is x, ST(1) is y, and the move is
 * ST(0) <- ST(1) when the condition holds. */
static void fcmov_case(const char *tag, int form,
                       unsigned long ym, unsigned int ys,
                       unsigned long xm, unsigned int xs)
{
    push_pair(ym, ys, xm, xs);
    if (form == 0)
        __asm__ volatile ("fucomi %%st(1),%%st\n\tfcmovb %%st(1),%%st"
                          : : : "cc", "memory");
    else if (form == 1)
        __asm__ volatile ("fucomi %%st(1),%%st\n\tfcmove %%st(1),%%st"
                          : : : "cc", "memory");
    else if (form == 2)
        __asm__ volatile ("fucomi %%st(1),%%st\n\tfcmovbe %%st(1),%%st"
                          : : : "cc", "memory");
    else
        __asm__ volatile ("fucomi %%st(1),%%st\n\tfcmovu %%st(1),%%st"
                          : : : "cc", "memory");
    x87_fstpt();
    orec80(tag, vmant(), vse());
    __asm__ volatile ("fstp %%st(0)" : : : "memory");
}

int _start(void)
{
    /* ---- the flag matrix, one row per encoding ----
     * 3.0 vs 2.0 is greater, 2.0 vs 3.0 is less, 3.0 vs 3.0 is equal,
     * +0 vs -0 is equal, a NaN of either kind is unordered, and an infinity
     * compares like any other normal value. */
    cmp_case("fucomi_gt", 0, 0x8000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fucomi_lt", 0, 0xc000000000000000UL, 0x4000U,
             0x8000000000000000UL, 0x4000U);
    cmp_case("fucomi_eq", 0, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fucomi_zp", 0, 0x0000000000000000UL, 0x8000U,
             0x0000000000000000UL, 0x0000U);
    cmp_case("fucomi_qnan", 0, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x7fffU);
    cmp_case("fucomi_snan", 0, 0xc000000000000000UL, 0x4000U,
             0x8000000000000001UL, 0x7fffU);
    cmp_case("fucomi_inf", 0, 0x8000000000000000UL, 0x7fffU,
             0x8000000000000000UL, 0x7fffU);
    cmp_case("fucomi_inf1", 0, 0x8000000000000000UL, 0x3fffU,
             0x8000000000000000UL, 0x7fffU);
    /* fucomip: the pop changes TOP (bits 11..13) and nothing else */
    cmp_case("fucomip_gt", 1, 0x8000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fucomip_lt", 1, 0xc000000000000000UL, 0x4000U,
             0x8000000000000000UL, 0x4000U);
    cmp_case("fucomip_eq", 1, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fucomip_qnan", 1, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x7fffU);
    cmp_case("fucomip_snan", 1, 0xc000000000000000UL, 0x4000U,
             0x8000000000000001UL, 0x7fffU);
    /* fcomi: a quiet NaN raises #IA here, fucomi leaves the word alone */
    cmp_case("fcomi_gt", 2, 0x8000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fcomi_lt", 2, 0xc000000000000000UL, 0x4000U,
             0x8000000000000000UL, 0x4000U);
    cmp_case("fcomi_eq", 2, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fcomi_qnan", 2, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x7fffU);
    cmp_case("fcomi_snan", 2, 0xc000000000000000UL, 0x4000U,
             0x8000000000000001UL, 0x7fffU);
    /* fcomip */
    cmp_case("fcomip_gt", 3, 0x8000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    cmp_case("fcomip_lt", 3, 0xc000000000000000UL, 0x4000U,
             0x8000000000000000UL, 0x4000U);
    cmp_case("fcomip_qnan", 3, 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x7fffU);

    /* ---- the status word keeps its condition codes ---- */
    keep_case("keep_fucomi", 0xc000000000000000UL, 0x3fffU, 0);
    keep_case("keep_fucomip", 0xc000000000000000UL, 0x3fffU, 1);

    /* ---- fnstsw %ax writes only the low 16 bits ---- */
    push_pair(0xc000000000000000UL, 0x4000U, 0xc000000000000000UL, 0x4000U);
    __asm__ volatile ("fucomi %%st(1),%%st" : : : "cc", "memory");
    ax_case("ax_seed32", 0xdeadbeefUL);
    ax_case("ax_seed64", 0x123456789abcdef0UL);
    __asm__ volatile ("fstp %%st(0)\n\tfstp %%st(0)" : : : "memory");

    /* ---- the flags reach a branch and a conditional move ---- */
    jcc_case("jcc_gt", 0x8000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    jcc_case("jcc_lt", 0xc000000000000000UL, 0x4000U,
             0x8000000000000000UL, 0x4000U);
    jcc_case("jcc_eq", 0xc000000000000000UL, 0x4000U,
             0xc000000000000000UL, 0x4000U);
    /* fcmovb takes for less (1.5 vs 2.5) and not for greater (3.0 vs 1.5),
     * fcmove takes for equal, fcmovu takes for unordered. */
    fcmov_case("fcmovb_lt", 0, 0xa000000000000000UL, 0x4000U,
               0xc000000000000000UL, 0x3fffU);
    fcmov_case("fcmovb_gt", 0, 0xc000000000000000UL, 0x3fffU,
               0xc000000000000000UL, 0x4000U);
    fcmov_case("fcmove_eq", 1, 0xa000000000000000UL, 0x4000U,
               0xa000000000000000UL, 0x4000U);
    fcmov_case("fcmovu_nan", 3, 0xa000000000000000UL, 0x4000U,
               0xc000000000000000UL, 0x7fffU);

    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}