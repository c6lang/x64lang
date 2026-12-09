/* SPDX-License-Identifier: MIT */
/* wasm/x64_abi_provider.h — the one syscall/host-service provider selection.
 *
 * The runtime (wasm/x64_runtime.c) is one source linked for three artifacts,
 * and until now which host interface it bound to was decided by a soup of
 * compile-time macros ({__wasm__} x {X64_LINUX_ABI} x {X64_ENABLE_FORK} x
 * {X64_ENABLE_NET} x {X64_LINUX_ABI_ARGV}) spread over the file and over
 * scripts/build-wasm.sh, scripts/c99.sh and the generated c6os Makefile.
 * This header replaces the *selection* plumbing with one build-time choice,
 * mirroring the c6os side (abi/linux/linux_abi.c6 in c6os @ 8b105492):
 * typed entry points, one dispatch door (__x64_syscall), the provider
 * implementation chosen statically at compile/link time — no function-pointer
 * table, no vtable, no runtime architecture branch. A struct of pointers
 * cannot express this layer anyway: the wasm32 transport is a static import
 * (env.__x64_host_* or linux.syscall), fixed when the module is linked.
 *
 *   X64_ABI_PROVIDER_LEGACY_ENV   (1)  default. wasm32 imports the ten
 *       env.__x64_host_* services (hosts: js/api.mjs, worker hosts); native
 *       defines the same ten with raw per-arch host syscalls (the M1..M4
 *       differential reference). Selected by scripts/build-wasm.sh for the
 *       default wasm32 leg and for --native.
 *   X64_ABI_PROVIDER_C6OS_WASM    (2)  wasm32 only. The whole host interface
 *       is the single import linux.syscall(nr, a1..a6) -> i64; selected by
 *       scripts/build-wasm.sh --linux-abi and by the --c99-target=c6os
 *       generated Makefile (src/x64/c99/emit.c6), where the same entry is
 *       defined over __builtin_syscall instead of imported.
 *   X64_ABI_PROVIDER_NATIVE_LINUX (3)  native x86-64 only. __x64_linux_syscall
 *       is defined in the runtime over a raw six-argument syscall, so the
 *       allowlist arms reach the real kernel; selected by scripts/c99.sh for
 *       native products and by tests/linux_abi_native.sh.
 *
 * Compatibility: -DX64_LINUX_ABI (the pre-provider flag, still passed by all
 * three selectors above) keeps working. When X64_ABI_PROVIDER is unset it is
 * derived from it (wasm -> C6OS_WASM, native x86-64 -> NATIVE_LINUX); when it
 * is set, X64_LINUX_ABI is derived from it, and naming both inconsistently
 * (provider=legacy_env with X64_LINUX_ABI, or X64_LINUX_ABI=0 with a linux
 * provider) is a compile-time error instead of a silently different binary.
 * X64_ENABLE_FORK / X64_ENABLE_NET / X64_LINUX_ABI_ARGV remain orthogonal
 * feature gates inside the arms (see docs/abi-providers.md for what each
 * provider forwards, answers locally, and where they can diverge).
 * docs/abi-providers.md is the matrix this header implements.
 */
#ifndef X64_ABI_PROVIDER_H
#define X64_ABI_PROVIDER_H

#define X64_ABI_PROVIDER_LEGACY_ENV   1
#define X64_ABI_PROVIDER_C6OS_WASM    2
#define X64_ABI_PROVIDER_NATIVE_LINUX 3

/* An explicit linux provider together with X64_LINUX_ABI=0 is a contradiction
 * the old soup resolved by whichever spelling each arm happened to test
 * (#ifdef here, defined() there); refuse it up front. A bare =0 with no
 * provider means "off" in every build system, so normalize it away. */
#if defined(X64_ABI_PROVIDER) && defined(X64_LINUX_ABI) \
    && (X64_ABI_PROVIDER == X64_ABI_PROVIDER_C6OS_WASM \
        || X64_ABI_PROVIDER == X64_ABI_PROVIDER_NATIVE_LINUX) \
    && !X64_LINUX_ABI
#error "X64_ABI_PROVIDER selects a linux-abi provider but X64_LINUX_ABI=0"
#endif
#if defined(X64_LINUX_ABI) && !X64_LINUX_ABI
#undef X64_LINUX_ABI
#endif

/* Legacy derivation: -DX64_LINUX_ABI alone selects by target, exactly the
 * two artifacts that flag meant before this header existed. */
#if !defined(X64_ABI_PROVIDER) && defined(X64_LINUX_ABI)
#if defined(__wasm__)
#define X64_ABI_PROVIDER X64_ABI_PROVIDER_C6OS_WASM
#elif defined(__x86_64__)
#define X64_ABI_PROVIDER X64_ABI_PROVIDER_NATIVE_LINUX
#else
#error "-DX64_LINUX_ABI on a non-wasm, non-x86-64 target selects no provider; pass -DX64_ABI_PROVIDER=<1|2|3>"
#endif
#endif

#ifndef X64_ABI_PROVIDER
#define X64_ABI_PROVIDER X64_ABI_PROVIDER_LEGACY_ENV
#endif

#if X64_ABI_PROVIDER != X64_ABI_PROVIDER_LEGACY_ENV \
    && X64_ABI_PROVIDER != X64_ABI_PROVIDER_C6OS_WASM \
    && X64_ABI_PROVIDER != X64_ABI_PROVIDER_NATIVE_LINUX
#error "X64_ABI_PROVIDER must be 1 (legacy_env), 2 (c6os_wasm) or 3 (native_linux)"
#endif

/* Each linux provider is bound to the target its transport exists on. The
 * native bridge forwards x86-64 guest numbers as host numbers, which only
 * the x86-64 kernel interprets correctly, so any other host is an error,
 * never a silently wrong syscall (the #error the runtime carried inline). */
#if X64_ABI_PROVIDER == X64_ABI_PROVIDER_C6OS_WASM && !defined(__wasm__)
#error "X64_ABI_PROVIDER=c6os_wasm (2) needs a wasm32 target (linux.syscall import)"
#endif
#if X64_ABI_PROVIDER == X64_ABI_PROVIDER_NATIVE_LINUX && !defined(__x86_64__)
#error "X64_ABI_PROVIDER=native_linux (3) forwards x86-64 numbers and needs an x86-64 host"
#endif

#if X64_ABI_PROVIDER == X64_ABI_PROVIDER_LEGACY_ENV && defined(X64_LINUX_ABI)
#error "X64_ABI_PROVIDER=legacy_env (1) contradicts -DX64_LINUX_ABI; drop one of them"
#endif

/* The arms below this header still test X64_LINUX_ABI; derivation keeps that
 * spelling meaning "one of the two linux providers" with no arm rewritten. */
#if X64_ABI_PROVIDER == X64_ABI_PROVIDER_C6OS_WASM \
    || X64_ABI_PROVIDER == X64_ABI_PROVIDER_NATIVE_LINUX
#ifndef X64_LINUX_ABI
#define X64_LINUX_ABI 1
#endif
#endif

#define X64_PROVIDER_IS_LEGACY_ENV \
    (X64_ABI_PROVIDER == X64_ABI_PROVIDER_LEGACY_ENV)
#define X64_PROVIDER_IS_C6OS_WASM \
    (X64_ABI_PROVIDER == X64_ABI_PROVIDER_C6OS_WASM)
#define X64_PROVIDER_IS_NATIVE_LINUX \
    (X64_ABI_PROVIDER == X64_ABI_PROVIDER_NATIVE_LINUX)

#endif /* X64_ABI_PROVIDER_H */
