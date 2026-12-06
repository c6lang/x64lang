#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_args.sh — M3-1: the Linux-shaped initial stack (argv / env / auxv).
#
# Four legs, one command:
#
#   native   the gcc-built fixture launched with argv=["x64lang"] and an empty
#            environment must match the lifted native build byte for byte; the
#            native fallback is process mode with argc=1 and argv[0]="x64lang";
#   process  createRuntime({ wasm, argv: ["prog","alpha","beta"],
#            env: { FOO: "bar" } }) must print the same bytes as the gcc
#            reference and exit 0 (docs/m3-design.md §2.4's worked example);
#   legacy   createRuntime({ wasm }) (no argv, no env) must still hand @_start
#            the M2 rsp constant 0x7fffff810000 and print the M1 hello bytes
#            unchanged, proving argc=-1 writes nothing;
#   bounds   over-limit argv/env are rejected by createRuntime's validation and
#            by the runtime's two-line fail-closed diagnostics, never truncated
#            and never after partial guest output.
#
# usage: tests/m3_args.sh        offline; every build/run is serialised with
#                                flock $LOCK. Last line: PASS: m3 args
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m3-args
EXPECTED=tests/expected
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 args"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 args"
    exit 0
}

for tool in "$CLANG" "$GCC" "$NODE"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_args.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x scripts/build-wasm.sh ]; then
    echo "m3_args.sh: scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
fi

# The documented invocation is `flock $LOCK tests/m3_args.sh`; the outer flock
# keeps its fd open, so a child flock on the same file would block forever.
# Skip the inner flock when the lock is already inherited (same rule as
# tests/run.sh).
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

mkdir -p "$WORK"

# ---------------------------------------------------------------------------
# Build the front end, the fixtures, and both lifted targets.
# ---------------------------------------------------------------------------
say "build x64lang and the M3 args fixtures"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "build.sh produced build/x64lang"
else
    cat "$WORK/build.log"
    bad "build.sh failed"
    finish
fi

FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# build_fixture <source> <output>
build_fixture() {
    if lock "$GCC" $FIXTURE_FLAGS "tests/fixtures/m3/$1" -o "$WORK/$2"; then
        ok "gcc built $WORK/$2"
    else
        bad "cannot build the $2 fixture"
    fi
}

build_fixture args.c args
build_fixture rsp.c rsp
build_fixture launch.c launch
build_fixture auxv.c auxv
build_fixture startup.c startup
if [ "$FAILED" -ne 0 ]; then
    finish
fi

if lock ./build/x64lang --backend=ir "$WORK/args" -o "$WORK/args.ll"; then
    ok "lifted the args fixture"
else
    bad "x64lang failed on the args fixture"
fi
if lock ./build/x64lang --backend=ir "$WORK/rsp" -o "$WORK/rsp.ll"; then
    ok "lifted the rsp fixture"
else
    bad "x64lang failed on the rsp fixture"
fi
if lock ./build/x64lang --backend=ir "$WORK/auxv" -o "$WORK/auxv.ll"; then
    ok "lifted the auxv fixture"
else
    bad "x64lang failed on the auxv fixture"
fi
if lock ./build/x64lang --backend=ir "$WORK/startup" -o "$WORK/startup.ll"; then
    ok "lifted the startup fixture"
else
    bad "x64lang failed on the startup fixture"
fi

# ---------------------------------------------------------------------------
# The emitted @_start must ask the runtime for the stack, not store M2's.
# ---------------------------------------------------------------------------
say "the lifted IR calls @x64_init_stack instead of storing the M2 rsp"
if [ -f "$WORK/args.ll" ]; then
    decls=$(grep -c '^declare i64 @x64_init_stack()$' "$WORK/args.ll")
    if [ "$decls" = "1" ]; then
        ok "@x64_init_stack is declared exactly once"
    else
        bad "@x64_init_stack is declared $decls times, want 1"
    fi
    awk '/^define i64 @_start\(\)/,/^}/' "$WORK/args.ll" >"$WORK/start.ir"
    if grep -q 'call i64 @x64_init_stack()' "$WORK/start.ir"; then
        ok "@_start calls @x64_init_stack()"
    else
        bad "@_start does not call @x64_init_stack()"
    fi
    if grep -q 'store i64 140737480032256' "$WORK/start.ir"; then
        bad "@_start still stores the M2 rsp constant"
    else
        ok "@_start no longer stores the M2 rsp constant"
    fi
    if command -v opt >/dev/null 2>&1; then
        if lock opt -passes=verify -disable-output "$WORK/args.ll" \
                2>"$WORK/args-verify.log"; then
            ok "opt -passes=verify accepts args.ll"
        else
            cat "$WORK/args-verify.log"
            bad "args.ll does not verify"
        fi
    else
        printf 'skip: opt is not installed\n'
    fi
else
    bad "no lifted args.ll to inspect"
fi

# ---------------------------------------------------------------------------
# Link the same IR for native (the differential reference) and wasm32.
# ---------------------------------------------------------------------------
say "link the lifted IR with the real runtime"
build_lifted() { # $1 = fixture name, $2 = extra flag
    if lock ./scripts/build-wasm.sh $2 "$WORK/$1.ll" "$WORK/$1.$3" \
            >"$WORK/$1-$3.log" 2>&1; then
        ok "build-wasm.sh with '$2' produced $WORK/$1.$3"
    else
        cat "$WORK/$1-$3.log"
        bad "the $3 build of $1 failed"
    fi
}

build_lifted args --native native
build_lifted args "" wasm
build_lifted rsp --native native
build_lifted rsp "" wasm
build_lifted auxv --native native
build_lifted auxv "" wasm
build_lifted startup --native native
build_lifted startup "" wasm
if [ "$FAILED" -ne 0 ]; then
    finish
fi

if nm "$WORK/args.native" 2>/dev/null | grep -q ' T x64_init_stack'; then
    ok "the native build defines x64_init_stack"
else
    bad "the native build does not define x64_init_stack"
fi
if nm -u "$WORK/args.native" 2>/dev/null | grep -q 'x64_init_stack'; then
    bad "the native build leaves x64_init_stack unresolved"
else
    ok "the native build has no unresolved x64_init_stack"
fi

say "the wasm product imports the ten ABI 3 host services"
imports=$("$NODE" -e '
const fs = require("node:fs");
const module = new WebAssembly.Module(fs.readFileSync(process.argv[1]));
const env = WebAssembly.Module.imports(module).filter((item) => item.module === "env");
const allFunctions = env.every((item) => item.kind === "function");
console.log(env.map((item) => item.name).sort().join(",") + " " + allFunctions);
' "$WORK/args.wasm" 2>"$WORK/imports.log")
want_imports="__x64_host_arg,__x64_host_argc,__x64_host_clock_gettime"
want_imports="$want_imports,__x64_host_env,__x64_host_envc,__x64_host_exit"
want_imports="$want_imports,__x64_host_fd_close,__x64_host_fd_read"
want_imports="$want_imports,__x64_host_fd_write,__x64_host_getpid true"
if [ "$imports" = "$want_imports" ]; then
    ok "env imports: $(echo "$imports" | awk '{print $1}')"
else
    cat "$WORK/imports.log"
    bad "unexpected env imports: $imports"
fi

# ---------------------------------------------------------------------------
# The Node driver: one lifted .wasm, one mode, captured bytes and exit code.
# The host and the mode come from host-node.mjs / createRuntime; nothing here
# reimplements the ABI.
# ---------------------------------------------------------------------------
cat >"$WORK/run_args.mjs" <<'RUN_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_args.sh: run one .wasm and capture stdout/stderr. */
import { readFileSync, writeFileSync } from 'node:fs';
import { createRuntime } from '../../wasm/host-node.mjs';

const [wasmPath, mode, stdinPath, outPath, errPath] = process.argv.slice(2);
const stdin = readFileSync(stdinPath);
const outChunks = [];
const errChunks = [];

function sink(chunks) {
    return {
        write(bytes) {
            chunks.push(Buffer.from(bytes));
        },
    };
}

const options = {
    wasm: readFileSync(wasmPath),
    stdin,
    stdout: sink(outChunks),
    stderr: sink(errChunks),
};
if (mode === 'process')
    Object.assign(options, { argv: ['prog', 'alpha', 'beta'], env: { FOO: 'bar' } });
else if (mode !== 'legacy')
    throw new Error(`unknown mode ${mode}`);

const runtime = await createRuntime(options);
const { exitCode } = await runtime.run();
writeFileSync(outPath, Buffer.concat(outChunks));
writeFileSync(errPath, Buffer.concat(errChunks));
console.log(`exit=${exitCode}`);
RUN_MJS_EOF

printf 'ping' >"$WORK/stdin-ping.txt"
: >"$WORK/stdin-empty.txt"

# run_case <wasm> <mode> <stdin> <tag>: captures $tag.out/$tag.err/$tag.exit.
run_case() {
    lock "$NODE" "$WORK/run_args.mjs" "$1" "$2" "$3" \
        "$WORK/$4.out" "$WORK/$4.err" >"$WORK/$4.exit" 2>"$WORK/$4.log"
}

# ---------------------------------------------------------------------------
# Leg 1 / 2: native reference and wasm process mode.
# ---------------------------------------------------------------------------
say "leg native: argv=[x64lang] env={} must match the lifted native build"
if build/m3-args/launch empty build/m3-args/args x64lang \
        <"$WORK/stdin-ping.txt" >"$WORK/gcc-native.out" 2>"$WORK/gcc-native.err"; then
    ok "gcc reference ran with argv=[x64lang] and an empty environment"
else
    bad "the gcc args reference failed"
fi
if build/m3-args/args.native <"$WORK/stdin-ping.txt" \
        >"$WORK/args-native.out" 2>"$WORK/args-native.err"; then
    ok "the lifted native args ran"
else
    bad "the lifted native args failed"
fi
if cmp -s "$WORK/gcc-native.out" "$WORK/args-native.out"; then
    ok "native fallback output is byte-for-byte the gcc argv=[x64lang] output"
else
    bad "native fallback output differs from the gcc argv=[x64lang] output"
    cat "$WORK/args-native.out"
fi

say "leg process: createRuntime argv/env build the Linux initial stack"
if printf 'ping' | build/m3-args/launch foo build/m3-args/args prog alpha beta \
        >"$WORK/gcc-process.out" 2>"$WORK/gcc-process.err"; then
    ok "gcc reference ran with argv=[prog alpha beta] and env=[FOO=bar]"
else
    bad "the gcc process reference failed"
fi
if run_case "$WORK/args.wasm" process "$WORK/stdin-ping.txt" args-process; then
    ok "createRuntime({ wasm, argv, env }) ran args.wasm"
else
    cat "$WORK/args-process.log"
    bad "the process-mode wasm run failed"
fi
if [ "$(cat "$WORK/args-process.exit" 2>/dev/null)" = "exit=0" ]; then
    ok "the process-mode wasm run exited 0"
else
    bad "the process-mode wasm run reported $(cat "$WORK/args-process.exit" 2>/dev/null)"
fi
if cmp -s "$WORK/gcc-process.out" "$WORK/args-process.out"; then
    ok "wasm process output is byte-for-byte the gcc process output"
else
    bad "wasm process output differs from the gcc process output"
    cat "$WORK/args-process.out"
fi
cat >"$WORK/args-process.expected" <<'ARGS_EXPECTED_EOF'
argc=3
argv[0]=prog
argv[1]=alpha
argv[2]=beta
env[0]=FOO=bar
stdin=ping
ARGS_EXPECTED_EOF
if cmp -s "$WORK/args-process.expected" "$WORK/args-process.out"; then
    ok "wasm process output is the documented argv/env text"
else
    bad "wasm process output is not the documented argv/env text"
fi
if [ -s "$WORK/args-process.err" ]; then
    bad "the process-mode wasm run wrote to stderr: $(cat "$WORK/args-process.err")"
else
    ok "the process-mode wasm run wrote nothing to stderr"
fi

# ---------------------------------------------------------------------------
# Leg legacy: no argv, no env -> argc=-1, rsp is the M2 constant, and an
# existing M1/M2 fixture is byte-identical to its recorded expectation.
# ---------------------------------------------------------------------------
say "leg legacy: no argv/env keeps the M2 rsp and the M1 hello bytes"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/hello.c -o "$WORK/hello"; then
    ok "gcc built the hello fixture for the legacy leg"
else
    bad "cannot build the hello fixture"
fi
if lock ./build/x64lang --backend=ir "$WORK/hello" -o "$WORK/hello.ll"; then
    ok "lifted hello for the legacy leg"
else
    bad "x64lang failed on hello"
fi
if lock ./scripts/build-wasm.sh "$WORK/hello.ll" "$WORK/hello.wasm" \
        >"$WORK/hello-wasm.log" 2>&1; then
    ok "build-wasm.sh produced hello.wasm"
else
    cat "$WORK/hello-wasm.log"
    bad "build-wasm.sh could not build hello.wasm"
fi
if run_case "$WORK/hello.wasm" legacy "$WORK/stdin-empty.txt" hello-legacy; then
    ok "createRuntime({ wasm }) ran hello.wasm"
else
    cat "$WORK/hello-legacy.log"
    bad "the legacy hello run failed"
fi
if [ "$(cat "$WORK/hello-legacy.exit" 2>/dev/null)" = "exit=0" ]; then
    ok "legacy hello exited 0"
else
    bad "legacy hello reported $(cat "$WORK/hello-legacy.exit" 2>/dev/null)"
fi
if cmp -s "$EXPECTED/hello.out" "$WORK/hello-legacy.out"; then
    ok "legacy hello stdout is byte-for-byte the M1/M2 expectation"
else
    bad "legacy hello stdout differs from $EXPECTED/hello.out"
fi

say "legacy and process rsp, read from inside the guest"
if run_case "$WORK/rsp.wasm" legacy "$WORK/stdin-empty.txt" rsp-legacy; then
    ok "the legacy rsp probe ran"
else
    bad "the legacy rsp probe failed"
fi
if [ "$(cat "$WORK/rsp-legacy.out" 2>/dev/null)" = "00007fffff810000" ]; then
    ok "legacy rsp is 0x7fffff810000 (140737480032256)"
else
    bad "legacy rsp is $(cat "$WORK/rsp-legacy.out" 2>/dev/null), want 00007fffff810000"
fi
if run_case "$WORK/rsp.wasm" process "$WORK/stdin-empty.txt" rsp-process; then
    ok "the process-mode rsp probe ran"
else
    bad "the process-mode rsp probe failed"
fi
# argv=[prog alpha beta] + env=[FOO=bar] is docs/m3-design.md §2.4's worked
# example, so the process rsp is pinned to its 0x7fffff80ff00.
if [ "$(cat "$WORK/rsp-process.out" 2>/dev/null)" = "00007fffff80ff00" ]; then
    ok "process rsp is 0x7fffff80ff00 (the §2.4 worked example)"
else
    bad "process rsp is $(cat "$WORK/rsp-process.out" 2>/dev/null), want 00007fffff80ff00"
fi
if build/m3-args/rsp.native >"$WORK/rsp-native.out" 2>"$WORK/rsp-native.err"; then
    ok "the lifted native rsp probe ran"
else
    bad "the lifted native rsp probe failed"
fi
if [ "$(cat "$WORK/rsp-native.out" 2>/dev/null)" = "00007fffff80ff20" ]; then
    ok "native fallback rsp is 0x7fffff80ff20 (argc=1, argv[0]=x64lang, no env)"
else
    bad "native fallback rsp is $(cat "$WORK/rsp-native.out" 2>/dev/null), want 00007fffff80ff20"
fi
if [ -s "$WORK/rsp-process.out" ]; then
    proc_rsp=$((0x$(cat "$WORK/rsp-process.out")))
    if [ "$proc_rsp" -lt 140737480032256 ] && [ $((proc_rsp % 16)) -eq 0 ]; then
        ok "process rsp is lower than the M2 constant and 16-byte aligned"
    else
        bad "process rsp $proc_rsp is not a lower, 16-byte aligned address"
    fi
else
    bad "the process-mode rsp probe printed nothing"
fi

# ---------------------------------------------------------------------------
# Leg auxv: AT_RANDOM (x86-64 auxv type 25). The vector must carry a non-null
# pointer to 16 readable bytes that stay stable inside one process and overlap
# neither argv/env nor the auxv vector. tests/fixtures/m3/auxv.c prints four
# fixed lines, so the gcc reference, the lifted native build and the lifted
# wasm build must all produce the same bytes.
# ---------------------------------------------------------------------------
say "leg auxv: AT_RANDOM is present, readable and stable"
cat >"$WORK/auxv.expected" <<'AUXV_EXPECTED_EOF'
at_random=present
at_random_readable=16
at_random_stable=yes
at_random_disjoint=yes
AUXV_EXPECTED_EOF
if build/m3-args/launch empty build/m3-args/auxv x64lang \
        >"$WORK/gcc-auxv.out" 2>"$WORK/gcc-auxv.err"; then
    ok "gcc reference ran the auxv probe with argv=[x64lang] and an empty environment"
else
    bad "the gcc auxv reference failed"
fi
if cmp -s "$WORK/auxv.expected" "$WORK/gcc-auxv.out"; then
    ok "gcc AT_RANDOM: present, 16 readable bytes, stable and disjoint"
else
    bad "gcc AT_RANDOM output is not the documented four lines"
    cat "$WORK/gcc-auxv.out"
fi
if build/m3-args/auxv.native >"$WORK/auxv-native.out" 2>"$WORK/auxv-native.err"; then
    ok "the lifted native auxv probe ran"
else
    bad "the lifted native auxv probe failed"
fi
if cmp -s "$WORK/auxv.expected" "$WORK/auxv-native.out"; then
    ok "lifted native AT_RANDOM: present, 16 readable bytes, stable and disjoint"
else
    bad "lifted native AT_RANDOM output is not the documented four lines"
    cat "$WORK/auxv-native.out"
fi
if run_case "$WORK/auxv.wasm" process "$WORK/stdin-empty.txt" auxv-process; then
    ok "createRuntime({ wasm, argv, env }) ran auxv.wasm"
else
    cat "$WORK/auxv-process.log"
    bad "the process-mode wasm auxv run failed"
fi
if [ "$(cat "$WORK/auxv-process.exit" 2>/dev/null)" = "exit=0" ]; then
    ok "the process-mode wasm auxv run exited 0"
else
    bad "the process-mode wasm auxv run reported $(cat "$WORK/auxv-process.exit" 2>/dev/null)"
fi
if cmp -s "$WORK/auxv.expected" "$WORK/auxv-process.out"; then
    ok "lifted wasm AT_RANDOM: present, 16 readable bytes, stable and disjoint"
else
    bad "lifted wasm AT_RANDOM output is not the documented four lines"
    cat "$WORK/auxv-process.out"
fi
if [ -s "$WORK/auxv-process.err" ]; then
    bad "the process-mode wasm auxv run wrote to stderr: $(cat "$WORK/auxv-process.err")"
else
    ok "the process-mode wasm auxv run wrote nothing to stderr"
fi

# ---------------------------------------------------------------------------
# Leg startup: the complete Linux initial stack and the image auxv entries.
# The fixture validates the whole layout from inside the guest and compares
# AT_PHDR/AT_PHENT/AT_PHNUM/AT_ENTRY with the ELF header; the shell repeats
# the address cross-check against readelf so a wrong constant in the fixture
# cannot validate itself.
# ---------------------------------------------------------------------------
say "leg startup: AT_PHDR/AT_PHNUM/AT_ENTRY match the ELF and the stack layout is complete"
readelf_field() {
    LC_ALL=C readelf -h "$WORK/startup" | sed -n "s/.*$1: *//p"
}
elf_entry=$(readelf_field "Entry point address")
elf_phnum=$(readelf_field "Number of program headers")
elf_phent=$(readelf_field "Size of program headers" | awk '{print $1}')
elf_phoff=$(readelf_field "Start of program headers" | awk '{print $1}')
elf_load=$(LC_ALL=C readelf -l "$WORK/startup" | awk '$1 == "LOAD" { print $3; exit }')
elf_phdr=$(printf '0x%016x' $((elf_load + elf_phoff)))
elf_entry=$(printf '0x%016x' "$((elf_entry))")

startup_expected() { # $1 = argc, $2 = argv[0]
    cat <<EOF
argc=$1
argv0=$2
at_phdr=$elf_phdr
at_phnum=$elf_phnum
at_phent=$elf_phent
at_base=0
at_entry=$elf_entry
layout=ok
EOF
}

startup_expected 1 x64lang >"$WORK/startup-native.expected"
startup_expected 3 prog >"$WORK/startup-process.expected"

if build/m3-args/launch empty build/m3-args/startup x64lang \
        >"$WORK/gcc-startup-native.out" 2>"$WORK/gcc-startup-native.err"; then
    ok "gcc reference ran the startup probe with argv=[x64lang] and an empty environment"
else
    bad "the gcc startup reference failed"
fi
if cmp -s "$WORK/startup-native.expected" "$WORK/gcc-startup-native.out"; then
    ok "gcc startup values match readelf and the full layout"
else
    bad "gcc startup output does not match readelf"
    cat "$WORK/gcc-startup-native.out"
fi
if build/m3-args/startup.native >"$WORK/startup-native.out" 2>"$WORK/startup-native.err"; then
    ok "the lifted native startup probe ran"
else
    bad "the lifted native startup probe failed"
fi
if cmp -s "$WORK/startup-native.expected" "$WORK/startup-native.out"; then
    ok "lifted native startup values match readelf and the full layout"
else
    bad "lifted native startup output does not match readelf"
    cat "$WORK/startup-native.out"
fi

if build/m3-args/launch foo build/m3-args/startup prog alpha beta \
        >"$WORK/gcc-startup-process.out" 2>"$WORK/gcc-startup-process.err"; then
    ok "gcc reference ran the startup probe with argv=[prog alpha beta] and env=[FOO=bar]"
else
    bad "the gcc process startup reference failed"
fi
if run_case "$WORK/startup.wasm" process "$WORK/stdin-empty.txt" startup-process; then
    ok "createRuntime({ wasm, argv, env }) ran startup.wasm"
else
    cat "$WORK/startup-process.log"
    bad "the process-mode startup wasm run failed"
fi
if [ "$(cat "$WORK/startup-process.exit" 2>/dev/null)" = "exit=0" ]; then
    ok "the process-mode startup wasm run exited 0"
else
    bad "the process-mode startup wasm run reported $(cat "$WORK/startup-process.exit" 2>/dev/null)"
fi
if cmp -s "$WORK/startup-process.expected" "$WORK/startup-process.out"; then
    ok "lifted wasm startup values match readelf and the full layout"
else
    bad "lifted wasm startup output does not match readelf"
    cat "$WORK/startup-process.out"
fi
if cmp -s "$WORK/gcc-startup-process.out" "$WORK/startup-process.out"; then
    ok "lifted wasm startup output is byte-for-byte the gcc process output"
else
    bad "lifted wasm startup output differs from the gcc process output"
fi
if [ -s "$WORK/startup-process.err" ]; then
    bad "the process-mode startup wasm run wrote to stderr: $(cat "$WORK/startup-process.err")"
else
    ok "the process-mode startup wasm run wrote nothing to stderr"
fi

# ---------------------------------------------------------------------------
# Leg bounds: the JS validation and the runtime's own limits fail closed.
# ---------------------------------------------------------------------------
say "bounds: createRuntime rejects over-limit argv/env"
cat >"$WORK/bounds.mjs" <<'BOUNDS_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_args.sh: op-level argv/env validation (M3-1). */
import { createRuntime } from '../../wasm/host-node.mjs';

const envWith = (count) => {
    const env = {};
    for (let i = 0; i < count; i += 1)
        env[`K${i}`] = 'v';
    return env;
};

const cases = [
    ['empty argv', { argv: [] }],
    ['NUL in argv', { argv: ['a\u0000b'] }],
    ['unpaired surrogate in argv', { argv: ['\ud800'] }],
    ['257 argv entries', { argv: new Array(257).fill('a') }],
    ['8193-byte argv', { argv: ['a'.repeat(8193)] }],
    ['argv total over 49152 bytes', { argv: new Array(7).fill('a'.repeat(8191)) }],
    ['empty env key', { env: { '': 'v' } }],
    ['equal sign in env key', { env: { 'A=B': 'v' } }],
    ['256-byte env key', { env: { ['k'.repeat(256)]: 'v' } }],
    ['non-string env value', { env: { K: 1 } }],
    ['NUL in env value', { env: { K: 'a\u0000b' } }],
    ['unpaired surrogate in env value', { env: { K: '\udfff' } }],
    ['257 env entries', { env: envWith(257) }],
];

let failures = 0;
for (const [label, options] of cases) {
    try {
        await createRuntime({ wasm: new Uint8Array(), ...options });
        console.error(`FAIL: ${label} was accepted`);
        failures += 1;
    } catch (error) {
        if (error instanceof TypeError || error instanceof RangeError)
            console.log(`ok: ${label} rejected with ${error.constructor.name}`);
        else {
            console.error(`FAIL: ${label} threw ${error}`);
            failures += 1;
        }
    }
}
console.log(`${cases.length} validation cases, ${failures} failures`);
process.exit(failures === 0 ? 0 : 1);
BOUNDS_MJS_EOF
if lock "$NODE" "$WORK/bounds.mjs" >"$WORK/bounds.log" 2>&1; then
    ok "$(tail -n 1 "$WORK/bounds.log")"
else
    cat "$WORK/bounds.log"
    bad "a bad argv/env option was accepted or threw the wrong error"
fi

say "bounds: the runtime fails closed before the guest entry"
cat >"$WORK/limits.mjs" <<'LIMITS_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_args.sh: drive x64_init_stack with a broken host and
 * check that the runtime fails closed (docs/m3-design.md §2.5/§2.6). */
import { readFileSync, writeFileSync } from 'node:fs';

const [wasmPath, scenario, outPath, errPath] = process.argv.slice(2);

const outChunks = [];
const errChunks = [];
let memory = null;
let exitCode = 0;

const bytesOf = (spec) => {
    if (spec.argBytes !== undefined)
        return spec.argBytes;
    return Buffer.alloc(spec.argLen ?? 7, 0x61);
};

function answer(spec, index, dst, cap) {
    if (index !== 0)
        return -1;
    if (spec.argReturn !== undefined)
        return spec.argReturn;
    const bytes = bytesOf(spec);
    if (cap === 0)
        return bytes.length;
    const copy = spec.copyLen ?? bytes.length;
    if (cap < copy)
        return -2;
    new Uint8Array(memory.buffer, dst >>> 0, copy).set(bytes.subarray(0, copy));
    return copy;
}

const scenarios = {
    argc257: { argc: 257 },
    envc257: { argc: 1, envc: 257 },
    oneTooLong: { argc: 1, argLen: 8192 },
    nulInside: { argc: 1, argBytes: Buffer.from([0x61, 0x00, 0x62]) },
    shortCopy: { argc: 1, argLen: 3, copyLen: 2 },
    indexOutOfRange: { argc: 1, argReturn: -1 },
};

const spec = scenarios[scenario];
if (spec === undefined)
    throw new Error(`unknown scenario ${scenario}`);

const imports = {
    env: {
        __x64_host_argc: () => spec.argc,
        __x64_host_envc: () => spec.envc ?? 0,
        __x64_host_arg: (index, dst, cap) => answer(spec, index, dst, cap),
        __x64_host_env: () => -1,
        __x64_host_fd_write(fd, ptr, len) {
            const chunk = Buffer.from(new Uint8Array(memory.buffer, ptr >>> 0, len));
            (fd === 2 ? errChunks : outChunks).push(chunk);
            return len;
        },
        __x64_host_fd_read: () => 0,
        __x64_host_fd_close: () => 0,
        __x64_host_clock_gettime: () => 0,
        __x64_host_getpid: () => 1,
        __x64_host_exit(code) {
            throw { x64exit: code };
        },
    },
};

const instance = new WebAssembly.Instance(
    new WebAssembly.Module(readFileSync(wasmPath)), imports);
memory = instance.exports.memory;
try {
    instance.exports._start();
} catch (error) {
    if (error && error.x64exit !== undefined)
        exitCode = error.x64exit;
    else if (error instanceof WebAssembly.RuntimeError)
        exitCode = 134;
    else
        throw error;
}
writeFileSync(outPath, Buffer.concat(outChunks));
writeFileSync(errPath, Buffer.concat(errChunks));
console.log(`exit=${exitCode}`);
LIMITS_MJS_EOF

# run_limit <scenario> <expected-exit> <expected-stderr-regex>
run_limit() {
    tag="limit-$1"
    if lock "$NODE" "$WORK/limits.mjs" "$WORK/rsp.wasm" "$1" \
            "$WORK/$tag.out" "$WORK/$tag.err" >"$WORK/$tag.exit" 2>"$WORK/$tag.log"; then
        :
    else
        cat "$WORK/$tag.log"
        bad "the $1 scenario crashed the harness"
        return
    fi
    if [ "$(cat "$WORK/$tag.exit" 2>/dev/null)" = "exit=$2" ]; then
        ok "$1: fail closed with exit $2"
    else
        bad "$1: exit $(cat "$WORK/$tag.exit" 2>/dev/null), want exit=$2"
    fi
    if [ -s "$WORK/$tag.out" ]; then
        bad "$1: the guest produced $(wc -c <"$WORK/$tag.out") bytes before failing"
    else
        ok "$1: no guest output before the failure"
    fi
    if grep -q "$3" "$WORK/$tag.err"; then
        ok "$1: stderr says $3"
    else
        bad "$1: stderr does not say $3: $(cat "$WORK/$tag.err")"
    fi
}

run_limit argc257 1 'x64lang: argv/env exceed the M3 stack budget'
if grep -q 'x64lang: argc=257 envc=0' "$WORK/limit-argc257.err"; then
    ok "argc257: the second diagnostic line has argc=257 envc=0"
else
    bad "argc257: the second diagnostic line is $(sed -n 2p "$WORK/limit-argc257.err")"
fi
run_limit envc257 1 'envc=257'
run_limit oneTooLong 1 'bytes=8193 limit=49152'
run_limit nulInside 1 'x64lang: host argv/env violates the process interface'
run_limit shortCopy 1 'x64lang: host argv/env violates the process interface'
run_limit indexOutOfRange 1 'x64lang: host argv/env violates the process interface'

finish
