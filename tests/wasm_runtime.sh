#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/wasm_runtime.sh — self-check for wasm/x64_runtime.c and wasm/host-node.mjs.
#
# The lifter emits a module that defines the guest address model and the layout
# globals; this script builds a mock with exactly that ABI (written below into
# build/, never committed), links it with the real runtime for wasm32 and for
# the native x86-64 reference, and drives both:
#
#   - write / read / writev / close / brk / mmap / munmap / clock_gettime /
#     getpid / exit / exit_group, plus -errno paths and zero-length transfers;
#   - __x64_bad_addr (exit 134, address and width in the message) and
#     __x64_trap reasons 1..4 (exit 132);
#   - a deterministic double build of the mock .wasm (same sha256);
#   - the ten wasm import names and both host sink kinds.
#
# usage: tests/wasm_runtime.sh
# It needs clang, node and sha256sum, but neither build/x64lang nor fixtures:
# the mock IR stands in for lifted output. Last line: PASS: wasm runtime M1.
set -u

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
NODE=${NODE:-node}
WORK="$ROOT/build/wasm-runtime"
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
        echo "FAIL: wasm runtime M1"
        exit 1
    fi
    echo "PASS: wasm runtime M1"
    exit 0
}

for tool in "$CLANG" "$NODE" sha256sum; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "wasm_runtime.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x "$ROOT/scripts/build-wasm.sh" ]; then
    echo "wasm_runtime.sh: $ROOT/scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
fi
mkdir -p "$WORK"

# ---------------------------------------------------------------------------
# The mock lifted module.
# ---------------------------------------------------------------------------
cat > "$WORK/mock.c" <<'MOCK_C_EOF'
/* SPDX-License-Identifier: MIT */
/* mock.c — a lifted-module stand-in for the M1 runtime self-check. */

/*
 * It defines exactly the ABI a lifted module defines (docs/m1-design.md §2):
 * _start() -> i64, x64_addr(addr, width) over one 64 KiB guest window,
 * x64_check_range(addr, len), and the eight layout globals. _start() reads one
 * scenario byte from stdin and drives the real runtime; tests/wasm_runtime.sh
 * checks stdout/stderr/exit on wasm32 and compares the same run natively.
 */

typedef unsigned long long u64;
typedef long long i64;

#define GUEST_BASE 0x40000000ULL
#define GUEST_SIZE 65536ULL

/* The mmap window is real host memory in a lifted module: the runtime hands
 * out guest addresses inside it and zeroes a range it reuses from the free
 * list through x64_addr(). The mock backs it for the same reason, so the
 * reuse path (scenario_mmap) has bytes to clear. */
#define MMAP_BASE 0x5000000ULL
#define MMAP_SIZE 0x1000000ULL

/* Guest-memory scratch offsets, all inside the 64 KiB window. */
#define OFF_MSG 0
#define OFF_IOV 1024
#define OFF_TS  2048
#define OFF_BUF 4096
#define OFF_SEL 8192

static unsigned char g_mem[GUEST_SIZE];
static unsigned char g_mmap_win[MMAP_SIZE];

/* Layout constants read by the runtime; it never repeats these numbers.
 * The stack window is inside this mock's addressable 64 KiB so that the
 * native build's mandatory process-mode initial stack (M3) is writable; the
 * wasm build has no process interface and never touches it (§2.8). */
u64 x64_image_base = 0x400000ULL;
u64 x64_image_size = 0x1000ULL;
u64 x64_stack_base = 0x40000000ULL;
u64 x64_stack_size = 65536ULL;
u64 x64_heap_base = 0x4000000ULL;
u64 x64_heap_size = 0x400000ULL;
u64 x64_mmap_base = MMAP_BASE;
u64 x64_mmap_size = MMAP_SIZE;

extern i64 __x64_syscall(void *st, i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5,
                         i64 a6);
extern void __x64_bad_addr(i64 addr, i64 width);
extern void __x64_trap(i64 where, i64 reason);
/* M3 ABI 3: @_start's initial-stack entry point. */
extern unsigned long long x64_init_stack(void);

/* The lifted module's %x64.state is { [16 x i64], i64, i64, i64, i64 }: gprs,
 * rip, rflags, fs_base, gs_base. This mock never sets a segment base, so it
 * only has to hand the runtime a correctly shaped context (20 i64 slots, FS at
 * 18 and GS at 19). */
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

/* Host byte behind guest address `a`, or 0 when [a, a+w) is outside both
 * windows. Same address rule as the lifter: base, size, and no overflow in
 * addr+width. */
static unsigned char *win_host(u64 a, u64 w)
{
    u64 off;

    if (w <= GUEST_SIZE) {
        off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - w)
            return g_mem + off;
    }
    if (w <= MMAP_SIZE) {
        off = a - MMAP_BASE;
        if (a >= MMAP_BASE && off <= MMAP_SIZE - w)
            return g_mmap_win + off;
    }
    return (unsigned char *)0;
}

i64 x64_probe(i64 addr, i64 width)
{
    u64 w = (u64)width;

    if (w != 0 && win_host((u64)addr, w) != (unsigned char *)0)
        return 1;
    return 0;
}

void *x64_addr(i64 addr, i64 width)
{
    unsigned char *p = win_host((u64)addr, (u64)width);

    if (p != (unsigned char *)0)
        return (void *)p;
    __x64_bad_addr(addr, width);
    __builtin_trap();
    return (void *)0;
}

void x64_check_range(i64 addr, i64 len)
{
    u64 n = (u64)len;

    if (n == 0)
        return;
    if (win_host((u64)addr, n) != (unsigned char *)0)
        return;
    __x64_bad_addr(addr, len);
    __builtin_trap();
}

static i64 sys(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    return __x64_syscall(g_state, nr, a1, a2, a3, a4, a5, a6);
}

static i64 guest_addr(u64 off)
{
    return (i64)(GUEST_BASE + off);
}

static i64 guest_write(i64 fd, const char *s, i64 len)
{
    i64 i;
    for (i = 0; i < len; i++)
        g_mem[OFF_MSG + (u64)i] = (unsigned char)s[i];
    return sys(1, fd, guest_addr(OFF_MSG), len, 0, 0, 0);
}

static i64 guest_puts(i64 fd, const char *s)
{
    i64 len = 0;
    while (s[len] != '\0')
        len++;
    return guest_write(fd, s, len);
}

static void exit_now(i64 code)
{
    sys(60, code, 0, 0, 0, 0, 0);
    __builtin_trap();
}

static void put_u64_guest(u64 off, u64 v)
{
    int i;
    for (i = 0; i < 8; i++)
        g_mem[off + (u64)i] = (unsigned char)(v >> (8 * i));
}

static u64 get_u64_guest(u64 off)
{
    u64 v = 0;
    int i;
    for (i = 0; i < 8; i++)
        v |= (u64)g_mem[off + (u64)i] << (8 * i);
    return v;
}

static i64 finish(i64 rc)
{
    if (rc != 0)
        exit_now(100 + rc);
    exit_now(0);
    return 0;
}

/* --- scenarios --------------------------------------------------------- */

static i64 scenario_write(void)
{
    i64 out = guest_puts(1, "write-ok\n");
    i64 err = guest_puts(2, "write-err\n");
    if (out != 9 || err != 10)
        return 1;
    return 0;
}

static i64 scenario_read(void)
{
    /* count 0 with a wild pointer must return 0 and touch nothing. */
    if (sys(0, 0, 0xdead, 0, 0, 0, 0) != 0)
        return 1;
    for (;;) {
        i64 n = sys(0, 0, guest_addr(OFF_BUF), 16, 0, 0, 0);
        if (n < 0)
            return 2;
        if (n == 0)
            return 0;
        if (sys(1, 1, guest_addr(OFF_BUF), n, 0, 0, 0) != n)
            return 3;
    }
}

static i64 scenario_writev(void)
{
    static const char alpha[] = "alpha";
    static const char beta[] = "beta\n";
    i64 i;
    for (i = 0; i < 5; i++) {
        g_mem[OFF_BUF + (u64)i] = (unsigned char)alpha[i];
        g_mem[OFF_BUF + 8 + (u64)i] = (unsigned char)beta[i];
    }
    put_u64_guest(OFF_IOV, GUEST_BASE + OFF_BUF);
    put_u64_guest(OFF_IOV + 8, 5);
    put_u64_guest(OFF_IOV + 16, 0xdead); /* a zero-length iovec is skipped */
    put_u64_guest(OFF_IOV + 24, 0);
    put_u64_guest(OFF_IOV + 32, GUEST_BASE + OFF_BUF + 8);
    put_u64_guest(OFF_IOV + 40, 5);
    if (sys(20, 1, guest_addr(OFF_IOV), 3, 0, 0, 0) != 10)
        return 1;
    return 0;
}

static i64 scenario_close(void)
{
    if (guest_puts(1, "before-close\n") != 13)
        return 1;
    if (sys(3, 1, 0, 0, 0, 0, 0) != 0)
        return 2;
    if (guest_write(1, "x", 1) != -9)
        return 3;
    if (sys(3, 1, 0, 0, 0, 0, 0) != -9)
        return 4;
    if (guest_puts(2, "close-ok\n") != 9)
        return 5;
    return 0;
}

static i64 scenario_brk(void)
{
    u64 base = x64_heap_base;
    u64 size = x64_heap_size;
    if (sys(12, 0, 0, 0, 0, 0, 0) != (i64)base)
        return 1;
    if (sys(12, (i64)(base + 4096), 0, 0, 0, 0, 0) != (i64)(base + 4096))
        return 2;
    if (sys(12, 0, 0, 0, 0, 0, 0) != (i64)(base + 4096))
        return 3;
    if (sys(12, (i64)(base + size + 1), 0, 0, 0, 0, 0) != (i64)(base + 4096))
        return 4;
    if (sys(12, (i64)(base + size), 0, 0, 0, 0, 0) != (i64)(base + size))
        return 5;
    if (sys(12, 0, 0, 0, 0, 0, 0) != (i64)(base + size))
        return 6;
    if (sys(12, (i64)(base - 1), 0, 0, 0, 0, 0) != (i64)(base + size))
        return 7;
    if (sys(12, (i64)base, 0, 0, 0, 0, 0) != (i64)base)
        return 8;
    if (guest_puts(1, "brk-ok\n") != 7)
        return 9;
    return 0;
}

static i64 scenario_mmap(void)
{
    u64 base = x64_mmap_base;
    u64 size = x64_mmap_size;
    i64 first = sys(9, 0, 4096, 3, 0x22, -1, 0);
    i64 second = sys(9, 0, 1, 3, 0x22, -1, 0);
    if (first != (i64)base)
        return 1;
    if (second != (i64)(base + 4096))
        return 2;
    if (sys(9, 0, 0, 3, 0x22, -1, 0) != -22)            /* len 0 */
        return 3;
    if (sys(9, 0, 4096, 3, 0x21, -1, 0) != -22)        /* MAP_SHARED */
        return 4;
    if (sys(9, 0, 4096, 3, 0x02, -1, 0) != -19)        /* not anonymous */
        return 5;
    if (sys(9, 0, 4096, 3, 0x22, 0, 0) != -22)         /* fd != -1 */
        return 6;
    if (sys(9, 0, 4096, 3, 0x22, -1, 4096) != -22)     /* offset != 0 */
        return 7;
    if (sys(9, 0, 4096, 8, 0x22, -1, 0) != -22)        /* bad prot */
        return 8;
    if (sys(9, 0, (i64)size, 3, 0x22, -1, 0) != -12)   /* window exhausted */
        return 9;
    if (sys(9, 0, 0x7fffffffffffffffLL, 3, 0x22, -1, 0) != -12)
        return 10;
    /* Dirty both pages so the reuse below has something to prove: a range
     * taken back from the free list is zero-filled like a fresh mapping. */
    *(volatile unsigned char *)x64_addr(first, 1) = 0xAB;
    *(volatile unsigned char *)x64_addr(second + 4095, 1) = 0xCD;
    if (sys(11, first, 4096, 0, 0, 0, 0) != 0)
        return 11;
    if (sys(11, first, 4096, 0, 0, 0, 0) != -22)       /* already freed */
        return 12;
    if (sys(11, first + 1, 4096, 0, 0, 0, 0) != -22)   /* unaligned */
        return 13;
    if (sys(11, second, 4096, 0, 0, 0, 0) != 0)
        return 14;
    if (sys(9, 0, 4096, 3, 0x22, -1, 0) != first)
        return 15;                                     /* freed space is reused */
    if (*(volatile unsigned char *)x64_addr(first, 1) != 0
        || *(volatile unsigned char *)x64_addr(first + 4095, 1) != 0)
        return 16;                                     /* ... and reads as zero */
    /* The two freed pages merged into one hole, so an 8 KiB request fits it
     * without moving the bump pointer. */
    if (sys(11, first, 4096, 0, 0, 0, 0) != 0)
        return 17;
    if (sys(9, 0, 8192, 3, 0x22, -1, 0) != first)
        return 18;                                     /* coalesced reuse */
    if (guest_puts(1, "mmap-ok\n") != 8)
        return 19;
    return 0;
}

static i64 scenario_clock(void)
{
    i64 ts = guest_addr(OFF_TS);
    u64 sec;
    u64 nsec;
    if (sys(228, 0, ts, 0, 0, 0, 0) != 0)
        return 1;
    sec = get_u64_guest(OFF_TS);
    nsec = get_u64_guest(OFF_TS + 8);
    if (sec < 1000000000ULL || nsec >= 1000000000ULL)
        return 2;
    if (sys(228, 1, ts, 0, 0, 0, 0) != 0)
        return 3;
    sec = get_u64_guest(OFF_TS);
    nsec = get_u64_guest(OFF_TS + 8);
    if (sec >= 1000000000ULL || nsec >= 1000000000ULL)
        return 4;
    if (sys(228, 3, ts, 0, 0, 0, 0) != -22)            /* unsupported clock */
        return 5;
    if (guest_puts(1, "clock-ok\n") != 9)
        return 6;
    return 0;
}

static i64 append_u64(char *buf, i64 off, u64 v)
{
    char digits[20];
    int count = 0;
    if (v == 0)
        digits[count++] = '0';
    while (v > 0) {
        digits[count++] = (char)('0' + (int)(v % 10));
        v = v / 10;
    }
    while (count > 0)
        buf[off++] = digits[--count];
    return off;
}

static i64 scenario_getpid(void)
{
    static const char head[] = "getpid=";
    char msg[32];
    i64 off = 0;
    i64 pid = sys(39, 0, 0, 0, 0, 0, 0);
    int i;
    if (pid <= 0)
        return 1;
    for (i = 0; head[i] != '\0'; i++)
        msg[off++] = head[i];
    off = append_u64(msg, off, (u64)pid);
    msg[off++] = '\n';
    if (guest_write(1, msg, off) != off)
        return 2;
    return 0;
}

static i64 scenario_exit(void)
{
    if (guest_puts(1, "before-exit\n") != 12)
        return 1;
    exit_now(7);
    return 0;
}

static i64 scenario_exit_group(void)
{
    if (guest_puts(1, "before-group\n") != 13)
        return 1;
    sys(231, 42, 0, 0, 0, 0, 0);
    __builtin_trap();
    return 0;
}

static i64 scenario_exit300(void)
{
    if (guest_puts(1, "before-exit300\n") != 15)
        return 1;
    exit_now(300); /* the host keeps the low eight bits: 44 */
    return 0;
}

static i64 scenario_bad_addr(void)
{
    /* Validated before translation, so this traps with address and width. */
    sys(1, 1, 0xdead, 8, 0, 0, 0);
    return 0;
}

static i64 scenario_trap(i64 reason)
{
    __x64_trap(0x401234, reason);
    return 0;
}

static i64 scenario_writev_bad(void)
{
    put_u64_guest(OFF_IOV, 0xbeef);
    put_u64_guest(OFF_IOV + 8, 4);
    sys(20, 1, guest_addr(OFF_IOV), 1, 0, 0, 0);
    return 0;
}

static i64 scenario_errno(void)
{
    if (sys(1, 99, guest_addr(OFF_BUF), 4, 0, 0, 0) != -9)   /* EBADF */
        return 1;
    if (sys(0, 99, guest_addr(OFF_BUF), 4, 0, 0, 0) != -9)
        return 2;
    if (sys(1, 1, 0xdead, 0, 0, 0, 0) != 0)                  /* zero length */
        return 3;
    if (sys(0, 0, 0xdead, 0, 0, 0, 0) != 0)
        return 4;
    if (sys(20, 1, guest_addr(OFF_IOV), 1025, 0, 0, 0) != -22)
        return 5;
    if (sys(20, 1, guest_addr(OFF_IOV), -1, 0, 0, 0) != -22)
        return 6;
    if (sys(20, 1, guest_addr(OFF_IOV), 0, 0, 0, 0) != 0)
        return 7;
    if (sys(3, 99, 0, 0, 0, 0, 0) != -9)
        return 8;
    if (guest_puts(1, "errno-ok\n") != 9)
        return 9;
    return 0;
}

/* M3 ABI 3: the emitted @_start calls this before the constructors. The wasm
 * host has no process interface, so it must hand back the M2 constant and
 * write nothing; the native reference is always process mode and returns a
 * lower, 16-byte aligned rsp. Both are inside the stack window. */
static i64 stack_ok(void)
{
    u64 rsp = x64_init_stack();
    if ((rsp & 15ULL) != 0ULL)
        return 0;
    if (rsp < x64_stack_base || rsp > x64_stack_base + x64_stack_size)
        return 0;
    return 1;
}

i64 _start(void)
{
    i64 selected = 0;
    if (!stack_ok())
        return 20;
    if (sys(0, 0, guest_addr(OFF_SEL), 1, 0, 0, 0) == 1)
        selected = (i64)g_mem[OFF_SEL];
    switch (selected) {
    case 0:
        return finish(scenario_write());
    case 1:
        return finish(scenario_read());
    case 2:
        return finish(scenario_writev());
    case 3:
        return finish(scenario_close());
    case 4:
        return finish(scenario_brk());
    case 5:
        return finish(scenario_mmap());
    case 6:
        return finish(scenario_clock());
    case 7:
        return finish(scenario_getpid());
    case 8:
        return scenario_exit();
    case 9:
        return scenario_exit_group();
    case 10:
        return scenario_bad_addr();
    case 11:
    case 12:
    case 13:
    case 14:
        return scenario_trap(selected - 10);
    case 15:
        return finish(scenario_errno());
    case 16:
        return scenario_writev_bad();
    case 17:
        return scenario_exit300();
    case 18:
        return 9; /* normal _start return: the host maps the i64 to a status */
    default:
        return finish(1);
    }
}
MOCK_C_EOF

# ---------------------------------------------------------------------------
# The Node driver around wasm/host-node.mjs: stdin is the scenario byte plus
# payload, collected guest stdout/stderr are replayed, and the runner exits
# with the guest status.
# ---------------------------------------------------------------------------
cat > "$WORK/run.mjs" <<'RUN_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* run.mjs — drive the mock lifted module through wasm/host-node.mjs. */

import { readFileSync } from 'node:fs';
import { Writable } from 'node:stream';
import { createRuntime } from '../../wasm/host-node.mjs';

const outChunks = [];
const errChunks = [];

function collector(chunks) {
    if (process.env.X64_SINK === 'writable') {
        return new Writable({
            write(chunk, encoding, callback) {
                chunks.push(Buffer.from(chunk));
                callback();
            },
        });
    }
    return {
        write(bytes) {
            chunks.push(Buffer.from(bytes));
        },
    };
}

async function main() {
    const wasm = readFileSync(process.env.X64_MOCK_WASM);
    const stdin = readFileSync(0);
    const runtime = await createRuntime({
        wasm,
        stdin,
        stdout: collector(outChunks),
        stderr: collector(errChunks),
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
say "building the mock lifted module"
if "$CLANG" -O1 -S -emit-llvm -fno-stack-protector -Wno-override-module \
        "$WORK/mock.c" -o "$WORK/mock.ll" 2> "$WORK/mock-ll.log"; then
    ok "clang emitted target-neutral mock IR"
else
    cat "$WORK/mock-ll.log"
    bad "clang could not emit the mock IR"
    finish
fi

if "$ROOT/scripts/build-wasm.sh" "$WORK/mock.ll" "$WORK/mock.wasm" \
        2> "$WORK/mock-wasm.log"; then
    ok "build-wasm.sh linked the mock with wasm/x64_runtime.c for wasm32"
else
    cat "$WORK/mock-wasm.log"
    bad "the wasm32 build of the mock failed"
    finish
fi

if "$ROOT/scripts/build-wasm.sh" --native "$WORK/mock.ll" "$WORK/mock.native" \
        2> "$WORK/mock-native.log"; then
    ok "build-wasm.sh linked the native differential reference"
else
    cat "$WORK/mock-native.log"
    bad "the native build of the mock failed"
    finish
fi

# ---------------------------------------------------------------------------
# ABI and reproducibility checks.
# ---------------------------------------------------------------------------
say "wasm imports are exactly the ten host names"
imports=$("$NODE" -e '
const fs = require("node:fs");
const module = new WebAssembly.Module(fs.readFileSync(process.argv[1]));
const env = WebAssembly.Module.imports(module).filter((item) => item.module === "env");
const allFunctions = env.every((item) => item.kind === "function");
console.log(env.map((item) => item.name).sort().join(",") + " " + allFunctions);
' "$WORK/mock.wasm" 2> "$WORK/imports.log")
# Sorted: the six M1 services plus the four M3 ABI 3 process services.
want_imports="__x64_host_arg,__x64_host_argc,__x64_host_clock_gettime"
want_imports="$want_imports,__x64_host_env,__x64_host_envc,__x64_host_exit"
want_imports="$want_imports,__x64_host_fd_close,__x64_host_fd_read"
want_imports="$want_imports,__x64_host_fd_write,__x64_host_getpid true"
if [ "$imports" = "$want_imports" ]; then
    ok "env imports: $(echo "$imports" | awk '{print $1}')"
else
    cat "$WORK/imports.log"
    bad "unexpected env imports: $imports"
fi

say "building the same IR twice must give the same wasm bytes"
if "$ROOT/scripts/build-wasm.sh" "$WORK/mock.ll" "$WORK/mock-second.wasm" \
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
# Scenario helpers.
# ---------------------------------------------------------------------------
case_fail() { CASE_OK=0; bad "$*"; }
case_done() { if [ "$CASE_OK" -eq 1 ]; then ok "$1"; fi; CASE_OK=1; }

make_stdin() { # $1 scenario number, $2 payload with printf %b escapes
    printf "\\$(printf '%03o' "$1")" > "$WORK/stdin.bin"
    printf '%b' "$2" >> "$WORK/stdin.bin"
}

run_wasm() { # $1 scenario, $2 payload
    make_stdin "$1" "$2"
    wasm_code=0
    X64_MOCK_WASM="$WORK/mock.wasm" "$NODE" "$WORK/run.mjs" \
        < "$WORK/stdin.bin" > "$WORK/wasm.out" 2> "$WORK/wasm.err" || wasm_code=$?
}

run_native() { # $1 scenario, $2 payload
    make_stdin "$1" "$2"
    native_code=0
    "$WORK/mock.native" < "$WORK/stdin.bin" \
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

assert_contains() { # $1 label, $2 file, $3 literal text
    if ! grep -Fq "$3" "$2"; then
        case_fail "$1: missing \"$3\""
        sed -n '1,3p' "$2" | sed 's/^/    got: /'
    fi
}

assert_match() { # $1 label, $2 file, $3 ERE
    if ! grep -Eq "$3" "$2"; then
        case_fail "$1: does not match /$3/"
        sed -n '1,3p' "$2" | sed 's/^/    got: /'
    fi
}

check_exact() { # $1 scenario, $2 payload, $3 exit, $4 stdout, $5 stderr
    CASE_OK=1
    run_wasm "$1" "$2"
    assert_exit "scenario $1" "$3" "$wasm_code"
    assert_exact "scenario $1 stdout" "$WORK/wasm.out" "$4"
    assert_exact "scenario $1 stderr" "$WORK/wasm.err" "$5"
    case_done "scenario $1"
}

check_pattern() { # $1 scenario, $2 payload, $3 exit, $4 stdout, $5 stderr literal
    CASE_OK=1
    run_wasm "$1" "$2"
    assert_exit "scenario $1" "$3" "$wasm_code"
    assert_exact "scenario $1 stdout" "$WORK/wasm.out" "$4"
    assert_contains "scenario $1 stderr" "$WORK/wasm.err" "$5"
    case_done "scenario $1"
}

# ---------------------------------------------------------------------------
# wasm32 scenarios through the real Node host adapter.
# ---------------------------------------------------------------------------
say "runtime scenarios on wasm32"
check_exact 0 '' 0 'write-ok\n' 'write-err\n'
check_exact 1 'hello\n' 0 'hello\n' ''
check_exact 2 '' 0 'alphabeta\n' ''
check_exact 3 '' 0 'before-close\n' 'close-ok\n'
check_exact 4 '' 0 'brk-ok\n' ''
check_exact 5 '' 0 'mmap-ok\n' ''
check_exact 6 '' 0 'clock-ok\n' ''

CASE_OK=1
run_wasm 7 ''
assert_exit 'scenario 7' 0 "$wasm_code"
assert_exact 'scenario 7 stdout' "$WORK/wasm.out" 'getpid=1\n'
assert_exact 'scenario 7 stderr' "$WORK/wasm.err" ''
case_done 'scenario 7 (getpid is 1 in the sandbox)'

check_exact 8 '' 7 'before-exit\n' ''
check_exact 9 '' 42 'before-group\n' ''
check_pattern 10 '' 134 '' 'x64lang: bad guest address 0x000000000000dead width 8'
check_pattern 11 '' 132 '' 'reason 1 (fell off the end of a lifted function)'
check_pattern 12 '' 132 '' 'reason 2 (divide error)'
check_pattern 13 '' 132 '' 'reason 3 (undefined instruction)'
check_pattern 14 '' 132 '' 'reason 4 (unknown control-flow target)'
check_exact 15 '' 0 'errno-ok\n' ''
check_pattern 16 '' 134 '' 'x64lang: bad guest address 0x000000000000beef width 4'
check_exact 17 '' 44 'before-exit300\n' ''

CASE_OK=1
run_wasm 18 ''
assert_exit 'scenario 18' 9 "$wasm_code"
assert_exact 'scenario 18 stdout' "$WORK/wasm.out" ''
assert_exact 'scenario 18 stderr' "$WORK/wasm.err" ''
case_done 'scenario 18 (_start returns the status)'

# ---------------------------------------------------------------------------
# The native reference must agree byte for byte on the deterministic paths.
# ---------------------------------------------------------------------------
say "native x86-64 reference agrees with wasm32"
for scenario in 0 1 2 3 4 5 6 8 9 10 11 12 13 14 15 16 17; do
    payload=''
    if [ "$scenario" -eq 1 ]; then
        payload='hello\n'
    fi
    run_wasm "$scenario" "$payload"
    wasm_status=$wasm_code
    cp "$WORK/wasm.out" "$WORK/wasm-ref.out"
    cp "$WORK/wasm.err" "$WORK/wasm-ref.err"
    run_native "$scenario" "$payload"
    CASE_OK=1
    assert_exit "scenario $scenario native" "$wasm_status" "$native_code"
    if ! cmp -s "$WORK/wasm-ref.out" "$WORK/native.out"; then
        case_fail "scenario $scenario native stdout differs from wasm32"
    fi
    if ! cmp -s "$WORK/wasm-ref.err" "$WORK/native.err"; then
        case_fail "scenario $scenario native stderr differs from wasm32"
    fi
    case_done "scenario $scenario native differential"
done

CASE_OK=1
run_native 7 ''
assert_exit 'scenario 7 native' 0 "$native_code"
assert_match 'scenario 7 native stdout' "$WORK/native.out" '^getpid=[1-9][0-9]*$'
assert_exact 'scenario 7 native stderr' "$WORK/native.err" ''
case_done 'scenario 7 native getpid is a real pid'

# ---------------------------------------------------------------------------
# Both sink shapes accepted by host-node.mjs.
# ---------------------------------------------------------------------------
say "host-node.mjs accepts Node Writable and byte sinks"
X64_SINK=writable
export X64_SINK
CASE_OK=1
run_wasm 0 ''
assert_exit 'Writable sink' 0 "$wasm_code"
assert_exact 'Writable sink stdout' "$WORK/wasm.out" 'write-ok\n'
assert_exact 'Writable sink stderr' "$WORK/wasm.err" 'write-err\n'
case_done 'scenario 0 through Node Writable sinks'
unset X64_SINK

# ---------------------------------------------------------------------------
# build-wasm.sh refuses bad invocations instead of guessing.
# ---------------------------------------------------------------------------
say "scripts/build-wasm.sh argument handling"
usage_code=0
"$ROOT/scripts/build-wasm.sh" > /dev/null 2> "$WORK/usage.err" || usage_code=$?
if [ "$usage_code" -eq 2 ] && grep -Fq 'usage:' "$WORK/usage.err"; then
    ok "no arguments: exit 2 and usage text"
else
    bad "no arguments: exit $usage_code, expected 2 with usage text"
fi

missing_code=0
"$ROOT/scripts/build-wasm.sh" "$WORK/no-such-input.elf" "$WORK/x.wasm" \
    > /dev/null 2> "$WORK/missing.err" || missing_code=$?
if [ "$missing_code" -eq 1 ] && grep -Fq 'input not found' "$WORK/missing.err"; then
    ok "missing input: exit 1 with a clear message"
else
    bad "missing input: exit $missing_code, expected 1"
fi

finish
