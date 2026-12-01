#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/run.sh -- the acceptance test for M4 (M1-M4, cross-backend evidence).
#
# It builds the M1 x86-64 fixtures and the M2 DSO/main fixtures, builds the
# front end, runs the c6 unit tests, lifts the fixtures, links the lifted IR
# with the real runtime (wasm/x64_runtime.c) on native x86-64 and wasm32, and
# compares the guest's observable results: stdout bytes, exit codes and
# diagnostics. The M1 single-module legs are unchanged; the M2 legs add DSOs,
# cross-module calls, indirect control flow, dlopen/dlsym/dlclose, the SMC
# diagnostics and the linker's negative cases; the M3 legs L20-L36 then wire
# in the package surface, the public/worker APIs, Chromium parity, the caches,
# the budgets and the legacy rsp contract (docs/m3-design.md §8.1-§8.6); the
# M4 legs L37-L38 finally require the cross-backend evidence: tests/m4_cross.sh
# compares hello/sumloop on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32,
# and tests/m4_atomics.sh does the same for LOCK/xchg/mfence. A missing cross
# toolchain fails M4, it never turns into a silent skip.
# Unsupported reachable input is refused with an address; unsupported dead
# code does not block a lift. Every step is a real command on real files:
# nothing here inspects expected text that the front end did not produce.
#
#   ./tests/run.sh          # exit 0 and last line "PASS: x64lang M4"
#
# tools can be overridden: C6C=... CLANG=... GCC=... NODE=... LOCK=...
#                            X64LANG_CHROMIUM=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
# L25 uses Chromium; every other M3 leg is browser-free (§8.5). A missing
# chromium is the one skip M3 allows, but the distro path is tried before
# declaring it missing. An explicit X64LANG_CHROMIUM is never overridden.
if [ -z "${X64LANG_CHROMIUM:-}" ]; then
    X64LANG_CHROMIUM=chromium
    if ! command -v "$X64LANG_CHROMIUM" >/dev/null 2>&1 \
            && [ -x /usr/bin/chromium ]; then
        X64LANG_CHROMIUM=/usr/bin/chromium
    fi
fi
export C6C CLANG GCC NODE LOCK X64LANG_CHROMIUM

BUILD=build
FIXTURES="$BUILD/fixtures"
EXPECTED=tests/expected
# docs/m3-design.md §8.1: every temporary file lives under build/tmp, never in
# a hardcoded /tmp, so a full host /tmp cannot turn c6c's writes into short
# copies. $PWD is the repository root after the cd above.
TMPDIR="$PWD/$BUILD/tmp"
export TMPDIR
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
# skip: is for a leg the host toolchain genuinely cannot produce (no opt, no
# TLS relocation, no DT_RELR) or for a native reference the fixture design
# makes impossible (dlopen's intentionally undefined dl* symbols). It never
# hides a broken fixture or product path, and the count is printed at the end
# so a silent skip cannot grow unnoticed.
skips=0
skip() { printf 'skip: %s\n' "$*"; skips=$((skips + 1)); }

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
# npm is an M3 requirement (L20/L21 pack and import the real tarball, L30
# measures it); the M1/M2 legs do not use it.
command -v npm >/dev/null || { echo "missing npm"; exit 1; }
[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)"; exit 1; }
[ -x scripts/build-wasm.sh ] || { echo "missing scripts/build-wasm.sh"; exit 1; }

mkdir -p "$BUILD" "$FIXTURES" "$TMPDIR"

# The verdict reports how many ok: lines the whole run printed, which includes
# the evidence lines of the child harnesses (tests/run_host.mjs prints two or
# three per M1 wasm leg: the M1/M2 baseline is 172 ok lines, not 159). Tee the
# transcript under build/ so the count is exact without touching a single M1 or
# M2 assertion; fd 3 keeps the caller's stdout for the final verdict.
#
# The tee is a FIFO plus a background tee, not bash process substitution: this
# file must still parse under `sh -n`, and a redirect that dash cannot parse is
# a gate failure even though the shebang is bash.
GATE_LOG="$BUILD/gate-transcript.log"
GATE_FIFO="$BUILD/gate-transcript.fifo"
exec 3>&1
rm -f "$GATE_FIFO"
if mkfifo "$GATE_FIFO"; then
    tee "$GATE_LOG" <"$GATE_FIFO" >&3 &
    exec >"$GATE_FIFO" 2>&1
else
    # No FIFO: fall back to the log alone; the verdict still reads it back.
    exec >"$GATE_LOG" 2>&1
fi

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
# One c6c process per module, not one process over the whole import closure.
# c6c's test registry is a fixed 512-slot table (src/parse.c6: static u32
# TESTS[512]) and it silently drops every test block registered past the cap,
# so one -test over the whole import closure can evict a module's tests while
# still printing "0 failure(s)". Each per-module invocation stays far below
# 512. The passes == N check still catches truncation inside a single closure:
# the summary's N is clamped with the registry, so only the PASS lines a module
# actually printed prove how many registered tests ran.
unit_modules="types diag elf link decode ir machine lower lift hash"
unit_tests=0
unit_passes=0
unit_failed=0
unit_counts=""
unit_nmodules=0
for unit_mod in $unit_modules; do
    # Most modules live under src/x64; hash is the first top-level module.
    unit_src="src/x64/$unit_mod.c6"
    if [ "$unit_mod" = hash ]; then
        unit_src="src/hash.c6"
    fi
    unit_nmodules=$((unit_nmodules + 1))
    log="$BUILD/test-unit-$unit_mod.log"
    if lock "$C6C" -I src -test "$unit_src" >"$log" 2>&1; then
        summary=$(grep -E '^[0-9]+ test\(s\), [0-9]+ failure\(s\)$' "$log" | tail -1)
        passes=$(grep -c '^PASS:' "$log")
        if [ -n "$summary" ]; then
            ran=$(printf '%s\n' "$summary" | sed -n 's/^\([0-9]*\) test(s), .*/\1/p')
            fails=$(printf '%s\n' "$summary" \
                | sed -n 's/^[0-9]* test(s), \([0-9]*\) failure(s)$/\1/p')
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
    ok "unit tests: $unit_tests test(s) across $unit_nmodules modules, 0 failure(s) \
($unit_passes PASS lines; per-module counts:$unit_counts)"
fi

say "CLI surface"
if lock ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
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
        && lock ./"$BUILD/x64lift" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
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
syscalls=$(printf '%s\n' "$stats_line" | sed -n 's/.*syscalls=\([0-9]*\).*/\1/p')
traps=$(printf '%s\n' "$stats_line" | sed -n 's/.*traps=\([0-9]*\).*/\1/p')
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
sym_size=$(printf '%s\n' "${sym_line:-}" | awk '{print $3}')
sym_ndx=$(printf '%s\n' "${sym_line:-}" | awk '{print $7}')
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

# ===========================================================================
# M2 legs (docs/m2-design.md §11.3/§11.4). The M1 legs above are unchanged;
# every new failure also sets FAILED=1, so M2 cannot pass while M1 is red.
#
#   L2   fixtures + readelf self-checks
#   L3   main_add --lib libadd.so lifted twice: cmp + --stats modules=2
#   L4   the cross-module call shape (call @x64_m1_*_add(ptr %st))
#   L5   main_add: native / lifted-native / wasm32 all exit 42
#   L6   indirect: --lift-all, @__x64_call with two cases, three-way 42
#   L7   dlopen: --lib libadd.so, dlsym, dlclose, three-way 42
#   L8   smc_ok: --lift-all, data-driven dispatch, three-way 42
#   L9   smc_trap: a text write traps with the SMC diagnostic (no native run)
#   L10  badcall: an unknown indirect target traps with reason 4 (no native run)
#   L11  main_add without --lib: DT_NEEDED 'libadd.so' and no .ll
#   L12  main_add --lib libundef.so: module, symbol, GLOB_DAT and offset
#   L12b libtls.so: TLS is not supported in M2 (skip if no TLS relocation)
#   L12c libpacked.so: DT_RELR + relink advice (skip if no DT_RELR)
#   L12d two --lib inputs with one SONAME: two inputs claim SONAME
#   L13  two wasm builds of one M2 target: byte-identical sha256
#   L14  --version, --stats keys, --dump-symbols module prefixes
# ===========================================================================

# --- M2 L2: fixtures and their readelf self-checks -------------------------
say "M2 L2: build the M2 fixtures and self-check them with readelf"
M2FIX="$FIXTURES/m2"
M2OUT="$BUILD/m2"
lock rm -rf "$M2FIX" "$M2OUT"
lock mkdir -p "$M2FIX" "$M2OUT"
if ! command -v "$GCC" >/dev/null; then
    echo "missing gcc: the M2 fixtures need a host C compiler" >&2
    exit 1
fi

# The DSO and main-program command lines from docs/m2-design.md §11.2. The
# main flags keep dlopen/dlsym/dlclose undefined for the runtime trampolines
# and make $ORIGIN (expanded by the loader, not by this shell) find libadd.so.
M2_DSO_FLAGS="-shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs"
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,--unresolved-symbols=ignore-all"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,-rpath,\$ORIGIN -L$M2FIX"

# m2_gcc_try <output> <source> <flags before the source> <flags after it>.
# The after-source flags keep --as-needed from dropping libadd.so in main_add
# and keep the input code relocations alive under --emit-relocs.
m2_gcc_try() {
    lock "$GCC" $3 "tests/fixtures/m2/$2" $4 -o "$1"
}
m2_gcc() {
    if m2_gcc_try "$M2FIX/$1" "$2" "$3" "$4"; then
        ok "built $M2FIX/$1"
        return 0
    fi
    bad "cannot build the $2 fixture"
    return 1
}

m2_gcc libadd.so libadd.c "$M2_DSO_FLAGS" "-Wl,-soname,libadd.so" || true
m2_gcc main_add main_add.c "$M2_MAIN_FLAGS" "-Wl,--emit-relocs -ladd" || true
m2_gcc indirect indirect.c "$M2_MAIN_FLAGS" "-Wl,--emit-relocs" || true
m2_gcc dlopen dlopen.c "$M2_MAIN_FLAGS" "-Wl,-E -Wl,--emit-relocs" || true
m2_gcc smc_ok smc_ok.c "$M2_MAIN_FLAGS" "" || true
m2_gcc smc_trap smc_trap.c "$M2_MAIN_FLAGS" "" || true
m2_gcc badcall badcall.c "$M2_MAIN_FLAGS" "" || true
m2_gcc libundef.so libundef.c "$M2_DSO_FLAGS" "" || true

# The optional negative fixtures: a build failure only skips that one leg.
m2_have_libtls=0
if m2_gcc_try "$M2FIX/libtls.so" libtls.c "$M2_DSO_FLAGS" \
        "-fPIC -ftls-model=initial-exec"; then
    ok "built $M2FIX/libtls.so"
    m2_have_libtls=1
else
    skip "libtls.so: this toolchain cannot build the TLS fixture"
fi
m2_have_libpacked=0
if m2_gcc_try "$M2FIX/libpacked.so" libpacked.c "-shared -fPIC -O1" ""; then
    ok "built $M2FIX/libpacked.so"
    m2_have_libpacked=1
else
    skip "libpacked.so: this toolchain cannot build the packed-reloc fixture"
fi

# Every other leg assumes these eight files; fail once here instead of letting
# the later commands report an empty fixture in their own words.
m2_present=0
for m2_f in libadd.so main_add indirect dlopen smc_ok smc_trap badcall \
        libundef.so; do
    if [ -f "$M2FIX/$m2_f" ]; then
        m2_present=$((m2_present + 1))
    else
        bad "missing the M2 fixture $M2FIX/$m2_f"
    fi
done
if [ "$m2_present" -eq 8 ]; then
    ok "the 8 required M2 fixtures exist"
fi

# readelf_has <file> <readelf option> <extended regex>: consume readelf's whole
# output first so grep -q cannot SIGPIPE it under pipefail.
readelf_has() {
    local dump
    dump=$(readelf "$2" "$1" 2>/dev/null) || return 1
    printf '%s\n' "$dump" | grep -qE "$3"
}
m2_readelf_check() {
    if readelf_has "$M2FIX/$1" "$2" "$3"; then
        ok "readelf $2 $1: $4"
    else
        bad "readelf $2 $1 is missing $4"
    fi
}
m2_readelf_check main_add -d 'NEEDED.*libadd\.so' "DT_NEEDED libadd.so"
m2_readelf_check main_add -rW 'R_X86_64_PLT32.* add' "R_X86_64_PLT32 against add"
m2_readelf_check indirect -rW 'R_X86_64_(GLOB_DAT|64)' \
    "GLOB_DAT/64 for the function pointer"
m2_readelf_check libadd.so -d 'SONAME.*libadd\.so' "SONAME libadd.so"
m2_readelf_check libundef.so -rW 'GLOB_DAT.*undefined_here' \
    "GLOB_DAT for undefined_here"
m2_readelf_check dlopen -sW 'UND (dlopen|dlsym|dlclose)' \
    "undefined dlopen/dlsym/dlclose (the runtime trampolines bind them)"

# --- shared M2 helpers -----------------------------------------------------
m2_lift() { lock ./"$BUILD/x64lang" "$@"; }

# m2_run <executable> <tag>: save the native run's stdout and stderr and set
# m2_rc to the shell status (the exit code, or 128 + signal for a signal).
m2_rc=0
m2_run() {
    m2_rc=0
    lock "$1" >"$2.out" 2>"$2.err" || m2_rc=$?
}

# m2_wasm_run <wasm> <tag> <want-exit> <want-out> [extra run_host.mjs flags]
m2_wasm_run() {
    local wasm=$1 tag=$2 want=$3 want_out=$4
    shift 4
    if lock "$NODE" tests/run_host.mjs "$wasm" --expect-exit "$want" \
            --expect-out "$want_out" --save-out "$tag.out" --save-err "$tag.err" \
            "$@" >"$tag.host.log" 2>&1; then
        ok "wasm32 $(basename "$wasm"): exit $want and $(basename "$want_out") stdout"
        return 0
    fi
    cat "$tag.host.log"
    bad "wasm32 $(basename "$wasm"): expected exit $want / $(basename "$want_out")"
    return 1
}

# m2_build_target <native|wasm> <input> <output> [lift flags...]
m2_build_target() {
    local kind=$1 input=$2 output=$3
    shift 3
    local extra=""
    if [ "$kind" = native ]; then
        extra=--native
    fi
    if lock ./scripts/build-wasm.sh $extra "$input" "$output" "$@" \
            >"$output.log" 2>&1; then
        ok "build-wasm.sh $kind linked $(basename "$output")"
        return 0
    fi
    cat "$output.log"
    bad "build-wasm.sh $kind failed on $(basename "$input")"
    return 1
}

# --- M2 L3: a deterministic multi-module lift ------------------------------
say "M2 L3: two lifts of main_add are byte-identical and stats say modules=2"
m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    -o "$M2OUT/main_add-a.ll" --stats 2>"$M2OUT/main_add-a.stats"
m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    -o "$M2OUT/main_add-b.ll" --stats 2>"$M2OUT/main_add-b.stats"
if [ -s "$M2OUT/main_add-a.ll" ] && [ -s "$M2OUT/main_add-b.ll" ]; then
    ok "lifted main_add --lib libadd.so twice"
else
    bad "x64lang failed on main_add --lib libadd.so"
fi
if cmp -s "$M2OUT/main_add-a.ll" "$M2OUT/main_add-b.ll"; then
    ok "the two main_add .ll builds are byte-identical"
else
    bad "two main_add lifts into different paths differ"
fi
m2_stats=$(grep -E '^x64lang: stats ' "$M2OUT/main_add-a.stats" | tail -1)
m2_modules=$(printf '%s\n' "$m2_stats" | sed -n 's/.*modules=\([0-9]*\).*/\1/p')
m2_relocs=$(printf '%s\n' "$m2_stats" | sed -n 's/.*relocs=\([0-9]*\).*/\1/p')
m2_exports=$(printf '%s\n' "$m2_stats" | sed -n 's/.*exports=\([0-9]*\).*/\1/p')
m2_dispatcher=$(printf '%s\n' "$m2_stats" | sed -n 's/.*dispatcher=\([0-9]*\).*/\1/p')
if [ "${m2_modules:-0}" -eq 2 ] && [ "${m2_relocs:-0}" -gt 0 ] \
        && [ "${m2_exports:-0}" -gt 0 ] && [ "${m2_dispatcher:-0}" -gt 0 ]; then
    ok "main_add stats: $m2_stats"
else
    bad "main_add stats are not modules=2 with non-zero relocs/exports: \
${m2_stats:-<missing>}"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$M2OUT/main_add-a.ll" \
            2>"$M2OUT/main_add-verify.log"; then
        ok "opt -passes=verify accepts the multi-module main_add.ll"
    else
        cat "$M2OUT/main_add-verify.log"
        bad "the multi-module main_add.ll does not verify"
    fi
else
    skip "opt is not installed: cannot verify the multi-module .ll"
fi

# --- M2 L4: the cross-module call shape ------------------------------------
say "M2 L4: the multi-module IR calls libadd.so's add through the M2 shape"
m2_calls=$(grep -cE 'call void @x64_m1_.*_add\(ptr %st\)' \
    "$M2OUT/main_add-a.ll" 2>/dev/null || true)
if [ "${m2_calls:-0}" -ge 1 ]; then
    ok "the IR has $m2_calls cross-module call(s): \
call void @x64_m1_*_add(ptr %st)"
else
    bad "the IR has no 'call void @x64_m1_*_add(ptr %st)'"
fi

# --- M2 L5: main_add, three ways -------------------------------------------
say "M2 L5: main_add runs natively, lifted natively and on wasm32"
m2_want=$(cat "$EXPECTED/m2/main_add.exit")
m2_run "$M2FIX/main_add" "$M2OUT/main_add.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/main_add.gcc.out" "$EXPECTED/empty.out"; then
    ok "native main_add: exit $m2_rc and empty stdout"
else
    bad "native main_add: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2FIX/main_add" "$M2OUT/main_add.native" \
        --lib "$M2FIX/libadd.so" && [ -x "$M2OUT/main_add.native" ]; then
    m2_run "$M2OUT/main_add.native" "$M2OUT/main_add.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/main_add.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native main_add: exit $m2_rc and empty stdout"
    else
        bad "lifted-native main_add: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2FIX/main_add" "$M2OUT/main_add.wasm" \
        --lib "$M2FIX/libadd.so"; then
    m2_wasm_run "$M2OUT/main_add.wasm" "$M2OUT/main_add.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L6: indirect calls through @__x64_call -----------------------------
say "M2 L6: indirect calls dispatch to a lifted function"
if m2_lift "$M2FIX/indirect" --lift-all -o "$M2OUT/indirect.ll" --stats \
        2>"$M2OUT/indirect.stats" && [ -s "$M2OUT/indirect.ll" ]; then
    ok "lifted indirect with --lift-all"
else
    bad "x64lang failed on indirect --lift-all: $(tail -1 "$M2OUT/indirect.stats")"
fi
if grep -q '@__x64_call' "$M2OUT/indirect.ll" 2>/dev/null; then
    ok "the indirect IR defines @__x64_call"
else
    bad "the indirect IR has no @__x64_call"
fi
m2_cases=$(grep -cE '^ *i64 [0-9]+, label %c[0-9]+' \
    "$M2OUT/indirect.ll" 2>/dev/null || true)
if [ "${m2_cases:-0}" -ge 2 ]; then
    ok "the dispatcher has $m2_cases indirect-call case(s)"
else
    bad "the dispatcher has ${m2_cases:-0} case(s), want at least 2"
fi
m2_want=$(cat "$EXPECTED/m2/indirect.exit")
m2_run "$M2FIX/indirect" "$M2OUT/indirect.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/indirect.gcc.out" "$EXPECTED/empty.out"; then
    ok "native indirect: exit $m2_rc and empty stdout"
else
    bad "native indirect: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2OUT/indirect.ll" "$M2OUT/indirect.native" \
        && [ -x "$M2OUT/indirect.native" ]; then
    m2_run "$M2OUT/indirect.native" "$M2OUT/indirect.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/indirect.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native indirect: exit $m2_rc and empty stdout"
    else
        bad "lifted-native indirect: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2OUT/indirect.ll" "$M2OUT/indirect.wasm"; then
    m2_wasm_run "$M2OUT/indirect.wasm" "$M2OUT/indirect.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L7: dlopen / dlsym / dlclose through the runtime -------------------
say "M2 L7: dlopen/dlsym/dlclose resolve the preloaded libadd.so"
m2_want=$(cat "$EXPECTED/m2/dlopen.exit")
m2_run "$M2FIX/dlopen" "$M2OUT/dlopen.gcc"
if [ "$m2_rc" -eq "$m2_want" ]; then
    ok "native dlopen: exit $m2_rc and empty stdout"
else
    # The fixture keeps dl* undefined (the runtime binds them); the host
    # loader cannot, so there is no honest native reference for this leg.
    skip "dlopen has no native reference on this host (status $m2_rc: \
$(head -1 "$M2OUT/dlopen.gcc.err"))"
fi
if m2_build_target native "$M2FIX/dlopen" "$M2OUT/dlopen.native" \
        --lib "$M2FIX/libadd.so" && [ -x "$M2OUT/dlopen.native" ]; then
    m2_run "$M2OUT/dlopen.native" "$M2OUT/dlopen.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/dlopen.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native dlopen: exit $m2_rc and empty stdout"
    else
        bad "lifted-native dlopen: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2FIX/dlopen" "$M2OUT/dlopen.wasm" \
        --lib "$M2FIX/libadd.so"; then
    m2_wasm_run "$M2OUT/dlopen.wasm" "$M2OUT/dlopen.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L8: data-driven dispatch (the supported half of SMC) --------------
say "M2 L8: smc_ok rewrites a function pointer table and dispatches"
if m2_lift "$M2FIX/smc_ok" --lift-all -o "$M2OUT/smc_ok.ll" --stats \
        2>"$M2OUT/smc_ok.stats" && [ -s "$M2OUT/smc_ok.ll" ]; then
    ok "lifted smc_ok with --lift-all"
else
    bad "x64lang failed on smc_ok --lift-all: $(tail -1 "$M2OUT/smc_ok.stats")"
fi
m2_want=$(cat "$EXPECTED/m2/smc_ok.exit")
m2_run "$M2FIX/smc_ok" "$M2OUT/smc_ok.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/smc_ok.gcc.out" "$EXPECTED/empty.out"; then
    ok "native smc_ok: exit $m2_rc and empty stdout"
else
    bad "native smc_ok: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2OUT/smc_ok.ll" "$M2OUT/smc_ok.native" \
        && [ -x "$M2OUT/smc_ok.native" ]; then
    m2_run "$M2OUT/smc_ok.native" "$M2OUT/smc_ok.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/smc_ok.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native smc_ok: exit $m2_rc and empty stdout"
    else
        bad "lifted-native smc_ok: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2OUT/smc_ok.ll" "$M2OUT/smc_ok.wasm"; then
    m2_wasm_run "$M2OUT/smc_ok.wasm" "$M2OUT/smc_ok.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L9: a text write is the SMC diagnostic, not a native signal -------
say "M2 L9: a self-modifying write traps with the SMC diagnostic"
if m2_lift "$M2FIX/smc_trap" -o "$M2OUT/smc_trap.ll" --stats \
        2>"$M2OUT/smc_trap.stats" && [ -s "$M2OUT/smc_trap.ll" ]; then
    ok "lifted smc_trap"
else
    bad "x64lang failed on smc_trap: $(tail -1 "$M2OUT/smc_trap.stats")"
fi
if m2_build_target native "$M2OUT/smc_trap.ll" "$M2OUT/smc_trap.native" \
        && [ -x "$M2OUT/smc_trap.native" ]; then
    m2_run "$M2OUT/smc_trap.native" "$M2OUT/smc_trap.native"
    if [ "$m2_rc" -eq 132 ] \
            && grep -q 'self-modifying code at 0x' "$M2OUT/smc_trap.native.err"; then
        ok "lifted-native smc_trap: exit $m2_rc and \
$(head -1 "$M2OUT/smc_trap.native.err")"
    else
        bad "lifted-native smc_trap: exit $m2_rc (want 132) or no SMC diagnostic: \
$(head -1 "$M2OUT/smc_trap.native.err")"
    fi
fi
if m2_build_target wasm "$M2OUT/smc_trap.ll" "$M2OUT/smc_trap.wasm"; then
    m2_wasm_run "$M2OUT/smc_trap.wasm" "$M2OUT/smc_trap.wasm" 132 \
        "$EXPECTED/empty.out" --expect-err-regex 'self-modifying code at 0x'
    if [ -s "$M2OUT/smc_trap.wasm.err" ]; then
        ok "wasm32 smc_trap diagnostic: $(head -1 "$M2OUT/smc_trap.wasm.err")"
    fi
fi

# --- M2 L10: an unknown indirect target is reason 4 ------------------------
say "M2 L10: an unknown indirect target traps with reason 4"
m2_run "$M2FIX/badcall" "$M2OUT/badcall.gcc"
ok "native badcall status $m2_rc (SIGSEGV; not a lifted reference)"
if m2_lift "$M2FIX/badcall" -o "$M2OUT/badcall.ll" --stats \
        2>"$M2OUT/badcall.stats" && [ -s "$M2OUT/badcall.ll" ]; then
    ok "lifted badcall"
else
    bad "x64lang failed on badcall: $(tail -1 "$M2OUT/badcall.stats")"
fi
if m2_build_target native "$M2OUT/badcall.ll" "$M2OUT/badcall.native" \
        && [ -x "$M2OUT/badcall.native" ]; then
    m2_run "$M2OUT/badcall.native" "$M2OUT/badcall.native"
    if [ "$m2_rc" -eq 132 ] \
            && grep -qE 'guest trap at 0x[0-9a-f]+ reason 4' \
                "$M2OUT/badcall.native.err"; then
        ok "lifted-native badcall: exit $m2_rc and \
$(head -1 "$M2OUT/badcall.native.err")"
    else
        bad "lifted-native badcall: exit $m2_rc (want 132) or no 'reason 4': \
$(head -1 "$M2OUT/badcall.native.err")"
    fi
fi
if m2_build_target wasm "$M2OUT/badcall.ll" "$M2OUT/badcall.wasm"; then
    m2_wasm_run "$M2OUT/badcall.wasm" "$M2OUT/badcall.wasm" 132 \
        "$EXPECTED/empty.out" --expect-err-regex 'guest trap at 0x[0-9a-f]+ reason 4'
    if [ -s "$M2OUT/badcall.wasm.err" ]; then
        ok "wasm32 badcall diagnostic: $(head -1 "$M2OUT/badcall.wasm.err")"
    fi
fi

# --- M2 L11: a missing DT_NEEDED is a lift-time error ----------------------
say "M2 L11: main_add without --lib reports its missing DT_NEEDED"
m2_iso="$M2OUT/isolated"
lock rm -rf "$m2_iso"
lock mkdir -p "$m2_iso"
cp "$M2FIX/main_add" "$m2_iso/main_add"
rm -f "$m2_iso/main_add.ll"
# The copy lives in a fresh empty directory: the §2.3 $ORIGIN/module-dir
# fallback would otherwise find the co-located libadd.so in build/fixtures/m2.
if m2_lift "$m2_iso/main_add" -o "$m2_iso/main_add.ll" 2>"$m2_iso/main_add.err"; then
    bad "x64lang accepted main_add without its DT_NEEDED libadd.so"
else
    if grep -q "DT_NEEDED 'libadd.so'" "$m2_iso/main_add.err"; then
        ok "refused: $(cat "$m2_iso/main_add.err")"
    else
        bad "the missing-DT_NEEDED error does not name libadd.so: \
$(cat "$m2_iso/main_add.err")"
    fi
    if [ -e "$m2_iso/main_add.ll" ]; then
        bad "a failed lift left $m2_iso/main_add.ll behind"
    else
        ok "the failed lift wrote no .ll"
    fi
fi

# --- M2 L12: an undefined symbol names module, symbol, type and offset ----
say "M2 L12: main_add --lib libundef.so reports the undefined GLOB_DAT"
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libundef.so" \
        --lib "$M2FIX/libadd.so" -o "$M2OUT/libundef.ll" 2>"$M2OUT/libundef.err"; then
    bad "x64lang accepted libundef.so's undefined_here reference"
else
    ok "refused: $(cat "$M2OUT/libundef.err")"
    for m2_need in 'libundef\.so' 'undefined_here' 'GLOB_DAT' '0x[0-9a-f]{16}'; do
        if grep -qE "$m2_need" "$M2OUT/libundef.err"; then
            ok "the libundef error contains /$m2_need/"
        else
            bad "the libundef error does not contain /$m2_need/"
        fi
    done
    if [ -e "$M2OUT/libundef.ll" ]; then
        bad "a failed libundef lift left $M2OUT/libundef.ll behind"
    else
        ok "the failed libundef lift wrote no .ll"
    fi
fi

# --- M2 L12b: TLS relocations are rejected, if the toolchain emits them ---
say "M2 L12b: a TLS relocation is refused with the documented message"
if [ "$m2_have_libtls" -eq 1 ] \
        && readelf_has "$M2FIX/libtls.so" -rW \
            'R_X86_64_(TLSGD|TLSLD|DTPMOD64|DTPOFF|TPOFF|TLSDESC)'; then
    if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libtls.so" \
            --lib "$M2FIX/libadd.so" -o "$M2OUT/libtls.ll" \
            2>"$M2OUT/libtls.err"; then
        bad "x64lang accepted libtls.so's TLS relocation"
    elif grep -q 'TLS is not supported in M2' "$M2OUT/libtls.err"; then
        ok "refused: $(cat "$M2OUT/libtls.err")"
    else
        bad "the TLS error is not the documented one: $(cat "$M2OUT/libtls.err")"
    fi
else
    skip "libtls.so: this toolchain emitted no TLS relocation"
fi

# --- M2 L12c: DT_RELR is rejected, if the toolchain can emit it -----------
say "M2 L12c: a packed-relative relocation is refused with relink advice"
m2_packed=""
if [ "$m2_have_libpacked" -eq 1 ] \
        && readelf_has "$M2FIX/libpacked.so" -d 'RELR'; then
    m2_packed="$M2FIX/libpacked.so"
else
    # The §11.2 build deliberately omits -z pack-relative-relocs, and this
    # binutils keeps a plain .rela.dyn for it. Probe once with the explicit
    # flag so the negative leg is live where the toolchain supports DT_RELR;
    # a toolchain that cannot emit it still skips rather than fails.
    if m2_gcc_try "$M2OUT/libpacked-relr.so" libpacked.c \
            "-shared -fPIC -O1 -Wl,-z,pack-relative-relocs" "" \
            >"$M2OUT/libpacked-probe.log" 2>&1 \
            && readelf_has "$M2OUT/libpacked-relr.so" -d 'RELR'; then
        m2_packed="$M2OUT/libpacked-relr.so"
        ok "rebuilt libpacked.c with -z pack-relative-relocs: DT_RELR present"
    fi
fi
if [ -n "$m2_packed" ]; then
    if m2_lift "$M2FIX/main_add" --lib "$m2_packed" \
            --lib "$M2FIX/libadd.so" -o "$M2OUT/libpacked.ll" \
            2>"$M2OUT/libpacked.err"; then
        bad "x64lang accepted $m2_packed's DT_RELR"
    elif grep -q 'DT_RELR' "$M2OUT/libpacked.err" \
            && grep -q 'nopack-relative-relocs' "$M2OUT/libpacked.err"; then
        ok "refused: $(cat "$M2OUT/libpacked.err")"
    else
        bad "the DT_RELR error lacks the relink advice: $(cat "$M2OUT/libpacked.err")"
    fi
else
    skip "libpacked.so: this toolchain emitted no DT_RELR"
fi

# --- M2 L12d: two --lib inputs claiming one SONAME -------------------------
say "M2 L12d: two --lib inputs may not claim the same SONAME"
m2_dup="$M2OUT/dup"
lock rm -rf "$m2_dup"
lock mkdir -p "$m2_dup"
cp "$M2FIX/libadd.so" "$m2_dup/libadd.so"
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
        --lib "$m2_dup/libadd.so" -o "$M2OUT/dup.ll" 2>"$M2OUT/dup.err"; then
    bad "x64lang accepted two inputs with the SONAME libadd.so"
else
    if grep -q 'two inputs claim SONAME' "$M2OUT/dup.err" \
            && grep -q "libadd\.so" "$M2OUT/dup.err"; then
        ok "refused: $(cat "$M2OUT/dup.err")"
    else
        bad "the duplicate-SONAME error is wrong: $(cat "$M2OUT/dup.err")"
    fi
fi

# --- M2 L13: a deterministic wasm build ------------------------------------
say "M2 L13: two wasm builds of one M2 target are byte-identical"
lock mkdir -p "$M2OUT/det"
if m2_build_target wasm "$M2FIX/main_add" "$M2OUT/det/main_add-a.wasm" \
        --lib "$M2FIX/libadd.so" \
        && m2_build_target wasm "$M2FIX/main_add" "$M2OUT/det/main_add-b.wasm" \
            --lib "$M2FIX/libadd.so"; then
    if cmp -s "$M2OUT/det/main_add-a.wasm" "$M2OUT/det/main_add-b.wasm"; then
        ok "two main_add.wasm builds into different paths are byte-identical"
    else
        bad "two main_add.wasm builds into different paths differ"
    fi
    m2_sha_a=$(sha256sum "$M2OUT/det/main_add-a.wasm" | awk '{print $1}')
    m2_sha_b=$(sha256sum "$M2OUT/det/main_add-b.wasm" | awk '{print $1}')
    if [ "$m2_sha_a" = "$m2_sha_b" ]; then
        ok "the M2 wasm sha256 is $m2_sha_a on both builds"
    else
        bad "the M2 wasm sha256 differs: $m2_sha_a vs $m2_sha_b"
    fi
    for m2_f in "$M2OUT/det/main_add-a.wasm" "$M2OUT/det/main_add-b.wasm"; do
        m2_recorded=$(awk 'NR==1 {print $1}' "$m2_f.sha256" 2>/dev/null)
        m2_actual=$(sha256sum "$m2_f" | awk '{print $1}')
        if [ "$m2_recorded" = "$m2_actual" ]; then
            ok "$(basename "$m2_f").sha256 records the artifact's sha256"
        else
            bad "$(basename "$m2_f").sha256 records [$m2_recorded], \
want [$m2_actual]"
        fi
    done
fi

# --- M2 L14: the CLI surface ----------------------------------------------
say "M2 L14: the M2 CLI surface"
if lock ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
    ok "--version prints x64lang 0.4.0-m3"
else
    bad "--version is not x64lang 0.4.0-m3"
fi
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
        -o "$M2OUT/cli.ll" --stats 2>"$M2OUT/cli.stats" \
        && grep -qE 'modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+ dispatcher=[0-9]+' \
            "$M2OUT/cli.stats"; then
    ok "--stats has the M2 keys: \
$(grep -E '^x64lang: stats ' "$M2OUT/cli.stats" | tail -1)"
else
    bad "--stats is missing modules/relocs/exports/dispatcher"
fi
m2_dump=$(lock ./"$BUILD/x64lang" "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    --dump-symbols 2>/dev/null)
if printf '%s\n' "$m2_dump" | grep -q '^\[main_add\] ' \
        && printf '%s\n' "$m2_dump" | grep -q '^\[libadd\.so\] '; then
    ok "--dump-symbols prefixes both modules with [main_add] and [libadd.so]"
else
    bad "--dump-symbols does not carry the per-module prefixes"
fi

# ===========================================================================
# M3 legs (docs/m3-design.md §8.1-§8.6, §10 M3-A). The M1 legs above are
# unchanged and the M2 legs above are unchanged: every new failure also sets
# FAILED=1, so M3 cannot pass while M1 or M2 is red.
#
#   L20  npm pack twice: byte-identical tarball with no src/tests/docs
#   L21  unpack into node_modules: import 'x64lang/api' and 'x64lang'
#   L22  m3_api.sh: the main-thread API surface
#   L23  m3_args.sh: the native / process / legacy initial stack
#   L24  m3_worker.sh: the Node Worker protocol
#   L25  m3_chromium.sh: Chromium Worker parity (missing browser is a skip)
#   L26  m3_panel.sh: structured badcall / smc trap records
#   L27  m3_panel.sh: the lift-time badop adds only " in <symbol>"
#   L28  m3_notice.sh: --notice / --help / --version and NOTICE sync
#   L29  m3_cache.sh + m3_wasm_cache.sh: the lift and wasm caches
#   L30  budget.mjs: the §7.8 size and cold-start budgets
#   L31  ABI mismatch is readable and an M2-era IR still runs
#   L32  determinism: identical bytes, status and truncation across runs
#   L33  negative argv and sink inputs fail closed
#   L34  dispose / AbortSignal / timeoutMs leave no pending work
#   L35  package fields + LICENSE / NOTICE
#   L36  legacy rsp == 140737480032256 and native argc == 1
# ===========================================================================
M12_SKIPS=$skips
M3LOG="$BUILD/m3-gate"
lock rm -rf "$M3LOG"
lock mkdir -p "$M3LOG"

# m3_narrow <leg> <script> <pass-line>: run one narrow M3 acceptance script
# under the inherited flock, assert its exact PASS line, and count the ok/skip
# lines it printed. The log stays under build/m3-gate; a failure dumps its
# tail. A script that exits 0 without its PASS line is a failure, never a pass.
m3_narrow() {
    local leg=$1 script=$2 pass=$3
    local log="$M3LOG/L$leg-$(basename "$script" .sh).log"
    local nskips
    if lock ./"$script" >"$log" 2>&1; then
        if ! grep -qx "$pass" "$log"; then
            bad "L$leg $script exited 0 without '$pass' (log: $log)"
            return 1
        fi
        ok "L$leg $script: $pass ($(grep -c '^ok:' "$log") ok lines)"
        # The narrow scripts own their optional skip rules; surface and count
        # them so the final "N ok, M skip" cannot hide one (§8.6).
        nskips=$(grep -c '^skip:' "$log" || true)
        if [ "${nskips:-0}" -gt 0 ]; then
            grep '^skip:' "$log"
            skips=$((skips + nskips))
        fi
        return 0
    fi
    tail -40 "$log"
    bad "L$leg $script failed (log: $log)"
    return 1
}

# m3_evidence <leg> <description> <log> <exact line>: assert one line that the
# narrow harness printed. m3_api and m3_stream keep their per-check output in
# their WORK log rather than the script's stdout, so the gate reads the same
# evidence file the narrow test wrote; no assertion is synthesised here.
m3_evidence() {
    local leg=$1 what=$2 log=$3 line=$4
    if grep -Fqx -- "$line" "$log" 2>/dev/null; then
        ok "L$leg $what: ${line#ok: }"
    else
        bad "L$leg $what: missing '$line' in $log"
    fi
}

# --- L20: reproducible tarball with no sources -----------------------------
say "M3 L20: npm pack twice is byte-identical and ships no src/tests/docs"
M3_PACK_A="$M3LOG/pack-a"
M3_PACK_B="$M3LOG/pack-b"
mkdir -p "$M3_PACK_A" "$M3_PACK_B"

# m3_npm_pack <destination>: the same offline, script-free pack that
# tests/budget.mjs performs. The cache is pinned under $TMPDIR, so no
# user-home state is read and no network is available.
m3_npm_pack() {
    lock env npm_config_cache="$TMPDIR/npm-cache" \
        npm_config_offline=true npm_config_prefer_offline=true \
        npm_config_audit=false npm_config_fund=false \
        npm_config_update_notifier=false npm_config_loglevel=error \
        npm pack --json --pack-destination "$1" --ignore-scripts
}
m3_tgz_a=""
m3_tgz_b=""
if m3_npm_pack "$M3_PACK_A" >"$M3LOG/pack-a.json" 2>"$M3LOG/pack-a.err"; then
    m3_tgz_a=$(find "$M3_PACK_A" -maxdepth 1 -name '*.tgz' -print -quit)
    if [ -n "$m3_tgz_a" ]; then
        ok "L20 the first npm pack produced $(basename "$m3_tgz_a")"
    else
        bad "L20 the first npm pack produced no tarball"
    fi
else
    cat "$M3LOG/pack-a.err"
    bad "L20 the first npm pack failed"
fi
if m3_npm_pack "$M3_PACK_B" >"$M3LOG/pack-b.json" 2>"$M3LOG/pack-b.err"; then
    m3_tgz_b=$(find "$M3_PACK_B" -maxdepth 1 -name '*.tgz' -print -quit)
    if [ -n "$m3_tgz_b" ]; then
        ok "L20 the second npm pack produced $(basename "$m3_tgz_b")"
    else
        bad "L20 the second npm pack produced no tarball"
    fi
else
    cat "$M3LOG/pack-b.err"
    bad "L20 the second npm pack failed"
fi
if [ -n "$m3_tgz_a" ] && [ -n "$m3_tgz_b" ]; then
    if cmp -s "$m3_tgz_a" "$m3_tgz_b"; then
        ok "L20 two packs are byte-identical ($(stat -c %s "$m3_tgz_a") bytes)"
    else
        bad "L20 two packs into different directories differ"
    fi
    m3_sha_a=$(sha256sum "$m3_tgz_a" | awk '{print $1}')
    m3_sha_b=$(sha256sum "$m3_tgz_b" | awk '{print $1}')
    if [ "$m3_sha_a" = "$m3_sha_b" ]; then
        ok "L20 the tarball sha256 is $m3_sha_a on both packs"
    else
        bad "L20 the tarball sha256 differs: $m3_sha_a vs $m3_sha_b"
    fi
    if tar -tzf "$m3_tgz_a" >"$M3LOG/tar-list.txt" 2>"$M3LOG/tar.err"; then
        if grep -qE '^package/(src|tests|docs|scripts|build)/' \
                "$M3LOG/tar-list.txt"; then
            grep -nE '^package/(src|tests|docs|scripts|build)/' \
                "$M3LOG/tar-list.txt" | head -5
            bad "L20 the tarball ships a source/test/doc tree"
        else
            ok "L20 the tarball ships no src/, tests/, docs/, scripts/ or build/"
        fi
        if grep -q 'node_modules' "$M3LOG/tar-list.txt"; then
            bad "L20 the tarball leaks node_modules"
        else
            ok "L20 the tarball has no node_modules member"
        fi
        m3_missing=""
        for m3_member in package/package.json package/js/api.mjs package/LICENSE \
                package/NOTICE wasm/x64_runtime.c; do
            case "$m3_member" in
            wasm/*) m3_member="package/$m3_member" ;;
            esac
            grep -Fqx "$m3_member" "$M3LOG/tar-list.txt" \
                || m3_missing="$m3_missing $m3_member"
        done
        if [ -z "$m3_missing" ]; then
            ok "L20 the tarball carries package.json, js/api.mjs, LICENSE, NOTICE and the runtime"
        else
            bad "L20 the tarball is missing:$m3_missing"
        fi
    else
        cat "$M3LOG/tar.err"
        bad "L20 tar -tzf cannot list the tarball"
    fi
else
    bad "L20 cannot compare the tarballs: a pack is missing"
fi

# --- L21: the packed package imports with zero dependencies -----------------
say "M3 L21: the tarball imports as a zero-dependency package"
M3_PKG="$M3LOG/pkg"
if [ -n "$m3_tgz_a" ]; then
    rm -rf "$M3_PKG"
    mkdir -p "$M3_PKG/node_modules"
    if tar -xzf "$m3_tgz_a" -C "$M3_PKG/node_modules" \
            && mv "$M3_PKG/node_modules/package" "$M3_PKG/node_modules/x64lang"; then
        ok "L21 extracted the tarball into a temporary node_modules/x64lang"
    else
        bad "L21 cannot extract the tarball into node_modules/x64lang"
    fi
    cat >"$M3_PKG/check_imports.mjs" <<'PACKAGE_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L21: import the packed package the way a user
 * does (docs/m3-design.md §3.1-§3.3, §8.4 L21). */
import { readFileSync, readdirSync } from 'node:fs';

import * as api from 'x64lang/api';
import * as root from 'x64lang';

const WANTED = {
    createRuntime: 'function',
    createWorkerRuntime: 'function',
    createNodeWorkerFactory: 'function',
    createBrowserWorkerFactory: 'function',
    workerUrl: 'object',
    X64Exit: 'function',
    X64TrapError: 'function',
    X64HostError: 'function',
};
let failed = 0;

function check(condition, text) {
    if (condition) {
        console.log(`check: ${text}`);
    } else {
        console.error(`FAIL: ${text}`);
        failed += 1;
    }
}

for (const [label, exports] of [['x64lang/api', api], ['x64lang', root]]) {
    for (const [name, kind] of Object.entries(WANTED))
        check(typeof exports[name] === kind, `${label} exports ${name} (${kind})`);
}
check(root.createRuntime === api.createRuntime,
    'the root and /api entries share one createRuntime');
const pkg = JSON.parse(readFileSync(
    new URL('./node_modules/x64lang/package.json', import.meta.url), 'utf8'));
check(pkg.dependencies !== undefined && Object.keys(pkg.dependencies).length === 0,
    'the packed package declares zero runtime dependencies');
check(pkg.devDependencies !== undefined
    && Object.keys(pkg.devDependencies).length === 0,
    'the packed package declares zero dev dependencies');
let nested = [];
try {
    nested = readdirSync(new URL('./node_modules/x64lang/node_modules',
        import.meta.url));
} catch {
    nested = [];
}
check(nested.length === 0, 'the packed package carries no nested node_modules');
if (failed !== 0)
    process.exit(1);
console.log('PASS: package imports');
PACKAGE_MJS_EOF
    if lock "$NODE" "$M3_PKG/check_imports.mjs" >"$M3LOG/L21-imports.log" 2>&1 \
            && grep -qx 'PASS: package imports' "$M3LOG/L21-imports.log"; then
        ok "L21 import('x64lang/api') and import('x64lang') expose the documented surface"
    else
        cat "$M3LOG/L21-imports.log"
        bad "L21 the packed package does not import"
    fi
else
    bad "L21 no tarball from L20 to import"
fi

# --- L22: the main-thread API and streaming --------------------------------
# m3_stream.sh is the M3-4 half of the same API card; its harness log is the
# evidence L32/L33/L34 assert below.
say "M3 L22: the main-thread API and streaming"
m3_narrow 22 tests/m3_api.sh 'PASS: m3 api'
m3_narrow 22 tests/m3_stream.sh 'PASS: m3 stream'

# --- L23: the native / process / legacy initial stack ----------------------
say "M3 L23: the initial stack (native / process / legacy)"
m3_narrow 23 tests/m3_args.sh 'PASS: m3 args'

# --- L24: the Node Worker protocol -----------------------------------------
say "M3 L24: the Node Worker protocol"
m3_narrow 24 tests/m3_worker.sh 'PASS: m3 worker'

# --- L25: Chromium Worker parity (the one allowed M3 skip) -----------------
say "M3 L25: Chromium Worker parity"
M3_CHROMIUM_LOG="$M3LOG/L25-m3_chromium.log"
if command -v "$X64LANG_CHROMIUM" >/dev/null 2>&1; then
    m3_have_chromium=1
else
    m3_have_chromium=0
fi
# Chromium keeps its process-singleton socket in $TMPDIR, and Linux caps
# sun_path at 107 bytes. In a deep worktree the gate's $TMPDIR plus Chromium's
# ~45-byte ".org.chromium.Chromium.XXXXXX/SingletonSocket" suffix exceeds that,
# and every launch dies with SIGTRAP before DevToolsActivePort. $TMPDIR exists
# for c6c's file writes (§8.1), not for the browser, so only when the path is
# too long unset it for this leg and let Chromium use the host default. The
# shared checkout's shorter path keeps $TMPDIR.
m3_chromium_cmd="./tests/m3_chromium.sh"
if [ $(( ${#TMPDIR} + 45 )) -gt 107 ]; then
    m3_chromium_cmd="env -u TMPDIR ./tests/m3_chromium.sh"
fi
if lock $m3_chromium_cmd >"$M3_CHROMIUM_LOG" 2>&1; then
    if ! grep -qx 'PASS: m3 chromium' "$M3_CHROMIUM_LOG"; then
        bad "L25 tests/m3_chromium.sh exited 0 without 'PASS: m3 chromium'"
    elif [ "$m3_have_chromium" -eq 0 ]; then
        # §8.5: a genuinely missing browser is a counted skip, not a pass.
        skip "L25 Chromium is not installed ($X64LANG_CHROMIUM); \
the offline server checks passed"
    elif grep -q '^skip: chromium not found' "$M3_CHROMIUM_LOG"; then
        bad "L25 Chromium is on PATH but the parity leg skipped it"
    else
        ok "L25 tests/m3_chromium.sh: PASS: m3 chromium \
($(grep -c '^ok:' "$M3_CHROMIUM_LOG") ok lines)"
        m3_evidence 25 "Chromium parity" "$M3_CHROMIUM_LOG" \
            'ok: the Chromium Worker result is byte-identical to Node'
    fi
else
    tail -40 "$M3_CHROMIUM_LOG"
    bad "L25 tests/m3_chromium.sh failed (present but broken is a failure)"
fi

# --- L26: structured trap records ------------------------------------------
say "M3 L26: structured badcall / smc trap records"
m3_narrow 26 tests/m3_panel.sh 'PASS: m3 panel'
m3_evidence 26 "badcall reason" "$M3LOG/L26-m3_panel.log" \
    'ok: where is 0xdeadbeef'
m3_evidence 26 "record kind" "$M3LOG/L26-m3_panel.log" \
    'ok: the record kind is trap'
m3_evidence 26 "smc panel" "$M3LOG/L26-m3_panel.log" \
    'ok: the panel has the write line and exit 132'

# --- L27: lift-time badop appends the symbol -------------------------------
say "M3 L27: lift-time badop appends ' in <symbol>'"
m3_evidence 27 "badop symbol" "$M3LOG/L26-m3_panel.log" \
    'ok: the appended symbol is _start'
m3_evidence 27 "badop bytes" "$M3LOG/L26-m3_panel.log" \
    'ok: the unsupported byte list is still [06]'
m3_evidence 27 "badop text" "$M3LOG/L26-m3_panel.log" \
    "ok: the error is byte-identical to the M1 line plus ' in _start'"

# --- L28: the notice / help / version surface ------------------------------
say "M3 L28: --notice / --help / --version"
m3_narrow 28 tests/m3_notice.sh 'PASS: m3 notice'

# --- L29: the lift cache and the Node wasm cache ---------------------------
say "M3 L29: the lift cache and the Node wasm cache"
m3_narrow 29 tests/m3_cache.sh 'PASS: m3 cache'
m3_narrow 29 tests/m3_wasm_cache.sh 'PASS: m3 wasm cache'

# --- L30: the §7.8 budgets -------------------------------------------------
say "M3 L30: the §7.8 size and cold-start budgets"
if lock "$NODE" tests/budget.mjs "$PWD" "$PWD/$BUILD" \
        >"$M3LOG/L30-budget.log" 2>&1 \
        && grep -qx 'PASS: m3 budget' "$M3LOG/L30-budget.log"; then
    ok "L30 tests/budget.mjs: PASS: m3 budget \
($(grep -c '^ok:' "$M3LOG/L30-budget.log") budget checks)"
else
    tail -40 "$M3LOG/L30-budget.log"
    bad "L30 tests/budget.mjs failed or lost its PASS line"
fi

# --- L31: An ABI mismatch is readable and an M2-era IR still runs ----------
say "M3 L31: an ABI mismatch is readable and an M2-era IR still runs"
m3_evidence 31 "M2-era IR" "$M3LOG/L26-m3_panel.log" \
    'ok: the M2-era wasm still runs and exits 0'
m3_evidence 31 "M2-era stdout" "$M3LOG/L26-m3_panel.log" \
    'ok: the M2-era wasm stdout is unchanged'
m3_evidence 31 "runtime ABI" "$M3LOG/L26-m3_panel.log" \
    'ok: the M3 runtime still reports ABI 3'
cat >"$M3LOG/abi3.c" <<'ABI3_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L31: program ABI 3 against runtime ABI 2. */
int x64_program_abi(void) { return 3; }
int x64_runtime_abi(void) { return 2; }
int _start(void) { return 0; }
ABI3_C_EOF
m3_abi_ready=0
if lock "$CLANG" --target=wasm32 -O1 -nostdlib -Wl,--no-entry \
        -Wl,--export=_start -Wl,--export=x64_program_abi \
        -Wl,--export=x64_runtime_abi -Wl,--export-memory \
        "$M3LOG/abi3.c" -o "$M3LOG/abi3.wasm" \
        >"$M3LOG/abi3-build.log" 2>&1; then
    ok "L31 built the program-ABI-3 / runtime-ABI-2 wasm"
    m3_abi_ready=1
else
    cat "$M3LOG/abi3-build.log"
    bad "L31 cannot build the ABI-mismatch wasm"
fi
cat >"$M3LOG/L31-abi.mjs" <<'ABI_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L31: drive the ABI gate in js/core.mjs. */
import { readFileSync } from 'node:fs';

import { createRuntime, X64HostError } from '../../js/api.mjs';

const [wasmPath] = process.argv.slice(2);
const err = [];
const runtime = await createRuntime({
    wasm: readFileSync(wasmPath),
    stdout: { write() {} },
    stderr: { write(bytes) { err.push(Buffer.from(bytes)); } },
});
const result = await runtime.run();
const text = Buffer.concat(err).toString('utf8');
let failed = 0;

function check(condition, label) {
    if (condition) {
        console.log(`check: ${label}`);
    } else {
        console.error(`FAIL: ${label}`);
        failed += 1;
    }
}

check(result.exitCode === 1, 'the ABI mismatch exits 1');
check(result.error instanceof X64HostError && result.error.code === 'abi',
    'the error is X64HostError code=abi');
check(text.includes('this wasm was built for runtime ABI 3'),
    'stderr names program ABI 3 against runtime ABI 2');
check(text.includes('rebuild it with scripts/build-wasm.sh'),
    'stderr carries the rebuild hint');
if (failed !== 0)
    process.exit(1);
console.log('PASS: abi mismatch');
ABI_MJS_EOF
if [ "$m3_abi_ready" -eq 1 ]; then
    if lock "$NODE" "$M3LOG/L31-abi.mjs" "$M3LOG/abi3.wasm" \
            >"$M3LOG/L31-abi.log" 2>&1 \
            && grep -qx 'PASS: abi mismatch' "$M3LOG/L31-abi.log"; then
        ok "L31 the ABI mismatch is X64HostError code=abi with the rebuild hint"
    else
        cat "$M3LOG/L31-abi.log"
        bad "L31 the ABI mismatch is not the documented error"
    fi
fi

# --- L32: determinism ------------------------------------------------------
say "M3 L32: determinism across runs and lifts"
m3_evidence 32 "stream determinism" "$BUILD/m3-stream/stream_main.log" \
    'ok: two fresh runtimes produce identical stdout, stderr and exitCode'
m3_evidence 32 "stable truncation" "$BUILD/m3-stream/stream_main.log" \
    'ok: truncated flags are stable across runs'
m3_evidence 32 "deterministic lift" "$M3LOG/L26-m3_panel.log" \
    'ok: two lifts of the same ELF are byte-identical'
m3_evidence 32 "cross-engine argv" "$M3LOG/L23-m3_args.log" \
    'ok: native fallback output is byte-for-byte the gcc argv=[x64lang] output'

# --- L33: negative argv and sink inputs fail closed ------------------------
say "M3 L33: negative argv and sink inputs fail closed"
m3_evidence 33 "argv validation" "$M3LOG/L23-m3_args.log" \
    'ok: 13 validation cases, 0 failures'
m3_evidence 33 "argv budget" "$M3LOG/L23-m3_args.log" \
    'ok: argc257: fail closed with exit 1'
m3_evidence 33 "NUL argv" "$M3LOG/L23-m3_args.log" \
    'ok: nulInside: fail closed with exit 1'
m3_evidence 33 "bad stdout" "$BUILD/m3-api/api_main.log" \
    'ok: a non-sink stdout is rejected (code=options)'
m3_evidence 33 "throwing sink" "$BUILD/m3-stream/stream_main.log" \
    'ok: the first sink throw is recorded as host/stdout/EIO'
m3_evidence 33 "sink -EIO" "$BUILD/m3-stream/stream_main.log" \
    'ok: the guest observes -EIO (251 after & 0xff)'

# --- L34: dispose / abort / timeout ----------------------------------------
say "M3 L34: dispose, abort and timeout leave no pending work"
m3_evidence 34 "dispose idempotent" "$M3LOG/L24-m3_worker.log" \
    'ok: dispose() is idempotent after the run'
m3_evidence 34 "worker abort" "$M3LOG/L24-m3_worker.log" \
    'ok: aborting a real spinning worker resolves aborted'
m3_evidence 34 "worker timeout" "$M3LOG/L24-m3_worker.log" \
    'ok: timeoutMs terminates a spinning worker and resolves timeout'
m3_evidence 34 "main abort" "$BUILD/m3-stream/stream_main.log" \
    'ok: an already-aborted signal resolves exit 1 / aborted'
m3_evidence 34 "main timeout" "$BUILD/m3-stream/stream_main.log" \
    'ok: timeoutMs=1 stops a guest at the clock_gettime boundary'
m3_evidence 34 "disposed runtime" "$BUILD/m3-api/api_main.log" \
    'ok: dispose is idempotent and a later run is disposed (code=disposed)'

# --- L35: package fields + LICENSE -----------------------------------------
say "M3 L35: the package fields and the license"
cat >"$M3LOG/L35-package.mjs" <<'L35_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L35: the §3.1 package fields and LICENSE. */
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2];
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
const license = readFileSync(join(root, 'LICENSE'), 'utf8');
let failed = 0;

function check(condition, label) {
    if (condition) {
        console.log(`check: ${label}`);
    } else {
        console.error(`FAIL: ${label}`);
        failed += 1;
    }
}

check(pkg.private === true, 'package.json is private');
check(pkg.type === 'module', 'package.json type=module');
check(pkg.version === '0.4.0-m3', 'version is 0.4.0-m3');
check(pkg.license === 'MIT', 'license is MIT');
check(pkg.dependencies !== undefined && Object.keys(pkg.dependencies).length === 0,
    'runtime dependencies are empty');
check(pkg.devDependencies !== undefined
    && Object.keys(pkg.devDependencies).length === 0,
    'dev dependencies are empty');
check(pkg.engines !== undefined && /^>=\s*20(?:\.|$)/.test(pkg.engines.node),
    'engines.node is >=20');
check(license.includes('MIT License')
    && license.includes('Permission is hereby granted'),
    'LICENSE carries the MIT text');
check(existsSync(join(root, 'NOTICE'))
    && readFileSync(join(root, 'NOTICE'), 'utf8').trim().length > 0,
    'NOTICE exists');
if (failed !== 0)
    process.exit(1);
console.log('PASS: package fields');
L35_MJS_EOF
if lock "$NODE" "$M3LOG/L35-package.mjs" "$PWD" >"$M3LOG/L35-package.log" 2>&1 \
        && grep -qx 'PASS: package fields' "$M3LOG/L35-package.log"; then
    ok "L35 private, type=module, version 0.4.0-m3, zero deps, MIT LICENSE, node>=20"
else
    cat "$M3LOG/L35-package.log"
    bad "L35 the package fields or LICENSE are wrong"
fi

# --- L36: native and legacy rsp compatibility ------------------------------
say "M3 L36: legacy rsp is 140737480032256 and native argc is 1"
M3_RSP="$M3LOG/args-rsp"
m3_rsp_ready=0
if lock "$GCC" $FIXTURE_FLAGS -DM3_DUMP_RSP tests/fixtures/m3/args.c \
        -o "$M3_RSP" >"$M3LOG/L36-gcc.log" 2>&1; then
    ok "L36 gcc built the -DM3_DUMP_RSP args fixture"
    if lock ./"$BUILD/x64lang" "$M3_RSP" -o "$M3_RSP.ll" \
            >"$M3LOG/L36-lift.log" 2>&1 \
            && lock ./scripts/build-wasm.sh "$M3_RSP.ll" "$M3_RSP.wasm" \
                >"$M3LOG/L36-wasm.log" 2>&1 \
            && lock ./scripts/build-wasm.sh --native "$M3_RSP.ll" "$M3_RSP.native" \
                >"$M3LOG/L36-native.log" 2>&1; then
        ok "L36 lifted and linked the dump-rsp fixture for wasm32 and native"
        m3_rsp_ready=1
    else
        cat "$M3LOG/L36-wasm.log" "$M3LOG/L36-native.log" 2>/dev/null
        bad "L36 cannot lift or link the dump-rsp fixture"
    fi
else
    cat "$M3LOG/L36-gcc.log"
    bad "L36 cannot build the -DM3_DUMP_RSP args fixture"
fi
cat >"$M3LOG/L36-run.mjs" <<'L36_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L36: run the dump-rsp fixture in legacy mode. */
import { readFileSync, writeFileSync } from 'node:fs';

import { createRuntime } from '../../js/api.mjs';

const [wasmPath, outPath, errPath] = process.argv.slice(2);
const out = [];
const err = [];
const runtime = await createRuntime({
    wasm: readFileSync(wasmPath),
    stdin: new Uint8Array(0),
    stdout: { write(bytes) { out.push(Buffer.from(bytes)); } },
    stderr: { write(bytes) { err.push(Buffer.from(bytes)); } },
});
const result = await runtime.run();
writeFileSync(outPath, Buffer.concat(out));
writeFileSync(errPath, Buffer.concat(err));
console.log(`exit=${result.exitCode}`);
L36_MJS_EOF
if [ "$m3_rsp_ready" -eq 1 ]; then
    if lock "$NODE" "$M3LOG/L36-run.mjs" "$M3_RSP.wasm" \
            "$M3LOG/L36-legacy.out" "$M3LOG/L36-legacy.err" \
            >"$M3LOG/L36-legacy.exit" 2>"$M3LOG/L36-legacy.log" \
            && [ "$(cat "$M3LOG/L36-legacy.exit")" = "exit=42" ] \
            && cmp -s "$M3LOG/L36-legacy.out" "$EXPECTED/m3/args-rsp-legacy.out" \
            && [ ! -s "$M3LOG/L36-legacy.err" ]; then
        m3_legacy_hex=$(sed -n 's/^rsp=//p' "$M3LOG/L36-legacy.out")
        if [ -n "$m3_legacy_hex" ] \
                && [ "$((0x$m3_legacy_hex))" -eq 140737480032256 ]; then
            ok "L36 legacy rsp is $m3_legacy_hex (140737480032256) and the fixture returns 42"
        else
            bad "L36 legacy rsp is '$m3_legacy_hex', want 140737480032256"
        fi
    else
        cat "$M3LOG/L36-legacy.log"
        bad "L36 legacy dump-rsp run: exit $(cat "$M3LOG/L36-legacy.exit" 2>/dev/null), \
output $(cat "$M3LOG/L36-legacy.out" 2>/dev/null)"
    fi
    m3_native_rc=0
    lock env -i "$M3_RSP.native" >"$M3LOG/L36-native.out" \
        2>"$M3LOG/L36-native.err" || m3_native_rc=$?
    if [ "$m3_native_rc" -eq 42 ] \
            && cmp -s "$M3LOG/L36-native.out" "$EXPECTED/m3/args-rsp-native.out" \
            && [ ! -s "$M3LOG/L36-native.err" ]; then
        ok "L36 lifted native rsp is 00007fffff80ff90 and the fixture returns 42"
    else
        bad "L36 lifted native run: exit $m3_native_rc, \
output $(cat "$M3LOG/L36-native.out" 2>/dev/null)"
    fi
    if [ -f "$BUILD/m3-args/args-native.out" ] \
            && [ "$(sed -n 1p "$BUILD/m3-args/args-native.out")" = "argc=1" ] \
            && [ "$(sed -n 2p "$BUILD/m3-args/args-native.out")" = "argv[0]=x64lang" ]; then
        ok "L36 native fallback argc is 1 with argv[0]=x64lang"
    else
        bad "L36 native fallback argv is not argc=1 / argv[0]=x64lang"
    fi
fi

# ===========================================================================
# M4 legs (M4-1/M4-2). The cross-backend evidence is required: unlike the M3
# legs, a skip here is a failure, because a PASS: x64lang M4 must mean that
# the aarch64 and riscv64 binaries really ran under qemu.
#
#   L37  tests/m4_cross.sh: hello/sumloop agree on x86-64 + aarch64 + riscv64
#        (qemu) + wasm32, with reproducible links and the documented exits
#   L38  tests/m4_atomics.sh: LOCK/xchg/mfence agree on the same four backends
# ===========================================================================
M4_SKIPS=0

# m4_narrow <leg> <script> <pass-line>: the M4 evidence is mandatory. Run the
# narrow script under the inherited flock, require its exact PASS line, count
# its ok lines, and turn any skip into a failure: qemu/clang are requirements
# of this gate, not optional tools. A log stays under build/m3-gate and a
# failure dumps its tail.
m4_narrow() {
    local leg=$1 script=$2 pass=$3
    local log="$M3LOG/L$leg-$(basename "$script" .sh).log"
    local nskips
    if lock ./"$script" >"$log" 2>&1; then
        if ! grep -qx "$pass" "$log"; then
            bad "L$leg $script exited 0 without '$pass' (log: $log)"
            return 1
        fi
        nskips=$(grep -c '^skip:' "$log" || true)
        if [ "${nskips:-0}" -gt 0 ]; then
            grep '^skip:' "$log"
            skips=$((skips + nskips))
            M4_SKIPS=$((M4_SKIPS + nskips))
            bad "L$leg $script skipped $nskips required M4 leg(s) (log: $log)"
            return 1
        fi
        ok "L$leg $script: $pass ($(grep -c '^ok:' "$log") ok lines)"
        return 0
    fi
    tail -40 "$log"
    bad "L$leg $script failed; the M4 evidence is required (log: $log)"
    return 1
}

# --- M4 L37: the cross-backend differential --------------------------------
say "M4 L37: hello/sumloop agree on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32"
m4_narrow 37 tests/m4_cross.sh 'PASS: m4 cross'

# --- M4 L38: the atomic subset on every backend ----------------------------
say "M4 L38: LOCK/xchg/mfence agree on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32"
m4_narrow 38 tests/m4_atomics.sh 'PASS: m4 atomics'

# --- verdict ---------------------------------------------------------------
# Close the transcript pipe first: after `wait` every ok: line above has been
# written both to the caller and to $GATE_LOG, so the counts below are exact.
exec 1>&3 2>&3 3>&-
wait
rm -f "$GATE_FIFO"
total_ok=$(grep -c '^ok:' "$GATE_LOG")
m12_ok=$(awk '/^== M3 L20:/{exit} /^ok:/{n++} END{print n+0}' "$GATE_LOG")
# M4 starts at its first say() marker, so its ok lines cannot be folded into
# M3 and a missing M4 section cannot pass as the M3 count.
m4_ok=$(awk '/^== M4 L37:/{m4=1} m4 && /^ok:/{n++} END{print n+0}' "$GATE_LOG")
m3_ok=$((total_ok - m12_ok - m4_ok))
# Every ok() call must leave exactly one ok: line in the transcript; the
# child harnesses may add more (that is the M1/M2 baseline), never fewer.
if [ "$total_ok" -lt "$OKS" ]; then
    bad "the transcript has $total_ok ok: line(s) but $OKS gate checks"
fi
printf '\n'
if [ "$skips" -ne 0 ]; then
    printf 'skip summary: %d leg(s) skipped (listed above)\n' "$skips"
else
    printf 'skip summary: none\n'
fi
echo
printf 'M1/M2: %d ok, %d skip\n' "$m12_ok" "$M12_SKIPS"
printf 'M3: %d ok, %d skip\n' "$m3_ok" "$((skips - M12_SKIPS - M4_SKIPS))"
printf 'M4: %d ok, %d skip\n' "$m4_ok" "$M4_SKIPS"
printf '%d ok, %d skip\n' "$total_ok" "$skips"
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: x64lang M4"
    exit 1
fi
echo "PASS: x64lang M4"
