/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ud2.c — an undefined guest instruction for the M1 #UD trap path.
 *
 * `ud2` raises #UD on real hardware, and the lifted program must report it
 * through @__x64_trap (reason 3) and exit 132. A native run dies with SIGILL,
 * which the shell also reports as 132 (128 + 4), so for ud2 the two runs
 * agree by accident; USE_INT3 selects `int3`, whose native SIGTRAP is
 * reported as 133 (128 + 5) while the lifted runtime still exits 132. The
 * 132 vs 133 difference is the shell's signal mapping, not a difference in
 * the guest-visible trap.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
void _start(void)
{
#ifdef USE_INT3
    __asm__ volatile("int3");
#else
    __asm__ volatile("ud2");
#endif
    __builtin_unreachable();
}
