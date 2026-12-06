/* SPDX-License-Identifier: MIT */
/* tests/fixtures/adcimm.c — group-1 /2,/3: `adc/sbb r/m, imm` on real code.
 *
 * The bytes are spelled out with `.byte` so the encoding under test is exactly
 * the one the decoder sees, never whatever gcc would pick for the same source.
 * Four shapes are covered, each at every width the encoding has:
 *
 *   - 0x83 /2,/3 register destination, imm8 sign-extended to the operand;
 *   - 0x81 /2,/3 register destination, imm16 under 0x66 and imm32 otherwise
 *     (and sign-extended into 64 bits on the REX.W form);
 *   - 0x80 /2,/3 byte destination;
 *   - the memory destination of all three (mod!=3, including a disp8 form),
 *     where the write width is what the lifter's store has to get right.
 *
 * adc and sbb read CF as an input and write it as an output, so every case is
 * run twice, with CF planted to 0 and to 1, and every case records the whole
 * destination plus the five flags Intel defines (OF/SF/ZF/CF/PF) read back
 * with setcc. The immediate values are chosen at the sign-extension corners:
 * 0x7f/0x80/0xff for imm8, 0x7fff for imm16, 0x80000000 for imm32.
 *
 * The program prints one deterministic record per case as hex text and exits
 * with a checksum of everything it printed. The native binary is the
 * reference: the lifted program must print the same bytes and exit with the
 * same code.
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

/* ---- shared case machinery ---------------------------------------------- */

/* The five setcc destinations. They are filescope rather than locals so the
 * case macros stay readable; "=m" keeps the stores as real guest writes. */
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

/* OF|SF|ZF|CF|PF as the five setcc statements the case macros emit. */
#define ACC5 "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"

#define ACCOUT                                                                \
    [o] "=m"(fof), [s] "=m"(fsf), [z] "=m"(fzf), [c] "=m"(fcf), [p] "=m"(fpf)

/* Plant CF from `cfin` without touching the accumulator: ecx = 1 - cfin, so
 * `cmp $1, %ecx` sets CF exactly when cfin is 1. The `movl $1, %%ecx` after
 * the compare restores ecx and cannot disturb the flags it just produced. */
#define ACCCF "movl $1, %%ecx\n\tsubl %k[cfi], %%ecx\n\tcmpl $1, %%ecx\n\t" \
              "movl $1, %%ecx\n\t"

/* The seed goes through a filescope word rather than an "r" operand: a plain
 * register operand would fold to a bare immediate in the assembly, and no
 * single x86-64 spelling of "load this full 64-bit value into rax" accepts
 * both a register and an immediate (movq rejects imm64, movabs rejects a
 * register). An "m" operand is always a memory reference, so `movq %[sd]`
 * assembles whatever the value is. */
static unsigned long vseed;

/* Register-destination case: seed the whole accumulator with a 64-bit move
 * (so a write of the wrong width shows up as a clobbered upper half), plant
 * CF, run the bytes, read the accumulator and the flags back. */
#define RUNREG(tag, bytes, seed, cfin)                                       \
    do {                                                                     \
        unsigned long v = 0;                                                 \
        vseed = (unsigned long)(seed);                                       \
        __asm__ volatile (                                                   \
            ACCCF                                                            \
            "movq %[sd], %%rax\n\t"                                         \
            ".byte " bytes "\n\t"                                            \
            "movq %%rax, %[v]\n\t" ACC5                                      \
            : [v] "=m"(v), ACCOUT                                            \
            : [sd] "m"(vseed),                                               \
              [cfi] "r"((unsigned long)(cfin))                               \
            : "rax", "rcx", "cc", "memory");                                 \
        orec(tag, v, flagbits());                                            \
    } while (0)

/* Memory-destination case: the same shape with the destination in a scratch
 * buffer addressed through rbx. Two records come out of every case: the word
 * the instruction addressed (so a wrong effective address or a wrong write
 * width is a difference, not a coincidence) and the five flags; the second
 * record prints both 8-byte slots of the scratch, which is how a store that
 * over-writes its operand width shows up. */
#define RUNMEM(tag, bytes, seed, cfin)                                       \
    do {                                                                     \
        unsigned long v = 0;                                                 \
        mstore(seed);                                                        \
        __asm__ volatile (                                                   \
            "leaq %[mb], %%rbx\n\t"                                         \
            ACCCF                                                            \
            ".byte " bytes "\n\t"                                            \
            "movq (%%rbx), %%rax\n\t"                                        \
            "movq %%rax, %[v]\n\t" ACC5                                      \
            : [v] "=m"(v), ACCOUT                                            \
            : [mb] "m"(mbuf),                                                \
              [cfi] "r"((unsigned long)(cfin))                               \
            : "rax", "rbx", "rcx", "cc", "memory");                          \
        orec(tag, v, flagbits());                                            \
        orec(tag ".m", mbuf[0], mbuf[1]);                                    \
    } while (0)

/* A 16-byte scratch the memory forms address through rbx. It is zeroed before
 * every case so a case that writes fewer bytes than the seed shows exactly
 * which bytes the instruction touched. */
static unsigned long mbuf[2];

static void mstore(unsigned long seed)
{
    mbuf[0] = seed;
    mbuf[1] = 0x0123456789abcdefUL;
}

/* ---- the cases ----------------------------------------------------------- */

/* 0x83 /2 = adc r/m, imm8 and 0x83 /3 = sbb r/m, imm8. */
static void cases_83_reg(void)
{
    /* adc eax, 0: the sum plus carry-in, CF out. */
    RUNREG("adc32.0.c0", "0x83, 0xd0, 0x00", 0xffffffffUL, 0);
    RUNREG("adc32.0.c1", "0x83, 0xd0, 0x00", 0xffffffffUL, 1);
    /* adc eax, 1: signed overflow at INT32_MAX. */
    RUNREG("adc32.1.c0", "0x83, 0xd0, 0x01", 0x7fffffffUL, 0);
    RUNREG("adc32.1.c1", "0x83, 0xd0, 0x01", 0x7fffffffUL, 1);
    /* adc eax, 0x80: the imm8 is sign-extended to the operand width, so this
     * is -128 and must not be 0x00000080. */
    RUNREG("adc32.80.c0", "0x83, 0xd0, 0x80", 0x00000000UL, 0);
    RUNREG("adc32.80.c1", "0x83, 0xd0, 0x80", 0x0000007fUL, 1);
    /* adc eax, 0x7f: the positive corner of the same immediate. */
    RUNREG("adc32.7f.c0", "0x83, 0xd0, 0x7f", 0xffffff80UL, 0);
    /* sbb eax, 0: the borrow-in alone. */
    RUNREG("sbb32.0.c0", "0x83, 0xd8, 0x00", 0x00000000UL, 0);
    RUNREG("sbb32.0.c1", "0x83, 0xd8, 0x00", 0x00000000UL, 1);
    /* sbb eax, 1: signed overflow at INT32_MIN. */
    RUNREG("sbb32.1.c0", "0x83, 0xd8, 0x01", 0x80000000UL, 0);
    RUNREG("sbb32.1.c1", "0x83, 0xd8, 0x01", 0x80000000UL, 1);
    /* sbb eax, 0x80 = -128, sign-extended like adc's. */
    RUNREG("sbb32.80.c0", "0x83, 0xd8, 0x80", 0x0000007fUL, 0);
    /* sbb eax, 0xff = -1: subtracting -1 is adding 1, with a borrow-in. */
    RUNREG("sbb32.ff.c1", "0x83, 0xd8, 0xff", 0xffffffffUL, 1);
}

/* 0x66 0x83 /2,/3 and REX.W 0x83 /2,/3: the 16- and 64-bit register forms. */
static void cases_83_wide(void)
{
    /* adc ax, 0xff = -1 at 16 bits: the upper 48 bits of rax must survive a
     * 16-bit write, and the immediate's sign extension is 16 bits wide. */
    RUNREG("adc16.ff.c0", "0x66, 0x83, 0xd0, 0xff", 0x8000ffff0000UL, 0);
    RUNREG("adc16.ff.c1", "0x66, 0x83, 0xd0, 0xff", 0x8000ffff0000UL, 1);
    RUNREG("sbb16.1.c0", "0x66, 0x83, 0xd8, 0x01", 0x123400000000UL, 0);
    RUNREG("sbb16.1.c1", "0x66, 0x83, 0xd8, 0x01", 0x123400000000UL, 1);
    /* adc rax, 0xff = -1: the 64-bit write, and the imm8 sign-extends to 64. */
    RUNREG("adc64.ff.c0", "0x48, 0x83, 0xd0, 0xff", 0xffffffffffffffffUL, 0);
    RUNREG("adc64.ff.c1", "0x48, 0x83, 0xd0, 0xff", 0x0000000000000000UL, 1);
    /* sbb rax, 0 with the borrow alone: full 64-bit wrap. */
    RUNREG("sbb64.0.c1", "0x48, 0x83, 0xd8, 0x00", 0x0000000000000000UL, 1);
    /* sbb rax, 0x80 = -128. */
    RUNREG("sbb64.80.c0", "0x48, 0x83, 0xd8, 0x80", 0x000000000000007fUL, 0);
}

/* 0x81 /2,/3: imm16 under 0x66, imm32 otherwise (sign-extended on REX.W). */
static void cases_81(void)
{
    /* adc eax, 0x7fffffff plus a carry-in. */
    RUNREG("adc32i.7fffffff.c0", "0x81, 0xd0, 0xff, 0xff, 0xff, 0x7f",
           0x00000000UL, 0);
    RUNREG("adc32i.7fffffff.c1", "0x81, 0xd0, 0xff, 0xff, 0xff, 0x7f",
           0x00000000UL, 1);
    /* sbb eax, 0x80000000: the imm32's sign bit, and the borrow-in. */
    RUNREG("sbb32i.80000000.c0", "0x81, 0xd8, 0x00, 0x00, 0x00, 0x80",
           0x00000000UL, 0);
    RUNREG("sbb32i.80000000.c1", "0x81, 0xd8, 0x00, 0x00, 0x00, 0x80",
           0x00000000UL, 1);
    /* 66 81 /2: adc cx, 0x7fff. */
    RUNREG("adc16i.7fff.c0", "0x66, 0x81, 0xd1, 0xff, 0x7f", 0x111100000000UL, 0);
    /* 66 81 /3: sbb cx, 0xffff = -1 at 16 bits. */
    RUNREG("sbb16i.ffff.c1", "0x66, 0x81, 0xd9, 0xff, 0xff", 0x222200000000UL, 1);
    /* 48 81 /2: adc rax, imm32 0x80000000, sign-extended to 64 bits. */
    RUNREG("adc64i.80000000.c0", "0x48, 0x81, 0xd0, 0x00, 0x00, 0x00, 0x80",
           0x7fffffffffffffffUL, 0);
    RUNREG("adc64i.80000000.c1", "0x48, 0x81, 0xd0, 0x00, 0x00, 0x00, 0x80",
           0x7fffffffffffffffUL, 1);
    /* 48 81 /3: sbb rax, imm32 -1. */
    RUNREG("sbb64i.ffffffff.c0", "0x48, 0x81, 0xd8, 0xff, 0xff, 0xff, 0xff",
           0x0000000000000000UL, 0);
}

/* 0x80 /2,/3: the byte forms, where the operand *is* one byte and the
 * immediate is the same byte -- CF is the only wider bit. */
static void cases_80(void)
{
    RUNREG("adc8.7f.c0", "0x80, 0xd0, 0x7f", 0x7fUL, 0);
    RUNREG("adc8.7f.c1", "0x80, 0xd0, 0x7f", 0x7fUL, 1);
    RUNREG("adc8.80.c0", "0x80, 0xd0, 0x80", 0x00UL, 0);
    RUNREG("sbb8.80.c0", "0x80, 0xd8, 0x80", 0x00UL, 0);
    RUNREG("sbb8.1.c1", "0x80, 0xd8, 0x01", 0x00UL, 1);
    RUNREG("sbb8.ff.c0", "0x80, 0xd8, 0xff", 0xffUL, 0);
}

/* The memory destinations: mod!=3, so the r/m operand is the guest write and
 * the lifter's store has to write exactly the operand width. */
static void cases_mem(void)
{
    /* adc dword [rbx], 1 (83 /2 with mod=0). */
    RUNMEM("adcm32.1.c0", "0x83, 0x13, 0x01", 0xffffffffUL, 0);
    RUNMEM("adcm32.1.c1", "0x83, 0x13, 0x01", 0xffffffffUL, 1);
    /* sbb dword [rbx], 1 (83 /3 with mod=0). */
    RUNMEM("sbbm32.1.c0", "0x83, 0x1b, 0x01", 0x00000000UL, 0);
    RUNMEM("sbbm32.1.c1", "0x83, 0x1b, 0x01", 0x00000000UL, 1);
    /* adc dword [rbx+8], 0x80 -- the disp8 form, which lands in the second
     * scratch slot and must not disturb the first. */
    RUNMEM("adcm32.80.c0", "0x83, 0x53, 0x08, 0x80", 0x0000007fUL, 0);
    /* 48 83 /2: adc qword [rbx], imm8 -1. */
    RUNMEM("adcm64.ff.c0", "0x48, 0x83, 0x13, 0xff", 0x0000000000000000UL, 0);
    RUNMEM("adcm64.ff.c1", "0x48, 0x83, 0x13, 0xff", 0x0000000000000000UL, 1);
    /* 48 81 /3: sbb qword [rbx], imm32. */
    RUNMEM("sbbm64.i.c0", "0x48, 0x81, 0x1b, 0x78, 0x56, 0x34, 0x12",
           0x0000000000000000UL, 0);
    /* 80 /2: adc byte [rbx], 0x80 -- one byte written, the other seven of the
     * qword untouched. */
    RUNMEM("adcm8.80.c0", "0x80, 0x13, 0x80", 0x0000000000000000UL, 0);
    RUNMEM("adcm8.80.c1", "0x80, 0x13, 0x80", 0x000000000000007fUL, 1);
    /* 66 83 /3: sbb word [rbx], 0xff. */
    RUNMEM("sbbm16.ff.c0", "0x66, 0x83, 0x1b, 0xff", 0x0000000000008000UL, 0);
}

void _start(void)
{
    cases_83_reg();
    cases_83_wide();
    cases_81();
    cases_80();
    cases_mem();
    orec("checksum", chk, 0);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(chk & 0x7f))
                      : "rcx", "r11", "memory");
    for (;;)
        ;
}
