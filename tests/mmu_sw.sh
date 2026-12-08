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
# "== outline mode" is the --soft-mmu-outline acceptance: hello-mmu-outline and
# mmu-all-outline are the same fixtures built with the inline TLB probe
# outlined into the x64_mmu_read/x64_mmu_write call. It asserts both artifacts
# validate, both are strictly smaller than their inline twins (mmu-all by at
# least 20 %), the outline IR carries no inline-TLB declarations, and both twins
# produce the identical stdout/exit/diagnostic through tests/run_host.mjs --
# including the cheap fault leg (mmu-all's command page is unmapped in a fresh
# runtime, so both exit 134 with the same "bad guest address" line).
# tests/mmu_host.mjs stays pointed at the inline artifacts only: its TLB
# counters are inline-mode assertions by design.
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
    *-outline) lift=--soft-mmu-outline ;;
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
# The hot/cold/mprotect rows address the *heap demand window* on purpose: the
# fixture touches those pages with no host map, which is what makes them demand
# pages.  The three wide rows are the opposite case -- the host maps 8/16/32 MiB
# before the run so it can control the chunk layout -- so their VA must be
# outside every emitted window and outside the module slots
# [0x10000000, 0x20000000): 0x30000000 (768 MiB).  Inside the heap window the
# map would be refused now (a window owns its PTEs), and before that rule it
# installed a huge chunk the bootstrap could not seed.
build_fixture bench-hot-default 6 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-hot-mmu 6 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-cold-default 7 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-cold-mmu 7 0x04000000ULL "-DMMU_BENCH_N=1000000" || true
build_fixture bench-wide-mmu 17 0x30000000ULL "-DMMU_BENCH_N=204800" || true
# 4096-set inline L1: the 16 MiB fixture fills the L1 exactly, the 32 MiB one
# conflicts by construction.  MMU_MODE_EXTRAS gates modes 25/26, so every other
# fixture (including the default-mode ones in the artifact manifest) stays
# byte-identical.
build_fixture bench-wide4096-mmu 25 0x30000000ULL \
    "-DMMU_BENCH_N=204800 -DMMU_MODE_EXTRAS=1" || true
build_fixture bench-conflict-mmu 26 0x30000000ULL \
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
# runtime-state matrix and the linear-memory alias sweep; the window-map
# refusal section ("== item 1: a map inside a demand window is refused") added
# ten more: the suite now runs 1115 checks (1112 plus the three benchmark
# assertions), and the floor keeps ~3 % of headroom below that so a dropped
# section still fails.  Per-item sections in tests/mmu_host.mjs: "== item 1:
# demand windows", "== item 1: a map inside a demand window is refused",
# "== item 4: huge 2 MiB chunks", "== item 5: permission bitsets", "== merge:
# demand markers vs huge chunks", "== runtime state:", "== guest mmap:",
# "== lifted guest load/store at a runtime linear address", "== bootstrap
# window:".
CHECKS=$(sed -n 's/^MMU-HOST: \([0-9][0-9]*\) ok.*/\1/p' "$WORK/mmu_host.log")
if [ -n "$CHECKS" ] && [ "$CHECKS" -ge 1080 ]; then
    ok "mmu_host ran $CHECKS checks"
else
    bad "mmu_host ran only ${CHECKS:-0} checks (expected at least 1080)"
fi

# The window items are soft-MMU only: the default backend's artifacts must stay
# byte-identical.  This is the gate that proves it -- the three default-mode
# fixtures built above and, when tests/run.sh has run in this tree, every
# top-level build/*.wasm and build/*.ll.  Rows whose file is not built yet are
# counted as missing, not as failures, so this runs before run.sh too; the
# floor below makes sure the rows that *this* script builds were really seen.
#
# Documented environment drift (tests/expected/default-artifacts.drift): rows of
# the manifest that are known to hash differently in this environment.  The
# allowance is exact-match, not a tolerance -- a drifted row is accepted only
# when (a) it is listed in that file and (b) its current hash equals the hash
# recorded there.  An unlisted drift row, or a listed row whose bytes changed
# again, still fails; the pin stays the gate and the drift file only names the
# rows this machine cannot produce.  On a machine that produces the pinned
# bytes nothing in the file matches and it is inert.
say "default-mode artifacts unchanged (soft-MMU-only change)"
MANIFEST=tests/expected/default-artifacts.sha256
DRIFT=tests/expected/default-artifacts.drift
# The hash `tests/expected/default-artifacts.drift` records for $1, or "" when
# that file does not list it.
drift_hash() {
    [ -f "$DRIFT" ] || return 0
    while read -r h p rest; do
        case "$h" in ''|\#*) continue ;; esac
        [ "$p" = "$1" ] || continue
        printf '%s' "$h"
        return 0
    done <"$DRIFT"
    return 0
}
if [ ! -f "$MANIFEST" ]; then
    bad "missing $MANIFEST"
else
    DC=0
    DMISS=0
    DBAD=0
    DKNOWN=0
    while read -r want path; do
        case "$want" in ''|\#*) continue ;; esac
        [ -n "$path" ] || continue
        if [ ! -f "$path" ]; then
            DMISS=$((DMISS + 1))
            continue
        fi
        got=$(sha256sum "$path" | cut -d' ' -f1)
        DC=$((DC + 1))
        if [ "$got" = "$want" ]; then
            continue
        fi
        dwant=$(drift_hash "$path")
        if [ -n "$dwant" ] && [ "$dwant" = "$got" ]; then
            DKNOWN=$((DKNOWN + 1))
        elif [ -n "$dwant" ]; then
            bad "$path drifted to $got, but $DRIFT documents $dwant"
            DBAD=1
        else
            bad "$path drifted: $got want $want"
            DBAD=1
        fi
    done <"$MANIFEST"
    # Bookkeeping on the drift file itself: every entry has to name a manifest
    # row, otherwise it silently allows nothing and the file rots.
    DENTRIES=0
    if [ -f "$DRIFT" ]; then
        while read -r h p rest; do
            case "$h" in ''|\#*) continue ;; esac
            [ -n "$p" ] || continue
            DENTRIES=$((DENTRIES + 1))
            if ! awk -v p="$p" '$2 == p { f = 1 } END { exit f ? 0 : 1 }' \
                    "$MANIFEST"; then
                bad "$DRIFT documents $p, which $MANIFEST does not list"
                DBAD=1
            fi
        done <"$DRIFT"
    fi
    if [ "$DC" -lt 3 ]; then
        bad "only $DC default artifacts were found ($DMISS missing)"
    elif [ "$DBAD" -eq 0 ]; then
        ok "$((DC - DKNOWN)) default-mode artifacts byte-identical ($DMISS not built yet)"
        if [ "$DKNOWN" -ne 0 ]; then
            ok "$DKNOWN documented artifact drift row(s) ($DRIFT lists $DENTRIES)"
        fi
    fi
fi

say "outline mode: same guest, smaller artifact"
# --soft-mmu-outline keeps the soft-MMU memory model and replaces the inline
# TLB probe with the outlined x64_mmu_read/x64_mmu_write helper call, so the
# emitted IR and the artifact shrink without any guest-visible change. The
# twins below use the same fixture source and the same build recipe as their
# inline siblings; only the suffix mapping in build_fixture differs. The
# inline artifacts are exactly the ones the sections above already gate
# (tests/expected/default-artifacts.sha256 hashes the default mode, and
# tests/mmu_host.mjs is the inline-mode counter gate and is deliberately not
# pointed at these artifacts).
"$GCC" $GCC_FLAGS tests/fixtures/hello.c -o "$WORK/hello.native" \
    >"$WORK/hello.gcc.log" 2>&1 \
    && ./scripts/build-wasm.sh --soft-mmu-outline "$WORK/hello.native" \
        "$WORK/hello-mmu-outline.wasm" >"$WORK/hello-mmu-outline.wasm.log" 2>&1 \
    && ok "built hello-mmu-outline" || bad "hello-mmu-outline build"
build_fixture mmu-all-outline 0 0x40000000ULL "-DMMU_CMD_VA=0x4000f000ULL" || true

# A WebAssembly.validate pass is the cheapest proof that the outlined IR is
# still a well-formed module: a dropped declaration or a mistyped call would
# fail here before any guest code runs.
validate() {
    "$NODE" -e 'const fs = require("node:fs");
process.exit(WebAssembly.validate(fs.readFileSync(process.argv[1])) ? 0 : 1)' "$1"
}
for f in hello-mmu-outline mmu-all-outline; do
    if [ -f "$WORK/$f.wasm" ] && validate "$WORK/$f.wasm"; then
        ok "$f.wasm validates"
    else
        bad "$f.wasm does not validate"
    fi
done

# The size claim, in the ok line: hello has 4 accesses (any strict reduction
# is the probe's emitted cost) and mmu-all has 57 (the probe is most of the
# artifact difference, so at least 20 % smaller is required).
h_in=$(wc -c <"$WORK/hello-mmu.wasm")
h_out=$(wc -c <"$WORK/hello-mmu-outline.wasm")
if [ "$h_out" -lt "$h_in" ]; then
    ok "hello-mmu: inline $h_in -> outline $h_out bytes (strictly smaller)"
else
    bad "hello-mmu: outline $h_out bytes is not smaller than inline $h_in"
fi
a_in=$(wc -c <"$WORK/mmu-all.wasm")
a_out=$(wc -c <"$WORK/mmu-all-outline.wasm")
if [ $((a_out * 100)) -le $((a_in * 80)) ]; then
    ok "mmu-all: inline $a_in -> outline $a_out bytes ($(( (a_in - a_out) * 100 / a_in )) % smaller)"
else
    bad "mmu-all: outline $a_out bytes is not >=20 % below inline $a_in"
fi

# The reduction has to come from the outlined probe: the outline IR must not
# reference the inline-TLB arrays at all (they are declared only in inline
# mode), and @x64_addr must be the helper call.
if ./build/x64lang --backend=ir --soft-mmu --soft-mmu-outline "$WORK/hello.native" \
        -o "$WORK/hello-outline.ll" >"$WORK/hello-outline.ll.log" 2>&1 \
        && ! grep -q '@x64_ftlb\|@x64_btlb\|@x64_mmu_plain' "$WORK/hello-outline.ll" \
        && grep -q 'call ptr @x64_mmu_read(i64 %addr, i64 %width)' "$WORK/hello-outline.ll"; then
    ok "outline IR drops the inline-TLB declarations and @x64_addr is the helper call"
else
    bad "outline IR still carries the inline probe"
fi

# Run both twins through the same Node host and compare what the guest can see.
# hello is the success leg (exit 0, byte-identical stdout); mmu-all is the cheap
# fault leg: a fresh runtime has no page at the fixture's command VA, so both
# twins must diagnose the same access and exit 134.
if "$NODE" tests/run_host.mjs "$WORK/hello-mmu.wasm" --expect-exit 0 \
        --save-out "$WORK/outline-hello-inline.out" \
        >"$WORK/outline-hello-inline.run" 2>&1 \
        && "$NODE" tests/run_host.mjs "$WORK/hello-mmu-outline.wasm" --expect-exit 0 \
            --expect-out "$WORK/outline-hello-inline.out" \
            --save-out "$WORK/outline-hello-outline.out" \
            >"$WORK/outline-hello-outline.run" 2>&1 \
        && cmp -s "$WORK/outline-hello-inline.out" "$WORK/outline-hello-outline.out"; then
    ok "hello-mmu-outline: exit 0 and stdout identical to the inline twin"
else
    tail -5 "$WORK/outline-hello-outline.run" 2>/dev/null
    bad "hello-mmu-outline: run differs from the inline twin"
fi
if "$NODE" tests/run_host.mjs "$WORK/mmu-all.wasm" --expect-exit 134 \
        --save-out "$WORK/outline-all-inline.out" \
        --save-err "$WORK/outline-all-inline.err" \
        >"$WORK/outline-all-inline.run" 2>&1 \
        && "$NODE" tests/run_host.mjs "$WORK/mmu-all-outline.wasm" --expect-exit 134 \
            --expect-out "$WORK/outline-all-inline.out" \
            --save-out "$WORK/outline-all-outline.out" \
            --save-err "$WORK/outline-all-outline.err" \
            >"$WORK/outline-all-outline.run" 2>&1 \
        && cmp -s "$WORK/outline-all-inline.out" "$WORK/outline-all-outline.out" \
        && cmp -s "$WORK/outline-all-inline.err" "$WORK/outline-all-outline.err" \
        && grep -Eq 'x64lang: (guest protection fault at|bad guest address) 0x[0-9a-f]{16}' \
            "$WORK/outline-all-outline.err"; then
    ok "mmu-all-outline: exit 134 and identical diagnostic ($(head -1 "$WORK/outline-all-outline.err"))"
else
    tail -5 "$WORK/outline-all-outline.run" 2>/dev/null
    bad "mmu-all-outline: fault leg differs from the inline twin"
fi

say "module sizes"
for f in hello-mmu mmu-all bench-hot-mmu bench-cold-mmu bench-wide-mmu \
         bench-wide4096-mmu bench-conflict-mmu bench-mprotect-mmu \
         hello-mmu-outline mmu-all-outline; do
    [ -f "$WORK/$f.wasm" ] \
        && printf '   %-20s %6s bytes\n' "$f" "$(wc -c <"$WORK/$f.wasm")"
done

finish
