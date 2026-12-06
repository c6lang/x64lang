#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/mmu_sw.sh -- X2d opt-in software-MMU acceptance.
#
# Builds the lifted MMU fixture and the benchmark fixtures in two variants:
#   * default window path (no --soft-mmu), used as the direct baseline;
#   * software-MMU path (x64lang --soft-mmu + build-wasm --soft-mmu), which
#     links wasm/x64_mmu.c with -DX64_SOFT_MMU=1.
# Then tests/mmu_host.mjs drives the exported per-process API and runs the
# lifted fixture in two address spaces (same VA -> different PA), PROT_NONE,
# mprotect recovery, and fork/COW isolation.
#
# Item 1 (lazy demand windows + the plain fast path) is verified here:
# tests/mmu_host.mjs "== item 1" asserts a zero-frame bootstrap, a hello run
# under 64 frames, demand-zero first touches, the image's one contiguous run,
# the plain -> checked transition on mprotect/munmap/fork and the emitted plain
# block's counter.  The default-mode manifest below is what proves none of it
# reached the non-MMU backend.
#
# Item 3 (power-of-two windows + guard pages) is verified here too: the host
# checks read the emitted @x64_mmu_win_* table and assert that every window is
# a power-of-two aligned span with one unmapped guard page inside it, the
# fixture's modes 20-24 trap one byte past the heap/mmap/rt windows and just
# past the stack pad, and the last section hashes the default-mode artifacts
# against tests/expected/default-artifacts.sha256 to prove the layout change
# did not leak into the default backend.
#
# Items 4 and 5 are verified here: "== item 4" maps 32 MiB as 16 chunk entries
# (no leaf tables, no PTE walk, split-on-write on the first COW write, both
# through the API and through the lifted probe in bench fixture mmu-huge-mmu),
# and "== item 5" keeps the three-plus-one permission bitsets exactly equal to
# the 512 PTEs of every leaf table across map/protect/unmap/fork/COW/split.
#
# The boundary suite (== runtime state / == guest mmap / == lifted guest
# load/store / == bootstrap window) is the isolation claim: the MMU's own
# linear memory -- inline TLB arrays, frame table, leaf page tables, scratch and
# fault records, located by content from the public API -- must never be
# reachable as a guest VA, no guest mmap/mprotect may alias it, and the image
# window is a copy rather than an alias of the module's buffer.  Its fixture
# modes are 40-43 in tests/fixtures/mmu_sw.c (MMU_CMD_VA builds only).
#
#   ./tests/mmu_sw.sh        # exit 0 and "PASS: mmu_sw

set -u
cd "$(dirname "$0")/.." || exit 1

GCC=${GCC:-gcc}
NODE=${NODE:-node}
BUILD=${BUILD:-build}
WORK=$BUILD/mmu-sw
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: mmu_sw"
        exit 1
    fi
    printf '%d build checks ok\n' "$OKS"
    echo "PASS: mmu_sw"
    exit 0
}

[ -x "$BUILD/x64lang" ] || {
    echo "mmu_sw.sh: $BUILD/x64lang is missing (run ./build.sh first)" >&2
    exit 1
}
mkdir -p "$WORK" || exit 1

GCC_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic -fno-jump-tables"

build_fixture() {
    local name=$1
    local mode=$2
    local va=$3
    local extra=$4
    local native=$WORK/$name.native
    local wasm=$WORK/$name.wasm
    if ! "$GCC" $GCC_FLAGS -DMMU_MODE="$mode" -DMMU_TEST_VA="$va" $extra \
            tests/fixtures/mmu_sw.c -o "$native" >"$WORK/$name.gcc.log" 2>&1; then
        bad "gcc $name"
        return 1
    fi
    local lift=
    case "$name" in
    *-mmu|mmu-all) lift=--soft-mmu ;;
    esac
    if ! ./scripts/build-wasm.sh $lift "$native" "$wasm" \
            >"$WORK/$name.wasm.log" 2>&1; then
        bad "build-wasm $name"
        return 1
    fi
    ok "built $name (mode $mode, $wasm)"
    return 0
}

say "building the lifted MMU fixture"
build_fixture mmu-all 0 0x40000000ULL "-DMMU_CMD_VA=0x4000f000ULL" || true
# Item 4: mode 27 (write page 0 then page 1 of one 2 MiB block) at a 2 MiB
# aligned VA, so the harness can map that chunk huge and check that the first
# lifted write splits it and the second one still COWs its sibling.
build_fixture mmu-huge-mmu 27 0x40000000ULL "-DMMU_CMD_VA=0x40200000ULL" || true
"$GCC" $GCC_FLAGS tests/fixtures/hello.c -o "$WORK/hello.native" \
    >"$WORK/hello.gcc.log" 2>&1 \
    && ./scripts/build-wasm.sh --soft-mmu "$WORK/hello.native" \
        "$WORK/hello-mmu.wasm" >"$WORK/hello-mmu.wasm.log" 2>&1 \
    && ok "built hello-mmu" || bad "hello-mmu build"

say "building benchmark fixtures (direct vs MMU)"
build_fixture bench-hot-default 6 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-hot-mmu 6 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-cold-default 7 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-cold-mmu 7 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-wide-mmu 17 0x08000000ULL "-DMMU_BENCH_N=204800" || true
# 4096-set inline L1: the 16 MiB fixture fills the L1 exactly, the 32 MiB one
# conflicts by construction.  MMU_MODE_EXTRAS gates modes 25/26, so every other
# fixture (including the default-mode ones in the artifact manifest) stays
# byte-identical.
build_fixture bench-wide4096-mmu 25 0x08000000ULL \
    "-DMMU_BENCH_N=204800 -DMMU_MODE_EXTRAS=1" || true
build_fixture bench-conflict-mmu 26 0x08000000ULL \
    "-DMMU_BENCH_N=204800 -DMMU_MODE_EXTRAS=1" || true
build_fixture bench-mprotect-default 8 0x04001000ULL "-DMMU_BENCH_N=20000" || true
build_fixture bench-mprotect-mmu 8 0x04001000ULL "-DMMU_BENCH_N=20000" || true

say "running the MMU host checks and benchmarks"
if "$NODE" tests/mmu_host.mjs --dir "$WORK" --bench >"$WORK/mmu_host.log" 2>&1; then
    cat "$WORK/mmu_host.log"
    ok "tests/mmu_host.mjs"
else
    cat "$WORK/mmu_host.log"
    bad "tests/mmu_host.mjs"
fi

# A floor on the number of host checks, so a silently skipped section (an
# early return, a renamed test) fails the suite instead of shrinking it.
# Items 1, 2, 3 and 6 each raised it (and the merged suite gained the
# two-epoch regression test); item 4's huge-chunk and item 5's bitset
# sections raised it again, and the boundary suite adds the six-phase
# runtime-state matrix and the linear-memory alias sweep: the suite now runs
# 1104 checks (1101 plus the three benchmark assertions), and the floor keeps
# ~3 % of headroom below that so a dropped section still fails.  Per-item
# sections in tests/mmu_host.mjs: "== item 1: demand windows", "== item 4: huge
# 2 MiB chunks", "== item 5: permission bitsets", "== merge: demand markers vs
# huge chunks", "== runtime state:", "== guest mmap:", "== lifted guest
# load/store at a runtime linear address", "== bootstrap window:".
CHECKS=$(sed -n 's/^MMU-HOST: \([0-9][0-9]*\) ok.*/\1/p' "$WORK/mmu_host.log")
if [ -n "$CHECKS" ] && [ "$CHECKS" -ge 1070 ]; then
    ok "mmu_host ran $CHECKS checks"
else
    bad "mmu_host ran only ${CHECKS:-0} checks (expected at least 1070)"
fi

# The window items are soft-MMU only: the default backend's artifacts must stay
# byte-identical.  This is the gate that proves it -- the three default-mode
# fixtures built above and, when tests/run.sh has run in this tree, every
# top-level build/*.wasm and build/*.ll.  Rows whose file is not built yet are
# counted as missing, not as failures, so this runs before run.sh too; the
# floor below makes sure the rows that *this* script builds were really seen.
say "default-mode artifacts unchanged (soft-MMU-only change)"
MANIFEST=tests/expected/default-artifacts.sha256
if [ ! -f "$MANIFEST" ]; then
    bad "missing $MANIFEST"
else
    DC=0
    DMISS=0
    DBAD=0
    while read -r want path; do
        case "$want" in ''|\#*) continue ;; esac
        [ -n "$path" ] || continue
        if [ ! -f "$path" ]; then
            DMISS=$((DMISS + 1))
            continue
        fi
        got=$(sha256sum "$path" | cut -d' ' -f1)
        DC=$((DC + 1))
        if [ "$got" != "$want" ]; then
            bad "$path drifted: $got want $want"
            DBAD=1
        fi
    done <"$MANIFEST"
    if [ "$DC" -lt 3 ]; then
        bad "only $DC default artifacts were found ($DMISS missing)"
    elif [ "$DBAD" -eq 0 ]; then
        ok "$DC default-mode artifacts byte-identical ($DMISS not built yet)"
    fi
fi

say "module sizes"
for f in hello-mmu mmu-all bench-hot-mmu bench-cold-mmu bench-wide-mmu \
         bench-wide4096-mmu bench-conflict-mmu bench-mprotect-mmu; do
    [ -f "$WORK/$f.wasm" ] \
        && printf '   %-20s %6s bytes\n' "$f" "$(wc -c <"$WORK/$f.wasm")"
done

finish
