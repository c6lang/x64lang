/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sseref.c — an instruction the direct backend cannot lower.
 *
 * The default backend is the direct wasm32 emitter, and an instruction outside
 * its subset is a hard error: exit != 0, "<input>: <addr> [<opcode bytes>]
 * <insn> unsupported by the direct backend" on stderr, and no output file
 * (README.md, "Default backend: direct wasm32"). This fixture makes that path
 * reachable in one instruction: d9 e8 is `fld1`, which the decoder models (the
 * IR chain lowers it through the x87 differential legs in tests/insns.sh) and
 * the direct lowering has no row for. x87 is the right choice for a fixture
 * that must keep failing: the direct backend is a wasm32 port with no FPU
 * stack, so this stays a refusal as the subset grows. The body is naked, so
 * the bytes are exactly the ones written here.
 */
__attribute__((naked)) void _start(void)
{
    __asm__ volatile(
        ".byte 0xd9, 0xe8\n"            /* fld1 */
        "mov $60, %eax\n"               /* exit(0) */
        "xor %edi, %edi\n"
        "syscall\n");
}
