/* SPDX-License-Identifier: MIT */
/* tests/c99/support_test.c — self test for src/x64/c99/support/x64c_c99.c.
 *
 * Built and run by tests/c99/support.sh in several configurations (gcc and
 * clang; native __int128 vs the portable {lo,hi} engine; __atomic_* vs the
 * volatile fallback; compiler bit builtins vs the portable SWAR loops).
 * Every check pins an absolute value, so all configurations must print the
 * same ok lines.
 *
 * The references are written independently of the library: 128-bit mul/div/
 * shift are bit-serial loops here, the fcmp expectations come from a
 * (comparison class -> predicate) truth table instead of the C operators, and
 * the bit-count references are plain loops.
 *
 * No time, no random seed: the LCG below is fixed, so a failure reproduces.
 */

/* Included by relative path so the acceptance command needs no -I flag. */
#include "../../src/x64/c99/support/x64c_c99.h"

#include <math.h> /* NAN / INFINITY only; no libm call is made */
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int g_ok;
static int g_fail;

static void check(const char *what, int cond)
{
    if (cond) {
        g_ok++;
        printf("ok %s\n", what);
    } else {
        g_fail++;
        printf("FAIL: %s\n", what);
    }
}

/* ---- deterministic pseudo random --------------------------------------- */

static x64c_u64 g_rng = 0x243f6a8885a308d3ULL;

static x64c_u64 rnd64(void)
{
    g_rng = g_rng * 6364136223846793005ULL + 1442695040888963407ULL;
    return g_rng;
}

static x64c_u128 rnd128(void)
{
    x64c_u128 r;

    r.lo = rnd64();
    r.hi = rnd64();
    return r;
}

static x64c_u128 mk(x64c_u64 lo, x64c_u64 hi)
{
    x64c_u128 r;

    r.lo = lo;
    r.hi = hi;
    return r;
}

static int same(x64c_u128 a, x64c_u128 b)
{
    return a.lo == b.lo && a.hi == b.hi;
}

static int is(x64c_u128 a, x64c_u64 lo, x64c_u64 hi)
{
    return a.lo == lo && a.hi == hi;
}

static void dump(const char *label, x64c_u128 a, x64c_u128 b,
                 x64c_u128 want, x64c_u128 got)
{
    printf("FAIL detail: %s a=%016llx:%016llx b=%016llx:%016llx "
           "want=%016llx:%016llx got=%016llx:%016llx\n",
           label, (unsigned long long)a.hi, (unsigned long long)a.lo,
           (unsigned long long)b.hi, (unsigned long long)b.lo,
           (unsigned long long)want.hi, (unsigned long long)want.lo,
           (unsigned long long)got.hi, (unsigned long long)got.lo);
}

/* ---- independent 128-bit references (bit serial) ----------------------- */

static unsigned ref_bit(x64c_u128 a, unsigned i)
{
    if (i >= 64)
        return (unsigned)((a.hi >> (i - 64)) & 1u);
    return (unsigned)((a.lo >> i) & 1u);
}

static x64c_u128 ref_setbit(x64c_u128 a, unsigned i)
{
    if (i >= 64)
        a.hi |= ((x64c_u64)1) << (i - 64);
    else
        a.lo |= ((x64c_u64)1) << i;
    return a;
}

static x64c_u128 ref_add(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 r;

    r.lo = a.lo + b.lo;
    r.hi = a.hi + b.hi + ((r.lo < a.lo) ? 1u : 0u);
    return r;
}

static x64c_u128 ref_neg(x64c_u128 a)
{
    x64c_u128 z;

    z.lo = 0;
    z.hi = 0;
    return ref_add(z, mk(0u - a.lo, 0u - a.hi - ((a.lo != 0) ? 1u : 0u)));
}

static x64c_u128 ref_sub(x64c_u128 a, x64c_u128 b)
{
    return ref_add(a, ref_neg(b));
}

/* mode 0 = shl, 1 = lshr, 2 = ashr */
static x64c_u128 ref_shift(x64c_u128 a, unsigned n, int mode)
{
    x64c_u128 r;
    int sign = (int)(a.hi >> 63);
    unsigned k;

    r.lo = 0;
    r.hi = 0;
    for (k = 0; k < 128; k++) {
        unsigned src;
        unsigned bit;

        if (mode == 0)
            src = (k >= n) ? (k - n) : 128u;
        else
            src = k + n;
        if (src < 128)
            bit = ref_bit(a, src);
        else if (mode == 2)
            bit = (unsigned)sign;
        else
            bit = 0;
        if (bit != 0)
            r = ref_setbit(r, k);
    }
    return r;
}

static x64c_u128 ref_shl(x64c_u128 a, unsigned n) { return ref_shift(a, n, 0); }

static x64c_u128 ref_lshr(x64c_u128 a, unsigned n) { return ref_shift(a, n, 1); }

static x64c_u128 ref_ashr(x64c_u128 a, unsigned n) { return ref_shift(a, n, 2); }

static int ref_ult(x64c_u128 a, x64c_u128 b)
{
    if (a.hi != b.hi)
        return a.hi < b.hi;
    return a.lo < b.lo;
}

static int ref_slt(x64c_u128 a, x64c_u128 b)
{
    int na = (int)(a.hi >> 63);
    int nb = (int)(b.hi >> 63);

    if (na != nb)
        return na;
    return ref_ult(a, b);
}

static x64c_u128 ref_mul(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 acc = mk(0, 0);
    unsigned i;

    for (i = 0; i < 128; i++)
        if (ref_bit(b, i) != 0)
            acc = ref_add(acc, ref_shl(a, i));
    return acc;
}

static void ref_divmod(x64c_u128 a, x64c_u128 b, x64c_u128 *q, x64c_u128 *r)
{
    x64c_u128 rem = mk(0, 0);
    x64c_u128 quo = mk(0, 0);
    int i;

    for (i = 127; i >= 0; i--) {
        rem = ref_shl(rem, 1);
        rem.lo |= ref_bit(a, (unsigned)i);
        if (!ref_ult(rem, b)) {
            rem = ref_sub(rem, b);
            quo = ref_setbit(quo, (unsigned)i);
        }
    }
    *q = quo;
    *r = rem;
}

static x64c_u128 ref_udiv(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 q;
    x64c_u128 r;

    ref_divmod(a, b, &q, &r);
    return q;
}

static x64c_u128 ref_urem(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 q;
    x64c_u128 r;

    ref_divmod(a, b, &q, &r);
    return r;
}

static x64c_u128 ref_sdiv(x64c_u128 a, x64c_u128 b)
{
    int na = (int)(a.hi >> 63);
    int nb = (int)(b.hi >> 63);
    x64c_u128 q = ref_udiv(na ? ref_neg(a) : a, nb ? ref_neg(b) : b);

    return (na != nb) ? ref_neg(q) : q;
}

static x64c_u128 ref_srem(x64c_u128 a, x64c_u128 b)
{
    int na = (int)(a.hi >> 63);
    int nb = (int)(b.hi >> 63);
    x64c_u128 r = ref_urem(na ? ref_neg(a) : a, nb ? ref_neg(b) : b);

    return na ? ref_neg(r) : r;
}

/* ---- i128 arithmetic --------------------------------------------------- */

typedef x64c_u128 (*bin128)(x64c_u128, x64c_u128);
typedef x64c_u128 (*shift128)(x64c_u128, x64c_u32);
typedef x64c_u128 (*refshift128)(x64c_u128, unsigned);

static int check_bin(const char *label, bin128 fn, bin128 rf, int bits128)
{
    int i;

    for (i = 0; i < 4000; i++) {
        x64c_u128 a = rnd128();
        x64c_u128 b = rnd128();
        x64c_u128 want;
        x64c_u128 got;

        if (bits128 == 0) {
            /* narrow operands too: keep the high limbs sparse sometimes */
            if ((i & 3) == 0) {
                b.hi = 0;
                a.hi &= 0xffffffffULL;
            }
        } else {
            /* Mix the divisor classes: tiny, full-width positive, huge
             * negative, and a power of two.  Never zero. */
            switch (i & 3) {
            case 0:
                b.hi = 0;
                b.lo = (rnd64() % 1000u) + 1u;
                break;
            case 1:
                b.hi = 0;
                if (b.lo == 0)
                    b.lo = 1u;
                break;
            case 2:
                b.hi |= 0x8000000000000000ULL;
                b.lo |= 1u;
                break;
            default:
                b.hi = 0;
                b.lo = ((x64c_u64)1) << (rnd64() % 64u);
                break;
            }
        }
        want = rf(a, b);
        got = fn(a, b);
        if (!same(want, got)) {
            dump(label, a, b, want, got);
            return 0;
        }
    }
    return 1;
}

static int check_shift(const char *label, shift128 fn, refshift128 rf)
{
    int i;

    for (i = 0; i < 2000; i++) {
        x64c_u128 a = rnd128();
        x64c_u32 n = (x64c_u32)(rnd64() % 141u);
        x64c_u128 want = rf(a, n);
        x64c_u128 got = fn(a, n);

        if (!same(want, got)) {
            dump(label, a, mk(n, 0), want, got);
            return 0;
        }
    }
    return 1;
}

static void test_i128_arith(void)
{
    check("i128 add x4000", check_bin("add", x64c_u128_add, ref_add, 0));
    check("i128 sub x4000", check_bin("sub", x64c_u128_sub, ref_sub, 0));
    check("i128 mul x4000 exact",
          check_bin("mul", x64c_u128_mul, ref_mul, 0));
    check("i128 udiv x4000", check_bin("udiv", x64c_u128_udiv, ref_udiv, 1));
    check("i128 urem x4000", check_bin("urem", x64c_u128_urem, ref_urem, 1));
    check("i128 sdiv x4000", check_bin("sdiv", x64c_u128_sdiv, ref_sdiv, 1));
    check("i128 srem x4000", check_bin("srem", x64c_u128_srem, ref_srem, 1));

    check("i128 shl x2000", check_shift("shl", x64c_u128_shl, ref_shl));
    check("i128 lshr x2000", check_shift("lshr", x64c_u128_lshr, ref_lshr));
    check("i128 ashr x2000", check_shift("ashr", x64c_u128_ashr, ref_ashr));

    /* pinned: two's-complement wrap, truncating division, INT_MIN edge cases */
    check("i128 0xffff.. + 1 == 0",
          is(x64c_u128_add(mk(0xffffffffffffffffULL, 0xffffffffffffffffULL),
                           mk(1, 0)), 0, 0));
    check("i128 udiv by 0 returns 0 (unreachable by construction)",
          is(x64c_u128_udiv(mk(7, 0), mk(0, 0)), 0, 0));
    check("i128 urem by 0 returns 0 (unreachable by construction)",
          is(x64c_u128_urem(mk(7, 0), mk(0, 0)), 0, 0));
    check("i128 all div/rem by 0 return 0 and do not crash",
          is(x64c_u128_udiv(mk(7, 0), mk(0, 0)), 0, 0)
              && is(x64c_u128_urem(mk(7, 0), mk(0, 0)), 0, 0)
              && is(x64c_u128_sdiv(mk(7, 0), mk(0, 0)), 0, 0)
              && is(x64c_u128_srem(mk(7, 0), mk(0, 0)), 0, 0));
    /* The lifter traps on a zero divisor before these calls, so the support
     * layer only has to be defined and crash-free: all four return 0. */
    check("i128 sdiv by 0 returns 0 (unreachable by construction)",
          is(x64c_u128_sdiv(mk(7, 0), mk(0, 0)), 0, 0));
    check("i128 srem by 0 returns 0 (unreachable by construction)",
          is(x64c_u128_srem(mk(7, 0), mk(0, 0)), 0, 0));
    check("i128 INT_MIN / -1 wraps to INT_MIN",
          is(x64c_u128_sdiv(mk(0, 0x8000000000000000ULL),
                            mk(0xffffffffffffffffULL, 0xffffffffffffffffULL)),
             0, 0x8000000000000000ULL));
    check("i128 INT_MIN % -1 is 0",
          is(x64c_u128_srem(mk(0, 0x8000000000000000ULL),
                            mk(0xffffffffffffffffULL, 0xffffffffffffffffULL)),
             0, 0));
    /* INT_MIN divided by a positive divisor exercises the |INT_MIN| path of
     * the portable engine (neg128(INT_MIN) wraps back to 2^127 as unsigned). */
    check("i128 INT_MIN / 2 == -2^126",
          is(x64c_u128_sdiv(mk(0, 0x8000000000000000ULL), mk(2, 0)),
             0, 0xc000000000000000ULL));
    check("i128 INT_MIN % 2 == 0",
          is(x64c_u128_srem(mk(0, 0x8000000000000000ULL), mk(2, 0)), 0, 0));
    check("i128 INT_MIN / 3 == -floor(2^127/3)",
          is(x64c_u128_sdiv(mk(0, 0x8000000000000000ULL), mk(3, 0)),
             0x5555555555555556ULL, 0xd555555555555555ULL));
    check("i128 INT_MIN % 3 == -2",
          is(x64c_u128_srem(mk(0, 0x8000000000000000ULL), mk(3, 0)),
             0xfffffffffffffffeULL, 0xffffffffffffffffULL));
    check("i128 sdiv truncates toward zero (-7/2 == -3)",
          is(x64c_u128_sdiv(mk((x64c_u64)-7, (x64c_u64)-1), mk(2, 0)),
             (x64c_u64)-3, (x64c_u64)-1));
    check("i128 srem sign follows dividend (-7%2 == -1)",
          is(x64c_u128_srem(mk((x64c_u64)-7, (x64c_u64)-1), mk(2, 0)),
             (x64c_u64)-1, (x64c_u64)-1));
    check("i128 7/2 == 3", is(x64c_u128_udiv(mk(7, 0), mk(2, 0)), 3, 0));
    check("i128 7/-2 signed == -3",
          is(x64c_u128_sdiv(mk(7, 0), mk((x64c_u64)-2, (x64c_u64)-1)),
             (x64c_u64)-3, (x64c_u64)-1));
}

static void test_i128_shift(void)
{
    static const x64c_u32 counts[] = { 0, 1, 31, 32, 63, 64, 65, 95, 127, 128, 129, 200 };
    x64c_u128 neg = mk(0xffffffffffffffffULL, 0xffffffffffffffffULL); /* -1 */
    unsigned k;

    for (k = 0; k < sizeof counts / sizeof counts[0]; k++) {
        if (counts[k] < 128) {
            x64c_u128 one = mk(1, 0);
            x64c_u128 want = ref_shl(one, counts[k]);

            if (!same(x64c_u128_shl(one, counts[k]), want)) {
                printf("FAIL detail: shl count %u\n", (unsigned)counts[k]);
                check("i128 shl pinned counts", 0);
                return;
            }
        }
    }
    check("i128 shl pinned counts", 1);
    check("i128 shl 128 == 0", is(x64c_u128_shl(mk(1, 0), 128), 0, 0));
    check("i128 shl 200 == 0", is(x64c_u128_shl(mk(1, 0), 200), 0, 0));
    check("i128 lshr 128 == 0",
          is(x64c_u128_lshr(mk(0xffffffffffffffffULL, 0xffffffffffffffffULL), 128),
             0, 0));
    check("i128 ashr 127 of 2^127-1 == 0",
          is(x64c_u128_ashr(mk(0xffffffffffffffffULL, 0x7fffffffffffffffULL), 127),
             0, 0));
    check("i128 ashr 128 of negative sign fills",
          is(x64c_u128_ashr(neg, 128), 0xffffffffffffffffULL,
             0xffffffffffffffffULL));
    check("i128 ashr 64 of negative sign fills high",
          is(x64c_u128_ashr(neg, 64), 0xffffffffffffffffULL,
             0xffffffffffffffffULL));
    check("i128 ashr 1 of -2 == -1",
          is(x64c_u128_ashr(mk((x64c_u64)-2, (x64c_u64)-1), 1),
             0xffffffffffffffffULL, 0xffffffffffffffffULL));
    check("i128 lshr 1 of -1",
          is(x64c_u128_lshr(mk(0xffffffffffffffffULL, 0xffffffffffffffffULL), 1),
             0xffffffffffffffffULL, 0x7fffffffffffffffULL));
    check("i128 shl 0 identity", is(x64c_u128_shl(mk(0, 0x0123456789abcdefULL), 0),
                                    0, 0x0123456789abcdefULL));
}

static void test_i128_cmp(void)
{
    int i;
    int ok = 1;

    for (i = 0; i < 4000 && ok != 0; i++) {
        x64c_u128 a = rnd128();
        x64c_u128 b = rnd128();

        if ((x64c_u128_ult(a, b) != 0) != ref_ult(a, b))
            ok = 0;
        if ((x64c_u128_slt(a, b) != 0) != ref_slt(a, b))
            ok = 0;
        if ((x64c_u128_ule(a, b) != 0) != !ref_ult(b, a))
            ok = 0;
        if ((x64c_u128_sle(a, b) != 0) != !ref_slt(b, a))
            ok = 0;
        if ((x64c_u128_eq(a, b) != 0) != same(a, b))
            ok = 0;
        if ((x64c_u128_ne(a, b) != 0) != !same(a, b))
            ok = 0;
    }
    check("i128 compares x4000", ok);

    check("i128 slt INT_MIN < 0",
          x64c_u128_slt(mk(0, 0x8000000000000000ULL), mk(0, 0)) == 1);
    check("i128 ult INT_MIN > 0",
          x64c_u128_ult(mk(0, 0x8000000000000000ULL), mk(0, 0)) == 0);
    check("i128 ule equal", x64c_u128_ule(mk(5, 5), mk(5, 5)) == 1);
    check("i128 sle equal", x64c_u128_sle(mk(5, 5), mk(5, 5)) == 1);
    check("i128 ne equal", x64c_u128_ne(mk(5, 5), mk(5, 5)) == 0);
    check("i128 ne differ in hi only",
          x64c_u128_ne(mk(0, 1), mk(0, 2)) == 1);
    check("i128 slt -1 < 1",
          x64c_u128_slt(mk(0xffffffffffffffffULL, 0xffffffffffffffffULL),
                        mk(1, 0)) == 1);
}

static void test_i128_conv(void)
{
    x64c_u128 v = mk(0x1122334455667788ULL, 0x99aabbccddeeff00ULL);

    check("i128 trunc8", x64c_u128_trunc8(v) == 0x88);
    check("i128 trunc16", x64c_u128_trunc16(v) == 0x7788);
    check("i128 trunc32", x64c_u128_trunc32(v) == 0x55667788u);
    check("i128 trunc64", x64c_u128_trunc64(v) == 0x1122334455667788ULL);

    check("i128 zext8", is(x64c_u128_zext8(0xff), 0xff, 0));
    check("i128 zext16", is(x64c_u128_zext16(0xffff), 0xffff, 0));
    check("i128 zext32", is(x64c_u128_zext32(0xffffffffu), 0xffffffffu, 0));
    check("i128 zext64", is(x64c_u128_zext64(0xffffffffffffffffULL),
                            0xffffffffffffffffULL, 0));

    check("i128 sext8 0x80 == -128",
          is(x64c_u128_sext8(0x80), 0xffffffffffffff80ULL, 0xffffffffffffffffULL));
    check("i128 sext8 0x7f == 127", is(x64c_u128_sext8(0x7f), 0x7f, 0));
    check("i128 sext16 0x8000",
          is(x64c_u128_sext16(0x8000), 0xffffffffffff8000ULL,
             0xffffffffffffffffULL));
    check("i128 sext32 0x80000000",
          is(x64c_u128_sext32(0x80000000u), 0xffffffff80000000ULL,
             0xffffffffffffffffULL));
    check("i128 sext64 INT64_MIN",
          is(x64c_u128_sext64(0x8000000000000000ULL), 0x8000000000000000ULL,
             0xffffffffffffffffULL));
    check("i128 sext64 INT64_MAX",
          is(x64c_u128_sext64(0x7fffffffffffffffULL), 0x7fffffffffffffffULL, 0));

    check("i128 from_u64_pair", is(x64c_u128_from_u64_pair(1, 2), 1, 2));
    check("i128 to_u64 lo/hi",
          x64c_u128_to_u64_lo(mk(3, 4)) == 3 && x64c_u128_to_u64_hi(mk(3, 4)) == 4);
    check("i128 make/lo/hi inline",
          x64c_u128_lo(x64c_u128_make(9, 8)) == 9
              && x64c_u128_hi(x64c_u128_make(9, 8)) == 8);
}

/* ---- i128 <-> double --------------------------------------------------- */

static const struct {
    x64c_u64 lo;
    x64c_u64 hi;
    double want;
} g_tof[] = {
    { 0, 0, 0.0 },
    { 1, 0, 1.0 },
    { 0xffffffffffffffffULL, 0, 0x1p64 },
    { 0, 1, 0x1p64 },
    { 1, 1, 0x1p64 },                                /* 2^64+1 -> 2^64 */
    { (1ULL << 53) + 1, 0, 0x1p53 },                 /* tie -> even */
    { (1ULL << 53) + 2, 0, 0x1.0000000000001p53 },
    { (1ULL << 53) + 3, 0, 0x1.0000000000002p53 },   /* tie -> even, up */
    { 0, 3, 0x1.8p65 },                              /* 3 * 2^64 */
    { 0, 0x4000000000000000ULL, 0x1p126 },
    { 0, 0x8000000000000000ULL, 0x1p127 },           /* 2^127 */
    { 0xffffffffffffffffULL, 0x7fffffffffffffffULL, 0x1p127 }, /* 2^127-1 */
    { 1, 0x8000000000000400ULL, 0x1.0000000000001p127 }, /* above the tie */
    { 0, 0x8000000000000400ULL, 0x1p127 },           /* exact tie -> even */
    { 0xffffffffffffffffULL, 0xffffffffffffffffULL, 0x1p128 } /* u128 max */
};

static const struct {
    double in;
    x64c_u64 lo;
    x64c_u64 hi;
} g_fromf[] = {
    { 0.0, 0, 0 },
    { -0.0, 0, 0 },
    { 0.9, 0, 0 },
    { -0.9, 0, 0 },
    { 1.9, 1, 0 },
    { -1.9, 0xffffffffffffffffULL, 0xffffffffffffffffULL },
    { 123456789.75, 123456789, 0 },
    { -123456789.75, (x64c_u64)-123456789, 0xffffffffffffffffULL },
    { 0x1p64, 0, 1 },
    { 0x1p126, 0, 0x4000000000000000ULL },
    { -0x1p127, 0, 0x8000000000000000ULL },
    { 4294967296.0, 0x100000000ULL, 0 }
};

static void test_i128_fp(void)
{
    unsigned k;
    int ok;

    for (k = 0, ok = 1; k < sizeof g_tof / sizeof g_tof[0]; k++) {
        x64c_u128 v = mk(g_tof[k].lo, g_tof[k].hi);
        double got = x64c_u128_to_f64(v);

        if (got != g_tof[k].want) {
            printf("FAIL detail: to_f64[%u] got %.17g want %.17g\n", k, got,
                   g_tof[k].want);
            ok = 0;
        }
    }
    check("i128 to_f64 pins (uitofp)", ok);

    for (k = 0, ok = 1; k < sizeof g_fromf / sizeof g_fromf[0]; k++) {
        x64c_u128 got = x64c_u128_from_f64(g_fromf[k].in);

        if (!is(got, g_fromf[k].lo, g_fromf[k].hi)) {
            printf("FAIL detail: from_f64[%u]\n", k);
            dump("from_f64", mk(0, 0), mk(0, 0), mk(g_fromf[k].lo, g_fromf[k].hi),
                 got);
            ok = 0;
        }
    }
    check("i128 from_f64 pins (cvttsd2si truncation)", ok);

    check("i128 from_f64 NaN -> INT128_MIN",
          is(x64c_u128_from_f64(NAN), 0, 0x8000000000000000ULL));
    check("i128 from_f64 +inf -> INT128_MIN",
          is(x64c_u128_from_f64(INFINITY), 0, 0x8000000000000000ULL));
    check("i128 from_f64 -inf -> INT128_MIN",
          is(x64c_u128_from_f64(-INFINITY), 0, 0x8000000000000000ULL));
    check("i128 from_f64 2^127 is out of range -> INT128_MIN",
          is(x64c_u128_from_f64(0x1p127), 0, 0x8000000000000000ULL));
    check("i128 from_f64 1e300 -> INT128_MIN",
          is(x64c_u128_from_f64(1e300), 0, 0x8000000000000000ULL));
    check("i128 from_f64 -1e300 -> INT128_MIN",
          is(x64c_u128_from_f64(-1e300), 0, 0x8000000000000000ULL));
    check("i128 from_f64 -2^127 == INT128_MIN bits",
          is(x64c_u128_from_f64(-0x1p127), 0, 0x8000000000000000ULL));

    check("i128 to_f64_signed -1",
          x64c_u128_to_f64_signed(
              mk(0xffffffffffffffffULL, 0xffffffffffffffffULL))
              == -1.0);
    check("i128 to_f64_signed -2^127",
          x64c_u128_to_f64_signed(mk(0, 0x8000000000000000ULL)) == -0x1p127);
    check("i128 to_f64_signed 2^126",
          x64c_u128_to_f64_signed(mk(0, 0x4000000000000000ULL)) == 0x1p126);

    check("i128 from_f64_unsigned 2^127",
          is(x64c_u128_from_f64_unsigned(0x1p127), 0, 0x8000000000000000ULL));
    check("i128 from_f64_unsigned 2^128 saturates",
          is(x64c_u128_from_f64_unsigned(0x1p128), 0xffffffffffffffffULL,
             0xffffffffffffffffULL));
    check("i128 from_f64_unsigned -1 -> 0",
          is(x64c_u128_from_f64_unsigned(-1.0), 0, 0));
    check("i128 from_f64_unsigned NaN -> 0",
          is(x64c_u128_from_f64_unsigned(NAN), 0, 0));
    check("i128 from_f64_unsigned 2.5 -> 2",
          is(x64c_u128_from_f64_unsigned(2.5), 2, 0));

    check("i128 to_f64(2^64) == 0x1p64",
          x64c_u128_to_f64(mk(0, 1)) == 0x1p64);
    check("i128 roundtrip 0x1p100",
          is(x64c_u128_from_f64_unsigned(x64c_u128_to_f64(mk(0, 1ULL << 36))),
             0, 1ULL << 36));
}

/* Randomised cross-check of the conversion pair: to_f64 must be the nearest
 * double, so converting the result back (exactly, both of these results are
 * integers) has to land within half an ulp of the input, and has to be exact
 * when the input has at most 53 significant bits. */
static int ref_msb(x64c_u128 v)
{
    int k;

    for (k = 127; k >= 0; k--)
        if (ref_bit(v, (unsigned)k) != 0)
            return k;
    return -1;
}

static int ref_is_neg(x64c_u128 v)
{
    return (int)(v.hi >> 63);
}

static void test_i128_fp_random(void)
{
    int i;
    int ok;
    int ok2;

    for (i = 0, ok = 1; i < 2000 && ok != 0; i++) {
        x64c_u128 v = rnd128();
        int msb;
        double f;
        x64c_u128 back;

        if ((i & 1) == 0) {
            v.hi = 0;
            v.lo &= 0x0000ffffffffffffULL; /* below 2^48: always exact */
        }
        msb = ref_msb(v);
        f = x64c_u128_to_f64(v);
        if (msb < 0) {
            if (f != 0.0)
                ok = 0;
            continue;
        }
        back = x64c_u128_from_f64_unsigned(f);
        if (msb <= 52) {
            if (!same(back, v))
                ok = 0;
        } else {
            x64c_u128 half_ulp = ref_shl(mk(1, 0), (unsigned)msb - 53u);

            if (ref_ult(back, v) ? ref_ult(half_ulp, ref_sub(v, back))
                                 : ref_ult(half_ulp, ref_sub(back, v)))
                ok = 0;
        }
    }
    check("i128 to_f64 is nearest x2000", ok);

    for (i = 0, ok2 = 1; i < 2000 && ok2 != 0; i++) {
        x64c_u128 v = rnd128();
        x64c_u128 mag;
        x64c_u128 dif;
        int msb;
        double f;
        x64c_u128 back;

        if ((i & 3) == 0) {
            v.hi = 0;
            v.lo &= 0x0000ffffffffffffULL;
        }
        mag = ref_is_neg(v) ? ref_neg(v) : v;
        msb = ref_msb(mag);
        f = x64c_u128_to_f64_signed(v);
        back = x64c_u128_from_f64(f);
        if (msb < 0) {
            if (f != 0.0)
                ok2 = 0;
            continue;
        }
        dif = ref_sub(v, back);
        if (ref_is_neg(dif))
            dif = ref_neg(dif);
        if (msb <= 52) {
            if (!same(back, v))
                ok2 = 0;
        } else if (ref_ult(ref_shl(mk(1, 0), (unsigned)msb - 53u), dif)) {
            ok2 = 0;
        }
    }
    check("i128 to_f64_signed/from_f64 is nearest x2000", ok2);
}

/* ---- bit builtins ------------------------------------------------------ */

static unsigned ref_pop(unsigned long long v)
{
    unsigned n = 0;

    while (v != 0) {
        n += (unsigned)(v & 1u);
        v >>= 1;
    }
    return n;
}

static unsigned ref_clz(unsigned long long v, unsigned w)
{
    unsigned n = 0;

    if (v == 0)
        return w;
    while (n < w && ((v >> (w - 1 - n)) & 1u) == 0)
        n++;
    return n;
}

static unsigned ref_ctz(unsigned long long v, unsigned w)
{
    unsigned n = 0;

    if (v == 0)
        return w;
    while (n < w && ((v >> n) & 1u) == 0)
        n++;
    return n;
}

static void test_bits(void)
{
    unsigned v;
    int okp = 1;
    int okz = 1;
    int okt = 1;
    int ok8 = 1;
    int i;

    for (v = 0; v < 65536u; v++) {
        if ((unsigned)x64c_ctpop_u16((x64c_u16)v) != ref_pop(v)
            || (unsigned)x64c_ctpop_u32((x64c_u32)v) != ref_pop(v))
            okp = 0;
        if ((unsigned)x64c_ctlz_u16((x64c_u16)v) != ref_clz(v, 16))
            okz = 0;
        if ((unsigned)x64c_cttz_u16((x64c_u16)v) != ref_ctz(v, 16))
            okt = 0;
        if (v < 256u) {
            if ((unsigned)x64c_ctpop_u8((x64c_u8)v) != ref_pop(v)
                || (unsigned)x64c_ctlz_u8((x64c_u8)v) != ref_clz(v, 8)
                || (unsigned)x64c_cttz_u8((x64c_u8)v) != ref_ctz(v, 8)
                || (unsigned)x64c_ctlz_u32((x64c_u32)v) != 24u + ref_clz(v, 8)
                || (unsigned)x64c_cttz_u32((x64c_u32)v)
                       != (v == 0 ? 32u : ref_ctz(v, 8)))
                ok8 = 0;
        }
    }
    check("ctpop/ctlz/cttz u8/u16/u32 exhaustive 0..65535",
          okp != 0 && okz != 0 && okt != 0 && ok8 != 0);

    check("ctpop u64 0xffffffffffffffff == 64",
          x64c_ctpop_u64(0xffffffffffffffffULL) == 64);
    check("ctlz u64 0 == 64", x64c_ctlz_u64(0) == 64);
    check("cttz u64 0 == 64", x64c_cttz_u64(0) == 64);
    check("ctlz u32 0 == 32", x64c_ctlz_u32(0) == 32);
    check("cttz u32 0 == 32", x64c_cttz_u32(0) == 32);
    check("ctlz u16 0 == 16", x64c_ctlz_u16(0) == 16);
    check("cttz u16 0 == 16", x64c_cttz_u16(0) == 16);
    check("ctlz u8 0 == 8", x64c_ctlz_u8(0) == 8);
    check("cttz u8 0 == 8", x64c_cttz_u8(0) == 8);
    check("ctlz u64 1 == 63", x64c_ctlz_u64(1) == 63);
    check("cttz u64 2^63 == 63", x64c_cttz_u64(0x8000000000000000ULL) == 63);

    okp = 1;
    okz = 1;
    okt = 1;
    for (i = 0; i < 4000; i++) {
        x64c_u64 r = rnd64();

        if ((unsigned)x64c_ctpop_u64(r) != ref_pop(r)
            || (unsigned)x64c_ctlz_u64(r) != ref_clz(r, 64)
            || (unsigned)x64c_cttz_u64(r) != ref_ctz(r, 64))
            okp = 0;
        if ((unsigned)x64c_ctlz_u32((x64c_u32)r) != ref_clz(r & 0xffffffffu, 32))
            okz = 0;
        if ((unsigned)x64c_cttz_u32((x64c_u32)r) != ref_ctz(r & 0xffffffffu, 32))
            okt = 0;
    }
    check("ctpop/ctlz/cttz u64/u32 x4000", okp != 0 && okz != 0 && okt != 0);

    check("bswap u64", x64c_bswap_u64(0x0123456789abcdefULL)
                            == 0xefcdab8967452301ULL);
    check("bswap u32", x64c_bswap_u32(0x01234567u) == 0x67452301u);
    check("bswap u16", x64c_bswap_u16(0x1234) == 0x3412);
}

/* ---- scalar float conversions and sqrt --------------------------------- */

static void test_float_scalar(void)
{
    check("fptosi i8 127.9", x64c_fptosi_i8(127.9) == 127);
    check("fptosi i8 128 -> INT8_MIN", x64c_fptosi_i8(128.0) == 0x80);
    check("fptosi i8 -128.9", x64c_fptosi_i8(-128.9) == 0x80);
    check("fptosi i8 -129 -> INT8_MIN", x64c_fptosi_i8(-129.0) == 0x80);
    check("fptosi i8 NaN -> INT8_MIN", x64c_fptosi_i8(NAN) == 0x80);
    check("fptosi i8 +inf -> INT8_MIN", x64c_fptosi_i8(INFINITY) == 0x80);
    check("fptosi i8 -inf -> INT8_MIN", x64c_fptosi_i8(-INFINITY) == 0x80);
    check("fptosi i8 0.9 truncates to 0", x64c_fptosi_i8(0.9) == 0);
    check("fptosi i8 -0.9 truncates to 0", x64c_fptosi_i8(-0.9) == 0);

    check("fptosi i16 32767.9", x64c_fptosi_i16(32767.9) == 32767);
    check("fptosi i16 32768 -> INT16_MIN", x64c_fptosi_i16(32768.0) == 0x8000);

    check("fptosi i32 INT32_MAX", x64c_fptosi_i32(2147483647.0) == 0x7fffffffu);
    check("fptosi i32 2^31 -> INT32_MIN",
          x64c_fptosi_i32(2147483648.0) == 0x80000000u);
    check("fptosi i32 NaN -> INT32_MIN", x64c_fptosi_i32(NAN) == 0x80000000u);

    check("fptosi i64 2^63 -> INT64_MIN",
          x64c_fptosi_i64(0x1p63) == 0x8000000000000000ULL);
    check("fptosi i64 -2^63", x64c_fptosi_i64(-0x1p63) == 0x8000000000000000ULL);
    check("fptosi i64 1e19 -> INT64_MIN",
          x64c_fptosi_i64(1e19) == 0x8000000000000000ULL);
    check("fptosi i64 1234567890123456",
          x64c_fptosi_i64(1234567890123456.0) == 1234567890123456ULL);

    check("fptoui i8 255.9", x64c_fptoui_i8(255.9) == 255);
    check("fptoui i8 256 -> all ones", x64c_fptoui_i8(256.0) == 0xff);
    check("fptoui i8 -1 -> all ones", x64c_fptoui_i8(-1.0) == 0xff);
    check("fptoui i8 NaN -> all ones", x64c_fptoui_i8(NAN) == 0xff);
    check("fptoui i8 0.5 -> 0", x64c_fptoui_i8(0.5) == 0);
    check("fptoui i16 65535.9", x64c_fptoui_i16(65535.9) == 0xffff);
    check("fptoui i16 65536 -> all ones", x64c_fptoui_i16(65536.0) == 0xffff);
    check("fptoui i32 2^32 -> all ones",
          x64c_fptoui_i32(4294967296.0) == 0xffffffffu);
    check("fptoui i64 2^64 -> all ones",
          x64c_fptoui_i64(18446744073709551616.0) == 0xffffffffffffffffULL);
    check("fptoui i64 0x1p63", x64c_fptoui_i64(0x1p63) == 0x8000000000000000ULL);

    check("sitofp i8 0xff == -1", x64c_sitofp_i8(0xff) == -1.0);
    check("sitofp i8 0x80 == -128", x64c_sitofp_i8(0x80) == -128.0);
    check("sitofp i16 0x8000", x64c_sitofp_i16(0x8000) == -32768.0);
    check("sitofp i32 0x80000000",
          x64c_sitofp_i32(0x80000000u) == -2147483648.0);
    check("sitofp i64 -1", x64c_sitofp_i64(0xffffffffffffffffULL) == -1.0);
    check("sitofp i64 -2^63",
          x64c_sitofp_i64(0x8000000000000000ULL) == -0x1p63);
    check("uitofp i8 0xff", x64c_uitofp_i8(0xff) == 255.0);
    check("uitofp i64 max", x64c_uitofp_i64(0xffffffffffffffffULL) == 0x1p64);
    check("uitofp i64 2^63", x64c_uitofp_i64(0x8000000000000000ULL) == 0x1p63);
    check("uitofp i32 0xffffffff",
          x64c_uitofp_i32(0xffffffffu) == 4294967295.0);

    /* 2^53 + 2^29 + 1: direct i64 -> float rounds up (above the float tie),
     * the double-first path rounds the tie down, so the two differ. */
    check("sitofp i64_f32 is a single rounding",
          x64c_sitofp_i64_f32(0x20000020000001ULL) == 0x1.000002p53f);
    check("sitofp i64 through double would round twice",
          (float)x64c_sitofp_i64(0x20000020000001ULL) == 0x1p53f);
    check("sitofp i64_f32 exact", x64c_sitofp_i64_f32(1ULL << 40) == 0x1p40f);
    check("uitofp i64_f32 exact", x64c_uitofp_i64_f32(1ULL << 40) == 0x1p40f);
    check("sitofp i8_f32", x64c_sitofp_i8_f32(0x80) == -128.0f);
    check("uitofp i16_f32", x64c_uitofp_i16_f32(0xffff) == 65535.0f);

    check("sqrt f64 2.25", x64c_sqrt_f64(2.25) == 1.5);
    check("sqrt f64 0", x64c_sqrt_f64(0.0) == 0.0);
    check("sqrt f64 2^54", x64c_sqrt_f64(0x1p54) == 0x1p27);
    check("sqrt f64 -1 is NaN",
          x64c_sqrt_f64(-1.0) != x64c_sqrt_f64(-1.0));
    check("sqrt f32 16", x64c_sqrt_f32(16.0f) == 4.0f);
    check("sqrt f32 0.25", x64c_sqrt_f32(0.25f) == 0.5f);
}

/* ---- fcmp: comparison classes and the predicate truth table ------------ */

#define CLS_LT 0
#define CLS_EQ 1
#define CLS_GT 2
#define CLS_UN 3

static int classify(double a, double b)
{
    if (a != a || b != b)
        return CLS_UN;
    if (a < b)
        return CLS_LT;
    if (a == b)
        return CLS_EQ;
    return CLS_GT;
}

/* bit c set <=> the predicate is true for comparison class c (LT, EQ, GT, UN).
 * Derived from LLVM's ordered/unordered definitions, not from C operators. */
static const unsigned char g_fcmp_truth[16] = {
    0x0, /* false */
    0xf, /* true */
    0x2, /* oeq: eq */
    0x4, /* ogt: gt */
    0x1, /* olt: lt */
    0x6, /* oge: gt|eq */
    0x3, /* ole: lt|eq */
    0x5, /* one: lt|gt */
    0x7, /* ord: all ordered */
    0xa, /* ueq: un|eq */
    0xc, /* ugt: un|gt */
    0x9, /* ult: un|lt */
    0xe, /* uge: un|gt|eq */
    0xb, /* ule: un|lt|eq */
    0xd, /* une: un|lt|gt */
    0x8  /* uno: un */
};

typedef int (*fcmp_fn)(double, double);

static const struct {
    const char *name;
    fcmp_fn fn;
} g_fcmp_fns[16] = {
    { "fcmp false", x64c_fcmp_false },
    { "fcmp true", x64c_fcmp_true },
    { "fcmp oeq", x64c_fcmp_oeq },
    { "fcmp ogt", x64c_fcmp_ogt },
    { "fcmp olt", x64c_fcmp_olt },
    { "fcmp oge", x64c_fcmp_oge },
    { "fcmp ole", x64c_fcmp_ole },
    { "fcmp one", x64c_fcmp_one },
    { "fcmp ord", x64c_fcmp_ord },
    { "fcmp ueq", x64c_fcmp_ueq },
    { "fcmp ugt", x64c_fcmp_ugt },
    { "fcmp ult", x64c_fcmp_ult },
    { "fcmp uge", x64c_fcmp_uge },
    { "fcmp ule", x64c_fcmp_ule },
    { "fcmp une", x64c_fcmp_une },
    { "fcmp uno", x64c_fcmp_uno }
};

static void test_fcmp(void)
{
    double pairs[17][2];
    int np = 0;
    int p;
    int k;

    pairs[np][0] = 1.0;    pairs[np][1] = 2.0;    np++;
    pairs[np][0] = 2.0;    pairs[np][1] = 1.0;    np++;
    pairs[np][0] = 1.0;    pairs[np][1] = 1.0;    np++;
    pairs[np][0] = 0.0;    pairs[np][1] = -0.0;   np++;
    pairs[np][0] = -0.0;   pairs[np][1] = 0.0;    np++;
    pairs[np][0] = -0.0;   pairs[np][1] = -0.0;   np++;
    pairs[np][0] = INFINITY;  pairs[np][1] = INFINITY;  np++;
    pairs[np][0] = -INFINITY; pairs[np][1] = INFINITY;  np++;
    pairs[np][0] = INFINITY;  pairs[np][1] = -INFINITY; np++;
    pairs[np][0] = -INFINITY; pairs[np][1] = -INFINITY; np++;
    pairs[np][0] = NAN;    pairs[np][1] = 1.0;    np++;
    pairs[np][0] = 1.0;    pairs[np][1] = NAN;    np++;
    pairs[np][0] = NAN;    pairs[np][1] = NAN;    np++;
    pairs[np][0] = NAN;    pairs[np][1] = INFINITY; np++;
    pairs[np][0] = INFINITY; pairs[np][1] = NAN;  np++;
    pairs[np][0] = 0.0;    pairs[np][1] = 1.0;    np++;
    pairs[np][0] = 1.0;    pairs[np][1] = 0.0;    np++;

    for (p = 0; p < 16; p++) {
        int ok = 1;

        for (k = 0; k < np; k++) {
            int want = (int)((g_fcmp_truth[p] >> classify(pairs[k][0],
                                                         pairs[k][1])) & 1u);
            int got = g_fcmp_fns[p].fn(pairs[k][0], pairs[k][1]) != 0;

            if (want != got) {
                printf("FAIL detail: %s pair %d (a=%g b=%g) want %d got %d\n",
                       g_fcmp_fns[p].name, k, pairs[k][0], pairs[k][1], want,
                       got);
                ok = 0;
                break;
            }
        }
        check(g_fcmp_fns[p].name, ok);
    }
}

/* ---- vector helpers ---------------------------------------------------- */

static unsigned long long lane_shl(unsigned long long v, unsigned n, unsigned w,
                                   unsigned long long mask)
{
    if (n >= w)
        return 0;
    return (v << n) & mask;
}

static unsigned long long lane_lshr(unsigned long long v, unsigned n, unsigned w,
                                    unsigned long long mask)
{
    if (n >= w)
        return 0;
    return (v >> n) & mask;
}

static unsigned long long lane_ashr(unsigned long long v, unsigned n, unsigned w,
                                    unsigned long long mask)
{
    unsigned long long sign = 1ull << (w - 1);
    unsigned long long r;

    if (n >= w)
        return (v & sign) ? mask : 0;
    if (n == 0)
        return v & mask;
    r = (v & mask) >> n;
    if ((v & sign) != 0)
        r |= (mask << (w - n)) & mask;
    return r;
}

/* ---- vector test macros ------------------------------------------------ */
/* Each macro assumes the enclosing function declares:
 *     VT a, b, r; unsigned long long want[16], got[16]; int i, good, ok3;  */

#define TEST_VEC_INT_ARITH(TAG, PFX, N, MASK)                                  \
    do {                                                                       \
        r = x64c_##PFX##_add(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (((unsigned long long)a.lane[i]                          \
                        + (unsigned long long)b.lane[i]) & (MASK));            \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " add", good);                                               \
        r = x64c_##PFX##_sub(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (((unsigned long long)a.lane[i]                          \
                        - (unsigned long long)b.lane[i]) & (MASK));            \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " sub", good);                                               \
        r = x64c_##PFX##_mul(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (((unsigned long long)a.lane[i]                          \
                        * (unsigned long long)b.lane[i]) & (MASK));            \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " mul", good);                                               \
        r = x64c_##PFX##_and(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (unsigned long long)(a.lane[i] & b.lane[i]);             \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " and", good);                                               \
        r = x64c_##PFX##_or(a, b);                                             \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (unsigned long long)(a.lane[i] | b.lane[i]);             \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " or", good);                                                \
        r = x64c_##PFX##_xor(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            want[i] = (unsigned long long)(a.lane[i] ^ b.lane[i]);             \
            got[i] = (unsigned long long)r.lane[i];                            \
            if (want[i] != got[i])                                             \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " xor", good);                                               \
    } while (0)

#define TEST_VEC_CMP_ONE(TAG, PFX, MT, N, SUFFIX, EXPR)                        \
    do {                                                                       \
        MT mask = 0;                                                           \
        for (i = 0; i < (N); i++)                                              \
            if (EXPR)                                                          \
                mask = (MT)(mask | ((MT)1 << i));                              \
        check(TAG " cmp " #SUFFIX, x64c_##PFX##_##SUFFIX(a, b) == mask);        \
    } while (0)

#define TEST_VEC_INT_CMP(TAG, PFX, ST, N, MT)                                  \
    do {                                                                       \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, eq, a.lane[i] == b.lane[i]);         \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, ne, a.lane[i] != b.lane[i]);         \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, slt, (ST)a.lane[i] < (ST)b.lane[i]); \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, ult, a.lane[i] < b.lane[i]);         \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, sgt, (ST)a.lane[i] > (ST)b.lane[i]); \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, ugt, a.lane[i] > b.lane[i]);         \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, sle, (ST)a.lane[i] <= (ST)b.lane[i]);\
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, ule, a.lane[i] <= b.lane[i]);        \
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, sge, (ST)a.lane[i] >= (ST)b.lane[i]);\
        TEST_VEC_CMP_ONE(TAG, PFX, MT, N, uge, a.lane[i] >= b.lane[i]);        \
    } while (0)

#define TEST_VEC_INT_SHIFT(TAG, PFX, N, W, MASK)                               \
    do {                                                                       \
        x64c_u32 sh;                                                           \
        ok3 = 1;                                                               \
        for (sh = 0; sh <= (x64c_u32)(W) + 1u; sh++) {                         \
            r = x64c_##PFX##_shl(a, sh);                                       \
            for (i = 0; i < (N); i++)                                          \
                if ((unsigned long long)r.lane[i]                              \
                    != lane_shl((unsigned long long)a.lane[i], sh, W, MASK))   \
                    ok3 = 0;                                                   \
            r = x64c_##PFX##_lshr(a, sh);                                      \
            for (i = 0; i < (N); i++)                                          \
                if ((unsigned long long)r.lane[i]                              \
                    != lane_lshr((unsigned long long)a.lane[i], sh, W, MASK))  \
                    ok3 = 0;                                                   \
            r = x64c_##PFX##_ashr(a, sh);                                      \
            for (i = 0; i < (N); i++)                                          \
                if ((unsigned long long)r.lane[i]                              \
                    != lane_ashr((unsigned long long)a.lane[i], sh, W, MASK))  \
                    ok3 = 0;                                                   \
        }                                                                      \
        check(TAG " shl/lshr/ashr 0..W+1", ok3);                               \
    } while (0)

/* Works for both integer and floating point vectors: every lane is compared
 * with ==/!= (the test values are exactly representable either way). */
#define TEST_VEC_MISC(TAG, PFX, LT, N, MT)                                     \
    do {                                                                       \
        MT mask = 0;                                                           \
        x64c_u32 idx[16];                                                      \
        unsigned char mb[16];                                                  \
        unsigned char buf[18];                                                 \
        x64c_u128 uu;                                                          \
        for (i = 0; i < (N); i += 2)                                           \
            mask = (MT)(mask | ((MT)1 << i));                                  \
        r = x64c_##PFX##_select(mask, a, b);                                   \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            LT wv = ((mask >> i) & 1u) ? a.lane[i] : b.lane[i];                \
            if (r.lane[i] != wv)                                               \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " select", good);                                            \
        for (i = 0; i < (N); i++)                                              \
            idx[i] = (x64c_u32)((i + 1) % (2 * (N)));                          \
        r = x64c_##PFX##_shuffle(a, b, idx);                                   \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            x64c_u32 k = idx[i];                                               \
            LT wv = (k < (x64c_u32)(N)) ? a.lane[k]                            \
                                        : b.lane[k - (x64c_u32)(N)];           \
            if (r.lane[i] != wv)                                               \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " shufflevector", good);                                     \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (x64c_##PFX##_extract(a, (x64c_u32)i) != a.lane[i])             \
                good = 0;                                                      \
        check(TAG " extractelement", good);                                    \
        check(TAG " extract out of range -> 0",                                \
              x64c_##PFX##_extract(a, (x64c_u32)(N)) == (LT)0);                \
        r = x64c_##PFX##_insert(a, 1, (LT)0x5a);                               \
        check(TAG " insertelement", r.lane[1] == (LT)0x5a                      \
                                        && r.lane[0] == a.lane[0]);            \
        r = x64c_##PFX##_insert(a, (x64c_u32)(N), (LT)0x5a);                   \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " insert out of range is ignored", good);                    \
        r = x64c_##PFX##_splat((LT)7);                                         \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)7)                                            \
                good = 0;                                                      \
        check(TAG " splat", good);                                             \
        for (i = 0; i < 18; i++)                                               \
            buf[i] = 0xa5;                                                     \
        x64c_##PFX##_store(buf + 1, a);                                        \
        memcpy(mb, &a, 16);                                                    \
        for (i = 0, good = 1; i < 16; i++)                                     \
            if (buf[i + 1] != mb[i])                                           \
                good = 0;                                                      \
        if (buf[0] != 0xa5 || buf[17] != 0xa5)                                 \
            good = 0;                                                          \
        check(TAG " store unaligned", good);                                   \
        r = x64c_##PFX##_load(buf + 1);                                        \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " load unaligned", good);                                    \
        uu = x64c_##PFX##_to_u128(a);                                          \
        for (i = 0, good = 1; i < 8; i++) {                                    \
            if (((uu.lo >> (8 * (unsigned)i)) & 0xffu) != mb[i])               \
                good = 0;                                                      \
            if (((uu.hi >> (8 * (unsigned)i)) & 0xffu) != mb[i + 8])           \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " bitcast to u128 is little endian", good);                  \
        r = x64c_##PFX##_from_u128(uu);                                        \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " bitcast from u128 roundtrip", good);                       \
    } while (0)

/* Same as TEST_VEC_MISC, but for the two 8-byte vector types: 8-byte buffer,
 * u64 bitcast, and the u128 transfer only uses the low half. */
#define TEST_VEC_MISC8(TAG, PFX, LT, N, MT)                                    \
    do {                                                                       \
        MT mask = 0;                                                           \
        x64c_u32 idx[4];                                                       \
        unsigned char mb[8];                                                   \
        unsigned char buf[10];                                                 \
        x64c_u128 uu;                                                          \
        x64c_u64 v64;                                                          \
        for (i = 0; i < (N); i += 2)                                           \
            mask = (MT)(mask | ((MT)1 << i));                                  \
        r = x64c_##PFX##_select(mask, a, b);                                   \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            LT wv = ((mask >> i) & 1u) ? a.lane[i] : b.lane[i];                \
            if (r.lane[i] != wv)                                               \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " select", good);                                            \
        for (i = 0; i < (N); i++)                                              \
            idx[i] = (x64c_u32)((i + 1) % (2 * (N)));                          \
        r = x64c_##PFX##_shuffle(a, b, idx);                                   \
        for (i = 0, good = 1; i < (N); i++) {                                  \
            x64c_u32 k = idx[i];                                               \
            LT wv = (k < (x64c_u32)(N)) ? a.lane[k]                            \
                                        : b.lane[k - (x64c_u32)(N)];           \
            if (r.lane[i] != wv)                                               \
                good = 0;                                                      \
        }                                                                      \
        check(TAG " shufflevector", good);                                     \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (x64c_##PFX##_extract(a, (x64c_u32)i) != a.lane[i])             \
                good = 0;                                                      \
        check(TAG " extractelement", good);                                    \
        check(TAG " extract out of range -> 0",                                \
              x64c_##PFX##_extract(a, (x64c_u32)(N)) == (LT)0);                \
        r = x64c_##PFX##_insert(a, 1, (LT)0x5a);                               \
        check(TAG " insertelement", r.lane[1] == (LT)0x5a                      \
                                        && r.lane[0] == a.lane[0]);            \
        r = x64c_##PFX##_insert(a, (x64c_u32)(N), (LT)0x5a);                   \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " insert out of range is ignored", good);                    \
        r = x64c_##PFX##_splat((LT)7);                                         \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)7)                                            \
                good = 0;                                                      \
        check(TAG " splat", good);                                             \
        for (i = 0; i < 10; i++)                                               \
            buf[i] = 0xa5;                                                     \
        x64c_##PFX##_store(buf + 1, a);                                        \
        memcpy(mb, &a, 8);                                                     \
        for (i = 0, good = 1; i < 8; i++)                                      \
            if (buf[i + 1] != mb[i])                                           \
                good = 0;                                                      \
        if (buf[0] != 0xa5 || buf[9] != 0xa5)                                  \
            good = 0;                                                          \
        check(TAG " store unaligned", good);                                   \
        r = x64c_##PFX##_load(buf + 1);                                        \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " load unaligned", good);                                    \
        v64 = x64c_##PFX##_to_u64(a);                                          \
        for (i = 0, good = 1; i < 8; i++)                                      \
            if (((v64 >> (8 * (unsigned)i)) & 0xffu) != mb[i])                 \
                good = 0;                                                      \
        check(TAG " bitcast to u64 is little endian", good);                   \
        r = x64c_##PFX##_from_u64(v64);                                        \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " bitcast from u64 roundtrip", good);                        \
        uu = x64c_##PFX##_to_u128(a);                                          \
        check(TAG " bitcast to u128 keeps the low half",                       \
              uu.lo == v64 && uu.hi == 0);                                     \
        uu.hi = 0xdeadbeefdeadbeefULL;                                         \
        r = x64c_##PFX##_from_u128(uu);                                        \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != a.lane[i])                                        \
                good = 0;                                                      \
        check(TAG " bitcast from u128 ignores the high half", good);           \
    } while (0)

/* ---- integer vector tests --------------------------------------------- */

static void test_vec_v4i32(void)
{
    x64c_v4i32 a;
    x64c_v4i32 b;
    x64c_v4i32 r;
    unsigned long long want[16];
    unsigned long long got[16];
    int i;
    int good;
    int ok3;

    for (i = 0; i < 4; i++) {
        a.lane[i] = (x64c_u32)(0x80000000u + 7u * (unsigned)i);
        b.lane[i] = (x64c_u32)(0x00010001u * (unsigned)(i + 1));
    }
    TEST_VEC_INT_ARITH("v4i32", v4i32, 4, 0xffffffffULL);
    TEST_VEC_INT_CMP("v4i32", v4i32, int32_t, 4, x64c_mask8);
    TEST_VEC_INT_SHIFT("v4i32", v4i32, 4, 32, 0xffffffffULL);
    TEST_VEC_MISC("v4i32", v4i32, x64c_u32, 4, x64c_mask8);
}

static void test_vec_v2i64(void)
{
    x64c_v2i64 a;
    x64c_v2i64 b;
    x64c_v2i64 r;
    unsigned long long want[16];
    unsigned long long got[16];
    int i;
    int good;
    int ok3;

    a.lane[0] = 0x8000000000000001ULL;
    a.lane[1] = 0x0123456789abcdefULL;
    b.lane[0] = 0x0000000100000003ULL;
    b.lane[1] = 0xfedcba9876543210ULL;
    TEST_VEC_INT_ARITH("v2i64", v2i64, 2, 0xffffffffffffffffULL);
    TEST_VEC_INT_CMP("v2i64", v2i64, int64_t, 2, x64c_mask8);
    TEST_VEC_INT_SHIFT("v2i64", v2i64, 2, 64, 0xffffffffffffffffULL);
    TEST_VEC_MISC("v2i64", v2i64, x64c_u64, 2, x64c_mask8);
}

static void test_vec_v2i32(void)
{
    x64c_v2i32 a;
    x64c_v2i32 b;
    x64c_v2i32 r;
    unsigned long long want[16];
    unsigned long long got[16];
    int i;
    int good;
    int ok3;

    a.lane[0] = 0x80000001u; /* INT32_MIN + 1 */
    a.lane[1] = 0xffffffffu; /* -1 */
    b.lane[0] = 0x00010003u;
    b.lane[1] = 0x00000002u;
    TEST_VEC_INT_ARITH("v2i32", v2i32, 2, 0xffffffffULL);
    TEST_VEC_INT_CMP("v2i32", v2i32, int32_t, 2, x64c_mask8);
    TEST_VEC_INT_SHIFT("v2i32", v2i32, 2, 32, 0xffffffffULL);
    TEST_VEC_MISC8("v2i32", v2i32, x64c_u32, 2, x64c_mask8);

    /* the mask has exactly one bit per lane */
    ok3 = x64c_v2i32_eq(x64c_v2i32_splat(1), x64c_v2i32_splat(1));
    check("v2i32 compare sets exactly 2 mask bits", ok3 == 0x0003);
    r = x64c_v2i32_splat(0);
    r = x64c_v2i32_insert(r, 0, 1u);
    ok3 = x64c_v2i32_eq(r, x64c_v2i32_splat(1));
    check("v2i32 compare sets one bit per matching lane", ok3 == 0x0001);
}

static void test_vec_v16i8(void)
{
    x64c_v16i8 a;
    x64c_v16i8 b;
    x64c_v16i8 r;
    unsigned long long want[16];
    unsigned long long got[16];
    int i;
    int good;
    int ok3;

    for (i = 0; i < 16; i++) {
        a.lane[i] = (x64c_u8)(0x80u + 3u * (unsigned)i);
        b.lane[i] = (x64c_u8)(0x11u + 5u * (unsigned)i);
    }
    TEST_VEC_INT_ARITH("v16i8", v16i8, 16, 0xffULL);
    TEST_VEC_INT_CMP("v16i8", v16i8, int8_t, 16, x64c_mask16);
    TEST_VEC_INT_SHIFT("v16i8", v16i8, 16, 8, 0xffULL);
    TEST_VEC_MISC("v16i8", v16i8, x64c_u8, 16, x64c_mask16);
}

static void test_vec_v8i16(void)
{
    x64c_v8i16 a;
    x64c_v8i16 b;
    x64c_v8i16 r;
    unsigned long long want[16];
    unsigned long long got[16];
    int i;
    int good;
    int ok3;

    for (i = 0; i < 8; i++) {
        a.lane[i] = (x64c_u16)(0x8000u + 111u * (unsigned)i);
        b.lane[i] = (x64c_u16)(0x0101u + 999u * (unsigned)i);
    }
    TEST_VEC_INT_ARITH("v8i16", v8i16, 8, 0xffffULL);
    TEST_VEC_INT_CMP("v8i16", v8i16, int16_t, 8, x64c_mask8);
    TEST_VEC_INT_SHIFT("v8i16", v8i16, 8, 16, 0xffffULL);
    TEST_VEC_MISC("v8i16", v8i16, x64c_u16, 8, x64c_mask8);
}

/* ---- floating point vector tests -------------------------------------- */

#define TEST_VEC_FLT_ARITH(TAG, PFX, LT, N)                                    \
    do {                                                                       \
        r = x64c_##PFX##_add(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)(a.lane[i] + b.lane[i]))                      \
                good = 0;                                                      \
        check(TAG " add", good);                                               \
        r = x64c_##PFX##_sub(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)(a.lane[i] - b.lane[i]))                      \
                good = 0;                                                      \
        check(TAG " sub", good);                                               \
        r = x64c_##PFX##_mul(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)(a.lane[i] * b.lane[i]))                      \
                good = 0;                                                      \
        check(TAG " mul", good);                                               \
        r = x64c_##PFX##_div(a, b);                                            \
        for (i = 0, good = 1; i < (N); i++)                                    \
            if (r.lane[i] != (LT)(a.lane[i] / b.lane[i]))                      \
                good = 0;                                                      \
        check(TAG " div", good);                                               \
    } while (0)

#define TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, TI, SUFFIX)                         \
    do {                                                                       \
        MT mask = 0;                                                           \
        for (i = 0; i < (N); i++)                                              \
            if (((g_fcmp_truth[TI] >> classify(a.lane[i], b.lane[i])) & 1u)   \
                != 0)                                                          \
                mask = (MT)(mask | ((MT)1 << i));                              \
        check(TAG " " #SUFFIX, x64c_##PFX##_##SUFFIX(a, b) == mask);           \
    } while (0)

#define TEST_VEC_FCMP(TAG, PFX, N, MT)                                         \
    do {                                                                       \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 2, oeq);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 3, ogt);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 4, olt);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 5, oge);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 6, ole);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 7, one);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 8, ord);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 9, ueq);                            \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 10, ugt);                           \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 11, ult);                           \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 12, uge);                           \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 13, ule);                           \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 14, une);                           \
        TEST_VEC_FCMP_ONE(TAG, PFX, MT, N, 15, uno);                           \
    } while (0)

static void test_vec_v4f32(void)
{
    x64c_v4f32 a;
    x64c_v4f32 b;
    x64c_v4f32 r;
    int i;
    int good;

    a.lane[0] = 1.5f;
    a.lane[1] = 3.0f;
    a.lane[2] = -2.0f;
    a.lane[3] = 0.0f;
    b.lane[0] = 1.5f;
    b.lane[1] = -1.0f;
    b.lane[2] = 4.0f;
    b.lane[3] = 2.0f;
    TEST_VEC_FLT_ARITH("v4f32", v4f32, float, 4);
    TEST_VEC_FCMP("v4f32", v4f32, 4, x64c_mask8);
    TEST_VEC_MISC("v4f32", v4f32, float, 4, x64c_mask8);
    r = x64c_v4f32_splat(0.0f);
    r.lane[0] = 4.0f;
    r.lane[1] = 9.0f;
    r.lane[2] = 2.25f;
    r.lane[3] = 0.25f;
    r = x64c_v4f32_sqrt(r);
    check("v4f32 sqrt exact", r.lane[0] == 2.0f && r.lane[1] == 3.0f
                                  && r.lane[2] == 1.5f && r.lane[3] == 0.5f);
    r.lane[0] = -1.0f;
    r = x64c_v4f32_sqrt(r);
    check("v4f32 sqrt(-1) is NaN", r.lane[0] != r.lane[0]);
}

static void test_vec_v2f32(void)
{
    x64c_v2f32 a;
    x64c_v2f32 b;
    x64c_v2f32 r;
    int i;
    int good;

    a.lane[0] = 1.5f;
    a.lane[1] = -2.0f;
    b.lane[0] = 0.5f;
    b.lane[1] = 4.0f;
    TEST_VEC_FLT_ARITH("v2f32", v2f32, float, 2);
    TEST_VEC_FCMP("v2f32", v2f32, 2, x64c_mask8);
    TEST_VEC_MISC8("v2f32", v2f32, float, 2, x64c_mask8);
    r = x64c_v2f32_splat(0.0f);
    r.lane[0] = 9.0f;
    r.lane[1] = 0.25f;
    r = x64c_v2f32_sqrt(r);
    check("v2f32 sqrt exact", r.lane[0] == 3.0f && r.lane[1] == 0.5f);
    r.lane[0] = -9.0f;
    r = x64c_v2f32_sqrt(r);
    check("v2f32 sqrt(-9) is NaN", r.lane[0] != r.lane[0]);
}

static void test_vec_v2f64(void)
{
    x64c_v2f64 a;
    x64c_v2f64 b;
    x64c_v2f64 r;
    int i;
    int good;

    a.lane[0] = 8.0;
    a.lane[1] = -1.0;
    b.lane[0] = 0.5;
    b.lane[1] = 3.0;
    TEST_VEC_FLT_ARITH("v2f64", v2f64, double, 2);
    TEST_VEC_FCMP("v2f64", v2f64, 2, x64c_mask8);
    TEST_VEC_MISC("v2f64", v2f64, double, 2, x64c_mask8);
    r = x64c_v2f64_splat(4.0);
    r = x64c_v2f64_sqrt(r);
    check("v2f64 sqrt exact", r.lane[0] == 2.0 && r.lane[1] == 2.0);
    r.lane[1] = -4.0;
    r = x64c_v2f64_sqrt(r);
    check("v2f64 sqrt(-4) is NaN", r.lane[1] != r.lane[1]);
}

/* ---- vector int <-> fp conversion tests -------------------------------- */

static void test_vec_convert(void)
{
    x64c_v2i32 i2;
    x64c_v2f64 d2;
    x64c_v4i32 i4;
    x64c_v4f32 f4;
    x64c_v2f32 f2;

    /* cvtdq2pd: signed; INT32_MIN/INT32_MAX are exactly representable. */
    i2.lane[0] = 0x80000000u;
    i2.lane[1] = 0x7fffffffu;
    d2 = x64c_v2i32_sitofp_v2f64(i2);
    check("v2i32 sitofp v2f64 is signed", d2.lane[0] == -2147483648.0
                                             && d2.lane[1] == 2147483647.0);

    /* cvttpd2dq: truncation toward zero. */
    d2.lane[0] = -3.9;
    d2.lane[1] = 42.7;
    i2 = x64c_v2i32_fptosi_v2f64(d2);
    check("v2i32 fptosi v2f64 truncates toward zero",
          i2.lane[0] == (x64c_u32)-3 && i2.lane[1] == 42u);

    /* cvttpd2dq: NaN, +-inf and out-of-range lanes give INT32_MIN. */
    d2.lane[0] = (double)NAN;
    d2.lane[1] = 2147483648.0;
    i2 = x64c_v2i32_fptosi_v2f64(d2);
    check("v2i32 fptosi v2f64 NaN -> INT32_MIN",
          i2.lane[0] == 0x80000000u && i2.lane[1] == 0x80000000u);
    d2.lane[0] = -1e300;
    d2.lane[1] = INFINITY;
    i2 = x64c_v2i32_fptosi_v2f64(d2);
    check("v2i32 fptosi v2f64 +-inf/out of range -> INT32_MIN",
          i2.lane[0] == 0x80000000u && i2.lane[1] == 0x80000000u);

    /* cvtdq2ps: signed; INT32_MAX rounds to 2^31, 123456789 to 123456792. */
    i4.lane[0] = 0x80000000u;
    i4.lane[1] = 0x7fffffffu;
    i4.lane[2] = 123456789u;
    i4.lane[3] = 0xffffffffu;
    f4 = x64c_v4i32_sitofp_v4f32(i4);
    check("v4i32 sitofp v4f32 is signed",
          f4.lane[0] == -2147483648.0f && f4.lane[3] == -1.0f);
    check("v4i32 sitofp v4f32 rounds INT32_MAX to 2^31",
          f4.lane[1] == 2147483648.0f);
    check("v4i32 sitofp v4f32 rounds 123456789", f4.lane[2] == 123456792.0f);

    /* cvttps2dq: truncation + integer-indefinite lanes. */
    f4.lane[0] = -7.9f;
    f4.lane[1] = 7.9f;
    f4.lane[2] = NAN;
    f4.lane[3] = 1e30f;
    i4 = x64c_v4i32_fptosi_v4f32(f4);
    check("v4i32 fptosi v4f32 truncates toward zero",
          i4.lane[0] == (x64c_u32)-7 && i4.lane[1] == 7u);
    check("v4i32 fptosi v4f32 NaN/out of range -> INT32_MIN",
          i4.lane[2] == 0x80000000u && i4.lane[3] == 0x80000000u);
    f4.lane[0] = -2147483904.0f; /* below INT32_MIN */
    f4.lane[1] = 2147483648.0f;  /* one past INT32_MAX */
    i4 = x64c_v4i32_fptosi_v4f32(f4);
    check("v4i32 fptosi v4f32 just out of range -> INT32_MIN",
          i4.lane[0] == 0x80000000u && i4.lane[1] == 0x80000000u);

    /* cvtpd2ps: round to nearest even, ties to even. */
    d2.lane[0] = 16777217.0; /* 2^24 + 1: tie -> 2^24 */
    d2.lane[1] = 16777219.0; /* 2^24 + 3: tie -> 2^24 + 4 */
    f2 = x64c_v2f32_fptrunc_v2f64(d2);
    check("v2f32 fptrunc v2f64 ties to even",
          f2.lane[0] == 16777216.0f && f2.lane[1] == 16777220.0f);
    d2.lane[0] = 1.0 / 3.0;
    d2.lane[1] = -1e300; /* overflows float -> -inf */
    f2 = x64c_v2f32_fptrunc_v2f64(d2);
    check("v2f32 fptrunc v2f64 rounds nearest",
          f2.lane[0] == (float)(1.0 / 3.0));
    check("v2f32 fptrunc v2f64 overflow -> -inf",
          f2.lane[1] == -INFINITY);
    d2.lane[0] = 0x1.fffffep127; /* FLT_MAX: the largest finite float */
    d2.lane[1] = 0x1.ffffffp127; /* (2 - 2^-24) * 2^127: rounds to +inf */
    f2 = x64c_v2f32_fptrunc_v2f64(d2);
    check("v2f32 fptrunc FLT_MAX stays finite",
          f2.lane[0] == 0x1.fffffep127f);
    check("v2f32 fptrunc overflow threshold -> +inf", f2.lane[1] == INFINITY);

    /* cvtps2pd: exact. */
    f2.lane[0] = 1.5f;
    f2.lane[1] = -0.1f;
    d2 = x64c_v2f64_fpext_v2f32(f2);
    check("v2f64 fpext v2f32 exact",
          d2.lane[0] == 1.5 && d2.lane[1] == (double)-0.1f);
    d2.lane[0] = (double)NAN;
    d2.lane[1] = -INFINITY;
    f2 = x64c_v2f32_fptrunc_v2f64(d2);
    check("v2f32 fptrunc keeps NaN and -inf",
          f2.lane[0] != f2.lane[0] && f2.lane[1] == -INFINITY);
    d2 = x64c_v2f64_fpext_v2f32(f2);
    check("v2f64 fpext keeps NaN and -inf",
          d2.lane[0] != d2.lane[0] && d2.lane[1] == -INFINITY);
}

/* ---- atomics ----------------------------------------------------------- */

static void test_atomics(void)
{
    x64c_pair p;
    x64c_u8 w8 = 0x12;
    x64c_u16 w16 = 0x1234;
    x64c_u32 w32 = 0x12345678u;
    x64c_u64 w64 = 0x0123456789abcdefULL;

    check("a_xchg u8 old", x64c_a_xchg_u8(&w8, 0x34) == 0x12);
    check("a_xchg u8 new", w8 == 0x34);
    check("a_add u8 old", x64c_a_add_u8(&w8, 0x10) == 0x34);
    check("a_add u8 new", w8 == 0x44);
    check("a_sub u8 old", x64c_a_sub_u8(&w8, 0x04) == 0x44);
    check("a_sub u8 new", w8 == 0x40);
    check("a_and u8 old", x64c_a_and_u8(&w8, 0xf0) == 0x40);
    check("a_or u8 old", x64c_a_or_u8(&w8, 0x0f) == 0x40);
    check("a_or u8 new", w8 == 0x4f);
    check("a_xor u8 old", x64c_a_xor_u8(&w8, 0xff) == 0x4f);
    check("a_xor u8 new", w8 == 0xb0);
    p = x64c_cmpxchg_u8(&w8, 0xb0, 0x55);
    check("cmpxchg u8 success", p.v0 == 0xb0 && p.v1 == 1 && w8 == 0x55);
    p = x64c_cmpxchg_u8(&w8, 0xb0, 0x66);
    check("cmpxchg u8 failure returns old", p.v0 == 0x55 && p.v1 == 0 && w8 == 0x55);
    (void)x64c_a_add_u8(&w8, 0xff);
    check("a_add u8 wraps modulo 256", w8 == 0x54);

    check("a_xchg u16 old", x64c_a_xchg_u16(&w16, 0x5678) == 0x1234);
    check("a_add u16", x64c_a_add_u16(&w16, 0x1000) == 0x5678 && w16 == 0x6678);
    check("a_sub u16", x64c_a_sub_u16(&w16, 0x0078) == 0x6678 && w16 == 0x6600);
    check("a_and u16", x64c_a_and_u16(&w16, 0xff00) == 0x6600 && w16 == 0x6600);
    check("a_or u16", x64c_a_or_u16(&w16, 0x00ff) == 0x6600 && w16 == 0x66ff);
    check("a_xor u16", x64c_a_xor_u16(&w16, 0xffff) == 0x66ff && w16 == 0x9900);
    p = x64c_cmpxchg_u16(&w16, 0x9900, 0x1111);
    check("cmpxchg u16 success", p.v0 == 0x9900 && p.v1 == 1 && w16 == 0x1111);
    p = x64c_cmpxchg_u16(&w16, 0x9900, 0x2222);
    check("cmpxchg u16 failure", p.v0 == 0x1111 && p.v1 == 0 && w16 == 0x1111);

    check("a_xchg u32 old", x64c_a_xchg_u32(&w32, 0x9abcdef0u) == 0x12345678u);
    check("a_add u32",
          x64c_a_add_u32(&w32, 0x10000000u) == 0x9abcdef0u
              && w32 == 0xaabcdef0u);
    check("a_sub u32",
          x64c_a_sub_u32(&w32, 0x000000f0u) == 0xaabcdef0u
              && w32 == 0xaabcde00u);
    check("a_and u32",
          x64c_a_and_u32(&w32, 0xffff0000u) == 0xaabcde00u
              && w32 == 0xaabc0000u);
    check("a_or u32",
          x64c_a_or_u32(&w32, 0x0000ffffu) == 0xaabc0000u
              && w32 == 0xaabcffffu);
    check("a_xor u32",
          x64c_a_xor_u32(&w32, 0xffffffffu) == 0xaabcffffu
              && w32 == 0x55430000u);
    p = x64c_cmpxchg_u32(&w32, 0x55430000u, 0x1);
    check("cmpxchg u32 success", p.v0 == 0x55430000u && p.v1 == 1 && w32 == 1);
    p = x64c_cmpxchg_u32(&w32, 0x55430000u, 0x2);
    check("cmpxchg u32 failure", p.v0 == 1 && p.v1 == 0 && w32 == 1);

    check("a_xchg u64 old",
          x64c_a_xchg_u64(&w64, 0xfedcba9876543210ULL)
              == 0x0123456789abcdefULL);
    check("a_add u64",
          x64c_a_add_u64(&w64, 0x1000000000000000ULL)
              == 0xfedcba9876543210ULL
              && w64 == 0x0edcba9876543210ULL);
    check("a_sub u64",
          x64c_a_sub_u64(&w64, 0x10) == 0x0edcba9876543210ULL
              && w64 == 0x0edcba9876543200ULL);
    check("a_and u64",
          x64c_a_and_u64(&w64, 0xffffffffffffff00ULL)
              == 0x0edcba9876543200ULL
              && w64 == 0x0edcba9876543200ULL);
    check("a_or u64",
          x64c_a_or_u64(&w64, 0xff) == 0x0edcba9876543200ULL
              && w64 == 0x0edcba98765432ffULL);
    check("a_xor u64",
          x64c_a_xor_u64(&w64, 0xffffffffffffffffULL)
              == 0x0edcba98765432ffULL
              && w64 == 0xf123456789abcd00ULL);
    p = x64c_cmpxchg_u64(&w64, 0xf123456789abcd00ULL, 0x7);
    check("cmpxchg u64 success",
          p.v0 == 0xf123456789abcd00ULL && p.v1 == 1 && w64 == 0x7);
    p = x64c_cmpxchg_u64(&w64, 0xf123456789abcd00ULL, 0x9);
    check("cmpxchg u64 failure", p.v0 == 0x7 && p.v1 == 0 && w64 == 0x7);

    x64c_fence_seq_cst();
    check("fence seq_cst returns", 1);
}

/* ---- main -------------------------------------------------------------- */

int main(void)
{
    printf("# engine: int128=%d atomics=%d sqrt_insn=%d\n", X64C_HAS_INT128,
           X64C_HAS_ATOMICS, X64C_HAS_SQRT_INSN);

    test_i128_arith();
    test_i128_shift();
    test_i128_cmp();
    test_i128_conv();
    test_i128_fp();
    test_i128_fp_random();
    test_bits();
    test_float_scalar();
    test_fcmp();
    test_vec_v4i32();
    test_vec_v2i32();
    test_vec_v2i64();
    test_vec_v16i8();
    test_vec_v8i16();
    test_vec_v4f32();
    test_vec_v2f32();
    test_vec_v2f64();
    test_vec_convert();
    test_atomics();

    if (g_fail == 0) {
        printf("PASS: support_test (%d ok)\n", g_ok);
        return 0;
    }
    printf("FAIL: support_test (%d ok, %d failed)\n", g_ok, g_fail);
    return 1;
}
