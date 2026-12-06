/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sseref.c — an SSE instruction the direct backend cannot lower.
 *
 * The default backend is the direct wasm32 emitter, and an instruction outside
 * its subset is a hard error: exit != 0, "<input>: <addr> [<opcode bytes>]
 * <insn> unsupported by the direct backend" on stderr, and no output file
 * (README.md, "Default backend: direct wasm32"). This fixture makes that path
 * reachable in one instruction: 0f 57 c0 is `xorps %xmm0,%xmm0`, which the
 * decoder models (the IR chain lowers it, tests/insns.sh's SSE differential)
 * and the direct lowering has no row for. The body is naked, so the bytes are
 * exactly the ones written here.
 */
__attribute__((naked)) void _start(void)
{
    __asm__ volatile(
        ".byte 0x0f, 0x57, 0xc0\n"      /* xorps %xmm0, %xmm0 */
        "mov $60, %eax\n"               /* exit(0) */
        "xor %edi, %edi\n"
        "syscall\n");
}
