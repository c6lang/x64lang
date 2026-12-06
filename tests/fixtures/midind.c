/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midind.c — an indirect jump and an indirect call whose target
 * is a basic block inside the same function, not its symbol entry.
 *
 * This is the shape a compiler switch table produces: gcc emits
 * `lea table(%rip),%rsi; movslq (%rsi,%rdx,4),%rdx; add %rsi,%rdx; jmp *%rdx`
 * and the table holds the addresses of blocks in the middle of the containing
 * function (uya-agent's __libc_start_main has exactly that at 0x85b54f, with
 * the default block at __libc_start_main+0xffa). The dispatcher therefore has
 * to know every block-level entry, not only symbol entries: it stores the
 * target in %st.rip, calls the containing function, and the function's entry
 * switch resumes at the matching guest label.
 *
 * `midind_jump` jumps through %rax to a block that sets eax = 21 and returns.
 * `midind_call` calls through %rdx a block that sets r8d = 1 and returns; the
 * caller then adds 1 to its own eax = 41, so a normal return proves both the
 * mid block ran and control came back after the call. `_start` exits 42 only
 * when both paths ran and no skipped prologue executed.
 *
 * The targets are block leaders even without a direct branch naming them: the
 * unconditional indirect jump ends its block, and the `ud2` in front of the
 * call target ends the one before it, so lf_mark_leaders marks both labels.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midind_jump\n"
    ".type midind_jump,@function\n"
    "midind_jump:\n"
    "  lea midind_jump_target(%rip), %rax\n"
    "  jmp *%rax\n"
    "  ud2\n"
    ".globl midind_jump_target\n"
    ".type midind_jump_target,@notype\n"
    "midind_jump_target:\n"
    "  mov $21, %eax\n"
    "  ret\n"
    ".size midind_jump, . - midind_jump\n"

    ".globl midind_call\n"
    ".type midind_call,@function\n"
    "midind_call:\n"
    "  mov $41, %eax\n"
    "  lea midind_call_target(%rip), %rdx\n"
    "  call *%rdx\n"
    "  add $1, %eax\n"
    "  ret\n"
    "  ud2\n"
    ".globl midind_call_target\n"
    ".type midind_call_target,@notype\n"
    "midind_call_target:\n"
    "  mov $1, %r8d\n"
    "  ret\n"
    ".size midind_call, . - midind_call\n"
);

extern int midind_jump(void);
extern int midind_call(void);

void _start(void)
{
    long rc;
    int a = midind_jump();
    int b = midind_call();
    int ok = a == 21 && b == 42;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
