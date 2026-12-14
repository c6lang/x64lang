/* SPDX-License-Identifier: MIT */
/* tests/fixtures/prefixjcc.s -- a conditional branch inside one function jumps
 * over a single 0x66 legacy prefix byte to the following opcode byte. Discovery
 * accepts the target as a prefix-skipped mid-function entry; the block model
 * must treat it as an explained external call edge, not reject the containing
 * function for lacking an instruction boundary there.
 * build: gcc -nostdlib -static -no-pie -fno-pic -o prefixjcc prefixjcc.s */
.text
.globl _start
.type _start,@function
_start:
    xor %eax, %eax
    test %eax, %eax
    je 1f
    .byte 0x66
1:
    .byte 0x90
    mov $60, %eax
    xor %edi, %edi
    syscall
    hlt
.size _start, .-_start
