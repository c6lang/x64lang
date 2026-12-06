/* SPDX-License-Identifier: MIT */
/* tests/fixtures/i128.c — the 64x64->128 multiply, signed and unsigned.
 *
 * A 64x64->128 product is a single guest `mulq`/`imulq` on x86-64, which the
 * lifter models as LLVM i128 arithmetic. wasm32 has no 128-bit multiply, so
 * clang lowers that IR to a call to the compiler-rt helper __multi3; the
 * runtime must supply the real 128x128 result or instantiation fails on the
 * unresolved import before the guest runs.
 *
 * Every case loads both operands from a volatile table (so the compiler cannot
 * fold the product), builds the 128-bit values from their 64-bit halves, and
 * compares the full product's HIGH and LOW words with the expected constants.
 * Cases 1..8 are unsigned, 9..16 are signed and carry negative operands; each
 * side of the sign boundary is present, including max*max, cross-term-only
 * products and a product that wraps modulo 2^128. The native gcc binary is the
 * reference: the lifted native and lifted wasm32 runs must print the same
 * bytes and exit with the same status.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 *        (tests/run.sh builds it with the common fixture flags; the wasm leg
 *        links the lifted IR at -O0, which is where __multi3 is requested)
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;
typedef unsigned __int128 u128;
typedef __int128 i128;

/* Type punning keeps the signed cases free of implementation-defined
 * conversions: the machine code sees the same 128-bit register pair. */
typedef union {
    u128 u;
    i128 s;
} Cvt;

/* ---- deterministic output ------------------------------------------------ */

static char obuf[256];
static unsigned int olen;
static unsigned int fails;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf),
                        "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void ohex16(u64 v)
{
    int i = 60;
    while (i >= 0) {
        unsigned d = (unsigned)((v >> i) & 15UL);
        obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        olen = olen + 1;
        i = i - 4;
    }
}

/* ---- the cases ----------------------------------------------------------- */

static volatile u64 operands[][4] = {
    /* alo, ahi, blo, bhi */
    { 0xffffffffffffffffULL, 0x0000000000000000ULL,
      0xffffffffffffffffULL, 0x0000000000000000ULL }, /* 1: max * max */
    { 0xfedcba9876543210ULL, 0x0123456789abcdefULL,
      0x2222222222222222ULL, 0x1111111111111111ULL }, /* 2: dense unsigned */
    { 0x0000000000000000ULL, 0x8000000000000000ULL,
      0x0000000000000003ULL, 0x0000000000000000ULL }, /* 3: 2^127 * 3 wraps */
    { 0x0000000000000000ULL, 0x0000000000000001ULL,
      0xffffffffffffffffULL, 0x0000000000000000ULL }, /* 4: 2^64*(2^64-1) */
    { 0x0000000000000001ULL, 0x0000000000000001ULL,
      0x0000000000000001ULL, 0x0000000000000001ULL }, /* 5: (2^64+1)^2 */
    { 0x0000000000000000ULL, 0x0000000000000000ULL,
      0xffffffffffffffffULL, 0xffffffffffffffffULL }, /* 6: zero operand */
    { 0x0123456789abcdefULL, 0xfedcba9876543210ULL,
      0xf0f0f0f0f0f0f0f0ULL, 0x0f0f0f0f0f0f0f0fULL }, /* 7: bit mix */
    { 0x0000000000000001ULL, 0x0000000000000000ULL,
      0xffffffffffffffffULL, 0xffffffffffffffffULL }, /* 8: one * max */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL,
      0x0000000000000001ULL, 0x0000000000000000ULL }, /* 9: -1 * 1 */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL,
      0xffffffffffffffffULL, 0xffffffffffffffffULL }, /* 10: -1 * -1 */
    { 0xfffffffffffffffdULL, 0xffffffffffffffffULL,
      0x0000000000000005ULL, 0x0000000000000000ULL }, /* 11: -3 * 5 */
    { 0xfedcba9876543210ULL, 0xfedcba9876543210ULL,
      0x2222222222222222ULL, 0x1111111111111111ULL }, /* 12: negative dense */
    { 0x0000000000000000ULL, 0xffffffffffffffffULL,
      0x0000000000000007ULL, 0x0000000000000001ULL }, /* 13: -2^64 * (2^64+7) */
    { 0x0000000000000000ULL, 0x8000000000000000ULL,
      0x0000000000000001ULL, 0x0000000000000000ULL }, /* 14: -2^127 * 1 */
    { 0xfffffffff9c8e5cbULL, 0xffffffffffffffffULL,
      0x0000000000010932ULL, 0x0000000000000000ULL }, /* 15: negative small */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL,
      0x0000000000000000ULL, 0x0000000000000000ULL }, /* 16: -1 * 0 */
};

/* { low, high } of the full 128-bit product, as printed. */
static const u64 expected[][2] = {
    { 0x0000000000000001ULL, 0xfffffffffffffffeULL }, /* 1 */
    { 0xde04b3ebabf4c620ULL, 0x10d6cffc5beeb4adULL }, /* 2 */
    { 0x0000000000000000ULL, 0x8000000000000000ULL }, /* 3 */
    { 0x0000000000000000ULL, 0xffffffffffffffffULL }, /* 4 */
    { 0x0000000000000001ULL, 0x0000000000000002ULL }, /* 5 */
    { 0x0000000000000000ULL, 0x0000000000000000ULL }, /* 6 */
    { 0x8675645342312010ULL, 0x0213243546576878ULL }, /* 7 */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL }, /* 8 */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL }, /* 9 */
    { 0x0000000000000001ULL, 0x0000000000000000ULL }, /* 10 */
    { 0xfffffffffffffff1ULL, 0xffffffffffffffffULL }, /* 11 */
    { 0xde04b3ebabf4c620ULL, 0xef0259f5d5fa630fULL }, /* 12 */
    { 0x0000000000000000ULL, 0xfffffffffffffff9ULL }, /* 13 */
    { 0x0000000000000000ULL, 0x8000000000000000ULL }, /* 14 */
    { 0xfffff98fbf1c04a6ULL, 0xffffffffffffffffULL }, /* 15 */
    { 0x0000000000000000ULL, 0x0000000000000000ULL }, /* 16 */
};

static void ocase(unsigned int id, int is_signed)
{
    Cvt ca;
    Cvt cb;
    Cvt cp;
    u64 lo;
    u64 hi;

    ca.u = ((u128)operands[id - 1][1] << 64) | operands[id - 1][0];
    cb.u = ((u128)operands[id - 1][3] << 64) | operands[id - 1][2];
    if (is_signed)
        cp.s = ca.s * cb.s;
    else
        cp.u = ca.u * cb.u;
    lo = (u64)cp.u;
    hi = (u64)(cp.u >> 64);

    obuf[olen] = 'c';
    obuf[olen + 1] = (char)('0' + (int)(id / 10));
    obuf[olen + 2] = (char)('0' + (int)(id % 10));
    olen = olen + 3;
    obuf[olen] = ' ';
    olen = olen + 1;
    ohex16(hi);
    obuf[olen] = ' ';
    olen = olen + 1;
    ohex16(lo);
    if (lo != expected[id - 1][0] || hi != expected[id - 1][1]) {
        fails = fails + 1;
        obuf[olen] = ' ';
        obuf[olen + 1] = 'F';
        obuf[olen + 2] = 'A';
        obuf[olen + 3] = 'I';
        obuf[olen + 4] = 'L';
        olen = olen + 5;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

int _start(void)
{
    unsigned int i;
    const unsigned int n = (unsigned int)(sizeof operands
                                          / sizeof operands[0]);

    i = 0;
    while (i < n) {
        ocase(i + 1, i >= 8);
        i = i + 1;
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)fails)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
