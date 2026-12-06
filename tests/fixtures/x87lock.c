/* tests/fixtures/x87lock.c -- a LOCKed SSE form is #UD, not a skip.
 *
 * f0 0f 5d c1 spells minps %xmm1,%xmm0 with a LOCK prefix in front of it, which
 * is #UD on hardware: there is nothing for LOCK to make atomic. The skip
 * classifier for the SSE FP arithmetic family must not adopt it just because
 * the unprefixed minps at the next address is classified -- the decoder
 * consumes the LOCK byte, so the failing row would otherwise start at the 0f 5d
 * and look exactly like an unprefixed form. This fixture pins that the lift
 * stays a hard error with no skip row. Nothing calls the function; it only has
 * to be in the image (and in .symtab) for a survey to reach it.
 */

__attribute__((noinline, used)) static double locked_min(double a, double b)
{
    double r = 0.0;
    __asm__ volatile (
        "movsd %[a], %%xmm0\n\t"
        "movsd %[b], %%xmm1\n\t"
        ".byte 0xf0, 0x0f, 0x5d, 0xc1\n\t"      /* lock minps %xmm1,%xmm0 */
        "movsd %%xmm0, %[r]\n\t"
        : [r] "=m"(r)
        : [a] "m"(a), [b]"m"(b)
        : "xmm0", "xmm1", "memory");
    return r;
}

void _start(void)
{
    long rc = 42;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)60), "D"(rc)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}