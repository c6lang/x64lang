#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m4_table_dispatch.sh — cross-instance dispatch over the shared imported
# function table (docs/x64lang-runtime-loader.md item 2; contract: docs/wasm.md
# §2.6, proof: tests/m4_table_dispatch.mjs).
#
# What this builds, all with the repository's own recipes:
#
#   build/m4-table-dispatch/main.wasm
#       gcc tests/fixtures/m2/libadd.so (a real DSO), then
#       scripts/build-wasm.sh --module --table-base 4096: the lifter's --module
#       --rtld mode plus the imported-memory/imported-table link, so the
#       module's own functions are published at slots 4096.. and its
#       @__x64_call can dispatch a guest address that lives in another module.
#   build/m4-table-dispatch/probe.wasm
#       tests/fixtures/m4/modprobe.c as a plain wasm32 module with the same
#       imports, publishing its target at slot 8192 (the "second DSO").
#   build/m4-table-dispatch/hello.wasm
#       tests/fixtures/hello.c lifted with scripts/build-wasm.sh --rtld: the
#       same link without --module, so the check also shows the mode does not
#       disturb ordinary whole-program dispatch.
#
# Then node tests/m4_table_dispatch.mjs runs the three in one Memory and one
# Table and asserts the before-load trap, the post-load value, the table
# contents and the signature safety. Exit 0 with "PASS: m4 table dispatch".
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
C6C=${C6C:-build/c6c}
BUILD=${BUILD:-build}
WORK=$BUILD/m4-table-dispatch
X64LANG=$BUILD/x64lang
LOCK=${LOCK:-/tmp/x64lang-verify.lock}

say() { printf '\n== %s\n' "$*"; }

# Same flock contract as tests/run.sh: the documented invocation holds the lock
# on an inherited fd, in which case a child flock on the same file would block.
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

command -v "$CLANG" >/dev/null || { echo "missing clang"; exit 1; }
command -v "$GCC" >/dev/null || { echo "missing gcc"; exit 1; }
command -v "$NODE" >/dev/null || { echo "missing node"; exit 1; }
[ -x "$X64LANG" ] || { echo "missing $X64LANG (run ./build.sh first)"; exit 1; }

mkdir -p "$WORK"

say "m4 table dispatch: lift a DSO as a runtime-loadable module"
if ! lock "$GCC" -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
        -Wl,-soname,libadd.so tests/fixtures/m2/libadd.c -o "$WORK/libadd.so"; then
    echo "FAIL: m4 table dispatch: cannot build the libadd.so fixture"
    exit 1
fi
if ! lock ./scripts/build-wasm.sh --module --table-base 4096 \
        "$WORK/libadd.so" "$WORK/main.wasm"; then
    echo "FAIL: m4 table dispatch: scripts/build-wasm.sh --module failed"
    exit 1
fi
echo "ok: scripts/build-wasm.sh --module linked $WORK/main.wasm"

say "m4 table dispatch: build the second module (same imports, slot 8192)"
if ! lock "$CLANG" --target=wasm32 -O2 -nostdlib -ffreestanding -fno-builtin \
        -Wall -Wl,--no-entry -Wl,--import-memory -Wl,--import-table \
        -Wl,--initial-memory=67108864 -Wl,--max-memory=67108864 \
        -Wl,--global-base=2097152 -Wl,--table-base=8192 \
        -Wl,--export-if-defined=x64_probe_slots \
        -Wl,--export-if-defined=x64_probe_bad_slots \
        tests/fixtures/m4/modprobe.c -o "$WORK/probe.wasm"; then
    echo "FAIL: m4 table dispatch: cannot build the probe module"
    exit 1
fi
echo "ok: probe.wasm is a wasm32 module that publishes its target at slot 8192"

say "m4 table dispatch: lift a whole program with the same link (--rtld)"
if ! lock "$GCC" -O1 -nostdlib -static -no-pie -fcf-protection=none \
        tests/fixtures/hello.c -o "$WORK/hello"; then
    echo "FAIL: m4 table dispatch: cannot build the hello fixture"
    exit 1
fi
if ! lock ./scripts/build-wasm.sh --rtld "$WORK/hello" "$WORK/hello.wasm"; then
    echo "FAIL: m4 table dispatch: scripts/build-wasm.sh --rtld failed"
    exit 1
fi
echo "ok: scripts/build-wasm.sh --rtld linked $WORK/hello.wasm"

say "m4 table dispatch: one Memory, one Table, three modules"
if ! lock "$NODE" tests/m4_table_dispatch.mjs \
        "$WORK/main.wasm" "$WORK/probe.wasm" "$WORK/hello.wasm" \
        tests/expected/hello.out; then
    echo "FAIL: m4 table dispatch"
    exit 1
fi

echo "PASS: m4 table dispatch"