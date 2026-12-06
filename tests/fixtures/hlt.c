/* SPDX-License-Identifier: MIT */
/* tests/fixtures/hlt.c — a privileged guest instruction for the M5 #GP path.
 *
 * `hlt` executed in ring 3 raises #GP(0), not #UD: Linux delivers SIGSEGV, so
 * a native run is reported by the shell as 139 (128 + 11). The lifted program
 * must report the same cause through @__x64_trap (reason 5, "privileged
 * instruction") and exit 132. That 139 vs 132 difference is the shell's
 * signal mapping, not a difference in the guest-visible trap; reason 5 (not
 * 3) is what keeps "privileged" distinguishable from "undefined instruction".
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
void _start(void)
{
    __asm__ volatile("hlt");
    __builtin_unreachable();
}
