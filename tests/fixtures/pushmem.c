/* pushmem: `push r/m` reads its operand before rsp moves, and the destination
 * address must survive that read.
 *
 * The whole program is six instructions:
 *
 *   mov $0x88,%eax     b8 88 00 00 00     the value 136
 *   push %rax          50                 [rsp-8] = 136, rsp -= 8
 *   push (%rsp)        ff 34 24           pushes the word *old* rsp points at
 *   pop %rdi           5f                 exit status = that word
 *   mov $60,%rax       48 c7 c0 3c 00 00 00
 *   syscall            0f 05              exit(136)
 *
 * Intel's order (SDM, PUSH): the operand is read first, then RSP is decremented
 * and the value stored. So `push (%rsp)` pushes the 136 that `push %rax` just
 * wrote, not the stale slot at rsp-8. The native run exits 136; a module that
 * decrements rsp before reading reads [rsp-8] instead and exits with whatever
 * is there.
 *
 * This is the direct backend's regression for
 * docs/x64lang-s5-tcb-argv-plan.md §6.1: wl_push used to park the destination
 * address in WL_TMP before reading the source, and the read's own translation
 * left the source's *host* offset there. `wl_store` then translated that offset
 * as a guest address, so under --soft-mmu the store trapped on an address the
 * guest never named (exit 134) and in the 1:1 shape it stored back into the
 * source slot, leaving [rsp-8] untouched and the pop reading garbage -- a
 * silent wrong answer (exit 0). Both shapes are run by tests/run.sh's D6 legs
 * pushmem_1to1 and pushmem_soft, and both must exit 136.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
__attribute__((naked)) void _start(void)
{
    __asm__ volatile (
        "movl $0x88, %eax\n"   /* 136 */
        "pushq %rax\n"         /* the register form: [rsp-8] = 136 */
        "pushq (%rsp)\n"       /* must read [rsp] before rsp moves */
        "popq %rdi\n"          /* exit status = the word the second push stored */
        "movq $60, %rax\n"
        "syscall\n");
}
