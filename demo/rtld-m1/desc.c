/* SPDX-License-Identifier: MIT */
/* demo/rtld-m1/desc.c -- the module descriptor the lift does not emit yet.
 *
 * docs/x64lang-runtime-loader.md items 4 and 8 put the export rows of a lifted
 * module into the .c6wasm module (a custom section) / into an emitted
 * x64_rtld_desc().  Neither is in this tree yet, so this file is the
 * hand-written descriptor the loader contract allows: it is linked *into* the
 * real lifted module, and every value in it is read back out of that module's
 * own lifted tables at run time -- only the symbol names and their .dynsym
 * offsets are literal (the lift's @x64_sym_names/@x64_dispatch_* arrays are
 * already in the image, so the rows are not invented).
 *
 * Layout (host/guest contract, 80-byte header + 32-byte rows):
 *   header: version, base, size, soname_ptr, nexports, exports_ptr,
 *           nneeded, needed_ptr, init_ptr, fini_ptr
 *   row:    addr, slot, name_ptr, kind   (kind 0 = function, 1 = object)
 *
 * All pointers are guest linear-memory offsets, i.e. offsets into the one
 * WebAssembly.Memory the host shares with every module, which is why the host
 * can read this structure with a DataView.
 *
 * The getter fills the rows on first call, so the descriptor is complete
 * immediately after instantiate() and before _initialize() -- the order the
 * loader's load sequence depends on.  The slot of a row is derived from the
 * module's own dispatch table (@x64_dispatch_addr/_fn/_kind, item 2) and its
 * table window (@x64_module_table_base), so a change in the lift's slot
 * assignment cannot silently desynchronise this file. */

typedef unsigned long long u64;
typedef unsigned int u32;
typedef unsigned char u8;

struct DescRow {
    u64 addr;
    u64 slot;
    u64 name_ptr;
    u64 kind;
};

struct DescHdr {
    u64 version;
    u64 base;
    u64 size;
    u64 soname_ptr;
    u64 nexports;
    u64 exports_ptr;
    u64 nneeded;
    u64 needed_ptr;
    u64 init_ptr;
    u64 fini_ptr;
};

/* The lift's tables.  @x64_dispatch_addr is [N x i64], @x64_dispatch_fn is
 * [N x ptr] (a wasm32 function pointer is a table index), @x64_dispatch_kind
 * is [N x i8].  @x64_module_* are the module metadata constants item 3/4
 * emits; they are `constant`, so reading them is enough. */
extern u64 x64_dispatch_addr[];
extern u32 x64_dispatch_fn[];
extern u8 x64_dispatch_kind[];
extern u64 x64_module_base;
extern u64 x64_module_size;
extern u64 x64_module_table_base;
extern u64 x64_module_table_count;

#if !defined(DEMO_SONAME) || !defined(DEMO_FOO_OFF) || !defined(DEMO_BAR_OFF)
#error "define the fixture's DT_SONAME and .dynsym offsets"
#endif

/* Fixture symbols: the symbol's .dynsym st_value and the offset of its name in
 * .dynstr, both relative to the image base the lift assigns.  Both are guest
 * addresses in the module's own image window -- which is where item 8 would
 * read them from, and what register_export()'s x64_addr() needs; a bare C
 * pointer to a shim string would be a wasm offset, not a guest address, and the
 * guest would (correctly) trap on it. */
struct DemoSym {
    u64 off;        /* st_value: guest address = module base + this */
    const char *name;
    u64 kind;
};

static const struct DemoSym demo_syms[] = {
#if defined(DEMO_FOO_OFF)
    {DEMO_FOO_OFF, "foo", 0},
#endif
#if defined(DEMO_BAR_OFF)
    {DEMO_BAR_OFF, "bar", 0},
#endif
};

#define DEMO_NROWS ((int)(sizeof(demo_syms) / sizeof(demo_syms[0])))
#define DEMO_MAX_ROWS 8

static struct DescRow rows[DEMO_MAX_ROWS];
static struct DescHdr hdr;
static char soname[] = DEMO_SONAME;
static int built;

/* Find the dispatch row of `addr`: the module's own table is sorted by address
 * and is exactly the set of function entries the module published. */
static int demo_slot_of(u64 addr, u64 *slot, u64 *kind)
{
    u64 n = x64_module_table_count;
    u64 i;

    for (i = 0; i < n; i++) {
        if (x64_dispatch_addr[i] == addr) {
            *slot = x64_module_table_base + i;
            *kind = (u64)x64_dispatch_kind[i];
            return 1;
        }
    }
    return 0;
}

static void demo_build(void)
{
    int i;

    hdr.version = 1;
    hdr.base = x64_module_base;
    hdr.size = x64_module_size;
    hdr.soname_ptr = (u64)(unsigned long)soname;
    hdr.nexports = 0;
    hdr.exports_ptr = (u64)(unsigned long)rows;
    hdr.nneeded = 0;
    hdr.needed_ptr = 0;
    hdr.init_ptr = 0;
    hdr.fini_ptr = 0;
    for (i = 0; i < DEMO_NROWS && i < DEMO_MAX_ROWS; i++) {
        u64 addr = x64_module_base + demo_syms[i].off;
        u64 slot = 0;
        u64 kind = 0;

        if (!demo_slot_of(addr, &slot, &kind))
            continue;   /* not published: no row, never a guessed slot */
        rows[hdr.nexports].addr = addr;
        rows[hdr.nexports].slot = slot;
        /* A plain offset into this module's data.  It is *not* a guest
         * address: every --module image claims guest base 0x10000000 (module
         * slot 0), so the host cannot address this module's data by guest
         * address without a base of its own.  The demo host reads these
         * strings as linear-memory offsets and re-materialises them in a
         * loader window it adds with @x64_win_add (see host.mjs); item 4/8's
         * emitted descriptor removes that step. */
        rows[hdr.nexports].name_ptr = (u64)(unsigned long)demo_syms[i].name;
        rows[hdr.nexports].kind = kind;
        hdr.nexports++;
    }
    built = 1;
}

/* The loader's entry point: a pointer to the 80-byte header, readable right
 * after instantiate() and before any constructor runs. */
u32 x64_rtld_desc(void)
{
    if (!built)
        demo_build();
    return (u32)(unsigned long)&hdr;
}
