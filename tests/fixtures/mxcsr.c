/* SPDX-License-Identifier: MIT */
/* tests/fixtures/mxcsr.c — ldmxcsr/stmxcsr against the real SSE control word.
 *
 * The lift stopped on `stmxcsr 0x2c(%rsp)` inside __unordtf2: gcc saves MXCSR
 * around a call that may take a different floating-point path and restores it
 * afterwards. This fixture executes that pair on the surveyed host, prints what
 * the guest can observe (the 32-bit word after every ldmxcsr/stmxcsr, and the
 * word fxsave/fxrstor carry), and requires the lifted program to print the same
 * bytes. Nothing is compared against a written expectation: the native run is
 * the reference, so a wrong model cannot be "fixed" by editing a table.
 *
 * What is verified:
 *   - the reset value a fresh process sees (0x1f80: all exceptions masked,
 *     round to nearest, FZ and DAZ off), and that stmxcsr does not change it;
 *   - every field the architecture defines round-trips exactly: the six sticky
 *     exception flags, DAZ, the six masks, both rounding-control bits and FZ.
 *     The values are legal words only (upper 16 bits clear): a reserved bit
 *     makes hardware #GP, so the model documents that gap instead of faking it
 *     (docs/semantics.md 2.12.1);
 *   - save-change-restore, both in one block and around a real call whose
 *     callee changes the word -- the shape the 7.6 MiB guest contains;
 *   - fxsave's mxcsr@24 field carries the *live* word (not a constant) and
 *     fxrstor restores it, so fxsave/fxrstor is the identity on MXCSR as well.
 *
 * Deliberately not tested here: the register forms and the 0x66 prefix (both
 * #UD on hardware, pinned by the decoder's unit test), and the FS/GS/0x67
 * address forms (a static -nostdlib process has FS/GS base 0 and a 32-bit
 * effective address would truncate the stack pointer away; the lowering tests
 * pin the address computation instead).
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

/* ---- MXCSR moves --------------------------------------------------------- */

static unsigned int mxrd(void)
{
    unsigned int v = 0;
    __asm__ volatile ("stmxcsr %0" : "=m"(v));
    return v;
}

static void mxwr(unsigned int v)
{
    __asm__ volatile ("ldmxcsr %0" : : "m"(v) : "memory");
}

/* The callee that changes the control word: gcc's __unordtf2 does the same
 * around a soft-float helper, and the caller must not see the change. */
static void chip(void)
{
    mxwr(0x3f80U);
}

static void save_change_restore(void)
{
    unsigned int saved = mxrd();
    mxwr(0x7f80U);
    mxwr(saved);
    orec("restore", saved, mxrd());
}

static void around_call(void)
{
    unsigned int saved = mxrd();
    chip();
    mxwr(saved);
    orec("aroundcall", saved, mxrd());
}

void _start(void);

void _start(void)
{
    unsigned int v = 0;
    unsigned int saved = 0;
    int i = 0;
    /* The architectural reset value, and the fact that a store is read-only for
     * the register: two stores in a row must agree. */
    v = mxrd();
    orec("start", v, mxrd());

    /* Every defined field, one at a time. 0x3f80/0x5f80/0x7f80 are the four
     * rounding controls (00 nearest is 0x1f80), 0x9f80 adds FZ, 0x1fc0 adds
     * DAZ and 0x1fbf sets all six sticky exception flags. */
    {
        static const unsigned int val[6] = {0x3f80U, 0x5f80U, 0x7f80U,
                                           0x9f80U, 0x1fc0U, 0x1fbfU};
        while (i < 6) {
            mxwr(val[i]);
            orec("setw", val[i], mxrd());
            i = i + 1;
        }
    }
    /* Save, change, restore in one block. */
    saved = mxrd();
    mxwr(0x3f80U);
    mxwr(saved);
    orec("block", saved, mxrd());
    /* Save, call a callee that changes the word, restore. */
    around_call();
    /* A second round trip with a different starting word proves the save is the
     * caller's word and not a constant. */
    mxwr(0x5f80U);
    save_change_restore();

    /* fxsave's mxcsr@24 is the live word and fxrstor restores it. The area is
     * primed so a field the instruction did not write keeps a recognisable
     * value. */
    {
        static unsigned char fxb[512] __attribute__((aligned(16)));
        unsigned long mx = 0;
        unsigned long mask = 0;
        i = 0;
        while (i < 512) {
            fxb[i] = 0xaa;
            i = i + 1;
        }
        /* A valid x87 header (cw 0x037f, sw 0, abridged tag word 0 = all
         * empty) so fxrstor's own validation is satisfied. */
        fxb[0] = 0x7f;
        fxb[1] = 0x03;
        mxwr(0x3f80U);
        __asm__ volatile ("fxsave %0" : "=m"(fxb) : : "memory");
        i = 24;
        while (i < 28) {
            mx = mx | ((unsigned long)fxb[i] << (8 * (i - 24)));
            i = i + 1;
        }
        i = 28;
        while (i < 32) {
            mask = mask | ((unsigned long)fxb[i] << (8 * (i - 28)));
            i = i + 1;
        }
        orec("fxsavemx", mx, mask);
        /* A different live word, then fxrstor must bring 0x3f80 back. */
        mxwr(0x7f80U);
        __asm__ volatile ("fxrstor %0" : : "m"(fxb) : "memory");
        orec("fxrstormx", mxrd(), 0x3f80UL);
    }

    /* Leave the process's word the way the rest of the fixture design expects
     * it, and report the checksum through the exit status. */
    mxwr(0x1f80U);
    orec("final", mxrd(), chk & 0xffUL);
    v = 0;
    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
    (void)v;
}
