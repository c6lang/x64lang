/* SPDX-License-Identifier: MIT */
/* reachable: only the entry-reachable set may be decoded (M1 fixture).
 *
 *   dead_sse   never called; its body is an SSE movdqa (66 0f 6f c0). The M1
 *              decoder rejects the 0x66 prefix, so a lifter that decoded every
 *              sized STT_FUNC symbol would fail here.
 *   live_path  called by _start: writes the message and returns the code 7.
 *   _start     calls live_path, then exits with its return value.
 *
 * dead_sse must still be a sized STT_FUNC symbol in .text (the test checks
 * with readelf before lifting), so the fixture proves the reachable-set rule
 * rather than a compiler that dropped the dead code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg[] = "reachable: live path only\n";

__attribute__((noinline, used, section(".text"))) long
dead_sse(long x)
{
    /* movdqa %xmm0,%xmm0 -- the 0x66 prefix is outside the M1 subset. */
    __asm__ volatile (".byte 0x66, 0x0f, 0x6f, 0xc0");
    return x + 1;
}

/* Reachable function: writes the message and returns the guest exit code. */
__attribute__((noinline)) long live_path(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(msg),
                        "d"((long)(sizeof(msg) - 1))
                      : "rcx", "r11", "memory");
    (void)ret;
    return 7;
}

void _start(void)
{
    long code = live_path();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
