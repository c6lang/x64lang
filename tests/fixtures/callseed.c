/* SPDX-License-Identifier: MIT */
/* tests/fixtures/callseed.c — a direct call target with no symbol left.
 *
 * A stripped shared object keeps only .dynsym, so its internal helpers have no
 * symbol at all: real musl libc has no row for __syscall_ret, yet every syscall
 * wrapper calls it directly (`call libc+0x4229a`). Nothing in such an image
 * says where that body ends, so the lift synthesizes a bounded entry from the
 * target address (src/x64/lift/discover.c6, lf_synth_seed).
 *
 * The fixture is the same program in both spellings that rule cares about:
 *
 *   callseed           callseed_inner keeps its .symtab row: the symbol path
 *                      must lift it exactly as before, with nothing synthesized.
 *   callseed_stripped  tests/run.sh copies the binary and removes that one
 *                      symbol (`objcopy --strip-symbol=callseed_inner`), which
 *                      is the stripped-libc shape: the two calls below now name
 *                      an address no symbol describes, and one seed must serve
 *                      both of them.
 *
 * Exit code: callseed_inner(20) + callseed_inner(1) = 42 + 4 = 46. */
#define SYS_exit 60

static __attribute__((noinline)) long callseed_inner(long x)
{
    return x * 2 + 2;
}

static __attribute__((noreturn)) void exit_now(long code)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

void _start(void)
{
    exit_now(callseed_inner(20) + callseed_inner(1));
}