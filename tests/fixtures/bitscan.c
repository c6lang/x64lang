/* SPDX-License-Identifier: MIT */
/* tests/fixtures/bitscan.c — bsf/bsr at every width, native vs lifted.
 *
 * The encodings are spelled out with `.byte`, so the instruction under test is
 * exactly the one the decoder sees, never whatever gcc would pick for the same
 * source. Every case seeds a 64-bit destination register (so a write of the
 * wrong width shows up as a clobbered or preserved upper half), runs one bit
 * scan, and prints the destination plus the ZF the instruction produced.
 *
 * Only ZF is an architectural result here. For a zero source Intel leaves the
 * destination *undefined*, and it leaves SF/CF/OF/PF undefined for every
 * source; the lifter's documented choice is "zero source leaves the
 * destination unchanged, the other four flags are not written" (see
 * docs/semantics.md 2.2). The zero-source records therefore pin the value this
 * implementation chose against what the host CPU happens to do (it also leaves
 * the destination unchanged), and they are *not* an architectural claim. The
 * four undefined flags are deliberately never printed: this host's bsf clears
 * OF/SF while the lifter keeps them, and neither behavior is the architecture.
 *
 * A 16/32-bit scan also gets cases whose set bit is *above* the operand width
 * (1 << 16 on a 16-bit form, 1 << 32 on a 32-bit one): the operand is zero, so
 * ZF must be 1 and the destination untouched, which is what pins the width
 * of the load and of the zero test.
 *
 * The program prints one deterministic record per case as hex text and exits
 * with a checksum of everything it printed. The native binary is the
 * reference: the lifted program must print the same bytes and exit with the
 * same code.
 *
 * build: the flags tests/insns.sh uses (-nostdlib -static -no-pie -O1 ...)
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

/* One record: tag, the destination register, and the ZF result. */
static void orec(const char *tag, unsigned long v, unsigned long zf)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    ohex(zf);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- shared case machinery ---------------------------------------------- */

/* The destination seed is a full 64-bit constant with a distinctive upper
 * half, so both a 32-bit write (which must clear the upper half) and a 16-bit
 * write (which must merge) are visible in the record. The value is never a
 * plausible bit index, so a lifter that stored the source instead of the index
 * cannot pass by accident. */
#define SEED 0x1122334455667788UL

static unsigned char fzf = 0;

/* The memory-source cases need a real 8-byte slot; the loads below read only
 * the operand width, so the upper bytes also pin the load width. */
static unsigned long long gsrc = 0;

/* dst = %rax, source = %rcx. `bytes` is a string literal of `.byte` values
 * (".byte " bytes "\n\t" concatenates them into one assembler line). */
#define RUNR(tag, bytes, src, seed)                                          \
    do {                                                                     \
        unsigned long long v = 0;                                            \
        __asm__ volatile ("movq %[sd], %%rax\n\t"                           \
                          "movq %[sv], %%rcx\n\t"                           \
                          ".byte " bytes "\n\t"                             \
                          "movq %%rax, %[v]\n\t"                            \
                          "setz %[z]\n\t"                                   \
                          : [v] "=r"(v), [z] "=m"(fzf)                      \
                          : [sd] "r"((unsigned long long)(seed)),           \
                            [sv] "r"((unsigned long long)(src))             \
                          : "rax", "rcx", "cc", "memory");                  \
        orec(tag, v, (unsigned long)fzf);                                    \
    } while (0)

/* dst = %rax, source = the gsrc slot addressed through %rcx. */
#define RUNM(tag, bytes, src, seed)                                          \
    do {                                                                     \
        unsigned long long v = 0;                                            \
        gsrc = (unsigned long long)(src);                                    \
        __asm__ volatile ("movq %[sd], %%rax\n\t"                           \
                          "leaq %[gm], %%rcx\n\t"                           \
                          ".byte " bytes "\n\t"                             \
                          "movq %%rax, %[v]\n\t"                            \
                          "setz %[z]\n\t"                                   \
                          : [v] "=r"(v), [z] "=m"(fzf)                      \
                          : [gm] "m"(gsrc),                                  \
                            [sd] "r"((unsigned long long)(seed))            \
                          : "rax", "rcx", "cc", "memory");                  \
        orec(tag, v, (unsigned long)fzf);                                    \
    } while (0)

void _start(void)
{
    /* ---- bsf r64, r/m64: 0f bc ------------------------------------------
     *
     * Nonzero sources are fully defined: the result is the 0-based index of
     * the lowest set bit and ZF is 0. The destination is a 64-bit register, so
     * the whole 64-bit write is visible. */
    RUNR("bsf64.0", "0x48, 0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("bsf64.1", "0x48, 0x0f, 0xbc, 0xc1", 0x8000000000000003UL, SEED);
    RUNR("bsf64.40", "0x48, 0x0f, 0xbc, 0xc1", 0x0000010000000000UL, SEED);
    RUNR("bsf64.63", "0x48, 0x0f, 0xbc, 0xc1", 0x8000000000000000UL, SEED);
    /* Zero source: ZF=1, and the documented choice keeps the destination. */
    RUNR("bsf64.z", "0x48, 0x0f, 0xbc, 0xc1", 0UL, SEED);
    RUNM("bsf64m.8", "0x48, 0x0f, 0xbc, 0x01", 0x0000000000000100UL, SEED);
    RUNM("bsf64m.32", "0x48, 0x0f, 0xbc, 0x01", 0x0000000100000000UL, SEED);
    RUNM("bsf64m.z", "0x48, 0x0f, 0xbc, 0x01", 0UL, SEED);

    /* ---- bsr r64, r/m64: 0f bd ------------------------------------------ */
    RUNR("bsr64.0", "0x48, 0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("bsr64.1", "0x48, 0x0f, 0xbd, 0xc1", 0x8000000000000003UL, SEED);
    RUNR("bsr64.40", "0x48, 0x0f, 0xbd, 0xc1", 0x0000010000000000UL, SEED);
    RUNR("bsr64.63", "0x48, 0x0f, 0xbd, 0xc1", 0x8000000000000000UL, SEED);
    RUNR("bsr64.z", "0x48, 0x0f, 0xbd, 0xc1", 0UL, SEED);
    RUNM("bsr64m.9", "0x48, 0x0f, 0xbd, 0x01", 0x0000000000000200UL, SEED);
    RUNM("bsr64m.z", "0x48, 0x0f, 0xbd, 0x01", 0UL, SEED);

    /* ---- bsf r32, r/m32: the default width, a 32-bit write -------------
     *
     * A 32-bit destination write clears the upper half of the 64-bit register;
     * the record's upper half must be zero for every nonzero source. */
    RUNR("bsf32.0", "0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("bsf32.31", "0x0f, 0xbc, 0xc1", 0x80000000UL, SEED);
    /* Bit 32 is outside the 32-bit operand: the operand is zero, ZF=1 and the
     * destination is untouched -- including the upper half. */
    RUNR("bsf32.cut", "0x0f, 0xbc, 0xc1", 0x0000000100000000UL, SEED);
    RUNM("bsf32m.16", "0x0f, 0xbc, 0x01", 0x0000000000010000UL, SEED);
    RUNM("bsf32m.z", "0x0f, 0xbc, 0x01", 0UL, SEED);

    /* ---- bsr r32, r/m32 ------------------------------------------------ */
    RUNR("bsr32.0", "0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("bsr32.31", "0x0f, 0xbd, 0xc1", 0x80000000UL, SEED);
    RUNR("bsr32.cut", "0x0f, 0xbd, 0xc1", 0x0000000100000000UL, SEED);
    RUNM("bsr32m.20", "0x0f, 0xbd, 0x01", 0x0000000000100000UL, SEED);
    RUNM("bsr32m.z", "0x0f, 0xbd, 0x01", 0UL, SEED);

    /* ---- bsf r16, r/m16: 0x66, a 16-bit merge into the upper 48 bits ---- */
    RUNR("bsf16.0", "0x66, 0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("bsf16.15", "0x66, 0x0f, 0xbc, 0xc1", 0x8000UL, SEED);
    /* Bit 16 is outside the 16-bit operand: ZF=1, destination untouched. */
    RUNR("bsf16.cut", "0x66, 0x0f, 0xbc, 0xc1", 0x0000000000010000UL, SEED);
    RUNM("bsf16m.7", "0x66, 0x0f, 0xbc, 0x01", 0x80UL, SEED);
    RUNM("bsf16m.z", "0x66, 0x0f, 0xbc, 0x01", 0UL, SEED);

    /* ---- bsr r16, r/m16 ------------------------------------------------ */
    RUNR("bsr16.0", "0x66, 0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("bsr16.15", "0x66, 0x0f, 0xbd, 0xc1", 0x8000UL, SEED);
    RUNR("bsr16.cut", "0x66, 0x0f, 0xbd, 0xc1", 0x0000000000010000UL, SEED);
    RUNM("bsr16m.8", "0x66, 0x0f, 0xbd, 0x01", 0x0100UL, SEED);
    RUNM("bsr16m.z", "0x66, 0x0f, 0xbd, 0x01", 0UL, SEED);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
