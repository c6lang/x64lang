#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/win_table.sh -- the runtime guest window table (work item 1 of
# docs/x64lang-runtime-loader.md).
#
# @x64_addr/@x64_probe used to be a compile-time if-chain over the windows
# emitted at lift time, so a module instantiated *after* the lift could not be
# addressed.  They now binary-search the mutable @x64_win_base/_size/_ptr table
# (sorted by base), and the lifted module exports
# @x64_win_add(base, ptr, size) so a runtime loader can add a late module's
# window after the fact.
#
# This test lifts tests/fixtures/hello.c, renames the lifted @_start (the
# fixture's program is not what runs here; its @x64_addr/@x64_probe are what
# this test drives), then links the IR with the small driver below and the real
# wasm/x64_runtime.c for wasm32 and for the native differential reference.  It
# checks:
#
#   - the rows emitted at lift time still answer (the stack row through
#     @x64_stack_base/@x64_stack), so the table is initialized like the chain;
#   - @x64_win_add(0x20000000, buf, 4096) makes the new window addressable by
#     both @x64_addr and @x64_probe, and a store through the returned pointer
#     lands in `buf` (and is read back through the pointer);
#   - the bounds rule is exact at the added window's end: the last 8 bytes fit,
#     a straddling access and the first byte past the end do not;
#   - a lower base is inserted in sorted position, not appended (row 1), and
#     the rows after it still resolve;
#   - a zero-size row and a base+size that wraps i64 are refused with -1;
#   - filling the table returns -1 once full, and an earlier row still works
#     after every insertion shifted it.
#
# The driver's exit status names the failed check (see the `return N` lines in
# the source below); 0 is PASS.
#
# usage: tests/win_table.sh         # needs ./build.sh, gcc, clang, node
# Last line: PASS: window table.
set -u

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 1

GCC=${GCC:-gcc}
CLANG=${CLANG:-clang}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK="$ROOT/build/win-table"
FAILED=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: window table"
        exit 1
    fi
    echo "PASS: window table"
    exit 0
}

for tool in "$GCC" "$CLANG" "$NODE"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "win_table.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x "$ROOT/build/x64lang" ]; then
    echo "win_table.sh: build/x64lang is missing; run ./build.sh first" >&2
    exit 1
fi

# Every build and test execution is serialised with flock $LOCK, like the other
# suites: several workers share this host. The documented invocation is
# `flock $LOCK ./tests/win_table.sh`, and that outer flock keeps its fd open
# across exec; a child flock on the same file would block forever, so detect
# the inherited fd and run directly when it is already held.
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

mkdir -p "$WORK"

# --- the lifted fixture -----------------------------------------------------
# hello is the smallest proven fixture: one module, no TLS, so the window table
# is module 0, stack, heap, mmap, rt (5 rows) and 0x20000000 is free.
say "lift tests/fixtures/hello.c and rename its @_start"
if lock "$GCC" -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
        -fno-stack-protector -fcf-protection=none -fno-pic \
        tests/fixtures/hello.c -o "$WORK/hello" 2>"$WORK/gcc.log"; then
    ok "built the hello fixture"
else
    cat "$WORK/gcc.log"
    bad "cannot build tests/fixtures/hello.c"
    finish
fi
if lock ./build/x64lang --backend=ir "$WORK/hello" -o "$WORK/hello.ll" 2>"$WORK/lift.log"; then
    ok "lifted the fixture to build/win-table/hello.ll"
else
    cat "$WORK/lift.log"
    bad "x64lang failed on the hello fixture"
    finish
fi

# The table and the adder are what work item 1 adds.  The driver below is the
# only caller of @x64_win_add; the lifted @_start (the fixture program) is not
# run, so rename it instead of leaving two definitions.
if grep -q '^@x64_win_count = global i64 5, align 8$' "$WORK/hello.ll" \
        && grep -q '^@x64_win_base = global \[32 x i64\]' "$WORK/hello.ll" \
        && grep -q '^@x64_win_size = global \[32 x i64\]' "$WORK/hello.ll" \
        && grep -q '^@x64_win_ptr = global \[32 x ptr\]' "$WORK/hello.ll" \
        && grep -q '^define i64 @x64_win_add(i64 %base, i64 %ptr, i64 %size) {' \
                "$WORK/hello.ll"; then
    ok "the IR carries the mutable 32-row window table and @x64_win_add"
else
    bad "the IR is missing the window table or @x64_win_add"
fi
# The lifted @_start carries an attribute group (`#0`), so match the opening
# line up to the brace rather than its exact spelling.
if grep -q '^define i64 @_start(' "$WORK/hello.ll"; then
    sed 's/^define i64 @_start(\(.*\){$/define i64 @x64_guest_start(\1{/' \
        "$WORK/hello.ll" >"$WORK/winadd.ll"
    if [ "$(grep -c '^define i64 @x64_guest_start(' "$WORK/winadd.ll")" -eq 1 ] \
            && ! grep -q '^define i64 @_start(' "$WORK/winadd.ll"; then
        ok "renamed the lifted @_start to @x64_guest_start for the driver"
    else
        bad "could not rename the lifted @_start"
    fi
else
    bad "the lifted IR has no @_start to rename"
    cp "$WORK/hello.ll" "$WORK/winadd.ll"
fi
if awk '/^define internal ptr @x64_win_find\(/{f=1} f&&/^}/{exit} f&&/x64_win_base/{n++} END{exit n>0?0:1}' \
        "$WORK/winadd.ll" \
        && awk '/^define ptr @x64_addr\(/{f=1} f&&/^}/{exit} f&&/call ptr @x64_win_find/{n++} END{exit n>0?0:1}' \
                "$WORK/winadd.ll"; then
    ok "@x64_addr binary-searches @x64_win_base instead of a compile-time chain"
else
    bad "@x64_addr does not read @x64_win_base"
fi

# --- the driver -------------------------------------------------------------
cat >"$WORK/winadd.c" <<'WINADD_EOF'
/* SPDX-License-Identifier: MIT */
/* winadd.c -- drive the lifted @x64_addr/@x64_probe after a runtime
 * @x64_win_add.  Each `return N` is one assertion; 0 is PASS. */
typedef long long i64;
typedef unsigned long long u64;

extern void *x64_addr(i64 addr, i64 width);
extern i64 x64_probe(i64 addr, i64 width);
extern i64 x64_win_add(i64 base, i64 ptr, i64 size);
extern i64 x64_win_count;
extern i64 x64_stack_base;
extern unsigned char x64_stack[];

static unsigned char win_mem[4096] __attribute__((aligned(4096)));
static unsigned char low_mem[4096] __attribute__((aligned(4096)));

#define WIN_BASE  0x20000000LL
#define LOW_BASE  0x03000000LL
#define HEAP_BASE 0x04000000LL
#define MAGIC     0x1122334455667788LL

static int checks(void)
{
    i64 initial = x64_win_count;
    i64 idx;
    i64 *p;
    i64 i;

    /* 1: the lifter's rows are there and leave room for late modules. */
    if (initial < 5 || initial > 32)
        return 1;

    /* 2/3: an emitted row still answers through the table. */
    if (x64_probe(x64_stack_base + 16, 8) != 1)
        return 2;
    if (x64_addr(x64_stack_base + 16, 8) != (void *)(x64_stack + 16))
        return 3;

    /* 4: the runtime adds a window and gets a row index back. */
    idx = x64_win_add(WIN_BASE, (i64)(u64)win_mem, 4096);
    if (idx < 0 || idx > initial || x64_win_count != initial + 1)
        return 4;

    /* 5..8: the added window is addressable, with the chain's exact rule at
     * its end (4088..4096 fits, 4092..4100 straddles, 4096 is past). */
    if (x64_probe(WIN_BASE + 8, 8) != 1)
        return 5;
    if (x64_probe(WIN_BASE + 4088, 8) != 1)
        return 6;
    if (x64_probe(WIN_BASE + 4092, 8) != 0)
        return 7;
    if (x64_probe(WIN_BASE + 4096, 8) != 0)
        return 8;

    /* 9..11: a store through the returned pointer lands in the backing buffer,
     * and a later lookup returns the same pointer. */
    p = (i64 *)x64_addr(WIN_BASE + 24, 8);
    if ((unsigned char *)p != win_mem + 24)
        return 9;
    *p = MAGIC;
    if (*(i64 *)(win_mem + 24) != MAGIC)
        return 10;
    *p = *p + 1;
    if (*(i64 *)(void *)x64_addr(WIN_BASE + 24, 8) != MAGIC + 1)
        return 11;

    /* 12..15: a lower base is inserted at its sorted position (between module 0
     * at 0x400000 and the heap row at HEAP_BASE), not appended; the shifted
     * rows still resolve. */
    if (x64_win_add(LOW_BASE, (i64)(u64)low_mem, 4096) != 1)
        return 12;
    if (x64_probe(LOW_BASE + 16, 8) != 1)
        return 13;
    if ((unsigned char *)x64_addr(LOW_BASE + 16, 8) != low_mem + 16)
        return 14;
    if (x64_probe(HEAP_BASE + 8, 8) != 1)
        return 15;

    /* 16/17: a zero-size row and a base+size that wraps i64 are refused. */
    if (x64_win_add(0x30000000, (i64)(u64)low_mem, 0) != -1)
        return 16;
    if (x64_win_add(0xfffffffffffff000ULL, (i64)(u64)low_mem, 0x2000) != -1)
        return 17;

    /* 18..21: fill the table, get -1 when full, and prove the first added row
     * survived every shift. */
    i = 0;
    while (x64_win_count < 32) {
        if (x64_win_add(0x500000000000LL + i * 0x1000, (i64)(u64)low_mem, 0x1000) < 0)
            return 18;
        i++;
    }
    if (x64_win_add(0x510000000000LL, (i64)(u64)low_mem, 0x1000) != -1)
        return 19;
    if ((unsigned char *)x64_addr(WIN_BASE + 24, 8) != win_mem + 24)
        return 20;
    if (*(i64 *)(win_mem + 24) != MAGIC + 1)
        return 21;
    return 0;
}

/* The process entry the native wrapper and the wasm host both expect. */
int _start(void)
{
    return checks();
}
WINADD_EOF
ok "wrote the window-table driver"

# --- native x86-64 ----------------------------------------------------------
# Same IR + same runtime as the wasm32 leg, host codegen: the differential
# reference the other suites use.
say "native x86-64 reference"
if lock "$CLANG" -O2 -Wno-override-module -fno-builtin -nostdlib -static \
        -Wl,-e,x64_native_entry "$WORK/winadd.c" "$WORK/winadd.ll" \
        wasm/x64_runtime.c -o "$WORK/winadd.native" 2>"$WORK/native-link.log"; then
    ok "linked build/win-table/winadd.native"
else
    cat "$WORK/native-link.log"
    bad "the native link failed"
    finish
fi
native_code=0
lock "$WORK/winadd.native" >"$WORK/native.out" 2>"$WORK/native.err" \
    || native_code=$?
if [ "$native_code" -eq 0 ]; then
    ok "native: no check failed (exit 0)"
else
    bad "native: check $native_code failed"
fi

# --- wasm32 -----------------------------------------------------------------
# The same IR and runtime without the native entry wrapper; tests/run_host.mjs
# calls the exported _start and reports its exit status.
say "wasm32"
if lock "$CLANG" --target=wasm32 -Oz -Wno-override-module -nostdlib \
        -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
        -Wl,--allow-undefined "$WORK/winadd.c" "$WORK/winadd.ll" \
        wasm/x64_runtime.c -o "$WORK/winadd.wasm" 2>"$WORK/wasm-link.log"; then
    ok "linked build/win-table/winadd.wasm"
else
    cat "$WORK/wasm-link.log"
    bad "the wasm32 link failed"
    finish
fi
if lock "$NODE" tests/run_host.mjs "$WORK/winadd.wasm" --expect-exit 0 \
        >"$WORK/wasm-run.log" 2>&1; then
    ok "wasm32: no check failed (exit 0)"
else
    cat "$WORK/wasm-run.log"
    bad "wasm32: the driver did not exit 0"
fi

finish