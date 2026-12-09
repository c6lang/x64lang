/* S5f fixture, module 1: a callback that only a value names.
 *
 * vn_slot_cb is static and nothing in this image spells its address: the slot
 * below holds it, and the DSO is linked -s (stripped), so the only record of
 * the value is the relocation row that fills the slot -- S5d's seed is what
 * puts it in the plan, and only a body emission can make the call work.
 *
 * vn_call_arg and vn_call_slot call through a register. That is the shape the
 * widening has to see: the caller hands the address over as an argument, and
 * by the time the callee calls it the value is in a register no LEA in this
 * function ever wrote.
 *
 * docs/x64lang-s5-tcb-argv-plan.md 4.2c. */

static long vn_slot_cb(long x)
{
    return x - 1;
}

/* volatile keeps the slot a slot: the load in vn_call_slot may not be
 * constant-folded away, and the row that fills it stays in .rela.dyn. */
static long (*const volatile vn_slot)(long) = vn_slot_cb;

long vn_take(long p)
{
    return p;
}

long vn_call_arg(long (*fn)(long), long x)
{
    return fn(x);
}

long vn_call_slot(long x)
{
    long (*fn)(long) = vn_slot;

    return fn(x);
}