/* SPDX-License-Identifier: MIT */
/* src/x64/c99/support/x64c_c99.h — C99 support layer for --backend=c99 output.
 *
 * The C99 emitter (src/x64/c99/emit*.c6) turns lifted LLVM IR into C99 source.
 * A few IR constructs have no C99 spelling: i128, the SSE vector types, the
 * bit-count builtins, the x86 float->int conversions and the atomics.  This
 * header is the whole contract for them: the generated file only calls the
 * symbols declared below, so every name, parameter and return type here is
 * frozen (docs/c99-design.md §4, §6).
 *
 * Compile requirements: C99, no libm on x86 (see X64C_HAS_SQRT_INSN), no
 * platform headers.  A GNU extension appears only behind `#if defined(__GNUC__)`
 * and is always switchable off from the command line:
 *
 *   X64C_NO_INT128=1    force the portable {lo,hi} i128 engine
 *   X64C_HAS_INT128=0/1 default 1 when __SIZEOF_INT128__ is visible
 *   X64C_NO_ATOMICS=1   force the volatile read-modify-write fallback
 *   X64C_HAS_ATOMICS=0/1 default 1 for gcc/clang (__atomic_* builtins)
 *   X64C_NO_ASM=1       force the libm sqrt fallback (needs -lm)
 *   X64C_HAS_SQRT_INSN=0/1 default 1 on x86 with gcc/clang (sqrtsd/sqrtss)
 *   X64C_NO_BUILTIN=1   force the portable bit loops (__builtin_{ct,cl,ctz} off);
 *                       test-only: no shipped configuration sets it
 *   X64C_C6OS=1         the c6os target (--c99-target=c6os): freestanding, no
 *                       libc/libm/__int128/atomics.  x64c_c6os.h is the target
 *                       header the generated C includes in that mode; it pulls
 *                       this file in after declaring the fixed-width types and
 *                       the two runtime memory calls (docs/c99-design.md 6.7)
 *
 * Semantics decisions that the tests pin down (docs/c99-design.md §4.2):
 *   - Division by zero: unreachable by construction (the lifter emits an
 *     explicit compare + __x64_trap before every udiv/sdiv); the support
 *     layer defines all four of udiv/urem/sdiv/srem as returning 0 --
 *     "unreachable by construction; defined as 0 so a bug cannot turn into
 *     SIGFPE" (#DE), and defined on both engines.
 *   - INT128_MIN / -1 wraps to INT128_MIN and INT128_MIN % -1 is 0, i.e. the
 *     two's-complement result; x86 would fault with #DE before producing one.
 *     Both are special-cased before the host division, so no engine ever
 *     executes `INT128_MIN / -1` (UB in C, #DE on x86).
 *   - Shift counts >= the lane/word width give 0 (shl/lshr) or a full sign
 *     fill (ashr) instead of undefined behaviour.
 *   - ctlz(0) / cttz(0) return the operand width, per LLVM's definition.
 *   - fptosi/fptoui out-of-range and NaN return the x86 "integer indefinite"
 *     value: INT_MIN for the signed forms, all-ones for the unsigned forms.
 *   - x64c_u128_from_f64 (signed) returns INT128_MIN for NaN and for anything
 *     outside [-2^127, 2^127), i.e. cvttsd2si's truncating semantics widened.
 *   - Vector int<->fp conversions follow the x86 instructions: cvtdq2pd /
 *     cvtdq2ps are signed and exact where representable, cvttpd2dq / cvttps2dq
 *     truncate toward zero and give INT32_MIN (0x80000000) for NaN and for any
 *     out-of-range or +-inf lane; fptrunc rounds to nearest even and fpext is
 *     exact.
 */

#ifndef X64C_C99_H
#define X64C_C99_H

/* Additions since the first cut (<2 x i32>, <2 x float>, the six vector
 * int<->fp conversions) are purely additive: every existing signature is
 * unchanged, so the value stays 1 and old generated code keeps compiling. */
#define X64C_C99_ABI 1

/* ---- 1. types ---------------------------------------------------------- */

typedef unsigned char      x64c_u8;
typedef unsigned short     x64c_u16;
typedef unsigned int       x64c_u32;
typedef unsigned long long x64c_u64;

/* i128 carrier.  Always this struct, in both engines: the emitter bitcasts
 * i128 with {lo, hi} and the layout must not depend on the host compiler. */
typedef struct { x64c_u64 lo, hi; } x64c_u128;

/* cmpxchg result: v0 = old value, v1 = 1 on success, 0 otherwise. */
typedef struct { x64c_u64 v0, v1; } x64c_pair;

/* SSE vectors.  The lane arrays are the in-memory little-endian layout, so
 * x64c_vN_load/store are plain memcpy and bitcasts are lane reinterprets.
 *
 * <2 x i32> and <2 x float> are 8-byte IR values (one half of an XMM
 * register); their structs are 8 bytes to keep load/store and bitcast honest.
 * The u128 transfer therefore puts them in the low half and zeroes the high
 * half, exactly like a movq/movd that clears the upper lane. */
typedef struct { x64c_u32 lane[4]; } x64c_v4i32;
typedef struct { x64c_u32 lane[2]; } x64c_v2i32;
typedef struct { x64c_u64 lane[2]; } x64c_v2i64;
typedef struct { x64c_u8  lane[16]; } x64c_v16i8;
typedef struct { x64c_u16 lane[8]; } x64c_v8i16;
typedef struct { float  lane[4]; } x64c_v4f32;
typedef struct { float  lane[2]; } x64c_v2f32;
typedef struct { double lane[2]; } x64c_v2f64;

/* <N x i1> is a bit mask: lane 0 is bit 0. */
typedef x64c_u8  x64c_mask8;
typedef x64c_u16 x64c_mask16;

/* ---- 2. engine selection -----------------------------------------------
 *
 * X64C_C6OS is the c6os target (--c99-target=c6os): the tree is compiled by
 * `c6c --target=wasm32 -nostdlib`, so there is no libc, no libm, no __int128
 * and no runtime library (docs/c99-design.md 6.7).  The three engines below
 * default to their portable arms there; each is still overridable from the
 * command line, and the .c branches on the same macro for sqrt(). */
#if defined(X64C_C6OS)
#  if !defined(X64C_NO_INT128)
#    define X64C_NO_INT128 1
#  endif
#  if !defined(X64C_NO_ATOMICS)
#    define X64C_NO_ATOMICS 1
#  endif
#endif

#if !defined(X64C_HAS_INT128)
#  if defined(__GNUC__) && defined(__SIZEOF_INT128__) && !defined(X64C_NO_INT128)
#    define X64C_HAS_INT128 1
#  else
#    define X64C_HAS_INT128 0
#  endif
#endif

#if !defined(X64C_HAS_ATOMICS)
#  if defined(__GNUC__) && (__GNUC__ >= 4 || defined(__clang__)) \
      && !defined(X64C_NO_ATOMICS)
#    define X64C_HAS_ATOMICS 1
#  else
#    define X64C_HAS_ATOMICS 0
#  endif
#endif

#if !defined(X64C_HAS_SQRT_INSN)
#  if defined(__GNUC__) && (defined(__x86_64__) || defined(__i386__)) \
      && !defined(X64C_NO_ASM)
#    define X64C_HAS_SQRT_INSN 1
#  else
#    define X64C_HAS_SQRT_INSN 0
#  endif
#endif

/* ---- 3. i128 carrier accessors ----------------------------------------- */

static inline x64c_u128 x64c_u128_make(x64c_u64 lo, x64c_u64 hi)
{
    x64c_u128 r;
    r.lo = lo;
    r.hi = hi;
    return r;
}

static inline x64c_u64 x64c_u128_lo(x64c_u128 a) { return a.lo; }
static inline x64c_u64 x64c_u128_hi(x64c_u128 a) { return a.hi; }
static inline x64c_u128 x64c_u128_zero(void) { return x64c_u128_make(0, 0); }

/* bitcast i128 <-> two i64 (the emitter's only aggregate constant form) */
x64c_u128 x64c_u128_from_u64_pair(x64c_u64 lo, x64c_u64 hi);
x64c_u64  x64c_u128_to_u64_lo(x64c_u128 a);
x64c_u64  x64c_u128_to_u64_hi(x64c_u128 a);

/* arithmetic (two's-complement wrap, exactly 128 bits) */
x64c_u128 x64c_u128_add(x64c_u128 a, x64c_u128 b);
x64c_u128 x64c_u128_sub(x64c_u128 a, x64c_u128 b);
x64c_u128 x64c_u128_mul(x64c_u128 a, x64c_u128 b);

/* division; b == 0 is a precondition violation and yields 0 */
x64c_u128 x64c_u128_udiv(x64c_u128 a, x64c_u128 b);
x64c_u128 x64c_u128_urem(x64c_u128 a, x64c_u128 b);
x64c_u128 x64c_u128_sdiv(x64c_u128 a, x64c_u128 b);
x64c_u128 x64c_u128_srem(x64c_u128 a, x64c_u128 b);

/* shifts; n >= 128 gives 0 (shl/lshr) or a full sign fill (ashr) */
x64c_u128 x64c_u128_shl(x64c_u128 a, x64c_u32 n);
x64c_u128 x64c_u128_lshr(x64c_u128 a, x64c_u32 n);
x64c_u128 x64c_u128_ashr(x64c_u128 a, x64c_u32 n);

/* integer predicates, 1 or 0 */
int x64c_u128_ult(x64c_u128 a, x64c_u128 b);
int x64c_u128_slt(x64c_u128 a, x64c_u128 b);
int x64c_u128_ule(x64c_u128 a, x64c_u128 b);
int x64c_u128_sle(x64c_u128 a, x64c_u128 b);
int x64c_u128_eq(x64c_u128 a, x64c_u128 b);
int x64c_u128_ne(x64c_u128 a, x64c_u128 b);

/* trunc i128 -> iN: the low N bits, returned in the matching unsigned type */
x64c_u8  x64c_u128_trunc8(x64c_u128 a);
x64c_u16 x64c_u128_trunc16(x64c_u128 a);
x64c_u32 x64c_u128_trunc32(x64c_u128 a);
x64c_u64 x64c_u128_trunc64(x64c_u128 a);

/* zext iN -> i128 */
x64c_u128 x64c_u128_zext8(x64c_u8 a);
x64c_u128 x64c_u128_zext16(x64c_u16 a);
x64c_u128 x64c_u128_zext32(x64c_u32 a);
x64c_u128 x64c_u128_zext64(x64c_u64 a);

/* sext iN -> i128 */
x64c_u128 x64c_u128_sext8(x64c_u8 a);
x64c_u128 x64c_u128_sext16(x64c_u16 a);
x64c_u128 x64c_u128_sext32(x64c_u32 a);
x64c_u128 x64c_u128_sext64(x64c_u64 a);

/* i128 <-> double (see the file header for the out-of-range rules) */
double     x64c_u128_to_f64(x64c_u128 a);          /* uitofp i128 -> double */
double     x64c_u128_to_f64_signed(x64c_u128 a);   /* sitofp i128 -> double */
x64c_u128  x64c_u128_from_f64(double v);           /* fptosi double -> i128 */
x64c_u128  x64c_u128_from_f64_unsigned(double v);  /* fptoui double -> i128 */

/* ---- 4. bit builtins --------------------------------------------------- */

x64c_u8  x64c_ctpop_u8(x64c_u8 v);
x64c_u16 x64c_ctpop_u16(x64c_u16 v);
x64c_u32 x64c_ctpop_u32(x64c_u32 v);
x64c_u64 x64c_ctpop_u64(x64c_u64 v);

x64c_u8  x64c_ctlz_u8(x64c_u8 v);      /* v == 0 -> 8 */
x64c_u16 x64c_ctlz_u16(x64c_u16 v);    /* v == 0 -> 16 */
x64c_u32 x64c_ctlz_u32(x64c_u32 v);    /* v == 0 -> 32 */
x64c_u64 x64c_ctlz_u64(x64c_u64 v);    /* v == 0 -> 64 */

x64c_u8  x64c_cttz_u8(x64c_u8 v);      /* v == 0 -> 8 */
x64c_u16 x64c_cttz_u16(x64c_u16 v);    /* v == 0 -> 16 */
x64c_u32 x64c_cttz_u32(x64c_u32 v);    /* v == 0 -> 32 */
x64c_u64 x64c_cttz_u64(x64c_u64 v);    /* v == 0 -> 64 */

x64c_u16 x64c_bswap_u16(x64c_u16 v);
x64c_u32 x64c_bswap_u32(x64c_u32 v);
x64c_u64 x64c_bswap_u64(x64c_u64 v);

/* ---- 5. scalar floating point ------------------------------------------ */

/* llvm.sqrt; no libm on x86 (X64C_HAS_SQRT_INSN), otherwise libm. */
float  x64c_sqrt_f32(float v);
double x64c_sqrt_f64(double v);

/* fptosi double -> iN, returned as the low N bits of the signed result.
 * Out of range and NaN give the width's INT_MIN (x86 integer indefinite). */
x64c_u8  x64c_fptosi_i8(double v);
x64c_u16 x64c_fptosi_i16(double v);
x64c_u32 x64c_fptosi_i32(double v);
x64c_u64 x64c_fptosi_i64(double v);

/* fptoui double -> iN.  Out of range, NaN and negative give all-ones
 * (x86 cvttsd2usi's indefinite), see the header comment. */
x64c_u8  x64c_fptoui_i8(double v);
x64c_u16 x64c_fptoui_i16(double v);
x64c_u32 x64c_fptoui_i32(double v);
x64c_u64 x64c_fptoui_i64(double v);

/* sitofp iN -> double / float (the f32 forms are separate so that a 64-bit
 * source is rounded once, not twice through double). */
double x64c_sitofp_i8(x64c_u8 v);
double x64c_sitofp_i16(x64c_u16 v);
double x64c_sitofp_i32(x64c_u32 v);
double x64c_sitofp_i64(x64c_u64 v);
float  x64c_sitofp_i8_f32(x64c_u8 v);
float  x64c_sitofp_i16_f32(x64c_u16 v);
float  x64c_sitofp_i32_f32(x64c_u32 v);
float  x64c_sitofp_i64_f32(x64c_u64 v);

/* uitofp iN -> double / float */
double x64c_uitofp_i8(x64c_u8 v);
double x64c_uitofp_i16(x64c_u16 v);
double x64c_uitofp_i32(x64c_u32 v);
double x64c_uitofp_i64(x64c_u64 v);
float  x64c_uitofp_i8_f32(x64c_u8 v);
float  x64c_uitofp_i16_f32(x64c_u16 v);
float  x64c_uitofp_i32_f32(x64c_u32 v);
float  x64c_uitofp_i64_f32(x64c_u64 v);

/* fcmp predicates on doubles, 1 or 0.  A float operand may be passed
 * directly: float -> double is exact, so NaN, +-0 and the ordering are
 * preserved bit-for-bit. */
int x64c_fcmp_false(double a, double b);
int x64c_fcmp_true(double a, double b);
int x64c_fcmp_oeq(double a, double b);
int x64c_fcmp_ogt(double a, double b);
int x64c_fcmp_olt(double a, double b);
int x64c_fcmp_oge(double a, double b);
int x64c_fcmp_ole(double a, double b);
int x64c_fcmp_one(double a, double b);
int x64c_fcmp_ord(double a, double b);
int x64c_fcmp_ueq(double a, double b);
int x64c_fcmp_ugt(double a, double b);
int x64c_fcmp_ult(double a, double b);
int x64c_fcmp_uge(double a, double b);
int x64c_fcmp_ule(double a, double b);
int x64c_fcmp_une(double a, double b);
int x64c_fcmp_uno(double a, double b);

/* ---- 6. vectors: shared conventions ------------------------------------ */
/* Every vector family below follows these rules:
 *   - lane 0 is the lowest-addressed lane; the struct layout is exactly the
 *     SSE register layout in memory, so load/store are memcpy and the u128
 *     bitcast reinterprets the bytes (the 8-byte types <2 x i32>/<2 x float>
 *     occupy the low half, upper half zero);
 *   - a lane mask from a compare is <N x i1> as a bit mask, lane i = bit i;
 *     families with up to 8 lanes use x64c_mask8, <16 x i8> uses x64c_mask16;
 *   - _insert/_extract take a lane index that must be < N (caller
 *     precondition; an out-of-range index is clamped instead of reading out of
 *     bounds so a mistranslation cannot crash the host);
 *   - _shuffle(a, b, lane_index) is shufflevector: lane_index[i] < N takes
 *     a.lane[lane_index[i]], N <= index < 2N takes b.lane[index - N], and
 *     anything else (an undef index materialised as a large value) gives 0.
 *     The index array is a `static const x64c_u32[N]` emitted at the call
 *     site, which is what lets the compiler fold the shuffle away. */

/* ---- 7. <4 x i32> ------------------------------------------------------ */

x64c_v4i32 x64c_v4i32_add(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_sub(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_mul(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_and(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_or(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_xor(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_eq(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_ne(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_slt(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_ult(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_sgt(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_ugt(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_sle(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_ule(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_sge(x64c_v4i32 a, x64c_v4i32 b);
x64c_mask8 x64c_v4i32_uge(x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_shl(x64c_v4i32 a, x64c_u32 n);
x64c_v4i32 x64c_v4i32_lshr(x64c_v4i32 a, x64c_u32 n);
x64c_v4i32 x64c_v4i32_ashr(x64c_v4i32 a, x64c_u32 n);
x64c_v4i32 x64c_v4i32_select(x64c_mask8 m, x64c_v4i32 a, x64c_v4i32 b);
x64c_v4i32 x64c_v4i32_shuffle(x64c_v4i32 a, x64c_v4i32 b,
                              const x64c_u32 *lane_index);
x64c_u32   x64c_v4i32_extract(x64c_v4i32 a, x64c_u32 lane_index);
x64c_v4i32 x64c_v4i32_insert(x64c_v4i32 a, x64c_u32 lane_index, x64c_u32 v);
x64c_v4i32 x64c_v4i32_splat(x64c_u32 v);
x64c_v4i32 x64c_v4i32_load(const void *p);
void       x64c_v4i32_store(void *p, x64c_v4i32 v);
x64c_u128  x64c_v4i32_to_u128(x64c_v4i32 a);
x64c_v4i32 x64c_v4i32_from_u128(x64c_u128 a);

/* ---- 8. <2 x i32> ------------------------------------------------------ */

/* <2 x i32> is 8 bytes: mask8 carries lanes 0..1, the u64 form is a plain
 * 8-byte reinterpret, and the u128 form keeps the 8 bytes in the low half
 * with a zeroed high half (like movq clearing the upper lane). */

x64c_v2i32 x64c_v2i32_add(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_sub(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_mul(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_and(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_or(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_xor(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_eq(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_ne(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_slt(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_ult(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_sgt(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_ugt(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_sle(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_ule(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_sge(x64c_v2i32 a, x64c_v2i32 b);
x64c_mask8 x64c_v2i32_uge(x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_shl(x64c_v2i32 a, x64c_u32 n);
x64c_v2i32 x64c_v2i32_lshr(x64c_v2i32 a, x64c_u32 n);
x64c_v2i32 x64c_v2i32_ashr(x64c_v2i32 a, x64c_u32 n);
x64c_v2i32 x64c_v2i32_select(x64c_mask8 m, x64c_v2i32 a, x64c_v2i32 b);
x64c_v2i32 x64c_v2i32_shuffle(x64c_v2i32 a, x64c_v2i32 b, const x64c_u32 *lane_index);
x64c_u32   x64c_v2i32_extract(x64c_v2i32 a, x64c_u32 lane_index);
x64c_v2i32 x64c_v2i32_insert(x64c_v2i32 a, x64c_u32 lane_index, x64c_u32 v);
x64c_v2i32 x64c_v2i32_splat(x64c_u32 v);
x64c_v2i32 x64c_v2i32_load(const void *p);
void       x64c_v2i32_store(void *p, x64c_v2i32 v);
x64c_u64   x64c_v2i32_to_u64(x64c_v2i32 a);
x64c_v2i32 x64c_v2i32_from_u64(x64c_u64 a);
x64c_u128  x64c_v2i32_to_u128(x64c_v2i32 a);
x64c_v2i32 x64c_v2i32_from_u128(x64c_u128 a);

/* ---- 9. <2 x i64> ------------------------------------------------------ */

x64c_v2i64 x64c_v2i64_add(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_sub(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_mul(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_and(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_or(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_xor(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_eq(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_ne(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_slt(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_ult(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_sgt(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_ugt(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_sle(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_ule(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_sge(x64c_v2i64 a, x64c_v2i64 b);
x64c_mask8 x64c_v2i64_uge(x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_shl(x64c_v2i64 a, x64c_u32 n);
x64c_v2i64 x64c_v2i64_lshr(x64c_v2i64 a, x64c_u32 n);
x64c_v2i64 x64c_v2i64_ashr(x64c_v2i64 a, x64c_u32 n);
x64c_v2i64 x64c_v2i64_select(x64c_mask8 m, x64c_v2i64 a, x64c_v2i64 b);
x64c_v2i64 x64c_v2i64_shuffle(x64c_v2i64 a, x64c_v2i64 b,
                              const x64c_u32 *lane_index);
x64c_u64   x64c_v2i64_extract(x64c_v2i64 a, x64c_u32 lane_index);
x64c_v2i64 x64c_v2i64_insert(x64c_v2i64 a, x64c_u32 lane_index, x64c_u64 v);
x64c_v2i64 x64c_v2i64_splat(x64c_u64 v);
x64c_v2i64 x64c_v2i64_load(const void *p);
void       x64c_v2i64_store(void *p, x64c_v2i64 v);
x64c_u128  x64c_v2i64_to_u128(x64c_v2i64 a);
x64c_v2i64 x64c_v2i64_from_u128(x64c_u128 a);

/* ---- 10. <16 x i8> ----------------------------------------------------- */

x64c_v16i8 x64c_v16i8_add(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_sub(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_mul(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_and(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_or(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_xor(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_eq(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_ne(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_slt(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_ult(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_sgt(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_ugt(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_sle(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_ule(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_sge(x64c_v16i8 a, x64c_v16i8 b);
x64c_mask16 x64c_v16i8_uge(x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_shl(x64c_v16i8 a, x64c_u32 n);
x64c_v16i8 x64c_v16i8_lshr(x64c_v16i8 a, x64c_u32 n);
x64c_v16i8 x64c_v16i8_ashr(x64c_v16i8 a, x64c_u32 n);
x64c_v16i8 x64c_v16i8_select(x64c_mask16 m, x64c_v16i8 a, x64c_v16i8 b);
x64c_v16i8 x64c_v16i8_shuffle(x64c_v16i8 a, x64c_v16i8 b,
                              const x64c_u32 *lane_index);
x64c_u8    x64c_v16i8_extract(x64c_v16i8 a, x64c_u32 lane_index);
x64c_v16i8 x64c_v16i8_insert(x64c_v16i8 a, x64c_u32 lane_index, x64c_u8 v);
x64c_v16i8 x64c_v16i8_splat(x64c_u8 v);
x64c_v16i8 x64c_v16i8_load(const void *p);
void       x64c_v16i8_store(void *p, x64c_v16i8 v);
x64c_u128  x64c_v16i8_to_u128(x64c_v16i8 a);
x64c_v16i8 x64c_v16i8_from_u128(x64c_u128 a);

/* ---- 11. <8 x i16> ----------------------------------------------------- */

x64c_v8i16 x64c_v8i16_add(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_sub(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_mul(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_and(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_or(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_xor(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_eq(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_ne(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_slt(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_ult(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_sgt(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_ugt(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_sle(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_ule(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_sge(x64c_v8i16 a, x64c_v8i16 b);
x64c_mask8 x64c_v8i16_uge(x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_shl(x64c_v8i16 a, x64c_u32 n);
x64c_v8i16 x64c_v8i16_lshr(x64c_v8i16 a, x64c_u32 n);
x64c_v8i16 x64c_v8i16_ashr(x64c_v8i16 a, x64c_u32 n);
x64c_v8i16 x64c_v8i16_select(x64c_mask8 m, x64c_v8i16 a, x64c_v8i16 b);
x64c_v8i16 x64c_v8i16_shuffle(x64c_v8i16 a, x64c_v8i16 b,
                              const x64c_u32 *lane_index);
x64c_u16   x64c_v8i16_extract(x64c_v8i16 a, x64c_u32 lane_index);
x64c_v8i16 x64c_v8i16_insert(x64c_v8i16 a, x64c_u32 lane_index, x64c_u16 v);
x64c_v8i16 x64c_v8i16_splat(x64c_u16 v);
x64c_v8i16 x64c_v8i16_load(const void *p);
void       x64c_v8i16_store(void *p, x64c_v8i16 v);
x64c_u128  x64c_v8i16_to_u128(x64c_v8i16 a);
x64c_v8i16 x64c_v8i16_from_u128(x64c_u128 a);

/* ---- 12. <4 x float> --------------------------------------------------- */

x64c_v4f32 x64c_v4f32_add(x64c_v4f32 a, x64c_v4f32 b);
x64c_v4f32 x64c_v4f32_sub(x64c_v4f32 a, x64c_v4f32 b);
x64c_v4f32 x64c_v4f32_mul(x64c_v4f32 a, x64c_v4f32 b);
x64c_v4f32 x64c_v4f32_div(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_oeq(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ogt(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_olt(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_oge(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ole(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_one(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ord(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ueq(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ugt(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ult(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_uge(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_ule(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_une(x64c_v4f32 a, x64c_v4f32 b);
x64c_mask8 x64c_v4f32_uno(x64c_v4f32 a, x64c_v4f32 b);
x64c_v4f32 x64c_v4f32_sqrt(x64c_v4f32 a);
x64c_v4f32 x64c_v4f32_select(x64c_mask8 m, x64c_v4f32 a, x64c_v4f32 b);
x64c_v4f32 x64c_v4f32_shuffle(x64c_v4f32 a, x64c_v4f32 b,
                              const x64c_u32 *lane_index);
x64c_v4f32 x64c_v4f32_splat(float v);
x64c_v4f32 x64c_v4f32_insert(x64c_v4f32 a, x64c_u32 lane_index, float v);
float      x64c_v4f32_extract(x64c_v4f32 a, x64c_u32 lane_index);
x64c_v4f32 x64c_v4f32_load(const void *p);
void       x64c_v4f32_store(void *p, x64c_v4f32 v);
x64c_u128  x64c_v4f32_to_u128(x64c_v4f32 a);
x64c_v4f32 x64c_v4f32_from_u128(x64c_u128 a);

/* ---- 13. <2 x float> --------------------------------------------------- */

/* <2 x float>, same 8-byte conventions as <2 x i32>. */

x64c_v2f32 x64c_v2f32_add(x64c_v2f32 a, x64c_v2f32 b);
x64c_v2f32 x64c_v2f32_sub(x64c_v2f32 a, x64c_v2f32 b);
x64c_v2f32 x64c_v2f32_mul(x64c_v2f32 a, x64c_v2f32 b);
x64c_v2f32 x64c_v2f32_div(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_oeq(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ogt(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_olt(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_oge(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ole(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_one(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ord(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ueq(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ugt(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ult(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_uge(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_ule(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_une(x64c_v2f32 a, x64c_v2f32 b);
x64c_mask8 x64c_v2f32_uno(x64c_v2f32 a, x64c_v2f32 b);
x64c_v2f32 x64c_v2f32_sqrt(x64c_v2f32 a);
x64c_v2f32 x64c_v2f32_select(x64c_mask8 m, x64c_v2f32 a, x64c_v2f32 b);
x64c_v2f32 x64c_v2f32_shuffle(x64c_v2f32 a, x64c_v2f32 b, const x64c_u32 *lane_index);
x64c_v2f32 x64c_v2f32_splat(float v);
x64c_v2f32 x64c_v2f32_insert(x64c_v2f32 a, x64c_u32 lane_index, float v);
float      x64c_v2f32_extract(x64c_v2f32 a, x64c_u32 lane_index);
x64c_v2f32 x64c_v2f32_load(const void *p);
void       x64c_v2f32_store(void *p, x64c_v2f32 v);
x64c_u64   x64c_v2f32_to_u64(x64c_v2f32 a);
x64c_v2f32 x64c_v2f32_from_u64(x64c_u64 a);
x64c_u128  x64c_v2f32_to_u128(x64c_v2f32 a);
x64c_v2f32 x64c_v2f32_from_u128(x64c_u128 a);

/* ---- 14. <2 x double> -------------------------------------------------- */

x64c_v2f64 x64c_v2f64_add(x64c_v2f64 a, x64c_v2f64 b);
x64c_v2f64 x64c_v2f64_sub(x64c_v2f64 a, x64c_v2f64 b);
x64c_v2f64 x64c_v2f64_mul(x64c_v2f64 a, x64c_v2f64 b);
x64c_v2f64 x64c_v2f64_div(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_oeq(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ogt(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_olt(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_oge(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ole(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_one(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ord(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ueq(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ugt(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ult(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_uge(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_ule(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_une(x64c_v2f64 a, x64c_v2f64 b);
x64c_mask8 x64c_v2f64_uno(x64c_v2f64 a, x64c_v2f64 b);
x64c_v2f64 x64c_v2f64_sqrt(x64c_v2f64 a);
x64c_v2f64 x64c_v2f64_select(x64c_mask8 m, x64c_v2f64 a, x64c_v2f64 b);
x64c_v2f64 x64c_v2f64_shuffle(x64c_v2f64 a, x64c_v2f64 b,
                              const x64c_u32 *lane_index);
x64c_v2f64 x64c_v2f64_splat(double v);
x64c_v2f64 x64c_v2f64_insert(x64c_v2f64 a, x64c_u32 lane_index, double v);
double     x64c_v2f64_extract(x64c_v2f64 a, x64c_u32 lane_index);
x64c_v2f64 x64c_v2f64_load(const void *p);
void       x64c_v2f64_store(void *p, x64c_v2f64 v);
x64c_u128  x64c_v2f64_to_u128(x64c_v2f64 a);
x64c_v2f64 x64c_v2f64_from_u128(x64c_u128 a);

/* ---- 15. vector int <-> fp conversions --------------------------------- */

/* Frozen names: emit_fp.c6 calls exactly these.  cvtdq2pd/cvtdq2ps are
 * signed (sitofp) and exact wherever the target can represent the value;
 * cvttpd2dq/cvttps2dq truncate toward zero and give INT32_MIN
 * (0x80000000) for NaN, +-inf and every out-of-range lane; cvtpd2ps
 * rounds to nearest even and cvtps2pd is exact. */

x64c_v2f64 x64c_v2i32_sitofp_v2f64(x64c_v2i32 a);  /* cvtdq2pd */
x64c_v2i32 x64c_v2i32_fptosi_v2f64(x64c_v2f64 a);  /* cvttpd2dq */
x64c_v4f32 x64c_v4i32_sitofp_v4f32(x64c_v4i32 a);  /* cvtdq2ps */
x64c_v4i32 x64c_v4i32_fptosi_v4f32(x64c_v4f32 a);  /* cvttps2dq */
x64c_v2f32 x64c_v2f32_fptrunc_v2f64(x64c_v2f64 a);  /* cvtpd2ps */
x64c_v2f64 x64c_v2f64_fpext_v2f32(x64c_v2f32 a);  /* cvtps2pd */

/* ---- 16. atomics ------------------------------------------------------- */
/* p must be naturally aligned for the width: an unaligned guest atomic is an
 * x86 #AC fault, not a supported operation.  All operations are seq_cst.
 * With X64C_HAS_ATOMICS == 0 these fall back to a volatile read-modify-write
 * that is NOT ATOMIC (此路径不是真原子): it is only correct for a
 * single-threaded guest, and __atomic_* is used whenever it is available. */

x64c_u8  x64c_a_xchg_u8(void *p, x64c_u8 v);
x64c_u8  x64c_a_add_u8(void *p, x64c_u8 v);
x64c_u8  x64c_a_sub_u8(void *p, x64c_u8 v);
x64c_u8  x64c_a_and_u8(void *p, x64c_u8 v);
x64c_u8  x64c_a_or_u8(void *p, x64c_u8 v);
x64c_u8  x64c_a_xor_u8(void *p, x64c_u8 v);
x64c_pair x64c_cmpxchg_u8(void *p, x64c_u8 cmp, x64c_u8 new_value);

x64c_u16 x64c_a_xchg_u16(void *p, x64c_u16 v);
x64c_u16 x64c_a_add_u16(void *p, x64c_u16 v);
x64c_u16 x64c_a_sub_u16(void *p, x64c_u16 v);
x64c_u16 x64c_a_and_u16(void *p, x64c_u16 v);
x64c_u16 x64c_a_or_u16(void *p, x64c_u16 v);
x64c_u16 x64c_a_xor_u16(void *p, x64c_u16 v);
x64c_pair x64c_cmpxchg_u16(void *p, x64c_u16 cmp, x64c_u16 new_value);

x64c_u32 x64c_a_xchg_u32(void *p, x64c_u32 v);
x64c_u32 x64c_a_add_u32(void *p, x64c_u32 v);
x64c_u32 x64c_a_sub_u32(void *p, x64c_u32 v);
x64c_u32 x64c_a_and_u32(void *p, x64c_u32 v);
x64c_u32 x64c_a_or_u32(void *p, x64c_u32 v);
x64c_u32 x64c_a_xor_u32(void *p, x64c_u32 v);
x64c_pair x64c_cmpxchg_u32(void *p, x64c_u32 cmp, x64c_u32 new_value);

x64c_u64 x64c_a_xchg_u64(void *p, x64c_u64 v);
x64c_u64 x64c_a_add_u64(void *p, x64c_u64 v);
x64c_u64 x64c_a_sub_u64(void *p, x64c_u64 v);
x64c_u64 x64c_a_and_u64(void *p, x64c_u64 v);
x64c_u64 x64c_a_or_u64(void *p, x64c_u64 v);
x64c_u64 x64c_a_xor_u64(void *p, x64c_u64 v);
x64c_pair x64c_cmpxchg_u64(void *p, x64c_u64 cmp, x64c_u64 new_value);

void x64c_fence_seq_cst(void);

/* ---- 17. the product's process entry ----------------------------------- */
/* A C99 product is a real process, so its ELF entry cannot be the lifted
 * @_start: the kernel's initial stack (argc/argv/envp/auxv) only exists at
 * that first instruction, and the lifted @_start is a plain C function whose
 * prologue has already moved %rsp away from it.  The link therefore uses
 *
 *   -Wl,-e,x64c_native_entry
 *
 * and x64c_native_entry captures the untouched initial %rsp, hands the same
 * pointer to the runtime's own capture, and then calls the lifted @_start
 * (signature uint64_t _start(void), docs/c99-design.md 5), turning a return
 * into exit_group.
 *
 * @_start then asks for the guest's initial stack (x64_init_stack,
 * docs/m3-design.md 2.2).  The runtime's builder is frozen: it pins
 * argv[0] = "x64lang" and an empty environment, which is the hermetic M3 native
 * reference of docs/m3-design.md 2.7 that the differential fixtures rely on.  A
 * product has to see the command line and environment its caller gave it, so
 * this section supplies that:
 *
 *   - scripts/c99.sh compiles the runtime with
 *       -Dx64_init_stack=x64c_runtime_init_stack
 *     which keeps the frozen builder callable under its own name, and
 *
 *   - this layer defines x64_init_stack(): it calls the runtime's builder and
 *     then rewrites the block it produced (docs/m3-design.md 2.3) with the real
 *     program path, the real argv[0] and the real environment strings.
 *
 * Nothing in the runtime is patched, inlined over or symbol-interposed: the
 * generated module's call to x64_init_stack is an ordinary cross-translation
 * unit reference, so this definition is the one it binds to on every compiler
 * and at every optimisation level.
 *
 * The rewrite respects the frozen limits of that layout (docs/m3-design.md
 * 2.3): argc and envc <= 256, one string <= 8192 bytes, all strings <= 49152
 * bytes.  The runtime diagnoses its (real) argc side itself; an environment too
 * large for the stack window leaves the reference stack in place rather than
 * corrupting it.
 *
 * X64C_PROCESS compiles this whole section and is on by default.  Only a build
 * that links the support layer on its own -- tests/c99/support.sh, which has
 * neither a module nor a runtime -- passes -DX64C_PROCESS=0.
 *
 * On a host where the initial stack cannot be captured (not x86-64, or not a
 * GNU compiler) the shim still exists, but it only calls @_start: the product
 * links and runs with the documented reference process image. */
#if !defined(X64C_PROCESS)
#define X64C_PROCESS 1
#endif

#if X64C_PROCESS
/* The ELF entry: capture %rsp, call @_start, exit_group(its return). */
void x64c_native_entry(void);

/* Hand the untouched Linux initial stack to the environment patch above.
 * Called by x64c_native_entry; exposed so a custom entry wrapper can do the
 * same. */
void x64c_capture_stack(void *sp);
#endif /* X64C_PROCESS */

#endif /* X64C_C99_H */
