#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/run.sh -- the acceptance test for M1 (wasm-linux static multi-function).
#
# It builds the x86-64 fixtures, builds the front end, runs the c6 unit tests,
# lifts the fixtures, links the lifted IR with the real runtime
# (wasm/x64_runtime.c) on native x86-64 and wasm32, and compares the guest's
# observable results: stdout bytes, exit codes and diagnostics. Unsupported
# reachable input is refused with an address; unsupported dead code does not
# block a lift. Every step is a real command on real files: nothing here
# inspects expected text that the front end did not produce.
#
#   ./tests/run.sh          # exit 0 and "PASS: x64lang M1"
#
# tools can be overridden: C6C=... CLANG=... GCC=... NODE=... LOCK=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}

BUILD=build
FIXTURES="$BUILD/fixtures"
EXPECTED=tests/expected
FAILED=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

# Every compiler, lifter, verifier, linker and test-execution is serialised
# with flock $LOCK: the other M1 workers build and test in this repository at
# the same time. The documented invocation is `flock $LOCK ./tests/run.sh`,
# and that outer flock keeps its fd open across exec. A child flock on the same
# file would block forever, so detect the inherited fd: when it is there the
# whole run already holds the lock and each call runs directly.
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
command -v "$GCC"   >/dev/null || { echo "missing gcc"; exit 1; }
command -v "$NODE"  >/dev/null || { echo "missing node"; exit 1; }
command -v sha256sum >/dev/null || { echo "missing sha256sum"; exit 1; }
[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)"; exit 1; }
[ -x scripts/build-wasm.sh ] || { echo "missing scripts/build-wasm.sh"; exit 1; }

mkdir -p "$BUILD" "$FIXTURES"

# --- 1. x86-64 fixtures ----------------------------------------------------
# The fixtures are ordinary C with inline syscalls: no libc, static, non-PIE,
# so the ELF is exactly the shape M1 supports and the ELF entry is _start.
say "building x86-64 fixtures"
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# build_fixture <source> <output> [extra gcc flags...]
build_fixture() {
    local src=$1
    local out=$2
    shift 2
    if lock "$GCC" $FIXTURE_FLAGS "$@" "tests/fixtures/$src" -o "$FIXTURES/$out"; then
        ok "built $FIXTURES/$out"
    else
        bad "cannot build the $out fixture"
    fi
}

build_fixture hello.c hello
build_fixture sumloop.c sumloop
build_fixture badop.c badop
# aluops and multi are built at -O0 on purpose: aluops must keep its wide
# 8/32/64-bit ALU forms, which -O2 would fold into constants, and multi must
# keep every write as a distinct syscall instruction for the --stats check.
build_fixture aluops.c aluops -O0
build_fixture multi.c multi -O0
build_fixture badaddr.c badaddr
build_fixture reachable.c reachable

# --- 2. the front end itself ----------------------------------------------
say "building x64lang with c6c"
if lock ./build.sh >"$BUILD/build.log" 2>&1; then
    ok "build.sh produced $BUILD/x64lang"
else
    cat "$BUILD/build.log"
    bad "build.sh failed"
fi

say "c6 unit tests (c6c -test)"
# One c6c process per module, not one process over all eight files. c6c's test
# registry is a fixed 512-slot table (src/parse.c6: static u32 TESTS[512]) and
# it silently drops every test block registered past the cap, so one -test over
# the whole import closure can evict a module's tests while still printing
# "0 failure(s)". Each per-module invocation stays far below 512. The
# passes == N check still catches truncation inside a single closure: the
# summary's N is clamped with the registry, so only the PASS lines a module
# actually printed prove how many registered tests ran.
unit_modules="types diag elf decode ir machine lower lift"
unit_tests=0
unit_passes=0
unit_failed=0
unit_counts=""
for unit_mod in $unit_modules; do
    log="$BUILD/test-unit-$unit_mod.log"
    if lock "$C6C" -I src -test "src/x64/$unit_mod.c6" >"$log" 2>&1; then
        summary=$(grep -E '^[0-9]+ test\(s\), [0-9]+ failure\(s\)$' "$log" | tail -1)
        passes=$(grep -c '^PASS:' "$log")
        if [ -n "$summary" ]; then
            ran=$(sed -n 's/^\([0-9]*\) test(s), .*/\1/p' <<<"$summary")
            fails=$(sed -n 's/^[0-9]* test(s), \([0-9]*\) failure(s)$/\1/p' <<<"$summary")
        else
            # c6c prints no summary when a module registers no tests at all.
            ran=0
            fails=0
        fi
        if [ "$fails" -eq 0 ] && [ "$passes" -eq "$ran" ]; then
            unit_tests=$((unit_tests + ran))
            unit_passes=$((unit_passes + passes))
            unit_counts="$unit_counts $unit_mod=$ran"
        else
            unit_failed=1
            tail -30 "$log"
            bad "unit tests: $unit_mod failed (${summary:-no summary}, $passes PASS lines)"
        fi
    else
        unit_failed=1
        tail -30 "$log"
        bad "unit tests: $unit_mod: c6c -test failed"
    fi
done
if [ "$unit_failed" -eq 0 ]; then
    ok "unit tests: $unit_tests test(s) across 8 modules, 0 failure(s) \
($unit_passes PASS lines; per-module counts:$unit_counts)"
fi

say "CLI surface"
if lock ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.3\.0-m2$'; then
    ok "--version prints the version"
else
    bad "--version is wrong"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-symbols | grep -q ' _start$'; then
    ok "--dump-symbols lists _start"
else
    bad "--dump-symbols does not list _start"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-ir >"$BUILD/dump-ir.ll" \
        2>"$BUILD/dump-ir.err"; then
    if grep -q 'define i64 @_start' "$BUILD/dump-ir.ll"; then
        ok "--dump-ir prints the lifted module to stdout and exits 0"
    else
        bad "--dump-ir printed no @_start"
    fi
else
    bad "--dump-ir failed on hello: $(cat "$BUILD/dump-ir.err")"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$BUILD/hello.ll" --stats \
        2>"$BUILD/stats.log"; then
    stats_pat='^x64lang: stats functions=[0-9]+ instructions=[0-9]+ syscalls=2 traps=0'
    stats_pat="$stats_pat( modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+ dispatcher=[0-9]+)?$"
    if grep -qE "$stats_pat" "$BUILD/stats.log"; then
        ok "--stats reports hello's counters: $(grep -E '^x64lang: stats ' "$BUILD/stats.log")"
    else
        bad "--stats line is wrong: $(cat "$BUILD/stats.log")"
    fi
else
    bad "--stats failed on hello: $(cat "$BUILD/stats.log")"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-ir -o "$BUILD/dump-both.ll" \
        >"$BUILD/dump-stdout.ll" 2>/dev/null \
        && cmp -s "$BUILD/dump-stdout.ll" "$BUILD/dump-both.ll"; then
    ok "--dump-ir and -o emitted the same module"
else
    bad "--dump-ir and -o disagree or the command failed"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" >/dev/null 2>&1; then
    bad "an input without -o or --dump-ir must be a usage error"
else
    ok "an input without -o or --dump-ir is a usage error"
fi
if [ -e "$BUILD/x64lift" ] \
        && lock ./"$BUILD/x64lift" --version | grep -q '^x64lang 0\.3\.0-m2$'; then
    ok "the x64lift compatibility alias runs the same binary"
else
    bad "build/x64lift is missing or does not behave like build/x64lang"
fi
if lock ./"$BUILD/x64lang" >/dev/null 2>&1; then
    bad "no arguments must be a usage error (non-zero exit)"
else
    ok "no arguments is a usage error"
fi

# --- 3. hello: lift, link with the real runtime, run ----------------------
say "hello: lift -> the real runtime on native -> compare stdout"
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$BUILD/hello.ll"; then
    ok "lifted hello"
else
    bad "x64lang failed on hello"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/hello.ll" -o /dev/null \
            2>"$BUILD/hello-verify.log"; then
        ok "LLVM verifier accepts hello.ll"
    else
        cat "$BUILD/hello-verify.log"
        bad "hello.ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/hello.ll" "$BUILD/hello.native" \
        >"$BUILD/hello-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/hello.native"
else
    cat "$BUILD/hello-link.log"
    bad "build-wasm.sh --native failed on the lifted hello IR"
fi
if [ -x "$BUILD/hello.native" ]; then
    hello_rc=0
    lock "$BUILD/hello.native" >"$BUILD/hello.native.out" 2>"$BUILD/hello.native.err" \
        || hello_rc=$?
    if [ "$hello_rc" -eq 0 ] && cmp -s "$BUILD/hello.native.out" "$EXPECTED/hello.out"; then
        ok "lifted hello printed the expected bytes and exited 0"
    else
        bad "lifted hello exited $hello_rc or printed the wrong bytes: \
$(cat "$BUILD/hello.native.out")"
    fi
fi

# --- 4. sumloop: a call, a loop, flags, and an exit code -------------------
say "sumloop: lift -> native reference -> compare exit codes"
if lock ./"$BUILD/x64lang" "$FIXTURES/sumloop" -o "$BUILD/sumloop.ll"; then
    ok "lifted sumloop"
else
    bad "x64lang failed on sumloop"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/sumloop.ll" "$BUILD/sumloop.native" \
        >"$BUILD/sumloop-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/sumloop.native"
else
    cat "$BUILD/sumloop-link.log"
    bad "build-wasm.sh --native failed on the lifted sumloop IR"
fi
if [ -x "$BUILD/sumloop.native" ] && [ -x "$FIXTURES/sumloop" ]; then
    native_rc=0
    lock "$FIXTURES/sumloop" >"$BUILD/sumloop.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/sumloop.native" >"$BUILD/sumloop.native.out" \
        2>"$BUILD/sumloop.native.err" || lifted_rc=$?
    want_rc=$(cat "$EXPECTED/sumloop.exit")
    if [ "$lifted_rc" -eq "$want_rc" ] && [ "$native_rc" -eq "$want_rc" ]; then
        ok "lifted exit code $lifted_rc matches the native binary ($native_rc)"
    else
        bad "exit codes differ: lifted=$lifted_rc native=$native_rc want=$want_rc"
    fi
    # Also cross-check against qemu when it is installed: a second execution
    # engine must agree on the guest's observable result.
    if command -v qemu-x86_64 >/dev/null; then
        qemu_rc=0
        lock qemu-x86_64 "$FIXTURES/sumloop" >/dev/null 2>/dev/null || qemu_rc=$?
        if [ "$qemu_rc" -eq "$want_rc" ]; then
            ok "qemu-x86_64 agrees on exit code $qemu_rc"
        else
            bad "qemu-x86_64 exit code $qemu_rc != $want_rc"
        fi
    fi
fi

# --- 4b. aluops: wide operands and flags ----------------------------------
say "aluops: 8/32/64-bit ALU, flags and cdqe, compared with native"
if lock ./"$BUILD/x64lang" "$FIXTURES/aluops" -o "$BUILD/aluops.ll"; then
    ok "lifted aluops"
else
    bad "x64lang failed on aluops"
fi
# Guest memory must be volatile (coding-style 10): aluops spills through the
# guest stack, so a non-volatile emitter would show up here.
if grep -q 'load volatile i64' "$BUILD/aluops.ll" \
        && grep -q 'store volatile i64' "$BUILD/aluops.ll"; then
    ok "guest loads and stores are emitted volatile"
else
    bad "guest memory accesses are not volatile in $BUILD/aluops.ll"
fi
# Guest functions are named x64_<addr>_<name> (coding-style 10), so a name
# collision between two static functions of the same name cannot happen.
if grep -qE '^define internal void @x64_[0-9a-f]{16}_' "$BUILD/aluops.ll"; then
    ok "guest functions are named x64_<addr>_<name>"
else
    bad "guest function names do not carry the guest address"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/aluops.ll" "$BUILD/aluops.native" \
        >"$BUILD/aluops-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/aluops.native"
else
    cat "$BUILD/aluops-link.log"
    bad "build-wasm.sh --native failed on the lifted aluops IR"
fi
if [ -x "$BUILD/aluops.native" ] && [ -x "$FIXTURES/aluops" ]; then
    native_rc=0
    lock "$FIXTURES/aluops" >"$BUILD/aluops.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/aluops.native" >"$BUILD/aluops.native.out" \
        2>"$BUILD/aluops.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq 45 ] && [ "$native_rc" -eq 45 ]; then
        ok "lifted exit code $lifted_rc matches the native binary ($native_rc)"
    else
        bad "aluops exit codes differ: lifted=$lifted_rc native=$native_rc want=45"
    fi
fi

# --- 5. the same ELFs on wasm32 through the real Node host -----------------
say "hello: the same ELF on wasm32 through the real Node host"
if lock ./scripts/build-wasm.sh "$FIXTURES/hello" "$BUILD/hello.wasm" \
        >"$BUILD/hello-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/hello.wasm"
else
    cat "$BUILD/hello-wasm.log"
    bad "build-wasm.sh could not build hello.wasm"
fi
if [ -f "$BUILD/hello.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/hello.wasm" --expect-exit 0 \
            --expect-out "$EXPECTED/hello.out" --save-out "$BUILD/hello.wasm.out"; then
        ok "hello.wasm exited 0 and printed the expected bytes on wasm32"
    else
        bad "the wasm32 hello leg failed"
    fi
fi

say "sumloop and aluops: the same ELFs on wasm32 must reach the native exit code"
for w in sumloop aluops; do
    case "$w" in
    sumloop) want_exit=55 ;;
    aluops)  want_exit=45 ;;
    esac
    if lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$BUILD/$w.wasm" \
            >"$BUILD/$w-wasm.log" 2>&1; then
        ok "build-wasm.sh produced $BUILD/$w.wasm"
    else
        cat "$BUILD/$w-wasm.log"
        bad "build-wasm.sh could not build $w.wasm"
        continue
    fi
    if lock "$NODE" tests/run_host.mjs "$BUILD/$w.wasm" --expect-exit "$want_exit" \
            --expect-out "$EXPECTED/empty.out" --save-out "$BUILD/$w.wasm.out"; then
        ok "$w on wasm32 exited $want_exit with empty stdout"
    else
        bad "$w on wasm32 did not match the native result"
    fi
    if [ -f "$BUILD/$w.native.out" ] && cmp -s "$BUILD/$w.wasm.out" "$BUILD/$w.native.out"; then
        ok "$w: wasm32 stdout is byte-for-byte the lifted native stdout"
    else
        bad "$w: wasm32 and lifted native stdout differ"
    fi
done

# --- 6. multi: mutual calls and three non-exit syscalls -------------------
say "multi: statistics of the multi-function lift"
if lock ./"$BUILD/x64lang" "$FIXTURES/multi" -o "$BUILD/multi.ll" --stats \
        2>"$BUILD/multi.stats.log"; then
    ok "lifted multi"
else
    bad "x64lang failed on multi: $(tail -3 "$BUILD/multi.stats.log")"
fi
stats_line=$(grep -E '^x64lang: stats ' "$BUILD/multi.stats.log" | tail -1)
syscalls=$(sed -n 's/.*syscalls=\([0-9]*\).*/\1/p' <<<"$stats_line")
traps=$(sed -n 's/.*traps=\([0-9]*\).*/\1/p' <<<"$stats_line")
if [ -n "$stats_line" ] && [ "${syscalls:-0}" -ge 4 ] && [ "${traps:-1}" -eq 0 ]; then
    ok "multi stats: $stats_line (at least 4 syscalls, no traps)"
else
    bad "multi stats are wrong: ${stats_line:-<missing>}"
fi

say "multi: gcc reference -> lifted native -> lifted wasm32"
want_rc=$(cat "$EXPECTED/multi.exit")
gcc_rc=0
lock "$FIXTURES/multi" >"$BUILD/multi.gcc.out" 2>"$BUILD/multi.gcc.err" || gcc_rc=$?
if [ "$gcc_rc" -eq "$want_rc" ] && cmp -s "$BUILD/multi.gcc.out" "$EXPECTED/multi.out"; then
    ok "gcc reference: exit $gcc_rc and the expected stdout"
else
    bad "gcc reference: exit $gcc_rc, want $want_rc, or stdout differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/multi.ll" "$BUILD/multi.native" \
        >"$BUILD/multi-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/multi.native"
else
    cat "$BUILD/multi-link.log"
    bad "build-wasm.sh --native failed on the lifted multi IR"
fi
if [ -x "$BUILD/multi.native" ]; then
    lifted_rc=0
    lock "$BUILD/multi.native" >"$BUILD/multi.native.out" \
        2>"$BUILD/multi.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq "$gcc_rc" ] \
            && cmp -s "$BUILD/multi.native.out" "$BUILD/multi.gcc.out"; then
        ok "lifted native multi: exit $lifted_rc and the gcc stdout"
    else
        bad "lifted native multi: exit $lifted_rc, want $gcc_rc, or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/multi" "$BUILD/multi.wasm" \
        >"$BUILD/multi-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/multi.wasm"
else
    cat "$BUILD/multi-wasm.log"
    bad "build-wasm.sh could not build multi.wasm"
fi
if [ -f "$BUILD/multi.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/multi.wasm" --expect-exit "$gcc_rc" \
            --expect-out "$EXPECTED/multi.out" --save-out "$BUILD/multi.wasm.out" \
            --save-err "$BUILD/multi.wasm.err"; then
        ok "lifted wasm32 multi: exit $gcc_rc and the gcc stdout"
    else
        bad "the wasm32 multi leg failed"
    fi
    if cmp -s "$BUILD/multi.wasm.out" "$BUILD/multi.gcc.out"; then
        ok "multi: wasm32 stdout is byte-for-byte the gcc reference"
    else
        bad "multi: wasm32 and gcc stdout differ"
    fi
fi

# --- 7. reachable: dead unsupported code must not block the lift ----------
say "reachable: a dead unsupported instruction must not block the lift"
text_idx=$(readelf -SW "$FIXTURES/reachable" \
    | sed -n 's/.*\[ *\([0-9]*\)\] \.text .*/\1/p')
sym_line=$(readelf -sW "$FIXTURES/reachable" | awk '$4=="FUNC" && $8=="dead_sse"')
sym_size=$(awk '{print $3}' <<<"${sym_line:-}")
sym_ndx=$(awk '{print $7}' <<<"${sym_line:-}")
if [ -n "$sym_line" ] && [ "${sym_size:-0}" -gt 0 ] && [ "${sym_ndx:-}" = "$text_idx" ]; then
    ok "readelf -sW: $sym_line"
else
    bad "dead_sse is not a sized STT_FUNC in .text: ${sym_line:-<missing>}"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/reachable" -o "$BUILD/reachable.ll"; then
    ok "lifted reachable despite the dead SSE function"
else
    bad "x64lang failed on reachable"
fi
if [ -f "$BUILD/reachable.ll" ]; then
    if grep -q 'dead_sse' "$BUILD/reachable.ll"; then
        bad "the lifted IR still mentions dead_sse"
    else
        ok "the lifted IR contains no dead_sse definition"
    fi
    if grep -qE '^define internal void @x64_[0-9a-f]{16}_live_path' "$BUILD/reachable.ll" \
            && grep -q '^define i64 @_start' "$BUILD/reachable.ll"; then
        ok "the lifted IR defines live_path and @_start"
    else
        bad "the lifted IR does not define the reachable functions"
    fi
fi

say "reachable: gcc reference -> lifted native -> lifted wasm32"
want_rc=$(cat "$EXPECTED/reachable.exit")
gcc_rc=0
lock "$FIXTURES/reachable" >"$BUILD/reachable.gcc.out" \
    2>"$BUILD/reachable.gcc.err" || gcc_rc=$?
if [ "$gcc_rc" -eq "$want_rc" ] && cmp -s "$BUILD/reachable.gcc.out" "$EXPECTED/reachable.out"; then
    ok "gcc reference: exit $gcc_rc and the expected stdout"
else
    bad "gcc reference: exit $gcc_rc, want $want_rc, or stdout differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/reachable.ll" "$BUILD/reachable.native" \
        >"$BUILD/reachable-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/reachable.native"
else
    cat "$BUILD/reachable-link.log"
    bad "build-wasm.sh --native failed on the lifted reachable IR"
fi
if [ -x "$BUILD/reachable.native" ]; then
    lifted_rc=0
    lock "$BUILD/reachable.native" >"$BUILD/reachable.native.out" \
        2>"$BUILD/reachable.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq "$gcc_rc" ] \
            && cmp -s "$BUILD/reachable.native.out" "$BUILD/reachable.gcc.out"; then
        ok "lifted native reachable: exit $lifted_rc and the gcc stdout"
    else
        bad "lifted native reachable: exit $lifted_rc, want $gcc_rc, or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/reachable" "$BUILD/reachable.wasm" \
        >"$BUILD/reachable-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/reachable.wasm"
else
    cat "$BUILD/reachable-wasm.log"
    bad "build-wasm.sh could not build reachable.wasm"
fi
if [ -f "$BUILD/reachable.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/reachable.wasm" --expect-exit "$gcc_rc" \
            --expect-out "$EXPECTED/reachable.out" --save-out "$BUILD/reachable.wasm.out"; then
        ok "lifted wasm32 reachable: exit $gcc_rc and the gcc stdout"
    else
        bad "the wasm32 reachable leg failed"
    fi
    if cmp -s "$BUILD/reachable.wasm.out" "$BUILD/reachable.gcc.out"; then
        ok "reachable: wasm32 stdout is byte-for-byte the gcc reference"
    else
        bad "reachable: wasm32 and gcc stdout differ"
    fi
fi

# --- 8. badaddr: outside every window traps identically on both engines ---
say "badaddr: a store outside every window must trap with address and width"
if lock ./"$BUILD/x64lang" "$FIXTURES/badaddr" -o "$BUILD/badaddr.ll"; then
    ok "lifted badaddr"
else
    bad "x64lang failed on badaddr"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/badaddr.ll" "$BUILD/badaddr.native" \
        >"$BUILD/badaddr-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/badaddr.native"
else
    cat "$BUILD/badaddr-link.log"
    bad "build-wasm.sh --native failed on the lifted badaddr IR"
fi
if [ -x "$BUILD/badaddr.native" ]; then
    native_rc=0
    lock "$BUILD/badaddr.native" >"$BUILD/badaddr.native.out" \
        2>"$BUILD/badaddr.native.err" || native_rc=$?
    if [ "$native_rc" -eq 134 ]; then
        ok "native lifted badaddr exits 134"
    else
        bad "native lifted badaddr exits $native_rc, want 134"
    fi
    if [ ! -s "$BUILD/badaddr.native.out" ]; then
        ok "native lifted badaddr wrote nothing to stdout"
    else
        bad "native lifted badaddr printed $(wc -c <"$BUILD/badaddr.native.out") bytes"
    fi
    if cmp -s "$BUILD/badaddr.native.err" "$EXPECTED/badaddr.err"; then
        ok "native lifted badaddr reported: $(cat "$BUILD/badaddr.native.err")"
    else
        bad "native lifted badaddr reported: $(cat "$BUILD/badaddr.native.err")"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/badaddr" "$BUILD/badaddr.wasm" \
        >"$BUILD/badaddr-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/badaddr.wasm"
else
    cat "$BUILD/badaddr-wasm.log"
    bad "build-wasm.sh could not build badaddr.wasm"
fi
if [ -f "$BUILD/badaddr.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/badaddr.wasm" --expect-exit 134 \
            --expect-out "$EXPECTED/empty.out" \
            --expect-err-regex 'x64lang: bad guest address 0x0000000000001000 width 8' \
            --save-out "$BUILD/badaddr.wasm.out" --save-err "$BUILD/badaddr.wasm.err"; then
        ok "wasm32 lifted badaddr exits 134 with the expected diagnostic"
    else
        bad "the wasm32 badaddr leg failed"
    fi
    if [ ! -s "$BUILD/badaddr.wasm.out" ]; then
        ok "wasm32 lifted badaddr wrote nothing to stdout"
    else
        bad "wasm32 lifted badaddr printed $(wc -c <"$BUILD/badaddr.wasm.out") bytes"
    fi
    if cmp -s "$BUILD/badaddr.wasm.err" "$BUILD/badaddr.native.err"; then
        ok "native and wasm32 report the same bad-address diagnostic"
    else
        bad "native and wasm32 bad-address diagnostics differ"
    fi
fi

# --- 9. unsupported input is refused, with an address ---------------------
say "badop: an opcode outside the subset must be a hard error"
start_addr=$(nm "$FIXTURES/badop" | awk '$3=="_start"{print $1}')
if [ -n "${start_addr:-}" ]; then
    padded=$(printf '%016x' "0x$start_addr")
    if lock ./"$BUILD/x64lang" "$FIXTURES/badop" -o "$BUILD/badop.ll" \
            2>"$BUILD/badop.err"; then
        bad "x64lang accepted an unsupported opcode"
    else
        if grep -q "unsupported opcode at 0x$padded" "$BUILD/badop.err"; then
            ok "refused with the guest address 0x$padded: $(cat "$BUILD/badop.err")"
        else
            bad "error message does not name 0x$padded: $(cat "$BUILD/badop.err")"
        fi
    fi
    if [ -f "$BUILD/badop.ll" ]; then
        bad "a failed lift left $BUILD/badop.ll behind"
    else
        ok "a failed lift wrote no .ll"
    fi
else
    bad "cannot read _start from the badop fixture"
fi

# --- 10. the M1 instruction differential ---------------------------------
say "insns: the instruction differential (tests/insns.sh)"
if lock ./tests/insns.sh >"$BUILD/insns.log" 2>&1; then
    if grep -q '^PASS: insns differential$' "$BUILD/insns.log"; then
        count=$(grep -c '^ok:' "$BUILD/insns.log")
        ok "tests/insns.sh: PASS: insns differential ($count ok lines)"
    else
        bad "tests/insns.sh exited 0 without its PASS line"
    fi
else
    tail -30 "$BUILD/insns.log"
    bad "tests/insns.sh failed"
fi

# --- 11. determinism: two builds must be byte-identical -------------------
say "determinism: the same input must produce byte-identical wasm"
mkdir -p "$BUILD/det"
for w in hello multi; do
    a="$BUILD/det/$w-a.wasm"
    b="$BUILD/det/$w-b.wasm"
    if lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$a" >"$BUILD/det/$w-a.log" 2>&1 \
            && lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$b" >"$BUILD/det/$w-b.log" 2>&1; then
        if cmp -s "$a" "$b"; then
            ok "$w: two builds into different paths are byte-identical"
        else
            bad "$w: two builds into different paths differ"
        fi
        sha_a=$(sha256sum "$a" | awk '{print $1}')
        sha_b=$(sha256sum "$b" | awk '{print $1}')
        if [ "$sha_a" = "$sha_b" ]; then
            ok "$w: sha256 is $sha_a on both builds"
        else
            bad "$w: sha256 differs: $sha_a vs $sha_b"
        fi
        for f in "$a" "$b"; do
            recorded=$(awk 'NR==1 {print $1}' "$f.sha256" 2>/dev/null)
            actual=$(sha256sum "$f" | awk '{print $1}')
            if [ "$recorded" = "$actual" ]; then
                ok "$(basename "$f").sha256 records the artifact's sha256"
            else
                bad "$(basename "$f").sha256 records [$recorded], want [$actual]"
            fi
        done
    else
        bad "cannot build $w.wasm twice"
    fi
done

# --- 12. the old test-only runtime must not linger -----------------------
say "the M0 test-only runtime is gone"
for gone in tests/runtime tests/run_wasm.mjs; do
    if [ -e "$gone" ]; then
        bad "$gone still exists"
    else
        ok "$gone is deleted"
    fi
done
# Nothing in the code or test tree may reference the removed files. docs/,
# README.md and TODO.md are M1-8's remit and are reported, not failed; this
# script names the removed files in the checks above, so its own lines are not
# counted either.
stale=$(grep -RIn -e 'wasm_shim' -e 'tests/runtime/' -e 'run_wasm\.mjs' \
    --exclude-dir=.git --exclude-dir=build . 2>/dev/null \
    | grep -v '^\./tests/run\.sh:' \
    | grep -v '^\./docs/' | grep -v '^\./README\.md:' | grep -v '^\./TODO\.md:' \
    || true)
doc_refs=$(grep -RIn -e 'wasm_shim' -e 'tests/runtime/' -e 'run_wasm\.mjs' \
    docs README.md TODO.md 2>/dev/null | wc -l)
if [ -z "$stale" ]; then
    ok "no code or test file references the removed runtime"
    ok "$doc_refs documentation mention(s) remain for M1-8 to update"
else
    bad "stale references to the removed runtime:"
    printf '%s\n' "$stale"
fi

# --- 13. verdict -----------------------------------------------------------
echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: x64lang M1"
    exit 1
fi
echo "PASS: x64lang M1"
