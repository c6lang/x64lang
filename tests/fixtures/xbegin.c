/* SPDX-License-Identifier: MIT */
/* tests/fixtures/xbegin.c — the RTM fallback property fixture.
 *
 * x64lang has no transactional memory: XBEGIN is lowered as a deterministic
 * immediate abort -- EAX receives a documented non-zero RTM abort status and
 * control jumps to the encoded fallback target. The transactional body must
 * never run, and no XEND may be reached from it.
 *
 * The program below is built with ordinary gcc; on a host that implements RTM
 * the native run may commit and take the transactional path, which is why
 * tests/insns.sh runs this fixture lifted-only and checks the model's own
 * properties:
 *
 *   - r == 1 and not 2: the fallback label ran, the transactional label did
 *     not (2 is written only after a successful XBEGIN, before XEND);
 *   - EAX == 4: the documented _XABORT_CONFLICT status, not 0 (no cause / a
 *     value that is easy to mistake for success) and not ~0 (started);
 *   - the XEND byte in the transactional body was not executed (reaching it
 *     would raise the model's reason-3 trap and exit non-zero, not 0).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

static void die(int status)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)status)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

/* The target label is reached only through XBEGIN's fallback displacement. */
static unsigned long t_xbegin(unsigned int *status)
{
    unsigned long r = 0;
    unsigned int st = 0;
    __asm__ volatile (
        ".byte 0xc7, 0xf8\n\t"        /* xbegin fallback */
        ".long 1f - . - 4\n\t"
        "movq $2, %[r]\n\t"           /* transactional path marker */
        ".byte 0x0f, 0x01, 0xd5\n\t"  /* xend: must not be reached */
        "jmp 2f\n\t"
        "1:\n\t"                      /* the fallback target */
        "movq $1, %[r]\n\t"
        "movl %%eax, %[st]\n\t"
        "2:\n\t"
        : [r]"+m"(r), [st]"+m"(st)
        :
        : "rax", "cc", "memory");
    *status = st;
    return r;
}

void _start(void)
{
    unsigned int st = 0;
    unsigned long r = t_xbegin(&st);

    if (r != 1)
        die(1);                       /* the transactional body ran */
    if (st != 4)
        die(2);                       /* not _XABORT_CONFLICT */
    if (st == 0 || st == 0xffffffffU)
        die(3);                       /* must be a real, non-started abort status */
    die(0);
}
