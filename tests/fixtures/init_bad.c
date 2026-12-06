/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_bad.c — a malformed .init_array whose size is not a
 * multiple of the 8-byte entry size. The lifter must refuse the table with a
 * deterministic diagnostic and must not read a partial slot. Never executed;
 * the fixture exists to be refused.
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
    ".quad init_stub\n"
    ".byte 0, 0, 0, 0\n"
    ".previous\n"
);

void _start(void)
{
    for (;;)
        ;
}
