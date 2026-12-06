/* SPDX-License-Identifier: MIT */
/* tests/fixtures/rdtsclink.c — the lifted rdtsc must be the runtime's
 * monotonic clock (docs/semantics.md 2.14), checked value-for-value.
 *
 * This fixture is deliberately *not* differential: on hardware RDTSC counts
 * TSC ticks since boot, while the model counts monotonic nanoseconds since the
 * lifted process started, so the two backends cannot print the same number.
 * What this test pins instead is the exact 64-bit value and its EDX:EAX split
 * on the lifted side: a pair of CLOCK_MONOTONIC readings brackets the RDTSC
 * reading, with a small tolerance. If the halves were swapped, sign-extended,
 * recombined in the wrong order, or taken from a different clock, the combined
 * value could not land in that window (the error would be on the order of
 * 2^32 ns inside a window of a few microseconds).
 *
 * It prints 1/0 for each property and exits 0 only if all are true; the
 * harness runs the lifted binary and requires that exit code, so this file is
 * never built natively.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60
#define SYS_clock_gettime 228
#define CLOCK_MONOTONIC 1

static char obuf[128];
static unsigned int olen = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void obool(const char *name, int v)
{
    while (*name != 0) {
        obuf[olen] = *name;
        olen = olen + 1;
        name = name + 1;
    }
    obuf[olen] = '=';
    olen = olen + 1;
    obuf[olen] = (char)(v ? '1' : '0');
    olen = olen + 1;
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* The guest's own CLOCK_MONOTONIC, in nanoseconds. */
static long now_ns(void)
{
    long ts[2] = {0, 0};
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_clock_gettime), "D"((long)CLOCK_MONOTONIC),
                        "S"(ts)
                      : "rcx", "r11", "memory");
    (void)ret;
    return ts[0] * 1000000000L + ts[1];
}

int _start(void)
{
    int ok = 1;
    unsigned long prev = 0;
    int round = 0;
    while (round < 2) {
        long before = now_ns();
        unsigned long lo = 0, hi = 0;
        __asm__ volatile (".byte 0x0f,0x31" : "=a"(lo), "=d"(hi));
        long after = now_ns();
        unsigned long v = (hi << 32) | lo;
        /* 1 ms of slack for the host call boundaries; swapped halves would be
         * off by about 2^32 ns, six orders of magnitude outside this window.
         * The two comparisons are written as unsigned distances so the C
         * lowering does not need a signed greater-than condition: `v < b`
         * wraps to a huge distance and the other direction stays tiny. */
        int v_after_b = v - (unsigned long)before <= 1000000UL
                        || (unsigned long)before - v <= 1000000UL;
        int v_before_a = (unsigned long)after - v <= 1000000UL
                         || v - (unsigned long)after <= 1000000UL;
        int in_window = v_after_b && v_before_a;
        int mono = ((v - prev) >> 63) == 0 || round == 0;
        if (!in_window || !mono)
            ok = 0;
        obool("window", in_window);
        obool("mono", mono);
        prev = v;
        round = round + 1;
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 0 : 1))
                      : "rcx", "r11", "memory");
    return 0;
}
