/* SPDX-License-Identifier: MIT */
/* badaddr: a reachable store outside every guest window (M1 trap fixture).
 *
 * The very first guest instruction stores eight bytes at 0x1000. That address
 * is below the image window (0x400000) and outside the stack, heap and mmap
 * windows, so the lifted address model must report
 *
 *   x64lang: bad guest address 0x0000000000001000 width 8
 *
 * on fd 2 and exit 134. The native gcc binary instead dies with SIGSEGV
 * (shell status 139): that difference is the point, because a host pointer
 * cannot be fabricated for an unmapped guest address. Nothing here prints, so
 * stdout must stay empty on every leg.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
void _start(void)
{
    *(volatile unsigned long long *)0x1000UL = 1;
    /* The store always traps; keep the function from falling off its end so a
     * broken address model fails differently. */
    for (;;)
        ;
}
