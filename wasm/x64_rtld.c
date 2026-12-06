/* SPDX-License-Identifier: MIT */
/* wasm/x64_rtld.c — the runtime side of dlopen() for --module guests.
 *
 * docs/x64lang-runtime-loader.md items 5 and 6. The whole-program lift binds
 * every cross-module reference at lift time, so its dlopen() can only switch a
 * module the lifter already saw from "mapped, inactive" to "active"
 * (x64_runtime.c's closed-world model, docs/m2-design.md §8). A --module
 * build is different: the module's own code is one wasm module, its undefined
 * symbols are @x64_import_* rows (src/x64/lift/module.c6), and the code that
 * provides them is instantiated by the *host* at run time because wasm32 has no
 * JIT. This file is the guest half of that contract:
 *
 *   __x64_rtld_import(i)      one @x64_import_stub_<i> call site asks "what is
 *                             the address of my import row i?", gets 0 while it
 *                             is unresolved (the stub traps reason 4) and the
 *                             resolved guest address otherwise.
 *   x64_rtld_register_*       the host, synchronously inside
 *                             env.__x64_host_load_module(), hands back what it
 *                             instantiated: the module's header (name, soname,
 *                             base, size) and one row per exported symbol.
 *                             Those rows are the append path the fixed
 *                             @x64_mod_* / @x64_sym_* arrays never had.
 *   x64_rtld_dlopen/close     the dynamic half of __x64_dlopen/__x64_dlclose,
 *                             called from x64_runtime.c when a path is not a
 *                             built-in module.
 *   x64_slot_lookup(addr)     the addr -> shared-table-slot map item 2's
 *                             dispatcher resolves a foreign guest address
 *                             with; the host fills it from the exported rows.
 *
 * What this file deliberately does not do, and why:
 *
 *   - It never puts code anywhere. An address it hands out is an address in a
 *     module the host already instantiated; the code behind it was lifted at
 *     build time. "Dynamic loading" here means "the host instantiates a
 *     pre-lifted wasm module at dlopen time", not "the guest compiles an ELF".
 *   - It does not run a module's init_array itself: a dynamically loaded
 *     module's init_array lives in *another* wasm instance, and this runtime
 *     cannot synthesise the cross-instance call_indirect that would reach it.
 *     The host runs the module's own _initialize() (reactor ctors) and the
 *     module's own @x64_init_module(0) while it holds the instance; the order
 *     is fixed in docs/x64lang-runtime-loader.md and in /tmp/w3/CONTRACT.md.
 *   - It does not unload code. dlclose() runs fini (through the host) and drops
 *     the reference count; the wasm instance and its table slots stay, exactly
 *     like the whole-program lift's NODELETE semantics.
 *   - TLS (DTPMOD64/DTPOFF64), symbol versioning and RTLD_NEXT are out of
 *     scope for this milestone and are refused/documented rather than faked.
 *
 * Build: `scripts/build-wasm.sh --rtld <module.elf> <out.wasm>` adds this file
 * and -DX64_RTLD=1. Without the macro nothing here is compiled and the
 * whole-program artifacts stay byte-identical (tests/expected/
 * default-artifacts.sha256). */

#include <stddef.h>

typedef unsigned long long u64;
typedef long long i64;
typedef unsigned int u32;
typedef int i32;
typedef unsigned char u8;

/* The guest address translation the lifted module provides (@x64_addr in
 * src/x64/lift/addr.c6). Reading a host-supplied pointer through it keeps the
 * same property every other runtime service has: a bad address is a diagnosed
 * guest trap, never a silent host read. */
extern void *x64_addr(i64 addr, i64 width);

/* The @x64_rt_* window the dlerror buffer lives in (weak: a hand-written IR
 * may not define it, and then the frozen constant below is used). */
extern u64 x64_rt_base __attribute__((weak));

/* Everything x64_runtime.c calls into, and everything the host calls as an
 * exported function, declared once here so both halves agree. */
void x64_rtld_set_error(const char *msg, int len);
void x64_rtld_set_error_lit(const char *msg);
i64 x64_rtld_error_take(void);
i64 x64_rtld_dlopen(const char *path, u64 flags);
i64 x64_rtld_close(u64 id);
u64 x64_rtld_at_base(void);
int x64_rtld_module_global(u64 id);
u64 x64_rtld_sym_count(void);
const char *x64_rtld_sym_name(u64 i);
u64 x64_rtld_sym_addr(u64 i);
u64 x64_rtld_sym_mod(u64 i);
u64 x64_rtld_sym_kind(u64 i);
i64 x64_slot_lookup(u64 addr);
i64 __x64_rtld_import(i64 row);
i64 x64_rtld_register_module(i64 name_ptr, i64 soname_ptr, i64 base, i64 size);
i64 x64_rtld_register_export(i64 mod, i64 name_ptr, i64 addr, i64 slot, i64 kind);
i64 x64_rtld_finish_module(i64 mod);
i64 x64_rtld_stat(i64 which);
int x64_rtld_newly_loaded(u64 id);
u64 x64_rtld_mod_count(void);
int rt_str_len(const char *s);

/* ---- the fixed tables the whole-program lift still emits -----------------
 *
 * A --module build emits @x64_mod_* (the module the IR translates) and
 * @x64_sym_* (its exports) in the ordinary shape, so the runtime's dlsym()
 * works before anything is loaded. The append path below extends them; the
 * weak declarations let a hand-written IR without them link (and then
 * x64_rtld_builtin_modules() reports 0 and dynamic ids start at 1). */
extern u64 x64_mod_count __attribute__((weak));
extern const char *x64_mod_names[] __attribute__((weak));
extern const char *x64_mod_soname[] __attribute__((weak));
extern u64 x64_mod_preload[] __attribute__((weak));

extern u64 x64_sym_count __attribute__((weak));
extern const char *x64_sym_names[] __attribute__((weak));
extern u64 x64_sym_addr[] __attribute__((weak));
extern u64 x64_sym_mod[] __attribute__((weak));
extern u64 x64_sym_kind[] __attribute__((weak));

/* The --rtld dispatcher's own map (src/x64/lift/dispatch.c6, item 2): three
 * mutable memory objects the *loader* fills, read by @__x64_call when a guest
 * target is not in the module's static dispatch table. Item 5's map below is
 * the same map (one process, one addr -> slot relation), so every row appended
 * here is published there too; weak, because an IR lifted without --rtld has
 * no such arrays to publish into. Integration note: items 2 and 5 were written
 * against different halves of the contract (the item-2 arrays vs this file's
 * g_slot_* arrays), and without the publish below @__x64_call never sees a
 * row the runtime loader registered. */
extern u64 x64_rtld_slot_addr[] __attribute__((weak));
extern u64 x64_rtld_slot_slot[] __attribute__((weak));
extern u64 x64_rtld_slot_count __attribute__((weak));

/* The import rows of *this* module (src/x64/lift/module.c6). They are the
 * reason this file exists: one row per undefined symbol the module's
 * relocations name, with the relocation site the loader fills. */
extern i64 x64_import_count __attribute__((weak));
extern const char *x64_import_names[] __attribute__((weak));
extern const u64 x64_import_offset[] __attribute__((weak));
extern const u32 x64_import_type[] __attribute__((weak));
extern const u8 x64_import_bind[] __attribute__((weak));

/* ---- the host bridge -----------------------------------------------------
 *
 * Two imports, both synchronous. The guest cannot instantiate wasm itself, so
 * the host does it inside these calls; that is the only way "dlopen at run
 * time" can exist in a wasm guest. The host supplies them from the page
 * adapter (web/x64-alpine/web/adapter.mjs) or from the Node prototype.
 *
 *   __x64_host_load_module(path_ptr, path_len) -> i64 module_id
 *       path_ptr/path_len describe the NUL-free path bytes in the *shared*
 *       linear memory (the guest's own C stack is linear memory, so the host
 *       reads them directly). The host instantiates the module, calls
 *       x64_rtld_register_module()/x64_rtld_register_export() on *this*
 *       instance while it is inside the call, then x64_rtld_finish_module(),
 *       and returns the absolute module id. A negative result is a failure
 *       reason the guest turns into a dlerror() message (see RTLD_REASON_*).
 *
 *   __x64_host_unload_module(module_id) -> i64
 *       dlclose() ran the count to zero: run the module's fini hooks and null
 *       its table slots. Returns 0 or a negative reason. The instance is kept.
 *
 * Native builds have no host loader (the differential reference is one
 * process): the native stubs answer RTLD_REASON_NOHOST, so a native
 * differential run reports an honest failure instead of a fake success. */
#if defined(__wasm__)
extern i64 __x64_host_load_module(void *path, i32 len);
extern i64 __x64_host_unload_module(i64 mod);
#else
static i64 __x64_host_load_module(void *path, i32 len)
{
    (void)path;
    (void)len;
    return -6;
}

static i64 __x64_host_unload_module(i64 mod)
{
    (void)mod;
    return -6;
}
#endif

/* ---- tunables -----------------------------------------------------------
 *
 * Fixed maxima, not allocations: this runtime has no allocator (the guest
 * owns brk/mmap, the loader may not touch them) and a fixed table is what a
 * wasm artifact can carry. They are generous for a plugin-scale milestone and
 * a hard, diagnosed failure past that -- never silent truncation. */
#define RTLD_MOD_MAX     16          /* dynamically loaded modules           */
#define RTLD_SYM_MAX     1024        /* appended exported symbols            */
#define RTLD_SLOT_MAX    4096        /* addr -> table slot rows              */
#define RTLD_IMPORT_MAX  256         /* import-row resolution cache          */
#define RTLD_NAME_MAX    64          /* module name/soname, NUL included     */
#define RTLD_SYMBOL_MAX  128         /* symbol name, NUL included            */
#define RTLD_ERR_MAX     256         /* dlerror() buffer, as x64_runtime.c   */
#define RTLD_RT_BASE     0x06000000ULL
#define RTLD_ERR_OFF     0x2000ULL   /* X64_RT_DLERROR_OFF in x64_runtime.c  */

/* The dlopen flags this loader understands; the same values and the same
 * meaning as x64_runtime.c's closed-world path. */
#define RTLD_LAZY    0x1ULL
#define RTLD_NOW     0x2ULL
#define RTLD_GLOBAL  0x100ULL
#define RTLD_MASK    (RTLD_LAZY | RTLD_NOW | RTLD_GLOBAL)

/* Module kinds and symbol kinds the host reports; 0 is a function, matching
 * @x64_sym_kind and the dispatcher's "lifted entry" row. */
#define RTLD_KIND_FUNC   0ULL
#define RTLD_KIND_OBJECT 1ULL

/* Failure reasons. __x64_host_load_module returns the negated value, the
 * guest maps it to a dlerror() string, and x64_rtld_stat(RTLD_STAT_REASON)
 * keeps the last one for diagnostics. Stable numbers: the adapter test and
 * the page's error panel both read them. */
#define RTLD_REASON_NOTFOUND   1  /* no .c6wasm bytes for that path        */
#define RTLD_REASON_BADBYTES   2  /* bytes are not a valid wasm module     */
#define RTLD_REASON_LINK        3 /* instantiate() failed (imports/limits) */
#define RTLD_REASON_REGISTER    4 /* registration table full / bad rows    */
#define RTLD_REASON_INIT        5 /* _initialize() or x64_init_module() trapped */
#define RTLD_REASON_NOHOST      6 /* no host loader (native reference)     */
#define RTLD_REASON_INTERNAL    7 /* anything else the host threw         */

/* ELF relocation types whose site is an 8-byte pointer the loader fills. The
 * other types an import row can carry are PC-relative and were resolved by
 * the lifter; this loader leaves them alone rather than guessing a width. */
#define R_X86_64_64        1u
#define R_X86_64_GLOB_DAT  6u
#define R_X86_64_JUMP_SLOT 7u

/* STB_WEAK: a missing weak import is 0, not an error. */
#define STB_WEAK 2u

/* ---- state -------------------------------------------------------------
 *
 * One row per dynamically loaded module, indexed by (absolute id - builtin
 * count). "Absolute id" is the id the host returned and the same id
 * __x64_dlopen hands back as handle+1, so module 0 is always the main program
 * and a dynamic module can never shadow a built-in one. */
struct RtldModule {
    int used;                       /* 0 = table row free                   */
    int loaded;                     /* 1 = instantiated and registered      */
    char name[RTLD_NAME_MAX];       /* basename of the dlopen path          */
    char soname[RTLD_NAME_MAX];     /* DT_SONAME, or ""                     */
    u64 base;                       /* module image base (AT_BASE source)   */
    u64 size;                       /* module image size                    */
    u64 ref;                        /* dlopen/dlclose reference count       */
    u64 global;                     /* RTLD_GLOBAL: in dlsym(0)'s scope     */
    u64 init_pending;               /* set by finish_module, taken by the
                                     * process-wide init hook exactly once  */
};

static struct RtldModule g_mod[RTLD_MOD_MAX];
static u64 g_mod_n;                 /* rows in use                          */

/* Appended exports: the tail of the symbol table x64_runtime.c's dlsym()
 * walks. `mod` is the absolute module id, so one id space covers both halves. */
struct RtldSym {
    char name[RTLD_SYMBOL_MAX];
    u64 addr;
    u64 mod;
    u64 kind;
};

static struct RtldSym g_sym[RTLD_SYM_MAX];
static u64 g_sym_n;

/* addr -> shared-table slot. Kept sorted by address so a lookup is a binary
 * search: item 2's dispatcher asks on every foreign indirect call and a
 * linear scan there would be visible in the guest's hot path. */
static u64 g_slot_addr[RTLD_SLOT_MAX];
static u32 g_slot_idx[RTLD_SLOT_MAX];
static u64 g_slot_n;

/* Import-row resolution cache. 0 = never resolved; a resolved row keeps its
 * address because code is never unmapped (dlclose only nulls the slots, and a
 * later dlopen re-registers the same addresses). */
static u64 g_imp_addr[RTLD_IMPORT_MAX];
static u8 g_imp_state[RTLD_IMPORT_MAX];   /* 0 unknown, 1 bound, 2 failed */

/* The first loaded module's base, reported as AT_BASE. 0 before the first
 * load, which is what a statically linked guest has always seen. */
static u64 g_at_base;

/* Last host failure reason, for x64_rtld_stat and the dlerror text. */
static i64 g_last_reason;

/* dlerror() state. x64_runtime.c hands the buffer to this file under
 * -DX64_RTLD so a host-side load failure and a built-in lookup failure report
 * through the same dlerror() and the same flag. */
static int g_err_set;

/* ---- small helpers ----------------------------------------------------- */

static int rt_str_eq(const char *a, const char *b)
{
    int i = 0;

    if (a == 0 || b == 0)
        return 0;
    while (a[i] != '\0' && a[i] == b[i])
        i++;
    return a[i] == b[i];
}

/* Copy a NUL-terminated string out of guest memory into `dst` (cap includes
 * the NUL). Returns the length, or -1 when it does not fit -- a name that
 * would be truncated is a hard failure, never a prefix match. */
static int rt_copy_guest_str(char *dst, i64 addr, int cap)
{
    int i;

    if (addr == 0 || cap < 2)
        return -1;
    for (i = 0; i < cap - 1; i++) {
        const char *p = (const char *)x64_addr(addr + i, 1);
        dst[i] = *p;
        if (*p == '\0')
            return i;
    }
    dst[cap - 1] = '\0';
    return -1;
}

/* The last '/' component of a path, without normalisation (docs/m2-design.md
 * §8.3): the loader compares basenames exactly, it does not resolve ../
 * or symlinks. */
static const char *rt_base_name(const char *path)
{
    const char *base = path;
    int i;

    for (i = 0; path[i] != '\0'; i++) {
        if (path[i] == '/')
            base = path + i + 1;
    }
    return base;
}

static int rt_append(char *buf, int off, int cap, const char *s)
{
    int i = 0;

    while (s[i] != '\0') {
        if (off < cap - 1)
            buf[off] = s[i];
        off++;
        i++;
    }
    return off < cap ? off : cap - 1;
}

static int rt_append_dec(char *buf, int off, int cap, u64 v)
{
    char digits[20];
    int n = 0;
    int i;

    if (v == 0)
        digits[n++] = '0';
    while (v > 0) {
        digits[n++] = (char)('0' + (int)(v % 10));
        v /= 10;
    }
    for (i = n - 1; i >= 0; i--) {
        if (off < cap - 1)
            buf[off] = digits[i];
        off++;
    }
    return off < cap ? off : cap - 1;
}

/* ---- dlerror -----------------------------------------------------------
 *
 * The buffer lives at @x64_rt_base + X64_RT_DLERROR_OFF, the same frozen
 * offset the whole-program runtime uses. Writing it here (instead of calling
 * back into x64_runtime.c's static set_error) keeps one owner per build: the
 * rtld build owns dlerror, and x64_runtime.c's set_error/__x64_dlerror
 * forward to these two functions under -DX64_RTLD. */

static i64 rt_dlerror_addr(void)
{
    u64 base = RTLD_RT_BASE;

    if (&x64_rt_base != 0 && x64_rt_base != 0)
        base = x64_rt_base;
    return (i64)base + (i64)RTLD_ERR_OFF;
}

void x64_rtld_set_error(const char *msg, int len)
{
    unsigned char *dst;
    int i;

    if (len < 0)
        len = 0;
    if (len > RTLD_ERR_MAX - 1)
        len = RTLD_ERR_MAX - 1;
    dst = (unsigned char *)x64_addr(rt_dlerror_addr(), len + 1);
    for (i = 0; i < len; i++)
        dst[i] = (unsigned char)msg[i];
    dst[len] = 0;
    g_err_set = 1;
}

void x64_rtld_set_error_lit(const char *msg)
{
    int len = 0;

    while (msg[len] != '\0')
        len++;
    x64_rtld_set_error(msg, len);
}

static void rt_error3(const char *a, const char *b, const char *c)
{
    char msg[RTLD_ERR_MAX];
    int off = 0;

    off = rt_append(msg, off, (int)sizeof(msg), a);
    off = rt_append(msg, off, (int)sizeof(msg), b);
    off = rt_append(msg, off, (int)sizeof(msg), c);
    x64_rtld_set_error(msg, off);
}

/* x64_runtime.c's __x64_dlerror body: take-and-clear, 0 when nothing is
 * pending. */
i64 x64_rtld_error_take(void)
{
    if (!g_err_set)
        return 0;
    g_err_set = 0;
    return rt_dlerror_addr();
}

/* The reason text for a host failure. Stable wording: the page's error panel
 * and the adapter test both match on it. */
static const char *rt_reason_text(i64 reason)
{
    switch (reason) {
    case RTLD_REASON_NOTFOUND:
        return "no .c6wasm bytes for that path";
    case RTLD_REASON_BADBYTES:
        return "module bytes are not a valid wasm module";
    case RTLD_REASON_LINK:
        return "module could not be instantiated";
    case RTLD_REASON_REGISTER:
        return "module registration failed";
    case RTLD_REASON_INIT:
        return "module initialisation failed";
    case RTLD_REASON_NOHOST:
        return "no host module loader in this build";
    default:
        return "module loader failed";
    }
}

/* ---- the append path --------------------------------------------------- */

/* Number of modules the whole-program lift already knew about. Module ids at
 * or above this are dynamically loaded; the runtime's own arrays only ever
 * cover [0, x64_mod_count). */
static u64 rt_builtin_modules(void)
{
    if (&x64_mod_count == 0)
        return 0;
    return x64_mod_count;
}

/* First absolute id a dynamic module can get. Module 0 is the main program by
 * construction, so an IR without @x64_mod_count still starts at 1. */
static u64 rt_first_dynamic_id(void)
{
    u64 n = rt_builtin_modules();

    return n == 0 ? 1 : n;
}

static struct RtldModule *rt_module(u64 id)
{
    u64 first = rt_first_dynamic_id();

    if (id < first || id - first >= g_mod_n)
        return 0;
    if (!g_mod[id - first].used)
        return 0;
    return &g_mod[id - first];
}

/* ---- the shared-table slot map ----------------------------------------- */

/* Record addr -> slot. Idempotent per address (a second dlopen of the same
 * module must not duplicate rows); rows stay sorted, so the insertion is a
 * shift. Returns 1 on success, 0 when the map is full or the row is bad. */
/* Mirror g_slot_* into the dispatcher's @x64_rtld_slot_* arrays. The two are
 * kept identical row for row: both are sorted by guest address, and a publish
 * is at most RTLD_SLOT_MAX rows on a load (not on a lookup), so the copy is
 * cheaper than a second insertion path that could drift. */
static void rt_publish_slots(void)
{
    u64 i;

    if (&x64_rtld_slot_addr == 0 || &x64_rtld_slot_slot == 0 ||
        &x64_rtld_slot_count == 0)
        return;
    for (i = 0; i < g_slot_n; i++) {
        x64_rtld_slot_addr[i] = g_slot_addr[i];
        x64_rtld_slot_slot[i] = (u64)g_slot_idx[i];
    }
    x64_rtld_slot_count = g_slot_n;
}

static int rt_slot_add(u64 addr, u64 slot)
{
    u64 i;

    if (addr == 0 || slot > 0xffffffffULL)
        return 0;
    /* Binary search for the insertion point. */
    i = 0;
    {
        u64 lo = 0;
        u64 hi = g_slot_n;

        while (lo < hi) {
            u64 mid = (lo + hi) / 2;
            if (g_slot_addr[mid] < addr)
                lo = mid + 1;
            else
                hi = mid;
        }
        i = lo;
    }
    if (i < g_slot_n && g_slot_addr[i] == addr) {
        g_slot_idx[i] = (u32)slot;
        rt_publish_slots();
        return 1;
    }
    if (g_slot_n >= RTLD_SLOT_MAX)
        return 0;
    {
        u64 j = g_slot_n;

        while (j > i) {
            g_slot_addr[j] = g_slot_addr[j - 1];
            g_slot_idx[j] = g_slot_idx[j - 1];
            j--;
        }
    }
    g_slot_addr[i] = addr;
    g_slot_idx[i] = (u32)slot;
    g_slot_n++;
    rt_publish_slots();
    return 1;
}

/* The addr -> slot accessor item 2's dispatcher calls, and the one this
 * module's own import stubs end up using through @__x64_call. Returns the
 * shared-table index (>= 0), or -1 when the address is not a slot the loader
 * knows -- the caller then falls back to its static table / traps. */
i64 x64_slot_lookup(u64 addr)
{
    u64 lo = 0;
    u64 hi = g_slot_n;

    while (lo < hi) {
        u64 mid = (lo + hi) / 2;

        if (g_slot_addr[mid] == addr)
            return (i64)g_slot_idx[mid];
        if (g_slot_addr[mid] < addr)
            lo = mid + 1;
        else
            hi = mid;
    }
    return -1;
}

/* ---- symbol resolution -------------------------------------------------
 *
 * One flat process scope: the startup modules first (module 0 and every
 * DT_NEEDED dependency, i.e. preload == 0), then the dynamically loaded
 * modules in load order. That is the order the lifted program's own symbol
 * table already uses, extended by the append rows.
 *
 * RTLD_GLOBAL is *not* consulted here. It controls dlsym(RTLD_DEFAULT)'s
 * scope (x64_runtime.c's module_global(), which this file answers for dynamic
 * ids). An import row, by contrast, is a relocation of the module being
 * loaded: it must be able to bind against every module in the process,
 * including the RTLD_LOCAL module that is being loaded right now. This is the
 * documented simplification of docs/x64lang-runtime-loader.md §4. */

static u64 rt_builtin_symbol(const char *name)
{
    u64 n;
    u64 i;

    if (&x64_sym_count == 0 || &x64_sym_names == 0 || &x64_sym_addr == 0)
        return 0;
    if (&x64_sym_mod == 0 || &x64_mod_preload == 0)
        return 0;
    n = x64_sym_count;
    for (i = 0; i < n; i++) {
        u64 mod;

        if (!rt_str_eq(x64_sym_names[i], name))
            continue;
        mod = x64_sym_mod[i];
        if (x64_mod_preload[mod] != 0)
            continue;   /* a --lib preload is not in the startup scope */
        return x64_sym_addr[i];
    }
    return 0;
}

static u64 rt_dynamic_symbol(const char *name, u64 *out_mod)
{
    u64 i;

    for (i = 0; i < g_sym_n; i++) {
        if (!rt_str_eq(g_sym[i].name, name))
            continue;
        if (g_sym[i].kind != RTLD_KIND_FUNC)
            continue;
        if (rt_module(g_sym[i].mod) == 0)
            continue;
        if (out_mod != 0)
            *out_mod = g_sym[i].mod;
        return g_sym[i].addr;
    }
    return 0;
}

/* Resolve one symbol in the process scope. `out_mod` (may be 0) receives the
 * absolute module id that defined it. Returns the guest address or 0. */
static u64 rt_resolve(const char *name, u64 *out_mod)
{
    u64 addr = rt_builtin_symbol(name);

    if (addr != 0) {
        if (out_mod != 0) {
            u64 i;

            for (i = 0; i < x64_sym_count; i++) {
                if (rt_str_eq(x64_sym_names[i], name) &&
                    x64_mod_preload[x64_sym_mod[i]] == 0) {
                    *out_mod = x64_sym_mod[i];
                    break;
                }
            }
        }
        return addr;
    }
    return rt_dynamic_symbol(name, out_mod);
}

/* ---- the registration API the host calls -------------------------------
 *
 * All of these are called from the host *while it is inside*
 * __x64_host_load_module(), i.e. re-entrantly from an import of this very
 * instance. They take linear-memory pointers and copy what they need, so the
 * host never writes a string into the guest and no allocator is involved.
 * Every one of them returns a number the host checks: a wasm-side failure
 * must make the load fail loudly, not half-register. */

/* Register the module header. `name_ptr`/`soname_ptr` are NUL-terminated
 * strings in the shared image (the dlopen path the guest already had, and the
 * module's own DT_SONAME). Returns the absolute module id (>= 1), or 0 when
 * the table is full or a name is too long. */
i64 x64_rtld_register_module(i64 name_ptr, i64 soname_ptr, i64 base, i64 size)
{
    struct RtldModule *m;
    u64 row = g_mod_n;
    u64 i;

    if (g_mod_n >= RTLD_MOD_MAX)
        return 0;
    /* Reuse a row a dlclose() freed before growing the table: a plugin that is
     * opened and closed repeatedly must not exhaust RTLD_MOD_MAX, and the id
     * space has to stay stable for handles the guest still holds. */
    for (i = 0; i < g_mod_n; i++) {
        if (!g_mod[i].used) {
            row = i;
            break;
        }
    }
    m = &g_mod[row];
    if (rt_copy_guest_str(m->name, name_ptr, (int)sizeof(m->name)) < 0)
        return 0;
    m->soname[0] = '\0';
    if (soname_ptr != 0) {
        if (rt_copy_guest_str(m->soname, soname_ptr, (int)sizeof(m->soname)) < 0)
            return 0;
    }
    m->base = (u64)base;
    m->size = (u64)size;
    m->ref = 0;
    m->global = 0;
    m->loaded = 0;
    m->used = 1;
    if (row == g_mod_n)
        g_mod_n++;
    /* AT_BASE is the dynamic loader's base: the first module it mapped. A
     * later load does not move it, exactly like a real ld.so's own base. */
    if (g_at_base == 0 && (u64)base != 0)
        g_at_base = (u64)base;
    return (i64)(rt_first_dynamic_id() + row);
}

/* Register one exported symbol and, for a function, its shared-table slot.
 * Overwrites the identical row instead of appending a duplicate, so a
 * dlclose/dlopen cycle does not grow the table. Returns 1 on success, 0 when
 * the symbol table (or the slot map) is full or a name is too long. */
i64 x64_rtld_register_export(i64 mod, i64 name_ptr, i64 addr, i64 slot, i64 kind)
{
    char name[RTLD_SYMBOL_MAX];
    u64 id = (u64)mod;
    u64 i;

    if (rt_module(id) == 0)
        return 0;
    if (rt_copy_guest_str(name, name_ptr, (int)sizeof(name)) < 0)
        return 0;
    for (i = 0; i < g_sym_n; i++) {
        if (g_sym[i].mod == id && rt_str_eq(g_sym[i].name, name)) {
            g_sym[i].addr = (u64)addr;
            g_sym[i].kind = (u64)kind;
            if (kind == (i64)RTLD_KIND_FUNC && rt_slot_add((u64)addr, (u64)slot) == 0)
                return 0;
            return 1;
        }
    }
    if (g_sym_n >= RTLD_SYM_MAX)
        return 0;
    for (i = 0; i < (u64)sizeof(name); i++) {
        g_sym[g_sym_n].name[i] = name[i];
        if (name[i] == '\0')
            break;
    }
    g_sym[g_sym_n].addr = (u64)addr;
    g_sym[g_sym_n].mod = id;
    g_sym[g_sym_n].kind = (u64)kind;
    g_sym_n++;
    if (kind == (i64)RTLD_KIND_FUNC && rt_slot_add((u64)addr, (u64)slot) == 0)
        return 0;
    return 1;
}

/* The host finished instantiating, registering and initialising the module:
 * from here on it is loaded with one reference, as dlopen() promises. Returns
 * 1 on success, 0 for an unknown id or a module that was never registered. */
i64 x64_rtld_finish_module(i64 mod)
{
    struct RtldModule *m = rt_module((u64)mod);

    if (m == 0)
        return 0;
    m->loaded = 1;
    m->init_pending = 1;
    if (m->ref == 0)
        m->ref = 1;
    g_last_reason = 0;
    g_err_set = 0;
    return 1;
}

/* "This module was just loaded, and its process-wide init hook has not run
 * yet": true exactly once per load. __x64_dlopen uses it to call the emitted
 * @x64_init_module(id) once per new module and never on a re-open, which is
 * the same rule the built-in path applies with its `old == 0` test. */
int x64_rtld_newly_loaded(u64 id)
{
    struct RtldModule *m = rt_module(id);

    if (m == 0 || m->init_pending == 0)
        return 0;
    m->init_pending = 0;
    return 1;
}

/* Diagnostic counters (and the last host failure reason) for tests and the
 * page's status line. */
#define RTLD_STAT_MODULES 0
#define RTLD_STAT_SYMBOLS 1
#define RTLD_STAT_SLOTS   2
#define RTLD_STAT_REASON  3
#define RTLD_STAT_AT_BASE 4

i64 x64_rtld_stat(i64 which)
{
    switch (which) {
    case RTLD_STAT_MODULES:
        return (i64)g_mod_n;
    case RTLD_STAT_SYMBOLS:
        return (i64)g_sym_n;
    case RTLD_STAT_SLOTS:
        return (i64)g_slot_n;
    case RTLD_STAT_REASON:
        return g_last_reason;
    case RTLD_STAT_AT_BASE:
        return (i64)g_at_base;
    default:
        return -1;
    }
}

/* AT_BASE for @x64_init_stack: the loader's base, 0 before the first load. */
u64 x64_rtld_at_base(void)
{
    return g_at_base;
}

/* dlsym(RTLD_DEFAULT) scope for a dynamic module: RTLD_GLOBAL only. */
int x64_rtld_module_global(u64 id)
{
    struct RtldModule *m = rt_module(id);

    if (m == 0)
        return 0;
    return m->global != 0;
}

/* Rows the append path has registered so far. x64_runtime.c's MOD_COUNT()
 * is the built-in count plus this one: together they are every module id a
 * dlopen() handle can name. */
u64 x64_rtld_mod_count(void)
{
    return g_mod_n;
}

/* Appended symbol rows, in the shape x64_runtime.c's dlsym() loop wants:
 * `i` is 0-based *within the appended half*, and `mod` is the absolute id. */
u64 x64_rtld_sym_count(void)
{
    return g_sym_n;
}

const char *x64_rtld_sym_name(u64 i)
{
    if (i >= g_sym_n)
        return 0;
    return g_sym[i].name;
}

u64 x64_rtld_sym_addr(u64 i)
{
    if (i >= g_sym_n)
        return 0;
    return g_sym[i].addr;
}

u64 x64_rtld_sym_mod(u64 i)
{
    if (i >= g_sym_n)
        return 1;
    return g_sym[i].mod;
}

u64 x64_rtld_sym_kind(u64 i)
{
    if (i >= g_sym_n)
        return 0;
    return g_sym[i].kind;
}

/* ---- import rows: what @x64_import_stub_<i> calls ----------------------
 *
 * The stub the lifter emits is
 *
 *     %a = call i64 @__x64_rtld_import(i64 <row>)
 *     if %a == 0 -> @__x64_trap(0, 4)        ; unknown control-flow target
 *     else       -> @__x64_call(%a, %st)     ; the guest's indirect call
 *
 * so the value returned here is the *resolved guest address* of the import,
 * and the stub dispatches it exactly like any other indirect call. The
 * addr -> slot half of the answer is x64_slot_lookup(), which the item-2
 * dispatcher inside @__x64_call consults; the two halves are the same map, and
 * -DX64_RTLD_IMPORT_SLOT makes this function return the slot itself for a
 * dispatcher that takes a slot directly.
 *
 * Side effect, and it matters: for the relocation types whose site is a
 * pointer (R_X86_64_64/GLOB_DAT/JUMP_SLOT) the loader also writes the resolved
 * address into the relocation site, because a data reference to an imported
 * object never goes through a stub. A weak row that does not resolve writes 0
 * and returns 0 (calling it traps, like a null function pointer); a strong row
 * that does not resolve sets dlerror() and returns 0. */

static void rt_store_ptr(u64 addr, u64 value)
{
    unsigned char *p = (unsigned char *)x64_addr((i64)addr, 8);
    int i;

    /* Byte-wise little-endian: the guest's own relocation convention, and it
     * keeps this file independent of the host's endianness. */
    for (i = 0; i < 8; i++)
        p[i] = (unsigned char)((value >> (8 * i)) & 0xffu);
}

static int rt_row_valid(i64 row)
{
    if (&x64_import_count == 0)
        return 0;
    if (row < 0 || row >= x64_import_count)
        return 0;
    if (&x64_import_names == 0 || &x64_import_offset == 0)
        return 0;
    if (&x64_import_type == 0 || &x64_import_bind == 0)
        return 0;
    return x64_import_names[row] != 0;
}

i64 __x64_rtld_import(i64 row)
{
    const char *name;
    u64 addr;
    u32 type;
    u8 bind;

    if (!rt_row_valid(row)) {
        x64_rtld_set_error_lit("import row out of range (no @x64_import_* table?)");
        return 0;
    }
    if (row < (i64)RTLD_IMPORT_MAX && g_imp_state[row] == 1)
        return (i64)g_imp_addr[row];

    name = x64_import_names[row];
    addr = rt_resolve(name, 0);
    type = x64_import_type[row];
    bind = x64_import_bind[row];

    if (addr != 0) {
        if (type == R_X86_64_64 || type == R_X86_64_GLOB_DAT ||
            type == R_X86_64_JUMP_SLOT)
            rt_store_ptr(x64_import_offset[row], addr);
        if (row < (i64)RTLD_IMPORT_MAX) {
            g_imp_addr[row] = addr;
            g_imp_state[row] = 1;
        }
#if defined(X64_RTLD_IMPORT_SLOT)
        return x64_slot_lookup(addr);
#else
        return (i64)addr;
#endif
    }

    if (bind == STB_WEAK) {
        /* A missing weak symbol is 0, not an error (the ELF contract). The
         * site is cleared so a data reference reads NULL and a call traps. */
        rt_store_ptr(x64_import_offset[row], 0);
        if (row < (i64)RTLD_IMPORT_MAX)
            g_imp_state[row] = 1;
        return 0;
    }

    {
        char msg[RTLD_ERR_MAX];
        int off = 0;

        off = rt_append(msg, off, (int)sizeof(msg), "undefined symbol '");
        off = rt_append(msg, off, (int)sizeof(msg), name);
        off = rt_append(msg, off, (int)sizeof(msg), "' (import row ");
        off = rt_append_dec(msg, off, (int)sizeof(msg), (u64)row);
        off = rt_append(msg, off, (int)sizeof(msg), ")");
        x64_rtld_set_error(msg, off);
    }
    if (row < (i64)RTLD_IMPORT_MAX)
        g_imp_state[row] = 2;
    return 0;
}

/* ---- dlopen / dlclose: the dynamic half --------------------------------- */

/* Find an already-registered module by DT_SONAME, then by the requested
 * path's basename. Exact and case-sensitive, like the closed-world
 * find_module(). Returns the absolute id, or 0. */
static u64 rt_find_loaded(const char *path)
{
    const char *base;
    u64 i;

    for (i = 0; i < g_mod_n; i++) {
        if (g_mod[i].used && g_mod[i].soname[0] != '\0' &&
            rt_str_eq(g_mod[i].soname, path))
            return rt_first_dynamic_id() + i;
    }
    base = rt_base_name(path);
    for (i = 0; i < g_mod_n; i++) {
        if (g_mod[i].used && rt_str_eq(g_mod[i].name, base))
            return rt_first_dynamic_id() + i;
    }
    return 0;
}

/* Re-open: bump the count, honour RTLD_GLOBAL, hand back the same handle. */
static i64 rt_ref_loaded(u64 id, u64 flags)
{
    struct RtldModule *m = rt_module(id);

    if (m == 0)
        return 0;
    if (m->ref == 0) {
        /* A module that was closed and is being opened again: its code was
         * never unmapped, so this is a re-activation. The host re-runs init
         * through a fresh __x64_host_load_module only when the module was
         * fully unregistered, which this loader never does; the reference
         * count is therefore the whole story. */
        m->ref = 1;
    } else {
        m->ref++;
    }
    if ((flags & RTLD_GLOBAL) != 0)
        m->global = 1;
    g_last_reason = 0;
    g_err_set = 0;
    return (i64)(id + 1);
}

/* The dynamic half of __x64_dlopen: a path that no built-in module matched.
 * Returns the handle (id + 1), or 0 with dlerror() set -- never a trap, so
 * `dlopen("libmissing.so")` is an ordinary NULL a guest can test. */
i64 x64_rtld_dlopen(const char *path, u64 flags)
{
    u64 id = rt_find_loaded(path);
    i64 got;
    struct RtldModule *m;

    if (id != 0)
        return rt_ref_loaded(id, flags);
    if (g_mod_n >= RTLD_MOD_MAX) {
        rt_error3("cannot dlopen '", path, "': runtime module table is full");
        return 0;
    }

    /* Synchronous host round-trip: the host instantiates the module, calls
     * the register_* functions above on this instance, runs the module's
     * _initialize(), and returns the absolute id. */
    got = __x64_host_load_module((void *)path, (i32)rt_str_len(path));
    if (got <= 0) {
        char msg[RTLD_ERR_MAX];
        int off = 0;

        g_last_reason = got < 0 ? -got : (i64)RTLD_REASON_INTERNAL;
        off = rt_append(msg, off, (int)sizeof(msg), "cannot dlopen '");
        off = rt_append(msg, off, (int)sizeof(msg), path);
        off = rt_append(msg, off, (int)sizeof(msg), "': ");
        off = rt_append(msg, off, (int)sizeof(msg), rt_reason_text(g_last_reason));
        off = rt_append(msg, off, (int)sizeof(msg), " (host reason ");
        off = rt_append_dec(msg, off, (int)sizeof(msg), (u64)g_last_reason);
        off = rt_append(msg, off, (int)sizeof(msg), ")");
        x64_rtld_set_error(msg, off);
        return 0;
    }
    m = rt_module((u64)got);
    if (m == 0) {
        /* The host returned an id it never registered: refuse rather than
         * hand the guest a handle that dlsym() cannot back. */
        g_last_reason = RTLD_REASON_REGISTER;
        rt_error3("cannot dlopen '", path, "': loader returned an unregistered module id");
        return 0;
    }
    if ((flags & RTLD_GLOBAL) != 0)
        m->global = 1;
    if (m->ref == 0)
        m->ref = 1;
    return (i64)((u64)got + 1);
}

/* The dynamic half of __x64_dlclose. NODELETE: the count drops, fini runs
 * once when it reaches zero, the instance and its table slots stay (the host
 * nulls the slots; see docs/x64lang-runtime-loader.md §4). */
i64 x64_rtld_close(u64 id)
{
    struct RtldModule *m = rt_module(id);

    if (m == 0 || m->loaded == 0) {
        char msg[96];
        int off = 0;

        off = rt_append(msg, off, (int)sizeof(msg), "invalid dlclose handle ");
        off = rt_append_dec(msg, off, (int)sizeof(msg), id + 1);
        off = rt_append(msg, off, (int)sizeof(msg), " (module is not loaded)");
        x64_rtld_set_error(msg, off);
        return -1;
    }
    if (m->ref > 0)
        m->ref--;
    if (m->ref == 0) {
        i64 r = __x64_host_unload_module((i64)id);

        m->loaded = 0;
        m->global = 0;
        if (r < 0) {
            g_last_reason = -r;
            rt_error3("dlclose '", m->name, "': fini failed");
            return -1;
        }
        /* NODELETE keeps the code, not the bookkeeping: the row goes back to
         * the pool so a later dlopen() of the same path re-registers it (with
         * the host instantiating a fresh instance). The module's appended
         * symbol rows stay, but dlsym() can no longer reach them: dlsym(0)
         * skips a module that is not RTLD_GLOBAL, and its handle is invalid. */
        m->used = 0;
        m->ref = 0;
    }
    return 0;
}

/* strlen over a C string without libc (nostdlib builds have no strlen). */
int rt_str_len(const char *s)
{
    int n = 0;

    while (s[n] != '\0')
        n++;
    return n;
}