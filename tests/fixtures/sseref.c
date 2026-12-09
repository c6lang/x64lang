/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sseref.c — an instruction the direct backend cannot lower.
 *
 * The default backend is the direct wasm32 emitter, and an instruction outside
 * its subset is a hard error: exit != 0, "<input>: <addr> [<opcode bytes>]
 * <insn> unsupported by the direct backend" on stderr, and no output file
 * (README.md, "Default backend: direct wasm32"). This fixture makes that path
 * reachable in one instruction: d9 f2 is `fptan`, which the decoder models
 * and the direct lowering has no row for, so it refuses it by address, opcode
 * bytes and the class name (`x87`). f2xm1 (d9 f0) used to be this fixture's
 * instruction, but d3-s4a-f2xm1 lowers it, and the x87 arithmetic, memory,
 * control-word and constant forms are lowered too; fptan is still in the
 * transcendental group the direct backend does not carry. The body is naked,
 * so the bytes are exactly the ones written here.
 */
__attribute__((naked)) void _start(void)
{
    __asm__ volatile(
        ".byte 0xd9, 0xf2\n"            /* fptan */
        "mov $60, %eax\n"               /* exit(0) */
        "xor %edi, %edi\n"
        "syscall\n");
}
