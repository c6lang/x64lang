#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m4_atomics.sh — M4-2: the LOCK/xchg/mfence subset agrees on four backends.
#
# M4-1 proved the native reference cross-builds; M4-2 adds the atomic subset
# (lock add/sub/inc/xor on memory, implicitly locked xchg with a memory
# operand, mfence) and lowers it to LLVM atomicrmw/fence. M6 adds lock cmpxchg,
# which lowers to LLVM's cmpxchg instruction. This check stays narrow: one
# fixture, four backends, one comparison each.
#
#   fixture   tests/fixtures/atomics.c is built as a static non-PIE x86-64 ELF
#             with gcc. Its memory operands are naturally aligned globals, which
#             is the alignment LLVM atomicrmw/cmpxchg require; unaligned guest
#             atomics are a documented limitation and are not tested here.
#   lift      build/x64lang lifts that one ELF once, so every backend links
#             byte-identical IR. The IR itself is checked for the atomicrmw
#             add/sub/xor/xchg, the cmpxchg and the fence seq_cst lines: a
#             fixture that stopped exercising the subset cannot pass silently.
#   backends  build-wasm.sh --native (x86-64), --native --target
#             aarch64-linux-gnu, --native --target riscv64-linux-gnu with
#             -march=rv64gc (the generic RISC-V triple has no A extension, so
#             without it atomicrmw would lower to __atomic_fetch_* libcalls),
#             and the wasm32 module (wasm without shared memory lowers these
#             atomics to plain accesses, i.e. the same single-threaded model).
#   agreement the gcc-built x86-64 binary is the direct reference. The lifted
#             x86-64 run, qemu-aarch64, qemu-riscv64 and tests/run_host.mjs must
#             all reproduce its stdout bytes and its exit status.
#
# usage: tests/m4_atomics.sh     offline. It needs gcc, clang with the aarch64
#                                and riscv64 backends, ld.lld, qemu-aarch64,
#                                qemu-riscv64, node and build/x64lang. A missing
#                                tool prints an explained skip and exits 2
#                                without a PASS line. Everything runs in
#                                build/m4-atomics and every build/run is
#                                serialised with flock $LOCK. Last lines:
#                                "N ok" then "PASS: m4 atomics".
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m4-atomics
FAILED=0
OKS=0
RUN_CODE=0
ELF_TOOL=readelf

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'bad: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m4 atomics"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m4 atomics"
    exit 0
}

# The documented invocation is `flock $LOCK ./tests/m4_atomics.sh`: the outer
# flock keeps its fd open across exec, so a child flock on the same file would
# block forever. Detect the inherited fd and, when it is there, run directly;
# started without the outer flock every build and run takes the lock itself
# (same rule as tests/run.sh and tests/m4_cross.sh).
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

# A cross build is only possible when the cross tools really exist, and a gap
# in the environment is a skip, never a PASS. Every missing tool is named.
missing=
for tool in "$CLANG" "$GCC" "$NODE" qemu-aarch64 qemu-riscv64 ld.lld; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "skip: $tool not found in PATH" >&2
        missing="$missing $tool"
    fi
done
if command -v readelf >/dev/null 2>&1; then
    ELF_TOOL=readelf
elif command -v file >/dev/null 2>&1; then
    ELF_TOOL=file
else
    echo "skip: neither readelf nor file can name an ELF machine" >&2
    missing="$missing readelf-or-file"
fi
if [ ! -x build/x64lang ]; then
    echo "skip: build/x64lang is missing; run ./build.sh first" >&2
    missing="$missing build/x64lang"
fi
if [ -n "$missing" ]; then
    echo "SKIP: m4 atomics (missing:$missing)"
    exit 2
fi

# Only this test's own work directory is ever created or removed.
rm -rf "$WORK"
mkdir -p "$WORK"

# The ELF machine of one file, lowercased. readelf is preferred because its
# Machine line is a single field; file (the fallback) prints the same fact in
# prose. LC_ALL=C keeps a localised readelf parseable.
elf_machine() {
    if [ "$ELF_TOOL" = readelf ]; then
        LC_ALL=C readelf -h "$1" 2>/dev/null | sed -n 's/^  Machine: *//p'
    else
        file -b "$1" 2>/dev/null
    fi | tr 'A-Z' 'a-z'
}

# run_exe <tag> <runner|empty> <binary>: stdout becomes $WORK/<tag>.out, the
# status becomes RUN_CODE. stderr is kept for evidence but not compared.
run_exe() {
    RUN_CODE=0
    if [ -n "$2" ]; then
        lock "$2" "$3" >"$WORK/$1.out" 2>"$WORK/$1.err" || RUN_CODE=$?
    else
        lock "$3" >"$WORK/$1.out" 2>"$WORK/$1.err" || RUN_CODE=$?
    fi
}

# The fixture document the exit status (42) and twenty-nine printed lines, so a
# broken fixture fails before any lifted comparison can hide it.
FIXTURE_CODE=42
FIXTURE_LINES=29
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# ---------------------------------------------------------------------------
# One static x86-64 ELF, one direct run (the reference), one lift.
# ---------------------------------------------------------------------------
say "build the x86-64 atomics fixture and lift it once"
gcc_rc=0
# shellcheck disable=SC2086
lock "$GCC" $FIXTURE_FLAGS tests/fixtures/atomics.c -o "$WORK/atomics" \
    >"$WORK/atomics.gcc.log" 2>&1 || gcc_rc=$?
if [ "$gcc_rc" -eq 0 ]; then
    ok "gcc built the static x86-64 atomics fixture"
else
    cat "$WORK/atomics.gcc.log"
    bad "gcc could not build the atomics fixture"
fi

lift_rc=0
lock ./build/x64lang --backend=ir "$WORK/atomics" -o "$WORK/atomics.ll" \
    >"$WORK/atomics.lift.log" 2>&1 || lift_rc=$?
if [ "$lift_rc" -eq 0 ]; then
    ok "build/x64lang lifted atomics to one shared IR file"
else
    cat "$WORK/atomics.lift.log"
    bad "build/x64lang could not lift atomics"
fi
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# The lift must have produced the new IR, not silently dropped the prefix:
# one atomicrmw per locked operation and one seq_cst fence.
for op in "atomicrmw add" "atomicrmw sub" "atomicrmw xor" "atomicrmw xchg"; do
    if grep -Fq "$op" "$WORK/atomics.ll"; then
        ok "the lifted IR contains $op"
    else
        bad "the lifted IR is missing $op"
    fi
done
if grep -Fq "fence seq_cst" "$WORK/atomics.ll"; then
    ok "the lifted IR contains fence seq_cst"
else
    bad "the lifted IR is missing fence seq_cst"
fi
# cmpxchg is not an atomicrmw: it is LLVM's own compare-exchange instruction,
# and a lock cmpxchg must be exactly that (no load/store pair).
if grep -Fq "= cmpxchg ptr" "$WORK/atomics.ll"; then
    ok "the lifted IR contains the cmpxchg instruction"
else
    bad "the lifted IR is missing the cmpxchg instruction"
fi
if grep -F '= cmpxchg ptr' "$WORK/atomics.ll" | grep -Fqv 'seq_cst seq_cst'; then
    bad "a cmpxchg was emitted without seq_cst on both orderings"
else
    ok "every cmpxchg carries seq_cst seq_cst"
fi
if grep -F 'atomicrmw' "$WORK/atomics.ll" | grep -Fqv 'seq_cst'; then
    bad "an atomicrmw was emitted without seq_cst"
else
    ok "every atomicrmw carries seq_cst"
fi

# The direct reference: the real x86-64 binary gcc built.
run_exe atomics "" "$WORK/atomics"
ref_code=$RUN_CODE
cp "$WORK/atomics.out" "$WORK/atomics.want.out"
if [ "$ref_code" -eq "$FIXTURE_CODE" ]; then
    ok "the direct x86-64 reference run exited $FIXTURE_CODE"
else
    bad "the direct x86-64 reference run exited $ref_code, want $FIXTURE_CODE"
fi
lines=$(wc -l <"$WORK/atomics.want.out" | tr -d ' ')
if [ "$lines" -eq "$FIXTURE_LINES" ]; then
    ok "the reference printed $FIXTURE_LINES result lines"
else
    bad "the reference printed $lines lines, want $FIXTURE_LINES"
fi

# ---------------------------------------------------------------------------
# Four backends linking the same IR.
# ---------------------------------------------------------------------------
say "link the same IR for x86-64, aarch64, riscv64 and wasm32"

# build_native <tag> <output> <triple|empty> [extra cc flags...]
build_native() {
    bn_tag=$1
    bn_out=$2
    bn_triple=$3
    shift 3
    bn_rc=0
    if [ -n "$bn_triple" ]; then
        lock ./scripts/build-wasm.sh --native --target "$bn_triple" \
            "$WORK/atomics.ll" "$bn_out" "$@" >"$WORK/atomics.$bn_tag.log" 2>&1 \
            || bn_rc=$?
    else
        lock ./scripts/build-wasm.sh --native "$WORK/atomics.ll" "$bn_out" "$@" \
            >"$WORK/atomics.$bn_tag.log" 2>&1 || bn_rc=$?
    fi
    if [ "$bn_rc" -eq 0 ]; then
        ok "build-wasm.sh --native built $bn_tag atomics"
    else
        cat "$WORK/atomics.$bn_tag.log"
        bad "build-wasm.sh --native could not build $bn_tag atomics"
    fi
}

build_native x86-64 "$WORK/atomics.x86-64" ""
build_native aarch64 "$WORK/atomics.aarch64" aarch64-linux-gnu
build_native riscv64 "$WORK/atomics.riscv64" riscv64-linux-gnu -march=rv64gc

wasm_rc=0
lock ./scripts/build-wasm.sh "$WORK/atomics.ll" "$WORK/atomics.wasm" \
    >"$WORK/atomics.wasm.log" 2>&1 || wasm_rc=$?
if [ "$wasm_rc" -eq 0 ]; then
    ok "build-wasm.sh built the wasm32 atomics module"
else
    cat "$WORK/atomics.wasm.log"
    bad "build-wasm.sh could not build the wasm32 atomics module"
fi
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# The ELF machine check keeps a silently ignored --target from passing.
for spec in 'x86-64:x86-64' 'aarch64:aarch64' 'riscv64:risc-v'; do
    tag=${spec%%:*}
    want_machine=${spec#*:}
    got_machine=$(elf_machine "$WORK/atomics.$tag")
    case "$got_machine" in
    *"$want_machine"*)
        ok "atomics $tag: ELF machine is $want_machine"
        ;;
    *)
        bad "atomics $tag: ELF machine '${got_machine:-unknown}' is not $want_machine"
        ;;
    esac
done

# ---------------------------------------------------------------------------
# Differential runs: stdout bytes and exit status against the direct reference.
# ---------------------------------------------------------------------------
say "the lifted program must behave exactly like the direct reference"
for spec in 'x86-64:' 'aarch64:qemu-aarch64' 'riscv64:qemu-riscv64'; do
    tag=${spec%%:*}
    runner=${spec#*:}
    run_exe "$tag" "$runner" "$WORK/atomics.$tag"
    if [ "$RUN_CODE" -eq "$ref_code" ]; then
        ok "atomics $tag: exit $ref_code like the reference"
    else
        bad "atomics $tag: exit $RUN_CODE, want $ref_code"
    fi
    if cmp -s "$WORK/$tag.out" "$WORK/atomics.want.out"; then
        ok "atomics $tag: stdout is byte-for-byte the reference"
    else
        bad "atomics $tag: stdout differs from the reference"
        od -An -c "$WORK/atomics.want.out" | sed -n '1,3p' | sed 's/^/    want: /'
        od -An -c "$WORK/$tag.out" | sed -n '1,3p' | sed 's/^/    got:  /'
    fi
done

# The wasm32 leg of the same IR, through the real Node host.
wr_rc=0
lock "$NODE" tests/run_host.mjs "$WORK/atomics.wasm" \
    --expect-exit "$ref_code" --expect-out "$WORK/atomics.want.out" \
    >"$WORK/atomics.wasm-run.log" 2>&1 || wr_rc=$?
if [ "$wr_rc" -eq 0 ]; then
    ok "atomics wasm32: tests/run_host.mjs agrees with the reference"
else
    cat "$WORK/atomics.wasm-run.log"
    bad "atomics wasm32: tests/run_host.mjs disagrees with the reference"
fi

finish
