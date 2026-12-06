/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_many.c — a well-formed .init_array with more entries
 * than LF_INITFN_MAX (128). The lifter must reject it at the documented table
 * bound instead of growing an unbounded array. Never executed.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
__asm__(
    ".text\n"
    ".globl init_stub\n"
    ".type init_stub,@function\n"
    "init_stub:\n"
    "  ret\n"
    ".size init_stub, 0\n"
    ".section .init_array,\"aw\",@init_array\n"
    ".rept 129\n"
    ".quad init_stub\n"
    ".endr\n"
    ".previous\n"
);

void _start(void)
{
    for (;;)
        ;
}
