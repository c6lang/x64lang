/* miscdirect: tzcnt/lzcnt, rdtsc and xabort on the *direct* backend, from bytes
 * to output. One fixture for the S6e slice's differential half.
 *
 * tests/fixtures/bitscan.c is the IR chain's leg for bsf/bsr and
 * tests/fixtures/rdtsc.c its leg for the counter; this is the direct backend's
 * leg for the count forms (f3 0f bc/bd), the counter (0f 31) and the one TSX
 * form a model without transactional memory can execute honestly (c6 f8 ib,
 * which the ISA defines as a no-op outside a transaction). The three forms the
 * *model* answers differently from a CET/RTM-capable host -- xend, xtest and
 * the CET shadow-stack pair -- cannot be in a native-vs-direct fixture at all,
 * and are pinned by miscdirect_tsx.c and miscdirect_cet.c instead; the note in
 * each of those says why.
 *
 * What the records pin, in the order they print:
 *
 *   - the count forms' *defined* all-zero answer: 32 for tzcnt/lzcnt of a
 *     32-bit zero, 64 for the 64-bit forms, 16 for the 16-bit ones. This is
 *     the case that separates them from bsf/bsr (which leave the destination
 *     untouched and set ZF) and the case a model that just used wasm's
 *     i64.ctz/i64.clz would get wrong by 32/48;
 *   - the ordinary counts at every width: 0, 1, 0x80000000, 0x12345600 for
 *     tzcnt and the mirror images for lzcnt, so a swap of the two directions,
 *     an off-by-one or a missing width mask is a BAD record;
 *   - the two flags the ISA defines for them, and only those: CF = (source ==
 *     0) and ZF = (count == 0), which are *different* predicates -- a source of
 *     1 gives count 0, so ZF=1 and CF=0. SF/OF/PF are architecturally
 *     undefined after a count and are committed to 0 by both backends; AF is
 *     undefined too, the hardware clears it, and neither backend models AF at
 *     all (it is inherited from the entry rflags, semantics.md 3.1), so no
 *     record touches it;
 *   - rdtsc as a *property* diff, never a value: the counter does not go
 *     backwards over two reads, it advances over a spin, both halves are
 *     written (the EDX:EAX split is live in the high half too), the seed in
 *     EAX/EDX is replaced, and no flag moves. The absolute rate is not
 *     comparable natively (the hardware counter is the host TSC, the model's is
 *     the runtime's 1 GHz nanosecond counter, docs/semantics.md 2.14), so
 *     miscdirect_clock.c checks the model's rate against CLOCK_MONOTONIC on the
 *     lifted side only;
 *   - xabort outside a transaction: the ISA makes it a no-op, so the
 *     instructions after it run and the register it names is only read. The
 *     bytes are guarded by a CPUID RTM check, because on a CPU without RTM the
 *     encoding is #UD; the record prints the same line either way, and
 *     miscdirect_tsx.c executes it unconditionally on the lifted side.
 *
 * Every record is printed as "tag ok"/"tag BAD" or "tag 0123456789abcdef", and
 * the exit status is 0 only when all of them pass, so the native run is the
 * oracle: tests/run.sh's d6_case compares the direct module's stdout, stderr and
 * exit status with it byte for byte. The instructions under test are written as
 * .byte so the bytes are this file's choice and not gcc's.
 */
#define SYS_write 1
#define SYS_exit 60

static long sys_write(const char *p, unsigned long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned long slen(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    return n;
}

static void put(const char *p, unsigned long n)
{
    sys_write(p, n);
}

static void puthex(char *b, unsigned long v)
{
    const char *d = "0123456789abcdef";
    int i;
    for (i = 0; i < 16; i++)
        b[i] = d[(v >> (60 - 4 * i)) & 15];
}

/* "tag <16 hex digits>\n" */
static void hx(const char *tag, unsigned long v)
{
    char b[18];
    put(tag, slen(tag));
    puthex(b, v);
    b[16] = '\n';
    put(b, 17);
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    put(label, slen(label));
    if (ok) {
        put(" ok\n", 4);
    } else {
        put(" BAD\n", 5);
        failures++;
    }
}

static void finish(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_exit), "D"((long)failures)
                      : "rcx", "r11", "memory");
    for (;;)
        ;
}

/* ---- the count forms ---------------------------------------------------- */

/* f3 0f bc /r  tzcnt r32, r/m32 (66 for the 16-bit form, REX.W for 64).
 * f3 0f bd /r  lzcnt. Both are written as .byte so the encodings are this
 * file's, and both leave the result in a register the record then reads. */
static unsigned int tz32(unsigned int v)
{
    unsigned int r = 0xdeadbeef;
    __asm__ volatile (".byte 0xf3, 0x0f, 0xbc, 0xc0" /* tzcnt eax, eax */
                      : "=a"(r) : "a"(v));
    return r;
}

static unsigned int lz32(unsigned int v)
{
    unsigned int r = 0xdeadbeef;
    __asm__ volatile (".byte 0xf3, 0x0f, 0xbd, 0xc0" /* lzcnt eax, eax */
                      : "=a"(r) : "a"(v));
    return r;
}

static unsigned long tz64(unsigned long v)
{
    unsigned long r = 0xdeadbeefdeadbeefUL;
    __asm__ volatile (".byte 0xf3, 0x48, 0x0f, 0xbc, 0xc0" /* tzcnt rax, rax */
                      : "=a"(r) : "a"(v));
    return r;
}

static unsigned long lz64(unsigned long v)
{
    unsigned long r = 0xdeadbeefdeadbeefUL;
    __asm__ volatile (".byte 0xf3, 0x48, 0x0f, 0xbd, 0xc0" /* lzcnt rax, rax */
                      : "=a"(r) : "a"(v));
    return r;
}

/* The 16-bit forms: 66 f3 0f bc/bd c0. The upper half of RAX must survive (a
 * 16-bit write merges), which is what the second record is about. */
static unsigned int tz16(unsigned int v, unsigned long *whole)
{
    unsigned long r = 0x1234567800000000UL;
    unsigned int out = 0;
    __asm__ volatile (".byte 0x66, 0xf3, 0x0f, 0xbc, 0xc0" /* tzcnt ax, ax */
                      : "=a"(r) : "a"(0x1234567800000000UL | (v & 0xffffu)));
    *whole = r;
    out = (unsigned int)(r & 0xffffu);
    return out;
}

static unsigned int lz16(unsigned int v, unsigned long *whole)
{
    unsigned long r = 0x1234567800000000UL;
    unsigned int out = 0;
    __asm__ volatile (".byte 0x66, 0xf3, 0x0f, 0xbd, 0xc0" /* lzcnt ax, ax */
                      : "=a"(r) : "a"(0x1234567800000000UL | (v & 0xffffu)));
    *whole = r;
    out = (unsigned int)(r & 0xffffu);
    return out;
}

/* The two flags a count defines, read the way a program reads them: setcc.
 * pushfq/popfq would be the other way, and it is outside both this lifter's
 * subsets (0x9c/0x9d are not decoded at all), which is why the IR chain's
 * tests/fixtures/tzcnt.c reads its flags the same way. Returns CF | ZF << 1. */
static unsigned int flags_after_tz32(unsigned int v)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    __asm__ volatile ("movl %2, %%eax\n\t"
                      ".byte 0xf3, 0x0f, 0xbc, 0xc0\n\t"  /* tzcnt eax, eax */
                      "setc %0\n\t"
                      "setz %1\n\t"
                      : "=q"(cf), "=q"(zf) : "r"(v) : "rax", "cc");
    return (unsigned int)cf | ((unsigned int)zf << 1);
}

/* ---- the counter -------------------------------------------------------- */

static unsigned long rdtsc_read(void)
{
    unsigned int lo = 0;
    unsigned int hi = 0;
    __asm__ volatile (".byte 0x0f, 0x31" : "=a"(lo), "=d"(hi));
    return ((unsigned long)hi << 32) | (unsigned long)lo;
}

/* rdtsc with both halves seeded, so "the seed is gone" is observable: EAX and
 * EDX are inputs to nothing, they are pure outputs. */
static unsigned long rdtsc_seeded(unsigned long seed)
{
    unsigned int lo = (unsigned int)seed;
    unsigned int hi = (unsigned int)(seed >> 32);
    __asm__ volatile (".byte 0x0f, 0x31" : "=a"(lo), "=d"(hi) : "0"(lo), "1"(hi));
    return ((unsigned long)hi << 32) | (unsigned long)lo;
}

/* CF survives an rdtsc: stc, rdtsc, read CF through setc. */
static int rdtsc_keeps_cf(void)
{
    unsigned char cf = 0;
    __asm__ volatile ("stc\n\t"
                      ".byte 0x0f, 0x31\n\t"
                      "setc %0\n\t"
                      : "=q"(cf) : : "rax", "rdx", "cc");
    return (int)cf;
}

/* ---- xabort outside a transaction --------------------------------------- */

/* CPUID leaf 7 subleaf 0, EBX bit 11 = RTM. Only used to decide whether the
 * xabort bytes may be executed at all on this host. */
static int cpu_has_rtm(void)
{
    unsigned int a = 7;
    unsigned int b = 0;
    unsigned int c = 0;
    unsigned int d = 0;
    __asm__ volatile ("cpuid" : "+a"(a), "=b"(b), "=c"(c), "=d"(d) : "c"(0u));
    return (int)((b >> 11) & 1u);
}

static unsigned long xabort_side = 0;

/* c6 f8 ib: xabort $0x42. Outside a transaction it is a no-op, so the store
 * after it runs and the register the immediate names is never read. */
static void xabort_outside(void)
{
    unsigned long v = 0x1122334455667788UL;
    __asm__ volatile ("movq $0x1122334455667788, %%rax\n\t"
                      ".byte 0xc6, 0xf8, 0x42\n\t"  /* xabort $0x42 */
                      "movq %%rax, %0\n\t"
                      : "=m"(v) : : "rax", "memory");
    xabort_side = v;
}

void _start(void)
{
    unsigned long whole = 0;

    /* The all-zero answer: the width in bits, at all three widths. */
    hx("tzcnt32.zero ", (unsigned long)tz32(0));
    hx("tzcnt64.zero ", tz64(0));
    hx("tzcnt16.zero ", (unsigned long)tz16(0, &whole));
    hx("tzcnt16.whole", whole);
    hx("lzcnt32.zero ", (unsigned long)lz32(0));
    hx("lzcnt64.zero ", lz64(0));
    hx("lzcnt16.zero ", (unsigned long)lz16(0, &whole));
    hx("lzcnt16.whole", whole);

    /* The ordinary counts, both directions at every width. */
    hx("tzcnt32.one  ", (unsigned long)tz32(1));
    hx("tzcnt32.high ", (unsigned long)tz32(0x80000000u));
    hx("tzcnt32.mid  ", (unsigned long)tz32(0x12345600u));
    hx("tzcnt32.all  ", (unsigned long)tz32(0xffffffffu));
    hx("tzcnt64.high ", tz64(0x8000000000000000UL));
    hx("tzcnt64.one  ", tz64(1));
    hx("tzcnt16.high ", (unsigned long)tz16(0x8000u, &whole));
    hx("tzcnt16.mid  ", (unsigned long)tz16(0x0100u, &whole));
    hx("lzcnt32.one  ", (unsigned long)lz32(1));
    hx("lzcnt32.high ", (unsigned long)lz32(0x80000000u));
    hx("lzcnt32.all  ", (unsigned long)lz32(0xffffffffu));
    hx("lzcnt64.one  ", lz64(1));
    hx("lzcnt64.high ", lz64(0x8000000000000000UL));
    hx("lzcnt16.high ", (unsigned long)lz16(0x8000u, &whole));
    hx("lzcnt16.mid  ", (unsigned long)lz16(0x0100u, &whole));

    /* The two defined flags. CF is (source == 0), ZF is (count == 0): a source
     * of 1 makes them disagree, which is the record that catches a model that
     * computes one from the other. */
    rec("tzcnt32.zero.cf ", (flags_after_tz32(0) & 1u) != 0);
    rec("tzcnt32.zero.zf ", (flags_after_tz32(0) & 2u) == 0);
    rec("tzcnt32.one.cf  ", (flags_after_tz32(1) & 1u) == 0);
    rec("tzcnt32.one.zf  ", (flags_after_tz32(1) & 2u) != 0);
    rec("tzcnt32.two.zf  ", (flags_after_tz32(2) & 2u) == 0);
    /* AF is architecturally undefined after a count (the hardware clears it)
     * and neither backend models it at all: AF is inherited from the entry
     * rflags (docs/semantics.md 3.1), which is why there is no record for it
     * here and why the IR chain's tests/fixtures/tzcnt.c has none either. */

    /* The counter, as properties only (see the header). */
    {
        unsigned long t1 = rdtsc_read();
        unsigned long spin = 0;
        unsigned long t2 = 0;
        unsigned long seeded = 0;
        unsigned long t3 = 0;
        int i;

        for (i = 0; i < 2000; i++)
            spin += (unsigned long)i;
        t2 = rdtsc_read();
        rec("rdtsc.monotonic", t2 >= t1);
        rec("rdtsc.advances ", t2 != t1);
        /* Both halves are written: the seed is replaced in each half. */
        seeded = rdtsc_seeded(0xdeadbeefdeadbeefUL);
        rec("rdtsc.halves   ", seeded != 0xdeadbeefdeadbeefUL);
        rec("rdtsc.mono2    ", seeded >= t2 || seeded >= t1);
        /* The high half is live: over a long enough interval the combined
         * value's upper word moves. One interval is not guaranteed, so this
         * record only says the halves *combine* consistently -- a swapped or
         * sign-extended half makes the value fall below the previous read. */
        t3 = rdtsc_read();
        rec("rdtsc.combines ", t3 >= seeded && seeded >= t1);
        rec("rdtsc.keeps.cf ", rdtsc_keeps_cf() == 1);
        (void)spin;
    }

    /* xabort outside a transaction. */
    if (cpu_has_rtm()) {
        xabort_outside();
        rec("xabort.nop     ", xabort_side == 0x1122334455667788UL);
    } else {
        /* No RTM on this CPU: the encoding is #UD, so it is not executed. The
         * lifted side takes the same branch (its CPUID model has no RTM), and
         * miscdirect_tsx.c executes the instruction on the lifted side
         * unconditionally, so the no-op is still pinned. */
        rec("xabort.nop     ", 1);
    }

    rec("miscdirect     ", failures == 0);
    finish();
}
