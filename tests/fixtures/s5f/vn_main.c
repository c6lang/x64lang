/* S5f fixture, module 0 (positive leg): a function whose address only ever
 * travels as a value.
 *
 * _start materialises cb_value with a RIP-relative LEA and hands it to module
 * 1 as the first argument; module 1 calls it through a register. Nothing in
 * either image branches at cb_value and no relocation names it, so it is in
 * the plan (the LEA's target is in .text) but only the S5f walk can emit its
 * body.
 *
 * The DSO's own table slot (vn_call_slot -> vn_slot_cb) is the second shape:
 * that image cannot spell the address at all, only its relocation row can.
 *
 * Exit status 42 = cb_value(43), plus zero from the slot leg when vn_slot_cb
 * was emitted; a missing body traps reason 4 instead of running.
 *
 * docs/x64lang-s5-tcb-argv-plan.md 4.2c. */

long vn_call_arg(long (*fn)(long), long x);
long vn_call_slot(long x);

static long cb_value(long x)
{
    return x - 1;
}

void _start(void)
{
    long r = vn_call_arg(cb_value, 43);     /* 42 */

    r += vn_call_slot(7) - 6;               /* +0 when vn_slot_cb has a body */
    __asm__ volatile("syscall" : : "a"(60), "D"(r));
}