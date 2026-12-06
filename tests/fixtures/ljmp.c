/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ljmp.c — setjmp/longjmp, i.e. a transfer into an *interior*
 * block of a function that is already on the stack.
 *
 * `setjmp` saves the guest stack pointer and the resume pc; `longjmp` restores
 * both and jumps. The target is therefore never a function entry: it is the
 * instruction after the setjmp call, a block *inside* the containing function,
 * reached with a %rsp the guest restored itself. A backend that can only enter a
 * lifted function at its entry cannot express that transfer, and the IR chain
 * and the direct backend must both resolve it or report the same reason-4 trap.
 *
 * No libc here: the four setjmp-family entry points are written in asm in this
 * image, in the layout glibc's __sigsetjmp uses (the six callee-saved registers,
 * the restored %rsp, the resume %rip). They carry the names the lifter's
 * setjmp-continuation rule looks for (`__setjmp`, `__sigsetjmp`), so the resume
 * site becomes a block leader by symbol *and*, in a stripped image, by the
 * jmp_buf shape they write.
 *
 * Three records, each of which only the interior entry can produce:
 *
 *   lj_direct  setjmp and longjmp in one function -- the continuation is an
 *              interior block of the function that is running.
 *   lj_nested  longjmp out of a nested call, resuming in its caller's interior.
 *   lj_sig     the sigsetjmp/siglongjmp pair (the second argument, a signal
 *              mask, is not modelled: nothing can deliver a signal here).
 *
 * The exit status is a checksum of the records, so a wrong resume address or a
 * broken frame moves a byte and the status together. The stored-rip table is its
 * own fixture (tests/fixtures/ljtab.c) because it is the one interior target no
 * frame is unwound for. */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;

struct jb {
    u64 rbx, rbp, r12, r13, r14, r15, rsp, rip;
};

__asm__(
    ".text\n"
    /* int __setjmp(struct jb *env): save the callee-saved set, the %rsp the
     * caller will have after this returns (lea 8(%rsp), i.e. past the return
     * address) and the resume pc itself. */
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
    /* int __sigsetjmp(struct jb *, int savemask): the mask is not modelled, so
     * the pair is the plain one. */
    ".globl __sigsetjmp\n"
    ".type __sigsetjmp,@function\n"
    "__sigsetjmp:\n"
    "  jmp __setjmp\n"
    ".size __sigsetjmp, . - __sigsetjmp\n"
    /* void __longjmp(struct jb *, int v): the value is the "return" value, 1
     * when the caller passed 0 (the architecture's rule), then the registers,
     * the stack and the pc. */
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
    ".globl siglongjmp\n"
    ".type siglongjmp,@function\n"
    "siglongjmp:\n"
    "  jmp __longjmp\n"
    ".size siglongjmp, . - siglongjmp\n"
);

extern int __setjmp(struct jb *) __attribute__((returns_twice));
extern int __sigsetjmp(struct jb *, int) __attribute__((returns_twice));
extern void __longjmp(struct jb *, int) __attribute__((noreturn));
extern void siglongjmp(struct jb *, int) __attribute__((noreturn));

static void put(const void *p, unsigned long n)
{
    long ret;
    __asm__ volatile ("syscall" : "=a"(ret)
        : "a"((long)SYS_write), "D"(1L), "S"(p), "d"((long)n)
        : "rcx", "r11", "memory");
    (void)ret;
}

static void hx16(u64 v, char *p)
{
    static const char hx[] = "0123456789abcdef";
    int i;
    for (i = 15; i >= 0; i--) {
        p[i] = hx[v & 15];
        v >>= 4;
    }
}

/* tag value */
static void rec(const char *tag, u64 v)
{
    char b[48];
    int n = 0;
    while (tag[n] != 0 && n < 15) {
        b[n] = tag[n];
        n++;
    }
    while (n < 16)
        b[n++] = ' ';
    b[16] = ' ';
    hx16(v, b + 17);
    b[33] = '\n';
    put(b, 34);
}

/* setjmp and longjmp in one function: the resume site is an interior block of
 * the frame that is running, and %rsp is the value the guest restored. */
__attribute__((noinline)) static u64 lj_direct(void)
{
    struct jb b;
    int v = __setjmp(&b);
    if (v == 0) {
        rec("direct:set", 1);
        __longjmp(&b, 7);
    }
    return (u64)v;
}

__attribute__((noinline)) static void lj_throw(struct jb *b, int v)
{
    __longjmp(b, v);
}

/* longjmp out of a nested call: two guest frames are unwound at once, and the
 * continuation is an interior block of the *caller*. */
__attribute__((noinline)) static u64 lj_nested(void)
{
    struct jb b;
    int v = __setjmp(&b);
    if (v == 0) {
        rec("nested:set", 2);
        lj_throw(&b, 9);
    }
    return (u64)v;
}

/* the sigsetjmp/siglongjmp pair */
__attribute__((noinline)) static u64 lj_sig(void)
{
    struct jb b;
    int v = __sigsetjmp(&b, 1);
    if (v == 0) {
        rec("sig:set", 3);
        siglongjmp(&b, 11);
    }
    return (u64)v;
}

void _start(void)
{
    u64 r1 = lj_direct();
    u64 r2 = lj_nested();
    u64 r3 = lj_sig();
    rec("direct", r1);
    rec("nested", r2);
    rec("sig", r3);
    int ok = r1 == 7 && r2 == 9 && r3 == 11;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 47 : 1))
                      : "rcx", "r11", "memory");
    for (;;)
        ;
}
