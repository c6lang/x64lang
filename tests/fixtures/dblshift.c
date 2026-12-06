/* SPDX-License-Identifier: MIT */
/* tests/fixtures/dblshift.c — SHLD/SHRD (0F A4/A5/AC/AD), native vs lifted.
 *
 * Every case spells the encoding out with `.byte`, so the instruction under
 * test is exactly the bytes the decoder sees. The destination is seeded with
 * a 64-bit value whose upper half is distinctive: a 32-bit write must clear
 * it, a 16-bit write must merge into it, and a 64-bit write replaces all of
 * it. The source register is seeded with a different pattern, so shifting in
 * "the destination" instead of the source cannot pass.
 *
 * The counts cover 0, 1, an ordinary count, the width edge (W-1 and W), and
 * the raw encodings that mask to 0 and 1 (imm8/CL 0x20/0x21 for 16/32 bits,
 * 0x40/0x41 for 64). Counts 17..31 on a 16-bit operand are excluded: Intel
 * defines that result as undefined, so there is no native reference to
 * compare against. The lifter's deterministic answer for them is pinned by
 * the unit tests instead.
 *
 * Two flag presets are used. PRE_A leaves CF=1 ZF=0 SF=1 OF=0 PF=1 and PRE_C
 * leaves CF=0 ZF=1 SF=0 OF=0 PF=1. A masked count of 0 leaves every flag
 * untouched, which the record proves by carrying the preset through; count 1
 * has all five flags architecturally defined (OF included). For any other
 * count OF is undefined, so the fixture drops that bit from *both* records
 * rather than claim the host's value is a contract.
 *
 * The memory cases use (%rdx) and 8(%rdx) and print the first 32 bytes of the
 * scratch buffer, so a store of the wrong width, or a write through the wrong
 * address, changes the output instead of hiding behind the flags.
 *
 * build: the flags tests/insns.sh uses (-nostdlib -static -no-pie -O1 ...)
 */
#define SYS_write 1
#define SYS_exit 60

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

static void onib(unsigned long v)
{
    unsigned long d = v & 15UL;
    obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
    olen = olen + 1;
    chk = chk + d;
}

static void obyte(unsigned long v)
{
    onib((v >> 4) & 15UL);
    onib(v & 15UL);
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        onib(v >> i);
        i = i - 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

/* tag, the full 64-bit destination, and the packed flags
 * CF|ZF<<1|SF<<2|OF<<3|PF<<4. */
static void orec(const char *tag, unsigned long long v, unsigned long long fp)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    ohex(fp);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

static unsigned char mbuf[128];

/* tag, the packed flags, and the first 32 bytes of the scratch buffer. */
static void omem(const char *tag, unsigned long long fp)
{
    unsigned int i;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(fp);
    i = 0;
    while (i < 32) {
        obyte(mbuf[i]);
        i++;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

static void mreset(void)
{
    unsigned int i = 0;
    while (i < 128) {
        mbuf[i] = (unsigned char)(0x5b ^ (i * 0x11));
        i++;
    }
}

/* Flag presets: set/clear patterns that differ in every arithmetic flag. */
#define PRE_A "movl $1, %%r11d\n\tsubl $2, %%r11d\n\t"
#define PRE_C "xorl %%r11d, %%r11d\n\t"

/* Register destination. %rax = destination value, %rbx = source value,
 * %rcx = count for the CL forms (ignored by the imm8 forms). */
#define FREG(tag, bytes, dval, sval, cval, ofdef, preset)                           \
    do {                                                                      \
        unsigned long long v = 0;                                             \
        unsigned long long fp = 0;                                            \
        unsigned char fcf = 0;                                                \
        unsigned char fzf = 0;                                                \
        unsigned char fsf = 0;                                                \
        unsigned char fof = 0;                                                \
        unsigned char fpf = 0;                                                \
        __asm__ volatile ("movq %[dv], %%rax\n\t"                            \
                          "movq %[sv], %%rbx\n\t"                            \
                          "movq %[cv], %%rcx\n\t"                            \
                          preset                                              \
                          ".byte " bytes "\n\t"                              \
                          "movq %%rax, %[v]\n\t"                             \
                          "setc %[cf]\n\t"                                   \
                          "setz %[zf]\n\t"                                   \
                          "sets %[sf]\n\t"                                   \
                          "seto %[of]\n\t"                                   \
                          "setp %[pf]\n\t"                                   \
                          : [v] "=r"(v), [cf] "=m"(fcf), [zf] "=m"(fzf),      \
                            [sf] "=m"(fsf), [of] "=m"(fof), [pf] "=m"(fpf)    \
                          : [dv] "r"(dval), [sv] "r"(sval), [cv] "r"(cval)      \
                          : "rax", "rbx", "rcx", "r11", "cc", "memory");      \
        fp = (unsigned long long)fcf | ((unsigned long long)fzf << 1)         \
             | ((unsigned long long)fsf << 2)                                 \
             | ((unsigned long long)fof << 3)                                 \
             | ((unsigned long long)fpf << 4);                                \
        if (!(ofdef))                                                         \
            fp = fp & ~8ULL;                                                  \
        orec(tag, v, fp);                                                     \
    } while (0)

/* Memory destination through (%rdx) or 8(%rdx); %rbx is the source. */
#define FMEM(tag, bytes, sval, cval, ofdef, preset)                               \
    do {                                                                      \
        unsigned long long fp = 0;                                            \
        unsigned char fcf = 0;                                                \
        unsigned char fzf = 0;                                                \
        unsigned char fsf = 0;                                                \
        unsigned char fof = 0;                                                \
        unsigned char fpf = 0;                                                \
        mreset();                                                             \
        __asm__ volatile ("leaq %[sm], %%rdx\n\t"                            \
                          "movq %[sv], %%rbx\n\t"                            \
                          "movq %[cv], %%rcx\n\t"                            \
                          preset                                              \
                          ".byte " bytes "\n\t"                              \
                          "setc %[cf]\n\t"                                   \
                          "setz %[zf]\n\t"                                   \
                          "sets %[sf]\n\t"                                   \
                          "seto %[of]\n\t"                                   \
                          "setp %[pf]\n\t"                                   \
                          : [cf] "=m"(fcf), [zf] "=m"(fzf), [sf] "=m"(fsf),   \
                            [of] "=m"(fof), [pf] "=m"(fpf)                    \
                          : [sm] "m"(mbuf), [sv] "r"(sval), [cv] "r"(cval)    \
                          : "rdx", "rbx", "rcx", "r11", "cc", "memory");      \
        fp = (unsigned long long)fcf | ((unsigned long long)fzf << 1)         \
             | ((unsigned long long)fsf << 2)                                 \
             | ((unsigned long long)fof << 3)                                 \
             | ((unsigned long long)fpf << 4);                                \
        if (!(ofdef))                                                         \
            fp = fp & ~8ULL;                                                  \
        omem(tag, fp);                                                        \
    } while (0)

void _start(void)
{
    /* Distinctive seeds: the low half is what the instruction consumes, the
     * high half is what a correct narrow write preserves (16) or clears (32). */
    const unsigned long long v16 = 0x112233445566a5b6ULL;
    const unsigned long long s16 = 0x778899aabbcc1234ULL;
    const unsigned long long v32 = 0x11223344a5b6c7d8ULL;
    const unsigned long long s32 = 0x778899aabbcc1234ULL;
    const unsigned long long v64 = 0x11223344a5b6c7d8ULL;
    const unsigned long long s64 = 0x778899aabbcc1234ULL;


    /* ---- register destinations, imm8 and CL ------------------------- */
    FREG("shld16.i0", "0x66, 0x0f, 0xa4, 0xd8, 0x00", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld16.i1", "0x66, 0x0f, 0xa4, 0xd8, 0x01", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld16.i2", "0x66, 0x0f, 0xa4, 0xd8, 0x02", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shld16.i15", "0x66, 0x0f, 0xa4, 0xd8, 0x0f", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shld16.i16", "0x66, 0x0f, 0xa4, 0xd8, 0x10", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shld16.i32", "0x66, 0x0f, 0xa4, 0xd8, 0x20", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld16.i33", "0x66, 0x0f, 0xa4, 0xd8, 0x21", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd16.i0", "0x66, 0x0f, 0xac, 0xd8, 0x00", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd16.i1", "0x66, 0x0f, 0xac, 0xd8, 0x01", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd16.i2", "0x66, 0x0f, 0xac, 0xd8, 0x02", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shrd16.i15", "0x66, 0x0f, 0xac, 0xd8, 0x0f", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shrd16.i16", "0x66, 0x0f, 0xac, 0xd8, 0x10", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shrd16.i32", "0x66, 0x0f, 0xac, 0xd8, 0x20", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd16.i33", "0x66, 0x0f, 0xac, 0xd8, 0x21", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld16.c0", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd16.c0", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld16.c1", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shrd16.c1", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shld16.c2", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shrd16.c2", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shld16.c15", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 15UL, 0, PRE_C);
    FREG("shrd16.c15", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 15UL, 0, PRE_C);
    FREG("shld16.c16", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 16UL, 0, PRE_A);
    FREG("shrd16.c16", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 16UL, 0, PRE_A);
    FREG("shld16.c32", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 32UL, 1, PRE_A);
    FREG("shrd16.c32", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 32UL, 1, PRE_A);
    FREG("shld16.c33", "0x66, 0x0f, 0xa5, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FREG("shrd16.c33", "0x66, 0x0f, 0xad, 0xd8", 0x112233445566a5b6ULL, 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FREG("shld32.i0", "0x0f, 0xa4, 0xd8, 0x00", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld32.i1", "0x0f, 0xa4, 0xd8, 0x01", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld32.i2", "0x0f, 0xa4, 0xd8, 0x02", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shld32.i15", "0x0f, 0xa4, 0xd8, 0x0f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shld32.i31", "0x0f, 0xa4, 0xd8, 0x1f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shld32.i32", "0x0f, 0xa4, 0xd8, 0x20", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld32.i33", "0x0f, 0xa4, 0xd8, 0x21", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd32.i0", "0x0f, 0xac, 0xd8, 0x00", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd32.i1", "0x0f, 0xac, 0xd8, 0x01", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd32.i2", "0x0f, 0xac, 0xd8, 0x02", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shrd32.i15", "0x0f, 0xac, 0xd8, 0x0f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shrd32.i31", "0x0f, 0xac, 0xd8, 0x1f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shrd32.i32", "0x0f, 0xac, 0xd8, 0x20", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd32.i33", "0x0f, 0xac, 0xd8, 0x21", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld32.c0", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd32.c0", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld32.c1", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shrd32.c1", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shld32.c2", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shrd32.c2", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shld32.c15", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 15UL, 0, PRE_C);
    FREG("shrd32.c15", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 15UL, 0, PRE_C);
    FREG("shld32.c31", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 31UL, 0, PRE_C);
    FREG("shrd32.c31", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 31UL, 0, PRE_C);
    FREG("shld32.c32", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 32UL, 1, PRE_A);
    FREG("shrd32.c32", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 32UL, 1, PRE_A);
    FREG("shld32.c33", "0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FREG("shrd32.c33", "0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FREG("shld64.i0", "0x48, 0x0f, 0xa4, 0xd8, 0x00", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld64.i1", "0x48, 0x0f, 0xa4, 0xd8, 0x01", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld64.i2", "0x48, 0x0f, 0xa4, 0xd8, 0x02", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shld64.i31", "0x48, 0x0f, 0xa4, 0xd8, 0x1f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shld64.i63", "0x48, 0x0f, 0xa4, 0xd8, 0x3f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shld64.i64", "0x48, 0x0f, 0xa4, 0xd8, 0x40", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld64.i65", "0x48, 0x0f, 0xa4, 0xd8, 0x41", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd64.i0", "0x48, 0x0f, 0xac, 0xd8, 0x00", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd64.i1", "0x48, 0x0f, 0xac, 0xd8, 0x01", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shrd64.i2", "0x48, 0x0f, 0xac, 0xd8, 0x02", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FREG("shrd64.i31", "0x48, 0x0f, 0xac, 0xd8, 0x1f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shrd64.i63", "0x48, 0x0f, 0xac, 0xd8, 0x3f", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FREG("shrd64.i64", "0x48, 0x0f, 0xac, 0xd8, 0x40", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd64.i65", "0x48, 0x0f, 0xac, 0xd8, 0x41", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_C);
    FREG("shld64.c0", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shrd64.c0", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FREG("shld64.c1", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shrd64.c1", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 1UL, 1, PRE_C);
    FREG("shld64.c2", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shrd64.c2", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 2UL, 0, PRE_A);
    FREG("shld64.c31", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 31UL, 0, PRE_C);
    FREG("shrd64.c31", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 31UL, 0, PRE_C);
    FREG("shld64.c63", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 63UL, 0, PRE_C);
    FREG("shrd64.c63", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 63UL, 0, PRE_C);
    FREG("shld64.c64", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 64UL, 1, PRE_A);
    FREG("shrd64.c64", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 64UL, 1, PRE_A);
    FREG("shld64.c65", "0x48, 0x0f, 0xa5, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 65UL, 1, PRE_C);
    FREG("shrd64.c65", "0x48, 0x0f, 0xad, 0xd8", 0x11223344a5b6c7d8ULL, 0x778899aabbcc1234ULL, 65UL, 1, PRE_C);

    /* ---- memory destinations, read-modify-write at the operand width -- */
    FMEM("shldw.mi0", "0x66, 0x0f, 0xa4, 0x1a, 0x00", 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FMEM("shldw.mi5", "0x66, 0x0f, 0xa4, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shldw.mi16", "0x66, 0x0f, 0xa4, 0x1a, 0x10", 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FMEM("shldw.mc33", "0x66, 0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FMEM("shldw.mc0", "0x66, 0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FMEM("shrdw.mi5", "0x66, 0x0f, 0xac, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shrdw.mc1", "0x66, 0x0f, 0xad, 0x1a", 0x778899aabbcc1234ULL, 1UL, 1, PRE_A);
    FMEM("shldl.mi5", "0x0f, 0xa4, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shldl.mi31", "0x0f, 0xa4, 0x1a, 0x1f", 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FMEM("shldl.mc33", "0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 33UL, 1, PRE_C);
    FMEM("shldl.mc0", "0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FMEM("shrdl.mi5", "0x0f, 0xac, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shrdl.mc1", "0x0f, 0xad, 0x1a", 0x778899aabbcc1234ULL, 1UL, 1, PRE_A);
    FMEM("shldq.mi5", "0x48, 0x0f, 0xa4, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shldq.mi63", "0x48, 0x0f, 0xa4, 0x1a, 0x3f", 0x778899aabbcc1234ULL, 0UL, 0, PRE_A);
    FMEM("shldq.mc65", "0x48, 0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 65UL, 1, PRE_C);
    FMEM("shldq.mc0", "0x48, 0x0f, 0xa5, 0x1a", 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);
    FMEM("shrdq.mi5", "0x48, 0x0f, 0xac, 0x1a, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shrdq.mc1", "0x48, 0x0f, 0xad, 0x1a", 0x778899aabbcc1234ULL, 1UL, 1, PRE_A);
    FMEM("shldq.mi5d8", "0x48, 0x0f, 0xa4, 0x5a, 0x08, 0x05", 0x778899aabbcc1234ULL, 0UL, 0, PRE_C);
    FMEM("shrdw.mc0d8", "0x66, 0x0f, 0xad, 0x5a, 0x08", 0x778899aabbcc1234ULL, 0UL, 1, PRE_A);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
