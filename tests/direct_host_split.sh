#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/direct_host_split.sh -- host-side contract for `x64lang --split-module K`.
#
# The direct backend can split one program into K wasm modules sharing one
# Memory, one funcref Table and the WG_* globals (docs/chrome-multimodule.md).
# tests/direct_host.mjs is the reference host: it compiles module 0 (the
# leader), instantiates it, wires its exported memory/table/globals into each
# `--part` follower from the modules' real import/export sections, lets every
# follower fill its own active-element rows, and only then calls _start.
#
# This script pins that contract on the small ljmp fixture (longjmp and table
# jumps, exit 47, 204 B of stdout):
#   - K=2/4/8 split artifacts all compile, structurally match the contract
#     (tests/direct_host_split.mjs), and run byte-identically to the single
#     module through tests/direct_host.mjs;
#   - --lift-jobs 1/4/8 produce byte-identical slices for every K;
#   - --timing reports each slice's read/compile/instantiate time;
#   - --grow-pages grows the shared memory after all slices are instantiated
#     and the guest still runs identically;
#   - failure modes: leader without its followers traps at the first
#     cross-slice call; a follower passed as the positional leader is refused;
#     a duplicate follower is idempotent; mixing slices from different K is
#     rejected by the structural verifier;
#   - a synthetic two-module pair proves memory.grow and shared-global writes
#     are visible through the other instance (and table rows fill on elem).
#
# usage: tests/direct_host_split.sh   (run tests/run.sh or build.sh first)
# Last line: PASS: direct split host contract.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GCC=${GCC:-gcc}
NODE=${NODE:-node}
BUILD=${BUILD:-build}
WORK=$BUILD/split-host
X64LANG=$BUILD/x64lang
FAILED=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

[ -x "$X64LANG" ] || { echo "missing $X64LANG (run build.sh first)" >&2; exit 1; }
mkdir -p "$WORK"

say "building the ljmp fixture and single-module reference"
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"
# shellcheck disable=SC2086
"$GCC" $FIXTURE_FLAGS tests/fixtures/ljmp.c -o "$WORK/ljmp" \
    || { echo "FAIL: cannot build the ljmp fixture"; exit 1; }
"$X64LANG" "$WORK/ljmp" --backend=direct --soft-mmu --lift-all --stats \
    -o "$WORK/single.wasm" > "$WORK/single.gen.log" 2>&1 \
    || { echo "FAIL: single-module ljmp lift failed"; cat "$WORK/single.gen.log"; exit 1; }
if "$NODE" tests/direct_host.mjs "$WORK/single.wasm" --expect-exit 47 \
        --save-out "$WORK/single.out" --save-err "$WORK/single.err" --timing \
        > "$WORK/single.host.log" 2>&1; then
    ok "single-module ljmp runs: exit 47, $(wc -c < "$WORK/single.out") B stdout"
else
    cat "$WORK/single.host.log"
    echo "FAIL: single-module ljmp host run failed"; exit 1
fi
grep -q 'info: timing total: modules=1' "$WORK/single.host.log" \
    && ok "single-module --timing reports read/compile/instantiate" \
    || bad "single-module --timing line missing"

for K in 2 4 8; do
    say "K=$K split: determinism, structure and run"
    for J in 1 4 8; do
        "$X64LANG" "$WORK/ljmp" --backend=direct --soft-mmu --lift-all --stats \
            --split-module "$K" --lift-jobs "$J" \
            -o "$WORK/k$K-j$J.wasm" > "$WORK/k$K-j$J.gen.log" 2>&1 \
            || { echo "FAIL: split K=$K jobs=$J lift failed"; cat "$WORK/k$K-j$J.gen.log"; exit 1; }
    done
    # Byte-for-byte determinism across --lift-jobs.
    same=1
    i=0
    while [ "$i" -lt "$K" ]; do
        cmp -s "$WORK/k$K-j1.wasm.$i" "$WORK/k$K-j4.wasm.$i" || same=0
        cmp -s "$WORK/k$K-j1.wasm.$i" "$WORK/k$K-j8.wasm.$i" || same=0
        if [ ! -s "$WORK/k$K-j1.wasm.$i" ]; then
            same=0
        fi
        i=$((i + 1))
    done
    if [ "$same" -eq 1 ]; then
        ok "K=$K: --lift-jobs 1/4/8 output is byte-identical for all $K slices"
    else
        bad "K=$K: --lift-jobs 1/4/8 output differs"
    fi
    # Every slice is a valid wasm module (new WebAssembly.Module).
    slice_files=""
    i=0
    while [ "$i" -lt "$K" ]; do
        slice_files="$slice_files $WORK/k$K-j1.wasm.$i"
        i=$((i + 1))
    done
    # shellcheck disable=SC2086
    "$NODE" -e '
        const fs = require("fs");
        for (const p of process.argv.slice(1)) {
            const b = fs.readFileSync(p);
            new WebAssembly.Module(b);
            if (b.length === 0) throw new Error("empty " + p);
        }' $slice_files \
        && ok "K=$K: all $K slices pass new WebAssembly.Module" \
        || bad "K=$K: a slice failed new WebAssembly.Module"
    # Structural contract: imports, exports, table-row partition.
    part_args=""
    i=1
    while [ "$i" -lt "$K" ]; do
        part_args="$part_args --part $WORK/k$K-j1.wasm.$i"
        i=$((i + 1))
    done
    # shellcheck disable=SC2086
    "$NODE" tests/direct_host_split.mjs verify "$WORK/k$K-j1.wasm.0" $part_args \
        > "$WORK/k$K.verify.log" 2>&1 \
        && ok "K=$K: structural contract verified ($(grep -c '^ok:' "$WORK/k$K.verify.log") checks)" \
        || { cat "$WORK/k$K.verify.log"; bad "K=$K: structural contract verify failed"; }
    # Runtime: output and exit code identical to the single module.
    # shellcheck disable=SC2086
    "$NODE" tests/direct_host.mjs "$WORK/k$K-j1.wasm.0" $part_args \
        --expect-exit 47 --expect-out "$WORK/single.out" \
        --expect-err "$WORK/single.err" --timing > "$WORK/k$K.host.log" 2>&1 \
        && ok "K=$K: host run matches single-module stdout/exit (204 B)" \
        || { cat "$WORK/k$K.host.log"; bad "K=$K: host run disagrees with single module"; }
    grep -q "info: timing total: modules=$K" "$WORK/k$K.host.log" \
        && ok "K=$K: --timing reports all $K modules" \
        || bad "K=$K: --timing total line missing"
done

say "memory.grow on a real split artifact"
"$NODE" tests/direct_host.mjs "$WORK/k2-j1.wasm.0" --part "$WORK/k2-j1.wasm.1" \
    --expect-exit 47 --expect-out "$WORK/single.out" --grow-pages 1 --timing \
    > "$WORK/grow.host.log" 2>&1 \
    && grep -q 'info: memory.grow(1) returned' "$WORK/grow.host.log" \
    && ok "grow-pages 1 runs the K=2 guest identically after shared memory.grow" \
    || { cat "$WORK/grow.host.log"; bad "grow-pages 1 failed"; }

say "failure modes and artifact-set mismatch"
# Leader alone (missing followers): instantiation succeeds, first cross-slice
# call_indirect lands on a null row and traps.
if "$NODE" tests/direct_host.mjs "$WORK/k2-j1.wasm.0" --expect-exit 47 \
        > "$WORK/missing-part.log" 2>&1; then
    bad "leader without follower unexpectedly ran"
elif grep -q 'null function or function signature mismatch' "$WORK/missing-part.log"; then
    ok "leader without --part instantiates then traps on a null table row"
else
    cat "$WORK/missing-part.log"
    bad "leader without --part failed with an unexpected message"
fi
# Follower passed as the positional module: it imports env.memory/table before
# any leader exported them.
if "$NODE" tests/direct_host.mjs "$WORK/k2-j1.wasm.1" --expect-exit 47 \
        > "$WORK/wrong-order.log" 2>&1; then
    bad "follower as positional leader unexpectedly ran"
elif grep -q 'imports env.__indirect_function_table before module 0 exported it' \
        "$WORK/wrong-order.log"; then
    ok "follower as positional leader is refused before instantiation"
else
    cat "$WORK/wrong-order.log"
    bad "follower as positional leader failed with an unexpected message"
fi
# Duplicate follower: active element segment re-fills the same rows with an
# identical instance; benign (idempotent) but not part of the intended shape.
"$NODE" tests/direct_host.mjs "$WORK/k2-j1.wasm.0" \
    --part "$WORK/k2-j1.wasm.1" --part "$WORK/k2-j1.wasm.1" \
    --expect-exit 47 --expect-out "$WORK/single.out" > "$WORK/dup-part.log" 2>&1 \
    && ok "duplicate follower is idempotent (re-fills the same rows)" \
    || { cat "$WORK/dup-part.log"; bad "duplicate follower changed behavior"; }
# Slices from different K have the same table size/global layout but different
# element-row ranges; there is no hash/ID in the wasm to catch it. The
# structural verifier catches the first non-contiguous row range.
if "$NODE" tests/direct_host_split.mjs verify "$WORK/k2-j1.wasm.0" \
        --part "$WORK/k4-j1.wasm.1" --part "$WORK/k4-j1.wasm.2" \
        --part "$WORK/k4-j1.wasm.3" > "$WORK/mixed-k.log" 2>&1; then
    bad "mixed K=2/K=4 artifact set passed structural verification"
elif grep -q 'fills table rows' "$WORK/mixed-k.log"; then
    ok "mixed K=2 leader + K=4 followers fails the table-row partition check"
else
    cat "$WORK/mixed-k.log"
    bad "mixed-K verification failed with an unexpected message"
fi

say "synthetic shared-memory, shared-global and table-fill check"
"$NODE" tests/direct_host_split.mjs synthetic-grow > "$WORK/synthetic.log" 2>&1 \
    && ok "synthetic follower sees memory.grow, shared global and elem fill" \
    || { cat "$WORK/synthetic.log"; bad "synthetic split contract check failed"; }

echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: direct split host contract"
    exit 1
fi
echo "PASS: direct split host contract"
