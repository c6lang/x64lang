/* SPDX-License-Identifier: MIT */
/* tests/fixtures/pku_gate.c — the CPUID gate that keeps rdpkru unreachable.
 *
 * This is the shape chromium's pkey path actually has (the function at
 * 0xaa61fa0 of its .text, the one whose `0f 01 ee` stopped the lift): probe
 * CPUID for protection keys, and only if the CPU advertises them touch PKRU.
 * The model CPU (docs/semantics.md 2.10) advertises max basic leaf 1 and
 * answers zero for leaf 7, so both the leaf-7 bits (OSPKE = ECX bit 3, PKU =
 * EDX bit 3) and the leaf bound hide the feature, and the rdpkru arm below is
 * never entered.
 *
 * What the leg proves, and why it is lifted-only:
 *   - the *bytes* of rdpkru are in the function, so a lifter that refuses the
 *     0F 01 group cannot produce a module at all -- the lift succeeding is
 *     half of the assertion;
 *   - the trap never fires, because the model's own CPUID answer sends control
 *     down the other arm: exit status 0 requires the skip arm to have run;
 *   - entering the rdpkru arm would exit 8 instead (and, if the lifter had
 *     modeled the #UD as a value, that fake value would be printed), so a
 *     wrong CPUID model cannot pass this leg by accident.
 *
 * Natively this program prints different things on different hosts (a PKU host
 * takes the other arm and reads the real PKRU), which is exactly why the leg
 * asserts the model and not a native comparison: tests/insns.sh runs only the
 * lifted program (`lifted_only`).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

static long sys_exit(long code)
{
    long ret;
    __asm__ volatile("syscall" : "=a"(ret) : "a"((long)SYS_exit), "D"(code)
                     : "rcx", "r11", "memory");
    return ret;
}

/* CPUID, four registers in and out. The lifter answers this from the fixed
 * model, never from the host (docs/semantics.md 2.10). */
static void cpuid(unsigned leaf, unsigned subleaf, unsigned *a, unsigned *b,
                  unsigned *c, unsigned *d)
{
    __asm__ volatile("cpuid"
                     : "=a"(*a), "=b"(*b), "=c"(*c), "=d"(*d)
                     : "a"(leaf), "c"(subleaf));
}

void _start(void)
{
    unsigned a = 0, b = 0, c = 0, d = 0;
    unsigned max_leaf = 0;
    unsigned ecx = 0, edx = 0;

    cpuid(0, 0, &max_leaf, &b, &c, &d);
    /* Leaf 7 only exists to query when the vendor says so; the model's answer
     * for a guest that asks anyway is zero, so both are checked. */
    cpuid(7, 0, &a, &b, &c, &d);
    ecx = c;
    edx = d;

    if ((max_leaf >= 7) && ((ecx & 8u) != 0) && ((edx & 8u) != 0)) {
        /* A real PKU CPU: read the rights mask. On the modelled CPU this arm
         * is dead code that still has to decode and lift. */
        unsigned lo = 0, hi = 0;
        __asm__ volatile("mov $0, %%ecx\n\t.byte 0x0f, 0x01, 0xee"
                         : "=a"(lo), "=d"(hi)
                         :
                         : "ecx");
        sys_exit(8);
    }
    /* The arm the model takes: no OSPKE, no PKU, so PKRU must not be touched.
     * Exit 0 says both the lift happened and the trap was never reached. */
    sys_exit(0);
}
