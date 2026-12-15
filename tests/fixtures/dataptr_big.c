/* SPDX-License-Identifier: MIT */
/* tests/fixtures/dataptr_big.c — an absolute function pointer in a .data
 * section larger than the old 16 MiB whole-section scan ceiling
 * (LF_MAX_DATA_SCAN).
 *
 * dp_helper is named by nothing but the 8-byte word dp_fp, which sits after
 * DP_PAD_BYTES (default 16 MiB + 0x2000) of .data padding, i.e. beyond the
 * old limit and past the first LF_DATA_SCAN_WINDOW boundary. The old scanner
 * skipped .data whole (in both the sized-symbol scan and the stripped scan),
 * dp_helper was never lifted, and the indirect call through dp_fp trapped
 * reason 4. The windowed scan finds the word and the direct module exits 37.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none ...
 * (the stripped variant is objcopy --strip-all of the same ELF)
 */
#ifndef DP_PAD_BYTES
#define DP_PAD_BYTES 16785408
#endif
#define DP_STR_(x) #x
#define DP_STR(x) DP_STR_(x)

__asm__(
    ".text\n"
    ".globl dp_helper\n"
    ".type dp_helper,@function\n"
    "dp_helper:\n"
    "  mov $37, %eax\n"
    "  ret\n"
    ".size dp_helper, . - dp_helper\n"
    ".section .data\n"
    ".align 8\n"
    ".Ldp_pad:\n"
    ".space " DP_STR(DP_PAD_BYTES) ", 0\n"
    ".globl dp_fp\n"
    ".type dp_fp,@object\n"
    ".size dp_fp, 8\n"
    "dp_fp:\n"
    "  .quad dp_helper\n"
    ".text\n"
);

extern long (*const dp_fp)(void);

void _start(void)
{
    long v = dp_fp();
    __asm__ volatile("syscall" : : "a"(60L), "D"(v) : "rcx", "r11", "memory");
    for (;;)
        ;
}
