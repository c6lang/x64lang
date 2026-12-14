/* SPDX-License-Identifier: MIT */
/* tests/fixtures/tjvet_lib.c -- a stripped DSO whose own symbol table says "no
 * instruction starts here", at the byte tests/fixtures/tjvet_main.c names.
 *
 * This is the libcap.so.2 half of the shape that stopped the Chromium survey.
 * Chromium's allocator shim materialises the 32-bit constant 0x6df0e708 (`mov
 * $0x6df0e708,%eax` at chromium+0x3c38ca8), and in the linked program that
 * number is also the *guest* address of libcap.so.2+0x4708 -- not an entry of
 * anything, but the second byte of `cap_prctlw`'s `call __errno_location@plt`
 * displacement:
 *
 *     4702: e9 f9 eb ff ff    jmp    3300 <prctl@plt>
 *     4707: e8 64 e9 ff ff    call   3070 <__errno_location@plt>
 *     470c: f7 db             neg    %ebx
 *
 * Because libcap is stripped, no symbol vouched for the callee, so discovery
 * synthesised an entry at exactly that byte. The synthetic body decoded
 * `64 e9 ff ff f7 db` as `gs jmp rel32` to an address 604 MB below the module,
 * and the survey died on the tail jump of a function the image does not have:
 *
 *     x64lang: /usr/lib/chromium/chromium: tail jump target is not a lifted
 *     function entry at 0x000000006df0e708 [64 e9 ff ff f7 db]
 *
 * `tjvet_host` is the same trap with the same two properties, and each one is
 * load-bearing:
 *
 *   - it is a *sized STT_FUNC in .dynsym* (8 bytes, `.globl` so `-s` keeps the
 *     row), which is what lets the module contradict the address at all: a
 *     stripped image has no .symtab, so .dynsym is the table x64.elf reads;
 *   - its first instruction is 5 bytes wide (`b8 64 e9 ff ff`, `mov
 *     $0xffffe964,%eax`), so the byte at tjvet_host+1 -- the one the program
 *     names -- lies inside it. It is not a prefix-skipped boundary either: the
 *     byte at tjvet_host+0 is the opcode, not a legacy prefix.
 *
 * The named byte spells `64 e9 ff ff f7 db` for the same reason libcap's does:
 * those are the operand bytes of the instruction that covers them, and an
 * operand of a `mov imm32` is as free to be `64 e9 ff ff` as a displacement is.
 *
 * tjvet_host is *called* by the program (through its PLT stub, like every export
 * of a DSO), so the real entry at 0x1000 is lifted and executed on all three
 * paths even though the entry at 0x1001 is refused. Its body is exactly the
 * libcap shape -- the `mov imm32` the named byte sits in, then `neg %ebx` -- so
 * the same bytes are simultaneously a legitimate function and a refused
 * mid-instruction address. tjvet_add is the ordinary cross-module callee that
 * keeps the differential a real two-module execution. */

__asm__(
    ".text\n"
    ".globl tjvet_host\n"
    ".type tjvet_host,@function\n"
    "tjvet_host:\n"
    /* mov $0xffffe964,%eax -- five bytes, and the immediate's first byte is the
     * address the program materialises. The value is not a pointer: it is what
     * falls out of putting `64 e9 ff ff` where an imm32 goes. */
    "  .byte 0xb8, 0x64, 0xe9, 0xff, 0xff\n"
    "  .byte 0xf7, 0xdb\n"                  /* neg %ebx (libcap's next insn) */
    "  .byte 0xc3\n"                        /* ret */
    ".size tjvet_host, . - tjvet_host\n"
    ".globl tjvet_add\n"
    ".type tjvet_add,@function\n"
    "tjvet_add:\n"
    "  lea (%rdi,%rsi,1),%rax\n"
    "  ret\n"
    ".size tjvet_add, . - tjvet_add\n"
);
