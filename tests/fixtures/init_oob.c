/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_oob.c — a .fini_array whose single slot names an
 * address outside every module image. The table itself is well-formed; the
 * entry must be refused when it is seeded, never guessed or read further.
 * Never executed.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
__asm__(
    ".section .fini_array,\"aw\",@fini_array\n"
    ".quad 0x10\n"
    ".previous\n"
);

void _start(void)
{
    for (;;)
        ;
}
