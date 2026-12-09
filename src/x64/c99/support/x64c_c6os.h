/* SPDX-License-Identifier: MIT */
/* src/x64/c99/support/x64c_c6os.h — freestanding header of the c6os target.
 *
 * `x64lang --backend=c99 --c99-target=c6os` emits C for the c6os toolchain
 * (docs/c99-design.md 6.7).  The generated Makefile compiles each TU with
 * clang (`--target=wasm32-unknown-unknown -nostdlib`, per TU) and links with
 * wasm-ld; the shell in x64c_c6os.c keeps a c6c definition of the seam for a
 * hand c6c compile.  That target has no host libc, so the generated
 * x64c_types.h includes this header instead of
 * <stdint.h>/<string.h>/<stdlib.h>/<math.h>.  What it has to supply is exactly
 * what the emitted C and the support layer name:
 *
 *   - the fixed-width integer types (the emitter spells every C type with
 *     them, docs/c99-design.md 4.1);
 *   - memcpy/memset: the runtime (wasm/x64_runtime.c) implements both, because
 *     the emitted load/store and block copies bind to them.  The declarations
 *     must match the runtime's `unsigned long` size argument exactly
 *     (`x64_size`): that spelling is pointer-sized on each toolchain (8 bytes
 *     under c6c's LP64 wasm32, 4 under clang's ILP32 wasm32), which is what
 *     each compiler's size_t is, so it is kept verbatim and not widened to
 *     64 bits;
 *   - under clang, the syscall seam declaration below: the module's single
 *     import, `linux.syscall`;
 *   - nothing else.  i128, the vectors, the atomics and the fences come from
 *     x64c_c99.h, included below.
 *
 * This is also why the header is not guarded by the runtime's X64_ABI probe:
 * it is compiled into the generated tree, not into the runtime.
 */

#ifndef X64C_C6OS_H
#define X64C_C6OS_H

/* The two wasm32 toolchains disagree about `long`: c6c's is LP64 like
 * x86-64 (long and pointers 8 bytes), clang's is ILP32 (long and pointers
 * 4 bytes, `long long` 8).  The 64-bit fixed-width types therefore cannot
 * be spelled with `long` -- under clang that is a 32-bit type and the
 * support layer's `sizeof(int64_t) == 8` check fails -- so they are
 * `long long`, which is 8 bytes on both.  The <=32-bit types are the same
 * width on both and keep their usual spellings.
 *
 * intptr_t/uintptr_t are `long long` too, deliberately: generated code
 * casts between pointers and full 64-bit guest addresses through
 * uintptr_t (ptrtoint/inttoptr, docs/c99-design.md 4.2), so the
 * intermediate must carry all 64 bits on both toolchains rather than
 * truncating to a 32-bit `long` under clang.  A host pointer itself is
 * still only 4 bytes under clang wasm32 (8 under c6c); converting it
 * through a 64-bit uintptr_t zero-extends exactly as the cast requires,
 * and converting a 64-bit guest address back to a pointer truncates at
 * the pointer type, which is the 32-bit linear-memory offset.  On c6c,
 * `long long` and `long` are both 8 bytes, so nothing changes there. */
typedef signed char        int8_t;
typedef unsigned char      uint8_t;
typedef short              int16_t;
typedef unsigned short     uint16_t;
typedef int                int32_t;
typedef unsigned int       uint32_t;
typedef long long          int64_t;
typedef unsigned long long uint64_t;

typedef signed char        int_least8_t;
typedef unsigned char      uint_least8_t;
typedef short              int_least16_t;
typedef unsigned short     uint_least16_t;
typedef int                int_least32_t;
typedef unsigned int       uint_least32_t;
typedef long long          int_least64_t;
typedef unsigned long long uint_least64_t;
typedef long long          intptr_t;
typedef unsigned long long uintptr_t;

/* Implemented by wasm/x64_runtime.c, which every c6os tree compiles
 * (docs/c99-design.md 6.7).  No libc version is linked: -nostdlib is what
 * keeps the module's only import `linux.syscall` (contract section 2).
 * The size argument stays `unsigned long` -- the runtime's `x64_size`
 * spelling -- on both toolchains; see the header comment.  Do not widen. */
void *memcpy(void *dst, const void *src, unsigned long n);
void *memset(void *dst, int c, unsigned long n);

/* The emitted `unreachable` (every IR `unreachable` follows a noreturn
 * __x64_trap) is spelled `abort();` so the same emitter serves both targets:
 * native binds libc's abort, c6os binds the module shell's definition in
 * x64c_c6os.c, which is the compiler's trap.  Declaring it here is what keeps
 * that call legal in C99 without <stdlib.h>. */
void abort(void);

#if defined(__clang__)
/* The syscall seam (wasm/x64_runtime.c, provider c6os_wasm): under clang
 * this declaration IS the module's single import.  The runtime TU declares
 * the identical attributed import itself (it does not include this header);
 * wasm-ld merges duplicate import declarations of the same module, name
 * and signature into one `linux.syscall` import, so every c6os TU may
 * include this header and there is still exactly one import (the hello
 * run's guest_imports is the check).  The signature matches the runtime's:
 * its i64 is `long long`.  Under a non-clang compiler (c6c) nothing is
 * declared here and the shell's __builtin_syscall definition in
 * x64c_c6os.c defines the seam instead (emit.c6 guards that definition
 * with #ifndef __clang__).  This header is the single home of the clang
 * declaration; the shell emits no definition for clang. */
__attribute__((import_module("linux"), import_name("syscall")))
long long __x64_linux_syscall(long long nr, long long a1, long long a2,
                              long long a3, long long a4, long long a5,
                              long long a6);
#endif /* __clang__ */

#include "x64c_c99.h"

#endif /* X64C_C6OS_H */
