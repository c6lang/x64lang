#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/mprotect_sw.sh — software page-permission table acceptance.
#
# Nine compile-time modes of tests/fixtures/mprotect_sw.c cover:
#   0  validation + PROT_NONE -> RW -> PROT_READ transitions (exit 0)
#   1  PROT_NONE read faults          2  PROT_NONE write faults
#   3  PROT_READ write faults         4  write(2) into PROT_NONE is -EFAULT
#   5  mprotect unmapped/freed -ENOMEM (model-only; Linux accepts the first)
#   6  munmap makes the page PROT_NONE (load faults)
#   7  image (.data) page protection  8  stack page protection
#
# Native Linux uses SIGSEGV (shell exit 139) for the faulting modes; the
# lifted and wasm32 runs must instead exit 134 with the deterministic
# `x64lang: guest protection fault ...` diagnostic. The bytes
# printed before the fault must be identical in all three runs.
#
#   ./tests/mprotect_sw.sh        # exit 0 and "PASS: mprotect_sw"

set -u
cd "$(dirname "$0")/.." || exit 1

GCC=${GCC:-gcc}
NODE=${NODE:-node}
BUILD=${BUILD:-build}
WORK=$BUILD/mprotect-sw
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: mprotect_sw"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: mprotect_sw"
    exit 0
}

[ -x "$BUILD/x64lang" ] || {
    echo "mprotect_sw.sh: $BUILD/x64lang is missing (run tests/run.sh first)" >&2
    exit 1
}
mkdir -p "$WORK" || exit 1

say "building the nine software-mprotect modes"

for m in 0 1 2 3 4 5 6 7 8; do
    src=tests/fixtures/mprotect_sw.c
    native=$WORK/mprotect-sw-$m.native
    if "$GCC" -nostdlib -static -no-pie -O1 -fcf-protection=none \
            -DMPROTECT_SW_MODE=$m "$src" -o "$native" \
            >"$WORK/mode-$m.gcc.log" 2>&1; then
        ok "gcc built mode $m"
    else
        bad "gcc failed for mode $m"
        continue
    fi
    if "$BUILD/x64lang" --backend=ir "$native" -o "$WORK/mprotect-sw-$m.ll" \
            >"$WORK/mode-$m.lift.log" 2>&1; then
        ok "x64lang lifted mode $m"
    else
        bad "x64lang failed for mode $m: $(tail -1 "$WORK/mode-$m.lift.log")"
        continue
    fi
    if ./scripts/build-wasm.sh --native "$WORK/mprotect-sw-$m.ll" \
            "$WORK/mprotect-sw-$m.lifted" >"$WORK/mode-$m.link.log" 2>&1; then
        ok "linked native mode $m"
    else
        bad "native link failed for mode $m"
        continue
    fi
    if ./scripts/build-wasm.sh "$native" "$WORK/mprotect-sw-$m.wasm" \
            >"$WORK/mode-$m.wasm.log" 2>&1; then
        ok "built wasm mode $m"
    else
        bad "wasm build failed for mode $m"
        continue
    fi
done

say "checking exit codes, stdout and protection-fault diagnostics"
for m in 0 1 2 3 4 5 6 7 8; do
    native=$WORK/mprotect-sw-$m.native
    lifted=$WORK/mprotect-sw-$m.lifted
    wasm=$WORK/mprotect-sw-$m.wasm
    [ -x "$native" ] && [ -x "$lifted" ] && [ -f "$wasm" ] || continue

    native_rc=0
    "$native" >"$WORK/mode-$m.native.out" 2>"$WORK/mode-$m.native.err" \
        || native_rc=$?
    lifted_rc=0
    "$lifted" >"$WORK/mode-$m.lifted.out" 2>"$WORK/mode-$m.lifted.err" \
        || lifted_rc=$?

    case $m in
        0|4) want_native=0; want_lifted=0; want_fault=0 ;;
        5)   want_native=0; want_lifted=0; want_fault=0 ;;
        *)   want_native=139; want_lifted=134; want_fault=1 ;;
    esac

    if [ "$native_rc" -eq "$want_native" ] \
            && [ "$lifted_rc" -eq "$want_lifted" ]; then
        ok "mode $m: native=$native_rc lifted=$lifted_rc"
    else
        bad "mode $m: native=$native_rc want=$want_native, lifted=$lifted_rc want=$want_lifted"
    fi

    if [ "$m" -eq 5 ]; then
        printf '%s\n' \
            'mmap:ok' \
            'unmapped-window:fffffffffffffff4' \
            'munmap:0000000000000000' \
            'freed:fffffffffffffff4' >"$WORK/mode-5.expected"
        if cmp -s "$WORK/mode-5.lifted.out" "$WORK/mode-5.expected"; then
            ok "mode 5: the model rejects unmapped and freed mprotect ranges"
        else
            bad "mode 5: model-only output differs"
        fi
    elif cmp -s "$WORK/mode-$m.native.out" "$WORK/mode-$m.lifted.out"; then
        ok "mode $m: lifted stdout matches native byte-for-byte"
    else
        bad "mode $m: native and lifted stdout differ"
    fi

    if [ "$want_fault" -eq 1 ]; then
        if grep -Eq 'x64lang: guest protection fault at 0x[0-9a-f]{16}' \
                "$WORK/mode-$m.lifted.err"; then
            ok "mode $m: deterministic protection fault diagnostic"
        else
            bad "mode $m: missing/wrong protection fault diagnostic"
        fi
    fi

    if [ "$want_fault" -eq 1 ]; then
        node_rc=0
        "$NODE" tests/run_host.mjs "$wasm" --expect-exit "$want_lifted" \
            --expect-out "$WORK/mode-$m.lifted.out" \
            --expect-err-regex 'guest protection fault' \
            --save-out "$WORK/mode-$m.wasm.out" \
            >"$WORK/mode-$m.wasm.run" 2>&1 || node_rc=$?
        if [ "$node_rc" -eq 0 ]; then
            ok "mode $m: wasm32 exit $want_lifted, identical stdout, protection fault"
        else
            tail -5 "$WORK/mode-$m.wasm.run"
            bad "mode $m: wasm32 leg failed"
        fi
    else
        if "$NODE" tests/run_host.mjs "$wasm" --expect-exit "$want_lifted" \
                --expect-out "$WORK/mode-$m.lifted.out" \
                --save-out "$WORK/mode-$m.wasm.out" \
                >"$WORK/mode-$m.wasm.run" 2>&1; then
            ok "mode $m: wasm32 exit $want_lifted and identical stdout"
        else
            tail -5 "$WORK/mode-$m.wasm.run"
            bad "mode $m: wasm32 leg failed"
        fi
    fi
done

finish
