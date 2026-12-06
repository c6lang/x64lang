/* SPDX-License-Identifier: MIT */
/* tests/fixtures/setjmp.c — setjmp/longjmp continuation fixture.
 *
 * A setjmp-family call returns twice: once normally at the instruction after
 * the call, and once through longjmp, which restores the saved guest stack and
 * jumps back to that same continuation address. The lifter must therefore make
 * the continuation a block leader and a dispatcher case; otherwise the
 * longjmp target is not in the lifted CFG and the runtime traps reason 4.
 *
 * No libc here: __setjmp is an ordinary sized function in this image and the
 * global label setjmp_cont names the exact continuation address, so the test
 * never has to guess an instruction encoding.
 */

static volatile long sink;

int __setjmp(void *env)
{
    (void)env;
    return 0;
}

__attribute__((noinline)) int plain_call(void)
{
    return 1;
}

void _start(void)
{
    sink = 1;
    __asm__ volatile ("call __setjmp\n"
                      ".globl setjmp_cont\n"
                      "setjmp_cont:\n"
                      ::: "memory");
    __asm__ volatile ("call plain_call\n"
                      ".globl plain_cont\n"
                      "plain_cont:\n"
                      ::: "memory");
    sink = 2;
    __asm__ volatile ("mov $60, %%rax\n"
                      "xor %%rdi, %%rdi\n"
                      "syscall\n"
                      ::: "memory");
    for (;;) {
    }
}
