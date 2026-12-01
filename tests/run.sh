#!/bin/bash
# tests/run.sh -- the acceptance test for the M0 front end.
#
# It builds the x86-64 fixtures, builds the front end, runs the c6 unit tests,
# lifts the fixtures, runs the lifted programs natively and on wasm32, and
# checks that unsupported input is refused with an address. Every step is a real
# command on real files: nothing here inspects expected text that the front end
# did not produce.
#
#   ./tests/run.sh          # exit 0 and "PASS: c6 x64 LLVM frontend M0"
#
# tools can be overridden: C6C=... CLANG=... GCC=... NODE=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}

BUILD=build
FIXTURES="$BUILD/fixtures"
FAILED=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

command -v "$CLANG" >/dev/null || { echo "missing clang"; exit 1; }
command -v "$GCC"   >/dev/null || { echo "missing gcc"; exit 1; }
command -v "$NODE"  >/dev/null || { echo "missing node"; exit 1; }
[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)"; exit 1; }

mkdir -p "$BUILD" "$FIXTURES"

# --- 1. x86-64 fixtures ----------------------------------------------------
# The fixtures are ordinary C with inline syscalls: no libc, static, non-PIE,
# so the ELF is exactly the shape M0 supports and the ELF entry is _start.
say "building x86-64 fixtures"
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic -no-pie"

if "$GCC" $FIXTURE_FLAGS tests/fixtures/hello.c -o "$FIXTURES/hello"; then
    ok "built $FIXTURES/hello"
else
    bad "cannot build the hello fixture"
fi
if "$GCC" $FIXTURE_FLAGS tests/fixtures/sumloop.c -o "$FIXTURES/sumloop"; then
    ok "built $FIXTURES/sumloop"
else
    bad "cannot build the sumloop fixture"
fi
if "$GCC" $FIXTURE_FLAGS tests/fixtures/badop.c -o "$FIXTURES/badop"; then
    ok "built $FIXTURES/badop"
else
    bad "cannot build the badop fixture"
fi
# aluops is built at -O0 on purpose: it must keep its wide 8/32/64-bit ALU
# forms, which -O2 would fold into constants.
if "$GCC" $FIXTURE_FLAGS -O0 tests/fixtures/aluops.c -o "$FIXTURES/aluops"; then
    ok "built $FIXTURES/aluops"
else
    bad "cannot build the aluops fixture"
fi

# --- 2. the front end itself ----------------------------------------------
say "building x64lang with c6c"
if ./build.sh >"$BUILD/build.log" 2>&1; then
    ok "build.sh produced $BUILD/x64lang"
else
    cat "$BUILD/build.log"
    bad "build.sh failed"
fi

say "c6 unit tests (c6c -test)"
if "$C6C" -I src -test src/x64/types.c6 src/x64/diag.c6 src/x64/elf.c6 \
        src/x64/decode.c6 src/x64/ir.c6 src/x64/machine.c6 src/x64/lower.c6 \
        src/x64/lift.c6 >"$BUILD/test-unit.log" 2>&1; then
    summary=$(grep -E '^[0-9]+ test\(s\), [0-9]+ failure\(s\)$' "$BUILD/test-unit.log" | tail -1)
    if grep -q ' 0 failure(s)$' <<<"$summary"; then
        ok "unit tests: $summary"
    else
        tail -30 "$BUILD/test-unit.log"
        bad "unit tests reported failures ($summary)"
    fi
else
    tail -30 "$BUILD/test-unit.log"
    bad "c6c -test failed"
fi

say "CLI surface"
if ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.2\.0-m1$'; then
    ok "--version prints the version"
else
    bad "--version is wrong"
fi
if ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-symbols | grep -q ' _start$'; then
    ok "--dump-symbols lists _start"
else
    bad "--dump-symbols does not list _start"
fi
if ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-ir >"$BUILD/dump-ir.ll" 2>"$BUILD/dump-ir.err"; then
    if grep -q 'define i64 @_start' "$BUILD/dump-ir.ll"; then
        ok "--dump-ir prints the lifted module to stdout and exits 0"
    else
        bad "--dump-ir printed no @_start"
    fi
else
    bad "--dump-ir failed on hello: $(cat "$BUILD/dump-ir.err")"
fi
if ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$BUILD/hello.ll" --stats 2>"$BUILD/stats.log"; then
    if grep -qE '^x64lang: stats functions=[0-9]+ instructions=[0-9]+ syscalls=2 traps=0$' \
            "$BUILD/stats.log"; then
        ok "--stats reports hello's counters: $(grep -E '^x64lang: stats ' "$BUILD/stats.log")"
    else
        bad "--stats line is wrong: $(cat "$BUILD/stats.log")"
    fi
else
    bad "--stats failed on hello: $(cat "$BUILD/stats.log")"
fi
if ./"$BUILD/x64lang" "$FIXTURES/hello" --dump-ir -o "$BUILD/dump-both.ll" \
        >"$BUILD/dump-stdout.ll" 2>/dev/null \
        && cmp -s "$BUILD/dump-stdout.ll" "$BUILD/dump-both.ll"; then
    ok "--dump-ir and -o emitted the same module"
else
    bad "--dump-ir and -o disagree or the command failed"
fi
if ./"$BUILD/x64lang" "$FIXTURES/hello" >/dev/null 2>&1; then
    bad "an input without -o or --dump-ir must be a usage error"
else
    ok "an input without -o or --dump-ir is a usage error"
fi
if [ -e "$BUILD/x64lift" ] && ./"$BUILD/x64lift" --version | grep -q '^x64lang 0\.2\.0-m1$'; then
    ok "the x64lift compatibility alias runs the same binary"
else
    bad "build/x64lift is missing or does not behave like build/x64lang"
fi
if ./"$BUILD/x64lang" >/dev/null 2>&1; then
    bad "no arguments must be a usage error (non-zero exit)"
else
    ok "no arguments is a usage error"
fi

# --- 3. hello: lift, link natively, run ------------------------------------
say "hello: lift -> native -> run"
if ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$BUILD/hello.ll"; then
    ok "lifted hello"
else
    bad "x64lang failed on hello"
fi
if "$CLANG" -O2 -Wno-override-module -fno-builtin -nostdlib -static -Wl,-e,_start \
        "$BUILD/hello.ll" tests/runtime/x64_runtime.c \
        -o "$BUILD/hello.native" 2>"$BUILD/hello-clang.log"; then
    ok "clang accepted the lifted IR and produced a native executable"
else
    cat "$BUILD/hello-clang.log"
    bad "clang rejected the lifted hello IR"
fi
if command -v opt >/dev/null; then
    if opt -passes=verify -S "$BUILD/hello.ll" -o /dev/null 2>"$BUILD/hello-verify.log"; then
        ok "LLVM verifier accepts hello.ll"
    else
        cat "$BUILD/hello-verify.log"
        bad "hello.ll does not verify"
    fi
fi
if [ -x "$BUILD/hello.native" ]; then
    got=$("./$BUILD/hello.native")
    got_rc=$?
    want=$(cat tests/expected/hello.out)
    if [ "$got_rc" -eq 0 ] && [ "$got" = "$want" ]; then
        ok "lifted hello printed [$got] and exited 0"
    else
        bad "lifted hello printed [$got] rc=$got_rc, want [$want] rc=0"
    fi
fi

# --- 4. sumloop: a call, a loop, flags, and an exit code -------------------
say "sumloop: lift -> native -> compare exit codes"
if ./"$BUILD/x64lang" "$FIXTURES/sumloop" -o "$BUILD/sumloop.ll"; then
    ok "lifted sumloop"
else
    bad "x64lang failed on sumloop"
fi
if "$CLANG" -O2 -Wno-override-module -fno-builtin -nostdlib -static -Wl,-e,_start \
        "$BUILD/sumloop.ll" tests/runtime/x64_runtime.c \
        -o "$BUILD/sumloop.native" 2>"$BUILD/sumloop-clang.log"; then
    ok "clang accepted the lifted IR and produced a native executable"
else
    cat "$BUILD/sumloop-clang.log"
    bad "clang rejected the lifted sumloop IR"
fi
if [ -x "$BUILD/sumloop.native" ] && [ -x "$FIXTURES/sumloop" ]; then
    "$FIXTURES/sumloop"; native_rc=$?
    "$BUILD/sumloop.native"; lifted_rc=$?
    want_rc=$(cat tests/expected/sumloop.exit)
    if [ "$lifted_rc" -eq "$want_rc" ] && [ "$native_rc" -eq "$want_rc" ]; then
        ok "lifted exit code $lifted_rc matches the native binary ($native_rc)"
    else
        bad "exit codes differ: lifted=$lifted_rc native=$native_rc want=$want_rc"
    fi
    # Also cross-check against qemu when it is installed: a second execution
    # engine must agree on the guest's observable result.
    if command -v qemu-x86_64 >/dev/null; then
        qemu-x86_64 "$FIXTURES/sumloop"; qemu_rc=$?
        if [ "$qemu_rc" -eq "$want_rc" ]; then
            ok "qemu-x86_64 agrees on exit code $qemu_rc"
        else
            bad "qemu-x86_64 exit code $qemu_rc != $want_rc"
        fi
    fi
fi

# --- 4b. aluops: wide operands and flags ----------------------------------
say "aluops: 8/32/64-bit ALU, flags and cdqe, compared with native"
if ./"$BUILD/x64lang" "$FIXTURES/aluops" -o "$BUILD/aluops.ll"; then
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
if "$CLANG" -O2 -Wno-override-module -fno-builtin -nostdlib -static -Wl,-e,_start \
        "$BUILD/aluops.ll" tests/runtime/x64_runtime.c \
        -o "$BUILD/aluops.native" 2>"$BUILD/aluops-clang.log"; then
    ok "clang accepted the lifted IR and produced a native executable"
else
    cat "$BUILD/aluops-clang.log"
    bad "clang rejected the lifted aluops IR"
fi
if [ -x "$BUILD/aluops.native" ] && [ -x "$FIXTURES/aluops" ]; then
    "$FIXTURES/aluops"; native_rc=$?
    "$BUILD/aluops.native"; lifted_rc=$?
    if [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "lifted exit code $lifted_rc matches the native binary"
    else
        bad "aluops exit codes differ: lifted=$lifted_rc native=$native_rc"
    fi
fi

# --- 5. the same IR on wasm32 ---------------------------------------------
say "hello: the same .ll compiled for wasm32 and run in node"
if "$CLANG" -O2 -fno-builtin -ffreestanding -Wno-override-module --target=wasm32 \
        -nostdlib -Wl,--no-entry -Wl,--export=_start \
        -Wl,--export=x64_wasm_get_writes -Wl,--export=x64_wasm_get_exit \
        -Wl,--export=x64_wasm_get_exit_seen -Wl,--allow-undefined \
        "$BUILD/hello.ll" tests/runtime/wasm_shim.c \
        -o "$BUILD/hello.wasm" 2>"$BUILD/wasm-clang.log"; then
    ok "clang --target=wasm32 built hello.wasm from the same IR"
else
    cat "$BUILD/wasm-clang.log"
    bad "the wasm32 leg failed to compile"
fi
if [ -f "$BUILD/hello.wasm" ]; then
    if "$NODE" tests/run_wasm.mjs "$BUILD/hello.wasm" 0 >"$BUILD/wasm-run.log" 2>&1; then
        ok "node instantiated hello.wasm and the guest called write then exit"
    else
        cat "$BUILD/wasm-run.log"
        bad "the wasm32 leg failed to run"
    fi
fi

# --- 5b. sumloop and aluops on wasm32 ------------------------------------
# Same IR, different backend, but now the guest's exit code comes from real
# flag arithmetic (sumloop: a loop with cmp/jne; aluops: sub/cmp/jl), so this
# compares the lifted semantics against the x86-64 native result on an
# architecture that shares nothing with it. Exit codes are compared modulo 256
# because that is what a POSIX host keeps; run_wasm.mjs prints the full value.
for w in sumloop aluops; do
    say "$w: the same IR on wasm32 must reach the native exit code"
    case "$w" in
        sumloop) want_exit=55 ;;
        aluops)  want_exit=45 ;;
    esac
    if "$CLANG" -O2 -fno-builtin -ffreestanding --target=wasm32 -nostdlib \
            -Wno-override-module -Wl,--no-entry -Wl,--export=_start \
            -Wl,--export=x64_wasm_get_writes -Wl,--export=x64_wasm_get_exit \
            -Wl,--export=x64_wasm_get_exit_seen -Wl,--allow-undefined \
            "$BUILD/$w.ll" tests/runtime/wasm_shim.c \
            -o "$BUILD/$w.wasm" 2>"$BUILD/$w-wasm.log"; then
        ok "clang --target=wasm32 built $w.wasm"
    else
        cat "$BUILD/$w-wasm.log"
        bad "clang could not build $w.wasm"
        continue
    fi
    if "$NODE" tests/run_wasm.mjs "$BUILD/$w.wasm" "$want_exit" 0; then
        ok "$w recorded exit($want_exit) with no writes on wasm32"
    else
        bad "$w did not record exit($want_exit) on wasm32"
    fi
done

# --- 6. unsupported input is refused, with an address ---------------------
say "badop: an opcode outside the subset must be a hard error"
start_addr=$(nm "$FIXTURES/badop" | awk '$3=="_start"{print $1}')
if [ -n "${start_addr:-}" ]; then
    padded=$(printf '%016x' "0x$start_addr")
    if ./"$BUILD/x64lang" "$FIXTURES/badop" -o "$BUILD/badop.ll" 2>"$BUILD/badop.err"; then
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

# --- 7. verdict -----------------------------------------------------------
echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: x64lang M0"
    exit 1
fi
echo "PASS: x64lang M0"
