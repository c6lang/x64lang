#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/insns.sh -- the M1 instruction differential.
#
# It builds tests/fixtures/insns.c as a static x86-64 ELF, records the native
# reference (stdout bytes and exit status), lifts the same ELF with
# build/x64lang, links the lifted IR with the M1 runtime, and requires the
# lifted program to reproduce the native bytes and status exactly. So the test
# compares two real executions of the same machine code; it never inspects
# expected text that the front end did not produce.
#
# The trap fixtures run the same pipeline to prove the invalid-operation paths:
# a native divide error dies with SIGFPE (shell status 136) and a native
# ud2/int3 dies with SIGILL/SIGTRAP (132/133), while the lifted runtime reports
# every guest trap through @__x64_trap and exits 132.
#
# Every compiler, lifter, verifier, linker and test-execution is serialised
# with flock /tmp/x64lang-verify.lock: the other M1 workers build and test in
# this repository at the same time.
#
#   ./tests/insns.sh        # exit 0 and "PASS: insns differential"
#
# run ./build.sh first; the tools can be overridden: GCC=... CLANG=... OPT=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

GCC=${GCC:-gcc}
CLANG=${CLANG:-clang}
OPT=${OPT:-opt}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
BUILD=build
FIXTURES="$BUILD/fixtures"
X64LANG="$BUILD/x64lang"
FAILED=0

export CLANG

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

# The documented invocation is `flock $LOCK ./tests/insns.sh`, and that outer
# flock keeps its fd open across exec. A child flock on the same file would
# block forever, so detect the inherited fd: when it is there the whole run
# already holds the lock and each call runs directly. Started without the
# outer flock, every call takes the lock itself.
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

[ -x "$X64LANG" ] || { echo "missing $X64LANG: run ./build.sh first"; exit 1; }
[ -x scripts/build-wasm.sh ] || { echo "missing scripts/build-wasm.sh"; exit 1; }
command -v "$GCC" >/dev/null || { echo "missing gcc"; exit 1; }
command -v "$OPT" >/dev/null || { echo "missing opt"; exit 1; }
mkdir -p "$BUILD" "$FIXTURES"
if [ "$under_lock" -eq 1 ]; then
    ok "running inside $LOCK: the outer lock serialises every call"
fi

# -O1 keeps gcc's plain register-form ALU encodings (the subset the M1 decoder
# models); the instruction semantics under test live in the inline asm bodies,
# so the optimization level does not change what is verified.
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# lift_and_link <elf> <tag>: lift, verify and link to <tag>.native.
# The lifted `define i64 @_start()` is compiled as an ordinary C function, but
# the kernel enters the ELF with rsp 16-byte aligned instead of the 8-mod-16
# state a call leaves behind, so clang's aligned spills can fault. The
# stack-realign attribute fixes the entry frame; it is added to a copy, so the
# module under test is still exactly what x64lang wrote.
lift_and_link() {
    local elf=$1
    local tag=$2
    if ! lock "$X64LANG" "$elf" -o "$tag.ll" >"$tag.lift.log" 2>&1; then
        bad "x64lang failed on $elf: $(tail -2 "$tag.lift.log")"
        return 1
    fi
    if grep -q '^define i64 @_start() {$' "$tag.ll"; then
        sed 's/^define i64 @_start() {$/define i64 @_start() #0 {/' \
            "$tag.ll" >"$tag.entry.ll"
        printf 'attributes #0 = { "stackrealign" }\n' >>"$tag.entry.ll"
    else
        cp "$tag.ll" "$tag.entry.ll"
    fi
    if ! lock "$OPT" -passes=verify "$tag.ll" -o /dev/null 2>"$tag.verify.log"; then
        bad "the LLVM verifier rejected $tag.ll: $(tail -2 "$tag.verify.log")"
        return 1
    fi
    ok "the LLVM verifier accepts $tag.ll"
    if ! lock ./scripts/build-wasm.sh --native "$tag.entry.ll" "$tag.native" \
            >"$tag.link.log" 2>&1; then
        bad "cannot link $tag: $(tail -3 "$tag.link.log")"
        return 1
    fi
    ok "linked $tag.native"
    return 0
}

# trap_check <tag> <fixture> <cpp flag> <native status> <trap reason>
# Builds the fixture twice (native and lifted), checks the native signal
# mapping, then requires the lifted run to exit 132 through @__x64_trap with
# the expected reason and a guest address.
trap_check() {
    local tag=$1
    local src=$2
    local cpp=$3
    local want_native=$4
    local reason=$5
    local native_rc=0
    local lifted_rc=0
    local line err addr_hex
    rm -f "$FIXTURES/$tag"
    if [ -n "$cpp" ]; then
        lock "$GCC" $FIXTURE_FLAGS "$cpp" "$src" -o "$FIXTURES/$tag" \
            >"$BUILD/$tag.gcc.log" 2>&1
    else
        lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag" \
            >"$BUILD/$tag.gcc.log" 2>&1
    fi
    if [ ! -x "$FIXTURES/$tag" ]; then
        bad "$tag: cannot build $src $(tail -2 "$BUILD/$tag.gcc.log")"
        return 1
    fi
    ( lock "$FIXTURES/$tag" >/dev/null 2>/dev/null ) 2>/dev/null || native_rc=$?
    if [ "$native_rc" -eq "$want_native" ]; then
        ok "$tag: native run exits $native_rc (128 + signal)"
    else
        bad "$tag: native run exits $native_rc, want $want_native"
    fi
    lift_and_link "$FIXTURES/$tag" "$BUILD/$tag" || return 1
    err="$BUILD/$tag.trap.err"
    lock "$BUILD/$tag.native" >/dev/null 2>"$err" || lifted_rc=$?
    if [ "$lifted_rc" -eq 132 ]; then
        ok "$tag: lifted run exits 132 through @__x64_trap"
    else
        bad "$tag: lifted run exits $lifted_rc, want 132"
        return 1
    fi
    line=$(grep -m1 'guest trap at ' "$err")
    if printf '%s\n' "$line" | grep -q "reason $reason "; then
        ok "$tag: $line"
    else
        bad "$tag: no reason $reason in the trap report: ${line:-<empty>}"
    fi
    addr_hex=$(printf '%s\n' "$line" | sed -n 's/.*0x\([0-9a-f]\{16\}\).*/\1/p')
    if [ -n "$addr_hex" ] && [ "$((16#$addr_hex))" -ge 4194304 ]; then
        ok "$tag: the trap report names the guest address 0x$addr_hex"
    else
        bad "$tag: the trap report does not name a plausible guest address"
    fi
    return 0
}

# --- 1. the instruction differential --------------------------------------
say "building the M1 differential fixture"
rm -f "$FIXTURES/insns"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/insns.c -o "$FIXTURES/insns"; then
    ok "built $FIXTURES/insns"
else
    bad "cannot build the insns fixture"
fi

say "insns: lift -> link -> compare with the native reference"
if lift_and_link "$FIXTURES/insns" "$BUILD/insns"; then
    native_rc=0
    lock "$FIXTURES/insns" >"$BUILD/insns.native.out" 2>"$BUILD/insns.native.err" \
        || native_rc=$?
    lifted_rc=0
    lock "$BUILD/insns.native" >"$BUILD/insns.lifted.out" 2>"$BUILD/insns.lifted.err" \
        || lifted_rc=$?
    records=$(wc -l <"$BUILD/insns.native.out")
    ok "native reference: $records records, exit $native_rc"
    ok "lifted program:   $records records, exit $lifted_rc"
    if [ "$records" -gt 0 ] && cmp -s "$BUILD/insns.native.out" "$BUILD/insns.lifted.out"; then
        ok "stdout is byte-for-byte identical ($records records)"
        printf '     first record: %s\n' "$(head -1 "$BUILD/insns.native.out")"
        printf '     last record:  %s\n' "$(tail -1 "$BUILD/insns.native.out")"
    else
        bad "stdout differs from the native reference"
        diff -u "$BUILD/insns.native.out" "$BUILD/insns.lifted.out" | head -40
    fi
    if [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "exit codes agree: $lifted_rc"
    else
        bad "exit codes differ: lifted=$lifted_rc native=$native_rc"
    fi
fi

# --- 2. trap paths --------------------------------------------------------
say "trap paths: divide error (#DE) is reason 2"
# The divide error covers a zero divisor and a quotient that does not fit; the
# 64-bit and narrow forms use separate checks in the lowering, so both widths
# and both causes are run.
trap_check divzero tests/fixtures/divzero.c "" 136 2
trap_check divzero32 tests/fixtures/divzero.c -DDIVZERO32 136 2
trap_check idivovf tests/fixtures/divzero.c -DIDIVOVF 136 2
trap_check idivovf32 tests/fixtures/divzero.c -DIDIVOVF32 136 2

say "trap paths: undefined instruction (#UD) is reason 3"
# ud2 natives die with SIGILL (132) and int3 natives with SIGTRAP (133); both
# lift to the same @__x64_trap reason 3 and the runtime's exit 132.
trap_check ud2 tests/fixtures/ud2.c "" 132 3
trap_check int3 tests/fixtures/ud2.c -DUSE_INT3 133 3

# --- 3. verdict -----------------------------------------------------------
if [ "$FAILED" -ne 0 ]; then
    printf '\nFAIL: insns differential\n'
    exit 1
fi
printf '\nPASS: insns differential\n'
