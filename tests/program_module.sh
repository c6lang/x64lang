#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/program_module.sh -- `x64lang --program-module`: one wasm module per x64
# *program*, loadable next to other modules (docs/x64lang-installer.md).
#
# What it builds, all with the repository's own recipes:
#
#   build/program-module/hello.wasm
#       tests/fixtures/hello.c (static ET_EXEC, its own _start) lifted with
#       `x64lang --program-module` and linked by scripts/build-wasm.sh
#       --program-module: imported Memory + Table, own data window at
#       --global-base, function window at --table-base.
#   build/program-module/hello-mono.wasm
#       the same fixture through the ordinary whole-program link, as the
#       differential reference: identical stdout bytes and exit code.
#   build/program-module/hello2.wasm, dsoprobe.so, dsoprobe.wasm
#       the second program module and one real DSO (--module), for the
#       coexistence leg in one Memory and one Table.
#
# usage: tests/program_module.sh
# tools: C6C (build.sh), CLANG, GCC, NODE. Last line: PASS: program module.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
BUILD=${BUILD:-build}
WORK=$BUILD/program-module
X64LANG=$BUILD/x64lang
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
# One shared image for every module of the process: 512 MiB, the same
# --initial-memory/--max-memory for all of them (a module that declares more
# than the host's Memory fails to link). Each program module's own windows
# (image + 8 MiB stack + 4 MiB heap + 16 MiB mmap + 64 KiB rt) are data
# segments of that image, so three modules need room for three of them.
MEM=${MEM:-536870912}

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
FAILED=0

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

for tool in "$CLANG" "$GCC" "$NODE"; do
    command -v "$tool" >/dev/null 2>&1 || { echo "program_module.sh: missing $tool" >&2; exit 1; }
done
[ -x "$X64LANG" ] || { echo "program_module.sh: missing $X64LANG (run ./build.sh first)" >&2; exit 1; }
mkdir -p "$WORK"

# --- 1. the two fixtures and their monolithic reference --------------------
say "program module: build the fixtures and the monolithic reference"
lock "$GCC" -O1 -nostdlib -static -no-pie -fcf-protection=none \
    tests/fixtures/hello.c -o "$WORK/hello" \
    || { echo "FAIL: cannot build the hello fixture"; exit 1; }
lock "$GCC" -O1 -nostdlib -static -no-pie -fcf-protection=none \
    tests/fixtures/pm/hello2.c -o "$WORK/hello2" \
    || { echo "FAIL: cannot build the hello2 fixture"; exit 1; }
lock ./scripts/build-wasm.sh "$WORK/hello" "$WORK/hello-mono.wasm" >/dev/null \
    || { echo "FAIL: the monolithic hello link failed"; exit 1; }
ok "build-wasm.sh (no loader flags) linked the monolithic hello reference"

# --- 2. --program-module: lift and link one program per module -------------
say "program module: lift and link a whole program with --program-module"
if ! lock ./scripts/build-wasm.sh --program-module --table-base 1 \
        --global-base 1048576 --initial-memory "$MEM" --max-memory "$MEM" \
        "$WORK/hello" "$WORK/hello.wasm"; then
    echo "FAIL: scripts/build-wasm.sh --program-module failed"; exit 1
fi
ok "hello.wasm is a program module (table window 1, data window 1 MiB)"
if ! lock ./scripts/build-wasm.sh --program-module --table-base 4096 \
        --global-base 67108864 --initial-memory "$MEM" --max-memory "$MEM" \
        "$WORK/hello2" "$WORK/hello2.wasm"; then
    echo "FAIL: the second program module failed"; exit 1
fi
ok "hello2.wasm is a second program module (table window 4096, data window 64 MiB)"

# --- 3. one DSO through --module (the coexistence partner) -----------------
say "program module: one DSO for the coexistence leg"
lock "$GCC" -shared -fPIC -nostdlib -O1 -Wl,-z,nopack-relative-relocs \
    -Wl,-soname,dsoprobe.so tests/fixtures/pm/dsoprobe.c -o "$WORK/dsoprobe.so" \
    || { echo "FAIL: cannot build dsoprobe.so"; exit 1; }
if ! lock ./scripts/build-wasm.sh --module --table-base 12288 \
        --global-base 134217728 --initial-memory "$MEM" --max-memory "$MEM" \
        "$WORK/dsoprobe.so" "$WORK/dsoprobe.wasm"; then
    echo "FAIL: scripts/build-wasm.sh --module failed"; exit 1
fi
ok "dsoprobe.wasm is a --module DSO (table window 12288, data window 128 MiB)"

# --- 4. run one program module and compare with the monolithic path --------
say "program module: run _start under one external Memory and Table"
if ! lock "$NODE" tests/program_module.mjs run "$WORK/hello.wasm" \
        --expect-out tests/expected/hello.out --expect-exit 0; then
    echo "FAIL: the program module did not behave like the fixture"; exit 1
fi
ok "the program module printed the fixture's bytes and exited like the fixture"
if ! lock "$NODE" tests/program_module.mjs run "$WORK/hello2.wasm" \
        --expect-out tests/expected/pm_hello2.out --expect-exit 0; then
    echo "FAIL: the second program module did not behave like its fixture"; exit 1
fi
ok "the second program module printed its own bytes and exited 0"

# The differential reference: the monolithic link of the same ELF, through the
# ordinary host adapter, must produce the same observable result.
lock "$NODE" tests/run_host.mjs "$WORK/hello-mono.wasm" --expect-exit 0 \
    --expect-out tests/expected/hello.out >/dev/null \
    || { echo "FAIL: the monolithic reference disagrees"; exit 1; }
ok "the monolithic path of the same ELF agrees (stdout bytes and exit 0)"

# --- 5. two program modules + one DSO in one instance ----------------------
say "program module: two program modules and one DSO in one Memory/Table"
if ! lock "$NODE" tests/program_module.mjs coexist \
        "$WORK/hello.wasm" "$WORK/hello2.wasm" "$WORK/dsoprobe.so" "$WORK/dsoprobe.wasm"; then
    echo "FAIL: the three modules do not coexist"; exit 1
fi
ok "two program modules and one DSO share the image and the table"

echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: program module"
    exit 1
fi
echo "PASS: program module"