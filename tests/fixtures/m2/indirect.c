/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/indirect.c — an indirect call to a local function.
 *
 * pair_op is a volatile function pointer to pair_sum(); _start loads it and
 * calls through it (call *%rax), then exits with the sum. The pointer is the
 * only writable thing the program touches; no text is patched.
 *
 * Relocation note: a PIE resolves a pointer to one of its *own* functions
 * with R_X86_64_RELATIVE (the load bias), not R_X86_64_64/GLOB_DAT; this
 * toolchain (gcc 12.3, binutils 2.41) emits exactly that. The M2 linker seeds
 * the dispatcher from whatever function address the data relocation writes.
 * The design's readelf self-check (docs/m2-design.md 11.2) names GLOB_DAT/64;
 * on a PIE with only local symbols neither appears, so L2 must accept
 * R_X86_64_RELATIVE for this fixture. Adding -Wl,--emit-relocs retains the
 * input R_X86_64_64 against .text in .rela.data as well, so the literal
 * GLOB_DAT/64 grep can pass without changing the runtime behavior (the
 * dynamic RELATIVE is still the relocation the loader and M2 apply).
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' -L<dir> \
 *       tests/fixtures/m2/indirect.c -o indirect
 */
#define SYS_exit 60

static long pair_sum(long a, long b)
{
    return a + b;
}

static long (*volatile pair_op)(long, long) = pair_sum;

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
    exit_now(pair_op(20, 22));
}
