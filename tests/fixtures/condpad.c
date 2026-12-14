/* SPDX-License-Identifier: MIT */
/* tests/fixtures/condpad.c — the glibc checked-memory-wrapper shape that
 * Chromium's libc.so.6 hits at 0xa3ac0:
 *
 *     0xa3ac0: 48 39 d1        cmp %rdx,%rcx
 *     0xa3ac3: 0f 82 b7 4d 07 00  jb __chk_fail
 *     0xa3ac9: 66 66 2e 0f 1f 84 00 00 00 00 00   (x5, 0x37 bytes)
 *     0xa3b00: <next function entry>
 *
 * The 9-byte wrapper is a complete sized symbol, so its terminal `jb` leaves
 * the function on BOTH edges: taken jumps to __chk_fail, and the untaken edge
 * falls through five 11-byte NOPs into the next lifted entry. The lifter must
 * resolve that fall-through to the next entry, and the direct backend must
 * turn it into a tail call just like the IR chain's conditional tail call.
 *
 * The padding bytes are exactly the five libc NOPs, so the old 16-byte
 * lf_padding_entry bound fails here and the 4 KiB bound succeeds.
 *
 * exit 42 means: entry(1,2) took `jb` -> condpad_fail returns 99; entry(2,1)
 * fell through the padding -> condpad_next returns 42; direct call to
 * condpad_next returns 42. Native and lifted agree only if both edges survive.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    ".globl condpad_entry\n"
    ".type condpad_entry,@function\n"
    "condpad_entry:\n"
    "  cmp %esi, %edi\n"
    "  jb condpad_fail\n"
    ".size condpad_entry, . - condpad_entry\n"
    /* The exact 0x37 bytes libc.so.6 places between 0xa3ac9 and 0xa3b00. */
    ".byte 0x66,0x66,0x2e,0x0f,0x1f,0x84,0x00,0x00,0x00,0x00,0x00\n"
    ".byte 0x66,0x66,0x2e,0x0f,0x1f,0x84,0x00,0x00,0x00,0x00,0x00\n"
    ".byte 0x66,0x66,0x2e,0x0f,0x1f,0x84,0x00,0x00,0x00,0x00,0x00\n"
    ".byte 0x66,0x66,0x2e,0x0f,0x1f,0x84,0x00,0x00,0x00,0x00,0x00\n"
    ".byte 0x66,0x66,0x2e,0x0f,0x1f,0x84,0x00,0x00,0x00,0x00,0x00\n"
    ".globl condpad_next\n"
    ".type condpad_next,@function\n"
    "condpad_next:\n"
    "  mov $42, %eax\n"
    "  ret\n"
    ".size condpad_next, . - condpad_next\n"
    ".globl condpad_fail\n"
    ".type condpad_fail,@function\n"
    "condpad_fail:\n"
    "  mov $99, %eax\n"
    "  ret\n"
    ".size condpad_fail, . - condpad_fail\n"
);

extern int condpad_entry(int a, int b);
extern int condpad_next(void);

void _start(void)
{
    long rc;
    int a = condpad_entry(1, 2); /* jb taken -> condpad_fail: 99 */
    int b = condpad_entry(2, 1); /* fall-through -> condpad_next: 42 */
    int c = condpad_next();      /* keeps condpad_next a direct entry too */
    int ok = a == 99 && b == 42 && c == 42;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
