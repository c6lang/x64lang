#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/alu.sh -- the wasm ALU / lazy-flags differential.
#
# It builds tests/fixtures/alu.c as a static x86-64 ELF and runs it natively.
# That program is an instruction probe: for every (operation, width, vector) it
# executes one x86 instruction on pseudo-random operands and writes a 64-byte
# record holding the inputs, the two output registers and the five flags this
# tree models (CF/PF/ZF/SF/OF). tests/alu_emit.c6 emits the same sweep as a wasm
# module in which every one of those instructions is lowered by
# src/x64/wasm/alu.c6 -- through wa_alu / wa_shift / wa_muldiv / wa_setcc /
# wa_cmovcc / wa_jcc, the same calls the D2 lowering will make -- and the D1
# host (tests/direct_host.mjs) executes it. The two record streams must be
# byte-identical, so the differential compares two real executions of the
# instruction, never expected text.
#
# Both sides leave out what the architecture leaves undefined, and nothing else:
#   * OF for a shift or rotate count above 1 (the count-0 and count-1 cases are
#     compared);
#   * every flag after div/idiv (the record compares quotient and remainder
#     only).
# Those two rules live in the fixture and in the emitter, side by side, so they
# cannot drift apart silently.
#
# The trap legs drive the two #DE causes on purpose: a zero divisor and
# idiv INT32_MIN / -1. Both must exit 132 with the reason-2 report the tree's
# runtime prints, at address 0 because this harness carries no guest
# instruction pointer.
#
#   ./tests/alu.sh        # exit 0 and "PASS: alu differential"
#
# run ./build.sh first; the tools can be overridden: C6C=... GCC=... NODE=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-c6c}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
BUILD=build
ALUOUT="$BUILD/alu"
FAILED=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

# Same lock discipline as tests/insns.sh: the documented invocation is
# `flock $LOCK ./tests/alu.sh`, and a nested flock on an inherited fd would
# block forever, so use the lock directly when this process already holds it.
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

FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 -fno-stack-protector -fcf-protection=none -fno-pic"

mkdir -p "$ALUOUT" || exit 1

# --- 1. the unit tests of the two modules ---------------------------------
say "alu: the unit tests (c6c -test)"
for mod in flags alu; do
    if lock "$C6C" -I src -test "src/x64/wasm/$mod.c6" >"$ALUOUT/$mod.unit.log" 2>&1; then
        ok "src/x64/wasm/$mod.c6: $(tail -1 "$ALUOUT/$mod.unit.log")"
    else
        bad "src/x64/wasm/$mod.c6 unit tests failed"
        tail -5 "$ALUOUT/$mod.unit.log"
    fi
done

# --- 2. the native reference ----------------------------------------------
say "alu: the native reference (tests/fixtures/alu.c)"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/alu.c -o "$ALUOUT/alu_ref" \
        >"$ALUOUT/gcc.log" 2>&1; then
    ok "tests/fixtures/alu.c: built as a static x86-64 ELF"
else
    bad "tests/fixtures/alu.c: $(tail -3 "$ALUOUT/gcc.log")"
    printf '\nFAIL: alu differential\n'
    exit 1
fi
if lock "$ALUOUT/alu_ref" >"$ALUOUT/native.bin" 2>"$ALUOUT/native.err"; then
    ok "the native probe wrote $(wc -c <"$ALUOUT/native.bin") bytes of records"
else
    bad "the native probe failed: $(tail -3 "$ALUOUT/native.err")"
    printf '\nFAIL: alu differential\n'
    exit 1
fi

# --- 3. the wasm side -----------------------------------------------------
say "alu: the wasm sweep (tests/alu_emit.c6)"
if ! lock "$C6C" -I src tests/alu_emit.c6 -o "$ALUOUT/alu_emit" \
        >"$ALUOUT/c6c.log" 2>&1; then
    bad "tests/alu_emit.c6: $(tail -3 "$ALUOUT/c6c.log")"
    printf '\nFAIL: alu differential\n'
    exit 1
fi
ok "tests/alu_emit.c6: built the emitter"
if lock "$ALUOUT/alu_emit" "$ALUOUT/alu.wasm" >"$ALUOUT/emit.log" 2>&1; then
    ok "$(grep -m1 'vectors' "$ALUOUT/emit.log" | sed 's/^alu_emit: //')"
else
    bad "the emitter failed: $(tail -3 "$ALUOUT/emit.log")"
    printf '\nFAIL: alu differential\n'
    exit 1
fi
if lock "$NODE" tests/direct_host.mjs "$ALUOUT/alu.wasm" --expect-exit 0 \
        --save-out "$ALUOUT/wasm.bin" >"$ALUOUT/host.log" 2>&1; then
    ok "the wasm module ran through the direct host, exit 0"
else
    bad "the direct host rejected the module: $(tail -3 "$ALUOUT/host.log")"
    printf '\nFAIL: alu differential\n'
    exit 1
fi

# --- 4. the differential --------------------------------------------------
say "alu: the record streams"
nrec=$(($(wc -c <"$ALUOUT/native.bin") / 64))
wrec=$(($(wc -c <"$ALUOUT/wasm.bin") / 64))
if [ "$nrec" -eq "$wrec" ] && [ "$nrec" -gt 0 ]; then
    ok "$nrec records on both sides (64 bytes each)"
else
    bad "record count $nrec native vs $wrec wasm"
fi
if cmp -s "$ALUOUT/native.bin" "$ALUOUT/wasm.bin"; then
    ok "every record matches: values and CF/PF/ZF/SF/OF"
else
    bad "the record streams differ"
    cmp -l "$ALUOUT/native.bin" "$ALUOUT/wasm.bin" | head -10
fi

# --- 5. the two #DE causes ------------------------------------------------
say "alu: the division traps"
trap_check() {
    local tag=$1
    local mode=$2
    local out="$ALUOUT/$tag"
    local want="x64lang: guest trap at 0x0000000000000000 reason 2 (divide error)"
    if ! lock "$ALUOUT/alu_emit" "$out.wasm" "$mode" >"$out.emit.log" 2>&1; then
        bad "$tag: the emitter failed: $(tail -2 "$out.emit.log")"
        return 1
    fi
    if lock "$NODE" tests/direct_host.mjs "$out.wasm" --expect-exit 132 \
            --save-out "$out.txt" >"$out.host.log" 2>&1; then
        ok "$tag: the module exited 132 through WaHelpers.trap"
    else
        bad "$tag: want exit 132, got: $(tail -1 "$out.host.log")"
        return 1
    fi
    if [ "$(cat "$out.txt")" = "$want" ]; then
        ok "$tag: $want"
    else
        bad "$tag: trap text <$(cat "$out.txt")>"
    fi
}
trap_check div0 div0
trap_check idivmin idivmin

# --- 6. verdict -----------------------------------------------------------
if [ "$FAILED" -ne 0 ]; then
    printf '\nFAIL: alu differential\n'
    exit 1
fi
printf '\nPASS: alu differential\n'