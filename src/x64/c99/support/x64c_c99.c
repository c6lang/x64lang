/* SPDX-License-Identifier: MIT */
/* src/x64/c99/support/x64c_c99.c — implementation of the C99 support layer.
 *
 * Everything here is plain C99; the GNU-only pieces are guarded and listed in
 * the header.  The two i128 engines (native __int128 vs {lo,hi}) are selected
 * by X64C_HAS_INT128 and must produce bit-identical results; the self test
 * (tests/c99/support_test.c) pins the same absolute values under both.
 *
 * Reference: docs/c99-design.md §4 (C99 mapping), docs/coding-style.md §0.
 */

#include "x64c_c99.h"

#include <stdint.h>
#include <string.h>

/* The ABI is byte-layout based (bitcast, memcpy load/store); refuse to build
 * on a host whose basic types are not the ones the emitter assumes. */
typedef char x64c__check_u8[(sizeof(x64c_u8) == 1) ? 1 : -1];
typedef char x64c__check_u16[(sizeof(x64c_u16) == 2) ? 1 : -1];
typedef char x64c__check_u32[(sizeof(x64c_u32) == 4) ? 1 : -1];
typedef char x64c__check_u64[(sizeof(x64c_u64) == 8) ? 1 : -1];
typedef char x64c__check_u128[(sizeof(x64c_u128) == 16) ? 1 : -1];
typedef char x64c__check_f32[(sizeof(float) == 4) ? 1 : -1];
typedef char x64c__check_f64[(sizeof(double) == 8) ? 1 : -1];
typedef char x64c__check_v2i32[(sizeof(x64c_v2i32) == 8) ? 1 : -1];
typedef char x64c__check_v2f32[(sizeof(x64c_v2f32) == 8) ? 1 : -1];
typedef char x64c__check_v4i32[(sizeof(x64c_v4i32) == 16) ? 1 : -1];
typedef char x64c__check_v2i64[(sizeof(x64c_v2i64) == 16) ? 1 : -1];
typedef char x64c__check_v16i8[(sizeof(x64c_v16i8) == 16) ? 1 : -1];
typedef char x64c__check_v8i16[(sizeof(x64c_v8i16) == 16) ? 1 : -1];
typedef char x64c__check_v4f32[(sizeof(x64c_v4f32) == 16) ? 1 : -1];
typedef char x64c__check_v2f64[(sizeof(x64c_v2f64) == 16) ? 1 : -1];
typedef char x64c__check_i8[(sizeof(int8_t) == 1) ? 1 : -1];
typedef char x64c__check_i16[(sizeof(int16_t) == 2) ? 1 : -1];
typedef char x64c__check_i32[(sizeof(int32_t) == 4) ? 1 : -1];
typedef char x64c__check_i64[(sizeof(int64_t) == 8) ? 1 : -1];

#if defined(__GNUC__) && !defined(X64C_NO_BUILTIN)
#  define X64C_USE_BUILTIN_BITS 1
#else
#  define X64C_USE_BUILTIN_BITS 0
#endif

/* The portable bit helpers are needed by the non-builtin paths and by the
 * portable i128 -> double conversion. */
#if !X64C_USE_BUILTIN_BITS
#  define X64C_NEED_POP_CTZ 1
#endif
#if !X64C_USE_BUILTIN_BITS || !X64C_HAS_INT128
#  define X64C_NEED_CLZ 1
#endif

#define X64C_I128_MIN_HI 0x8000000000000000ULL
#define X64C_U64_MAX     0xffffffffffffffffULL

/* ---- small integer helpers --------------------------------------------- */

/* Portable arithmetic right shift of a `width`-bit value held in a u64.
 * n >= width gives a full sign fill.  No implementation-defined behaviour. */
static x64c_u64 x64c__ashr64(x64c_u64 v, unsigned n, unsigned width)
{
    x64c_u64 fill;
    x64c_u64 mask;

    if (n == 0)
        return v;
    if (n >= width)
        return ((v >> (width - 1)) & 1u) ? X64C_U64_MAX : 0u;
    mask = (width == 64) ? X64C_U64_MAX : ((((x64c_u64)1) << width) - 1u);
    fill = (v & (((x64c_u64)1) << (width - 1))) ? X64C_U64_MAX : 0u;
    return ((v >> n) | (fill << (width - n))) & mask;
}

#ifdef X64C_NEED_POP_CTZ

static unsigned x64c__pop64(x64c_u64 v)
{
    v = v - ((v >> 1) & 0x5555555555555555ULL);
    v = (v & 0x3333333333333333ULL) + ((v >> 2) & 0x3333333333333333ULL);
    v = (v + (v >> 4)) & 0x0f0f0f0f0f0f0f0fULL;
    return (unsigned)((v * 0x0101010101010101ULL) >> 56);
}

#endif /* X64C_NEED_POP_CTZ */

#ifdef X64C_NEED_CLZ

static unsigned x64c__clz64(x64c_u64 v)
{
    unsigned n = 0;

    if (v == 0)
        return 64;
    if ((v >> 32) == 0) {
        n += 32;
        v <<= 32;
    }
    if ((v >> 48) == 0) {
        n += 16;
        v <<= 16;
    }
    if ((v >> 56) == 0) {
        n += 8;
        v <<= 8;
    }
    if ((v >> 60) == 0) {
        n += 4;
        v <<= 4;
    }
    if ((v >> 62) == 0) {
        n += 2;
        v <<= 2;
    }
    if ((v >> 63) == 0)
        n += 1;
    return n;
}

#endif /* X64C_NEED_CLZ */

#ifdef X64C_NEED_POP_CTZ

static unsigned x64c__ctz64(x64c_u64 v)
{
    unsigned n = 0;

    if (v == 0)
        return 64;
    if ((v & 0xffffffffULL) == 0) {
        n += 32;
        v >>= 32;
    }
    if ((v & 0xffffULL) == 0) {
        n += 16;
        v >>= 16;
    }
    if ((v & 0xffULL) == 0) {
        n += 8;
        v >>= 8;
    }
    if ((v & 0xfULL) == 0) {
        n += 4;
        v >>= 4;
    }
    if ((v & 0x3ULL) == 0) {
        n += 2;
        v >>= 2;
    }
    if ((v & 0x1ULL) == 0)
        n += 1;
    return n;
}

#endif /* X64C_NEED_POP_CTZ */

/* ---- i128: engine-private helpers -------------------------------------- */

#if X64C_HAS_INT128

__extension__ typedef __int128 x64c_i128;
__extension__ typedef unsigned __int128 x64c_n128;

static x64c_n128 x64c__native(x64c_u128 a)
{
    return ((x64c_n128)a.hi << 64) | (x64c_n128)a.lo;
}

static x64c_u128 x64c__pairof(x64c_n128 v)
{
    x64c_u128 r;

    r.lo = (x64c_u64)v;
    r.hi = (x64c_u64)(v >> 64);
    return r;
}

#else /* portable engine */

/* a * b -> 128 bits, 32-bit limbs, every partial product exact. */
static x64c_pair x64c__mul64(x64c_u64 a, x64c_u64 b)
{
    x64c_u64 a0 = a & 0xffffffffULL;
    x64c_u64 a1 = a >> 32;
    x64c_u64 b0 = b & 0xffffffffULL;
    x64c_u64 b1 = b >> 32;
    x64c_u64 p00 = a0 * b0;
    x64c_u64 p01 = a0 * b1;
    x64c_u64 p10 = a1 * b0;
    x64c_u64 p11 = a1 * b1;
    x64c_u64 mid = (p00 >> 32) + (p01 & 0xffffffffULL) + (p10 & 0xffffffffULL);
    x64c_pair r;

    r.v0 = (p00 & 0xffffffffULL) | (mid << 32);
    r.v1 = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    return r;
}

static x64c_u128 x64c__neg128(x64c_u128 a)
{
    x64c_u128 r;

    r.lo = 0u - a.lo;
    r.hi = 0u - a.hi - ((a.lo != 0) ? 1u : 0u);
    return r;
}

static int x64c__ult128(x64c_u128 a, x64c_u128 b)
{
    if (a.hi != b.hi)
        return a.hi < b.hi;
    return a.lo < b.lo;
}

/* Restoring 128-bit division; b must be non-zero. */
static void x64c__divmod128(x64c_u128 a, x64c_u128 b, x64c_u128 *q,
                            x64c_u128 *r)
{
    x64c_u128 rem;
    x64c_u128 quo;
    int i;

    rem.lo = 0;
    rem.hi = 0;
    quo.lo = 0;
    quo.hi = 0;
    for (i = 127; i >= 0; i--) {
        unsigned bit = (unsigned)((i >= 64) ? ((a.hi >> (i - 64)) & 1u)
                                            : ((a.lo >> i) & 1u));

        rem.hi = (rem.hi << 1) | (rem.lo >> 63);
        rem.lo = (rem.lo << 1) | bit;
        if (!x64c__ult128(rem, b)) {
            x64c_u64 old_lo = rem.lo;

            rem.lo -= b.lo;
            rem.hi = rem.hi - b.hi - ((old_lo < b.lo) ? 1u : 0u);
            if (i >= 64)
                quo.hi |= ((x64c_u64)1) << (i - 64);
            else
                quo.lo |= ((x64c_u64)1) << i;
        }
    }
    *q = quo;
    *r = rem;
}

#endif /* X64C_HAS_INT128 */

/* ---- i128: public surface ---------------------------------------------- */

x64c_u128 x64c_u128_from_u64_pair(x64c_u64 lo, x64c_u64 hi)
{
    return x64c_u128_make(lo, hi);
}

x64c_u64 x64c_u128_to_u64_lo(x64c_u128 a) { return a.lo; }

x64c_u64 x64c_u128_to_u64_hi(x64c_u128 a) { return a.hi; }

x64c_u128 x64c_u128_add(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 r;

    r.lo = a.lo + b.lo;
    r.hi = a.hi + b.hi + ((r.lo < a.lo) ? 1u : 0u);
    return r;
}

x64c_u128 x64c_u128_sub(x64c_u128 a, x64c_u128 b)
{
    x64c_u128 r;

    r.lo = a.lo - b.lo;
    r.hi = a.hi - b.hi - ((a.lo < b.lo) ? 1u : 0u);
    return r;
}

x64c_u128 x64c_u128_mul(x64c_u128 a, x64c_u128 b)
{
#if X64C_HAS_INT128
    return x64c__pairof(x64c__native(a) * x64c__native(b));
#else
    {
        x64c_pair ll = x64c__mul64(a.lo, b.lo);
        x64c_u128 r;

        r.lo = ll.v0;
        r.hi = ll.v1 + a.lo * b.hi + a.hi * b.lo;
        return r;
    }
#endif
}

x64c_u128 x64c_u128_udiv(x64c_u128 a, x64c_u128 b)
{
    if ((b.lo | b.hi) == 0)
        return x64c_u128_zero(); /* unreachable by construction; defined as 0
                                   so a bug cannot turn into SIGFPE */
#if X64C_HAS_INT128
    return x64c__pairof(x64c__native(a) / x64c__native(b));
#else
    {
        x64c_u128 q;
        x64c_u128 r;

        x64c__divmod128(a, b, &q, &r);
        return q;
    }
#endif
}

x64c_u128 x64c_u128_urem(x64c_u128 a, x64c_u128 b)
{
    if ((b.lo | b.hi) == 0)
        return x64c_u128_zero(); /* unreachable by construction: the lifter traps on a zero
                                   * divisor before this call; defined as 0
                                   * so a bug cannot turn into SIGFPE */
#if X64C_HAS_INT128
    return x64c__pairof(x64c__native(a) % x64c__native(b));
#else
    {
        x64c_u128 q;
        x64c_u128 r;

        x64c__divmod128(a, b, &q, &r);
        return r;
    }
#endif
}

static int x64c__is_i128_min(x64c_u128 a)
{
    return a.lo == 0 && a.hi == X64C_I128_MIN_HI;
}

static int x64c__is_minus_one(x64c_u128 a)
{
    return a.lo == X64C_U64_MAX && a.hi == X64C_U64_MAX;
}

x64c_u128 x64c_u128_sdiv(x64c_u128 a, x64c_u128 b)
{
    if ((b.lo | b.hi) == 0)
        return x64c_u128_zero(); /* unreachable by construction: the lifter traps on a zero
                                   * divisor before this call; defined as 0
                                   * so a bug cannot turn into SIGFPE */
    if (x64c__is_i128_min(a) && x64c__is_minus_one(b))
        return a; /* INT128_MIN / -1 wraps to INT128_MIN */
#if X64C_HAS_INT128
    return x64c__pairof((x64c_i128)x64c__native(a) / (x64c_i128)x64c__native(b));
#else
    {
        int neg_a = (int)(a.hi >> 63);
        int neg_b = (int)(b.hi >> 63);
        x64c_u128 ma = neg_a ? x64c__neg128(a) : a;
        x64c_u128 mb = neg_b ? x64c__neg128(b) : b;
        x64c_u128 q;
        x64c_u128 r;

        x64c__divmod128(ma, mb, &q, &r);
        return (neg_a != neg_b) ? x64c__neg128(q) : q;
    }
#endif
}

x64c_u128 x64c_u128_srem(x64c_u128 a, x64c_u128 b)
{
    if ((b.lo | b.hi) == 0)
        return x64c_u128_zero(); /* unreachable by construction: the lifter traps on a zero
                                   * divisor before this call; defined as 0
                                   * so a bug cannot turn into SIGFPE */
    if (x64c__is_i128_min(a) && x64c__is_minus_one(b))
        return x64c_u128_zero(); /* INT128_MIN % -1 is 0 */
#if X64C_HAS_INT128
    return x64c__pairof((x64c_i128)x64c__native(a) % (x64c_i128)x64c__native(b));
#else
    {
        int neg_a = (int)(a.hi >> 63);
        int neg_b = (int)(b.hi >> 63);
        x64c_u128 ma = neg_a ? x64c__neg128(a) : a;
        x64c_u128 mb = neg_b ? x64c__neg128(b) : b;
        x64c_u128 q;
        x64c_u128 r;

        x64c__divmod128(ma, mb, &q, &r);
        return neg_a ? x64c__neg128(r) : r;
    }
#endif
}

x64c_u128 x64c_u128_shl(x64c_u128 a, x64c_u32 n)
{
    x64c_u128 r;

    if (n >= 128) {
        r.lo = 0;
        r.hi = 0;
        return r;
    }
    if (n == 0)
        return a;
    if (n >= 64) {
        r.hi = a.lo << (n - 64);
        r.lo = 0;
        return r;
    }
    r.hi = (a.hi << n) | (a.lo >> (64 - n));
    r.lo = a.lo << n;
    return r;
}

x64c_u128 x64c_u128_lshr(x64c_u128 a, x64c_u32 n)
{
    x64c_u128 r;

    if (n >= 128) {
        r.lo = 0;
        r.hi = 0;
        return r;
    }
    if (n == 0)
        return a;
    if (n >= 64) {
        r.lo = a.hi >> (n - 64);
        r.hi = 0;
        return r;
    }
    r.lo = (a.lo >> n) | (a.hi << (64 - n));
    r.hi = a.hi >> n;
    return r;
}

x64c_u128 x64c_u128_ashr(x64c_u128 a, x64c_u32 n)
{
    x64c_u128 r;

    if (n == 0)
        return a;
    if (n >= 128) {
        x64c_u64 fill = (a.hi >> 63) ? X64C_U64_MAX : 0u;

        r.lo = fill;
        r.hi = fill;
        return r;
    }
    r.hi = x64c__ashr64(a.hi, (n >= 64) ? 64u : n, 64);
    r.lo = (n >= 64) ? x64c__ashr64(a.hi, n - 64, 64)
                     : ((a.lo >> n) | (a.hi << (64 - n)));
    return r;
}

int x64c_u128_ult(x64c_u128 a, x64c_u128 b)
{
    if (a.hi != b.hi)
        return a.hi < b.hi;
    return a.lo < b.lo;
}

int x64c_u128_ule(x64c_u128 a, x64c_u128 b)
{
    return !x64c_u128_ult(b, a);
}

int x64c_u128_slt(x64c_u128 a, x64c_u128 b)
{
    int neg_a = (int)(a.hi >> 63);
    int neg_b = (int)(b.hi >> 63);

    if (neg_a != neg_b)
        return neg_a;
    return x64c_u128_ult(a, b);
}

int x64c_u128_sle(x64c_u128 a, x64c_u128 b)
{
    return !x64c_u128_slt(b, a);
}

int x64c_u128_eq(x64c_u128 a, x64c_u128 b)
{
    return a.lo == b.lo && a.hi == b.hi;
}

int x64c_u128_ne(x64c_u128 a, x64c_u128 b)
{
    return !x64c_u128_eq(a, b);
}

x64c_u8 x64c_u128_trunc8(x64c_u128 a) { return (x64c_u8)a.lo; }

x64c_u16 x64c_u128_trunc16(x64c_u128 a) { return (x64c_u16)a.lo; }

x64c_u32 x64c_u128_trunc32(x64c_u128 a) { return (x64c_u32)a.lo; }

x64c_u64 x64c_u128_trunc64(x64c_u128 a) { return a.lo; }

/* Sign extension of a width-bit value held in a u64 to 128 bits. */
static x64c_u128 x64c__sext128(x64c_u64 v, unsigned width)
{
    x64c_u64 mask = (width == 64) ? X64C_U64_MAX
                                  : ((((x64c_u64)1) << width) - 1u);
    x64c_u64 sign = ((x64c_u64)1) << (width - 1);
    x64c_u64 fill = (v & sign) ? X64C_U64_MAX : 0u;
    x64c_u128 r;

    r.lo = (v & mask) | (fill & ~mask);
    r.hi = fill;
    return r;
}

x64c_u128 x64c_u128_zext8(x64c_u8 a) { return x64c_u128_make(a, 0); }

x64c_u128 x64c_u128_zext16(x64c_u16 a) { return x64c_u128_make(a, 0); }

x64c_u128 x64c_u128_zext32(x64c_u32 a) { return x64c_u128_make(a, 0); }

x64c_u128 x64c_u128_zext64(x64c_u64 a) { return x64c_u128_make(a, 0); }

x64c_u128 x64c_u128_sext8(x64c_u8 a) { return x64c__sext128(a, 8); }

x64c_u128 x64c_u128_sext16(x64c_u16 a) { return x64c__sext128(a, 16); }

x64c_u128 x64c_u128_sext32(x64c_u32 a) { return x64c__sext128(a, 32); }

x64c_u128 x64c_u128_sext64(x64c_u64 a) { return x64c__sext128(a, 64); }

/* ---- i128 <-> double --------------------------------------------------- */

#if !X64C_HAS_INT128

/* 2^e as an exact double, -1022 <= e <= 1023. */
static double x64c__pow2i(int e)
{
    x64c_u64 bits = (x64c_u64)(e + 1023) << 52;
    double d;

    memcpy(&d, &bits, sizeof d);
    return d;
}

static unsigned x64c__bit128(x64c_u128 a, unsigned i)
{
    if (i >= 64)
        return (unsigned)((a.hi >> (i - 64)) & 1u);
    return (unsigned)((a.lo >> i) & 1u);
}

static int x64c__any_below(x64c_u128 a, unsigned n)
{
    if (n == 0)
        return 0;
    if (n >= 128)
        return (a.lo | a.hi) != 0;
    if (n > 64)
        return a.lo != 0 || (a.hi & ((((x64c_u64)1) << (n - 64)) - 1u)) != 0;
    if (n == 64)
        return a.lo != 0;
    return (a.lo & ((((x64c_u64)1) << n) - 1u)) != 0;
}

static unsigned x64c__clz128(x64c_u128 a)
{
    if (a.hi != 0)
        return x64c__clz64(a.hi);
    return 64u + x64c__clz64(a.lo);
}

/* Correctly rounded u128 -> double (round to nearest, ties to even). */
static double x64c__u128_to_f64(x64c_u128 a)
{
    unsigned e;
    unsigned sh;
    x64c_u64 mant;
    int guard;
    int sticky;

    if (a.hi == 0)
        return (double)a.lo;
    e = 127u - x64c__clz128(a); /* index of the most significant bit, >= 64 */
    sh = e - 52u;               /* 12..75 */
    if (sh >= 64)
        mant = a.hi >> (sh - 64);
    else
        mant = (a.lo >> sh) | (a.hi << (64 - sh));
    guard = (int)x64c__bit128(a, sh - 1u);
    sticky = x64c__any_below(a, sh - 1u);
    if (guard && (sticky || (mant & 1u))) {
        mant++;
        if ((mant >> 53) != 0) {
            mant >>= 1;
            e++;
        }
    }
    return (double)mant * x64c__pow2i((int)(e - 52u));
}

/* Exact truncation of a finite, non-negative double < 2^128 to u128. */
static x64c_u128 x64c__from_f64_bits(double v)
{
    x64c_u64 bits;
    unsigned exp;
    x64c_u64 man;
    int shift;
    x64c_u128 r;

    r.lo = 0;
    r.hi = 0;
    memcpy(&bits, &v, sizeof bits);
    exp = (unsigned)((bits >> 52) & 0x7ffu);
    man = bits & 0xfffffffffffffULL;
    if (exp == 0 || exp == 0x7ffu)
        return r; /* below 1 (truncates to 0) or inf/nan (filtered by caller) */
    man |= ((x64c_u64)1) << 52;
    shift = (int)exp - 1075; /* value = man * 2^shift */
    if (shift < 0) {
        unsigned sh = (unsigned)(-shift);

        if (sh < 64)
            r.lo = man >> sh; /* |v| < 1 truncates to 0 when sh >= 53 */
    } else if (shift == 0) {
        r.lo = man;
    } else if (shift < 64) {
        r.hi = man >> (64 - shift);
        r.lo = man << shift;
    } else {
        r.hi = man << (shift - 64);
    }
    return r;
}

#endif /* !X64C_HAS_INT128 */

double x64c_u128_to_f64(x64c_u128 a)
{
#if X64C_HAS_INT128
    return (double)x64c__native(a);
#else
    return x64c__u128_to_f64(a);
#endif
}

double x64c_u128_to_f64_signed(x64c_u128 a)
{
#if X64C_HAS_INT128
    return (double)(x64c_i128)x64c__native(a);
#else
    {
        int neg = (int)(a.hi >> 63);
        double d = x64c__u128_to_f64(neg ? x64c__neg128(a) : a);

        return neg ? -d : d;
    }
#endif
}

static x64c_u128 x64c__i128_min_value(void)
{
    return x64c_u128_make(0, X64C_I128_MIN_HI);
}

x64c_u128 x64c_u128_from_f64(double v)
{
    if (!(v == v))
        return x64c__i128_min_value(); /* NaN */
    if (v >= 0x1p127 || v < -0x1p127)
        return x64c__i128_min_value(); /* out of range, cvttsd2si indefinite */
#if X64C_HAS_INT128
    return x64c__pairof((x64c_n128)(x64c_i128)v);
#else
    if (v < 0.0)
        return x64c__neg128(x64c__from_f64_bits(-v));
    return x64c__from_f64_bits(v);
#endif
}

x64c_u128 x64c_u128_from_f64_unsigned(double v)
{
    if (!(v == v) || v < 0.0)
        return x64c_u128_zero(); /* NaN or negative: t truncates to 0 here */
    if (v >= 0x1p128) {
        x64c_u128 all;

        all.lo = X64C_U64_MAX;
        all.hi = X64C_U64_MAX;
        return all;
    }
#if X64C_HAS_INT128
    return x64c__pairof((x64c_n128)v);
#else
    return x64c__from_f64_bits(v);
#endif
}

/* ---- bit builtins ------------------------------------------------------ */

x64c_u8 x64c_ctpop_u8(x64c_u8 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u8)__builtin_popcount((unsigned)v);
#else
    return (x64c_u8)x64c__pop64((x64c_u64)v);
#endif
}

x64c_u16 x64c_ctpop_u16(x64c_u16 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u16)__builtin_popcount((unsigned)v);
#else
    return (x64c_u16)x64c__pop64((x64c_u64)v);
#endif
}

x64c_u32 x64c_ctpop_u32(x64c_u32 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u32)__builtin_popcount(v);
#else
    return (x64c_u32)x64c__pop64((x64c_u64)v);
#endif
}

x64c_u64 x64c_ctpop_u64(x64c_u64 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u64)__builtin_popcountll(v);
#else
    return (x64c_u64)x64c__pop64(v);
#endif
}

x64c_u8 x64c_ctlz_u8(x64c_u8 v)
{
    if (v == 0)
        return 8;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u8)(__builtin_clzll((x64c_u64)v) - 56u);
#else
    return (x64c_u8)(x64c__clz64((x64c_u64)v) - 56u);
#endif
}

x64c_u16 x64c_ctlz_u16(x64c_u16 v)
{
    if (v == 0)
        return 16;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u16)(__builtin_clzll((x64c_u64)v) - 48u);
#else
    return (x64c_u16)(x64c__clz64((x64c_u64)v) - 48u);
#endif
}

x64c_u32 x64c_ctlz_u32(x64c_u32 v)
{
    if (v == 0)
        return 32;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u32)(__builtin_clzll((x64c_u64)v) - 32u);
#else
    return (x64c_u32)(x64c__clz64((x64c_u64)v) - 32u);
#endif
}

x64c_u64 x64c_ctlz_u64(x64c_u64 v)
{
    if (v == 0)
        return 64;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u64)__builtin_clzll(v);
#else
    return (x64c_u64)x64c__clz64(v);
#endif
}

x64c_u8 x64c_cttz_u8(x64c_u8 v)
{
    if (v == 0)
        return 8;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u8)__builtin_ctzll((x64c_u64)v);
#else
    return (x64c_u8)x64c__ctz64((x64c_u64)v);
#endif
}

x64c_u16 x64c_cttz_u16(x64c_u16 v)
{
    if (v == 0)
        return 16;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u16)__builtin_ctzll((x64c_u64)v);
#else
    return (x64c_u16)x64c__ctz64((x64c_u64)v);
#endif
}

x64c_u32 x64c_cttz_u32(x64c_u32 v)
{
    if (v == 0)
        return 32;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u32)__builtin_ctzll((x64c_u64)v);
#else
    return (x64c_u32)x64c__ctz64((x64c_u64)v);
#endif
}

x64c_u64 x64c_cttz_u64(x64c_u64 v)
{
    if (v == 0)
        return 64;
#if X64C_USE_BUILTIN_BITS
    return (x64c_u64)__builtin_ctzll(v);
#else
    return (x64c_u64)x64c__ctz64(v);
#endif
}

x64c_u16 x64c_bswap_u16(x64c_u16 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u16)__builtin_bswap16(v);
#else
    return (x64c_u16)(((v & 0x00ffu) << 8) | ((v & 0xff00u) >> 8));
#endif
}

x64c_u32 x64c_bswap_u32(x64c_u32 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u32)__builtin_bswap32(v);
#else
    return ((v & 0x000000ffu) << 24) | ((v & 0x0000ff00u) << 8)
           | ((v & 0x00ff0000u) >> 8) | ((v & 0xff000000u) >> 24);
#endif
}

x64c_u64 x64c_bswap_u64(x64c_u64 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u64)__builtin_bswap64(v);
#else
    return ((x64c_u64)x64c_bswap_u32((x64c_u32)v) << 32)
           | (x64c_u64)x64c_bswap_u32((x64c_u32)(v >> 32));
#endif
}

/* ---- scalar floating point --------------------------------------------- */

float x64c_sqrt_f32(float v)
{
#if X64C_HAS_SQRT_INSN
    float r;

    __asm__ ("sqrtss %1, %0" : "=x"(r) : "x"(v));
    return r;
#else
    return __builtin_sqrtf(v); /* needs -lm unless the compiler folds it */
#endif
}

double x64c_sqrt_f64(double v)
{
#if X64C_HAS_SQRT_INSN
    double r;

    __asm__ ("sqrtsd %1, %0" : "=x"(r) : "x"(v));
    return r;
#else
    return __builtin_sqrt(v); /* needs -lm unless the compiler folds it */
#endif
}

x64c_u8 x64c_fptosi_i8(double v)
{
    if (!(v > -129.0 && v < 128.0))
        return 0x80u;
    return (x64c_u8)(int)v;
}

x64c_u16 x64c_fptosi_i16(double v)
{
    if (!(v > -32769.0 && v < 32768.0))
        return 0x8000u;
    return (x64c_u16)(int)v;
}

x64c_u32 x64c_fptosi_i32(double v)
{
    if (!(v > -2147483649.0 && v < 2147483648.0))
        return 0x80000000u;
    return (x64c_u32)(int32_t)v;
}

x64c_u64 x64c_fptosi_i64(double v)
{
    if (!(v >= -9223372036854775808.0 && v < 9223372036854775808.0))
        return 0x8000000000000000ULL;
    return (x64c_u64)(int64_t)v;
}

x64c_u8 x64c_fptoui_i8(double v)
{
    if (!(v > -1.0 && v < 256.0))
        return 0xffu;
    return (x64c_u8)(unsigned)v;
}

x64c_u16 x64c_fptoui_i16(double v)
{
    if (!(v > -1.0 && v < 65536.0))
        return 0xffffu;
    return (x64c_u16)(unsigned)v;
}

x64c_u32 x64c_fptoui_i32(double v)
{
    if (!(v > -1.0 && v < 4294967296.0))
        return 0xffffffffu;
    return (x64c_u32)(uint32_t)v;
}

x64c_u64 x64c_fptoui_i64(double v)
{
    if (!(v > -1.0 && v < 18446744073709551616.0))
        return 0xffffffffffffffffULL;
    return (x64c_u64)(uint64_t)v;
}

double x64c_sitofp_i8(x64c_u8 v) { return (double)(int8_t)v; }

double x64c_sitofp_i16(x64c_u16 v) { return (double)(int16_t)v; }

double x64c_sitofp_i32(x64c_u32 v) { return (double)(int32_t)v; }

double x64c_sitofp_i64(x64c_u64 v) { return (double)(int64_t)v; }

float x64c_sitofp_i8_f32(x64c_u8 v) { return (float)(int8_t)v; }

float x64c_sitofp_i16_f32(x64c_u16 v) { return (float)(int16_t)v; }

float x64c_sitofp_i32_f32(x64c_u32 v) { return (float)(int32_t)v; }

float x64c_sitofp_i64_f32(x64c_u64 v) { return (float)(int64_t)v; }

double x64c_uitofp_i8(x64c_u8 v) { return (double)v; }

double x64c_uitofp_i16(x64c_u16 v) { return (double)v; }

double x64c_uitofp_i32(x64c_u32 v) { return (double)v; }

double x64c_uitofp_i64(x64c_u64 v) { return (double)v; }

float x64c_uitofp_i8_f32(x64c_u8 v) { return (float)v; }

float x64c_uitofp_i16_f32(x64c_u16 v) { return (float)v; }

float x64c_uitofp_i32_f32(x64c_u32 v) { return (float)v; }

float x64c_uitofp_i64_f32(x64c_u64 v) { return (float)v; }

/* ---- fcmp predicates --------------------------------------------------- */
/* Ordered predicates are the C relations (false for NaN); unordered ones are
 * "either operand is NaN, or the corresponding C relation"; `one` needs an
 * explicit ord because C's `!=` is true for NaN. */

static int x64c__is_nan(double x) { return x != x; }

int x64c_fcmp_false(double a, double b)
{
    (void)a;
    (void)b;
    return 0;
}

int x64c_fcmp_true(double a, double b)
{
    (void)a;
    (void)b;
    return 1;
}

int x64c_fcmp_oeq(double a, double b) { return a == b; }

int x64c_fcmp_ogt(double a, double b) { return a > b; }

int x64c_fcmp_olt(double a, double b) { return a < b; }

int x64c_fcmp_oge(double a, double b) { return a >= b; }

int x64c_fcmp_ole(double a, double b) { return a <= b; }

int x64c_fcmp_one(double a, double b)
{
    return !x64c__is_nan(a) && !x64c__is_nan(b) && a != b;
}

int x64c_fcmp_ord(double a, double b)
{
    return !x64c__is_nan(a) && !x64c__is_nan(b);
}

int x64c_fcmp_uno(double a, double b)
{
    return x64c__is_nan(a) || x64c__is_nan(b);
}

int x64c_fcmp_ueq(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a == b;
}

int x64c_fcmp_ugt(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a > b;
}

int x64c_fcmp_ult(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a < b;
}

int x64c_fcmp_uge(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a >= b;
}

int x64c_fcmp_ule(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a <= b;
}

int x64c_fcmp_une(double a, double b)
{
    return x64c_fcmp_uno(a, b) || a != b;
}

/* ---- vector scaffolding ------------------------------------------------ */

/* Compare every lane and return the <N x i1> mask (lane 0 is bit 0). */
#define X64C_VEC_CMP_FN(NAME, VT, N, MT, SUFFIX, EXPR)                         \
    MT x64c_##NAME##_##SUFFIX(VT a, VT b)                                      \
    {                                                                          \
        MT m = 0;                                                              \
        int i;                                                                 \
        for (i = 0; i < (N); i++) {                                            \
            if (EXPR)                                                          \
                m = (MT)(m | ((MT)1 << i));                                    \
        }                                                                      \
        return m;                                                              \
    }

#define X64C_VEC_FCMP_FN(NAME, VT, N, MT, SUFFIX)                              \
    MT x64c_##NAME##_##SUFFIX(VT a, VT b)                                      \
    {                                                                          \
        MT m = 0;                                                              \
        int i;                                                                 \
        for (i = 0; i < (N); i++) {                                            \
            if (x64c_fcmp_##SUFFIX(a.lane[i], b.lane[i]))                      \
                m = (MT)(m | ((MT)1 << i));                                    \
        }                                                                      \
        return m;                                                              \
    }

#define X64C_VEC_SELECT(NAME, VT, N, MT)                                       \
    VT x64c_##NAME##_select(MT m, VT a, VT b)                                  \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = ((m >> i) & 1u) ? a.lane[i] : b.lane[i];               \
        return r;                                                              \
    }

#define X64C_VEC_SHUFFLE(NAME, VT, N)                                          \
    VT x64c_##NAME##_shuffle(VT a, VT b, const x64c_u32 *lane_index)           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++) {                                            \
            x64c_u32 k = lane_index[i];                                        \
            if (k < (x64c_u32)(N))                                             \
                r.lane[i] = a.lane[k];                                         \
            else if (k < (x64c_u32)(2 * (N)))                                  \
                r.lane[i] = b.lane[k - (x64c_u32)(N)];                         \
            else                                                               \
                r.lane[i] = 0;                                                 \
        }                                                                      \
        return r;                                                              \
    }

#define X64C_VEC_LANE(NAME, VT, LT, N)                                         \
    LT x64c_##NAME##_extract(VT a, x64c_u32 lane_index)                        \
    {                                                                          \
        if (lane_index >= (x64c_u32)(N))                                       \
            return (LT)0;                                                      \
        return a.lane[lane_index];                                             \
    }                                                                          \
    VT x64c_##NAME##_insert(VT a, x64c_u32 lane_index, LT v)                   \
    {                                                                          \
        if (lane_index < (x64c_u32)(N))                                        \
            a.lane[lane_index] = v;                                            \
        return a;                                                              \
    }

#define X64C_VEC_SPLAT(NAME, VT, LT, N)                                        \
    VT x64c_##NAME##_splat(LT v)                                               \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = v;                                                     \
        return r;                                                              \
    }

/* IR loads and stores are unaligned (align 1), so every transfer is memcpy. */
#define X64C_VEC_LOAD_STORE(NAME, VT)                                          \
    VT x64c_##NAME##_load(const void *p)                                       \
    {                                                                          \
        VT r;                                                                  \
        memcpy(&r, p, sizeof r);                                               \
        return r;                                                              \
    }                                                                          \
    void x64c_##NAME##_store(void *p, VT v)                                    \
    {                                                                          \
        memcpy(p, &v, sizeof v);                                               \
    }

#define X64C_VEC_BITCAST(NAME, VT)                                             \
    x64c_u128 x64c_##NAME##_to_u128(VT a)                                      \
    {                                                                          \
        x64c_u128 r;                                                           \
        memcpy(&r, &a, sizeof r);                                              \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_from_u128(x64c_u128 a)                                    \
    {                                                                          \
        VT r;                                                                  \
        memcpy(&r, &a, sizeof r);                                              \
        return r;                                                              \
    }

#define X64C_VEC_MISC(NAME, VT, LT, N, MT)                                     \
    X64C_VEC_SELECT(NAME, VT, N, MT)                                           \
    X64C_VEC_SHUFFLE(NAME, VT, N)                                              \
    X64C_VEC_LANE(NAME, VT, LT, N)                                             \
    X64C_VEC_SPLAT(NAME, VT, LT, N)                                            \
    X64C_VEC_LOAD_STORE(NAME, VT)                                              \
    X64C_VEC_BITCAST(NAME, VT)

/* 8-byte vector bitcasts: <2 x i32>/<2 x float> are one half of an XMM
 * register.  The u64 form is the exact 8 bytes; the u128 form keeps them in
 * the low half and zeroes the high half (like movq clearing the upper lane). */
#define X64C_VEC_BITCAST8(NAME, VT)                                            \
    x64c_u64 x64c_##NAME##_to_u64(VT a)                                        \
    {                                                                          \
        x64c_u64 r;                                                            \
        memcpy(&r, &a, sizeof r);                                              \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_from_u64(x64c_u64 a)                                      \
    {                                                                          \
        VT r;                                                                  \
        memcpy(&r, &a, sizeof r);                                              \
        return r;                                                              \
    }                                                                          \
    x64c_u128 x64c_##NAME##_to_u128(VT a)                                      \
    {                                                                          \
        x64c_u128 r;                                                           \
        r.lo = x64c_##NAME##_to_u64(a);                                        \
        r.hi = 0;                                                              \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_from_u128(x64c_u128 a)                                    \
    {                                                                          \
        return x64c_##NAME##_from_u64(a.lo);                                   \
    }

#define X64C_VEC_MISC8(NAME, VT, LT, N, MT)                                    \
    X64C_VEC_SELECT(NAME, VT, N, MT)                                           \
    X64C_VEC_SHUFFLE(NAME, VT, N)                                              \
    X64C_VEC_LANE(NAME, VT, LT, N)                                             \
    X64C_VEC_SPLAT(NAME, VT, LT, N)                                            \
    X64C_VEC_LOAD_STORE(NAME, VT)                                              \
    X64C_VEC_BITCAST8(NAME, VT)

/* ---- integer vectors --------------------------------------------------- */

#define X64C_VEC_INT_ARITH(NAME, VT, LT, N, MC)                                \
    VT x64c_##NAME##_add(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)(a.lane[i] + b.lane[i]);                           \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_sub(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)(a.lane[i] - b.lane[i]);                           \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_mul(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)((MC)a.lane[i] * (MC)b.lane[i]);                   \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_and(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)(a.lane[i] & b.lane[i]);                           \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_or(VT a, VT b)                                            \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)(a.lane[i] | b.lane[i]);                           \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_xor(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)(a.lane[i] ^ b.lane[i]);                           \
        return r;                                                              \
    }

#define X64C_VEC_INT_CMP(NAME, VT, ST, N, MT)                                  \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, eq, a.lane[i] == b.lane[i])               \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, ne, a.lane[i] != b.lane[i])               \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, slt, (ST)a.lane[i] < (ST)b.lane[i])       \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, ult, a.lane[i] < b.lane[i])               \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, sgt, (ST)a.lane[i] > (ST)b.lane[i])       \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, ugt, a.lane[i] > b.lane[i])               \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, sle, (ST)a.lane[i] <= (ST)b.lane[i])      \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, ule, a.lane[i] <= b.lane[i])              \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, sge, (ST)a.lane[i] >= (ST)b.lane[i])      \
    X64C_VEC_CMP_FN(NAME, VT, N, MT, uge, a.lane[i] >= b.lane[i])

#define X64C_VEC_INT_SHIFT(NAME, VT, LT, N, SHW)                               \
    VT x64c_##NAME##_shl(VT a, x64c_u32 n)                                     \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (n >= (x64c_u32)(SHW))                                 \
                            ? (LT)0                                            \
                            : (LT)((x64c_u64)a.lane[i] << n);                   \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_lshr(VT a, x64c_u32 n)                                    \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (n >= (x64c_u32)(SHW))                                 \
                            ? (LT)0                                            \
                            : (LT)((x64c_u64)a.lane[i] >> n);                   \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_ashr(VT a, x64c_u32 n)                                    \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = (LT)x64c__ashr64((x64c_u64)a.lane[i], n, SHW);         \
        return r;                                                              \
    }

#define X64C_VEC_INT_ALL(NAME, VT, LT, ST, N, MT, SHW, MC)                     \
    X64C_VEC_INT_ARITH(NAME, VT, LT, N, MC)                                    \
    X64C_VEC_INT_CMP(NAME, VT, ST, N, MT)                                      \
    X64C_VEC_INT_SHIFT(NAME, VT, LT, N, SHW)                                   \
    X64C_VEC_MISC(NAME, VT, LT, N, MT)

#define X64C_VEC_INT_ALL8(NAME, VT, LT, ST, N, MT, SHW, MC)                    \
    X64C_VEC_INT_ARITH(NAME, VT, LT, N, MC)                                    \
    X64C_VEC_INT_CMP(NAME, VT, ST, N, MT)                                      \
    X64C_VEC_INT_SHIFT(NAME, VT, LT, N, SHW)                                   \
    X64C_VEC_MISC8(NAME, VT, LT, N, MT)

X64C_VEC_INT_ALL8(v2i32, x64c_v2i32, x64c_u32, int32_t, 2, x64c_mask8, 32,
                  x64c_u64)
X64C_VEC_INT_ALL(v4i32, x64c_v4i32, x64c_u32, int32_t, 4, x64c_mask8, 32,
                 x64c_u64)
X64C_VEC_INT_ALL(v2i64, x64c_v2i64, x64c_u64, int64_t, 2, x64c_mask8, 64,
                 x64c_u64)
X64C_VEC_INT_ALL(v16i8, x64c_v16i8, x64c_u8, int8_t, 16, x64c_mask16, 8,
                 x64c_u32)
X64C_VEC_INT_ALL(v8i16, x64c_v8i16, x64c_u16, int16_t, 8, x64c_mask8, 16,
                 x64c_u32)

/* ---- floating point vectors -------------------------------------------- */

#define X64C_VEC_FLT_ARITH(NAME, VT, N)                                        \
    VT x64c_##NAME##_add(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = a.lane[i] + b.lane[i];                                 \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_sub(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = a.lane[i] - b.lane[i];                                 \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_mul(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = a.lane[i] * b.lane[i];                                 \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_div(VT a, VT b)                                           \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = a.lane[i] / b.lane[i];                                 \
        return r;                                                              \
    }                                                                          \
    VT x64c_##NAME##_sqrt(VT a)                                               \
    {                                                                          \
        VT r;                                                                  \
        int i;                                                                 \
        for (i = 0; i < (N); i++)                                              \
            r.lane[i] = x64c_sqrt_##NAME##_lane(a.lane[i]);                    \
        return r;                                                              \
    }

#define X64C_VEC_FLT_CMP(NAME, VT, N, MT)                                      \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, oeq)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ogt)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, olt)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, oge)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ole)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, one)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ord)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ueq)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ugt)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ult)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, uge)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, ule)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, une)                                     \
    X64C_VEC_FCMP_FN(NAME, VT, N, MT, uno)

/* llvm.sqrt lane helper: the vector routines call the scalar one so there is
 * a single sqrt semantic (and a single libm dependency). */
static float x64c_sqrt_v2f32_lane(float v) { return x64c_sqrt_f32(v); }
static float x64c_sqrt_v4f32_lane(float v) { return x64c_sqrt_f32(v); }
static double x64c_sqrt_v2f64_lane(double v) { return x64c_sqrt_f64(v); }

#define X64C_VEC_FLT_ALL(NAME, VT, LT, N, MT)                                  \
    X64C_VEC_FLT_ARITH(NAME, VT, N)                                            \
    X64C_VEC_FLT_CMP(NAME, VT, N, MT)                                          \
    X64C_VEC_MISC(NAME, VT, LT, N, MT)

#define X64C_VEC_FLT_ALL8(NAME, VT, LT, N, MT)                                 \
    X64C_VEC_FLT_ARITH(NAME, VT, N)                                            \
    X64C_VEC_FLT_CMP(NAME, VT, N, MT)                                          \
    X64C_VEC_MISC8(NAME, VT, LT, N, MT)

X64C_VEC_FLT_ALL8(v2f32, x64c_v2f32, float, 2, x64c_mask8)
X64C_VEC_FLT_ALL(v4f32, x64c_v4f32, float, 4, x64c_mask8)
X64C_VEC_FLT_ALL(v2f64, x64c_v2f64, double, 2, x64c_mask8)

/* ---- vector int <-> fp conversions ------------------------------------- */

/* fptrunc double -> float.  LLVM makes an out-of-range fptrunc poison and
 * plain C makes it UB, so the range is checked first and the overflow cases
 * return the hardware result (+-inf).  The threshold is (2 - 2^-24) * 2^127,
 * the midpoint between FLT_MAX and 2^128 where round-to-even overflows. */
static float x64c__fptrunc_f32(double v)
{
    float inf;
    x64c_u32 inf_bits = 0x7f800000u;

    if (v != v)
        return (float)v; /* NaN stays NaN (payload may be canonicalised) */
    if (v >= 0x1.ffffffp127)
        memcpy(&inf, &inf_bits, sizeof inf);
    else if (v <= -0x1.ffffffp127) {
        inf_bits |= 0x80000000u;
        memcpy(&inf, &inf_bits, sizeof inf);
    } else
        return (float)v;
    return inf;
}

x64c_v2f64 x64c_v2i32_sitofp_v2f64(x64c_v2i32 a)
{
    x64c_v2f64 r;
    int i;

    for (i = 0; i < 2; i++)
        r.lane[i] = (double)(int32_t)a.lane[i]; /* cvtdq2pd: signed */
    return r;
}

x64c_v2i32 x64c_v2i32_fptosi_v2f64(x64c_v2f64 a)
{
    x64c_v2i32 r;
    int i;

    for (i = 0; i < 2; i++)
        r.lane[i] = x64c_fptosi_i32(a.lane[i]); /* cvttpd2dq */
    return r;
}

x64c_v4f32 x64c_v4i32_sitofp_v4f32(x64c_v4i32 a)
{
    x64c_v4f32 r;
    int i;

    for (i = 0; i < 4; i++)
        r.lane[i] = (float)(int32_t)a.lane[i]; /* cvtdq2ps: signed */
    return r;
}

x64c_v4i32 x64c_v4i32_fptosi_v4f32(x64c_v4f32 a)
{
    x64c_v4i32 r;
    int i;

    for (i = 0; i < 4; i++)
        r.lane[i] = x64c_fptosi_i32((double)a.lane[i]); /* cvttps2dq */
    return r;
}

x64c_v2f32 x64c_v2f32_fptrunc_v2f64(x64c_v2f64 a)
{
    x64c_v2f32 r;
    int i;

    for (i = 0; i < 2; i++)
        r.lane[i] = x64c__fptrunc_f32(a.lane[i]); /* cvtpd2ps */
    return r;
}

x64c_v2f64 x64c_v2f64_fpext_v2f32(x64c_v2f32 a)
{
    x64c_v2f64 r;
    int i;

    for (i = 0; i < 2; i++)
        r.lane[i] = (double)a.lane[i]; /* cvtps2pd: exact */
    return r;
}

/* ---- atomics ----------------------------------------------------------- */

#if X64C_HAS_ATOMICS

#define X64C_A_ORDER 5 /* __ATOMIC_SEQ_CST; spelled out to avoid <stdatomic.h> */

#define X64C_A_XCHG(SFX, T)                                                    \
    T x64c_a_xchg_##SFX(void *p, T v)                                          \
    {                                                                          \
        return __atomic_exchange_n((T *)p, v, X64C_A_ORDER);                   \
    }

/* NAME is the operation word (add, sub, ...); the fallback branch also needs
 * the operator token OP, so both branches take the same parameter list. */
#define X64C_A_FOP(SFX, T, NAME, OP)                                           \
    T x64c_a_##NAME##_##SFX(void *p, T v)                                      \
    {                                                                          \
        return __atomic_fetch_##NAME((T *)p, v, X64C_A_ORDER);                 \
    }

#define X64C_A_CMPXCHG(SFX, T)                                                 \
    x64c_pair x64c_cmpxchg_##SFX(void *p, T cmp, T new_value)                  \
    {                                                                          \
        x64c_pair r;                                                           \
        T expected = cmp;                                                      \
                                                                               \
        r.v1 = (x64c_u64)__atomic_compare_exchange_n(                          \
            (T *)p, &expected, new_value, 0, X64C_A_ORDER, X64C_A_ORDER);      \
        r.v0 = (x64c_u64)expected;                                             \
        return r;                                                              \
    }

#else /* NOT ATOMIC - 此路径不是真原子 (this path is not atomic): a plain
       * volatile read-modify-write, correct only for a single-threaded guest.
       * The header states the same thing and exposes X64C_HAS_ATOMICS so a
       * caller can tell the two paths apart. */

#define X64C_A_XCHG(SFX, T)                                                    \
    T x64c_a_xchg_##SFX(void *p, T v)                                          \
    {                                                                          \
        volatile T *q = (volatile T *)p;                                       \
        T old = *q;                                                            \
                                                                               \
        *q = v;                                                                \
        return old;                                                            \
    }

#define X64C_A_FOP(SFX, T, NAME, OP)                                           \
    T x64c_a_##NAME##_##SFX(void *p, T v)                                      \
    {                                                                          \
        volatile T *q = (volatile T *)p;                                       \
        T old = *q;                                                            \
                                                                               \
        *q = (T)(old OP v);                                                    \
        return old;                                                            \
    }

#define X64C_A_CMPXCHG(SFX, T)                                                 \
    x64c_pair x64c_cmpxchg_##SFX(void *p, T cmp, T new_value)                  \
    {                                                                          \
        volatile T *q = (volatile T *)p;                                       \
        x64c_pair r;                                                           \
        T old = *q;                                                            \
                                                                               \
        r.v0 = (x64c_u64)old;                                                  \
        r.v1 = (old == cmp) ? 1u : 0u;                                         \
        if (old == cmp)                                                        \
            *q = new_value;                                                    \
        return r;                                                              \
    }

#endif /* X64C_HAS_ATOMICS */

#define X64C_A_ALL(SFX, T)                                                     \
    X64C_A_XCHG(SFX, T)                                                        \
    X64C_A_FOP(SFX, T, add, +)                                                 \
    X64C_A_FOP(SFX, T, sub, -)                                                 \
    X64C_A_FOP(SFX, T, and, &)                                                 \
    X64C_A_FOP(SFX, T, or, |)                                                  \
    X64C_A_FOP(SFX, T, xor, ^)                                                 \
    X64C_A_CMPXCHG(SFX, T)

X64C_A_ALL(u8, x64c_u8)
X64C_A_ALL(u16, x64c_u16)
X64C_A_ALL(u32, x64c_u32)
X64C_A_ALL(u64, x64c_u64)

void x64c_fence_seq_cst(void)
{
#if X64C_HAS_ATOMICS
    __atomic_thread_fence(X64C_A_ORDER);
#elif defined(__GNUC__)
    __asm__ __volatile__("" ::: "memory"); /* compiler barrier only */
#endif
}
