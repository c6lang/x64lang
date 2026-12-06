/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jcc.c — the condition-code differential, all 16 cc on real code.
 *
 * The same 64-bit compare is evaluated by every form that reads the flags:
 *
 *   - setcc, all 16 encodings, packed into two 64-bit words;
 *   - jcc, all 16 encodings, each as a real taken/not-taken branch;
 *   - cmovcc, all 16 encodings, each selecting one of two distinct sentinels.
 *
 * The operand matrix covers equality, signed less/greater, the signed-overflow
 * boundaries (INT64_MIN-1 and INT64_MAX-(-1)), the unsigned carry/borrow edges,
 * and PF parity. Every record is printed, so a wrong condition is a diff
 * against the native reference rather than a hand-written expectation.
 *
 * This is the fixture that caught cc=15 (`g`/`nle`) computing
 * !(ZF & (SF == OF)) = !ZF || (SF != OF): with (a,b) = (-5,3), `jg` fired and
 * `setg` returned 1 on the native side must be 0.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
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

static void orec(const char *tag, unsigned long a, unsigned long b, int n)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(a);
    if (n > 1) {
        ohex(b);
        obuf[olen] = ':';
        olen = olen + 1;
        obuf[olen] = (char)('0' + n);
        olen = olen + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- setcc: all 16 conditions in one compare ---------------------------- */

static unsigned long t_setcc_all(unsigned long a, unsigned long b, unsigned long *hip)
{
    unsigned char r0 = 0, r1 = 0, r2 = 0, r3 = 0, r4 = 0, r5 = 0, r6 = 0, r7 = 0;
    unsigned char r8 = 0, r9 = 0, r10 = 0, r11 = 0, r12 = 0, r13 = 0, r14 = 0, r15 = 0;
    /* The sixteen byte results go to memory: sixteen byte registers plus the
     * two compared values cannot fit in the register file at once. */
    __asm__ volatile (
        "cmpq %[b], %[a]\n\t"
        "seto %0\n\tsetno %1\n\tsetb %2\n\tsetae %3\n\t"
        "sete %4\n\tsetne %5\n\tsetbe %6\n\tseta %7\n\t"
        "sets %8\n\tsetns %9\n\tsetp %10\n\tsetnp %11\n\t"
        "setl %12\n\tsetge %13\n\tsetle %14\n\tsetg %15\n\t"
        : "=m"(r0), "=m"(r1), "=m"(r2), "=m"(r3), "=m"(r4), "=m"(r5),
          "=m"(r6), "=m"(r7), "=m"(r8), "=m"(r9), "=m"(r10), "=m"(r11),
          "=m"(r12), "=m"(r13), "=m"(r14), "=m"(r15)
        : [a]"r"(a), [b]"r"(b)
        : "cc");
    unsigned long lo = (unsigned long)r0 | ((unsigned long)r1 << 8)
                     | ((unsigned long)r2 << 16) | ((unsigned long)r3 << 24)
                     | ((unsigned long)r4 << 32) | ((unsigned long)r5 << 40)
                     | ((unsigned long)r6 << 48) | ((unsigned long)r7 << 56);
    unsigned long hi = (unsigned long)r8 | ((unsigned long)r9 << 8)
                     | ((unsigned long)r10 << 16) | ((unsigned long)r11 << 24)
                     | ((unsigned long)r12 << 32) | ((unsigned long)r13 << 40)
                     | ((unsigned long)r14 << 48) | ((unsigned long)r15 << 56);
    *hip = hi;
    return lo;
}

/* cmc: complement CF and nothing else. The same sixteen setcc reads the flags
 * after one (and after two, which must land back where it started), so any
 * other flag bit the lifter clobbered -- or a CF it forgot to invert -- shows
 * up in the packed record. */
static unsigned long t_cmc_all(unsigned long a, unsigned long b,
                               unsigned long *hip, int twice)
{
    unsigned char r0 = 0, r1 = 0, r2 = 0, r3 = 0, r4 = 0, r5 = 0, r6 = 0, r7 = 0;
    unsigned char r8 = 0, r9 = 0, r10 = 0, r11 = 0, r12 = 0, r13 = 0, r14 = 0, r15 = 0;
    if (twice != 0) {
        __asm__ volatile (
            "cmpq %[b], %[a]\n\t"
            ".byte 0xf5\n\t"
            ".byte 0xf5\n\t"
            "seto %0\n\tsetno %1\n\tsetb %2\n\tsetae %3\n\tsete %4\n\tsetne %5\n\tsetbe %6\n\tseta %7\n\t"
            "sets %8\n\tsetns %9\n\tsetp %10\n\tsetnp %11\n\tsetl %12\n\tsetge %13\n\tsetle %14\n\tsetg %15\n\t"
            : "=m"(r0), "=m"(r1), "=m"(r2), "=m"(r3), "=m"(r4),
              "=m"(r5), "=m"(r6), "=m"(r7), "=m"(r8), "=m"(r9),
              "=m"(r10), "=m"(r11), "=m"(r12), "=m"(r13),
              "=m"(r14), "=m"(r15)
            : [a]"r"(a), [b]"r"(b)
            : "cc");
    } else {
        __asm__ volatile (
            "cmpq %[b], %[a]\n\t"
            ".byte 0xf5\n\t"
            "seto %0\n\tsetno %1\n\tsetb %2\n\tsetae %3\n\tsete %4\n\tsetne %5\n\tsetbe %6\n\tseta %7\n\t"
            "sets %8\n\tsetns %9\n\tsetp %10\n\tsetnp %11\n\tsetl %12\n\tsetge %13\n\tsetle %14\n\tsetg %15\n\t"
            : "=m"(r0), "=m"(r1), "=m"(r2), "=m"(r3), "=m"(r4),
              "=m"(r5), "=m"(r6), "=m"(r7), "=m"(r8), "=m"(r9),
              "=m"(r10), "=m"(r11), "=m"(r12), "=m"(r13),
              "=m"(r14), "=m"(r15)
            : [a]"r"(a), [b]"r"(b)
            : "cc");
    }
    unsigned long lo = (unsigned long)r0 | ((unsigned long)r1 << 8)
                     | ((unsigned long)r2 << 16) | ((unsigned long)r3 << 24)
                     | ((unsigned long)r4 << 32) | ((unsigned long)r5 << 40)
                     | ((unsigned long)r6 << 48) | ((unsigned long)r7 << 56);
    unsigned long hi = (unsigned long)r8 | ((unsigned long)r9 << 8)
                     | ((unsigned long)r10 << 16) | ((unsigned long)r11 << 24)
                     | ((unsigned long)r12 << 32) | ((unsigned long)r13 << 40)
                     | ((unsigned long)r14 << 48) | ((unsigned long)r15 << 56);
    *hip = hi;
    return lo;
}

/* ---- jcc: one real branch per condition --------------------------------- */

/* r starts at 0; when the condition holds the branch skips `mov $1`, so the
 * function returns 0 for "taken" and 1 for "not taken". */
#define DEF_JCC(name, insn)                                                  \
static unsigned long t_jcc_##name(unsigned long a, unsigned long b)          \
{                                                                            \
    unsigned long r = 0;                                                     \
    __asm__ volatile (                                                       \
        "cmpq %[b], %[a]\n\t"                                                \
        insn " 1f\n\t"                                                       \
        "movq $1, %[r]\n\t"                                                  \
        "1:\n\t"                                                             \
        : [r]"+m"(r) : [a]"r"(a), [b]"r"(b) : "cc", "memory");               \
    return r;                                                                \
}
DEF_JCC(o, "jo")
DEF_JCC(no, "jno")
DEF_JCC(b, "jb")
DEF_JCC(ae, "jae")
DEF_JCC(e, "je")
DEF_JCC(ne, "jne")
DEF_JCC(be, "jbe")
DEF_JCC(a, "ja")
DEF_JCC(s, "js")
DEF_JCC(ns, "jns")
DEF_JCC(p, "jp")
DEF_JCC(np, "jnp")
DEF_JCC(l, "jl")
DEF_JCC(ge, "jge")
DEF_JCC(le, "jle")
DEF_JCC(g, "jg")

static unsigned long jcc_mask(unsigned long a, unsigned long b)
{
    unsigned long m = 0;
    m |= (1UL - t_jcc_o(a, b)) << 0;
    m |= (1UL - t_jcc_no(a, b)) << 1;
    m |= (1UL - t_jcc_b(a, b)) << 2;
    m |= (1UL - t_jcc_ae(a, b)) << 3;
    m |= (1UL - t_jcc_e(a, b)) << 4;
    m |= (1UL - t_jcc_ne(a, b)) << 5;
    m |= (1UL - t_jcc_be(a, b)) << 6;
    m |= (1UL - t_jcc_a(a, b)) << 7;
    m |= (1UL - t_jcc_s(a, b)) << 8;
    m |= (1UL - t_jcc_ns(a, b)) << 9;
    m |= (1UL - t_jcc_p(a, b)) << 10;
    m |= (1UL - t_jcc_np(a, b)) << 11;
    m |= (1UL - t_jcc_l(a, b)) << 12;
    m |= (1UL - t_jcc_ge(a, b)) << 13;
    m |= (1UL - t_jcc_le(a, b)) << 14;
    m |= (1UL - t_jcc_g(a, b)) << 15;
    return m;
}

/* ---- cmovcc: one select per condition ----------------------------------- */

#define DEF_CMOV(name, insn)                                                 \
static unsigned long t_cmov_##name(unsigned long a, unsigned long b)         \
{                                                                            \
    unsigned long d = 0x1111111111111111UL;                                  \
    unsigned long s = 0x2222222222222222UL;                                  \
    __asm__ volatile (                                                       \
        "cmpq %[b], %[a]\n\t"                                                \
        insn " %[s], %[d]\n\t"                                               \
        : [d]"+r"(d) : [a]"r"(a), [b]"r"(b), [s]"r"(s) : "cc");              \
    return d;                                                                \
}
DEF_CMOV(o, "cmovoq")
DEF_CMOV(no, "cmovnoq")
DEF_CMOV(b, "cmovbq")
DEF_CMOV(ae, "cmovaeq")
DEF_CMOV(e, "cmoveq")
DEF_CMOV(ne, "cmovneq")
DEF_CMOV(be, "cmovbeq")
DEF_CMOV(a, "cmovaq")
DEF_CMOV(s, "cmovsq")
DEF_CMOV(ns, "cmovnsq")
DEF_CMOV(p, "cmovpq")
DEF_CMOV(np, "cmovnpq")
DEF_CMOV(l, "cmovlq")
DEF_CMOV(ge, "cmovgeq")
DEF_CMOV(le, "cmovleq")
DEF_CMOV(g, "cmovgq")

static unsigned long cmov_mask(unsigned long a, unsigned long b)
{
    unsigned long m = 0;
    unsigned long s = 0x2222222222222222UL;
    m |= (t_cmov_o(a, b) == s) << 0;
    m |= (t_cmov_no(a, b) == s) << 1;
    m |= (t_cmov_b(a, b) == s) << 2;
    m |= (t_cmov_ae(a, b) == s) << 3;
    m |= (t_cmov_e(a, b) == s) << 4;
    m |= (t_cmov_ne(a, b) == s) << 5;
    m |= (t_cmov_be(a, b) == s) << 6;
    m |= (t_cmov_a(a, b) == s) << 7;
    m |= (t_cmov_s(a, b) == s) << 8;
    m |= (t_cmov_ns(a, b) == s) << 9;
    m |= (t_cmov_p(a, b) == s) << 10;
    m |= (t_cmov_np(a, b) == s) << 11;
    m |= (t_cmov_l(a, b) == s) << 12;
    m |= (t_cmov_ge(a, b) == s) << 13;
    m |= (t_cmov_le(a, b) == s) << 14;
    m |= (t_cmov_g(a, b) == s) << 15;
    return m;
}

/* ---- JRCXZ/JECXZ: the address-size-selected count register --------------- */

/* The asm skips `mov $1` when the count register is zero, so the result is 0
 * for taken and 1 for not taken. The store is to memory so the output register
 * cannot alias RCX, which the instruction tests architecturally. */
static unsigned long t_jrcxz_bare(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "movq %[c], %%rcx\n\t"
        ".byte 0xe3\n\t"
        ".byte 1f - . - 1\n\t"
        "movq $1, %[r]\n\t"
        "1:\n\t"
        : [r]"+m"(r) : [c]"r"(c) : "rcx", "cc", "memory");
    return r;
}

static unsigned long t_jrcxz_67(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "movq %[c], %%rcx\n\t"
        ".byte 0x67, 0xe3\n\t"
        ".byte 1f - . - 1\n\t"
        "movq $1, %[r]\n\t"
        "1:\n\t"
        : [r]"+m"(r) : [c]"r"(c) : "rcx", "cc", "memory");
    return r;
}

static unsigned long t_jrcxz_66(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "movq %[c], %%rcx\n\t"
        ".byte 0x66, 0xe3\n\t"
        ".byte 1f - . - 1\n\t"
        "movq $1, %[r]\n\t"
        "1:\n\t"
        : [r]"+m"(r) : [c]"r"(c) : "rcx", "cc", "memory");
    return r;
}

static unsigned long t_jrcxz_rex(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "movq %[c], %%rcx\n\t"
        ".byte 0x48, 0xe3\n\t"
        ".byte 1f - . - 1\n\t"
        "movq $1, %[r]\n\t"
        "1:\n\t"
        : [r]"+m"(r) : [c]"r"(c) : "rcx", "cc", "memory");
    return r;
}

void _start(void)
{
    /* The operand matrix. Values are unsigned so the C side is exact; the
     * signed interpretation is the instruction's, not the language's. */
    static const unsigned long pairs[][2] = {
        {0x0000000000000000UL, 0x0000000000000000UL}, /* equal, no carry */
        {0x0000000000000005UL, 0x0000000000000005UL}, /* equal, PF parity */
        {0x0000000000000003UL, 0x0000000000000009UL}, /* 3 < 9 */
        {0x0000000000000009UL, 0x0000000000000003UL}, /* 9 > 3 */
        {0xfffffffffffffffbUL, 0x0000000000000003UL}, /* -5 < 3, the cc=15 trap */
        {0x0000000000000003UL, 0xfffffffffffffffbUL}, /* 3 > -5 */
        {0x0000000000000000UL, 0x0000000000000001UL}, /* 0 < 1, CF=1 */
        {0x0000000000000001UL, 0x0000000000000000UL}, /* 1 > 0, CF=0 */
        {0xffffffffffffffffUL, 0x0000000000000000UL}, /* -1 vs 0, CF=0 */
        {0x0000000000000000UL, 0xffffffffffffffffUL}, /* 0 vs -1, CF=1 */
        {0x8000000000000000UL, 0x0000000000000000UL}, /* INT64_MIN vs 0 */
        {0x0000000000000000UL, 0x8000000000000000UL}, /* 0 vs INT64_MIN */
        {0x8000000000000000UL, 0x0000000000000001UL}, /* INT64_MIN - 1 overflows */
        {0x7fffffffffffffffUL, 0xffffffffffffffffUL}, /* INT64_MAX - (-1) overflows */
        {0x7fffffffffffffffUL, 0x0000000000000001UL}, /* INT64_MAX > 1 */
        {0x0000000000000001UL, 0x7fffffffffffffffUL}, /* 1 < INT64_MAX */
        {0x00000000000000ffUL, 0xffffffffffffff00UL}, /* PF from the low byte */
        {0x0000000000001234UL, 0x0000000000005678UL}, /* plain unsigned less */
    };
    unsigned long i = 0;
    unsigned long n = sizeof(pairs) / sizeof(pairs[0]);

    while (i < n) {
        unsigned long a = pairs[i][0];
        unsigned long b = pairs[i][1];
        unsigned long hi = 0;
        unsigned long lo = t_setcc_all(a, b, &hi);
        unsigned long jm = jcc_mask(a, b);
        unsigned long cm = cmov_mask(a, b);
        orec("pair", a, b, 2);
        orec("scc", lo, hi, 2);
        {
            unsigned long chi = 0;
            unsigned long clo = t_cmc_all(a, b, &chi, 0);
            orec("cmc", clo, chi, 2);
        }
        orec("jcc", jm, 0, 1);
        orec("cmv", cm, 0, 1);
        i = i + 1;
    }

    /* cmc twice: the second one must restore exactly the flags the first
     * complemented, which a "set CF" or a flags_commit-style rewrite would not. */
    {
        unsigned long chi = 0;
        unsigned long clo = t_cmc_all(0, 1, &chi, 2);
        orec("cmc2", clo, chi, 2);
    }

    /* JRCXZ: the default address size is RCX, 0x67 selects ECX, and 0x66/REX
     * leave RCX in place (all four probed on hardware). */
    orec("jrcxz_0", t_jrcxz_bare(0), 0, 1);
    orec("jrcxz_hi", t_jrcxz_bare(0x100000000UL), 0, 1);
    orec("jecxz_hi", t_jrcxz_67(0x100000000UL), 0, 1);
    orec("jecxz_lo", t_jrcxz_67(0x1UL), 0, 1);
    orec("jrcxz66_hi", t_jrcxz_66(0x100000000UL), 0, 1);
    orec("jrcxz66_0", t_jrcxz_66(0), 0, 1);
    orec("jrcxzrex_hi", t_jrcxz_rex(0x100000000UL), 0, 1);
    orec("jrcxzrex_0", t_jrcxz_rex(0), 0, 1);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
