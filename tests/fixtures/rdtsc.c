/* SPDX-License-Identifier: MIT */
/* tests/fixtures/rdtsc.c — rdtsc (0f 31) properties, on real hardware.
 *
 * The native binary and the lifted program cannot print the same *value*:
 * hardware counts TSC ticks (a ~GHz rate since boot) and the lifter's model
 * counts monotonic nanoseconds (docs/semantics.md 2.14). They can and must
 * print the same *properties*, so every line below is a 1/0 derived from the
 * values rather than a value:
 *
 *   mono  the combined EDX:EAX counter never decreases across three reads;
 *   small the delta between two reads straddles no 2^32 boundary significantly
 *         (it is far below 2^32), so the low half was not swapped with the
 *         high half for a rate-of-change test;
 *   dhi   (u32)(hi2 - hi1) <= 1, i.e. the high half did not absorb the elapsed
 *         time: a swapped EDX/EAX split would show millions of ticks here;
 *   dlo   (u32)(lo2 - lo1) >= 1000, i.e. EAX really is a live counter and not
 *         an untouched seed;
 *   edxw  both reads overwrite a seeded EDX, which pins "EDX is written" and
 *         "EAX is written" better than any timing assumption: a mis-split that
 *         only writes one half keeps the seed visible.
 *
 * EDX is seeded through the "+d" operand, so the value lives in the register
 * the instruction overwrites and no extra mov can be optimised away.
 *
 * The spin loop is long enough that even a heavily throttled host advances
 * thousands of ticks, so `dlo` is a real assertion, not a coin flip.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

static char obuf[256];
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

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void obool(const char *name, int v)
{
    ostr(name);
    obuf[olen] = '=';
    olen = olen + 1;
    obuf[olen] = (char)(v ? '1' : '0');
    olen = olen + 1;
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- the instruction ----------------------------------------------------- */

/* RDX is seeded; RDTSC must overwrite it. EAX is a plain output. */
static void rdtsc_seeded(unsigned long *lo, unsigned long *hi)
{
    unsigned long seed = 0x7fffffffUL;
    unsigned long eax = 0;
    __asm__ volatile (".byte 0x0f,0x31" : "=a"(eax), "+d"(seed));
    *lo = eax;
    *hi = seed;
}

static void rdtsc_plain(unsigned long *lo, unsigned long *hi)
{
    unsigned long eax = 0;
    unsigned long edx = 0;
    __asm__ volatile (".byte 0x0f,0x31" : "=a"(eax), "=d"(edx));
    *lo = eax;
    *hi = edx;
}

static volatile unsigned long spin = 0;

static void delay(void)
{
    unsigned long i = 0;
    while (i < 4000000UL) {
        spin = spin + 1;
        i = i + 1;
    }
}

int _start(void)
{
    unsigned long lo1 = 0, hi1 = 0;
    unsigned long lo2 = 0, hi2 = 0;
    unsigned long lo3 = 0, hi3 = 0;

    rdtsc_seeded(&lo1, &hi1);
    delay();
    rdtsc_seeded(&lo2, &hi2);
    delay();
    rdtsc_plain(&lo3, &hi3);

    unsigned long t1 = (hi1 << 32) | lo1;
    unsigned long t2 = (hi2 << 32) | lo2;
    unsigned long t3 = (hi3 << 32) | lo3;
    unsigned int dlo = (unsigned int)(lo2 - lo1);
    unsigned int dhi = (unsigned int)(hi2 - hi1);

    int mono = (t2 >= t1) && (t3 >= t2);
    int small = (unsigned long)(t2 - t1) < 0x100000000UL
                && (unsigned long)(t3 - t2) < 0x100000000UL;
    int hi_ok = dhi <= 1;
    int lo_ok = dlo >= 1000;
    int edx_written = hi1 != 0x7fffffffUL && hi2 != 0x7fffffffUL;

    obool("mono", mono);
    obool("small", small);
    obool("dhi", hi_ok);
    obool("dlo", lo_ok);
    obool("edxw", edx_written);
    oflush();

    int ok = mono && small && hi_ok && lo_ok && edx_written;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 0 : 1))
                      : "rcx", "r11", "memory");
    return 0;
}
