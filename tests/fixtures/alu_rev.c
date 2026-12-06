/* SPDX-License-Identifier: MIT */
/* tests/fixtures/alu_rev.c — the direction-bit half of the group-1 encodings,
 * native vs lifted.
 *
 * Every ALU family has two r/m encodings: base+0/base+1 is `r/m, r` (the
 * destination is the r/m operand) and base+2/base+3 is `r, r/m` (the
 * destination is the ModRM.reg register and the source is the r/m operand):
 *
 *   02 add        0a or        12 adc       1a sbb
 *   22 and        2a sub       32 xor       3a cmp
 *
 * A lifter that only models the first direction silently computes the
 * operation backwards for the second: for the commutative families the value
 * is the same but the *destination* is wrong, and for sub/cmp/adc/sbb the
 * value is wrong too. accimm.c and alu_rmr.c pin the `r/m, r` and the
 * accumulator-immediate spellings; this fixture pins `r, r/m`.
 *
 * Every case seeds the destination register with a distinctive 64-bit
 * constant, runs exactly one `.byte`-spelled instruction with a *memory*
 * source (the form gcc never emits for these, so nothing else covers it), and
 * prints the destination together with the five flags. The 32-bit rows also
 * pin the width policy: a 32-bit write clears the upper half of the register,
 * and `cmp` writes nothing at all.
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

static void orec(const char *tag, unsigned long v, unsigned long flags)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    ohex(flags);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

static unsigned char fb[5];

static unsigned long flagword(void)
{
    return (unsigned long)fb[0] | ((unsigned long)fb[1] << 1)
           | ((unsigned long)fb[2] << 2) | ((unsigned long)fb[3] << 3)
           | ((unsigned long)fb[4] << 4);
}

#define GETFLAGS                                                        \
    "setc %[c]\n\tsetz %[z]\n\tsets %[sf]\n\t"                          \
    "seto %[o]\n\tsetp %[p]\n\t"

#define FLAGOUTS                                                        \
    [c] "=m"(fb[0]), [z] "=m"(fb[1]), [sf] "=m"(fb[2]),                 \
    [o] "=m"(fb[3]), [p] "=m"(fb[4])

#define SEED 0x1122334455667788UL

static unsigned long long gslot = 0;

/* The destination is %rax, the source is the gslot slot addressed through
 * %rcx. `carry` is the literal CARRY1 to plant CF before the instruction
 * (adc/sbb read it as an input) or CARRY0 to clear it: an asm template has to
 * be a string literal, so the choice is a macro, not a runtime condition. */
#define CARRY0 "clc\n\t"
#define CARRY1 "stc\n\t"

#define REV(tag, bytes, seed, slot, carry)                               \
    do {                                                                 \
        unsigned long long dv = 0;                                       \
        gslot = (unsigned long long)(slot);                              \
        __asm__ volatile (carry                                             \
                          "movq %[sd], %%rax\n\t"                        \
                          "leaq %[g], %%rcx\n\t"                         \
                          ".byte " bytes "\n\t"                          \
                          "movq %%rax, %[dv]\n\t"                        \
                          GETFLAGS                                       \
                          : [dv] "=r"(dv), FLAGOUTS                      \
                          : [sd] "r"((unsigned long long)(seed)),        \
                            [g] "m"(gslot)                               \
                          : "rax", "rcx", "cc", "memory");               \
        orec(tag, dv, flagword());                                       \
    } while (0)

void _start(void)
{
    /* ---- 64-bit: ModRM 0x01 = mod 00, reg 0 (%rax), r/m 1 (%rcx) -------- */
    REV("add64", "0x48, 0x03, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("or64", "0x48, 0x0b, 0x01", SEED, 0x00ff00ff00ff00ffUL, CARRY0);
    REV("adc64.noc", "0x48, 0x13, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("adc64.c", "0x48, 0x13, 0x01", SEED, 0x0102030405060708UL, CARRY1);
    REV("sbb64.noc", "0x48, 0x1b, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("sbb64.c", "0x48, 0x1b, 0x01", SEED, 0x0102030405060708UL, CARRY1);
    REV("and64", "0x48, 0x23, 0x01", SEED, 0x00ff00ff00ff00ffUL, CARRY0);
    REV("sub64", "0x48, 0x2b, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("xor64", "0x48, 0x33, 0x01", SEED, 0x00ff00ff00ff00ffUL, CARRY0);
    REV("cmp64", "0x48, 0x3b, 0x01", SEED, 0x0102030405060708UL, CARRY0);

    /* The borrow and overflow corners: 0x10 - 0x20 sets CF and SF, and
     * 0x8000000000000000 + 0x8000000000000000 sets OF and ZF. */
    REV("sub64.borrow", "0x48, 0x2b, 0x01", 0x10UL, 0x20UL, CARRY0);
    REV("add64.of", "0x48, 0x03, 0x01", 0x8000000000000000UL,
        0x8000000000000000UL, CARRY0);

    /* ---- 32-bit: a 32-bit write clears the upper half of %rax -----------
     * (`cmp` still writes nothing, so its record keeps the seed verbatim). */
    REV("add32", "0x03, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("sub32", "0x2b, 0x01", SEED, 0x0102030405060708UL, CARRY0);
    REV("cmp32", "0x3b, 0x01", SEED, 0x55667788UL, CARRY0);
    REV("adc32.c", "0x13, 0x01", SEED, 0x00000000ffffffffUL, CARRY1);
    REV("sbb32.c", "0x1b, 0x01", SEED, 0x00000000ffffffffUL, CARRY1);

    /* ---- 8-bit: AL, with the merge-into-RAX width policy ----------------- */
    REV("add8", "0x02, 0x01", SEED, 0x00000000000000ffUL, CARRY0);
    REV("sub8", "0x2a, 0x01", SEED, 0x00000000000000ffUL, CARRY0);
    REV("cmp8", "0x3a, 0x01", SEED, 0x0000000000000088UL, CARRY0);
    REV("xor8", "0x32, 0x01", SEED, 0x00000000000000aaUL, CARRY0);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}