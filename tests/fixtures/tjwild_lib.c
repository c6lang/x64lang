/* SPDX-License-Identifier: MIT */
/* tests/fixtures/tjwild_lib.c -- a stripped DSO with a code rectangle no symbol
 * names, whose first instruction is a `call` to an address in no module image.
 *
 * This is the *second* half of the Chromium tail-jump story. The gate
 * (lf_synth_entry_gate) refuses a synthesised entry whose bytes a sized
 * STT_FUNC already owns, which is the libcap.so.2 shape tests/fixtures/
 * tjvet_lib.c pins. What it cannot refuse that way is an address in executable
 * bytes that *no* symbol claims: in a stripped image .dynsym is the only table,
 * so an unnamed code rectangle looks exactly like an unnamed function, and
 * discovery bounds a body for it (lf_synth_bounds).
 *
 * The Chromium survey then died one wall further on:
 *
 *     x64lang: /usr/lib/chromium/chromium: call target is not a lifted function
 *     entry at 0x000000001f48621d [e8 01 00 00 49]; outside every module image
 *
 * A direct `call` whose target is in no loaded image cannot be an edge of the
 * program: every real direct edge of a PIE/DSO lands inside an image. So the
 * instruction stream that produced it is data that decoded as instructions --
 * the same data-misread class as the libcap byte, one wall later, and the only
 * honest answer is the same: do not lift a body for it.
 *
 * `tjwild_blob` is that rectangle, and each property is load-bearing:
 *
 *   - it is *not* `.globl` and has no `.type`/`.size`, so `-s` leaves no row
 *     for it in .dynsym: the module cannot contradict the address, which is
 *     what makes it a synthesised body rather than a refused one;
 *   - its first instruction is `e8 01 00 00 49` -- a `call rel32` with
 *     displacement 0x49000001, which lands tens of megabytes above every
 *     image the linker can place (MODULE_BASE 0x10000000, slots of 16 MB);
 *   - it ends in `ret`, so the body has a terminator and the bounding walk
 *     accepts it: this fixture tests the *branch*, not a decode failure;
 *   - it sits at the start of .text, so its guest address is the module base
 *     plus .text's own address, which tests/insns.sh reads out of readelf
 *     instead of hardcoding.
 *
 * tjwild_host is the ordinary export that keeps the differential a real
 * two-module execution (a PLT call whose result the program checks). */

__asm__(
    ".text\n"
    ".p2align 4\n"
    /* No .globl, no .type, no .size: stripped, this address has no symbol. */
    "tjwild_blob:\n"
    /* call rel32 -> 0x1005 + 0x49000001, outside every module image. */
    "  .byte 0xe8, 0x01, 0x00, 0x00, 0x49\n"
    "  .byte 0xc3\n"                        /* ret */
    ".globl tjwild_host\n"
    ".type tjwild_host,@function\n"
    "tjwild_host:\n"
    "  lea 7(%rdi),%rax\n"
    "  ret\n"
    ".size tjwild_host, . - tjwild_host\n"
);
