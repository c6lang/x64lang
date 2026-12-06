/* SPDX-License-Identifier: MIT */
/* tests/fixtures/group7.c — the 0F 01 forms the fixed CPUID model does not have.
 *
 * The model CPU (docs/semantics.md 2.10) does not advertise RTM. For that
 * guest, xend (0F 01 D5) and xtest (0F 01 D6) are #UD, and the lifter must emit
 * the deterministic reason-3 trap rather than read host state or fake an answer.
 *
 * A native run is different by definition: this host may implement the
 * extension (the instruction executes), may expose it through CPUID while
 * the OS has not enabled it (SIGILL/SIGSEGV), or may not implement it at all.
 * tests/insns.sh therefore records the native status for information but only
 * asserts the lifted trap, using model_trap_check instead of trap_check.
 *
 * xgetbv (0F 01 D0) is not in this set: the model advertises XSAVE|OSXSAVE and
 * answers XCR0 = x87|SSE, so it has a value fixture of its own
 * (tests/fixtures/xgetbv.c) and a #GP fixture for a bad selector
 * (tests/fixtures/xgetbv_bad.c).
 *
 * -DUSE_XEND selects xend, -DUSE_XTEST selects xtest; the default is xend.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

void _start(void)
{
#if defined(USE_XTEST)
    __asm__ volatile(".byte 0x0f, 0x01, 0xd6" ::: "memory");
#else
    __asm__ volatile(".byte 0x0f, 0x01, 0xd5" ::: "memory");
#endif
    __asm__ volatile("syscall"
                     :
                     : "a"((long)SYS_exit), "D"(0L)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}