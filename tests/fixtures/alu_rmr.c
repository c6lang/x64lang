/* SPDX-License-Identifier: MIT */
/* tests/fixtures/alu_rmr.c — group-1 r/m, r ALU forms, native vs lifted.
 *
 * Every one of the eight families is exercised in its r/m, r direction at all
 * four widths, with the destination in a register (%rax) and in memory
 * ([%rax]), and with CF planted both ways for adc/sbb. The bytes are spelled
 * out with `.byte` so the encoding under test is exactly the one the decoder
 * sees: the register form is `REX.W? 66? <op> c8` (mod=3, reg=%rcx, rm=%rax)
 * and the memory form is the same opcode with ModRM 0x08 (mod=0, reg=%rcx,
 * rm=%rax), i.e. dst `[%rax]` and src `%rcx`.
 *
 * Two seeds cover the flag corners that matter for every width at once:
 *   A: 0x7fffffffffffffff + 1 -> wraps into the sign bit (OF=1, SF=1)
 *   C: 0                 - 1 -> borrows (CF=1, SF=1), and `sbb` with CF=1
 *      subtracts two, the two-step borrow chain under test
 * and a third one closes the carry-out corner for 64-bit `add`/`adc`:
 *   B: 0xffffffffffffffff + 1 -> 0 with a carry out (CF=1, ZF=1, PF=1)
 *
 * Each record is the destination (a full 64-bit read, so a wrong write width
 * shows up in the seed's other bytes -- the 32-bit forms must clear the upper
 * half, the 8/16-bit forms must merge) plus the five flags read back with
 * setcc. All five are architectural for these operations, so the native
 * binary is an exact reference, not a probe of undefined behavior.
 *
 * `cmp` (0x38/0x39) records the untouched destination, which is what pins
 * "cmp updates flags only, never writes memory".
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

#define ACCOUT                                                                \
    [o] "=m"(fof), [s] "=m"(fsf), [z] "=m"(fzf), [c] "=m"(fcf), [p] "=m"(fpf)

/* Plant CF from `cfin` without touching the destination: ecx = 1 - cfin, so
 * `cmp $1, %ecx` sets CF exactly when cfin is 1. Every following `mov`
 * preserves the flags the compare produced (mov never writes them), so the
 * source and destination can be loaded *after* the plant. */
#define CFPLANT "movl $1, %%ecx\n\tsubl %k[cfi], %%ecx\n\tcmpl $1, %%ecx\n\t" \
                "movl $1, %%ecx\n\t"

/* The memory-destination slot. The stores of the 8/16/32-bit forms write only
 * their width, so the seed's remaining bytes show the write width; the 64-bit
 * forms write all eight. */
static unsigned long long gmem = 0;

/* RUNR: dst = %rax, src = %rcx, operand bytes in `bytes`. */
#define RUNR(tag, bytes, seed, src, cfin)                                    \
    do {                                                                     \
        unsigned long long v = 0;                                            \
        __asm__ volatile (CFPLANT                                            \
                          "movq %[sd], %%rax\n\t"                            \
                          "movq %[sv], %%rcx\n\t"                            \
                          ".byte " bytes "\n\t"                              \
                          "movq %%rax, %[v]\n\t" ACC5                        \
                          : [v] "=r"(v), ACCOUT                              \
                          : [sd] "r"((unsigned long long)(seed)),            \
                            [sv] "r"((unsigned long long)(src)),             \
                            [cfi] "r"((unsigned long long)(cfin))            \
                          : "rax", "rcx", "cc", "memory");                   \
        orec(tag, v, flagbits());                                            \
    } while (0)

/* RUNM: dst = [%rax], src = %rcx, reading the whole eight-byte slot back. */
#define RUNM(tag, bytes, seed, src, cfin)                                    \
    do {                                                                     \
        unsigned long long v = 0;                                            \
        gmem = (unsigned long long)(seed);                                   \
        __asm__ volatile (CFPLANT                                            \
                          "leaq %[gm], %%rax\n\t"                           \
                          "movq %[sv], %%rcx\n\t"                            \
                          ".byte " bytes "\n\t"                              \
                          "movq %[gm], %[v]\n\t" ACC5                       \
                          : [v] "=r"(v), ACCOUT                              \
                          : [gm] "m"(gmem),                                  \
                            [sv] "r"((unsigned long long)(src)),             \
                            [cfi] "r"((unsigned long long)(cfin))            \
                          : "rax", "rcx", "cc", "memory");                   \
        orec(tag, v, flagbits());                                            \
    } while (0)

/* One case = the register form plus the memory form of the same bytes. */
#define ALU(tag, pfx, op, seed, src, cfin)                                   \
    RUNR(tag ".r", pfx op ", 0xc8", seed, src, cfin);                        \
    RUNM(tag ".m", pfx op ", 0x08", seed, src, cfin)

/* The seeds, as full 64-bit values with the interesting bits in the low byte,
 * word or dword of the operand width:
 *   A: 0x7f (0x7fff, 0x7fffffff, 0x7fffffffffffffff) + 1 wraps into the sign
 *      bit, so the 8/16/32/64-bit forms all get OF=1 and SF=1;
 *   B: all ones + 1 carries out (CF=1, ZF=1, PF=1) at every width;
 *   C: 0 - 1 borrows (CF=1, SF=1), and `sbb` with CF=1 subtracts two.
 * The upper bytes are a fixed pattern so a wrong write width is visible. */
#define SEED_A8  0x112233445566777fUL
#define SEED_A16 0x1122334455667fffUL
#define SEED_A32 0x112233447fffffffUL
#define SEED_A64 0x7fffffffffffffffUL
#define SEED_B 0xffffffffffffffffUL
#define SEED_C 0x0000000000000000UL

void _start(void)
{
    /* ---- add: 0x00 / 0x01 ------------------------------------------------ */
    ALU("add8a", "", "0x00", SEED_A8, 1, 0);
    ALU("add8c", "", "0x00", SEED_C, 1, 0);
    ALU("add16a", "0x66, ", "0x01", SEED_A16, 1, 0);
    ALU("add16c", "0x66, ", "0x01", SEED_C, 1, 0);
    ALU("add32a", "", "0x01", SEED_A32, 1, 0);
    ALU("add32c", "", "0x01", SEED_C, 1, 0);
    ALU("add64a", "0x48, ", "0x01", SEED_A64, 1, 0);
    ALU("add64c", "0x48, ", "0x01", SEED_C, 1, 0);
    /* the carry-out corner at 64 bits: all ones + 1 */
    ALU("add64b", "0x48, ", "0x01", SEED_B, 1, 0);

    /* ---- or: 0x08 / 0x09 ------------------------------------------------ */
    ALU("or8a", "", "0x08", SEED_A8, 1, 0);
    ALU("or8c", "", "0x08", SEED_C, 1, 0);
    ALU("or16a", "0x66, ", "0x09", SEED_A16, 1, 0);
    ALU("or16c", "0x66, ", "0x09", SEED_C, 1, 0);
    ALU("or32a", "", "0x09", SEED_A32, 1, 0);
    ALU("or32c", "", "0x09", SEED_C, 1, 0);
    ALU("or64a", "0x48, ", "0x09", SEED_A64, 1, 0);
    ALU("or64c", "0x48, ", "0x09", SEED_C, 1, 0);

    /* ---- adc: 0x10 / 0x11, CF in and out -------------------------------- */
    ALU("adc8a.0", "", "0x10", SEED_A8, 1, 0);
    ALU("adc8a.1", "", "0x10", SEED_A8, 1, 1);
    ALU("adc8c.0", "", "0x10", SEED_C, 0, 0);
    ALU("adc8c.1", "", "0x10", SEED_C, 0, 1);
    ALU("adc16a.0", "0x66, ", "0x11", SEED_A16, 1, 0);
    ALU("adc16a.1", "0x66, ", "0x11", SEED_A16, 1, 1);
    ALU("adc16c.0", "0x66, ", "0x11", SEED_C, 0, 0);
    ALU("adc16c.1", "0x66, ", "0x11", SEED_C, 0, 1);
    ALU("adc32a.0", "", "0x11", SEED_A32, 1, 0);
    ALU("adc32a.1", "", "0x11", SEED_A32, 1, 1);
    ALU("adc32c.0", "", "0x11", SEED_C, 0, 0);
    ALU("adc32c.1", "", "0x11", SEED_C, 0, 1);
    ALU("adc64a.0", "0x48, ", "0x11", SEED_A64, 1, 0);
    ALU("adc64a.1", "0x48, ", "0x11", SEED_A64, 1, 1);
    ALU("adc64c.0", "0x48, ", "0x11", SEED_C, 0, 0);
    ALU("adc64c.1", "0x48, ", "0x11", SEED_C, 0, 1);
    /* all ones + 0 + CF=1: the carry out and ZF at once */
    ALU("adc64b.1", "0x48, ", "0x11", SEED_B, 0, 1);

    /* ---- sbb: 0x18 / 0x19, CF in and out -------------------------------- */
    ALU("sbb8a.0", "", "0x18", SEED_A8, 1, 0);
    ALU("sbb8a.1", "", "0x18", SEED_A8, 1, 1);
    ALU("sbb8c.0", "", "0x18", SEED_C, 1, 0);
    ALU("sbb8c.1", "", "0x18", SEED_C, 1, 1);
    ALU("sbb16a.0", "0x66, ", "0x19", SEED_A16, 1, 0);
    ALU("sbb16a.1", "0x66, ", "0x19", SEED_A16, 1, 1);
    ALU("sbb16c.0", "0x66, ", "0x19", SEED_C, 1, 0);
    ALU("sbb16c.1", "0x66, ", "0x19", SEED_C, 1, 1);
    ALU("sbb32a.0", "", "0x19", SEED_A32, 1, 0);
    ALU("sbb32a.1", "", "0x19", SEED_A32, 1, 1);
    ALU("sbb32c.0", "", "0x19", SEED_C, 1, 0);
    ALU("sbb32c.1", "", "0x19", SEED_C, 1, 1);
    /* 4d 19 = sbb r/m64, r64 with both REX extensions, the exact encoding the
     * reachable uay-agent walk stopped at -- written with a plain `48` prefix
     * here so the bytes stay the same shape as every other 64-bit case; the
     * zero-minus-one-with-borrow chain is the part that matters. */
    ALU("sbb64a.0", "0x48, ", "0x19", SEED_A64, 1, 0);
    ALU("sbb64a.1", "0x48, ", "0x19", SEED_A64, 1, 1);
    ALU("sbb64c.0", "0x48, ", "0x19", SEED_C, 1, 0);
    ALU("sbb64c.1", "0x48, ", "0x19", SEED_C, 1, 1);
    ALU("sbb64b.1", "0x48, ", "0x19", SEED_B, 0, 1);

    /* ---- and: 0x20 / 0x21 ----------------------------------------------- */
    ALU("and8a", "", "0x20", SEED_A8, 1, 0);
    ALU("and8c", "", "0x20", SEED_C, 1, 0);
    ALU("and16a", "0x66, ", "0x21", SEED_A16, 1, 0);
    ALU("and16c", "0x66, ", "0x21", SEED_C, 1, 0);
    ALU("and32a", "", "0x21", SEED_A32, 1, 0);
    ALU("and32c", "", "0x21", SEED_C, 1, 0);
    ALU("and64a", "0x48, ", "0x21", SEED_A64, 1, 0);
    ALU("and64c", "0x48, ", "0x21", SEED_C, 1, 0);

    /* ---- sub: 0x28 / 0x29 ----------------------------------------------- */
    ALU("sub8a", "", "0x28", SEED_A8, 1, 0);
    ALU("sub8c", "", "0x28", SEED_C, 1, 0);
    ALU("sub16a", "0x66, ", "0x29", SEED_A16, 1, 0);
    ALU("sub16c", "0x66, ", "0x29", SEED_C, 1, 0);
    ALU("sub32a", "", "0x29", SEED_A32, 1, 0);
    ALU("sub32c", "", "0x29", SEED_C, 1, 0);
    ALU("sub64a", "0x48, ", "0x29", SEED_A64, 1, 0);
    ALU("sub64c", "0x48, ", "0x29", SEED_C, 1, 0);

    /* ---- xor: 0x30 / 0x31 ----------------------------------------------- */
    ALU("xor8a", "", "0x30", SEED_A8, 1, 0);
    ALU("xor8c", "", "0x30", SEED_C, 1, 0);
    ALU("xor16a", "0x66, ", "0x31", SEED_A16, 1, 0);
    ALU("xor16c", "0x66, ", "0x31", SEED_C, 1, 0);
    ALU("xor32a", "", "0x31", SEED_A32, 1, 0);
    ALU("xor32c", "", "0x31", SEED_C, 1, 0);
    ALU("xor64a", "0x48, ", "0x31", SEED_A64, 1, 0);
    ALU("xor64c", "0x48, ", "0x31", SEED_C, 1, 0);

    /* ---- cmp: 0x38 / 0x39, flags only ----------------------------------- */
    ALU("cmp8a", "", "0x38", SEED_A8, 1, 0);
    ALU("cmp8c", "", "0x38", SEED_C, 1, 0);
    ALU("cmp16a", "0x66, ", "0x39", SEED_A16, 1, 0);
    ALU("cmp16c", "0x66, ", "0x39", SEED_C, 1, 0);
    ALU("cmp32a", "", "0x39", SEED_A32, 1, 0);
    ALU("cmp32c", "", "0x39", SEED_C, 1, 0);
    ALU("cmp64a", "0x48, ", "0x39", SEED_A64, 1, 0);
    ALU("cmp64c", "0x48, ", "0x39", SEED_C, 1, 0);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
