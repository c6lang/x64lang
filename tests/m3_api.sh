#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_api.sh — M3-3b: the DOM-free core and the public ESM API.
#
# One command, four legs:
#
#   imports   wasm/host-node.mjs is a re-export shim and js/api.mjs is the same
#             createRuntime; all three error classes are exported;
#   hello     the same fixture through { wasm: bytes }, a compiled Module and
#             { path }: exit 0, exact stdout, capture equals sink bytes;
#   traps     badcall and smc report exit 132 with an X64TrapError that carries
#             kind/where/bytes/symbol, and exit(7) is a plain status 7;
#   options   bad shapes are X64HostError 'options'/'wasm', cacheDir is Node
#             only, dispose is idempotent, a second run is 'disposed'.
#
# The static checks pin the split: js/core.mjs has no node:* import, no process
# global and no Node byte-global identifier; wasm/host-node.mjs only re-exports.
#
# usage: tests/m3_api.sh        offline; every build/run is serialised with
#                               flock $LOCK. Last line: PASS: m3 api
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m3-api
EXPECTED=tests/expected
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 api"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 api"
    exit 0
}

for tool in "$CLANG" "$GCC" "$NODE"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_api.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x scripts/build-wasm.sh ]; then
    echo "m3_api.sh: scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
fi

# The documented invocation is `flock $LOCK tests/m3_api.sh`; the outer flock
# keeps its fd open, so a child flock on the same file would block forever.
# Skip the inner flock when the lock is already inherited (same rule as
# tests/run.sh and tests/m3_args.sh).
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
# Static checks first: they cost nothing and catch an accidental second copy
# of the host in wasm/host-node.mjs before anything is built.
# ---------------------------------------------------------------------------
say "static: core is DOM/Node free and host-node is a shim"
if grep -n "from 'node:" js/core.mjs >"$WORK/core-node.log"; then
    cat "$WORK/core-node.log"
    bad "js/core.mjs imports node:*"
else
    ok "js/core.mjs has no node:* import"
fi
if grep -n "process\.\|Buffer" js/core.mjs >"$WORK/core-globals.log"; then
    cat "$WORK/core-globals.log"
    bad "js/core.mjs names a Node global"
else
    ok "js/core.mjs has no process/Node byte-global identifier"
fi
if grep -q "from '../js/api.mjs'" wasm/host-node.mjs \
        && grep -q '^export {' wasm/host-node.mjs; then
    ok "wasm/host-node.mjs re-exports ../js/api.mjs"
else
    bad "wasm/host-node.mjs does not look like a re-export shim"
fi
shim_lines=$(wc -l <wasm/host-node.mjs)
if [ "$shim_lines" -le 40 ]; then
    ok "wasm/host-node.mjs stays a ${shim_lines}-line shim"
else
    bad "wasm/host-node.mjs is $shim_lines lines; the implementation is duplicated"
fi
if grep -q "from './node-api.mjs'" js/api.mjs; then
    bad "js/api.mjs imports node-api.mjs statically"
else
    ok "js/api.mjs loads the Node helpers lazily"
fi
for f in js/core.mjs js/api.mjs js/node-api.mjs wasm/host-node.mjs; do
    if lock "$NODE" --check "$f" >"$WORK/check.log" 2>&1; then
        ok "node --check $f"
    else
        cat "$WORK/check.log"
        bad "node --check $f failed"
    fi
done

# ---------------------------------------------------------------------------
# Build the front end and the fixtures: hello (exit 0 + bytes), badcall and
# smc_trap (structured traps), and a generated exit(7) guest.
# ---------------------------------------------------------------------------
say "build x64lang and the API fixtures"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "build.sh produced build/x64lang"
else
    cat "$WORK/build.log"
    bad "build.sh failed"
    finish
fi

FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
-Wl,--unresolved-symbols=ignore-all"

# build_fixture <source> <output> <flags>
build_fixture() {
    if lock "$GCC" $3 "$1" -o "$2"; then
        ok "gcc built $2"
    else
        bad "cannot build the $2 fixture"
    fi
}

build_fixture tests/fixtures/hello.c "$WORK/hello" "$FIXTURE_FLAGS"
build_fixture tests/fixtures/m2/badcall.c "$WORK/badcall" "$M2_MAIN_FLAGS"
build_fixture tests/fixtures/m2/smc_trap.c "$WORK/smc_trap" "$M2_MAIN_FLAGS"

cat >"$WORK/exit7.c" <<'EXIT7_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_api.sh: exit_group(7) straight from _start. */
#define SYS_exit_group 231

void _start(void)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit_group), "D"(7L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
EXIT7_C_EOF
build_fixture "$WORK/exit7.c" "$WORK/exit7" "$FIXTURE_FLAGS"
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# build_wasm <elf> <output> <tag>
build_wasm() {
    if lock ./scripts/build-wasm.sh "$1" "$2" >"$WORK/$3-wasm.log" 2>&1; then
        ok "build-wasm.sh built $2"
    else
        cat "$WORK/$3-wasm.log"
        bad "build-wasm.sh could not build $2"
    fi
}

build_wasm "$WORK/hello" "$WORK/hello.wasm" hello
build_wasm "$WORK/badcall" "$WORK/badcall.wasm" badcall
build_wasm "$WORK/smc_trap" "$WORK/smc_trap.wasm" smc_trap
build_wasm "$WORK/exit7" "$WORK/exit7.wasm" exit7
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# ---------------------------------------------------------------------------
# The Node harness: imports, wasm input forms, traps, exit(7), options,
# dispose and the direct core helpers.
# ---------------------------------------------------------------------------
cat >"$WORK/api_main.mjs" <<'API_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_api.sh: exercise the M3-3b public surface. */
import { readFileSync } from 'node:fs';
import {
    createRuntime as shimCreateRuntime,
    X64Exit,
    X64TrapError,
    X64HostError,
} from '../../wasm/host-node.mjs';
import * as api from '../../js/api.mjs';
import {
    collectSink,
    normaliseOptions,
    readWasmInput,
    runModule,
} from '../../js/core.mjs';

const [helloPath, badcallPath, smcPath, exitPath, expectedPath] =
    process.argv.slice(2);
const helloBytes = readFileSync(helloPath);
const want = readFileSync(expectedPath);
const MIB = 1024 * 1024;
let checks = 0;

function ok(text) {
    checks += 1;
    console.log(`ok: ${text}`);
}

function check(condition, text) {
    if (!condition) {
        console.error(`FAIL: ${text}`);
        process.exit(1);
    }
    ok(text);
}

function collector() {
    const chunks = [];
    return {
        sink: {
            write(bytes) {
                chunks.push(Buffer.from(bytes));
            },
        },
        bytes() {
            return Buffer.concat(chunks);
        },
    };
}

async function expectReject(fn, code, text) {
    let error = null;
    try {
        await fn();
    } catch (caught) {
        error = caught;
    }
    check(error instanceof X64HostError && error.code === code,
        `${text} (code=${error === null ? 'none' : error.code})`);
}

/* --- imports and error classes ----------------------------------------- */
check(shimCreateRuntime === api.createRuntime,
    'wasm/host-node.mjs and js/api.mjs share one createRuntime');
check(api.X64Exit === X64Exit && api.X64TrapError === X64TrapError
    && api.X64HostError === X64HostError,
    'the three error classes are re-exported identically');
const guestExit = new X64Exit(263);
check(guestExit instanceof Error && guestExit.name === 'X64Exit'
    && guestExit.code === 7,
    'X64Exit keeps its name and code & 0xff');
const trapShape = new X64TrapError({ kind: 'trap', where: 1, value: 3 });
check(trapShape instanceof Error && trapShape.name === 'X64TrapError'
    && trapShape.kind === 'trap' && trapShape.reason === 3
    && typeof trapShape.panel === 'string',
    'X64TrapError is exported with its structured fields');
const hostShape = new X64HostError('options', 'shape');
check(hostShape instanceof Error && hostShape.name === 'X64HostError'
    && hostShape.code === 'options',
    'X64HostError carries its stable code');
check(typeof collectSink === 'function' && typeof readWasmInput === 'function'
    && typeof normaliseOptions === 'function' && typeof runModule === 'function',
    'js/core.mjs exports the documented surface');

/* --- direct core helpers ----------------------------------------------- */
const cap = collectSink(2);
const capBytes = new Uint8Array([1, 2, 3, 4]);
cap.write(capBytes);
capBytes[0] = 99;
check(cap.toBytes().length === 2 && cap.toBytes()[0] === 1 && cap.truncated,
    'collectSink caps at the limit, copies, and reports truncation');
const copy = cap.toBytes();
copy[0] = 77;
check(cap.toBytes()[0] === 1, 'collectSink.toBytes() returns an independent copy');
cap.write(new Uint8Array([9]));
check(cap.toBytes().length === 2, 'collectSink keeps accepting writes after the cap');

const raw = new Uint8Array([0x00, 0x61, 0x73, 0x6d]);
const resolved = await readWasmInput(raw);
raw[0] = 0xff;
check(resolved instanceof Uint8Array && resolved[0] === 0x00,
    'readWasmInput copies view bytes instead of aliasing them');
const compiled = new WebAssembly.Module(helloBytes);
check(await readWasmInput(compiled) === compiled,
    'readWasmInput passes a compiled Module through');
const fetched = await readWasmInput({ url: 'x64lang://hello' },
    { fetch: async () => helloBytes });
check(fetched.length === helloBytes.length && fetched[0] === 0x00,
    'readWasmInput uses an injected fetch');
await expectReject(() => readWasmInput(42), 'options',
    'readWasmInput rejects a bad shape');
await expectReject(() => readWasmInput({ path: 'x' }), 'options',
    'readWasmInput without a reader rejects { path }');
await expectReject(() => readWasmInput({ url: 'x64lang://x' },
    { fetch: async () => { throw new Error('offline'); } }), 'wasm',
    'readWasmInput turns a fetch failure into X64HostError wasm');

const stdin = new Uint8Array([1, 2, 3]);
const normalised = normaliseOptions({ wasm: helloBytes, stdin });
stdin[0] = 9;
check(normalised.stdin[0] === 1
    && normalised.captureLimit === 8 * MIB
    && normalised.maxOutputBytes === 64 * MIB,
    'normaliseOptions copies stdin and applies the documented defaults');
const bounded = normaliseOptions({
    wasm: helloBytes,
    captureLimit: 0,
    maxOutputBytes: 256 * MIB,
    cacheDir: process.cwd(),
}, { node: true });
check(bounded.captureLimit === 0 && bounded.maxOutputBytes === 256 * MIB
    && bounded.cacheDir === process.cwd(),
    'normaliseOptions accepts the limits and a Node cacheDir');
let typeError = null;
try {
    normaliseOptions({ wasm: helloBytes, argv: [] });
} catch (error) {
    typeError = error;
}
check(typeError instanceof TypeError,
    'normaliseOptions keeps the M3-1 TypeError for an empty argv');

/* --- hello through every wasm input form ------------------------------- */
async function runHello(label, input, asFunction) {
    const out = collector();
    const err = collector();
    const stdout = asFunction
        ? (bytes) => out.sink.write(bytes)
        : out.sink;
    const runtime = await shimCreateRuntime({ wasm: input, stdout, stderr: err.sink });
    const result = await runtime.run();
    check(result.exitCode === 0, `hello via ${label} exits 0`);
    check(Buffer.from(result.stdoutBytes).equals(want),
        `hello via ${label}: captured stdout is exact`);
    check(out.bytes().equals(want),
        `hello via ${label}: sink bytes equal the capture`);
    check(err.bytes().length === 0 && result.stderrBytes.length === 0,
        `hello via ${label}: stderr is empty`);
    check(result.error === undefined && result.cache === 'off'
        && result.truncated.stdout === false && result.truncated.stderr === false,
        `hello via ${label}: no error, cache off, no truncation`);
    return runtime;
}

const bytesRuntime = await runHello('{ wasm: bytes }', helloBytes, true);
const moduleRuntime = await runHello('WebAssembly.Module',
    new WebAssembly.Module(helloBytes), false);
const pathRuntime = await runHello('{ path }', { path: helloPath }, false);

/* --- snapshots and the legacy shape ------------------------------------ */
const argvIn = ['prog', 'alpha'];
const envIn = { FOO: 'bar' };
const snapRuntime = await shimCreateRuntime({
    wasm: { bytes: helloBytes }, argv: argvIn, env: envIn,
    stdout: { write() {} }, stderr: { write() {} },
});
argvIn[0] = 'changed';
envIn.FOO = 'changed';
check(snapRuntime.argv[0] === 'prog' && snapRuntime.env.FOO === 'bar',
    'argv/env snapshots do not leak later caller edits');
await snapRuntime.dispose();
check(bytesRuntime.argv.length === 0 && Object.keys(bytesRuntime.env).length === 0,
    'legacy runtime exposes [] and {}');
await moduleRuntime.dispose();
await pathRuntime.dispose();

/* --- structured traps and exit(7) -------------------------------------- */
async function runFixture(path, label) {
    const out = collector();
    const err = collector();
    const runtime = await shimCreateRuntime({
        wasm: readFileSync(path), stdout: out.sink, stderr: err.sink,
    });
    const result = await runtime.run();
    return { runtime, result, out: out.bytes(), err: err.bytes() };
}

const badcall = await runFixture(badcallPath, 'badcall');
check(badcall.result.exitCode === 132, 'badcall exits 132');
check(badcall.result.error instanceof X64TrapError,
    'badcall result.error is an X64TrapError');
check(badcall.result.trap === badcall.result.error
    && badcall.runtime.lastTrap() === badcall.result.error,
    'badcall exposes the same trap on the result and lastTrap()');
check(badcall.result.error.kind === 'trap'
    && badcall.result.error.where === 3735928559
    && badcall.result.error.reason === 4,
    'badcall trap carries kind/where/reason');
check(badcall.result.error.bytes.length === 0
    && badcall.result.error.symbol === null
    && badcall.result.error.module === null,
    'badcall trap has no bytes, symbol or module');
check(badcall.result.error.exitCode === 132,
    'badcall trap carries exit status 132');
check(badcall.err.toString('utf8')
    .includes('x64lang: guest trap at 0x00000000deadbeef reason 4'),
    'badcall keeps the stable stderr line');

const smc = await runFixture(smcPath, 'smc');
check(smc.result.exitCode === 132, 'smc exits 132');
check(smc.result.error instanceof X64TrapError
    && smc.result.error.kind === 'smc', 'smc result.error is a kind=smc trap');
check(smc.result.error.where === 268439552
    && smc.result.error.addr === 268439552
    && smc.result.error.value === 1,
    'smc trap carries where/addr/width');
check(smc.result.error.bytes.length === 16
    && smc.result.error.symbol === '_start'
    && smc.result.error.module === 'smc_trap'
    && smc.result.error.offset === 0,
    'smc trap carries bytes and the _start symbol');
check(smc.result.error.exitCode === 132, 'smc trap carries exit status 132');
check(smc.err.toString('utf8')
    .includes('x64lang: self-modifying code at 0x0000000010001000'),
    'smc keeps the stable stderr line');

const exited = await runFixture(exitPath, 'exit7');
check(exited.result.exitCode === 7, 'exit(7) is reported as status 7');
check(exited.result.error === undefined, 'a normal guest exit has no error');
check(exited.result.stdoutBytes.length === 0 && exited.result.stderrBytes.length === 0,
    'exit(7) produces no output');

/* --- bad wasm and invalid options -------------------------------------- */
const bogusOut = collector();
const bogusErr = collector();
const bogus = await api.createRuntime({
    wasm: new Uint8Array([0, 1, 2, 3, 4]),
    stdout: bogusOut.sink, stderr: bogusErr.sink,
});
const bogusResult = await bogus.run();
check(bogusResult.exitCode === 1
    && bogusResult.error instanceof X64HostError
    && bogusResult.error.code === 'wasm',
    'uncompilable wasm is exit 1 with X64HostError wasm');
check(bogusErr.bytes().toString('utf8').startsWith('x64lang: wasm trap: '),
    'uncompilable wasm keeps the old wasm-trap diagnostic prefix');

await expectReject(() => api.createRuntime(), 'options',
    'missing options is rejected');
await expectReject(() => api.createRuntime({}), 'options',
    'missing wasm is rejected');
await expectReject(() => api.createRuntime({ wasm: null }), 'options',
    'null wasm is rejected');
await expectReject(() => api.createRuntime({ wasm: { bytes: 7 } }), 'options',
    'a non-byte { bytes } is rejected');
await expectReject(() => api.createRuntime({ wasm: { path: '/no/such/hello.wasm' } }),
    'wasm', 'a missing wasm path is X64HostError wasm');
await expectReject(() => api.createRuntime({ wasm: helloBytes, cacheDir: 'rel/dir' }),
    'options', 'a relative cacheDir is rejected');
await expectReject(() => api.createRuntime({ wasm: helloBytes, captureLimit: -1 }),
    'options', 'a negative captureLimit is rejected');
await expectReject(() => api.createRuntime({ wasm: helloBytes, maxOutputBytes: 0 }),
    'options', 'a zero maxOutputBytes is rejected');
await expectReject(() => api.createRuntime({ wasm: helloBytes, stdout: 7 }),
    'options', 'a non-sink stdout is rejected');
await expectReject(() => api.createRuntime({ wasm: helloBytes, signal: 7 }),
    'options', 'a non-AbortSignal signal is rejected');
await expectReject(() => normaliseOptions({ wasm: helloBytes, cacheDir: process.cwd() }),
    'options', 'browser-like capabilities reject cacheDir');

const cacheOut = collector();
const cacheErr = collector();
const cached = await api.createRuntime({
    wasm: { bytes: helloBytes }, cacheDir: process.cwd(),
    stdout: cacheOut.sink, stderr: cacheErr.sink,
});
const cachedResult = await cached.run();
check(cachedResult.exitCode === 0 && cachedResult.cache === 'off'
    && cacheOut.bytes().equals(want),
    'cacheDir is accepted on Node and the cache field stays off');

/* --- dispose and the single-use runtime -------------------------------- */
const disposable = await api.createRuntime({
    wasm: { bytes: helloBytes }, stdout: { write() {} }, stderr: { write() {} },
});
await disposable.dispose();
await disposable.dispose();
await expectReject(() => disposable.run(), 'disposed',
    'dispose is idempotent and a later run is disposed');

const once = await api.createRuntime({
    wasm: { bytes: helloBytes }, stdout: { write() {} }, stderr: { write() {} },
});
check((await once.run()).exitCode === 0, 'the single-use runtime runs once');
await expectReject(() => once.run(), 'disposed',
    'a second run is rejected as disposed');
await once.dispose();

console.log(`SUMMARY: ${checks} checks`);
API_MJS_EOF

say "run the Node API harness"
if lock "$NODE" "$WORK/api_main.mjs" "$WORK/hello.wasm" "$WORK/badcall.wasm" \
        "$WORK/smc_trap.wasm" "$WORK/exit7.wasm" "$EXPECTED/hello.out" \
        >"$WORK/api_main.log" 2>&1; then
    ok "$(grep -c '^ok:' "$WORK/api_main.log") API checks passed"
else
    cat "$WORK/api_main.log"
    bad "the API harness failed"
fi

finish
