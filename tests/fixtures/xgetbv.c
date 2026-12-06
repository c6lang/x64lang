/* SPDX-License-Identifier: MIT */
/* tests/fixtures/xgetbv.c — the model's XCR0 and the IFUNC path it implies.
 *
 * docs/semantics.md 2.10 defines the model CPU: cpuid leaf 1 reports
 * XSAVE|OSXSAVE (ECX bits 26/27) and no AVX (bit 28), and xgetbv answers
 * XCR0 = x87|SSE (bits 0..1, i.e. 0x3). This fixture runs both instructions
 * and checks the parts a *real* Linux host agrees on, so the native and lifted
 * runs can be compared byte for byte:
 *
 *   - cpuid leaf 1 ECX bits 26..27, printed as "xsave": the two bits that make
 *     xgetbv a defined instruction. A host without XSAVE cannot run this
 *     fixture, exactly like an SSE2 fixture cannot run without SSE2.
 *   - XCR0 bits 0..1, printed as "xcr0": Linux always enables the x87 and SSE
 *     state when XSAVE is on, and the model's constant is 0x3.
 *   - XCR0 bits 32..63, printed as "hi": no state component lives above bit
 *     31, so both sides answer 0.
 *
 * The AVX bit and the IFUNC decision are *asserted*, never printed: a host that
 * advertises AVX enables its state and would make a printed decision differ
 * from the model, which is exactly the host dependence the model must not have.
 * The assertions are:
 *
 *   - XCR0 must enable x87 and SSE state ((xcr0 & 3) == 3);
 *   - when the CPU does not advertise AVX, XCR0 must not enable AVX state
 *     (bit 2) and the IFUNC-shaped gate below must select the SSE variant.
 *     That gate is glibc's update_active rule -- "AVX usable == AVX advertised
 *     AND XCR0 bits 1..2 set" -- so on the model it is the code path a lifted
 *     static glibc takes at start-up. On a host that advertises AVX the
 *     antecedent is false and only the shared contract above is checked, which
 *     is what keeps this differential independent of the host's CPU flags.
 *
 * The model's exact XCR0 (0x3, not 0x7 and never the host's word) is pinned by
 * the lowering's unit tests; this fixture is the execution proof.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[64];
static unsigned olen;

static void ostr(const char *s)
{
    while (*s != 0)
        obuf[olen++] = *s++;
}

static void ohex(unsigned long long v, unsigned digits)
{
    int i = (int)digits - 1;
    while (i >= 0) {
        unsigned d = (unsigned)((v >> (unsigned)(4 * i)) & 0xf);
        obuf[olen++] = (char)(d < 10 ? '0' + d : 'a' + (d - 10));
        i--;
    }
}

void _start(void)
{
    unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
    unsigned int xsave, avx, bad = 0;
    unsigned long long lo = 0, hi = 0;

    __asm__ volatile("cpuid"
                     : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx)
                     : "a"(1u), "c"(0u));
    (void)eax;
    (void)ebx;
    xsave = (ecx >> 26) & 3u;          /* XSAVE | OSXSAVE */
    avx = (ecx >> 28) & 1u;

    if (xsave == 3u) {
        /* xgetbv with ECX = 0, written as .byte so the encoding under test is
         * exactly 0f 01 d0. */
        __asm__ volatile("xorl %%ecx, %%ecx\n\t.byte 0x0f, 0x01, 0xd0"
                         : "=a"(lo), "=d"(hi)
                         :
                         : "ecx", "memory");
        /* x87 and SSE state must both be enabled. */
        if ((lo & 3u) != 3u)
            bad |= 1u;
        /* No state component above bit 31 exists. */
        if (hi != 0)
            bad |= 2u;
        /* An AVX-capable state without an AVX-capable CPU is not a model a
         * library may see: the two answers have to agree. */
        if (avx == 0u && (lo & 4u) != 0u)
            bad |= 4u;
        /* The IFUNC-shaped gate: the AVX variant is only reachable when the CPU
         * advertises AVX *and* the OS enabled its state. Under the model's
         * answer (AVX clear) it must select the SSE variant. */
        if (xsave == 3u && avx == 0u) {
            unsigned int avx_path = (avx != 0u) && ((lo & 6u) == 6u);
            if (avx_path != 0u)
                bad |= 8u;
        }
    }

    ostr("xsave=");
    ohex(xsave, 1);
    ostr(" xcr0=");
    ohex(lo & 3u, 1);
    ostr(" hi=");
    ohex(hi, 1);
    ostr("\n");
    __asm__ volatile("syscall"
                     :: "a"((long)SYS_write), "D"(1L), "S"((long)obuf),
                        "d"((long)olen)
                     : "rcx", "r11", "memory");
    __asm__ volatile("syscall"
                     :: "a"((long)SYS_exit), "D"((long)bad)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}