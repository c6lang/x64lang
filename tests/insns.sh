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
# NODE=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

GCC=${GCC:-gcc}
CLANG=${CLANG:-clang}
OPT=${OPT:-opt}
NODE=${NODE:-node}
READELF=${READELF:-readelf}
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
# The relocation-row leg reads the fixture's own tables with readelf, because
# its assertion is that x64lang's count agrees with the *file*, not with a
# number this script also happens to know. readelf ships with the binutils that
# gcc already needs, so this adds no new dependency class, but it is a hard
# preflight failure rather than a skipped leg for the same reason as the others.
command -v "$READELF" >/dev/null || { echo "missing $READELF: the relocation-row leg counts with it"; exit 1; }
# The direct legs below run the emitted wasm under the shipped Node hosts
# (tests/direct_host.mjs and tests/run_host.mjs), so node is part of the
# harness here exactly like gcc and opt. Only the two VEX fixtures need it;
# a missing node is still a hard preflight failure rather than a skipped leg,
# because a silently skipped direct comparison is not a verification.
command -v "$NODE" >/dev/null || { echo "missing node: the direct legs need the wasm host"; exit 1; }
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
# The module is linked exactly as x64lang wrote it: @_start carries the
# stackrealign attribute, so the kernel entering the entry point without a
# call does not violate the SysV stack alignment clang assumes.
lift_and_link() {
    local elf=$1
    local tag=$2
    if ! lock "$X64LANG" --backend=ir "$elf" -o "$tag.ll" >"$tag.lift.log" 2>&1; then
        bad "x64lang failed on $elf: $(tail -2 "$tag.lift.log")"
        return 1
    fi
    if ! lock "$OPT" -passes=verify "$tag.ll" -o /dev/null 2>"$tag.verify.log"; then
        bad "the LLVM verifier rejected $tag.ll: $(tail -2 "$tag.verify.log")"
        return 1
    fi
    ok "the LLVM verifier accepts $tag.ll"
    if ! lock ./scripts/build-wasm.sh --native "$tag.ll" "$tag.native" \
            >"$tag.link.log" 2>&1; then
        bad "cannot link $tag: $(tail -3 "$tag.link.log")"
        return 1
    fi
    ok "linked $tag.native"
    return 0
}

# trap_check <tag> <fixture> <cpp flag> <native status> <trap reason> [min addr]
# Builds the fixture twice (native and lifted), checks the native signal
# mapping, then requires the lifted run to exit 132 through @__x64_trap with
# the expected reason and a guest address. The optional sixth argument is the
# floor the reported address has to clear; it defaults to the image's first
# mapped page, so a report whose address was lost to a truncation bug cannot
# pass. An indirect jump whose target is the null pointer reports exactly that
# target, so its leg states the floor it means.
trap_check() {
    local tag=$1
    local src=$2
    local cpp=$3
    local want_native=$4
    local reason=$5
    local min_addr=${6:-4194304}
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
    if [ -n "$addr_hex" ] && [ "$((16#$addr_hex))" -ge "$min_addr" ]; then
        ok "$tag: the trap report names the guest address 0x$addr_hex"
    else
        bad "$tag: the trap report does not name a plausible guest address"
    fi
    return 0
}

# model_trap_check <tag> <fixture> <cpp flag> <trap reason>
# For the group-7 extensions the fixed CPUID model does not advertise: a host
# CPU may implement xgetbv/xend/xtest, so the native status is recorded but not
# asserted. The lifted run must still exit 132 through @__x64_trap with the
# expected reason and a guest address, because for the modelled CPU the
# encoding is #UD.
model_trap_check() {
    local tag=$1
    local src=$2
    local cpp=$3
    local reason=$4
    local native_rc=0
    local lifted_rc=0
    local line err addr_hex
    rm -f "$FIXTURES/$tag"
    lock "$GCC" $FIXTURE_FLAGS $cpp "$src" -o "$FIXTURES/$tag" \
        >"$BUILD/$tag.gcc.log" 2>&1
    if [ ! -x "$FIXTURES/$tag" ]; then
        bad "$tag: cannot build $src $(tail -2 "$BUILD/$tag.gcc.log")"
        return 1
    fi
    ( lock "$FIXTURES/$tag" >/dev/null 2>/dev/null ) 2>/dev/null || native_rc=$?
    ok "$tag: native run exits $native_rc (the host CPU may implement the extension)"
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

# differential <tag> <heading> <fixture.c>: build one fixture, lift it, link it
# and require the lifted program to reproduce the native bytes and status. The
# pipeline lives in one place so a new fixture cannot quietly skip the
# verifier, the byte comparison or the exit-code comparison.
differential() {
    local tag=$1
    local heading=$2
    local src=$3
    local native_rc=0
    local lifted_rc=0
    local records=0
    say "building the $heading differential fixture"
    rm -f "$FIXTURES/$tag"
    if ! lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag"; then
        bad "cannot build the $heading fixture"
        return
    fi
    ok "built $FIXTURES/$tag"
    say "$tag: lift -> link -> compare with the native reference"
    if ! lift_and_link "$FIXTURES/$tag" "$BUILD/$tag"; then
        return
    fi
    lock "$FIXTURES/$tag" >"$BUILD/$tag.native.out" 2>"$BUILD/$tag.native.err" \
        || native_rc=$?
    lock "$BUILD/$tag.native" >"$BUILD/$tag.lifted.out" 2>"$BUILD/$tag.lifted.err" \
        || lifted_rc=$?
    records=$(wc -l <"$BUILD/$tag.native.out")
    ok "native reference: $records records, exit $native_rc"
    ok "lifted program:   $records records, exit $lifted_rc"
    if [ "$records" -gt 0 ] && cmp -s "$BUILD/$tag.native.out" "$BUILD/$tag.lifted.out"; then
        ok "stdout is byte-for-byte identical ($records records)"
        printf '     first record: %s\n' "$(head -1 "$BUILD/$tag.native.out")"
        printf '     last record:  %s\n' "$(tail -1 "$BUILD/$tag.native.out")"
    else
        bad "stdout differs from the native reference"
        diff -u "$BUILD/$tag.native.out" "$BUILD/$tag.lifted.out" | head -40
    fi
    if [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "exit codes agree: $lifted_rc"
    else
        bad "exit codes differ: lifted=$lifted_rc native=$native_rc"
    fi
}

# direct_module <tag> <want status>: emit $FIXTURES/<tag> with --backend=direct,
# require that every instruction lowered (unsupported_insns=0), validate the
# artifact with the engine and run it under the shipped direct host. The run's
# stdout goes to $BUILD/<tag>.direct.out and the host enforces <want status>.
# Returns non-zero on the first failure, so a caller never compares a stale or
# partial artifact.
direct_module() {
    local tag=$1
    local want=$2
    local emit="$BUILD/$tag.direct.emit.err"
    if ! lock "$X64LANG" --backend=direct "$FIXTURES/$tag" \
            -o "$BUILD/$tag.direct.wasm" --stats \
            >"$BUILD/$tag.direct.emit.out" 2>"$emit"; then
        bad "$tag: the direct backend failed: $(tail -1 "$emit")"
        return 1
    fi
    if grep -q 'unsupported_insns=0$' "$emit"; then
        ok "$tag: $(grep -E '^x64lang: stats backend=direct ' "$emit" | tail -1)"
    else
        bad "$tag: the direct module refused an instruction the fixture must lower"
        grep 'unsupported by the direct backend' "$emit" | head -3 | sed 's/^/     /'
        return 1
    fi
    if ! lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
            "$BUILD/$tag.direct.wasm"; then
        bad "$tag: the direct module does not pass WebAssembly.validate"
        return 1
    fi
    ok "$tag: the direct module passes WebAssembly.validate"
    if ! lock "$NODE" tests/direct_host.mjs "$BUILD/$tag.direct.wasm" \
            --expect-exit "$want" --save-out "$BUILD/$tag.direct.out" \
            --save-err "$BUILD/$tag.direct.err" \
            >"$BUILD/$tag.direct.host.log" 2>&1; then
        bad "$tag: the direct module exited wrong: $(tail -1 "$BUILD/$tag.direct.host.log")"
        return 1
    fi
    ok "$tag: the direct module exits $want"
    return 0
}

# three_way <tag> <heading> <fixture.c>: one fixture, three columns -- the
# native ELF, the IR chain and the direct backend -- compared byte for byte on
# stdout and on the exit status. The IR chain is compared twice: its host-native
# link (the artifact `differential` checks) and its wasm module run under the
# same Node host as the direct module, so a difference cannot hide in the way
# the two artifacts are executed.
three_way() {
    local tag=$1
    local heading=$2
    local src=$3
    local native_rc=0
    local ir_rc=0
    local records=0
    local column out
    say "building the $heading three-way fixture"
    rm -f "$FIXTURES/$tag"
    if ! lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag"; then
        bad "cannot build the $heading fixture"
        return
    fi
    ok "built $FIXTURES/$tag"
    lock "$FIXTURES/$tag" >"$BUILD/$tag.native.out" 2>"$BUILD/$tag.native.err" \
        || native_rc=$?
    records=$(wc -l <"$BUILD/$tag.native.out")
    ok "native reference: $records records, exit $native_rc"
    if [ "$records" -eq 0 ]; then
        bad "$tag: the native reference printed nothing"
        return
    fi
    if ! lift_and_link "$FIXTURES/$tag" "$BUILD/$tag"; then
        return
    fi
    lock "$BUILD/$tag.native" >"$BUILD/$tag.ir.out" 2>"$BUILD/$tag.ir.err" \
        || ir_rc=$?
    if [ "$ir_rc" -eq "$native_rc" ]; then
        ok "the IR chain's host link exits $ir_rc"
    else
        bad "$tag: the IR chain's host link exits $ir_rc, native $native_rc"
    fi
    if lock ./scripts/build-wasm.sh "$BUILD/$tag.ll" "$BUILD/$tag.ir.wasm" \
            >"$BUILD/$tag.irwasm.link.log" 2>&1; then
        ok "linked the IR chain's wasm module"
    else
        bad "$tag: build-wasm.sh could not link the IR chain's module"
        tail -3 "$BUILD/$tag.irwasm.link.log" | sed 's/^/     /'
        return
    fi
    if lock "$NODE" tests/run_host.mjs "$BUILD/$tag.ir.wasm" \
            --expect-exit "$native_rc" --save-out "$BUILD/$tag.irwasm.out" \
            --save-err "$BUILD/$tag.irwasm.err" \
            >"$BUILD/$tag.irwasm.host.log" 2>&1; then
        ok "the IR chain's wasm module exits $native_rc"
    else
        bad "$tag: the IR chain's wasm module exited wrong"
        tail -2 "$BUILD/$tag.irwasm.host.log" | sed 's/^/     /'
    fi
    direct_module "$tag" "$native_rc" || return
    for column in ir irwasm direct; do
        case $column in
            ir)     out="$BUILD/$tag.ir.out" ;;
            irwasm) out="$BUILD/$tag.irwasm.out" ;;
            direct) out="$BUILD/$tag.direct.out" ;;
        esac
        if [ -f "$out" ] && cmp -s "$BUILD/$tag.native.out" "$out"; then
            ok "$tag: $column stdout is byte-for-byte identical to the native reference"
        else
            bad "$tag: $column stdout differs from the native reference"
            [ -f "$out" ] && diff -u "$BUILD/$tag.native.out" "$out" | head -20
        fi
    done
    printf '     first record: %s\n' "$(head -1 "$BUILD/$tag.native.out")"
    printf '     last record:  %s\n' "$(tail -1 "$BUILD/$tag.native.out")"
}

# native_direct <tag> <heading> <fixture.c>: native ELF versus the direct
# backend only. tests/fixtures/vexalign.c is that shape on purpose: it records
# that VEX alignment comes from the *encoding*, and the IR chain cannot carry
# those records today (src/x64/lower/vex.c6 routes a VEX packed form into the
# legacy SSE lowering, which raises reason 6 where hardware runs), so an IR
# column would pin the defect rather than the fix. The direct module has to
# agree with the native run byte for byte.
native_direct() {
    local tag=$1
    local heading=$2
    local src=$3
    local native_rc=0
    say "building the $heading native/direct fixture"
    rm -f "$FIXTURES/$tag"
    if ! lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag"; then
        bad "cannot build the $heading fixture"
        return
    fi
    ok "built $FIXTURES/$tag"
    lock "$FIXTURES/$tag" >"$BUILD/$tag.native.out" 2>"$BUILD/$tag.native.err" \
        || native_rc=$?
    ok "native reference: $(wc -l <"$BUILD/$tag.native.out") records, exit $native_rc"
    if [ ! -s "$BUILD/$tag.native.out" ]; then
        bad "$tag: the native reference printed nothing"
        return
    fi
    direct_module "$tag" "$native_rc" || return
    if cmp -s "$BUILD/$tag.native.out" "$BUILD/$tag.direct.out"; then
        ok "$tag: the direct module's stdout is byte-for-byte identical to the native reference"
        printf '     first record: %s\n' "$(head -1 "$BUILD/$tag.native.out")"
        printf '     last record:  %s\n' "$(tail -1 "$BUILD/$tag.native.out")"
    else
        bad "$tag: the direct module's stdout differs from the native reference"
        diff -u "$BUILD/$tag.native.out" "$BUILD/$tag.direct.out" | head -20
    fi
}

# lifted_only <tag> <heading> <fixture.c> <want status>
# For a fixture whose native and lifted *values* cannot agree (rdtsc is a
# monotonic nanosecond model on the lifted side and hardware TSC natively), the
# fixture asserts the model's own properties and reports through its exit code.
# This is the differential's counterpart: build, lift, link, then run only the
# lifted program and require the documented status.
lifted_only() {
    local tag=$1
    local heading=$2
    local src=$3
    local want=$4
    local lifted_rc=0
    say "building the $heading property fixture"
    rm -f "$FIXTURES/$tag"
    if ! lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag"; then
        bad "cannot build the $heading fixture"
        return
    fi
    ok "built $FIXTURES/$tag"
    say "$tag: lift -> link -> run the model's property check"
    if ! lift_and_link "$FIXTURES/$tag" "$BUILD/$tag"; then
        return
    fi
    lock "$BUILD/$tag.native" >"$BUILD/$tag.out" 2>"$BUILD/$tag.err" \
        || lifted_rc=$?
    if [ "$lifted_rc" -eq "$want" ]; then
        ok "$tag: lifted run exits $lifted_rc (the model's properties hold)"
    else
        bad "$tag: lifted run exits $lifted_rc, want $want"
        tail -20 "$BUILD/$tag.out" | sed 's/^/     /'
        tail -3 "$BUILD/$tag.err" | sed 's/^/     /'
    fi
    sed 's/^/     /' "$BUILD/$tag.out" | tail -8
}

# skip_undecodable <tag> <fixture.c> <bad function> <opcode bytes> <want status>
# The --skip-undecodable contract, which is a *policy* test and not a value
# differential: the fixture has one function whose body does not decode (rdrand,
# 0f c7 /6 -- no skip class covers it) reached by a direct call that never
# happens at run time. Three things are required:
#   1. without the flag the lift still aborts, with the decoder's own named
#      refusal on stderr -- the default path is untouched, and a program with a
#      hole in it is still a hard error;
#   2. with the flag the lift succeeds, names the skipped function, its address
#      and its raw bytes, and says the artifact is incomplete;
#   3. the artifact that comes out still runs the rest of the program: stdout
#      and exit status equal to the native ELF. A skip that broke the program it
#      was supposed to leave alone would fail here.
skip_undecodable() {
    local tag=$1
    local src=$2
    local fn=$3
    local opbytes=$4
    local want=$5
    local native_rc=0
    local lifted_rc=0
    say "building the $tag policy fixture"
    rm -f "$FIXTURES/$tag"
    if ! lock "$GCC" $FIXTURE_FLAGS "$src" -o "$FIXTURES/$tag"; then
        bad "cannot build the $tag fixture"
        return
    fi
    lock "$FIXTURES/$tag" >"$BUILD/$tag.native.out" 2>&1 || native_rc=$?
    ok "built $FIXTURES/$tag (native exit $native_rc)"
    say "$tag: the default lift must still refuse the undecodable seed"
    if lock "$X64LANG" --backend=ir "$FIXTURES/$tag" -o "$BUILD/$tag.refused.ll"             >"$BUILD/$tag.refused.log" 2>&1; then
        bad "$tag: the default lift accepted an undecodable seed"
    else
        ok "$tag: the default lift refuses it (exit non-zero)"
    fi
    if grep -q "rdrand (0f c7 /6) is not in this subset" "$BUILD/$tag.refused.log"; then
        ok "$tag: the refusal is the decoder's own, by name"
    else
        bad "$tag: the refusal does not name the encoding"
        tail -3 "$BUILD/$tag.refused.log" | sed 's/^/     /'
    fi
    say "$tag: --skip-undecodable records the seed and reports the artifact as incomplete"
    if ! lock "$X64LANG" --backend=ir "$FIXTURES/$tag" -o "$BUILD/$tag.ll"             --skip-undecodable >"$BUILD/$tag.lift.log" 2>&1; then
        bad "$tag: --skip-undecodable could not lift the program"
        tail -5 "$BUILD/$tag.lift.log" | sed 's/^/     /'
        return
    fi
    ok "$tag: lifted with the flag"
    if grep -q "skipped $fn at 0x" "$BUILD/$tag.lift.log"; then
        ok "$tag: the skip row names $fn and its address"
    else
        bad "$tag: no skip row for $fn"
    fi
    if grep -q "\[$opbytes\]" "$BUILD/$tag.lift.log"; then
        ok "$tag: the row carries the raw opcode bytes [$opbytes]"
    else
        bad "$tag: the row does not carry the opcode bytes"
        grep "skipped" "$BUILD/$tag.lift.log" | sed 's/^/     /'
    fi
    if grep -q "^x64lang: incomplete: --skip-undecodable left [0-9]* seeded function"             "$BUILD/$tag.lift.log"; then
        ok "$tag: the artifact is marked incomplete on stderr"
    else
        bad "$tag: the artifact was not marked incomplete"
    fi
    say "$tag: the incomplete artifact still runs the rest of the program"
    # lift_and_link cannot be used here: it lifts without the flag, which is the
    # leg above (the default must refuse). Same three steps, with the flag.
    if ! lock "$X64LANG" --backend=ir "$FIXTURES/$tag" -o "$BUILD/$tag.run.ll" \
            --skip-undecodable >"$BUILD/$tag.run.lift.log" 2>&1; then
        bad "$tag: cannot lift the run artifact"
        tail -3 "$BUILD/$tag.run.lift.log" | sed 's/^/     /'
        return
    fi
    if ! lock "$OPT" -passes=verify "$BUILD/$tag.run.ll" -o /dev/null \
            2>"$BUILD/$tag.run.verify.log"; then
        bad "$tag: the LLVM verifier rejected the incomplete artifact"
        tail -2 "$BUILD/$tag.run.verify.log" | sed 's/^/     /'
        return
    fi
    ok "$tag: the LLVM verifier accepts the incomplete artifact"
    if ! lock ./scripts/build-wasm.sh --native "$BUILD/$tag.run.ll" \
            "$BUILD/$tag.run.native" >"$BUILD/$tag.run.link.log" 2>&1; then
        bad "$tag: cannot link the incomplete artifact"
        tail -3 "$BUILD/$tag.run.link.log" | sed 's/^/     /'
        return
    fi
    ok "$tag: linked the incomplete artifact"
    lock "$BUILD/$tag.run.native" >"$BUILD/$tag.lifted.out" 2>&1 || lifted_rc=$?
    if cmp -s "$BUILD/$tag.native.out" "$BUILD/$tag.lifted.out" \
            && [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "$tag: stdout and exit $lifted_rc match the native reference"
    else
        bad "$tag: the lifted run differs from native (exit $lifted_rc vs $native_rc)"
        diff -u "$BUILD/$tag.native.out" "$BUILD/$tag.lifted.out" | head -20
    fi
    if [ "$want" -eq "$native_rc" ]; then
        ok "$tag: the native program exits $want as the fixture documents"
    else
        bad "$tag: native exit $native_rc, the fixture documents $want"
    fi
}

# --- 1. the instruction differential --------------------------------------
differential insns "M1" tests/fixtures/insns.c

# --- 1b. the SSE/SSE2 differential ----------------------------------------
differential sse "M6 SSE" tests/fixtures/sse.c

# --- 1b0. the SSE2 float -> int differential ------------------------------
# 0f 2c (cvttsd2si/cvttss2si, truncate) and 0f 2d (cvtsd2si/cvtss2si, round
# per MXCSR.RC) at 32 and 64 bits, from an XMM register and from memory. The
# RC records save/load/restore MXCSR with stmxcsr/ldmxcsr, so a lifter that
# hard-wired round-to-nearest would disagree on the down/up/truncate rows, and
# a lifter that range-checked before rounding would disagree on 2^31-0.4 under
# round-up.
differential cvtround "SSE2 cvt-to-int" tests/fixtures/cvtround.c

# --- 1b0a. the packed interleave / psubd / bitwise / compare differential ---
# 66 0f 14 and 66 0f 15 (unpcklpd/unpckhpd, one lane from each side), 66 0f fa
# (psubd, four 32-bit lanes with no borrow between them), the packed bitwise
# forms -- 0f 54/55/56 and 66 0f 54/55/56, including andnps/andnpd whose
# ~dst & src operand order is visible in the bytes -- and the whole 0f c2 ib
# compare family (cmpps/cmppd/cmpss/cmpsd) with all eight imm8 predicates,
# each against an ordered and a quiet-NaN data set so the unordered predicates
# are distinguishable from the ordered ones. Register and m128/m64/m32 forms.
differential ssepack "SSE unpck/psubd/bitwise/cmp" tests/fixtures/ssepack.c

# --- 1b0aa. the 0f 70 shuffle family and the 0x66 128-bit moves ------------
# 66/f2/f3 0f 70 ib are three different instructions that share one opcode byte
# and differ only in which half of the destination the immediate shuffles:
# pshufd (four 32-bit lanes), pshuflw (words 0..3) and pshufhw (words 4..7),
# each with the untouched half coming from the *source* -- the fixture poisons
# the destination register so a destination-preserving lowering cannot pass.
# Every imm8 group is covered, including one that selects all four lane
# positions (0x4e), the reversed one (0x1b) and the degenerate 0x00/0xff, in the
# register and the m128 form.
differential pshufhw "SSE 0f 70 pshufd/pshuflw/pshufhw" tests/fixtures/pshufhw.c
# 66 0f 10 / 66 0f 11 = movupd, the 0x66 spelling of the unaligned 128-bit move
# (7,008 occurrences in the chromium .text, refused until now): load and store,
# register and memory, and the memory cases deliberately at offset 8 so the
# unaligned rule is the thing under test -- a 4-byte or 8-byte scalar access, or
# an aligned helper, breaks the printed canaries.
differential movupd "SSE2 66 0f 10/11 movupd" tests/fixtures/movupd.c

# --- the SSE2 pack family and the word/dword lane arithmetic ----------------
# 66 0f 63 / 67 / 6b are packsswb / packuswb / packssdw: two sources, one
# destination of half-width lanes, and the clamp is *saturation* -- the word
# 0x0100 (256) becomes the byte 255 and 0x7ffe becomes 127, where a plain trunc
# would print 0x00 and 0xfe. The unsigned form clamps a *signed* source, so -1
# gives 0 and not 255. The destination operand's lanes land in the low half and
# the source's in the high half; the two operand sets are deliberately
# asymmetric, so a swapped pair changes the bytes. 66 0f fd / f9 / fa (paddw,
# psubw, psubd) are the opposite rule on the same lane shape: they wrap, so
# 0x7fff + 1 is 0x8000 and 0x007f - 0x8001 is 0x807e. Every case runs once in the
# register form and once through (%rdi) with %xmm1 poisoned first, so a memory
# form that read a register instead of 16 bytes cannot pass.
differential sse2pack "SSE2 66 0f 63/67/6b packs + fd/f9/fa word and dword lanes" tests/fixtures/sse2pack.c

# --- the VEX encodings wired onto the 128-bit lowerings above --------------
# The three-operand VEX spellings of operations whose 128-bit lowering already
# existed: vpaddw/vpsubw (0f fd/f9), the packed FP arithmetic (0f 58/59/5c/5d/
# 5e/5f in both pp = 00 single and pp = 01 double), the eight interleaves (0f
# 60..6d) and the three packs (0f 63/67/6b). %ymm0 is poisoned, so the records
# prove VEX.vvvv -- not the destination -- is the operand that plays the legacy
# destination's role; each record prints 32 bytes, so the VEX.128 upper-half
# zeroing is checked every time; the 256-bit records show the 128-bit operation
# applied per lane pair. The memory records read through an address that is
# 8 mod 16, which the legacy forms fault on and AVX does not -- and the four
# whose lowering carries the legacy alignment check (vpaddw, vpsubw, vaddps,
# the packs) are *refused* at that address instead of trapping a program
# hardware runs, which is why there is no vpaddw_m128 record here. Every
# expectation in the fixture is checked against the native run first; the
# native binary prints "selfcheck errors: 00".
differential vexwire "VEX paddw/psubw, FP arithmetic, unpck/pack (128 and 256)" tests/fixtures/vexwire.c

# --- the VEX.128 spellings through the DIRECT backend ----------------------
# Chrome's probe chain runs `--backend=direct`, so the VEX wiring the IR chain
# already had is worth nothing to it until the wasm backend lowers the same
# encodings. This fixture is the direct backend's leg of the same family, kept
# at 128 bits because the direct vector file is sixteen v128 locals: a VEX.256
# or EVEX form has no state to be lowered into and wl_sse refuses it by name
# (the refusal leg below pins that). Each record poisons %xmm0 with 0x5a and
# prints 32 bytes -- the 16 the instruction writes and the 16 behind them, which
# must stay 0xee -- so a wrong operand order (0x5a lanes), a 32-byte spill, or
# a misread memory half all show up in the byte compare.
#
# vpsubd is the crossing that matters for alignment: its legacy row carries the
# 16-byte #GP rule, but AVX dropped that requirement for every form that is not
# the explicit aligned move, so the same bytes at an 8-mod-16 address must run.
# The direct side keys the check on the *encoding* (wl_sse_needs_align), and the
# vexalign fixture below is the record that would fault if it keyed it on the
# operation.
three_way vexdirect "VEX.128 through native, IR and direct (alignment by encoding)" tests/fixtures/vexdirect.c

# tests/fixtures/vexalign.c is native-versus-direct on purpose, and its header
# says why: the five packed forms whose *legacy* row sets the 16-byte rule
# (vpsubd/vpminud/vpminsw/vpmaxub/vpminub) run at both an aligned address and
# one 8 mod 16 under VEX, because AVX removed the requirement. The IR chain
# still inherits the legacy flag and raises reason 6 at the misaligned address,
# so an IR column here would assert the old defect; the direct backend must
# print the hardware bytes.
native_direct vexalign "VEX alignment is keyed on the encoding, not the operation" tests/fixtures/vexalign.c

# --- the direct backend refuses VEX.256/EVEX by name ------------------------
# The other half of the 128-bit-only answer. A VEX.256 or EVEX form must be a
# *lift-time* refusal through the named diagnostic -- address, raw bytes, and
# the mnemonic -- never a silent lowering of the low half, which would leave a
# guest reading a register half the module never wrote. tests/fixtures/vexwire.c
# contains exactly such a record (c5 fe 6f 0f, vmovdqu %ymm1,(%rdi)); the direct
# backend has to reject it and must not leave a module behind.
if [ -x "$FIXTURES/vexwire" ]; then
    say "direct backend: VEX.256/EVEX are refused by name, never truncated"
    rm -f "$BUILD/vexwire.direct.wasm"
    if lock "$X64LANG" --backend=direct "$FIXTURES/vexwire" \
            -o "$BUILD/vexwire.direct.wasm" --stats \
            >"$BUILD/vexwire.direct.emit.out" 2>"$BUILD/vexwire.direct.emit.err"; then
        bad "the direct backend lowered a VEX.256 form instead of refusing it"
    else
        d2v_refusal=$(grep -m1 'unsupported by the direct backend' \
            "$BUILD/vexwire.direct.emit.err")
        if printf '%s\n' "$d2v_refusal" | grep -q '\[c5 fe 6f 0f\] vex unsupported by the direct backend'; then
            ok "the VEX.256 record is refused by name: $d2v_refusal"
        else
            bad "the VEX.256 refusal is missing or unnamed: ${d2v_refusal:-<none>}"
        fi
        if [ -e "$BUILD/vexwire.direct.wasm" ]; then
            bad "a refused VEX.256 lift still wrote $BUILD/vexwire.direct.wasm"
        else
            ok "a refused lift writes no artifact"
        fi
    fi
else
    bad "the vexwire fixture was not built, so the VEX.256 refusal leg cannot run"
fi


# --- 0f 13 movlps m64, xmm: the low-half store ------------------------------
# The mirror of 0f 17 (movhps m64, xmm), which was already modelled, and the
# encoding Chromium stops on (`0f 13 43 40` = movlps %xmm0,0x40(%rbx)). The
# destination buffer is pre-filled with 0xee before every record, so the bytes
# the store must write and the bytes it must leave alone are both visible: the
# low qword of the source goes out (11..18) and the eight bytes after it stay
# 0xee. A lowering that reused the 0f 17 case prints 21..28 instead, and a
# 16-byte store cannot pass either. The records also cover the disp8 form with
# the exact Chrome bytes, disp32, base %rsi, base %r8 under REX.B, an *unaligned*
# m64 at +3 (movlps is not an aligned move and must not fault), and a source of
# %xmm1 via ModRM.reg -- with every base register holding the same buffer
# address, so a decoder that read the rm field as an XMM number cannot pass.
differential movlps "SSE 0f 13 movlps m64, xmm (low-half store)" tests/fixtures/movlps.c

# --- the SSE2 saturating add/subtract family --------------------------------
# 66 0f d8/d9/dc/dd (psubusb, psubusw, paddusb, paddusw) clamp as *unsigned* and
# 66 0f e8/e9/ec/ed (psubsb, psubsw, paddsb, paddsw) as *signed*. This is the
# largest remaining Chrome-chain gap that is pure data (psubusw alone is 17k
# instructions in the chromium .text), and the whole content of the eight
# encodings is the bound: the same operands through paddw/psubw wrap instead.
# Each of the eight runs four times -- X/Y and the saturating pair P/Q, with the
# operands in both orders -- plus one memory form through (%rdi) with %xmm1
# poisoned, so neither a wrapping lowering, a one-sided clamp, a swapped
# operand, nor a memory form that read a register can pass.
differential ssetsat "SSE2 66 0f d8/d9/dc/dd + e8/e9/ec/ed saturating add/sub" tests/fixtures/ssetsat.c
differential sse2mul "SSE2/SSSE3/SSE4.1 66 0f d5/e4/e5/f5/f6 + 0f 38 04/0b/40 packed integer multiply" tests/fixtures/sse2mul.c

# --- the seed-stage skip policy -------------------------------------------
# rdrand (0f c7 /6) is refused by name and is *not* one of the CPU-feature
# classes --lift-all may leave out, so this is the encoding shape that used to
# abort a whole-image lift during seed discovery. --skip-undecodable turns it
# into a recorded, printed hole; the default must keep refusing.
skip_undecodable holey tests/fixtures/holey.c bad "48 0f c7 f0" 0

# --- 1b0b. the packed floating-point arithmetic differential --------------
# add/sub/mul/div in all four widths (0f 58/59/5c/5e and 66 0f ...), the
# square roots (0f 51 in all four widths, lowered with llvm.sqrt because the
# IEEE square root is defined as correctly rounded), min/max (0f 5d/0f 5f,
# where a false comparison returns the second operand and so decides the NaN
# and the equal +0/-0 rows), and shufps (0f c6 ib) with four different masks.
# The packed forms take the legacy aligned m128 operand, which is why the
# fixture's buffers are 16-byte aligned.
differential ssefp2 "SSE packed FP arithmetic/sqrt/min-max/shufps" tests/fixtures/ssefp2.c

# --- 1b0c. the packed double <-> integer conversion differential ----------
# 66 0f e6 (cvttpd2dq, truncate) and f2 0f e6 (cvtpd2dq, round per MXCSR.RC),
# both writing two 32-bit lanes and zeroing the upper 64 bits, plus f3 0f e6
# (cvtdq2pd) from an m64 source. NaN, infinity and out-of-range values take the
# 0x80000000 indefinite lane, and 2^31-0.4 vs 2^31-0.6 separate "round first,
# then range check" from the other order.
differential ssecvt2 "SSE2 packed double/integer convert" tests/fixtures/ssecvt2.c

# --- 1b0d. the x87 constant and conditional-move differential -------------
# d9 e8..ee push the seven architectural constants (fld1, fldl2t, fldl2e,
# fldpi, fldlg2, fldln2, fldz) and each record stores the 80-bit payload back
# with fstpt, so the exact encoding is the expected value -- no host long
# double is involved. The da/db c0..df conditional moves are exercised with
# every condition under three flag states (CF/ZF/PF from an integer compare),
# which pins both the predicate and the inverted db spelling.
differential x87const "x87 constants and fcmov" tests/fixtures/x87const.c

# --- 1b0e. the x87 compare differential -----------------------------------
# db/df e8..f7 (fucomi/fucomip/fcomi/fcomip): the five EFLAGS they set, read
# with setcc, and the status word they must *not* touch. The unordered result
# is the interesting one -- CF, ZF and PF all set -- and fcomi differs from
# fucomi only in raising #IA for a quiet NaN. The fixture also pins fxam's C2
# surviving a following compare, fnstsw %ax writing only the low 16 bits of
# RAX, a Jcc and an fcmovcc consuming the flags. The direct backend read the
# condition codes out of the wrong status-word bits and forced the unordered
# result into every comparison, which turned musl's __floatscan into a NaN --
# busybox's `seq 1 4` printed five `nan`s instead of counting.
differential x87cmp "x87 compare and status word" tests/fixtures/x87cmp.c

# --- 1b1. the SSE bitwise xor differential --------------------------------
# 0f 57 / 66 0f 57 in both operand forms. The fixture prints all 16 result
# bytes, so the "low" and "high" data sets prove that both 64-bit halves are
# XORed (not just the low lane, and no "preserved" upper half), and the src
# record proves the encoded source register is left untouched.
differential xorpd "SSE xorps/xorpd" tests/fixtures/xorpd.c

# --- 1c. the accumulator-immediate differential ---------------------------
# 04/0c/14/1c/24/2c/34/3c/a8 and their wide forms: the whole immediate family
# at every width, with carry-in for adc/sbb and the REX.W imm32 sign-extension.
differential accimm "accumulator-immediate" tests/fixtures/accimm.c

# --- 1c1b. the group-1 r/m, imm differential ------------------------------
# 80/81/83 /2,/3: `adc/sbb r/m, imm` at every width, register and memory
# destinations, imm8 sign-extension (0x7f/0x80/0xff), the REX.W imm32
# sign-extension, and CF in *and* out at both polarities. The memory cases
# print the whole scratch slot, so a store of the wrong width differs from the
# native run instead of hiding in the flags.
differential adcimm "group-1 r/m, imm" tests/fixtures/adcimm.c

# --- 1c1c. the x87 differential -------------------------------------------
# Every x87 form this subset models, against the real FPU: the tag/status/
# control words, fldt/fstpt as an 80-bit identity (not a rounding), fxam's
# twelve classes, fucomi/fucomip's CF/ZF/PF and their IE/DE/SF, fldcw's
# masking rule, fnstenv/fldenv, fwait, and the fxsave/fxrstor image. The
# fixture prints the state a guest can actually observe, so the native run is
# the reference and a wrong model cannot be hidden in a table. It also prints
# nothing that the model documents as untracked (fxsave FIP/FDP/FOP and the
# XMM slots), and primes every payload slot it reads.
differential x87 "x87 floating point" tests/fixtures/x87.c

# --- 1c1e. the 0x67 address-size differential -----------------------------
# 0x67 shrinks the address size to 32 bits: the base and index registers are
# read as their low halves, the effective address truncates at 4 GiB, and the
# string family's implicit RSI/RDI/RCX become ESI/EDI/ECX (the read is the low
# half and the write zero-extends, so a copy that borrows past zero wraps at
# 4 GiB). Every case keeps a poison value above bit 31 of the base register, so
# an ignored prefix does not just compute a different number -- it addresses
# memory outside the image. The forms are `mov (%eax),%rax` (67 48 8b 00), its
# store, a disp8 through the 32-bit base, `rep movsb` (67 f3 a4) and `stosb`
# (67 aa) under the prefix, and 67 66 c7 00, which carries 0x66 as well.
differential addr67 "0x67 address size" tests/fixtures/addr67.c

# --- 1c1d. the MXCSR differential -----------------------------------------
# 0F AE /2 (ldmxcsr) and /3 (stmxcsr), the pair gcc emits around a call to
# protect the caller's SSE control word (the lift stopped on `stmxcsr
# 0x2c(%rsp)` in __unordtf2). The fixture prints the 32-bit word after every
# move -- the reset value a fresh process sees, each defined field round-tripped
# separately (sticky exception flags, DAZ, the six masks, both rounding-control
# bits, FZ), save-change-restore both in one block and around a real callee
# that changes the word -- and the mxcsr field of the fxsave/fxrstor image, so a
# constant model or a masked word cannot pass. Only legal words are used: a
# reserved bit makes hardware #GP and the model documents that gap instead of
# faking the exception (docs/semantics.md 2.12.1).
differential mxcsr "MXCSR control word" tests/fixtures/mxcsr.c

# --- 1c2. the group-1 r/m, r differential ---------------------------------
# 00/08/10/18/20/28/30/38 (8-bit) and 01/09/11/19/21/29/31/39 (16/32/64-bit):
# all eight families, both destination forms, and CF in/out for adc/sbb. The
# memory destination is the interesting one for `cmp` (never written) and for
# the write width of the 8/16/32-bit forms.
differential alu_rmr "group-1 r/m" tests/fixtures/alu_rmr.c

# --- 1c3. the bit-scan differential ---------------------------------------
# 0F BC/0F BD at 16/32/64 bits, register and memory sources, zero and nonzero
# sources. Only ZF is architectural; the zero-source destination is the
# implementation's documented choice, pinned here against the host CPU.
differential bitscan "bit scan" tests/fixtures/bitscan.c

# --- 1c3b. the count-scan differential ------------------------------------
# F3 0F BC/F3 0F BD (TZCNT/LZCNT) at 16/32/64 bits, register and memory
# sources, zero and nonzero sources, and both prefix orders (66 F3 / F3 66).
# CF and ZF are architectural, SF/OF are cleared by the architecture; PF is the
# implementation's documented choice (AF is not modelled and never printed), so
# the record prints all five and the native run is the reference. A host
# without BMI1 executes these bytes as bsf/bsr and the differential fails
# loudly instead of skipping.
differential tzcnt "count scan" tests/fixtures/tzcnt.c

# --- 1c4. the bit-test differential ---------------------------------------
# 0F A3/AB/B3/BB and 0F BA /4../7 at 16/32/64 bits, register and memory
# destinations, immediate and register bit offsets, the signed memory bit
# string, and the locked BTS/BTR/BTC forms.
differential bitops "bit test" tests/fixtures/bitops.c

# --- 1c5. the double-precision shift differential ------------------------
# 0F A4/A5/AC/AD (SHLD/SHRD) at 16/32/64 bits, immediate and CL counts,
# register and memory destinations. The counts include 0 (destination write
# but no flag write), 1 (all five flags defined), W-1/W, and the raw encodings
# that mask to 0/1; 17..31 on a 16-bit operand are architecturally undefined
# and deliberately absent. The memory cases print 32 buffer bytes, so a store
# of the wrong width or through the wrong address cannot hide.
differential dblshift "double-precision shift" tests/fixtures/dblshift.c

# --- 1c5a. the group-2 shift/rotate differential -------------------------
# D3/D1/C1 + imm8/1/CL at 8/16/32/64 bits for shl, shr, sar, rol and ror, over
# twelve boundary operands (0, 1, 0x80, 0x7f, all ones, the sign bit, ...) and
# sixteen masked counts (0, 1, W-1, W, W+1, 63, 64, 65, ...). The record prints
# the result *and* the five flags as setcc reads them, composed by the fixture
# itself, so a wrong CF (the last bit shifted out), a rotate that re-derives
# ZF/SF/PF from its result instead of leaving them alone, or an sar that reads
# CF from a zero-extended operand on a count past the operand width is a byte
# difference. OF is printed only for masked counts <= 1, because the
# architecture leaves it undefined for everything else.
differential shiftcov "shift and rotate flags" tests/fixtures/shiftcov.c

# --- 1c5b. the extension differential ------------------------------------
# 0F B6/B7/BE/BF and 63 /r, register and memory sources, at all four
# destination widths, from a register whose high half is *live* before the
# narrow write: a byte or word write merges, so movzx has to cut the source
# down before it widens and movsxd has to sign-extend the 32-bit source rather
# than zero-extend it. The high-byte sources cover the AH/CH/DH/BH byte, and the
# memory cases pin the load width.
differential widen "sign and zero extension" tests/fixtures/widen.c

# --- 1c5c. the indirect call differential --------------------------------
# FF /2 in all four operand shapes a static binary uses -- `call *tab(,%rax,8)`
# (a switch table), `call *8(%rbx)` (a function pointer in an object), a plain
# register, and a target recomputed from memory each iteration -- with every
# callee in the same lifted binary, so the lowering has to turn a runtime guest
# address into a lifted function. The record prints each callee's result and the
# caller's own value across the call, and one case recurses through a function
# pointer, which pins the guest call frame. A target that is not a lifted entry
# must trap with reason 4 rather than fall through, which the trap legs pin.
differential callind "indirect call" tests/fixtures/callind.c

# --- 1c5d. the indirect jump differential --------------------------------
# FF /4 in the four shapes that reach another function's *entry*: an absolute
# function-pointer table in .data (`jmp *tab(,%rdi,8)`), an address that is only
# ever taken (`lea t(%rip),%rax; jmp *%rax`), a slot written at run time (so its
# value is not in the image at all), and the same address through `call *%rax`.
# A tail transfer pushes no return address, so every record also pins the guest
# frame: the callee's `ret` must land in the original caller.
differential jmpind "indirect jump" tests/fixtures/jmpind.c

# --- 1c5e. the stored-rip label table ------------------------------------
# A `static const void *const tab[3]` of *label* addresses inside one function,
# read back at run time (`jmp *tab(,%rdi,8)`). Every target is a block of the
# current function that the image names only through a data word, so the lift
# has to record it as a re-entry point; the IR dispatcher reaches it through
# @x64_dispatch_addr, the direct backend through the pending-pc unwind path
# (tests/run.sh pins the same fixture there).
differential ljtab "stored-rip label table" tests/fixtures/ljtab.c
# A longjmp whose jmp_buf rip is null names no lifted entry: the trap has to
# report reason 4 at exactly 0x0 rather than resume anywhere.
trap_check ljmp_bad tests/fixtures/ljmp_bad.c "" 139 4 0

# --- 1c6. the sign-mask differential -------------------------------------
# 0F 50 / 66 0F 50 (MOVMSKPS/MOVMSKPD) with +0/-0, -1.0/+1.0, infinities,
# positive and negative NaNs, every lane selected, r32 and REX.W r64
# destinations (seeded with all ones, so zero extension is visible), and the
# REX.R/REX.B register extensions.
differential movmsk "sign mask" tests/fixtures/movmsk.c

# --- 1c7. the string-family and direction-flag differential --------------
# FC/FD (cld/std) and A4-AF: movs, stos, lods, scas and cmps at 1/2/4/8
# bytes, single-shot and with rep/repe/repne, an overlapping copy in both
# directions (the one case where DF is observable from the data), DF=1 then
# DF=0 in one run, a rep that counts zero, the 0x67 address/counter form, and
# every implicit-register side effect (RSI/RDI advanced, RCX decremented after
# the element, the byte accumulator merge for lods, the [rsi]-[rdi] operand
# order for cmps).
differential strcov "string family and DF" tests/fixtures/strcov.c

# --- 1c8. the xchg differential ------------------------------------------
# 86/87 /r with and without the lock prefix, register-to-register and
# memory-to-register at 8/16/32/64 bits. Both halves of every exchange are
# recorded, xchg must leave all five arithmetic flags alone, and the narrow
# register forms read operands whose upper halves are live.
differential xchg "xchg" tests/fixtures/xchg.c

# --- 1c9. a LOCK-prefix skip inside a symbol-less body --------------------
# chromium reaches this shape at libc.so.6+0x978cc: `74 01` (je +1) lands on
# the byte after the 0xf0 of `lock cmpxchg %rdi,(%rsi)`, so the same five bytes
# decode twice -- locked from 0x978ce, unlocked from 0x978cf, both converging on
# the byte after the locked form. tests/fixtures/lockskip.c is the sized-symbol
# half of the rule (tests/run.sh pins it: lf_entry_inside vets the mid-entry
# against st_value + st_size). This fixture is the half chromium hits: the
# containing body has no STT_FUNC symbol at all (a plain local NOTYPE label), so
# discovery synthesises the entry from the bytes and the *bound walk* has to
# accept the target (lf_prefix_skip_target). The two byte ranges then overlap --
# the locked instruction keeps its five bytes, the skipped entry decodes its
# four -- so nothing is truncated or merged, both successors survive (the jcc
# stays a two-target br i1), and only the fall-through keeps the atomic RMW.
# The byte-for-byte comparison against the native run is what pins the taken
# path to the unlocked form.
differential lockskip_synth "prefix-skipped entry in a symbol-less body" \
    tests/fixtures/lockskip_synth.c
lockskip_synth_sym=$(readelf -sW "$FIXTURES/lockskip_synth" \
    | awk '$4=="NOTYPE" && $8=="lockskip_synth_entry" {print $2; exit}')
lockskip_synth_mid=""
lockskip_synth_je=""
[ -n "$lockskip_synth_sym" ] \
    && lockskip_synth_mid=$(printf '%016x' "$((16#$lockskip_synth_sym + 5))")
[ -n "$lockskip_synth_sym" ] \
    && lockskip_synth_je=$(printf '%016x' "$((16#$lockskip_synth_sym + 2))")
if [ -n "$lockskip_synth_mid" ] \
        && grep -q "define internal void @x64_${lockskip_synth_mid}_sub_${lockskip_synth_mid}(ptr %st)" \
                "$BUILD/lockskip_synth.ll"; then
    ok "the byte after the LOCK prefix is lifted as its own entry 0x$lockskip_synth_mid"
else
    bad "the prefix-skipped entry was not seeded from 0x${lockskip_synth_mid:-?}"
fi
if [ -n "$lockskip_synth_mid" ] \
        && grep -q "ptr @x64_${lockskip_synth_mid}_sub_${lockskip_synth_mid}," \
                "$BUILD/lockskip_synth.ll"; then
    ok "the dispatcher includes the prefix-skipped entry 0x$lockskip_synth_mid"
else
    bad "the dispatcher does not include the prefix-skipped entry 0x${lockskip_synth_mid:-?}"
fi
if [ -n "$lockskip_synth_je" ] \
        && grep -qE "^  br i1 %t[0-9]+, label %x64x${lockskip_synth_je}, label %L[0-9]+$" \
                "$BUILD/lockskip_synth.ll"; then
    ok "the jcc over the LOCK prefix is still a two-target br i1"
else
    bad "the jcc over the LOCK prefix lost a successor or was rewritten"
fi
# Only the fall-through may keep the atomic RMW: the taken edge enters the
# unlocked form of the same bytes, so the prefix-skipped entry must be a plain
# load/compare/store and the module must hold exactly one `cmpxchg`.
lockskip_synth_atomic=0
[ -f "$BUILD/lockskip_synth.ll" ] \
    && lockskip_synth_atomic=$(grep -c 'cmpxchg ptr' "$BUILD/lockskip_synth.ll")
if [ "$lockskip_synth_atomic" -eq 1 ]; then
    ok "only the locked fall-through keeps the atomic RMW (1 cmpxchg)"
else
    bad "expected exactly one cmpxchg, found $lockskip_synth_atomic"
fi
if [ -n "$lockskip_synth_mid" ] && [ -f "$BUILD/lockskip_synth.ll" ] \
        && ! awk -v fn="@x64_${lockskip_synth_mid}_sub_${lockskip_synth_mid}(" '
                index($0, "define internal void " fn) == 1 { inb = 1; next }
                inb && /^}/ { exit }
                inb { print }
           ' "$BUILD/lockskip_synth.ll" | grep -q 'cmpxchg ptr'; then
    ok "the prefix-skipped entry decodes the unlocked form, not the locked one"
else
    bad "the prefix-skipped entry kept the LOCK prefix"
fi
# The same bytes with an unconditional `jmp` instead of the `je` stay the hard
# "not an instruction boundary" error: the rule covers a jcc's two proven
# successors only (lf_prefix_skip_target fires only when every branch that
# named the target is conditional), exactly like lf_entry_inside inside a sized
# symbol. tests/fixtures/lockskip_bad.c pins the other refusal (a target inside
# the displacement, which has no prefix run at all) in tests/run.sh.
say "lockskip_jmp_bad: a jmp into a prefix run is still refused"
rm -f "$FIXTURES/lockskip_jmp_bad"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/lockskip_jmp_bad.c \
        -o "$FIXTURES/lockskip_jmp_bad" >"$BUILD/lockskip_jmp_bad.gcc.log" 2>&1; then
    ok "built $FIXTURES/lockskip_jmp_bad"
    if lock "$X64LANG" --backend=ir "$FIXTURES/lockskip_jmp_bad" \
            -o "$BUILD/lockskip_jmp_bad.ll" \
            >"$BUILD/lockskip_jmp_bad.log" 2>&1; then
        bad "lockskip_jmp_bad: the lift accepted a jump into a prefix run"
    elif grep -q "direct branch target 0x[0-9a-f]* is not an instruction boundary" \
            "$BUILD/lockskip_jmp_bad.log"; then
        ok "lockskip_jmp_bad: the lift refuses it as a mid-instruction target"
    else
        bad "lockskip_jmp_bad: refused for the wrong reason: \
$(tail -1 "$BUILD/lockskip_jmp_bad.log")"
    fi
else
    bad "cannot build the lockskip_jmp_bad fixture"
fi

# --- 1d. the pop r/m differential ----------------------------------------
# 8F /0 in both destination forms and both slot widths. The memory form is the
# interesting one: hardware computes its effective address from the *incremented*
# RSP, so the fixture prints the whole scratch stack and RSP delta and the
# comparison below is what pins that order against the CPU.
differential poprm "pop r/m" tests/fixtures/poprm.c

# --- 1d0. the pushf/popf differential ------------------------------------
# 9C/9D: the RFLAGS image on and off the stack. Three things only a real CPU
# can decide, and all three are printed rather than asserted in prose:
#   * bit 1 of the pushed image is 1 and cannot be cleared (`popf` with bit 1
#     clear leaves it set), so a lifter that pushed the flag word raw differs;
#   * the flags an ALU operation leaves pending have to be materialised before
#     the push, which is why every lazy_ record takes the image inside the same
#     asm block as its operation;
#   * the round trip has to bring every modelled bit back -- DF included, which
#     is the bit the IR lowering's mask used to drop (0x8d5 -> 0xcc5). The
#     df_rt and rt_*_df records are that regression.
# The slot widths are pinned too: 66 9c pushes 2 bytes, 48 9c pushes 8, and
# 66 48 9c / 48 66 9c separate "REX.W wins" from "a REX before a legacy prefix
# is dead" (8 and 2, measured).
differential pushf "pushf/popf" tests/fixtures/pushf.c
# The unmodelled bits are a contract, not an accident: popf writes the six
# modelled flags and hardware's bit 1, and every other bit keeps the entry
# word's value -- silently, never a trap. Lifted-only because the image that
# proves it sets TF, and the CPU single-steps into SIGTRAP (exit 133).
lifted_only pushfmodel "pushf/popf unmodelled bits are a silent ignore" \
    tests/fixtures/pushf_model.c 0

# --- 1e. the condition-code differential ----------------------------------
# All 16 cc over one operand matrix, each read by all three consumers:
# setcc (16 encodings packed into two words), jcc (16 real branches) and
# cmovcc (16 selects). Equality, signed less/greater, INT64_MIN-1 and
# INT64_MAX-(-1) overflow edges, unsigned carry/borrow and PF parity are all
# in the matrix, so a wrong flag combination cannot hide in one cc.
differential jcc "condition codes" tests/fixtures/jcc.c

# --- 1f. the widening-coverage batch ---------------------------------------
# The families the direct backend gained after the first two coverage batches.
# alu_rmr/adcimm/accimm pin the `r/m, r` and accumulator-immediate spellings of
# group 1; alu_rev pins the other half of the direction bit (`r, r/m` with a
# memory source), which no gcc -O1 output produces on its own.
differential alu_rev "group-1 r, r/m" tests/fixtures/alu_rev.c
# cmpxchg: the *unlocked* 0f b0/0f b1 forms with a register and a memory
# destination at all four widths, both outcomes, and all five flags. The locked
# form is atomics.c (tests/m4_atomics.sh).
differential cmpxchg "unlocked cmpxchg" tests/fixtures/cmpxchg.c
# A guarded direct `jmp 0`: an undefined weak function resolved to null, which
# is a reason-4 trap at run time, never a lift-time refusal.
differential nulljmp "the guarded null tail jump" tests/fixtures/nulljmp.c
# div/idiv values, not just the faults: every width (8/16/32/64), unsigned and
# signed, divisor 1 and -1, a non-zero high half, inexact negative divisions
# (where the remainder takes the dividend's sign and |r| < |d|) and INT_MIN by a
# positive and a negative constant. Each record carries the quotient, the
# remainder and the five flags read after the divide, so a wrong quotient, a
# remainder computed after the quotient's sign flip, a divisor that was never
# sign-extended out of its narrow register, or a clobbered lazy flag state is a
# visible diff instead of a wild pointer later.
differential divunits "div/idiv unit values at every width" tests/fixtures/divunits.c

# --- 2. trap paths --------------------------------------------------------
say "trap paths: divide error (#DE) is reason 2"
# The divide error covers a zero divisor and a quotient that does not fit; the
# 64-bit and narrow forms use separate checks in the lowering, so both widths
# and both causes are run.
trap_check divzero tests/fixtures/divzero.c "" 136 2
trap_check divzero32 tests/fixtures/divzero.c -DDIVZERO32 136 2
trap_check idivovf tests/fixtures/divzero.c -DIDIVOVF 136 2
trap_check idivovf32 tests/fixtures/divzero.c -DIDIVOVF32 136 2
# The 8- and 16-bit overflow forms take the narrow path, where the operand has
# to be sign-extended out of its register before the quotient-fits test: the
# same INT_MIN / -1 #DE has to be reported there, not just at 32/64 bits.
trap_check idivovf16 tests/fixtures/divzero.c -DIDIVOVF16 136 2
trap_check idivovf8 tests/fixtures/divzero.c -DIDIVOVF8 136 2

say "trap paths: undefined instruction (#UD) is reason 3"
# ud2 natives die with SIGILL (132) and int3 natives with SIGTRAP (133); both
# lift to the same @__x64_trap reason 3 and the runtime's exit 132.
trap_check ud2 tests/fixtures/ud2.c "" 132 3
trap_check int3 tests/fixtures/ud2.c -DUSE_INT3 133 3

say "trap paths: a taken null jump is reason 4 (bad target)"
# A direct branch to address 0 has no callee: the native ELF dies with SIGSEGV
# (139) because no code is mapped there, and the lifted program takes the
# dispatcher's reason-4 trap. The same reason covers the "address matches no
# block" case of an indirect jump (jumptable_bad).
trap_check nulljmp_live tests/fixtures/nulljmp.c -DTAKEN 139 4
# The indirect form of the same rule: `jmp *%rax` with rax = 0 names no entry in
# the program's function table, so the lookup misses and the trap names the
# address it tried -- zero, exactly what the IR dispatcher reports for an
# unknown indirect target, so this leg states a floor of zero rather than the
# image's first page.
trap_check jmpind_bad tests/fixtures/jmpind_bad.c "" 139 4 0

say "trap paths: privileged instruction (#GP) is reason 5"
# hlt in ring 3 raises #GP(0); Linux delivers SIGSEGV, so the native run is
# 139 (128 + 11) -- not 132 like #UD and not 133 like #UD's int3. The lifted
# run still exits 132 through @__x64_trap, but with reason 5 so the cause is
# not misreported as an undefined instruction.
if trap_check hlt tests/fixtures/hlt.c "" 139 5; then
    if grep -q 'reason 5 (privileged instruction)' "$BUILD/hlt.trap.err"; then
        ok "hlt: the diagnostic names the privileged-instruction reason"
    else
        bad "hlt: no 'privileged instruction' text in the trap report"
    fi
fi

say "trap paths: group-7 extensions are #UD for the modelled CPU (reason 3)"
# xend/xtest are present in the surveyed binary but unreachable through its CPUID
# guard; the model advertises no RTM, so these encodings are #UD and lift to the
# deterministic reason-3 trap.
model_trap_check xend tests/fixtures/group7.c -DUSE_XEND 3
model_trap_check xtest tests/fixtures/group7.c -DUSE_XTEST 3

say "trap paths: rdpkru/wrpkru (0f 01 ee/ef) are #UD for the modelled CPU"
# Protection keys are the other 0f 01 members a real binary contains: chromium
# has six of them, in a function that first calls pkey_alloc@plt. The fixed
# CPUID model reports neither PKU (leaf 7 EDX bit 3) nor OSPKE (leaf 7 ECX bit
# 3) -- tests/expected/cpuid.out pins leaf 7 as all zero -- so CR4.PKE is clear
# and both encodings are #UD: they decode (a named mnemonic, exact length) and
# lift to the deterministic reason-3 trap. No PKRU register is modelled and no
# rights value is fabricated, because the soft MMU does not use protection keys
# for page protection at all (docs/semantics.md 2.31).
model_trap_check rdpkru tests/fixtures/pku.c -DUSE_RDPKRU 3
model_trap_check wrpkru tests/fixtures/pku.c -DUSE_WRPKRU 3
# The property leg: the same bytes behind the CPUID gate chromium itself uses.
# Lifting has to succeed (the rdpkru is in the function) and the run has to
# exit 0, i.e. take the "no PKU" arm -- the trap exists but is never reached.
# Entering the PKRU arm would exit 8 instead.
lifted_only pku_gate "cpuid hides PKU, so the rdpkru arm is not taken" \
    tests/fixtures/pku_gate.c 0

say "semantics: xgetbv answers the model XCR0 (x87|SSE), not host state"
# docs/semantics.md 2.10: the model advertises XSAVE|OSXSAVE and no AVX, so
# xgetbv reads XCR0 = 0x3. The fixture prints only the fields a real Linux host
# agrees on ("xsave", "xcr0 & 3", "hi") and asserts the AVX state bit and the
# IFUNC-shaped gate inside itself, so the comparison does not depend on the
# host's own CPU flags.
differential xgetbv "the model XCR0" tests/fixtures/xgetbv.c
# Any selector other than 0 is #GP(0): the model's reason-5 trap, the same reason
# hlt uses. The host dies with SIGSEGV if it has XSAVE, so model_trap_check is
# the right comparison. Its tag is xgetbv_gp, not xgetbv, so this fixture and
# the value fixture above never build over each other in $FIXTURES.
model_trap_check xgetbv_gp tests/fixtures/xgetbv_bad.c "" 5

say "trap paths: misaligned packed SSE access (#GP) is reason 6"
# movdqa on an address that is 8 mod 16 raises #GP(0), which Linux delivers as
# SIGSEGV: the native run is 139, and the lifted run must exit 132 with reason 6
# rather than silently copying the 16 bytes. movups/movdqu never take this path.
if trap_check ssealign tests/fixtures/ssealign.c "" 139 6; then
    if grep -q 'reason 6 (misaligned SSE memory operand)' "$BUILD/ssealign.trap.err"; then
        ok "ssealign: the diagnostic names the misaligned-SSE reason"
    else
        bad "ssealign: no 'misaligned SSE memory operand' text in the trap report"
    fi
fi

# The bitwise XOR's memory form is aligned like movdqa, not like movups: the
# probe behind docs/semantics.md 2.13 raised #GP(0) for an 8 mod 16 operand.
trap_check ssealign_xorpd tests/fixtures/ssealign.c -DMISALIGNED_XORPD 139 6
trap_check ssealign_xorps tests/fixtures/ssealign.c -DMISALIGNED_XORPS 139 6

# The packed saturating subtract's m128 is the aligned form too: the same fixture
# with -DMISALIGNED_PSUBUSW executes `66 0f d9` against an 8 mod 16 address as the
# very first thing it does, so hardware takes #GP(0) (status 139) with nothing on
# stdout, and the lifted model has to stop at the same place with reason 6 instead
# of loading the 16 bytes. docs/semantics.md 2.35.
trap_check ssetsat_mis tests/fixtures/ssetsat.c -DMISALIGNED_PSUBUSW 139 6

# The packed integer multiply family reads its memory side as an aligned m128
# too: pmullw, pmulld and pmaddubsw were each probed against an 8 mod 16 address
# (one leg per encoding, each executing the misaligned access as its first
# instruction), and hardware took #GP(0) -- status 139 with nothing on stdout --
# in all three. The lifted model must stop at the same instruction with reason 6
# rather than reading the 16 bytes. docs/semantics.md 2.36.
trap_check sse2mul_mis_w tests/fixtures/sse2mul.c -DMISALIGNED_PMULLW 139 6
trap_check sse2mul_mis_d tests/fixtures/sse2mul.c -DMISALIGNED_PMULLD 139 6
trap_check sse2mul_mis_ubsw tests/fixtures/sse2mul.c -DMISALIGNED_PMADDUBSW 139 6

# --- 2b. the rdtsc model ---------------------------------------------------
# RDTSC has no right answer to compare with the host: hardware counts TSC
# ticks since boot and the model counts monotonic nanoseconds (semantics 2.14),
# so the differential only compares properties (monotonic, EDX/EAX split,
# both halves written) and the value-for-value check is lifted-only.
differential rdtsc "rdtsc" tests/fixtures/rdtsc.c
lifted_only rdtsclink "rdtsc is the runtime clock" tests/fixtures/rdtsclink.c 0

# --- 2c. the xbegin immediate-abort model ---------------------------------
# XBEGIN is not a differential: a host with RTM may commit the transaction
# while the model always aborts, so the fixture asserts the model's contract
# and exits 0 only when (a) the fallback label ran, (b) the transactional
# path marker never ran, (c) EAX is _XABORT_CONFLICT (4), a documented
# non-zero, non-started status, and (d) the XEND byte in the transactional
# body was never executed (it would trap).
lifted_only xbegin "xbegin always aborts to the fallback" tests/fixtures/xbegin.c 0

# --- 2d. the CET shadow-stack read model ----------------------------------
# RDSSP (f3 [REX.W] 0f 1e /1) reads the shadow stack pointer. This model has no
# CET shadow stack, so the architectural "shadow stack disabled" value is 0 in
# the destination register -- the same 0 `_Unwind_Resume` tests to decide
# whether a shadow stack is active. The fixture checks the 64-bit and 32-bit
# forms (the 32-bit write still clears the upper half) and that CF/ZF survive
# the read. It is lifted-only: this CPU implements no CET, so running the bytes
# natively would #UD, and on a CET host with a shadow stack enabled the native
# value would not be 0 either.
lifted_only rdssp "rdssp is the shadow-stack-disabled zero model" \
    tests/fixtures/rdssp.c 0

# --- 2e. the CET shadow-stack increment model -----------------------------
# INCSSPD/INCSSPQ (f3 [REX.W] 0f ae /5) add their count to the shadow stack
# pointer. This model has no CET shadow stack, so the honest lowering is a
# no-op with no IR at all: the count register (rcx or rdx, the two encodings
# _Unwind_Resume contains) keeps its full 64-bit value -- the 32-bit form must
# not clear the upper half either -- and CF/ZF/SF/OF survive the instruction.
# It is lifted-only for the same reason as rdssp: this CPU implements no CET,
# so the native behaviour is host-dependent and there is no native value to
# compare.
lifted_only incssp "incssp is the shadow-stack-less no-op model" \
    tests/fixtures/incssp.c 0

# --- 2f. the contradicted synthesis (the Chromium tail-jump wall) -----------
# tests/fixtures/tjvet_lib.c + tests/fixtures/tjvet_main.c are the two-module
# shape the Chromium survey stopped on: reachable code materialises a 32-bit
# value that happens to be the guest address of a byte *inside another module's
# instruction*, in a DSO whose .dynsym is its only symbol table. The lift used to
# synthesise a function there; its first bytes were the operand of the
# instruction that covers them, and the invented body tail-jumped 604 MB out of
# every image:
#
#   x64lang: mainc: tail jump target is not a lifted function entry
#            at 0x0000000011001001 [64 e9 ff ff f7 db]
#
# The rule that refuses it is the synthesis gate, lf_synth_entry_gate
# (src/x64/lift/discover.c6): a synthesised entry has to survive the same
# symbol-table check a branch target survives. This leg is a three-way
# differential -- the native ELF, the IR chain's module and the direct backend's
# module have to print the same bytes and exit the same status -- plus assertions
# on *why* the entry was refused: `--stats` has to report it with
# kind=inside-symbol, the executable segment it sits in (seg=PF_RX), the sized
# function that owns the byte, and the exact bytes, because a fixture whose
# address stopped landing inside the instruction would otherwise pass without
# testing anything. The program also *calls* the owning function with %eax
# poisoned, so the same bytes are simultaneously a live function entry and a
# refused mid-instruction address, and a wrong lift changes stdout.
say "tjvet: a materialised address inside another module's instruction"
TJV="$BUILD/tjvet"
rm -rf "$TJV"
mkdir -p "$TJV"
if ! lock "$GCC" -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
        -Wl,-soname,libtjvet.so -s tests/fixtures/tjvet_lib.c \
        -o "$TJV/libtjvet.so" >"$TJV/lib.gcc.log" 2>&1; then
    bad "tjvet: cannot build the stripped DSO $(tail -2 "$TJV/lib.gcc.log")"
elif ! lock "$GCC" -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
        -Wl,--unresolved-symbols=ignore-all "-Wl,-rpath,\$ORIGIN" -L"$TJV" \
        tests/fixtures/tjvet_main.c -ltjvet -o "$TJV/tjvet" \
        >"$TJV/main.gcc.log" 2>&1; then
    bad "tjvet: cannot build the program $(tail -2 "$TJV/main.gcc.log")"
else
    ok "built $TJV/tjvet and the stripped $TJV/libtjvet.so"
    # The two premises of the fixture, asserted rather than assumed: the DSO has
    # no .symtab (so .dynsym is the table the lift reads) and tjvet_host is a
    # sized STT_FUNC row in it (so the module can contradict the address).
    if readelf -SW "$TJV/libtjvet.so" | grep -q '\.symtab'; then
        bad "tjvet: the DSO still has a .symtab, so it is not the stripped case"
    else
        ok "tjvet: the DSO is stripped: .dynsym is the only symbol table"
    fi
    if readelf -sW "$TJV/libtjvet.so" | grep -qE 'FUNC +GLOBAL +DEFAULT +[0-9]+ +tjvet_host$'; then
        ok "tjvet: .dynsym carries the sized tjvet_host row"
    else
        bad "tjvet: no sized tjvet_host row in .dynsym: nothing contradicts the address"
    fi
    native_rc=0
    lock "$TJV/tjvet" >"$TJV/native.out" 2>"$TJV/native.err" || native_rc=$?
    ok "native reference: $(tr '\n' ' ' <"$TJV/native.out")exit $native_rc"
    # --- the direct backend: the refusal is what this leg pins ---------------
    if lock "$X64LANG" "$TJV/tjvet" --lib "$TJV/libtjvet.so" --backend=direct \
            --soft-mmu --stats -o "$TJV/direct.wasm" \
            >"$TJV/direct.out" 2>"$TJV/direct.err"; then
        ok "the direct backend lifted the two-module program ($(wc -c <"$TJV/direct.wasm") bytes)"
    else
        bad "tjvet: the direct backend refused the program: $(tail -1 "$TJV/direct.err")"
    fi
    # The gate's own named line: it must say *which* rule refused the entry and
    # *where* the address is, because that is the whole difference between a
    # data value that looked like code and a real coverage gap. seg=PF_RX pins
    # the fact the segment check alone cannot separate this address from real
    # code -- the symbol table can. sym/off pin that the byte is inside
    # tjvet_host, and bytes= pins the instruction it is the operand of.
    refused=$(grep -E '^x64lang: synth_refused abs=' "$TJV/direct.err" | tail -1)
    case $refused in
    *"kind=inside-symbol"*"seg=PF_RX"*"section=.text"*"sym=tjvet_host off=0x1"*"bytes=64 e9 ff ff f7 db"*)
        ok "the gate refused the entry: $refused" ;;
    "")
        bad "tjvet: nothing was refused: the materialised address no longer lands inside an instruction, so this leg tests nothing" ;;
    *)
        bad "tjvet: the refusal is not the named, evidenced one: $refused" ;;
    esac
    totals=$(grep -E '^x64lang: stats synth_refused=' "$TJV/direct.err" | tail -1)
    if [ "$totals" = "x64lang: stats synth_refused=1 synth_seeds=1 synth_midboundary=0" ]; then
        ok "the gate judged one seed, refused it, and allowed no invented boundary"
    else
        bad "tjvet: unexpected gate totals: ${totals:-<none>}"
    fi
    # The refusal must not change what the program does: tjvet_main poisons %eax
    # before the call, so the callee's own `mov $0xffffe964,%eax` has to
    # overwrite it on all three paths. The stdout comparison below is the check;
    # this only names the value in the log.
    if grep -qx 'host=4294961508' "$TJV/native.out"; then
        ok "native: the poisoned call returned the callee's own immediate"
    else
        bad "tjvet: native host= line is not 0xffffe964: $(tr '\n' ' ' <"$TJV/native.out")"
    fi
    if command -v "$NODE" >/dev/null; then
        if lock "$NODE" tests/direct_host.mjs "$TJV/direct.wasm" \
                --expect-exit "$native_rc" --save-out "$TJV/direct.out" \
                --save-err "$TJV/direct.gerr" >"$TJV/direct.run.log" 2>&1; then
            ok "the direct module exited $native_rc"
        else
            bad "tjvet: the direct module did not exit $native_rc"
            tail -3 "$TJV/direct.run.log" | sed 's/^/     /'
        fi
        # --- the IR chain, the reference for the same two ELFs ---------------
        if lock ./scripts/build-wasm.sh "$TJV/tjvet" "$TJV/ir.wasm" \
                --lib "$TJV/libtjvet.so" >"$TJV/ir.log" 2>&1; then
            if lock "$NODE" tests/run_host.mjs "$TJV/ir.wasm" \
                    --expect-exit "$native_rc" --save-out "$TJV/ir.out" \
                    --save-err "$TJV/ir.err" >"$TJV/ir.run.log" 2>&1; then
                ok "the IR chain's module exited $native_rc"
            else
                bad "tjvet: the IR chain's module did not exit $native_rc"
                tail -3 "$TJV/ir.run.log" | sed 's/^/     /'
            fi
        else
            bad "tjvet: build-wasm.sh could not lift the pair the IR way"
            tail -3 "$TJV/ir.log" | sed 's/^/     /'
        fi
        for ref in ir direct; do
            if cmp -s "$TJV/native.out" "$TJV/$ref.out"; then
                ok "$ref: stdout is byte-for-byte the native reference"
            else
                bad "$ref: stdout differs from native"
                diff -u "$TJV/native.out" "$TJV/$ref.out" | head -12
            fi
        done
        if [ -f "$TJV/ir.wasm" ] && [ -f "$TJV/direct.wasm" ]; then
            if cmp -s "$TJV/ir.out" "$TJV/direct.out"; then
                ok "ir and direct agree on every byte of stdout"
            else
                bad "tjvet: the two backends disagree"
            fi
        fi
    else
        ok "node is not installed: the three lifted runs are skipped"
    fi
fi

# --- 2g. a synthesised body that branches out of every image ----------------
# tests/fixtures/tjwild_lib.c + tests/fixtures/tjwild_main.c are the wall the
# Chromium survey hit *after* the synthesis gate: an address in executable bytes
# that no symbol claims at all (a stripped DSO's .dynsym is its only table), so
# the gate cannot contradict it, and the body discovery bounds for it decodes
# `e8 01 00 00 49` -- a `call` to an address in no module image:
#
#   x64lang: call target is not a lifted function entry at 0x0000000011001000
#            [e8 01 00 00 49]; outside every module image
#
# A direct branch cannot leave every image and still be an edge of the loaded
# program, so the instruction stream is data, not code. This leg pins the three
# answers that follow from it, because they must not drift apart:
#
#   1  the default lift still *hard-refuses* it (the flag is what tolerates a
#      hole; nothing may make an unnamed data rectangle executable by default);
#   2  --skip-undecodable records the body as a hole of its own class,
#      `synth-no-image`, so the artifact says `incomplete` and a call to it is
#      the dispatcher's reason-4 trap -- never a guessed body;
#   3  the program's own stdout is still byte-for-byte the native reference,
#      because a value that looked like a code address must not change what the
#      program does.
say "tjwild: a synthesised body whose call leaves every module image"
TJW="$BUILD/tjwild"
rm -rf "$TJW"
mkdir -p "$TJW"
if ! lock "$GCC" -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
        -Wl,-soname,libtjwild.so -s tests/fixtures/tjwild_lib.c \
        -o "$TJW/libtjwild.so" >"$TJW/lib.gcc.log" 2>&1; then
    bad "tjwild: cannot build the stripped DSO $(tail -2 "$TJW/lib.gcc.log")"
else
    ok "built the stripped $TJW/libtjwild.so"
    # The named address is derived, not hardcoded: the second module lands at
    # MODULE_BASE + MODULE_SLOT (0x11000000, x64/link.c6) and the blob is the
    # first byte of its .text.
    tjw_text=$(readelf -SW "$TJW/libtjwild.so" | \
        awk '{for (i = 1; i <= NF; i++) if ($i == ".text") { print $(i + 2); exit }}')
    case $tjw_text in
    ""|*[!0-9a-fA-F]*)
        tjw_text=""
        bad "tjwild: cannot read .text's address out of readelf" ;;
    *) ;;
    esac
    if [ -n "$tjw_text" ]; then
        tjw_addr=$((0x11000000 + 0x$tjw_text))
        tjw_named=$(printf '0x%x' "$tjw_addr")
        # The diagnostics print 16 hex digits (`0x%016llx`), so the pattern the
        # assertions grep for is padded; the -D value may be short.
        tjw_hex=$(printf '%016x' "$tjw_addr")
        ok "tjwild: the unnamed blob is at $tjw_named (module base + .text +0x0)"
        # The premise the whole leg rests on: nothing in the DSO's symbol tables
        # names that address, and its first bytes are the wild call.
        if readelf -sW "$TJW/libtjwild.so" | grep -qiE "FUNC.*$tjw_text\$"; then
            bad "tjwild: a symbol still covers the blob's address: the gate would contradict it"
        else
            ok "tjwild: no symbol names the blob, so its body can only be synthesised"
        fi
        if lock "$GCC" -pie -O1 -nostdlib -Wl,-e,_start \
                -Wl,-z,nopack-relative-relocs -Wl,--unresolved-symbols=ignore-all \
                "-Wl,-rpath,\$ORIGIN" -L"$TJW" -DTJWILD_NAMED="$tjw_named" \
                tests/fixtures/tjwild_main.c -ltjwild -o "$TJW/tjwild" \
                >"$TJW/main.gcc.log" 2>&1; then
            ok "built $TJW/tjwild"
        else
            bad "tjwild: cannot build the program $(tail -2 "$TJW/main.gcc.log")"
        fi
    fi
fi
if [ -x "$TJW/tjwild" ]; then
    native_rc=0
    lock "$TJW/tjwild" >"$TJW/native.out" 2>"$TJW/native.err" || native_rc=$?
    ok "native reference: $(tr '\n' ' ' <"$TJW/native.out")exit $native_rc"
    # (1) default: a hard refusal, and one that says where the target is.
    if lock "$X64LANG" "$TJW/tjwild" --lib "$TJW/libtjwild.so" --backend=direct \
            --soft-mmu -o "$TJW/default.wasm" \
            >"$TJW/default.out" 2>"$TJW/default.err"; then
        bad "tjwild: the default lift accepted a body whose call leaves every image"
    else
        ok "the default lift refuses the unnamed body (no artifact written)"
        if grep -q "call target is not a lifted function entry at 0x$tjw_hex.*outside every module image" \
                "$TJW/default.err"; then
            ok "the refusal names the wild call and its class: $(tail -1 "$TJW/default.err")"
        else
            bad "tjwild: the refusal is not the classified one: $(tail -1 "$TJW/default.err")"
        fi
    fi
    # The IR chain shares the lifter, so it has to refuse the same byte.
    if lock ./scripts/build-wasm.sh "$TJW/tjwild" "$TJW/ir-default.wasm" \
            --lib "$TJW/libtjwild.so" >"$TJW/ir-default.log" 2>&1; then
        bad "tjwild: the IR chain accepted the unnamed body by default"
    else
        ok "the IR chain refuses it too, by the same rule"
    fi
    # (2) --skip-undecodable: a named hole of its own class, and an artifact.
    if lock "$X64LANG" "$TJW/tjwild" --lib "$TJW/libtjwild.so" --backend=direct \
            --soft-mmu --skip-undecodable --stats -o "$TJW/direct.wasm" \
            >"$TJW/skip.out" 2>"$TJW/skip.err"; then
        ok "the flagged lift produced an artifact ($(wc -c <"$TJW/direct.wasm") bytes) marked incomplete"
    else
        bad "tjwild: the flagged lift still refused: $(tail -1 "$TJW/skip.err")"
    fi
    # The event line names the body, that it was synthesised, where the seed
    # came from, the branch's kind, its target and its bytes -- the evidence a
    # survey classifies the wall by.
    ev=$(grep -E '^x64lang: synth_oob insn=' "$TJW/skip.err" | tail -1)
    case $ev in
    *"insn=0x$tjw_hex"*"synth=1 src=code-ref kind=call"*"bytes=e8 01 00 00 49"*)
        ok "the out-of-image branch is named: $ev" ;;
    "")
        bad "tjwild: no synth_oob event: the wall moved, so this leg tests nothing" ;;
    *)
        bad "tjwild: the synth_oob event is not the expected one: $ev" ;;
    esac
    # Its own skip class, so the report says *why* the body is a hole.
    row=$(grep -E '^x64lang: skipped sub_.*synth-no-image:' "$TJW/skip.err" | tail -1)
    case $row in
    *"at 0x$tjw_hex"*"synth-no-image: 1 branch(es) out of every image, first a call to 0x"*)
        ok "the hole is its own class: $row" ;;
    *)
        bad "tjwild: the skip row is not the synth-no-image one: ${row:-<none>}" ;;
    esac
    if grep -q '^x64lang: incomplete: --skip-undecodable left 1 seeded function' \
            "$TJW/skip.err"; then
        ok "the artifact says it is incomplete and that a call traps (reason 4)"
    else
        bad "tjwild: no incomplete line for the named hole"
    fi
    totals=$(grep -E '^x64lang: stats synth_oob=' "$TJW/skip.err" | tail -1)
    if [ "$totals" = "x64lang: stats synth_oob=1 synth_oob_funcs=1 body_oob=0 body_oob_funcs=0" ]; then
        ok "one branch in one synthesised body, and no symbol-backed body decoded out"
    else
        bad "tjwild: unexpected out-of-image totals: ${totals:-<none>}"
    fi
    # (3) behaviour: the same stdout, and no body for the hole in the plan.
    if command -v "$NODE" >/dev/null; then
        if lock "$NODE" tests/direct_host.mjs "$TJW/direct.wasm" \
                --expect-exit "$native_rc" --save-out "$TJW/direct.out" \
                --save-err "$TJW/direct.gerr" >"$TJW/direct.run.log" 2>&1; then
            ok "the direct module exited $native_rc"
        else
            bad "tjwild: the direct module did not exit $native_rc"
            tail -3 "$TJW/direct.run.log" | sed 's/^/     /'
        fi
        if cmp -s "$TJW/native.out" "$TJW/direct.out"; then
            ok "direct: stdout is byte-for-byte the native reference"
        else
            bad "tjwild: stdout differs from native"
            diff -u "$TJW/native.out" "$TJW/direct.out" | head -12
        fi
    else
        ok "node is not installed: the lifted run is skipped"
    fi
fi

# --- 2h. the relocation-row ceiling -----------------------------------------
# x64.elf refuses a module with more *decoded relocation rows* than RELOC_MAX
# at parse time, before a single byte is lifted. Chromium's main program
# carries 925,951 such rows (22,178,040 B of .rela.dyn + 44,784 B of .rela.plt,
# both / 24) and the old 262,144 ceiling refused it with
#   "925951 relocation rows at 0x... is more than RELOC_MAX (262144)".
# This leg builds the same shape -- a PIE whose .data.rel.ro table needs one
# R_X86_64_RELATIVE row per entry, 300,000 of them, 1.14x the old ceiling -- so
# a regression to that ceiling fails here at parse, and x64lang's own relocs=
# count has to agree with the file's table rather than with our idea of it.
# The source is generated (not committed): 300,000 `.quad` lines are 2.4 MiB.
# A packed DT_RELR table is counted too, so the leg does not depend on whether
# the host linker emits .rela.dyn or .relr.dyn.
reloc_rows() {
    local elf=$1 packed entries
    packed=$(LC_ALL=C "$READELF" -rW "$elf" \
        | sed -n 's/^ *\([0-9][0-9]*\) offsets$/\1/p' | awk '{s+=$1} END {print s+0}')
    entries=$(LC_ALL=C "$READELF" -rW "$elf" | grep -c 'R_X86_64')
    printf '%d\n' "$((packed + entries))"
}

RELOCROW_N=300000
say "building the relocation-row fixture ($RELOCROW_N rows; the old RELOC_MAX is 262144)"
{
    printf '    .text\n'
    printf '    .globl _start\n    .type _start,@function\n_start:\n'
    printf '    xor %%edi,%%edi\n    mov $60,%%eax\n    syscall\n'
    printf '    .size _start, .-_start\n'
    printf '    .globl target\n    .type target,@function\ntarget:\n    ret\n'
    printf '    .size target, .-target\n'
    printf '    .section .data.rel.ro,"aw"\n    .align 8\n'
    printf '    .globl tab\n    .type tab,@object\ntab:\n'
    awk -v n="$RELOCROW_N" 'BEGIN { for (i = 0; i < n; i++) print "    .quad target" }'
    printf '    .size tab, %d\n' "$((RELOCROW_N * 8))"
    printf '    .section .note.GNU-stack,"",@progbits\n'
} >"$BUILD/relocrows.s"
rm -f "$FIXTURES/relocrows"
if lock "$GCC" -nostdlib -pie -Wl,--no-dynamic-linker \
        "$BUILD/relocrows.s" -o "$FIXTURES/relocrows" \
        >"$BUILD/relocrows.gcc.log" 2>&1; then
    ok "built $FIXTURES/relocrows"
else
    bad "cannot build the relocation-row fixture: $(tail -3 "$BUILD/relocrows.gcc.log")"
fi
if [ -x "$FIXTURES/relocrows" ]; then
    rows=$(reloc_rows "$FIXTURES/relocrows")
    if [ "$rows" -gt 262144 ]; then
        ok "relocrows: the file carries $rows relocation rows (> 262144, the old RELOC_MAX)"
    else
        bad "relocrows: the fixture carries only ${rows:-0} rows, not more than 262144"
    fi
    say "relocrows: lift -> the parsed count"
    rm -f "$BUILD/relocrows.ll"
    if lock "$X64LANG" --backend=ir --stats "$FIXTURES/relocrows" \
            -o "$BUILD/relocrows.ll" >"$BUILD/relocrows.lift.log" 2>&1; then
        ok "relocrows: x64lang parses the fixture (exit 0)"
        if grep -Eq "relocs=$rows( |$)" "$BUILD/relocrows.lift.log"; then
            ok "relocrows: stats reports relocs=$rows, the file's own row count"
        else
            bad "relocrows: stats does not report relocs=$rows: $(tail -1 "$BUILD/relocrows.lift.log")"
        fi
    else
        bad "relocrows: x64lang refused the fixture: $(tail -2 "$BUILD/relocrows.lift.log")"
    fi
    if grep -q "more than RELOC_MAX" "$BUILD/relocrows.lift.log"; then
        bad "relocrows: the parse hit the RELOC_MAX ceiling again"
    fi
fi

# --- 3. verdict -----------------------------------------------------------
if [ "$FAILED" -ne 0 ]; then
    printf '\nFAIL: insns differential\n'
    exit 1
fi
printf '\nPASS: insns differential\n'
