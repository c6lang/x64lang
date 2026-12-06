/* SPDX-License-Identifier: MIT */
/* tests/fixtures/shiftcov.c -- the group-2 shift/rotate differential reference.
 *
 * One record per instruction executed, 64 bytes of little-endian u64s:
 *
 *     [0] id   [1] width   [2] a   [3] b (the count)
 *     [4] r0   [5] 0       [6] the five modelled flags   [7] 0
 *
 * `r0` is the *merged* destination register after the instruction: a byte or
 * word write keeps the other 56 bits of the 64-bit register and a 32-bit write
 * clears the upper half, so the record pins the architectural write rule as
 * well as the shifted value. The flag word uses the x86 bit positions this tree
 * models, CF|PF|ZF|SF|OF = 2245; AF is not in it because the tree does not model
 * AF (src/x64/machine.c6's flags_commit masks with -2246).
 *
 * The flags are read back with setc/seto/setz/sets/setp instead of pushfq on
 * purpose: pushfq is a different frontier instruction, and the setcc forms are
 * themselves flag consumers, so one record covers the producer's flag
 * computation and a consumer's decode of it.
 *
 * Exactly what the architecture leaves undefined is left out, and nothing else:
 * OF after a shift or rotate whose *masked* count is above 1. Count 0 and count
 * 1 are compared like every other flag, and the operand/count sweep is built
 * from the boundaries that decide the result:
 *
 *   a: 0, 1, the sign bit alone, all ones, and the 8/16/32/64-bit edges
 *   b: 0, 1, 2, W-1, W, W+1, W+7 and 63/64/65 for the 64-bit forms
 *
 * The count is the instruction's own immediate in the imm8 forms and %cl in the
 * CL forms -- the only form whose masked count is not known when the code is
 * lifted, which is why both are here.
 *
 * Binary format on purpose: the comparison is a byte comparison of two real
 * executions (native and lifted), never expected text.
 *
 * build: the flags tests/insns.sh uses (-nostdlib -static -no-pie -O1 ...)
 */
#define SYS_write 1
#define SYS_exit 60

/* CF|PF|ZF|SF|OF in rflags positions: 1 | 4 | 64 | 128 | 2048. */
#define FW 2245ULL

struct Rec {
    unsigned long long id, w, a, b, r0, r1, fl, pad;
};

static struct Rec R;
static unsigned long long g_id;

static void put(const void *p, unsigned long n)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"((long)n)
                      : "rcx", "r11", "memory");
    (void)ret;
}

static void leave(void)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    (void)ret;
}

static void emit(unsigned long long w, unsigned long long a,
                 unsigned long long b, unsigned long long r0,
                 unsigned long long fl)
{
    unsigned long long m = w >= 64 ? 63ULL : 31ULL;
    R.id = g_id++;
    R.w = w;
    R.a = a;
    R.b = b;
    R.r0 = r0;
    R.r1 = 0;
    /* OF is architecturally undefined for a masked count above 1. */
    R.fl = (b & m) > 1 ? (fl & ~2048ULL) : fl;
    R.pad = 0;
    put(&R, sizeof(R));
}

#define FLAGS(cf, of, zf, sf, pf) \
    ((unsigned long long)(cf) | ((unsigned long long)(zf) << 6) \
     | ((unsigned long long)(sf) << 7) | ((unsigned long long)(pf) << 2) \
     | ((unsigned long long)(of) << 11))

/* RUN(INS, SUF, RM, CNTSTR, CNTVAL, W): one instruction. `x` is the destination
 * in a full 64-bit register so the assembler picks the sub-register the SUF
 * asks for; `y` is what the prelude compares against, so the flags entering the
 * instruction are fully defined (the previous vector cannot leak in). CNTSTR is
 * the count as the assembler sees it ("$3" or "%b6") and CNTVAL the same count
 * as a C value, for the record. */
#define RUN(INS, SUF, RM, CNTSTR, CNTVAL, W) do { \
    unsigned long long x = g_a, y = g_a ^ 0x5a5a5a5a5a5a5a5aULL; \
    unsigned long long cv = (unsigned long long)(CNTVAL); \
    unsigned char cf, of, zf, sf, pf; \
    unsigned char k = (unsigned char)g_k; \
    __asm__ volatile ("cmp" SUF " %" RM "7, %" RM "0\n\t" \
                      INS SUF " " CNTSTR ", %" RM "0\n\t" \
                      "setc %1\n\tseto %2\n\tsetz %3\n\tsets %4\n\tsetp %5" \
                      : "+r"(x), "=q"(cf), "=q"(of), "=q"(zf), "=q"(sf), \
                        "=q"(pf) \
                      : "c"(k), "r"(y) : "cc"); \
    emit((W), g_a, cv, x, FLAGS(cf, of, zf, sf, pf)); \
} while (0)

/* The operands: every one is a boundary the shift family has to get right. */
static const unsigned long long OPS[12] = {
    0ULL,
    1ULL,
    0x7fULL,
    0x80ULL,
    0xffULL,
    0x7fffULL,
    0x8000ULL,
    0x7fffffffULL,
    0x80000000ULL,
    0xffffffffULL,
    0x7fffffffffffffffULL,
    0x8000000000000000ULL,
};

static unsigned long long g_a;
static unsigned long long g_k;

int _start(void)
{
    unsigned long long pi, ki;
    pi = 0;
    while (pi < 12) {
        g_a = OPS[pi];
        ki = 0;
        while (ki < 16) {
            g_k = ki;
            /* shl: 8, 16, 32, 64-bit, imm8 boundaries then the CL form. */
            RUN("shl", "b", "b", "$0", 0, 8);
            RUN("shl", "b", "b", "$1", 1, 8);
            RUN("shl", "b", "b", "$7", 7, 8);
            RUN("shl", "b", "b", "%b6", g_k, 8);
            RUN("shl", "w", "w", "$0", 0, 16);
            RUN("shl", "w", "w", "$1", 1, 16);
            RUN("shl", "w", "w", "$15", 15, 16);
            RUN("shl", "w", "w", "$16", 16, 16);
            RUN("shl", "w", "w", "%b6", g_k, 16);
            RUN("shl", "l", "k", "$0", 0, 32);
            RUN("shl", "l", "k", "$1", 1, 32);
            RUN("shl", "l", "k", "$31", 31, 32);
            RUN("shl", "l", "k", "$32", 32, 32);
            RUN("shl", "l", "k", "%b6", g_k, 32);
            RUN("shl", "q", "q", "$0", 0, 64);
            RUN("shl", "q", "q", "$1", 1, 64);
            RUN("shl", "q", "q", "$63", 63, 64);
            RUN("shl", "q", "q", "$64", 64, 64);
            RUN("shl", "q", "q", "%b6", g_k, 64);
            /* shr */
            RUN("shr", "b", "b", "$0", 0, 8);
            RUN("shr", "b", "b", "$1", 1, 8);
            RUN("shr", "b", "b", "$7", 7, 8);
            RUN("shr", "b", "b", "$8", 8, 8);
            RUN("shr", "b", "b", "%b6", g_k, 8);
            RUN("shr", "w", "w", "$0", 0, 16);
            RUN("shr", "w", "w", "$1", 1, 16);
            RUN("shr", "w", "w", "$15", 15, 16);
            RUN("shr", "w", "w", "$16", 16, 16);
            RUN("shr", "w", "w", "%b6", g_k, 16);
            RUN("shr", "l", "k", "$0", 0, 32);
            RUN("shr", "l", "k", "$1", 1, 32);
            RUN("shr", "l", "k", "$31", 31, 32);
            RUN("shr", "l", "k", "$32", 32, 32);
            RUN("shr", "l", "k", "%b6", g_k, 32);
            RUN("shr", "q", "q", "$0", 0, 64);
            RUN("shr", "q", "q", "$1", 1, 64);
            RUN("shr", "q", "q", "$63", 63, 64);
            RUN("shr", "q", "q", "$64", 64, 64);
            RUN("shr", "q", "q", "%b6", g_k, 64);
            /* sar */
            RUN("sar", "b", "b", "$0", 0, 8);
            RUN("sar", "b", "b", "$1", 1, 8);
            RUN("sar", "b", "b", "$7", 7, 8);
            RUN("sar", "b", "b", "$9", 9, 8);
            RUN("sar", "b", "b", "%b6", g_k, 8);
            RUN("sar", "w", "w", "$0", 0, 16);
            RUN("sar", "w", "w", "$1", 1, 16);
            RUN("sar", "w", "w", "$15", 15, 16);
            RUN("sar", "w", "w", "$17", 17, 16);
            RUN("sar", "w", "w", "%b6", g_k, 16);
            RUN("sar", "l", "k", "$0", 0, 32);
            RUN("sar", "l", "k", "$1", 1, 32);
            RUN("sar", "l", "k", "$31", 31, 32);
            RUN("sar", "l", "k", "$33", 33, 32);
            RUN("sar", "l", "k", "%b6", g_k, 32);
            RUN("sar", "q", "q", "$0", 0, 64);
            RUN("sar", "q", "q", "$1", 1, 64);
            RUN("sar", "q", "q", "$63", 63, 64);
            RUN("sar", "q", "q", "$65", 65, 64);
            RUN("sar", "q", "q", "%b6", g_k, 64);
            /* rol */
            RUN("rol", "b", "b", "$0", 0, 8);
            RUN("rol", "b", "b", "$1", 1, 8);
            RUN("rol", "b", "b", "$7", 7, 8);
            RUN("rol", "b", "b", "$9", 9, 8);
            RUN("rol", "b", "b", "%b6", g_k, 8);
            RUN("rol", "w", "w", "$0", 0, 16);
            RUN("rol", "w", "w", "$1", 1, 16);
            RUN("rol", "w", "w", "$15", 15, 16);
            RUN("rol", "w", "w", "$17", 17, 16);
            RUN("rol", "w", "w", "%b6", g_k, 16);
            RUN("rol", "l", "k", "$0", 0, 32);
            RUN("rol", "l", "k", "$1", 1, 32);
            RUN("rol", "l", "k", "$31", 31, 32);
            RUN("rol", "l", "k", "$33", 33, 32);
            RUN("rol", "l", "k", "%b6", g_k, 32);
            RUN("rol", "q", "q", "$0", 0, 64);
            RUN("rol", "q", "q", "$1", 1, 64);
            RUN("rol", "q", "q", "$63", 63, 64);
            RUN("rol", "q", "q", "$65", 65, 64);
            RUN("rol", "q", "q", "%b6", g_k, 64);
            /* ror */
            RUN("ror", "b", "b", "$0", 0, 8);
            RUN("ror", "b", "b", "$1", 1, 8);
            RUN("ror", "b", "b", "$7", 7, 8);
            RUN("ror", "b", "b", "$9", 9, 8);
            RUN("ror", "b", "b", "%b6", g_k, 8);
            RUN("ror", "w", "w", "$0", 0, 16);
            RUN("ror", "w", "w", "$1", 1, 16);
            RUN("ror", "w", "w", "$15", 15, 16);
            RUN("ror", "w", "w", "$17", 17, 16);
            RUN("ror", "w", "w", "%b6", g_k, 16);
            RUN("ror", "l", "k", "$0", 0, 32);
            RUN("ror", "l", "k", "$1", 1, 32);
            RUN("ror", "l", "k", "$31", 31, 32);
            RUN("ror", "l", "k", "$33", 33, 32);
            RUN("ror", "l", "k", "%b6", g_k, 32);
            RUN("ror", "q", "q", "$0", 0, 64);
            RUN("ror", "q", "q", "$1", 1, 64);
            RUN("ror", "q", "q", "$63", 63, 64);
            RUN("ror", "q", "q", "$65", 65, 64);
            RUN("ror", "q", "q", "%b6", g_k, 64);
            ki++;
        }
        pi++;
    }
    leave();
    __builtin_unreachable();
}