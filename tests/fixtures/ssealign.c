/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ssealign.c — the M6 alignment #GP path.
 *
 * `movdqa` requires a 16-byte aligned memory operand; an address that is 8 mod
 * 16 raises #GP(0), which Linux delivers as SIGSEGV, so a native run is
 * reported by the shell as 139 (128 + 11). The lifted program must report the
 * same cause through @__x64_trap with reason 6 ("misaligned SSE memory
 * operand") and exit 132, exactly like the hlt fixture does for reason 5.
 *
 * The address is computed at runtime (buf + 8) so the compiler cannot fold the
 * access or prove anything about it. buf itself is 16-byte aligned, which
 * keeps every *other* alignment requirement in this program satisfied; the
 * misaligned operand is the one instruction under test.
 *
 * With -DMISALIGNED_XORPD the same program uses `xorpd (%rax),%xmm0`. This is
 * the probed fact docs/semantics.md 2.13 records: unlike movups/movdqu, the
 * packed bitwise XOR's memory operand is a normal aligned m128 access, so the
 * same #GP(0) -> reason 6 path applies.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
static unsigned char buf[64] __attribute__((aligned(16)));

void _start(void)
{
#ifdef MISALIGNED_XORPD
    __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                      ".byte 0x66,0x0f,0x57,0x01"   /* xorpd 8(%rcx),%xmm0 */
                      :
                      : "c"((unsigned long)(buf + 8))
                      : "xmm0", "memory");
#elif defined(MISALIGNED_XORPS)
    __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                      ".byte 0x0f,0x57,0x01"       /* xorps 8(%rcx),%xmm0 */
                      :
                      : "c"((unsigned long)(buf + 8))
                      : "xmm0", "memory");
#else
    __asm__ volatile ("movdqa (%0), %%xmm0"
                      :
                      : "r"((unsigned long)(buf + 8))
                      : "xmm0", "memory");
#endif
    __builtin_unreachable();
}
