/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/libadd.c — the M2 DSO fixture: add/sub with no libc.
 *
 * Exports the two integer functions main_add.c calls through its PLT, and
 * keeps one load-bias (R_X86_64_RELATIVE) relocation live in its writable
 * data so the M2 loader has a real data relocation to apply:
 *
 *   reloc_table[0] = &negate          -> R_X86_64_RELATIVE in .data.rel.ro
 *   reloc_dispatch(x) = reloc_table[0](x)
 *
 * The table is deliberately static and marked used: at -O1 gcc may inline the
 * call but must still emit the pointer, and the pointer is what the linker
 * turns into a RELATIVE relocation.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
 *       -Wl,-soname,libadd.so tests/fixtures/m2/libadd.c -o libadd.so
 */
long add(long a, long b)
{
    return a + b;
}

long sub(long a, long b)
{
    return a - b;
}

static long negate(long x)
{
    return -x;
}

/* used: the relocation is the fixture's observable, not the call. */
static long (*const reloc_table[])(long) __attribute__((used)) = { negate };

long reloc_dispatch(long x)
{
    return reloc_table[0](x);
}
