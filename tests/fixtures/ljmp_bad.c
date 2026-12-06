/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ljmp_bad.c — a longjmp to an address that is in no lifted
 * block at all: the jmp_buf's saved pc is zeroed before the transfer.
 *
 * This is the honest half of interior re-entry. A resume pc that names a block
 * inside a function must work (tests/fixtures/ljmp.c); a resume pc that names
 * nothing must still be a reason-4 trap at that address, not a silent jump to
 * the entry of whatever function happens to be nearby and not a wrong block.
 * The native run takes the same jump and dies on the unmapped page zero, so both
 * sides fail at address zero. */
#define SYS_exit 60

typedef unsigned long long u64;

struct jb {
    u64 rbx, rbp, r12, r13, r14, r15, rsp, rip;
};

__asm__(
    ".text\n"
    ".globl __setjmp\n"
    ".type __setjmp,@function\n"
    "__setjmp:\n"
    "  mov %rbx, 0(%rdi)\n"
    "  mov %rbp, 8(%rdi)\n"
    "  mov %r12, 16(%rdi)\n"
    "  mov %r13, 24(%rdi)\n"
    "  mov %r14, 32(%rdi)\n"
    "  mov %r15, 40(%rdi)\n"
    "  lea 8(%rsp), %rax\n"
    "  mov %rax, 48(%rdi)\n"
    "  mov (%rsp), %rax\n"
    "  mov %rax, 56(%rdi)\n"
    "  xor %eax, %eax\n"
    "  ret\n"
    ".size __setjmp, . - __setjmp\n"
    ".globl __longjmp\n"
    ".type __longjmp,@function\n"
    "__longjmp:\n"
    "  mov %rsi, %rax\n"
    "  test %rax, %rax\n"
    "  jne 1f\n"
    "  mov $1, %rax\n"
    "1:\n"
    "  mov 0(%rdi), %rbx\n"
    "  mov 8(%rdi), %rbp\n"
    "  mov 16(%rdi), %r12\n"
    "  mov 24(%rdi), %r13\n"
    "  mov 32(%rdi), %r14\n"
    "  mov 40(%rdi), %r15\n"
    "  mov 48(%rdi), %rsp\n"
    "  jmp *56(%rdi)\n"
    ".size __longjmp, . - __longjmp\n"
);

extern int __setjmp(struct jb *) __attribute__((returns_twice));
extern void __longjmp(struct jb *, int) __attribute__((noreturn));

void _start(void)
{
    struct jb b;
    if (__setjmp(&b) == 0) {
        /* The pc a real longjmp would resume at is the instruction after the
         * call; zero it, so the transfer names no address the program has. */
        b.rip = 0;
        __longjmp(&b, 5);
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)1)
                      : "rcx", "r11", "memory");
    for (;;)
        ;
}
