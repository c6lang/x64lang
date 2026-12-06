/* SPDX-License-Identifier: MIT */
/* tests/fixtures/fini_bad.c — a zero-sized .fini entry whose end cannot be
 * verified.
 *
 * The narrow zero-sized rule only accepts `.init`/`.fini` entries it can bound
 * by decoding to an architectural terminator (ret/ret imm/hlt) inside the
 * section. This fixture keeps the crt shape but fills `.fini` with nops and no
 * terminator, so the lift must hard-error ("has no ret/hlt before the section
 * bound") instead of inventing a size or lifting into whatever follows the
 * section.
 *
 * Never executed: the fixture exists to be refused.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
__asm__(
    ".section .fini,\"ax\",@progbits\n"
    ".globl _fini\n"
    ".type _fini,@function\n"
    "_fini:\n"
    "  nop\n"
    "  nop\n"
    ".size _fini, 0\n"
    ".previous\n"
);

extern void _fini(void);

void _start(void)
{
    _fini();
    for (;;)
        ;
}
