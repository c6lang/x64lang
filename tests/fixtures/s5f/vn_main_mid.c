/* S5f fixture, module 0 (negative leg): a mid-instruction address -- the real
 * function's address plus one.
 *
 * Same shape as vn_main_data: the positive path runs first so the plan and the
 * emitted-function count match vn_main's, then cb_value+1 is handed to module
 * 1 and called. It is inside a planned function's extent, which is exactly the
 * "be generous, round the value down" rule that must not exist: the address is
 * not a function start, so the call stays an unknown control-flow target
 * (reason 4, exit 132).
 *
 * docs/x64lang-s5-tcb-argv-plan.md 4.2c. */

long vn_call_arg(long (*fn)(long), long x);
long vn_call_slot(long x);
long vn_take(long p);

static long cb_value(long x)
{
    return x - 1;
}

void _start(void)
{
    long r = vn_call_arg(cb_value, 43);
    long mid = (long)((char *)cb_value + 1);

    r += vn_call_slot(7) - 6;
    vn_take(mid);                           /* the same hand-off shape */
    vn_call_arg((long (*)(long))mid, r);    /* mid-instruction: reason 4 */
    __asm__ volatile("syscall" : : "a"(60), "D"(1));
}