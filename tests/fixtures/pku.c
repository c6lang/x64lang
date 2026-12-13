/* SPDX-License-Identifier: MIT */
/* tests/fixtures/pku.c — the protection-key register pair, 0F 01 EE / 0F 01 EF.
 *
 * rdpkru and wrpkru read and write PKRU, the protection-keys rights register
 * that pkey_alloc/pkey_mprotect (glibc) and therefore chromium's pkey path use.
 * Both are only executable when CR4.PKE is set, and CR4.PKE is set only when
 * CPUID.(EAX=7,ECX=0):EDX[bit 3] = PKU and ...:ECX[bit 3] = OSPKE say so.
 *
 * The model CPU (docs/semantics.md 2.10, and 2.31 for these two encodings)
 * answers zero for leaf 7 in every register, so on the modelled CPU both
 * encodings are #UD: the lifter must decode them (they sit inside a real
 * function of a real binary, and refusing the 0F 01 group would throw away the
 * whole .text) and lower them to the deterministic reason-3 trap. No PKRU
 * register is modelled and no rights value is fabricated, because a plausible
 * answer would tell a guest that its write protection is in force when the
 * soft MMU does not use protection keys at all.
 *
 * A native run cannot be compared with the lifted one, in either direction: on
 * a host without PKU (this machine: no `pku` in /proc/cpuinfo) the bytes raise
 * SIGILL, while on a host with PKU enabled by the kernel they execute and
 * return the real rights mask. tests/insns.sh therefore records the native
 * status for information and asserts only the lifted trap (model_trap_check),
 * the way it already does for xend/xtest.
 *
 * -DUSE_RDPKRU selects rdpkru, -DUSE_WRPKRU selects wrpkru; the default is
 * rdpkru. wrpkru takes its new rights in EDX:EAX and the bank selector in ECX;
 * both are set to architecturally valid values here (ECX = 0, the only bank
 * this ISA defines) so the *only* thing that stops the instruction is the #UD
 * the CPUID model implies, not a stale register.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

void _start(void)
{
#if defined(USE_WRPKRU)
    __asm__ volatile("mov $0, %%ecx\n\tmov $0xf0, %%eax\n\tmov $0, %%edx\n"
                     ".byte 0x0f, 0x01, 0xef"
                     :
                     :
                     : "rax", "rdx", "ecx", "memory");
#else
    __asm__ volatile("mov $0, %%ecx\n\t.byte 0x0f, 0x01, 0xee"
                     :
                     :
                     : "rax", "rdx", "ecx", "memory");
#endif
    __asm__ volatile("syscall"
                     :
                     : "a"((long)SYS_exit), "D"(0L)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}
