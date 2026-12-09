/* SPDX-License-Identifier: MIT */
/* tests/fixtures/extent.c -- a symbol whose st_size covers data, not code.
 *
 * Linux linkers lay string tables and jump tables inside .text, so a symbol's
 * declared size is an upper bound on its *code*, not a description of it.
 * OpenSSL's RC4_options is the shape that broke the apk lift: st_size 0xd0,
 * its reachable body ends with `repz ret` at +0x29, and the two option strings
 * start at +0x50. A linear decode of the declared range walks off the `ret`
 * and lands on the strings, which decode as *instructions* -- so "does any
 * branch point into the bytes that failed?" answers yes and the whole lift
 * dies at 0x1125fc6a (`66 6f` = "fo" of "for").
 *
 * This fixture is that shape, written out in asm so the byte layout is fixed:
 *
 *   extent_body:   lea .Lstr(%rip),%rax   ; the string's address is taken
 *                  cmp $7,%rdi            ; a real body with a real branch
 *                  jne 1f
 *                  inc %rax
 *              1:  ret
 *                  <padding that decodes as instructions>
 *   .Lstr:         "extent tail of data\0"      <- inside extent_body's size
 *   .size extent_body, . - extent_body
 *
 * `.Lstr` is a local label, so no symbol names it; the only reference is the
 * `lea` inside the body, which is exactly how a linker emits a string table.
 * The tail is:
 *
 *   - reachable only by falling off the `ret`, which never happens;
 *   - *not* the target of any branch (the `jne` goes backwards, into the body);
 *   - referenced by an address materialisation, which is what makes the naive
 *     "seed every code address a lifted instruction produces" rule manufacture
 *     a function entry in the middle of the string. The lift must refuse that:
 *     the bytes are data, so no entry may start there.
 *
 * The program prints two bytes from each half of the string (`aiof`), so a tail
 * that was dropped instead of carried as data shows up as a wrong byte or a
 * trap, and the run also proves the carve kept the address mapping.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none
 */
/* The cell extent_ptr stores the string address into. */
long extent_cell;

#define SYS_write 1
#define SYS_exit 60

__asm__(
    ".text\n"
    ".globl extent_body\n"
    ".type extent_body,@function\n"
    "extent_body:\n"
    "  lea .Lstr(%rip),%rax\n"
    "  cmp $7,%rdi\n"
    "  jne 1f\n"
    "  inc %rax\n"
    "1:\n"
    "  ret\n"
    /* The padding and the string are inside the symbol's size on purpose. The
     * int3-free padding decodes as `nop`-like bytes; the string itself decodes
     * as instructions, which is the trap for a linear walk. */
    "  .byte 0x90,0x90,0x90,0x90,0x90,0x90,0x90,0x90\n"
    ".Lstr:\n"
    "  .ascii \"extent tail of data\\0\"\n"
    ".size extent_body, . - extent_body\n"
    /* _start: extent_body(7) returns the string address *plus one* (the body's
     * own `inc` runs when rdi == 7), so the two writes below read .Lstr+8 and
     * .Lstr+12: "ai" then "of". The expected stdout is exactly `aiof` -- four
     * bytes of the string *inside the function's declared size*, printed by
     * code that never branches into them. */
    /* extent_ptr: the *other* way a linker names a string in .text -- an
     * immediate store of its address into a global cell (fnpsave's shape). The
     * lifter reads that as a static code pointer and would seed a function
     * entry at the string, which is the discovery half of this fixture: the
     * bytes are inside extent_body's declared size, so the entry must be
     * refused as "inside a data tail". */
    ".globl extent_ptr\n"
    ".type extent_ptr,@function\n"
    "extent_ptr:\n"
    "  movq $.Lstr, extent_cell(%rip)\n"
    "  ret\n"
    ".size extent_ptr, . - extent_ptr\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  call extent_ptr\n"
    "  mov $7,%rdi\n"
    "  call extent_body\n"
    /* %rax is .Lstr; byte 7 is 'a' of "tail", byte 11 the 'o' of "of". Print
     * both, so the test reads one byte from each half of the tail. */
    "  lea 7(%rax),%rsi\n"
    "  mov $2,%rdx\n"
    "  push %rax\n"
    "  call 2f\n"
    "  pop %rax\n"
    "  lea 11(%rax),%rsi\n"
    "  mov $2,%rdx\n"
    "  call 2f\n"
    "  mov $60,%rax\n"
    "  xor %rdi,%rdi\n"
    "  syscall\n"
    /* The write(2) helper: rsi/rdx set by the caller. */
    "2:\n"
    "  mov $1,%rax\n"
    "  mov $1,%rdi\n"
    "  syscall\n"
    "  ret\n"
    ".size _start, . - _start\n"
);
