/* SPDX-License-Identifier: MIT */
/* tests/fixtures/cpuid.c — print the CPUID leaves the guest model answers.
 *
 * Native and lifted runs deliberately differ here: the lifter is the virtual
 * CPU, and docs/semantics.md 2.10 defines a fixed SSE2-only baseline so the
 * same input lifts to the same IR on every host. The acceptance leg therefore
 * compares the *lifted* output against tests/expected/cpuid.out (the model)
 * and never against the host's own leaves.
 *
 * One line per leaf: "<leaf as 8 hex digits>: <eax> <ebx> <ecx> <edx>".
 * The leaves cover the vendor/max leaf, the family/features leaf, structured
 * extended features, both extended leaves and an unknown leaf (zeros).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
static long xsys(long nr, long a, long b, long c)
{
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

static void cpuid(unsigned int leaf, unsigned int *a, unsigned int *b,
                  unsigned int *c, unsigned int *d)
{
    __asm__ volatile("cpuid"
                     : "=a"(*a), "=b"(*b), "=c"(*c), "=d"(*d)
                     : "a"(leaf), "c"(0));
}

static char *hex8(char *p, unsigned int v)
{
    int i;
    for (i = 28; i >= 0; i -= 4)
        *p++ = "0123456789abcdef"[(v >> i) & 0xf];
    return p;
}

void _start(void)
{
    static const unsigned int leaves[6] = {
        0u, 1u, 7u, 0x80000000u, 0x80000001u, 0x12345678u,
    };
    char buf[512];
    char *p = buf;
    int i;
    for (i = 0; i < 6; i++) {
        unsigned int a = 0, b = 0, c = 0, d = 0;
        cpuid(leaves[i], &a, &b, &c, &d);
        p = hex8(p, leaves[i]);
        *p++ = ':';
        *p++ = ' ';
        p = hex8(p, a);
        *p++ = ' ';
        p = hex8(p, b);
        *p++ = ' ';
        p = hex8(p, c);
        *p++ = ' ';
        p = hex8(p, d);
        *p++ = '\n';
    }
    xsys(1, 1, (long)buf, (long)(p - buf));
    xsys(60, 0, 0, 0);
    for (;;)
        ;
}
