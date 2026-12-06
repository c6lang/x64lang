/* SPDX-License-Identifier: MIT */
/* tests/fixtures/cmpxchg.c — the *unlocked* compare-and-exchange, native vs
 * lifted.
 *
 * atomics.c covers `lock cmpxchg` (the atomicrmw/cmpxchg shape the IR chain
 * emits for a locked RMW). This fixture covers what that one cannot: the plain
 * 0f b0/0f b1 forms the compiler emits for a single-threaded compare-exchange,
 * with a *register* destination as well as a memory one, at all four widths.
 *
 * Every case seeds the accumulator with the expected value, seeds the
 * destination with a distinctive 64-bit constant (so a write of the wrong
 * width shows up as a clobbered or preserved upper half), runs exactly one
 * cmpxchg spelled out with `.byte`, and prints the accumulator, the
 * destination and the five flags the instruction left behind. The two
 * architectural outcomes are both exercised per width:
 *
 *   equal    the destination takes the source value, the accumulator is
 *            unchanged, ZF=1 and the flags describe acc - dst == 0;
 *   unequal  the destination is unchanged, the accumulator takes the
 *            destination's old value, ZF=0 and the flags describe
 *            acc - dst.
 *
 * CF/PF/SF/OF are architecturally defined here (unlike setcc-free ALU ops),
 * so all five are printed: a lifter that sets ZF but leaves CF/OF computed
 * from the *post-store* destination, or that commits the flags of the store
 * instead of the comparison, prints a different record.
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

/* tag: accumulator destination-value flags */
static void orec(const char *tag, unsigned long acc, unsigned long dst,
                 unsigned long flags)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(acc);
    ohex(dst);
    ohex(flags);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* The five flags as one 5-bit word: CF ZF SF OF PF in bits 0..4. */
static unsigned char fb[5];

static unsigned long flagword(void)
{
    return (unsigned long)fb[0] | ((unsigned long)fb[1] << 1)
           | ((unsigned long)fb[2] << 2) | ((unsigned long)fb[3] << 3)
           | ((unsigned long)fb[4] << 4);
}

/* The flags are read with setcc into memory: pushfq would add a stack access
 * that has nothing to do with the instruction under test. */
#define GETFLAGS                                                        \
    "setc %[c]\n\tsetz %[z]\n\tsets %[sf]\n\t"                          \
    "seto %[o]\n\tsetp %[p]\n\t"

#define FLAGOUTS                                                        \
    [c] "=m"(fb[0]), [z] "=m"(fb[1]), [sf] "=m"(fb[2]),                 \
    [o] "=m"(fb[3]), [p] "=m"(fb[4])

/* The destination seed is never a plausible accumulator value, so "the store
 * happened" and "the accumulator was reloaded" can never be confused. */
#define SEED 0x1122334455667788UL

static unsigned long long gslot = 0;

/* cmpxchg with a *register* destination: acc in %rax, source in %rdx,
 * destination in %rcx. */
#define CMPXREG(tag, bytes, acc, src, seed)                              \
    do {                                                                 \
        unsigned long long ra = 0;                                       \
        unsigned long long rd = 0;                                       \
        __asm__ volatile ("movq %[a], %%rax\n\t"                         \
                          "movq %[s], %%rdx\n\t"                         \
                          "movq %[sd], %%rcx\n\t"                        \
                          ".byte " bytes "\n\t"                          \
                          "movq %%rax, %[ra]\n\t"                        \
                          "movq %%rcx, %[rd]\n\t"                        \
                          GETFLAGS                                       \
                          : [ra] "=r"(ra), [rd] "=r"(rd), FLAGOUTS       \
                          : [a] "r"((unsigned long long)(acc)),          \
                            [s] "r"((unsigned long long)(src)),          \
                            [sd] "r"((unsigned long long)(seed))         \
                          : "rax", "rdx", "rcx", "cc", "memory");        \
        orec(tag, ra, rd, flagword());                                   \
    } while (0)

/* cmpxchg with a memory destination addressed through %rcx. */
#define CMPXMEM(tag, bytes, acc, src, seed)                              \
    do {                                                                 \
        unsigned long long ra = 0;                                       \
        unsigned long long mem = 0;                                      \
        gslot = (unsigned long long)(seed);                              \
        __asm__ volatile ("movq %[a], %%rax\n\t"                         \
                          "movq %[s], %%rdx\n\t"                         \
                          "leaq %[g], %%rcx\n\t"                         \
                          ".byte " bytes "\n\t"                          \
                          "movq %%rax, %[ra]\n\t"                        \
                          "movq %[g], %[mem]\n\t"                        \
                          GETFLAGS                                       \
                          : [ra] "=r"(ra), [mem] "=r"(mem), FLAGOUTS     \
                          : [a] "r"((unsigned long long)(acc)),          \
                            [s] "r"((unsigned long long)(src)),          \
                            [g] "m"(gslot)                               \
                          : "rax", "rdx", "rcx", "cc", "memory");        \
        orec(tag, ra, mem, flagword());                                  \
    } while (0)

void _start(void)
{
    /* ---- register destination -------------------------------------------
     *
     * 0f b0 /r cmpxchg r/m8, r8; 66 0f b1 /r r/m16; 0f b1 /r r/m32;
     * 48 0f b1 /r r/m64. ModRM 0xd1 = mod 11, reg 2 (%rdx), r/m 1 (%rcx). */
    CMPXREG("cq64.eq", "0x48, 0x0f, 0xb1, 0xd1", SEED, 0xfedcba9876543210UL, SEED);
    CMPXREG("cq64.ne", "0x48, 0x0f, 0xb1, 0xd1", 0x0102030405060708UL,
            0xfedcba9876543210UL, SEED);
    CMPXREG("cq32.eq", "0x0f, 0xb1, 0xd1", 0x55667788UL, 0xaabbccddUL, SEED);
    CMPXREG("cq32.ne", "0x0f, 0xb1, 0xd1", 0x55667788UL, 0xaabbccddUL,
            0x1122334400000000UL);
    CMPXREG("cq16.eq", "0x66, 0x0f, 0xb1, 0xd1", 0x7788UL, 0x1234UL, SEED);
    CMPXREG("cq16.ne", "0x66, 0x0f, 0xb1, 0xd1", 0x7788UL, 0x1234UL,
            0x1122334455661234UL);
    CMPXREG("cq8.eq", "0x0f, 0xb0, 0xd1", 0x88UL, 0x34UL, SEED);
    CMPXREG("cq8.ne", "0x0f, 0xb0, 0xd1", 0x88UL, 0x34UL,
            0x1122334455667734UL);

    /* ---- memory destination ---------------------------------------------
     *
     * ModRM 0x11 = mod 00, reg 2 (%rdx), r/m 1 (%rcx): the slot at (%rcx). */
    CMPXMEM("mq64.eq", "0x48, 0x0f, 0xb1, 0x11", SEED, 0xfedcba9876543210UL, SEED);
    CMPXMEM("mq64.ne", "0x48, 0x0f, 0xb1, 0x11", 0x0102030405060708UL,
            0xfedcba9876543210UL, SEED);
    CMPXMEM("mq32.eq", "0x0f, 0xb1, 0x11", 0x55667788UL, 0xaabbccddUL, SEED);
    CMPXMEM("mq32.ne", "0x0f, 0xb1, 0x11", 0x55667788UL, 0xaabbccddUL,
            0x1122334400000000UL);
    CMPXMEM("mq16.eq", "0x66, 0x0f, 0xb1, 0x11", 0x7788UL, 0x1234UL, SEED);
    CMPXMEM("mq16.ne", "0x66, 0x0f, 0xb1, 0x11", 0x7788UL, 0x1234UL,
            0x1122334455661234UL);
    CMPXMEM("mq8.eq", "0x0f, 0xb0, 0x11", 0x88UL, 0x34UL, SEED);
    CMPXMEM("mq8.ne", "0x0f, 0xb0, 0x11", 0x88UL, 0x34UL, 0x1122334455667734UL);

    /* ---- the flags are the comparison's, not the store's ----------------
     *
     * acc - dst with a borrow (CF=1, SF=1) and a zero difference with a
     * carry-heavy operand, so CF, OF and PF each have to be right.
     * `cmpxchg %rdx,%rcx` again, with acc below dst: 0x10 - 0x20. */
    CMPXREG("cq64.borrow", "0x48, 0x0f, 0xb1, 0xd1", 0x10UL, 0x99UL, 0x20UL);
    /* acc = 0x8000000000000000, dst = 1: CF=0, OF=1 (signed underflow). */
    CMPXREG("cq64.of", "0x48, 0x0f, 0xb1, 0xd1", 0x8000000000000000UL, 0x99UL,
            0x1UL);
    /* acc == dst == 0: ZF=1, PF=1, every other flag 0. */
    CMPXREG("cq64.zero", "0x48, 0x0f, 0xb1, 0xd1", 0UL, 0x99UL, 0UL);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}