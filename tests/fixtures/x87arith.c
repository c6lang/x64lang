/* SPDX-License-Identifier: MIT */
/* x87arith.c — the x87 arithmetic subset the model now carries, differentially.
 *
 * src/x64/lower/x87arith.c6 models exactly the x87 operations the guest's own
 * number parser executes: flds/fst(s) m32fp, fldl/fst(l) m64fp, fmul (memory
 * and both register spellings) and fiaddl, each rounded once to nearest-even
 * in the 80-bit significand. This fixture runs those forms and prints each
 * result as its raw bit pattern, so the native run -- the real FPU -- is the
 * oracle and the lifted run must reproduce it byte for byte.
 *
 * Every case is spelled with the explicit x87 mnemonic rather than raw bytes:
 * for these forms the suffix *is* the encoding (flds is d9 /0, fstps d9 /3,
 * fmuls d8 /1, fiaddl da /0, fldl dd /0, fstpl dd /3, `fmul %st(i),%st` is
 * d8 c8+i with its destination in ST(0), `fmul %st,%st(i)` is dc c8+i with its
 * destination in ST(i)), so nothing here depends on gcc's choice of form. The
 * surrounding code is integer-only, so gcc's SSE default never touches the x87
 * stack and every stack effect is the fixture's own.
 *
 * The pinned values (see tests/run.sh §8m3): 1.5f round-trips as 3fc00000,
 * 0.1 round-trips as 3fb999999999999a, 1.5f*10 is 15.0f (41700000), 10+7 is
 * 17.0f (41880000), 2.5f*10 is 25.0f (41c80000), 0.25*10 is 2.5 (40200000 as
 * an f32 store), and widening 0.1f to a double is exactly 3fb99999a0000000 --
 * the last one is what proves the load widened into 80 bits rather than
 * round-tripping through a host double. The remaining cases (0.1f*3f narrowed
 * back to f32, and 0.1*0.1*0.1 through the 80-bit stack) pin the rounding
 * itself: their expected bytes are whatever the hardware produces, and the
 * differential comparison is the assertion.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static unsigned char obuf[512];
static unsigned int olen = 0;

static float fa, fb, fo;
static double da, db, dout;
static float fout;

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

/* One unsigned hex digit sequence, no leading zeros beyond "0". */
static void ohex(unsigned long v, unsigned int digits)
{
    unsigned int i = digits;
    while (i != 0) {
        i = i - 1;
        unsigned int d = (unsigned int)((v >> (i * 4)) & 0xf);
        oputc(d < 10 ? ('0' + d) : ('a' + d - 10));
    }
}

static unsigned int u32of(float f)
{
    union { float f; unsigned int u; } u;
    u.f = f;
    return u.u;
}

static unsigned long u64of(double d)
{
    union { double d; unsigned long u; } u;
    u.d = d;
    return u.u;
}

int _start(void)
{
    /* ---- m32fp load/store: the widening is exact, the narrowing rounds ---- */
    fa = 1.5f;
    __asm__ volatile ("flds %[a]\n\t"
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa) : "memory");
    ostr("f32rt:"); ohex(u32of(fo), 8); oputc('\n');

    /* ---- m64fp load/store ---- */
    da = 0.1;
    __asm__ volatile ("fldl %[a]\n\t"
                      "fstpl %[o]\n\t"
                      : [o] "=m"(dout) : [a] "m"(da) : "memory");
    ostr("f64rt:"); ohex(u64of(dout), 16); oputc('\n');

    /* 0.1f widened to a double: exact in 80 bits, so the store must reproduce
     * the f32 value's exact double encoding, not a rounded one. */
    fa = 0.1f;
    __asm__ volatile ("flds %[a]\n\t"
                      "fstpl %[o]\n\t"
                      : [o] "=m"(dout) : [a] "m"(fa) : "memory");
    ostr("widen:"); ohex(u64of(dout), 16); oputc('\n');

    /* ---- d8 /1 fmuls m32fp ---- */
    fa = 1.5f; fb = 10.0f;
    __asm__ volatile ("flds %[a]\n\t"
                      "fmuls %[b]\n\t"
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa), [b] "m"(fb) : "memory");
    ostr("muls:"); ohex(u32of(fo), 8); oputc('\n');

    /* A product whose 80-bit significand needs round-to-nearest-even before the
     * f32 store rounds again: both roundings are pinned by the native oracle. */
    fa = 0.1f; fb = 3.0f;
    __asm__ volatile ("flds %[a]\n\t"
                      "fmuls %[b]\n\t"
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa), [b] "m"(fb) : "memory");
    ostr("muls3:"); ohex(u32of(fo), 8); oputc('\n');

    /* A double product narrowed to a double: an f32-intermediate model and a
     * 53-bit-intermediate model both give a different answer here. */
    da = 0.1; db = 0.1;
    __asm__ volatile ("fldl %[a]\n\t"
                      "fmull %[b]\n\t"
                      "fstpl %[o]\n\t"
                      : [o] "=m"(dout) : [a] "m"(da), [b] "m"(db) : "memory");
    ostr("mull:"); ohex(u64of(dout), 16); oputc('\n');

    da = 0.1;
    __asm__ volatile ("fldl %[a]\n\t"
                      "fmull %[a]\n\t"
                      "fmull %[a]\n\t"
                      "fstpl %[o]\n\t"
                      : [o] "=m"(dout) : [a] "m"(da) : "memory");
    ostr("mulcube:"); ohex(u64of(dout), 16); oputc('\n');

    /* ---- da /0 fiaddl m32int ---- */
    fa = 10.0f;
    int addend = 7;
    __asm__ volatile ("flds %[a]\n\t"
                      "fiaddl %[i]\n\t"
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa), [i] "m"(addend) : "memory");
    ostr("fiadd:"); ohex(u32of(fo), 8); oputc('\n');

    /* ---- d8 c8+i fmul %st(i),%st: the product lands in ST(0) ---- */
    fa = 10.0f; fb = 2.5f;
    __asm__ volatile ("flds %[a]\n\t"      /* ST(0) = 10, ST(1) = empty */
                      "flds %[b]\n\t"      /* ST(0) = 2.5, ST(1) = 10 */
                      "fmul %%st(1), %%st\n\t"   /* d8 c9: ST(0) = 25 */
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa), [b] "m"(fb) : "memory");
    ostr("mulst0:"); ohex(u32of(fo), 8); oputc('\n');

    /* ---- dc c8+i fmul %st,%st(i): the product lands in ST(i) ---- */
    da = 0.25; fa = 10.0f;
    __asm__ volatile ("fldl %[d]\n\t"      /* ST(0) = 0.25 */
                      "flds %[a]\n\t"      /* ST(0) = 10, ST(1) = 0.25 */
                      "fmul %%st, %%st(1)\n\t"   /* dc c9: ST(1) = 2.5 */
                      "fstp %%st(0)\n\t"   /* drop the multiplier */
                      "fstps %[o]\n\t"
                      : [o] "=m"(fo) : [a] "m"(fa), [d] "m"(da) : "memory");
    ostr("mulst1:"); ohex(u32of(fo), 8); oputc('\n');

    oflush();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}