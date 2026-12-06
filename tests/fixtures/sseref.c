/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sseref.c — an instruction the direct backend cannot lower.
 *
 * The default backend is the direct wasm32 emitter, and an instruction outside
 * its subset is a hard error: exit != 0, "<input>: <addr> [<opcode bytes>]
 * <insn> unsupported by the direct backend" on stderr, and no output file
 * (README.md, "Default backend: direct wasm32"). This fixture makes that path
 * reachable in one instruction: d9 f0 is `f2xm1`, which the decoder models
 * (the IR chain lowers it through the x87 differential legs in tests/insns.sh)
 * and the direct lowering refuses by name: 2^x-1 needs an exact 80-bit
 * transcendental this wasm32 model does not carry. The x87 arithmetic, memory,
 * control-word and constant forms *are* lowered now, so the fixture uses the
 * transcendental group, which stays a refusal as the subset grows. The body is
 * naked, so the bytes are exactly the ones written here.
 */
__attribute__((naked)) void _start(void)
{
    __asm__ volatile(
        ".byte 0xd9, 0xf0\n"            /* f2xm1 */
        "mov $60, %eax\n"               /* exit(0) */
        "xor %edi, %edi\n"
        "syscall\n");
}
