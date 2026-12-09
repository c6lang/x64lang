/* S5f fixture, module 0 (negative leg): a *data* address handed over exactly
 * like a function pointer.
 *
 * The positive path runs first, so plan= and direct_functions= are the same as
 * vn_main's: only then is vn_blob -- a .data object, not a function start --
 * passed to module 1 and called. If the widening named any value that merely
 * lands inside a planned function's extent (or in the same image), this call
 * would get a body and run; it must stay an unknown control-flow target
 * (reason 4, exit 132) instead.
 *
 * docs/x64lang-s5-tcb-argv-plan.md 4.2c. */

long vn_call_arg(long (*fn)(long), long x);
long vn_call_slot(long x);
long vn_take(long p);

static long cb_value(long x)
{
    return x - 1;
}

/* Written, so it is not .bss and its address is a .data address. */
static long vn_blob[4] = {1, 2, 3, 4};

void _start(void)
{
    long r = vn_call_arg(cb_value, 43);

    r += vn_call_slot(7) - 6;
    vn_take((long)vn_blob);                 /* the same hand-off shape */
    vn_call_arg((long (*)(long))vn_blob, r);/* must stay unnamed: reason 4 */
    __asm__ volatile("syscall" : : "a"(60), "D"(1));
}