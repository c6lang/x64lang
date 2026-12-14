/* SPDX-License-Identifier: MIT */
/* tests/fixtures/skip0tail.s -- a direct tail jump to a skipped function whose
 * body could not be bounded. The target starts with an SSSE3/SSE4 0f 3a
 * encoding, so discovery records a size-0 skip row at it; with
 * --skip-undecodable --lift-all the caller's tail jump must lower to the
 * reason-4 trap path instead of failing the emitter's address lookup.
 * build: gcc -nostdlib -static -no-pie -fno-pic -o skip0tail skip0tail.s */
.text
.globl skip0_caller
.type skip0_caller,@function
skip0_caller:
    jmp skip0_hole_target
.size skip0_caller, .-skip0_caller

.p2align 4
/* No symbol and no function extent at the target: only the branch target
 * seeds it, so its skip row has size 0. */
skip0_hole_target:
    .byte 0x0f, 0x3a, 0x44, 0xc2, 0x00
    ret

.text
.globl _start
.type _start,@function
_start:
    cmpq $777, (%rsp)
    jne 1f
    call skip0_caller
1:
    mov $60, %eax
    xor %edi, %edi
    syscall
    hlt
.size _start, .-_start
