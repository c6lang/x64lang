/* SPDX-License-Identifier: MIT */
/* x87int.c — the x87 integer load/store group, differentially.
 *
 * src/x64/lower/x87arith.c6 now models fild / fist / fistp / fisttp at m32int
 * and m64int (db /0../3, dd /1, df /5,/7). Before that the whole group was
 * X87_INT_MEM and lowered to a reason-3 trap at the instruction, so a guest
 * that converted a number through the x87 stack -- busybox's `seq` and `dd`
 * both do, at df /7 `fistpll 0x20(%rsp)` -- stopped there.
 *
 * Three properties are what the records pin, and the native run is the oracle
 * for all of them (the real FPU, no host FP arithmetic in the fixture):
 *
 *   exactness of fild   every i64 has at most 63 significant bits and the x87
 *                       significand holds 64, so nothing is rounded on the way
 *                       in. 0x0020000000000001 (2^53 + 1) is the record that
 *                       fails for any model that routes the value through a
 *                       host double, because a double cannot hold it.
 *   the four rounding   the control word's RC bits select nearest-even, toward
 *   modes               -inf, toward +inf or toward zero; fisttp ignores RC by
 *                       definition and always truncates. 2.6 and -2.6 are the
 *                       operands: nearest gives 3 / -3, down 2 / -3, up 3 / -2,
 *                       truncate 2 / -2.
 *   the stack effect    fist keeps ST(0), fistp and fisttp pop it. The fixture
 *                       pushes two values, converts the top one and then
 *                       stores what is left, so a wrong pop count shows up as
 *                       the wrong second record.
 *
 * Every case is spelled with the explicit mnemonic rather than raw bytes: for
 * this group the suffix and the mnemonic together *are* the encoding (fildll is
 * df /5, fistpll df /7, fisttpll dd /1, fildl db /0, fistpl db /3), so nothing
 * here depends on what gcc would choose. The surrounding code is integer-only,
 * so gcc's SSE default never touches the x87 stack.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static unsigned char obuf[1024];
static unsigned int olen = 0;

static long long i64in, i64out, i64top, i64bot;
static int i32in, i32out;
static double din;
static unsigned short cw;
static unsigned short savedcw;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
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
        i = i - 1;
        unsigned int d = (unsigned int)((v >> (i * 4)) & 0xf);
        oputc(d < 10 ? ('0' + d) : ('a' + d - 10));
    }
}

/* The control word with RC set to `rc`: 0 nearest, 1 down, 2 up, 3 truncate. */
static void set_rc(unsigned int rc)
{
    cw = (unsigned short)(0x037f | (rc << 10));
    __asm__ volatile ("fldcw %[w]" : : [w] "m"(cw) : "memory");
}

/* ---- m64int: fild is exact for every i64 ---- */
static void m64_exact(const char *tag, long long v)
{
    i64in = v;
    i64out = 0;
    __asm__ volatile ("fildll %[a]\n\t"
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in) : "memory");
    ostr(tag);
    oputc(':');
    ohex((unsigned long)i64out, 16);
    oputc('\n');
}

/* ST(0) = v (the value enters as a double through fldl), then one storing
 * form at the selected rounding control. */
static void round_case(const char *tag, double v, int mode)
{
    din = v;
    i64out = 0;
    if (mode == 0)
        set_rc(0);
    else if (mode == 1)
        set_rc(1);
    else if (mode == 2)
        set_rc(2);
    else if (mode == 3)
        set_rc(3);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(din) : "memory");
    ostr(tag);
    oputc(':');
    ohex((unsigned long)i64out, 16);
    oputc('\n');
}

/* fisttp: the truncating form, independent of RC. */
static void trunc_case(const char *tag, double v, unsigned int rc)
{
    din = v;
    i64out = 0;
    set_rc(rc);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fisttpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(din) : "memory");
    ostr(tag);
    oputc(':');
    ohex((unsigned long)i64out, 16);
    oputc('\n');
}

int _start(void)
{
    __asm__ volatile ("fnstcw %[w]" : [w] "=m"(savedcw) : : "memory");

    /* ---- fild m64int / fistp m64int: exact for every 64-bit integer ---- */
    m64_exact("zero", 0LL);
    m64_exact("one", 1LL);
    m64_exact("neg1", -1LL);
    m64_exact("v12345", 12345LL);
    m64_exact("n12345", -12345LL);
    m64_exact("i32max", 2147483647LL);
    m64_exact("i32min", -2147483648LL);
    m64_exact("p32", 4294967296LL);
    m64_exact("n32", -4294967296LL);
    /* 2^53 + 1: exact in the 80-bit significand, impossible for a host double. */
    m64_exact("p53", 9007199254740993LL);
    m64_exact("i64max", 9223372036854775807LL);
    m64_exact("i64min", (long long)-9223372036854775807LL - 1LL);

    /* ---- the four rounding modes: nearest, down, up, truncate ---- */
    round_case("rne_p", 2.6, 0);
    round_case("rdn_p", 2.6, 1);
    round_case("rup_p", 2.6, 2);
    round_case("rzn_p", 2.6, 3);
    round_case("rne_n", -2.6, 0);
    round_case("rdn_n", -2.6, 1);
    round_case("rup_n", -2.6, 2);
    round_case("rzn_n", -2.6, 3);
    /* A tie at an odd and an even integer: nearest-even moves to the even one. */
    round_case("tie_odd", 2.5, 0);
    round_case("tie_even", 3.5, 0);
    /* An integral value is never disturbed by a directed mode. */
    round_case("int_rdn", -4.0, 1);
    round_case("int_rup", -4.0, 2);

    /* ---- fisttp truncates whatever RC says ---- */
    trunc_case("tp_rc0", 2.6, 0);
    trunc_case("tp_rc2", 2.6, 2);
    trunc_case("tp_neg", -2.6, 2);
    trunc_case("tp_int", 7.0, 1);

    /* ---- m32int: fildl / fistpl / fisttpl ---- */
    set_rc(0);
    i32in = -123456;
    i32out = 0;
    __asm__ volatile ("fildl %[a]\n\t"
                      "fistpl %[o]\n\t"
                      : [o] "=m"(i32out) : [a] "m"(i32in) : "memory");
    ostr("m32rt:"); ohex((unsigned long)i32out, 8); oputc('\n');

    din = -2.6;
    i32out = 0;
    __asm__ volatile ("fldl %[a]\n\t"
                      "fisttpl %[o]\n\t"
                      : [o] "=m"(i32out) : [a] "m"(din) : "memory");
    ostr("m32tp:"); ohex((unsigned long)i32out, 8); oputc('\n');

    i64in = 2;
    i64top = 5;
    /* ---- the register arithmetic members the digit loop uses ----
     * Two pushes leave ST(0) = 2 and ST(1) = 5, so each form's operand order is
     * visible in the record: de e8+i (fsubrp) is ST(1) <- ST(0) - ST(1) = -3,
     * de e0+i (fsubp) is ST(1) <- ST(1) - ST(0) = 3, and the d8 form writes
     * ST(0) instead. Both subtract forms run through the same exact sum as
     * fadd, so a sign-flip error shows up as 7 or -7 rather than a rounding
     * difference. */
    set_rc(0);
    i64out = 0;
    __asm__ volatile ("fildll %[b]\n\t"       /* ST(0) = 5 */
                      "fildll %[a]\n\t"       /* ST(0) = 2, ST(1) = 5 */
                      "fsubp %%st,%%st(1)\n\t"  /* ST(1) = 5 - 2, pop */
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in), [b] "m"(i64top) : "memory");
    ostr("subp:"); ohex((unsigned long)i64out, 16); oputc('\n');
    i64out = 0;
    __asm__ volatile ("fildll %[b]\n\t"
                      "fildll %[a]\n\t"
                      "fsubrp %%st,%%st(1)\n\t" /* ST(1) = ST(0) - ST(1), pop */
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in), [b] "m"(i64top) : "memory");
    ostr("subrp:"); ohex((unsigned long)i64out, 16); oputc('\n');
    i64out = 0;
    __asm__ volatile ("fildll %[b]\n\t"
                      "fildll %[a]\n\t"
                      "fsub %%st(1),%%st\n\t"   /* ST(0) = ST(0) - ST(1) */
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in), [b] "m"(i64top) : "memory");
    ostr("subst0:"); ohex((unsigned long)i64out, 16); oputc('\n');
    i64out = 0;
    __asm__ volatile ("fildll %[b]\n\t"
                      "fildll %[a]\n\t"
                      "fsubr %%st(1),%%st\n\t"  /* ST(0) = ST(1) - ST(0) */
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in), [b] "m"(i64top) : "memory");
    ostr("subrst0:"); ohex((unsigned long)i64out, 16); oputc('\n');
    i64out = 0;
    __asm__ volatile ("fildll %[b]\n\t"
                      "fildll %[a]\n\t"
                      "faddp %%st,%%st(1)\n\t"  /* ST(1) = 2 + 5, pop */
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(i64in), [b] "m"(i64top) : "memory");
    ostr("addp:"); ohex((unsigned long)i64out, 16); oputc('\n');

    /* ---- the stack effect: fist keeps ST(0), fistp/fisttp pop ---- */
    din = 9.75;
    i64in = 5;
    i64top = 0;
    i64bot = 0;
    i32out = 0;
    __asm__ volatile ("fildll %[i]\n\t"        /* ST(0) = 5 */
                      "fldl %[d]\n\t"          /* ST(0) = 9.75, ST(1) = 5 */
                      "fistl %[k]\n\t"         /* db /2 does not pop: 10, ST(0) stays */
                      "fistpll %[o]\n\t"       /* pops 9.75 -> 10 */
                      "fistpll %[p]\n\t"       /* pops 5 */
                      : [k] "=m"(i32out), [o] "=m"(i64top), [p] "=m"(i64bot)
                      : [i] "m"(i64in), [d] "m"(din)
                      : "memory");
    ostr("fistkeep:"); ohex((unsigned long)i32out, 8); oputc('\n');
    ostr("fistpopped:"); ohex((unsigned long)i64top, 16); oputc('\n');
    ostr("fistnext:"); ohex((unsigned long)i64bot, 16); oputc('\n');

    /* Restore the caller's control word: the records above changed RC. */
    __asm__ volatile ("fldcw %[w]" : : [w] "m"(savedcw) : "memory");

    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
