/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jtabs.c — an *absolute* jump table, the non-PIE switch shape.
 *
 *     mov    jtabs_table(%rip),%rax        (or lea + mov)
 *     mov    (%rax,%rdi,8),%rax
 *     jmp    *%rax
 *
 * with `.quad case` entries in .rodata. This differs from tests/fixtures/
 * jumptable.c (relative-32 offsets, nothing in the image names a case) in the
 * one way that made the lifter trap, and it is a *stripped* fixture, because
 * the trap is the stripped shape: the pointer scan
 * (lf_seed_stripped_pointers) reads every aligned 8-byte word of .rodata as a
 * code pointer, so each case label is registered as a *synthesised candidate
 * function entry* before the function that actually contains the label has
 * been lifted. The containing function's leader pass then records the same
 * address as one of its own basic blocks. (An unstripped image does not
 * reproduce it: lf_seed_data_refs only accepts a word that names a sized
 * STT_FUNC symbol, and these labels have none -- which is also true of the
 * stripped busybox.)
 *
 * Two records now exist for one address and only one of them can be right. A
 * `jmp *` pushes no return address, so the frame the dispatcher's entry-ABI
 * check looks for at a case label is the *enclosing function's* frame, never
 * the label's own: claiming the label as a function entry made @__x64_call
 * re-check the caller's frame at a mid-frame target and trap reason 8. That is
 * exactly how busybox's bc, dc, awk, find, hush, sort and stat died (addresses
 * 0x40e3d7, 0x40c3df, 0x49b265, 0x4a6697, 0x460826, 0x492419, 0x49300e).
 *
 * The fix is in the entry check, not in the seeding: an entry that the lift
 * only *guessed* (Func.cand — no direct branch and no export proved it) may be
 * a switch label, and a switch label is entered with the caller's frame
 * intact, so the check stands down for those. A `ret` still verifies the
 * return address (reason 8) and the dispatcher still reports an unknown target
 * (reason 4), so nothing is lost.
 *
 * The case labels carry no symbol (`.L` labels never reach .symtab), which is
 * the stripped-busybox shape: nothing but the table word names them. jtabs_mid
 * is index 2 and *must* run inside jtabs_switch's frame -- it adds to the
 * caller's accumulated value through a callee-saved register, so a wrong
 * interpretation of the entry (a fresh frame, or the enclosing function
 * restarting) changes the result rather than merely relocating the trap.
 *
 * _start sums the five transfers: 11 + 12 + 30 + 13 + 40 = 106.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none,
 * then objcopy --strip-all (see tests/run.sh).
 */
__asm__(
    ".text\n"
    ".globl jtabs_switch\n"
    ".type jtabs_switch,@function\n"
    "jtabs_switch:\n"
    "  lea jtabs_table(%rip), %r10\n"
    "  mov (%r10,%rdi,8), %rax\n"
    "  push %rbx\n"
    "  xor %ebx, %ebx\n"          /* the case labels run with this frame */
    "  jmp *%rax\n"
    ".Ljtabs_a:\n"                /* index 0 */
    "  mov $11, %eax\n"
    "  jmp .Ljtabs_done\n"
    ".Ljtabs_b:\n"                /* index 1 */
    "  mov $12, %eax\n"
    "  jmp .Ljtabs_done\n"
    ".Ljtabs_mid:\n"              /* index 2: reads the frame jtabs_switch set */
    "  add $7, %ebx\n"
    "  lea 23(%rbx), %eax\n"
    "  jmp .Ljtabs_done\n"
    ".Ljtabs_c:\n"                /* index 3 */
    "  mov $13, %eax\n"
    "  jmp .Ljtabs_done\n"
    ".Ljtabs_done:\n"
    "  pop %rbx\n"
    "  ret\n"
    ".size jtabs_switch, . - jtabs_switch\n"

    /* A second function whose table entries land in *its* body: the label is
     * an interior instruction of jtabs_tail, reached only through the table. */
    ".globl jtabs_tail\n"
    ".type jtabs_tail,@function\n"
    "jtabs_tail:\n"
    "  mov $1, %eax\n"
    "  nop\n"
    "  nop\n"
    ".Ljtabs_tail_hit:\n"
    "  mov $40, %eax\n"
    "  ret\n"
    ".size jtabs_tail, . - jtabs_tail\n"

    ".section .rodata\n"
    ".align 8\n"
    "jtabs_table:\n"
    "  .quad .Ljtabs_a\n"
    "  .quad .Ljtabs_b\n"
    "  .quad .Ljtabs_mid\n"
    "  .quad .Ljtabs_c\n"
    "jtabs_tail_table:\n"
    "  .quad .Ljtabs_tail_hit\n"
    ".text\n"
);

extern long jtabs_switch(long);
extern long jtabs_tail(void);

int _start(void)
{
    long sum = 0;
    sum += jtabs_switch(0);      /* 11 */
    sum += jtabs_switch(1);      /* 12 */
    sum += jtabs_switch(2);      /* 30 -- and only with jtabs_switch's frame */
    sum += jtabs_switch(3);      /* 13 */
    sum += jtabs_tail();         /* 40 */
    __asm__ volatile("syscall" : : "a"(60L), "D"(sum) : "rcx", "r11", "memory");
    for (;;)
        ;
}