/* SPDX-License-Identifier: MIT */
/* x87fist.c -- fist/fistp/fisttp of a value whose magnitude is below one.
 *
 * The model narrows ST(0) to a two's-complement integer by splitting the
 * significand at the binary point, which is a shift of 63 - e where e is the
 * unbiased exponent of the value. For |x| < 1 that is 64 or more, and wasm
 * masks a shift to its low bits, so 63 - e behaves like 0: the "integer part"
 * came out as the whole significand, the magnitude bound check then rejected
 * it and the destination received the integer indefinite 0x8000000000000000
 * (with no #IA, since the direct model does not raise the exception). The FPU
 * writes 0 for everything below the half, for a tie at the half under
 * round-to-nearest, and for every value under truncation -- and it writes -1
 * for a negative fraction when the control word says round down.
 *
 * Every case below is a value the FPU and the model disagreed on before that
 * range was special-cased, and the expected value is whatever the native run
 * of this same ELF prints: the fixture carries no table, and the direct leg in
 * tests/run.sh compares the two records byte for byte. Both signs, all four
 * rounding modes, both destination widths and the pop/no-pop spellings are
 * here because each answers differently at and below the half:
 *
 *   0.5  nearest 0    down 0    up 1    truncate 0
 *  -0.5  nearest 0    down -1   up 0    truncate 0
 *   0.25 nearest 0    down 0    up 1    truncate 0
 *  -0.75 nearest -1   down -1   up 0    truncate 0
 *
 * The fixture is a direct-only leg: the IR path refuses to convert a value
 * outside its destination range (x87arith.c6's xa_ext_to_int traps when the
 * exponent is negative) instead of modelling the hardware's rounding decision,
 * so it has no record to contribute here. x87int.c keeps the in-range
 * conversions that both paths model, with the real FPU as the oracle.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static unsigned char obuf[1024];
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

static void rec64(const char *tag, long long v)
{
    ostr(tag);
    oputc(':');
    ohex((unsigned long)v, 16);
    oputc('\n');
}

static void rec32(const char *tag, int v)
{
    ostr(tag);
    oputc(':');
    ohex((unsigned long)(unsigned int)v, 8);
    oputc('\n');
}

static double din;
static long long i64out;
static int i32out;
static unsigned short cw;
static unsigned short savedcw;

/* The control word with RC set to `rc`: 0 nearest, 1 down, 2 up, 3 truncate. */
static void set_rc(unsigned int rc)
{
    cw = (unsigned short)(0x037f | (rc << 10));
    __asm__ volatile ("fldcw %[w]" : : [w] "m"(cw) : "memory");
}

/* ST(0) = v, then fistpll: round per RC and pop. */
static void r64(const char *tag, double v, unsigned int rc)
{
    din = v;
    i64out = 0;
    set_rc(rc);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fistpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(din) : "memory");
    rec64(tag, i64out);
}

/* ST(0) = v, then fisttpll: always truncate and pop. */
static void t64(const char *tag, double v, unsigned int rc)
{
    din = v;
    i64out = 0;
    set_rc(rc);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fisttpll %[o]\n\t"
                      : [o] "=m"(i64out) : [a] "m"(din) : "memory");
    rec64(tag, i64out);
}

/* ST(0) = v, then fistpl (32-bit destination, pops). */
static void r32(const char *tag, double v, unsigned int rc)
{
    din = v;
    i32out = 0;
    set_rc(rc);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fistpl %[o]\n\t"
                      : [o] "=m"(i32out) : [a] "m"(din) : "memory");
    rec32(tag, i32out);
}

/* ST(0) = v, then fistl (32-bit destination, keeps ST(0)) followed by the
 * store that drops it: the no-pop form has to leave the same value behind for
 * the second conversion. */
static void k32(const char *tag, double v, unsigned int rc)
{
    din = v;
    i32out = 0;
    i64out = 0;
    set_rc(rc);
    __asm__ volatile ("fldl %[a]\n\t"
                      "fistl %[o]\n\t"
                      "fistpll %[p]\n\t"
                      : [o] "=m"(i32out), [p] "=m"(i64out)
                      : [a] "m"(din) : "memory");
    rec32(tag, i32out);
    rec64("keep_next", i64out);
}

int _start(void)
{
    __asm__ volatile ("fnstcw %[w]" : [w] "=m"(savedcw) : : "memory");

    /* ---- the four rounding modes at and below the half ---- */
    r64("rne_half", 0.5, 0);        /* tie at 0.5 -> even 0 */
    r64("rdn_half", 0.5, 1);
    r64("rup_half", 0.5, 2);        /* the only mode that leaves 0 */
    r64("rzn_half", 0.5, 3);
    r64("rne_nhalf", -0.5, 0);      /* tie -> 0, not -1 */
    r64("rdn_nhalf", -0.5, 1);      /* -1: away from zero, downward */
    r64("rup_nhalf", -0.5, 2);
    r64("rzn_nhalf", -0.5, 3);
    r64("rne_q", 0.25, 0);
    r64("rdn_q", 0.25, 1);
    r64("rup_q", 0.25, 2);
    r64("rzn_q", 0.25, 3);
    r64("rne_nq", -0.25, 0);
    r64("rdn_nq", -0.25, 1);
    r64("rup_nq", -0.25, 2);
    r64("rzn_nq", -0.25, 3);
    r64("rne_3q", 0.75, 0);         /* above the half -> 1 */
    r64("rdn_3q", 0.75, 1);
    r64("rup_3q", 0.75, 2);
    r64("rne_n3q", -0.75, 0);
    r64("rdn_n3q", -0.75, 1);
    r64("rup_n3q", -0.75, 2);
    r64("rne_tiny", 1e-20, 0);      /* far below the half */
    r64("rdn_ntiny", -1e-20, 1);
    r64("rup_tiny", 1e-20, 2);

    /* ---- fisttp truncates, so every |x| < 1 gives zero ---- */
    t64("tp_half", 0.5, 0);
    t64("tp_nhalf", -0.5, 2);
    t64("tp_3q", 0.75, 1);

    /* ---- the same range through the 32-bit destination ---- */
    r32("m32_rne_half", 0.5, 0);
    r32("m32_rdn_nhalf", -0.5, 1);
    r32("m32_rup_q", 0.25, 2);
    k32("m32_fist_q", 0.25, 2);

    /* ---- controls: the in-range path still rounds normally ---- */
    r64("ctl_rne_p", 2.6, 0);
    r64("ctl_rdn_n", -2.6, 1);

    __asm__ volatile ("fldcw %[w]" : : [w] "m"(savedcw) : "memory");

    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}