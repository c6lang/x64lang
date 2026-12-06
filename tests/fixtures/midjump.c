/* SPDX-License-Identifier: MIT */
/* tests/fixtures/midjump.c — a direct jump into a valid instruction boundary in
 * the middle of a sized function, the hot/cold split shape gcc/ld produce.
 *
 * `midjump_entry` is a one-instruction function whose only job is to jump to
 * `midjump_target+6`. That address is the second instruction of
 * `midjump_target`: the 5-byte `mov $0x7fffffff,%eax` before it is the cold
 * prologue that must NOT run. The mid block sets eax to 42 and returns, so the
 * native run exits 42. The lifter must seed `midjump_target+6` as its own
 * function entry, bounded by `midjump_target`'s st_value + st_size, emit it as
 * a separate lifted function, put its address in the dispatcher, and keep the
 * `ret` semantics: the tail jump becomes call + ret, and the mid block's `ret`
 * returns to the caller of `midjump_entry`.
 *
 * The exit status is the whole check: 42 means the skipped prologue was not
 * executed and the mid block returned normally. Native and lifted runs must
 * agree.
 *
 * The invalid sibling tests/fixtures/midjump_bad.c jumps two bytes into the
 * first instruction instead; that target is not a boundary and must stay a
 * hard error with the exact address and bytes.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl midjump_entry\n"
    ".type midjump_entry,@function\n"
    "midjump_entry:\n"
    "  jmp 1f\n"
    ".size midjump_entry, . - midjump_entry\n"
    ".globl midjump_target\n"
    ".type midjump_target,@function\n"
    "midjump_target:\n"
    "  mov $0x7fffffff, %eax\n"
    "  nop\n"
    "1:\n"
    "  mov $42, %eax\n"
    "  ret\n"
    ".size midjump_target, . - midjump_target\n"
);

extern void midjump_entry(void);

void _start(void)
{
    long rc;
    midjump_entry();
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"(42L)
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
