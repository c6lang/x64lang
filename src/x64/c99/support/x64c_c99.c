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

#if defined(X64C_C6OS)
/* The c6os target (docs/c99-design.md 6.7): no host libc.  x64c_c6os.h declares
 * the fixed-width types and the runtime's memcpy/memset; both here and in the
 * generated C this replaces <stdint.h>/<string.h> by exactly what is named. */
#include "x64c_c6os.h"
#else
#include <stdint.h>
#include <string.h>
#endif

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

/* Can this compiler put a function attribute on one definition? */
#if defined(__clang__)
#  if __has_attribute(target)
#    define X64C_HAS_TARGET_ATTR 1
#  else
#    define X64C_HAS_TARGET_ATTR 0
#  endif
#elif defined(__GNUC__) && (__GNUC__ >= 5)
#  define X64C_HAS_TARGET_ATTR 1
#else
#  define X64C_HAS_TARGET_ATTR 0
#endif

/* `target("popcnt")` on the popcount helpers (sub-077).
 *
 * Without it the builtin path is not a fast path at all on a baseline x86-64
 * target: GCC expands __builtin_popcountll to a call to the libgcc routine
 * __popcountdi2 (measured on the shipped idle guest: 3.6% of all cycles sat
 * inside __popcountdi2, another 0.9% in x64c_ctpop_u8's call sequence), i.e.
 * the translator's own output pays a function call plus libgcc's bit-twiddling
 * for every guest popcnt.  The attribute is per-definition, so the rest of the
 * translation unit keeps whatever -m flags the tree Makefile passed: the tree
 * is compiled with plain `-std=c99 -O2` on any host, and this file must keep
 * building on a pre-Nehalem x86-64 (POPCNT is SSE4.2-era) and on non-x86 hosts,
 * whose compiler ignores the attribute entirely.
 *
 * ctlz/cttz need no attribute: GCC/Clang already expand __builtin_clzll/
 * __builtin_ctzll to bsr/tzcnt inline, and the helpers keep their explicit
 * `v == 0` branch, so ctlz(0)/cttz(0) still return the operand width.
 *
 * X64C_NO_BUILTIN, the c6os target and every non-x86 host take the portable
 * branch below unchanged (X64C_USE_BUILTIN_BITS == 0 / no target attribute). */
#if X64C_USE_BUILTIN_BITS && X64C_HAS_TARGET_ATTR \
        && (defined(__x86_64__) || defined(__i386__))
#  define X64C_BITS_TARGET __attribute__((target("popcnt")))
#else
#  define X64C_BITS_TARGET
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

/* The popcount helpers carry X64C_BITS_TARGET (see the definition above): with
 * a builtin compiler that is `target("popcnt")`, so the builtin path really is
 * one instruction instead of a libgcc call. Where the builtin is unavailable
 * the attribute is empty and the portable helper runs instead. */
X64C_BITS_TARGET x64c_u8 x64c_ctpop_u8(x64c_u8 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u8)__builtin_popcount((unsigned)v);
#else
    return (x64c_u8)x64c__pop64((x64c_u64)v);
#endif
}

X64C_BITS_TARGET x64c_u16 x64c_ctpop_u16(x64c_u16 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u16)__builtin_popcount((unsigned)v);
#else
    return (x64c_u16)x64c__pop64((x64c_u64)v);
#endif
}

X64C_BITS_TARGET x64c_u32 x64c_ctpop_u32(x64c_u32 v)
{
#if X64C_USE_BUILTIN_BITS
    return (x64c_u32)__builtin_popcount(v);
#else
    return (x64c_u32)x64c__pop64((x64c_u64)v);
#endif
}

X64C_BITS_TARGET x64c_u64 x64c_ctpop_u64(x64c_u64 v)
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

#if defined(X64C_C6OS)
/* No libm on the c6os target, and c6c has no sqrt builtin, so both roots are
 * computed here with Newton-Raphson.  A positive double is its own seed: the
 * first iterations halve the exponent (quadratic convergence starts when the
 * guess is within a factor of two), and 64 rounds leave the result within one
 * ulp of the true root.  The f32 form evaluates in double and converts once,
 * which gives the correctly-rounded float for every input; the f64 form is
 * accurate to 1 ulp but not guaranteed bit-identical to x86 sqrtsd at the
 * last bit (docs/c99-design.md 6.7 records this limitation).  Nothing here
 * runs unless the guest executes an SSE sqrt. */
static double x64c__sqrt_newton(double v)
{
    double x;
    unsigned i;

    if (!(v > 0.0))
        return v;              /* 0, -0, NaN and negatives: hardware shape */
    x = v > 1.0 ? v : 1.0;
    for (i = 0; i < 64; i++)
        x = 0.5 * (x + v / x);
    return x;
}

float x64c_sqrt_f32(float v)
{
    return (float)x64c__sqrt_newton((double)v);
}

double x64c_sqrt_f64(double v)
{
    return x64c__sqrt_newton(v);
}
#else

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
#endif /* X64C_C6OS */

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

/* ---- 17. the product's process entry (header section 17) ---------------- */

#if X64C_PROCESS /* header section 17: off for support-only builds */

/* The lifted module supplies the same three symbols the runtime declares:
 * the guest address -> host pointer translation and the stack window. */
extern unsigned char *x64_addr(unsigned long long addr, unsigned long long width);
extern unsigned long long x64_stack_base;
extern unsigned long long x64_stack_size;

/* The runtime's own initial-stack builder (docs/m3-design.md 2.3), renamed by
 * scripts/c99.sh (-Dx64_init_stack=x64c_runtime_init_stack) so that this file
 * can call it and then add the two things it cannot express.  The runtime
 * builds the hermetic reference process image on purpose -- argv[0] is the
 * literal "x64lang" (docs/m3-design.md 2.7) and the environment is empty,
 * because `x64lang --core` has to be reproducible -- while a product is a real
 * process, so it gets the real program path and the real environment. */
extern unsigned long long x64c_runtime_init_stack(void);

/* The Linux initial stack exactly as the kernel leaves it at the ELF entry:
 *
 *   [argc][argv[0] .. argv[argc-1]][NULL][env[0] .. env[envc-1]][NULL][auxv]
 *
 * Every word is a host pointer into the block the kernel built for this
 * process, so it stays valid for the whole process lifetime; only the first
 * instruction can see it, which is why the entry shim captures it. */
static const x64c_u64 *x64c__initial_sp;

/* A malformed block must not walk off the stack.  The kernel's own layout is
 * far below this, and the runtime's real (much smaller) budget is diagnosed
 * there instead of being truncated here. */
#define X64C__PROC_SCAN_MAX 65536u

/* The width of one initial-stack word and of every pointer in it. */
#define X64C__PROC_WORD 8u

/* The auxv is ten tag/value pairs plus the AT_NULL pair (docs/m3-design.md
 * 2.3), i.e. X64C__PROC_ATAUXV words; AT_EXECFN (31) is the one entry that
 * names argv[0]. */
#define X64C__PROC_ATEXECFN 31u
#define X64C__PROC_ATAUXV (2u * 11u)

/* The runtime's argv budget (X64_ARGV_MAX in wasm/x64_runtime.c), which it
 * enforces before building the block; the patch below buffers the argv pointers
 * it reads, so it has to own the same bound. */
#define X64C__PROC_ARGV_MAX 256u

void x64c_capture_stack(void *sp)
{
    x64c__initial_sp = (const x64c_u64 *)sp;
}

static x64c_u64 x64c__proc_strlen(const char *s)
{
    x64c_u64 n = 0;

    while (s[n] != '\0')
        n++;
    return n;
}

/* env[0] follows argc, the argv pointers and argv's NULL terminator. */
static const char *x64c__proc_env(x64c_u64 index)
{
    x64c_u64 argc = x64c__initial_sp[0];

    return (const char *)x64c__initial_sp[1 + argc + 1 + index];
}

static x64c_u64 x64c__proc_envc(void)
{
    x64c_u64 envc = 0;

    while (envc < (x64c_u64)X64C__PROC_SCAN_MAX && x64c__proc_env(envc) != 0)
        envc++;
    return envc;
}

/* Guest memory access for the patch below.  Every access goes through
 * x64_addr(), so an address outside the mapped windows is a diagnosed trap and
 * never a wild write.  The words are stored little-endian, like the guest. */
static x64c_u64 x64c__proc_get(x64c_u64 addr)
{
    const unsigned char *p =
        (const unsigned char *)x64_addr((unsigned long long)addr,
                                       (unsigned long long)X64C__PROC_WORD);
    x64c_u64 v = 0;
    unsigned i;

    for (i = 0; i < X64C__PROC_WORD; i++)
        v |= (x64c_u64)p[i] << (8u * i);
    return v;
}

static void x64c__proc_put(x64c_u64 addr, x64c_u64 v)
{
    unsigned char *p =
        (unsigned char *)x64_addr((unsigned long long)addr,
                                  (unsigned long long)X64C__PROC_WORD);
    unsigned i;

    for (i = 0; i < X64C__PROC_WORD; i++)
        p[i] = (unsigned char)((v >> (8u * i)) & 0xffu);
}

/* Copy a host string into the guest, NUL included. */
static void x64c__proc_putstr(x64c_u64 addr, const char *s, x64c_u64 len)
{
    unsigned char *p = (unsigned char *)x64_addr((unsigned long long)addr,
                                                 (unsigned long long)(len + 1));
    x64c_u64 i;

    for (i = 0; i < len; i++)
        p[i] = (unsigned char)s[i];
    p[len] = 0;
}

/* Rebuild the runtime's initial stack with the real program path and the real
 * environment.  The runtime produced (docs/m3-design.md 2.3, envc = 0):
 *
 *   rsp + 0                  argc
 *   rsp + 8                  argv[0 .. argc-1]
 *   rsp + 8 + 8*argc         NULL
 *   rsp + 16 + 8*argc        NULL          <- the envp terminator
 *   rsp + 24 + 8*argc        auxv, 11 pairs, ending exactly at rsp + block
 *   rsp + block .. stack top the strings, argv[0] lowest
 *
 * This function lays that block out lower down the stack with the environment
 * inserted between the two NULLs, and repoints argv[0] (and AT_EXECFN) at the
 * real program path.  The argv strings themselves are not moved, so every
 * pointer in them keeps its value and only the block is rewritten.  It returns
 * the new %rsp, or the runtime's own when there is nothing to add. */
static x64c_u64 x64c__proc_with_env(x64c_u64 rsp)
{
    x64c_u64 old_argv[X64C__PROC_ARGV_MAX];
    x64c_u64 old_auxv[X64C__PROC_ATAUXV];
    x64c_u64 argc = x64c__proc_get(rsp);
    const char *argv0 = (const char *)x64c__initial_sp[1];
    x64c_u64 envc = x64c__proc_envc();
    x64c_u64 argv0_len;
    x64c_u64 strings;      /* new string bytes, the real argv[0] included */
    x64c_u64 old_sp;       /* bottom of the runtime's argv strings */
    x64c_u64 block;        /* new pointer block */
    x64c_u64 cur;
    x64c_u64 new_rsp;
    x64c_u64 old_auxv_addr;
    x64c_u64 new_auxv_addr;
    x64c_u64 i;

    /* The runtime already refused argc > X64_ARGV_MAX before it built anything
     * (docs/m3-design.md 2.3); this is only the defensive side of that budget,
     * and it leaves the reference stack in place rather than guessing. */
    if (argc == 0 || argc > (x64c_u64)X64C__PROC_ARGV_MAX)
        return rsp;
    /* Read the whole runtime block before writing a single byte: the new block
     * is laid out lower down the stack and therefore overlaps the old one, so
     * no write may happen while a value is still unread. */
    i = 0;
    while (i < argc) {
        old_argv[i] = x64c__proc_get(rsp + X64C__PROC_WORD
                                     + X64C__PROC_WORD * i);
        i++;
    }
    old_auxv_addr = rsp + 24 + X64C__PROC_WORD * argc;
    i = 0;
    while (i < (x64c_u64)X64C__PROC_ATAUXV) {
        old_auxv[i] = x64c__proc_get(old_auxv_addr + X64C__PROC_WORD * i);
        i++;
    }
    argv0_len = x64c__proc_strlen(argv0) + 1;
    strings = argv0_len;
    i = 0;
    while (i < envc) {
        strings += x64c__proc_strlen(x64c__proc_env(i)) + 1;
        i++;
    }
    /* [argc][argv..][NULL][env..][NULL][auxv]: three words around the two
     * pointer arrays plus the whole auxv, in words of X64C__PROC_WORD. */
    block = (argc + envc + 3 + X64C__PROC_ATAUXV) * X64C__PROC_WORD;
    /* The runtime pushes argv[0] last and therefore lowest. */
    old_sp = old_argv[0];
    if (old_sp < x64_stack_base + 4096 + strings + block)
        return rsp;        /* would not fit in the stack window */
    cur = old_sp - strings;
    new_rsp = (cur - block) & ~(x64c_u64)15;

    x64c__proc_put(new_rsp, argc);
    /* argv[0] is the real program path, which sits at the bottom of the new
     * string area; argv[1..] keep the pointers the runtime computed. */
    x64c__proc_put(new_rsp + X64C__PROC_WORD, cur);
    i = 1;
    while (i < argc) {
        x64c__proc_put(new_rsp + X64C__PROC_WORD + X64C__PROC_WORD * i,
                       old_argv[i]);
        i++;
    }
    x64c__proc_put(new_rsp + X64C__PROC_WORD + X64C__PROC_WORD * argc, 0);

    new_auxv_addr = new_rsp + 24 + X64C__PROC_WORD * argc
                    + X64C__PROC_WORD * envc;
    i = 0;
    while (i < (x64c_u64)X64C__PROC_ATAUXV) {
        x64c__proc_put(new_auxv_addr + X64C__PROC_WORD * i, old_auxv[i]);
        i++;
    }
    /* AT_EXECFN is the auxv entry that names argv[0]: it follows it. */
    i = 0;
    while (i < (x64c_u64)X64C__PROC_ATAUXV) {
        if (old_auxv[i] == (x64c_u64)X64C__PROC_ATEXECFN)
            x64c__proc_put(new_auxv_addr + X64C__PROC_WORD * (i + 1), cur);
        i += 2;
    }

    /* Strings: the real argv[0] at the bottom, then env[0 .. envc-1].  They end
     * exactly where the runtime's argv strings begin, so nothing above moves and
     * no pointer into them changes. */
    x64c__proc_putstr(cur, argv0, argv0_len - 1);
    cur += argv0_len;
    i = 0;
    while (i < envc) {
        const char *e = x64c__proc_env(i);
        x64c_u64 len = x64c__proc_strlen(e);

        x64c__proc_putstr(cur, e, len);
        x64c__proc_put(new_rsp + 16 + X64C__PROC_WORD * argc
                       + X64C__PROC_WORD * i, cur);
        cur += len + 1;
        i++;
    }
    x64c__proc_put(new_rsp + 16 + X64C__PROC_WORD * argc
                   + X64C__PROC_WORD * envc, 0);
    return new_rsp;
}

/* The lifted @_start calls this by name before x64_init_program(); both the
 * runtime and this file are linked into the same product, and this definition
 * is what the generated module binds to (the runtime's copy carries the
 * x64c_runtime_init_stack name). */
unsigned long long x64_init_stack(void)
{
    unsigned long long rsp = x64c_runtime_init_stack();

    if (x64c__initial_sp == 0)
        return rsp;        /* no capture: the runtime's reference image */
    return x64c__proc_with_env((x64c_u64)rsp);
}

#if defined(__GNUC__) && defined(__x86_64__)
/* The runtime's capture of the same pointer (it is inside the runtime's own
 * x86-64 block, so it exists exactly where this shim does); ours records the
 * environment, the runtime's makes its argc and argv the real ones. */
extern void x64_native_capture_stack(void *sp);

/* The lifted @_start (docs/c99-design.md 5): the generated module defines it
 * with exactly this signature, and this shim calls it by name. */
extern uint64_t _start(void);

/* The kernel enters with %rsp 16-byte aligned and pointing at argc, while the
 * C ABI wants 8 mod 16 at a function boundary: the shim must not "correct"
 * %rsp -- the three `call`s below put it right for their callees, and each one
 * returns with %rsp unchanged.  A return from @_start becomes exit_group (the
 * guest's own exit path), and ud2 guards the syscall that cannot return.  This
 * is the only place the real process image is reachable (header section 17). */
__attribute__((naked, noreturn)) void x64c_native_entry(void)
{
    __asm__ volatile ("mov %rsp, %rdi\n\t"
                      "call x64c_capture_stack\n\t"
                      "mov %rsp, %rdi\n\t"
                      "call x64_native_capture_stack\n\t"
                      "call _start\n\t"
                      "mov %eax, %edi\n\t"
                      "mov $231, %eax\n\t"
                      "syscall\n\t"
                      "ud2\n\t");
}
#else
/* Not an x86-64 GNU host: there is no initial stack to capture in this shape.
 * The product still links and runs; the guest sees the documented reference
 * process image (header section 17). */
__attribute__((noreturn)) void x64c_native_entry(void)
{
    void _exit(int);

    _exit((int)_start());
}
#endif

#endif /* X64C_PROCESS */
