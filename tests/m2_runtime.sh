#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m2_runtime.sh — self-check for the M2 runtime services.
#
# The multi-module lifter emits module metadata and an export table
# (docs/m2-design.md §3.6, §4.5); this script builds a mock with exactly that
# ABI (written below into build/, never committed), links it with the real
# wasm/x64_runtime.c for wasm32 and for the native x86-64 reference, and
# drives both:
#
#   - dlopen by DT_SONAME and by basename, repeat handles, dlopen(NULL);
#   - the reference-count / constructor contract: initial 1 for modules loaded
#     at startup, 0 for --lib preloads, 0 -> 1 runs x64_init_module once;
#   - unknown libraries, unsupported flags, invalid handles and the RTLD_NEXT
#     refusal, each with the exact dlerror text and the clear-on-read rule;
#   - dlsym function and object addresses per handle and in global scope,
#     including the RTLD_LOCAL vs RTLD_GLOBAL visibility rule;
#   - dlclose(-1), invalid handles, and valid dlclose down to zero (NODELETE);
#   - the SMC diagnostic (exit 132, exact text) and the scan cap that stops a
#     path with no NUL terminator;
#   - a metadata-less build, proving the runtime's weak declarations: dlopen,
#     dlsym and dlclose fail clearly and dlerror still returns a guest string.
#
# Deviations from glibc asserted below (docs/m2-design.md §8.5/§8.6): dlclose
# never unloads or runs fini, RTLD_GLOBAL membership survives the last
# dlclose, and re-opening a module after its count reached zero runs the
# constructor again because that is a fresh 0 -> 1 transition.
#
# usage: tests/m2_runtime.sh
# It needs clang, node and sha256sum, but neither build/x64lang nor fixtures:
# the mock IR stands in for lifted output. Last line: PASS: m2 runtime.
set -u

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK="$ROOT/build/m2-runtime"
FAILED=0
CASE_OK=1
wasm_code=0
native_code=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m2 runtime"
        exit 1
    fi
    echo "PASS: m2 runtime"
    exit 0
}

# Every build and test execution is serialised with flock $LOCK: other M2
# workers build and test in this repository at the same time. The documented
# invocation is `flock $LOCK ./tests/m2_runtime.sh`, and that outer flock keeps
# its fd open across exec. A child flock on the same file would block forever,
# so detect the inherited fd: when it is there the whole run already holds the
# lock and each call runs directly. Started without the outer flock, every call
# takes the lock itself.
LOCK_ABS=$(readlink -f "$LOCK" 2>/dev/null || printf '%s' "$LOCK")
under_lock=0
for fd in /proc/self/fd/*; do
    if [ "$(readlink -f "$fd" 2>/dev/null)" = "$LOCK_ABS" ]; then
        under_lock=1
        break
    fi
done
if [ "$under_lock" -eq 1 ]; then
    lock() { "$@"; }
else
    lock() { flock "$LOCK" "$@"; }
fi

for tool in "$CLANG" "$NODE" sha256sum; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m2_runtime.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x "$ROOT/scripts/build-wasm.sh" ]; then
    echo "m2_runtime.sh: $ROOT/scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
fi
mkdir -p "$WORK"
if [ "$under_lock" -eq 1 ]; then
    ok "running inside $LOCK: the outer lock serialises every call"
fi

# ---------------------------------------------------------------------------
# The mock lifted module.
# ---------------------------------------------------------------------------
cat > "$WORK/mock.c" <<'MOCK_C_EOF'
/* SPDX-License-Identifier: MIT */
/* mock.c — lifted-module stand-in for the M2 runtime self-check. */

/*
 * It defines the ABI a multi-module lifted program defines
 * (docs/m2-design.md §3.6 and §4.5): _start() -> i64, x64_addr and
 * x64_check_range over the 64 KiB rt window at 0x06000000, the eight M1
 * layout globals, the module metadata arrays, the dlsym export table and
 * x64_rt_base. _start() reads one scenario byte from stdin and calls the real
 * wasm/x64_runtime.c; tests/m2_runtime.sh checks stdout/stderr/exit on wasm32
 * and compares the same run with the native reference.
 *
 * Compiling with -DX64_NO_METADATA drops every @x64_mod_* and @x64_sym_*
 * definition to exercise the runtime's weak-metadata fallback; x64_rt_base
 * stays, so dlerror still has a guest buffer to write.
 */

typedef unsigned long long u64;
typedef long long i64;

#define GUEST_BASE 0x06000000ULL   /* == RT_BASE: the mock maps the rt window */
#define GUEST_SIZE 65536ULL

#define OFF_OUT 0x6000             /* transient host-to-guest output buffer */
#define OFF_STR 0x7000             /* guest-side scenario strings */
#define OFF_SEL 0x7f00             /* scenario selector byte */

static unsigned char g_mem[GUEST_SIZE];

/* Layout constants read by the runtime (docs/m1-design.md §2). */
u64 x64_image_base = 0x400000ULL;
u64 x64_image_size = 0x1000ULL;
u64 x64_stack_base = 0x7fffffe00000ULL;
u64 x64_stack_size = 65536ULL;
u64 x64_heap_base = 0x4000000ULL;
u64 x64_heap_size = 0x400000ULL;
u64 x64_mmap_base = 0x5000000ULL;
u64 x64_mmap_size = 0x1000000ULL;

/* The rt window itself; dlerror's buffer at +0x2000 lives inside it. */
u64 x64_rt_base = GUEST_BASE;
u64 x64_rt_size = GUEST_SIZE;

extern i64 __x64_syscall(void *st, i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5,
                         i64 a6);
extern i64 __x64_dlopen(i64 path_guest_addr, i64 flags);
extern i64 __x64_dlsym(i64 handle, i64 name_guest_addr);
extern i64 __x64_dlclose(i64 handle);
extern i64 __x64_dlerror(void);
extern void __x64_smc(i64 where, i64 addr, i64 width);
extern void __x64_bad_addr(i64 addr, i64 width);

/* The lifted module's %x64.state is { [16 x i64], i64, i64, i64, i64 }: gprs,
 * rip, rflags, fs_base, gs_base. The mock never sets a segment base; it only
 * has to hand the runtime a correctly shaped context (20 i64 slots, FS at 18
 * and GS at 19). */
static u64 g_state[20];

/* FS/GS accessors and the non-trapping window probe the real lifted module
 * exports (src/x64/lift.c6); arch_prctl lives in the runtime and links against
 * them. */
i64 x64_state_seg_base(void *st, i64 which)
{
    u64 *p = (u64 *)st;
    return (i64)p[which == 1 ? 18 : 19];
}

void x64_state_set_seg_base(void *st, i64 which, i64 base)
{
    u64 *p = (u64 *)st;
    p[which == 1 ? 18 : 19] = (u64)base;
}

i64 x64_probe(i64 addr, i64 width)
{
    u64 a = (u64)addr;
    u64 w = (u64)width;
    if (w != 0 && w <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - w)
            return 1;
    }
    return 0;
}

/* Same address rule as the lifter: window base, size, and no overflow. */
void *x64_addr(i64 addr, i64 width)
{
    u64 a = (u64)addr;
    u64 w = (u64)width;
    if (w <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - w)
            return (void *)(g_mem + off);
    }
    __x64_bad_addr(addr, width);
    __builtin_trap();
    return (void *)0;
}

void x64_check_range(i64 addr, i64 len)
{
    u64 a = (u64)addr;
    u64 n = (u64)len;
    if (n == 0)
        return;
    if (n <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - n)
            return;
    }
    __x64_bad_addr(addr, len);
    __builtin_trap();
}

static i64 sys(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    return __x64_syscall(g_state, nr, a1, a2, a3, a4, a5, a6);
}

static void exit_now(i64 code)
{
    sys(60, code, 0, 0, 0, 0, 0);
    __builtin_trap();
}

static i64 guest_addr(u64 off)
{
    return (i64)(GUEST_BASE + off);
}

/* Copy a host string into the guest scratch window and write it to fd. */
static void write_host(i64 fd, const char *s, i64 len)
{
    i64 i;
    for (i = 0; i < len; i++)
        g_mem[OFF_OUT + (u64)i] = (unsigned char)s[i];
    sys(1, fd, guest_addr(OFF_OUT), len, 0, 0, 0);
}

static void print_str(const char *s)
{
    i64 len = 0;
    while (s[len] != '\0')
        len++;
    write_host(1, s, len);
}

static void print_guest(i64 addr)
{
    i64 len = 0;
    if (addr == 0) {
        print_str("(null)");
        return;
    }
    while (*(const unsigned char *)x64_addr(addr + len, 1) != 0)
        len++;
    write_host(1, (const char *)x64_addr(addr, len), len);
}

static int append_str(char *buf, int off, const char *s)
{
    while (*s != '\0')
        buf[off++] = *s++;
    return off;
}

static int append_hex(char *buf, int off, u64 v)
{
    int shift;
    buf[off++] = '0';
    buf[off++] = 'x';
    for (shift = 60; shift >= 0; shift -= 4) {
        unsigned digit = (unsigned)((v >> shift) & 0xf);
        buf[off++] = (char)(digit < 10 ? '0' + (int)digit : 'a' + (int)digit - 10);
    }
    return off;
}

static int append_dec(char *buf, int off, i64 v)
{
    char digits[24];
    int count = 0;
    u64 mag = (u64)v;
    if (v < 0) {
        buf[off++] = '-';
        mag = (u64)(-(v + 1)) + 1; /* safe for INT64_MIN */
    }
    if (mag == 0)
        digits[count++] = '0';
    while (mag > 0) {
        digits[count++] = (char)('0' + (int)(mag % 10));
        mag = mag / 10;
    }
    while (count > 0)
        buf[off++] = digits[--count];
    return off;
}

static void print_kv_hex(const char *key, i64 value)
{
    char buf[96];
    int off = append_str(buf, 0, key);
    off = append_str(buf, off, "=");
    off = append_hex(buf, off, (u64)value);
    buf[off++] = '\n';
    write_host(1, buf, off);
}

static void print_kv_dec(const char *key, i64 value)
{
    char buf[96];
    int off = append_str(buf, 0, key);
    off = append_str(buf, off, "=");
    off = append_dec(buf, off, value);
    buf[off++] = '\n';
    write_host(1, buf, off);
}

/* Print key=<the dlerror string>, reading (and therefore clearing) it. */
static void print_error(const char *key)
{
    char buf[64];
    int off = append_str(buf, 0, key);
    off = append_str(buf, off, "=");
    write_host(1, buf, off);
    print_guest(__x64_dlerror());
    print_str("\n");
}

static void print_clear(const char *key)
{
    print_kv_dec(key, __x64_dlerror());
}

static i64 put_guest_string(u64 off, const char *s)
{
    u64 i;
    for (i = 0; s[i] != '\0'; i++)
        g_mem[off + i] = (unsigned char)s[i];
    g_mem[off + i] = 0;
    return guest_addr(off);
}

#ifndef X64_NO_METADATA
/* Module metadata (docs/m2-design.md §3.6). Module 0 is main; module 1 is a
 * DT_NEEDED library with a SONAME; module 2 is a --lib preload only. */
static const char mod_name_0[] = "main";
static const char mod_name_1[] = "libadd.so";
static const char mod_name_2[] = "libpreload.so";
static const char mod_soname_1[] = "libadd.so";

u64 x64_mod_count = 3;
const char *x64_mod_names[] = { mod_name_0, mod_name_1, mod_name_2 };
const char *x64_mod_soname[] = { 0, mod_soname_1, 0 };
u64 x64_mod_base[] = { 0x400000ULL, 0x11000000ULL, 0x12000000ULL };
u64 x64_mod_size[] = { 0x10000ULL, 0x10000ULL, 0x10000ULL };
u64 x64_mod_preload[] = { 0, 0, 1 };

/* Export table (docs/m2-design.md §4.5), sorted by (name, module id). */
static const char sym_add[] = "add";
static const char sym_add_data[] = "add_data";
static const char sym_main_data[] = "main_data";
static const char sym_main_func[] = "main_func";
static const char sym_preload_obj[] = "preload_obj";
static const char sym_shadow[] = "shadow";

u64 x64_sym_count = 7;
const char *x64_sym_names[] = {
    sym_add, sym_add_data, sym_main_data, sym_main_func,
    sym_preload_obj, sym_shadow, sym_shadow,
};
u64 x64_sym_addr[] = {
    0x11001000ULL, 0x11002000ULL, 0x40002000ULL, 0x40001000ULL,
    0x12003000ULL, 0x40003000ULL, 0x11003000ULL,
};
u64 x64_sym_mod[] = { 1, 1, 0, 0, 2, 0, 1 };
u64 x64_sym_kind[] = { 1, 2, 2, 1, 2, 1, 1 };
#endif /* X64_NO_METADATA */

/* Constructor dispatcher stub: the runtime must call it exactly on 0 -> 1. */
static u64 g_init_count;
static u64 g_init_last;

void x64_init_module(u64 mod)
{
    g_init_count++;
    g_init_last = mod;
}

/* --- scenarios --------------------------------------------------------- */

static i64 scenario_services(void)
{
    i64 p_soname = put_guest_string(OFF_STR + 0x000, "libadd.so");
    i64 p_path = put_guest_string(OFF_STR + 0x040, "/opt/lib/libadd.so");
    i64 p_nope = put_guest_string(OFF_STR + 0x080, "libnope.so");
    i64 p_preload_path = put_guest_string(OFF_STR + 0x0c0, "/opt/lib/libpreload.so");
    i64 p_preload = put_guest_string(OFF_STR + 0x100, "libpreload.so");
    i64 p_add = put_guest_string(OFF_STR + 0x140, "add");
    i64 p_add_data = put_guest_string(OFF_STR + 0x180, "add_data");
    i64 p_main_func = put_guest_string(OFF_STR + 0x1c0, "main_func");
    i64 p_shadow = put_guest_string(OFF_STR + 0x200, "shadow");
    i64 p_preload_obj = put_guest_string(OFF_STR + 0x240, "preload_obj");
    i64 h;

    /* DT_SONAME match. */
    h = __x64_dlopen(p_soname, 1);          /* RTLD_LAZY */
    print_kv_dec("soname", h);

    /* Basename match: the last path component names the same module. */
    h = __x64_dlopen(p_path, 3);            /* RTLD_LAZY | RTLD_NOW */
    print_kv_dec("basename", h);

    /* Repeat: same handle; module 1 was loaded at startup, so no ctor runs. */
    h = __x64_dlopen(p_soname, 2);          /* RTLD_NOW */
    print_kv_dec("repeat", h);
    print_kv_dec("add_init", (i64)g_init_count);

    /* dlopen(NULL) is the main program handle. */
    h = __x64_dlopen(0, 1);
    print_kv_dec("null", h);

    /* Unsupported flag bit 0x8 fails before touching the module list. */
    h = __x64_dlopen(p_soname, 0x108);      /* RTLD_GLOBAL | 0x8 */
    print_kv_dec("badflags", h);
    print_error("badflags_err");
    print_clear("cleared");

    /* Unknown library: the closed-world error and the clear-on-read rule. */
    h = __x64_dlopen(p_nope, 1);
    print_kv_dec("unknown", h);
    print_error("unknown_err");
    print_clear("cleared2");

    /* Export table: function and object addresses are guest addresses. */
    print_kv_hex("fn", __x64_dlsym(2, p_add));
    print_kv_hex("obj", __x64_dlsym(2, p_add_data));
    print_kv_hex("main_fn", __x64_dlsym(1, p_main_func));
    print_kv_hex("global_add", __x64_dlsym(0, p_add));
    print_kv_hex("shadow_m0", __x64_dlsym(0, p_shadow));
    print_kv_hex("shadow_m1", __x64_dlsym(2, p_shadow));

    /* Preload-only module: invisible to dlsym(0) until RTLD_GLOBAL. */
    print_kv_dec("hidden", __x64_dlsym(0, p_preload_obj));
    print_error("hidden_err");
    print_clear("cleared3");

    /* RTLD_LOCAL open: 0 -> 1 runs the constructor exactly once. */
    h = __x64_dlopen(p_preload_path, 1);    /* RTLD_LAZY == RTLD_LOCAL */
    print_kv_dec("local", h);
    print_kv_dec("init_count", (i64)g_init_count);
    print_kv_dec("init_mod", (i64)g_init_last);
    h = __x64_dlopen(p_preload_path, 2);
    print_kv_dec("local_repeat", h);
    print_kv_dec("init_repeat", (i64)g_init_count);
    print_kv_hex("local_obj", __x64_dlsym(3, p_preload_obj));
    print_kv_dec("local_hidden", __x64_dlsym(0, p_preload_obj));
    print_error("local_hidden_err");
    print_clear("cleared4");

    /* RTLD_NEXT is a documented M2 refusal. */
    print_kv_dec("next", __x64_dlsym(-1, p_add));
    print_error("next_err");
    print_clear("cleared5");

    /* RTLD_GLOBAL makes the preload module visible to dlsym(0). */
    h = __x64_dlopen(p_preload, 0x102);     /* RTLD_NOW | RTLD_GLOBAL */
    print_kv_dec("global", h);
    print_kv_dec("init_global", (i64)g_init_count);
    print_kv_hex("global_obj", __x64_dlsym(0, p_preload_obj));
    print_clear("no_error");

    /* Invalid handles are diagnosed, never guessed. */
    print_kv_dec("bad_handle", __x64_dlsym(99, p_add));
    print_error("bad_handle_err");
    print_clear("cleared6");

    print_kv_dec("close_zero", __x64_dlclose(0));
    print_error("close_zero_err");
    print_kv_dec("close_next", __x64_dlclose(-1));
    print_error("close_next_err");
    print_kv_dec("close_bad", __x64_dlclose(99));
    print_error("close_bad_err");
    print_clear("cleared7");

    /* dlclose only decrements; the mapping, data and globals stay. */
    print_kv_dec("close_valid", __x64_dlclose(3));
    print_kv_dec("close_again", __x64_dlclose(3));
    print_kv_dec("close_floor1", __x64_dlclose(3));
    print_kv_dec("close_floor2", __x64_dlclose(3));
    print_kv_hex("sticky", __x64_dlsym(0, p_preload_obj));
    print_clear("sticky_error");

    /* 0 -> 1 after a full close runs the constructor again. */
    h = __x64_dlopen(p_preload, 0x102);
    print_kv_dec("reopen", h);
    print_kv_dec("reopen_init", (i64)g_init_count);

    /* dlopen(NULL) still returns the main program. */
    print_kv_dec("null2", __x64_dlopen(0, 2));
    return 0;
}

static i64 scenario_smc(void)
{
    /* Every store into an executable segment reaches this diagnostic through
     * @x64_store_addr (docs/m2-design.md §9). The mock calls the runtime
     * entry directly because there is no lifted code here to patch. */
    __x64_smc(0x4011a8, 0x401200, 1);
    return 0;
}

static i64 scenario_long_path(void)
{
    u64 i;
    i64 path = guest_addr(OFF_STR);
    for (i = 0; i < 300; i++)
        g_mem[OFF_STR + i] = (unsigned char)'A';
    print_kv_dec("long_path", __x64_dlopen(path, 1));
    print_error("long_path_err");
    print_clear("cleared");
    return 0;
}

static i64 scenario_no_metadata(void)
{
    i64 p_add = put_guest_string(OFF_STR + 0x000, "add");
    i64 p_nope = put_guest_string(OFF_STR + 0x040, "libnope.so");

    print_kv_dec("no_meta_dlopen", __x64_dlopen(p_nope, 1));
    print_error("no_meta_dlopen_err");
    print_clear("no_meta_clear");
    print_kv_dec("no_meta_dlsym", __x64_dlsym(0, p_add));
    print_error("no_meta_dlsym_err");
    print_clear("no_meta_clear2");
    print_kv_dec("no_meta_dlclose", __x64_dlclose(1));
    print_error("no_meta_dlclose_err");
    print_clear("no_meta_clear3");
    /* Flag validation still runs first when metadata is absent. */
    print_kv_dec("badflags", __x64_dlopen(p_nope, 8));
    print_error("badflags_err");
    print_clear("badflags_clear");
    return 0;
}

i64 _start(void)
{
    i64 selected = 0;
    if (sys(0, 0, guest_addr(OFF_SEL), 1, 0, 0, 0) == 1)
        selected = (i64)g_mem[OFF_SEL];
    switch (selected) {
    case 0:
        exit_now(scenario_services());
        break;
    case 1:
        exit_now(scenario_smc());
        break;
    case 2:
        exit_now(scenario_long_path());
        break;
    case 3:
        exit_now(scenario_no_metadata());
        break;
    default:
        exit_now(9);
        break;
    }
    __builtin_trap();
    return 0;
}
MOCK_C_EOF

# ---------------------------------------------------------------------------
# The Node driver around wasm/host-node.mjs: stdin is the scenario byte,
# collected guest stdout/stderr are replayed, and the runner exits with the
# guest status.
# ---------------------------------------------------------------------------
cat > "$WORK/run.mjs" <<'RUN_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* run.mjs — drive the mock lifted module through wasm/host-node.mjs. */

import { readFileSync } from 'node:fs';
import { createRuntime } from '../../wasm/host-node.mjs';

const outChunks = [];
const errChunks = [];

const sink = (chunks) => ({
    write(bytes) {
        chunks.push(Buffer.from(bytes));
    },
});

async function main() {
    const wasm = readFileSync(process.env.X64_MOCK_WASM);
    const stdin = readFileSync(0);
    const runtime = await createRuntime({
        wasm,
        stdin,
        stdout: sink(outChunks),
        stderr: sink(errChunks),
    });
    const { exitCode } = await runtime.run();
    process.stdout.write(Buffer.concat(outChunks));
    process.stderr.write(Buffer.concat(errChunks));
    process.exitCode = exitCode;
}

main().catch((error) => {
    const text = error && error.stack ? error.stack : String(error);
    process.stderr.write(`x64lang: harness error: ${text}\n`);
    process.exitCode = 99;
});
RUN_MJS_EOF

# ---------------------------------------------------------------------------
# Build the mock: IR first, then the real runtime through build-wasm.sh.
# ---------------------------------------------------------------------------
say "building the mock M2 lifted module"
if lock "$CLANG" -O1 -S -emit-llvm -fno-stack-protector -Wno-override-module \
        "$WORK/mock.c" -o "$WORK/mock.ll" 2> "$WORK/mock-ll.log"; then
    ok "clang emitted target-neutral mock IR"
else
    cat "$WORK/mock-ll.log"
    bad "clang could not emit the mock IR"
    finish
fi

if lock "$ROOT/scripts/build-wasm.sh" "$WORK/mock.ll" "$WORK/mock.wasm" \
        2> "$WORK/mock-wasm.log"; then
    ok "build-wasm.sh linked the mock with wasm/x64_runtime.c for wasm32"
else
    cat "$WORK/mock-wasm.log"
    bad "the wasm32 build of the mock failed"
    finish
fi

if lock "$ROOT/scripts/build-wasm.sh" --native "$WORK/mock.ll" "$WORK/mock.native" \
        2> "$WORK/mock-native.log"; then
    ok "build-wasm.sh linked the native differential reference"
else
    cat "$WORK/mock-native.log"
    bad "the native build of the mock failed"
    finish
fi

if lock "$CLANG" -O1 -S -emit-llvm -fno-stack-protector -Wno-override-module \
        -DX64_NO_METADATA "$WORK/mock.c" -o "$WORK/mock-nometa.ll" \
        2> "$WORK/mock-nometa-ll.log"; then
    ok "clang emitted the metadata-less mock IR"
else
    cat "$WORK/mock-nometa-ll.log"
    bad "clang could not emit the metadata-less mock IR"
    finish
fi

if lock "$ROOT/scripts/build-wasm.sh" "$WORK/mock-nometa.ll" "$WORK/mock-nometa.wasm" \
        2> "$WORK/mock-nometa-wasm.log"; then
    ok "the weak-metadata mock still links (dlopen/dlsym/dlclose are undefined-weak)"
else
    cat "$WORK/mock-nometa-wasm.log"
    bad "the wasm32 build without metadata failed"
    finish
fi

say "building the same IR twice must give the same wasm bytes"
if lock "$ROOT/scripts/build-wasm.sh" "$WORK/mock.ll" "$WORK/mock-second.wasm" \
        > "$WORK/mock-second.log" 2>&1; then
    first_hash=$(awk '{print $1}' "$WORK/mock.wasm.sha256")
    second_hash=$(awk '{print $1}' "$WORK/mock-second.wasm.sha256")
    if [ -n "$first_hash" ] && [ "$first_hash" = "$second_hash" ]; then
        ok "sha256 $first_hash reproduced by the second build"
    else
        bad "sha256 differs: $first_hash vs $second_hash"
    fi
    if cmp -s "$WORK/mock.wasm" "$WORK/mock-second.wasm"; then
        ok "the two .wasm files are byte identical"
    else
        bad "the two .wasm files differ"
    fi
else
    cat "$WORK/mock-second.log"
    bad "the second build failed"
fi

# ---------------------------------------------------------------------------
# Expected transcripts.
# ---------------------------------------------------------------------------
cat > "$WORK/expected-services.txt" <<'EXPECTED_EOF'
soname=2
basename=2
repeat=2
add_init=0
null=1
badflags=0
badflags_err=unsupported dlopen flags 0x0000000000000108
cleared=0
unknown=0
unknown_err=cannot dlopen 'libnope.so': not lifted (M2 lifts only --lib/DT_NEEDED inputs)
cleared2=0
fn=0x0000000011001000
obj=0x0000000011002000
main_fn=0x0000000040001000
global_add=0x0000000011001000
shadow_m0=0x0000000040003000
shadow_m1=0x0000000011003000
hidden=0
hidden_err=undefined symbol 'preload_obj' (handle 0)
cleared3=0
local=3
init_count=1
init_mod=2
local_repeat=3
init_repeat=1
local_obj=0x0000000012003000
local_hidden=0
local_hidden_err=undefined symbol 'preload_obj' (handle 0)
cleared4=0
next=0
next_err=RTLD_NEXT is not supported in M2
cleared5=0
global=3
init_global=1
global_obj=0x0000000012003000
no_error=0
bad_handle=0
bad_handle_err=invalid dlsym handle 0x0000000000000063
cleared6=0
close_zero=-1
close_zero_err=invalid dlclose handle 0x0000000000000000
close_next=-1
close_next_err=invalid dlclose handle 0xffffffffffffffff
close_bad=-1
close_bad_err=invalid dlclose handle 0x0000000000000063
cleared7=0
close_valid=0
close_again=0
close_floor1=0
close_floor2=0
sticky=0x0000000012003000
sticky_error=0
reopen=3
reopen_init=2
null2=1
EXPECTED_EOF

cat > "$WORK/expected-long-path.txt" <<'EXPECTED_EOF'
long_path=0
long_path_err=dlopen path is longer than 255 bytes or not NUL-terminated
cleared=0
EXPECTED_EOF

cat > "$WORK/expected-nometa.txt" <<'EXPECTED_EOF'
no_meta_dlopen=0
no_meta_dlopen_err=cannot dlopen: no M2 module metadata in this build
no_meta_clear=0
no_meta_dlsym=0
no_meta_dlsym_err=cannot dlsym: no M2 module metadata in this build
no_meta_clear2=0
no_meta_dlclose=-1
no_meta_dlclose_err=cannot dlclose: no M2 module metadata in this build
no_meta_clear3=0
badflags=0
badflags_err=unsupported dlopen flags 0x0000000000000008
badflags_clear=0
EXPECTED_EOF

# ---------------------------------------------------------------------------
# Scenario helpers.
# ---------------------------------------------------------------------------
case_fail() { CASE_OK=0; bad "$*"; }
case_done() { if [ "$CASE_OK" -eq 1 ]; then ok "$1"; fi; CASE_OK=1; }

make_stdin() { # $1 scenario number
    printf "\\$(printf '%03o' "$1")" > "$WORK/stdin.bin"
}

X64_MOCK_WASM=$WORK/mock.wasm
export X64_MOCK_WASM

run_wasm() { # $1 scenario, optional $2 wasm file
    if [ $# -ge 2 ]; then
        X64_MOCK_WASM=$2
    else
        X64_MOCK_WASM=$WORK/mock.wasm
    fi
    make_stdin "$1"
    wasm_code=0
    lock "$NODE" "$WORK/run.mjs" < "$WORK/stdin.bin" \
        > "$WORK/wasm.out" 2> "$WORK/wasm.err" || wasm_code=$?
}

run_native() { # $1 scenario
    make_stdin "$1"
    native_code=0
    lock "$WORK/mock.native" < "$WORK/stdin.bin" \
        > "$WORK/native.out" 2> "$WORK/native.err" || native_code=$?
}

assert_exit() { # $1 label, $2 want, $3 got
    if [ "$3" -ne "$2" ]; then
        case_fail "$1: exit $3, want $2"
    fi
}

assert_exact() { # $1 label, $2 file, $3 expected text with printf %b escapes
    printf '%b' "$3" > "$WORK/expect.bin"
    if ! cmp -s "$WORK/expect.bin" "$2"; then
        case_fail "$1: content differs from expected"
        od -An -c "$2" | sed -n '1,3p' | sed 's/^/    got: /'
    fi
}

assert_file() { # $1 label, $2 got file, $3 expected file
    if ! cmp -s "$3" "$2"; then
        case_fail "$1: transcript differs from $3"
        diff -u "$3" "$2" | sed -n '1,24p' | sed 's/^/    /'
    fi
}

# lines_ok <label> <file> <exact line>...: one ok line per feature, so the
# run reports every scenario in the card instead of a single aggregate.
lines_ok() {
    lines_label=$1
    lines_file=$2
    shift 2
    lines_good=1
    for lines_want in "$@"; do
        if ! grep -Fxq "$lines_want" "$lines_file"; then
            bad "$lines_label: missing line \"$lines_want\""
            lines_good=0
        fi
    done
    if [ "$lines_good" -eq 1 ]; then
        ok "$lines_label"
    fi
}

# ---------------------------------------------------------------------------
# Scenario 0: the dlopen/dlsym/dlclose/dlerror transcript on wasm32.
# ---------------------------------------------------------------------------
say "M2 runtime services on wasm32"
CASE_OK=1
run_wasm 0
assert_exit "scenario 0" 0 "$wasm_code"
assert_file "scenario 0 stdout" "$WORK/wasm.out" "$WORK/expected-services.txt"
assert_exact "scenario 0 stderr" "$WORK/wasm.err" ''
case_done "scenario 0 (full libdl transcript is deterministic)"

lines_ok "dlopen resolves DT_SONAME -> handle 2" "$WORK/wasm.out" \
    'soname=2'
lines_ok "dlopen resolves a path basename -> the same handle" "$WORK/wasm.out" \
    'basename=2'
lines_ok "repeat dlopen returns the same handle without re-running init" \
    "$WORK/wasm.out" 'repeat=2' 'add_init=0'
lines_ok "dlopen(NULL) returns the main program handle" "$WORK/wasm.out" \
    'null=1'
lines_ok "unsupported dlopen flags fail with the exact dlerror" "$WORK/wasm.out" \
    'badflags=0' 'badflags_err=unsupported dlopen flags 0x0000000000000108' 'cleared=0'
lines_ok "unknown library is a closed-world dlerror that clears on read" \
    "$WORK/wasm.out" 'unknown=0' \
    "unknown_err=cannot dlopen 'libnope.so': not lifted (M2 lifts only --lib/DT_NEEDED inputs)" \
    'cleared2=0'
lines_ok "dlsym returns function and object guest addresses" "$WORK/wasm.out" \
    'fn=0x0000000011001000' 'obj=0x0000000011002000' 'main_fn=0x0000000040001000' \
    'global_add=0x0000000011001000'
lines_ok "dlsym(0) follows global scope order (module 0 shadow wins)" \
    "$WORK/wasm.out" 'shadow_m0=0x0000000040003000' 'shadow_m1=0x0000000011003000'
lines_ok "RTLD_LOCAL hides the module from dlsym(0) but init runs once" \
    "$WORK/wasm.out" 'hidden=0' 'local=3' 'init_count=1' 'init_mod=2' \
    'local_repeat=3' 'init_repeat=1' 'local_obj=0x0000000012003000' 'local_hidden=0'
lines_ok "RTLD_GLOBAL makes the module visible to dlsym(0)" "$WORK/wasm.out" \
    'global=3' 'init_global=1' 'global_obj=0x0000000012003000' 'no_error=0'
lines_ok "RTLD_NEXT is refused with its documented dlerror" "$WORK/wasm.out" \
    'next=0' 'next_err=RTLD_NEXT is not supported in M2' 'cleared5=0'
lines_ok "invalid dlsym and dlclose handles are diagnosed" "$WORK/wasm.out" \
    'bad_handle=0' 'bad_handle_err=invalid dlsym handle 0x0000000000000063' \
    'close_zero=-1' 'close_zero_err=invalid dlclose handle 0x0000000000000000' \
    'close_next=-1' 'close_next_err=invalid dlclose handle 0xffffffffffffffff' \
    'close_bad=-1' 'close_bad_err=invalid dlclose handle 0x0000000000000063' \
    'cleared7=0'
lines_ok "dlclose decrements to zero, never unloads, keeps global scope" \
    "$WORK/wasm.out" 'close_valid=0' 'close_again=0' 'close_floor1=0' \
    'close_floor2=0' 'sticky=0x0000000012003000' 'sticky_error=0'
lines_ok "a fresh 0 -> 1 reopen runs the constructor again" "$WORK/wasm.out" \
    'reopen=3' 'reopen_init=2' 'null2=1'

# ---------------------------------------------------------------------------
# Scenario 1: the SMC diagnostic and its exact exit status.
# ---------------------------------------------------------------------------
say "self-modifying code diagnostic"
CASE_OK=1
run_wasm 1
assert_exit "scenario 1" 132 "$wasm_code"
assert_exact "scenario 1 stdout" "$WORK/wasm.out" ''
assert_exact "scenario 1 stderr" "$WORK/wasm.err" \
    'x64lang: self-modifying code at 0x00000000004011a8: write to 0x0000000000401200 width 1\n'
case_done "SMC writes the exact diagnostic to fd 2 and exits 132"

# ---------------------------------------------------------------------------
# Scenario 2: the name scan is capped, so a missing NUL cannot run away.
# ---------------------------------------------------------------------------
say "path/name scan cap"
CASE_OK=1
run_wasm 2
assert_exit "scenario 2" 0 "$wasm_code"
assert_file "scenario 2 stdout" "$WORK/wasm.out" "$WORK/expected-long-path.txt"
assert_exact "scenario 2 stderr" "$WORK/wasm.err" ''
case_done "a path without a NUL terminator fails after 255 bytes"

# ---------------------------------------------------------------------------
# Scenario 3: no metadata at all (the weak-declaration fallback).
# ---------------------------------------------------------------------------
say "runtime linked without M2 metadata (weak symbols)"
CASE_OK=1
run_wasm 3 "$WORK/mock-nometa.wasm"
assert_exit "scenario 3" 0 "$wasm_code"
assert_file "scenario 3 stdout" "$WORK/wasm.out" "$WORK/expected-nometa.txt"
assert_exact "scenario 3 stderr" "$WORK/wasm.err" ''
case_done "no metadata: dlopen/dlsym/dlclose fail clearly, dlerror still works"

# ---------------------------------------------------------------------------
# The native reference must agree byte for byte on every scenario.
# ---------------------------------------------------------------------------
say "native x86-64 reference agrees with wasm32"
for scenario in 0 1 2; do
    run_wasm "$scenario"
    wasm_status=$wasm_code
    cp "$WORK/wasm.out" "$WORK/wasm-ref.out"
    cp "$WORK/wasm.err" "$WORK/wasm-ref.err"
    run_native "$scenario"
    CASE_OK=1
    assert_exit "scenario $scenario native" "$wasm_status" "$native_code"
    if ! cmp -s "$WORK/wasm-ref.out" "$WORK/native.out"; then
        case_fail "scenario $scenario native stdout differs from wasm32"
    fi
    if ! cmp -s "$WORK/wasm-ref.err" "$WORK/native.err"; then
        case_fail "scenario $scenario native stderr differs from wasm32"
    fi
    case_done "scenario $scenario native differential (stdout, stderr, exit)"
done

finish
