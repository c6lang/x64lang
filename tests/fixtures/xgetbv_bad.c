/* SPDX-License-Identifier: MIT */
/* tests/fixtures/xgetbv_bad.c — xgetbv with a selector the model refuses.
 *
 * xgetbv reads the extended control register named by ECX. Hardware defines
 * exactly one, XCR0 (ECX = 0), and raises #GP(0) for any other selector. The
 * model reports that #GP as its reason-5 trap ("privileged instruction", the
 * same reason hlt uses) at this instruction's own address, and answers nothing.
 *
 * The native run dies with SIGSEGV (139) on a host with XSAVE, which is why
 * tests/insns.sh uses model_trap_check for it: the host's status depends on
 * whether the host implements the extension, while the lifted trap is fixed.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

void _start(void)
{
    /* ECX = 1 is not a defined extended control register. */
    __asm__ volatile("movl $1, %%ecx\n\t"
                     ".byte 0x0f, 0x01, 0xd0"
                     :
                     :
                     : "eax", "edx", "ecx", "memory");
    __asm__ volatile("syscall"
                     :
                     : "a"((long)SYS_exit), "D"(0L)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}