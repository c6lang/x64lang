/* SPDX-License-Identifier: MIT */
/* tests/fixtures/tzcnt.c — tzcnt/lzcnt at every width, native vs lifted.
 *
 * The encodings are spelled out with `.byte`, so the instruction under test is
 * exactly the one the decoder sees, never whatever gcc would pick for the same
 * source. Every case seeds a 64-bit destination register (so a wrong write
 * width shows up as a clobbered or preserved upper half), runs one count scan,
 * and prints the destination plus the five flags the model carries: CF, ZF,
 * SF, OF and PF.
 *
 * The encodings are `f3 0f bc` / `f3 0f bd`: the bsf/bsr pair with a
 * *mandatory* F3 prefix. Unlike bsf/bsr, the count is defined for every
 * source, so this fixture compares the values against the CPU unconditionally:
 *
 *   - a zero source counts all 16/32/64 bits, so the result is the operand
 *     size and CF is set;
 *   - ZF is set iff the result is zero, i.e. iff the bit scanned from (the
 *     lowest for tzcnt, the highest for lzcnt) is set;
 *   - SF and OF are architecturally cleared.
 *
 * AF and PF are architecturally undefined. AF is not modelled by the lifter at
 * all (docs/semantics.md 3.1), so it is never printed; PF is the documented
 * deterministic choice of docs/semantics.md 2.2 (committed as 0, which is what
 * the CPU in this test rig does), so it *is* printed and the differential pins
 * the choice against native execution.
 *
 * The 16- and 32-bit forms also carry cases whose set bit is *above* the
 * operand width (1 << 16, 1 << 32): the operand is zero, so CF must be 1 and
 * the result must be the operand size, which is what pins the width of the
 * load and of the count. The reordered `f3 66` spelling is a 16-bit tzcnt/lzcnt
 * too; hardware accepts both prefix orders, so both are here.
 *
 * Host requirement: `f3 0f bc`/`f3 0f bd` are tzcnt/lzcnt only on a CPU with
 * BMI1. On a CPU without it they execute as plain bsf/bsr, the zero-source
 * records differ from the lifted run, and this differential fails loudly --
 * exactly like a missing cross toolchain fails M4 rather than skipping.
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

/* One record: tag, the destination register, and the five packed flag bits
 * (CF bit 0, ZF bit 1, SF bit 2, OF bit 3, PF bit 4). */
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

/* ---- shared case machinery ---------------------------------------------- */

/* The destination seed is a full 64-bit constant with a distinctive upper
 * half, so both a 32-bit write (which must clear the upper half) and a 16-bit
 * write (which must merge) are visible in the record. It is never a plausible
 * count, so a lifter that stored the source instead of the count cannot pass
 * by accident. */
#define SEED 0x1122334455667788UL

static unsigned char fcf = 0;
static unsigned char fzf = 0;
static unsigned char fsf = 0;
static unsigned char fof = 0;
static unsigned char fpf = 0;

static unsigned long flagval(void)
{
    return (unsigned long)fcf | ((unsigned long)fzf << 1)
         | ((unsigned long)fsf << 2) | ((unsigned long)fof << 3)
         | ((unsigned long)fpf << 4);
}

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
                          "setc %[cf]\n\t"                                  \
                          "setz %[zf]\n\t"                                  \
                          "sets %[sf]\n\t"                                  \
                          "seto %[of]\n\t"                                  \
                          "setp %[pf]\n\t"                                  \
                          : [v] "=r"(v), [cf] "=m"(fcf), [zf] "=m"(fzf),    \
                            [sf] "=m"(fsf), [of] "=m"(fof), [pf] "=m"(fpf)  \
                          : [sd] "r"((unsigned long long)(seed)),           \
                            [sv] "r"((unsigned long long)(src))             \
                          : "rax", "rcx", "cc", "memory");                  \
        orec(tag, v, flagval());                                             \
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
                          "setc %[cf]\n\t"                                  \
                          "setz %[zf]\n\t"                                  \
                          "sets %[sf]\n\t"                                  \
                          "seto %[of]\n\t"                                  \
                          "setp %[pf]\n\t"                                  \
                          : [v] "=r"(v), [cf] "=m"(fcf), [zf] "=m"(fzf),    \
                            [sf] "=m"(fsf), [of] "=m"(fof), [pf] "=m"(fpf)  \
                          : [gm] "m"(gsrc),                                \
                            [sd] "r"((unsigned long long)(seed))            \
                          : "rax", "rcx", "cc", "memory");                  \
        orec(tag, v, flagval());                                             \
    } while (0)

void _start(void)
{
    /* ---- tzcnt r64, r/m64: f3 48 0f bc -------------------------------- */
    RUNR("tz64.z", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 0UL, SEED);
    RUNR("tz64.1", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("tz64.2", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 2UL, SEED);
    RUNR("tz64.62", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 0x4000000000000000UL, SEED);
    RUNR("tz64.63", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 0x8000000000000000UL, SEED);
    RUNR("tz64.b3", "0xf3, 0x48, 0x0f, 0xbc, 0xc1", 0x8000000000000003UL, SEED);
    RUNM("tz64m.8", "0xf3, 0x48, 0x0f, 0xbc, 0x01", 0x100UL, SEED);
    RUNM("tz64m.z", "0xf3, 0x48, 0x0f, 0xbc, 0x01", 0UL, SEED);

    /* ---- lzcnt r64, r/m64: f3 48 0f bd -------------------------------- */
    RUNR("lz64.z", "0xf3, 0x48, 0x0f, 0xbd, 0xc1", 0UL, SEED);
    RUNR("lz64.1", "0xf3, 0x48, 0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("lz64.2", "0xf3, 0x48, 0x0f, 0xbd, 0xc1", 2UL, SEED);
    RUNR("lz64.msb", "0xf3, 0x48, 0x0f, 0xbd, 0xc1", 0x8000000000000000UL, SEED);
    RUNR("lz64.b40", "0xf3, 0x48, 0x0f, 0xbd, 0xc1", 0x0000010000000000UL, SEED);
    RUNM("lz64m.9", "0xf3, 0x48, 0x0f, 0xbd, 0x01", 0x200UL, SEED);
    RUNM("lz64m.z", "0xf3, 0x48, 0x0f, 0xbd, 0x01", 0UL, SEED);

    /* ---- tzcnt r32, r/m32: the default width, a 32-bit write ---------- */
    RUNR("tz32.z", "0xf3, 0x0f, 0xbc, 0xc1", 0UL, SEED);
    RUNR("tz32.1", "0xf3, 0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("tz32.31", "0xf3, 0x0f, 0xbc, 0xc1", 0x80000000UL, SEED);
    /* Bit 32 is outside the 32-bit operand: the operand is zero, so the
     * result is 32 and CF is set. */
    RUNR("tz32.cut", "0xf3, 0x0f, 0xbc, 0xc1", 0x0000000100000000UL, SEED);
    RUNM("tz32m.16", "0xf3, 0x0f, 0xbc, 0x01", 0x0000000000010000UL, SEED);
    RUNM("tz32m.1", "0xf3, 0x0f, 0xbc, 0x01", 1UL, SEED);

    /* ---- lzcnt r32, r/m32 --------------------------------------------- */
    RUNR("lz32.z", "0xf3, 0x0f, 0xbd, 0xc1", 0UL, SEED);
    RUNR("lz32.1", "0xf3, 0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("lz32.msb", "0xf3, 0x0f, 0xbd, 0xc1", 0x80000000UL, SEED);
    RUNR("lz32.cut", "0xf3, 0x0f, 0xbd, 0xc1", 0x0000000100000000UL, SEED);
    RUNM("lz32m.20", "0xf3, 0x0f, 0xbd, 0x01", 0x0000000000100000UL, SEED);
    RUNM("lz32m.z", "0xf3, 0x0f, 0xbd, 0x01", 0UL, SEED);

    /* ---- tzcnt r16, r/m16: 66 f3, a merge into the upper 48 bits ------ */
    RUNR("tz16.z", "0x66, 0xf3, 0x0f, 0xbc, 0xc1", 0UL, SEED);
    RUNR("tz16.1", "0x66, 0xf3, 0x0f, 0xbc, 0xc1", 1UL, SEED);
    RUNR("tz16.15", "0x66, 0xf3, 0x0f, 0xbc, 0xc1", 0x8000UL, SEED);
    /* Bit 16 is outside the 16-bit operand: result 16, CF set. */
    RUNR("tz16.cut", "0x66, 0xf3, 0x0f, 0xbc, 0xc1", 0x0000000000010000UL, SEED);
    RUNM("tz16m.7", "0x66, 0xf3, 0x0f, 0xbc, 0x01", 0x80UL, SEED);
    RUNM("tz16m.z", "0x66, 0xf3, 0x0f, 0xbc, 0x01", 0UL, SEED);
    /* The reordered spelling is the same 16-bit tzcnt on hardware. */
    RUNR("tz16r.z", "0xf3, 0x66, 0x0f, 0xbc, 0xc1", 0UL, SEED);

    /* ---- lzcnt r16, r/m16 --------------------------------------------- */
    RUNR("lz16.z", "0x66, 0xf3, 0x0f, 0xbd, 0xc1", 0UL, SEED);
    RUNR("lz16.1", "0x66, 0xf3, 0x0f, 0xbd, 0xc1", 1UL, SEED);
    RUNR("lz16.msb", "0x66, 0xf3, 0x0f, 0xbd, 0xc1", 0x8000UL, SEED);
    RUNR("lz16.cut", "0x66, 0xf3, 0x0f, 0xbd, 0xc1", 0x0000000000010000UL, SEED);
    RUNM("lz16m.8", "0x66, 0xf3, 0x0f, 0xbd, 0x01", 0x100UL, SEED);
    RUNM("lz16m.z", "0x66, 0xf3, 0x0f, 0xbd, 0x01", 0UL, SEED);
    RUNR("lz16r.msb", "0xf3, 0x66, 0x0f, 0xbd, 0xc1", 0x8000UL, SEED);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
