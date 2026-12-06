/* SPDX-License-Identifier: MIT */
/* tests/fixtures/accimm.c — the accumulator-immediate ALU forms, on real code.
 *
 * Every encoding of 0x04..0x3d and 0xa8/0xa9 the decoder accepts is reachable
 * from _start at every width it has: the 8-bit AL form, the 0x66 imm16 form,
 * the default imm32 form, and the REX.W form whose imm32 is sign-extended to
 * 64 bits. The bytes are spelled out with `.byte` so the encoding under test
 * is exactly the one the decoder sees, never whatever gcc would pick for the
 * same source.
 *
 * Each case plants the accumulator (a 64-bit seed, so a write of the wrong
 * width shows up as a clobbered or preserved upper half), plants CF for the
 * carry-consuming operations, runs one instruction, and records the whole
 * accumulator plus the five flags Intel defines for it (OF/SF/ZF/CF/PF) read
 * back with setcc. So one record pins the result, its width, the flag commit
 * and -- for cmp/test -- the absence of a write.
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

static void orec(const char *tag, unsigned long v, unsigned long fl)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    ohex(fl);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- shared case machinery ---------------------------------------------- */

/* The five setcc destinations. They are filescope rather than locals so the
 * case macros stay readable; "=m" keeps the stores as real guest writes, which
 * also exercises the memory form of setcc. */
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

/* The matching output operands, shared by all four width macros. */
#define ACCOUT                                                                \
    [o] "=m"(fof), [s] "=m"(fsf), [z] "=m"(fzf), [c] "=m"(fcf), [p] "=m"(fpf)

/* Plant CF from `cfin` without touching the accumulator: ecx = 1 - cfin, so
 * `cmp $1, %ecx` sets CF exactly when cfin is 1. The `movl $1, %%ecx` after
 * the compare restores ecx and cannot disturb the flags it just produced. */
#define ACCCF "movl $1, %%ecx\n\tsubl %k[cfi], %%ecx\n\tcmpl $1, %%ecx\n\t" \
              "movl $1, %%ecx\n\t"

/* One case: seed the whole accumulator, plant CF, run the bytes, read the
 * accumulator and the flags back. The seed is always a full 64-bit move, so
 * every record shows exactly which bits the instruction's write replaced. */
#define RUN(tag, bytes, seed, cfin)                                          \
    do {                                                                     \
        unsigned long v = 0;                                                 \
        __asm__ volatile (                                                   \
            ACCCF                                                           \
            "movq %[sd], %%rax\n\t"                                        \
            ".byte " bytes "\n\t"                                            \
            "movq %%rax, %[v]\n\t" ACC5                                      \
            : [v] "=m"(v), ACCOUT                                            \
            : [sd] "r"((unsigned long)(seed)),        \
              [cfi] "r"((unsigned long)(cfin))                              \
            : "rax", "rcx", "cc", "memory");                                 \
        orec(tag, v, flagbits());                                            \
    } while (0)

/* ---- 8-bit AL forms: 04/0c/14/1c/24/2c/34/3c/a8 -------------------------
 *
 * 0x66 cannot widen these, so each is a two-byte instruction whatever the
 * prefixes say. The seeds carry nonzero bits above the low byte, so a lifter
 * that wrote more than one byte, or that rebuilt the register instead of
 * merging the byte into it, changes the record. */

void _start(void)
{
    /* add al: 0x7f + 1 wraps into the sign bit (OF=1, SF=1); 0xff + 1 carries
     * out of the byte (CF=1, ZF=1) and must leave bits 8..63 alone. */
    RUN("add8a", "0x04, 0x01", 0x112233445566777fUL, 0);
    RUN("add8b", "0x04, 0x01", 0x11223344556677ffUL, 0);
    /* or al: no carry, no overflow. */
    RUN("or8", "0x0c, 0x0f", 0x1122334455667780UL, 0);
    /* adc al: the same wrap with CF=0 and with CF=1, so the carry-in is
     * provably read and provably added. */
    RUN("adc8cf0", "0x14, 0x01", 0x112233445566777fUL, 0);
    RUN("adc8cf1", "0x14, 0x01", 0x112233445566777fUL, 1);
    /* adc al: 0xff + 0 + CF=1 carries out of the byte. */
    RUN("adc8cry", "0x14, 0x00", 0x11223344556677ffUL, 1);
    /* sbb al: 0 - 1 borrows (CF=1, SF=1); with CF=1 it borrows twice. */
    RUN("sbb8cf0", "0x1c, 0x01", 0x1122334455667700UL, 0);
    RUN("sbb8cf1", "0x1c, 0x01", 0x1122334455667700UL, 1);
    /* sbb al: 0x80 - 0x7f - CF=1 = 0, the signed overflow that borrows. */
    RUN("sbb8ovf", "0x1c, 0x7f", 0x1122334455667780UL, 1);
    /* and al / xor al / sub al: the flag-only difference from or/add. */
    RUN("and8", "0x24, 0x80", 0x11223344556677ffUL, 0);
    RUN("xor8", "0x34, 0xff", 0x112233445566775cUL, 0);
    RUN("sub8", "0x2c, 0x01", 0x1122334455667780UL, 0);
    /* cmp al, 0x5c -- the exact instruction the uya-agent lift stopped at:
     * equal operands, so ZF=1 and the accumulator must survive untouched. */
    RUN("cmp8", "0x3c, 0x5c", 0x112233445566775cUL, 0);
    /* test al, imm8: flags only, never a write. */
    RUN("test8", "0xa8, 0x80", 0x1122334455667780UL, 0);

    /* ---- 16-bit forms: 66 xx imm16 -------------------------------------
     *
     * The immediate is a real imm16 (0x7fff/0x8000 are different encodings,
     * not a sign-extended imm8), and the write replaces exactly two bytes. */
    RUN("add16", "0x66, 0x05, 0xff, 0x7f", 0x1122334400007fffUL, 0);
    RUN("or16", "0x66, 0x0d, 0x0f, 0x80", 0x1122334400008000UL, 0);
    RUN("adc16cf0", "0x66, 0x15, 0x00, 0x00", 0x1122334400007fffUL, 0);
    RUN("adc16cf1", "0x66, 0x15, 0x00, 0x00", 0x1122334400007fffUL, 1);
    RUN("sbb16", "0x66, 0x1d, 0x01, 0x00", 0x1122334400000000UL, 1);
    RUN("and16", "0x66, 0x25, 0x00, 0x80", 0x112233440000ffffUL, 0);
    RUN("sub16", "0x66, 0x2d, 0x01, 0x00", 0x1122334400008000UL, 0);
    RUN("xor16", "0x66, 0x35, 0xff, 0xff", 0x1122334400005c5cUL, 0);
    RUN("cmp16", "0x66, 0x3d, 0x53, 0x22", 0x1122334400002253UL, 0);
    RUN("test16", "0x66, 0xa9, 0xf8, 0x07", 0x11223344000007f8UL, 0);

    /* ---- 32-bit forms: the default width -------------------------------
     *
     * A 32-bit write clears the upper half whatever the seed was, and the
     * imm32 is the whole operand -- nothing is sign-extended here. */
    RUN("add32", "0x05, 0x01, 0x00, 0x00, 0x00", 0xaabbccdd7fffffffUL, 0);
    RUN("or32", "0x0d, 0x0f, 0x00, 0x00, 0x00", 0xaabbccdd80000000UL, 0);
    RUN("adc32cf0", "0x15, 0x00, 0x00, 0x00, 0x00", 0xaabbccdd7fffffffUL, 0);
    RUN("adc32cf1", "0x15, 0x00, 0x00, 0x00, 0x00", 0xaabbccdd7fffffffUL, 1);
    /* 0 - 0xffffffff - CF=1 wraps to 0 and borrows: ZF=1 with CF=1. */
    RUN("sbb32", "0x1d, 0xff, 0xff, 0xff, 0xff", 0xaabbccdd00000000UL, 1);
    RUN("and32", "0x25, 0x00, 0x00, 0x00, 0x80", 0xaabbccddffffffffUL, 0);
    RUN("sub32", "0x2d, 0x01, 0x00, 0x00, 0x00", 0xaabbccdd80000000UL, 0);
    RUN("xor32", "0x35, 0xff, 0xff, 0xff, 0xff", 0xaabbccdd5c5c5c5cUL, 0);
    /* cmp eax, 0x7fffffff against 0x80000000: no borrow, but the signed
     * overflow OF is set. */
    RUN("cmp32", "0x3d, 0xff, 0xff, 0xff, 0x7f", 0xaabbccdd80000000UL, 0);
    RUN("test32", "0xa9, 0x0f, 0x00, 0x00, 0x00", 0xaabbccdd80000000UL, 0);

    /* ---- 64-bit forms: REX.W with an imm32 -----------------------------
     *
     * SDM: the immediate is imm32, sign-extended to the 64-bit operand.
     * Every seed below has a bit at or above 32, so a lifter that zero-extends
     * the imm32 (or writes only 32 bits) cannot produce the same record. */
    /* 0 + (-1) = 0xffffffffffffffff, not 0x00000000ffffffff. */
    RUN("add64", "0x48, 0x05, 0xff, 0xff, 0xff, 0xff", 0, 0);
    /* 0x0000000100000000 | -1 = 0xffffffffffffffff. */
    RUN("or64", "0x48, 0x0d, 0xff, 0xff, 0xff, 0xff", 0x100000000UL, 0);
    /* 0x0000000100000000 & -1 keeps bit 32; a zero-extended imm32 clears it. */
    RUN("and64", "0x48, 0x25, 0xff, 0xff, 0xff, 0xff", 0x100000000UL, 0);
    /* 0 + (-1) + CF=1 = 0 with a carry out of bit 63. */
    RUN("adc64cf0", "0x48, 0x15, 0xff, 0xff, 0xff, 0xff", 0, 0);
    RUN("adc64cf1", "0x48, 0x15, 0xff, 0xff, 0xff, 0xff", 0, 1);
    /* 0 - (-1) - CF=0 = 1; with CF=1 it is 0 and borrows. */
    RUN("sbb64cf0", "0x48, 0x1d, 0xff, 0xff, 0xff, 0xff", 0, 0);
    RUN("sbb64cf1", "0x48, 0x1d, 0xff, 0xff, 0xff, 0xff", 0, 1);
    /* 0x0000000100000000 - (-1) = 0x0000000100000001. */
    RUN("sub64", "0x48, 0x2d, 0xff, 0xff, 0xff, 0xff", 0x100000000UL, 0);
    /* 0 ^ -1 = all ones. */
    RUN("xor64", "0x48, 0x35, 0xff, 0xff, 0xff, 0xff", 0, 0);
    /* 0xffffffffffffffff == -1: ZF=1 only if the imm32 was sign-extended.
     * 0x8000000000000000 & -1 != 0: ZF=0 only if it was sign-extended. */
    RUN("cmp64", "0x48, 0x3d, 0xff, 0xff, 0xff, 0xff",
        0xffffffffffffffffUL, 0);
    RUN("test64", "0x48, 0xa9, 0xff, 0xff, 0xff, 0xff",
        0x8000000000000000UL, 0);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
