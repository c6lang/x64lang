/* SPDX-License-Identifier: MIT */
/* src/x64/c99/support/x64c_c6os.h — freestanding header of the c6os target.
 *
 * `x64lang --backend=c99 --c99-target=c6os` emits C for the c6os toolchain:
 * `c6c --target=wasm32 -nostdlib` (docs/c99-design.md 6.7).  That target has
 * no host libc, so the generated x64c_types.h includes this header instead of
 * <stdint.h>/<string.h>/<stdlib.h>/<math.h>.  What it has to supply is exactly
 * what the emitted C and the support layer name:
 *
 *   - the fixed-width integer types (the emitter spells every C type with
 *     them, docs/c99-design.md 4.1);
 *   - memcpy/memset: the runtime (wasm/x64_runtime.c) implements both, because
 *     the emitted load/store and block copies bind to them.  The declarations
 *     must match the runtime's `unsigned long` size argument exactly; c6c's
 *     wasm32 is LP64 (long and pointers are 8 bytes), which is the layout the
 *     whole C99 backend already assumes;
 *   - nothing else.  i128, the vectors, the atomics and the fences come from
 *     x64c_c99.h, included below.
 *
 * This is also why the header is not guarded by the runtime's X64_ABI probe:
 * it is compiled into the generated tree, not into the runtime.
 */

#ifndef X64C_C6OS_H
#define X64C_C6OS_H

/* c6c's wasm32 target is LP64 like x86-64; the C99 emitter and the runtime
 * both rely on it (pointers and long are 8 bytes; memory offsets are 32-bit
 * values carried in 64-bit words).  The typedefs mirror c6c's own <stdint.h>
 * so a tree compiled with either header has the same type identity. */
typedef signed char      int8_t;
typedef unsigned char    uint8_t;
typedef short            int16_t;
typedef unsigned short   uint16_t;
typedef int              int32_t;
typedef unsigned int     uint32_t;
typedef long             int64_t;
typedef unsigned long    uint64_t;

typedef signed char      int_least8_t;
typedef unsigned char    uint_least8_t;
typedef short            int_least16_t;
typedef unsigned short   uint_least16_t;
typedef int              int_least32_t;
typedef unsigned int     uint_least32_t;
typedef long             int_least64_t;
typedef unsigned long    uint_least64_t;
typedef long             intptr_t;
typedef unsigned long    uintptr_t;

/* Implemented by wasm/x64_runtime.c, which every c6os tree compiles
 * (docs/c99-design.md 6.7).  No libc version is linked: -nostdlib is what
 * keeps the module's only import `linux.syscall` (contract section 2). */
void *memcpy(void *dst, const void *src, unsigned long n);
void *memset(void *dst, int c, unsigned long n);

/* The emitted `unreachable` (every IR `unreachable` follows a noreturn
 * __x64_trap) is spelled `abort();` so the same emitter serves both targets:
 * native binds libc's abort, c6os binds the module shell's definition in
 * x64c_c6os.c, which is the compiler's trap.  Declaring it here is what keeps
 * that call legal in C99 without <stdlib.h>. */
void abort(void);

#include "x64c_c99.h"

#endif /* X64C_C6OS_H */