/* SPDX-License-Identifier: MIT */
/* tests/worker_parity.mjs — the Node half of tests/m3_worker.sh (M3-5a).
 *
 * Every check prints `ok: <label>`; a failed one prints `FAIL: <label>` and the
 * script exits 1 after the final summary. Legs are announced with `-- <name>`
 * so the shell can prove that all of them ran:
 *
 *   surface   the public exports, workerUrl and the wasm/host-worker.mjs shim;
 *   options   { path }/{ url } are rejected, the M3-1 argv rules and the
 *             worker factory/limit checks;
 *   shape     exactly one run request with id 1, its argv/env/stdin payload,
 *             the transfer lists and the untouched caller buffers;
 *   parity    the same argv/env/stdin/sinks through createRuntime and
 *             createWorkerRuntime: byte-identical output, equal exit/cache;
 *   lazy      the factory is lazy, runs once, dispose() is idempotent, a second
 *             run is rejected, a Module input works and the default Node
 *             factory runs the fixture;
 *   protocol  raw run/dispose messages against a real Worker (the client API
 *             never sends what this leg sends);
 *   failures  worker 'error', a premature 'exit', a terminal error and a mute
 *             worker object: X64HostError, never a pending promise;
 *   traps     a terminal exit carrying appendix C trap records, rebuilt into
 *             X64TrapError (kind/where/bytes/symbol/panel/exit 132 and 134);
 *   sinks     async sinks are awaited in guest order, a throwing or rejecting
 *             sink is recorded as X64HostError 'host';
 *   budget    captureLimit truncates exactly, a maxOutputBytes crossing
 *             terminates the worker and the chunk is not delivered;
 *   cancel    pre-aborted, abort during a fake and a real run, dispose during a
 *             run, and timeoutMs against a real spinning guest;
 *   trap      a real lifted badcall wasm, when the shell built one.
 *
 * No sleeps are used for synchronisation: chunks and terminal messages are
 * events, the only timer is the timeoutMs deadline under test, and the
 * watchdog at the bottom is a hang detector.
 *
 * usage: node tests/worker_parity.mjs <marks.wasm> <spin.wasm> [badcall.wasm]
 */

import { readFileSync } from 'node:fs';
import { Worker } from 'node:worker_threads';

import {
    createBrowserWorkerFactory,
    createNodeWorkerFactory,
    createRuntime,
    createWorkerRuntime,
    workerUrl,
    X64HostError,
    X64TrapError,
} from '../js/api.mjs';
import { createWorkerHost as moduleHost } from '../js/worker-host.mjs';
import { createWorkerHost as shimHost } from '../wasm/host-worker.mjs';

const marksPath = process.argv[2];
const spinPath = process.argv[3];
const badcallPath = process.argv[4] === undefined ? null : process.argv[4];
if (marksPath === undefined || spinPath === undefined) {
    console.error('usage: node tests/worker_parity.mjs <marks.wasm> <spin.wasm> [badcall.wasm]');
    process.exit(2);
}

const marksBytes = readFileSync(marksPath);
const spinBytes = readFileSync(spinPath);
const hostUrl = new URL('../js/worker-host.mjs', import.meta.url);
const ARGV = ['prog', 'alpha', 'beta'];
const ENV = { FOO: 'bar' };
const STDIN = new TextEncoder().encode('ping');
const WANT_OUT = Buffer.from('out-1\nargc=3 envc=1\nstdin=ping\n');
const WANT_ERR = Buffer.from('err-1\n');
const MIB = 1024 * 1024;

/* A hang detector, not a synchronisation device: every leg waits on messages,
 * and a run that never settles keeps the loop (and this timer) alive. */
const watchdog = setTimeout(() => {
    console.error('FAIL: worker parity timed out with a run still pending');
    process.exit(1);
}, 120000);

let checks = 0;
let failures = 0;

function ok(label) {
    checks += 1;
    console.log(`ok: ${label}`);
}

function check(condition, label, detail) {
    if (condition) {
        ok(label);
        return;
    }
    failures += 1;
    console.error(`FAIL: ${label}${detail === undefined ? '' : ` (${detail})`}`);
}

function leg(name) {
    console.log(`-- ${name}`);
}

function decode(bytes) {
    return Buffer.from(bytes).toString('utf8');
}

function sameBytes(left, right) {
    return Buffer.from(left).equals(Buffer.from(right));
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

async function errorOf(fn) {
    try {
        await fn();
    } catch (error) {
        return error;
    }
    return null;
}

function immediate() {
    return new Promise((resolve) => setImmediate(resolve));
}

function newWorker() {
    return new Worker(hostUrl);
}

/* ---- fake WorkerLike objects (types/worker.d.ts) ------------------------ */

/* `plan` runs from a microtask after the request was posted, so the client has
 * already subscribed to every event form before the fake emits anything. */
function fakeWorker(plan) {
    const listeners = new Map();
    const worker = {
        posted: [],
        terminated: 0,
        postMessage(message, transfer) {
            worker.posted.push({ message, transfer });
            if (typeof plan === 'function')
                queueMicrotask(() => plan(worker));
        },
        terminate() {
            worker.terminated += 1;
            return Promise.resolve(0);
        },
        on(type, listener) {
            listeners.set(type, listener);
        },
        emit(type, value) {
            const listener = listeners.get(type);
            if (typeof listener === 'function')
                listener(value);
        },
    };
    return worker;
}

function exitPlan(exitCode, error) {
    return (worker) => worker.emit('message', {
        type: 'exit',
        id: 1,
        exitCode,
        cache: 'off',
        ...(error === undefined ? {} : { error }),
    });
}

const TRAP_PAYLOAD = {
    name: 'X64TrapError',
    kind: 'trap',
    message: 'undefined instruction at 0x0000000000401000 (reason 3)',
    where: '0x0000000000401000',
    reason: 3,
    addr: null,
    value: null,
    bytes: '0f0b',
    symbol: '_start',
    module: 'badop',
    offset: 0,
    exitCode: 132,
};

const BAD_ADDR_PAYLOAD = {
    name: 'X64TrapError',
    kind: 'bad_addr',
    message: 'bad guest address at 0x0000000000401000 (width 4)',
    where: '0x0000000000401000',
    reason: null,
    addr: '0x0000000000401000',
    value: '0x0000000000000004',
    bytes: '',
    symbol: null,
    module: null,
    offset: null,
    exitCode: 134,
};

/* ---- real-worker run helpers ------------------------------------------- */

async function runMainThread(bytes, options = {}) {
    const out = collector();
    const err = collector();
    const runtime = await createRuntime({
        wasm: bytes,
        stdout: out.sink,
        stderr: err.sink,
        ...options,
    });
    const result = await runtime.run();
    await runtime.dispose();
    return { result, out: out.bytes(), err: err.bytes() };
}

async function runWorkerRuntime(bytes, options = {}) {
    const out = collector();
    const err = collector();
    const runtime = await createWorkerRuntime({
        wasm: bytes,
        stdout: out.sink,
        stderr: err.sink,
        ...options,
    });
    const result = await runtime.run();
    await runtime.dispose();
    return { result, out: out.bytes(), err: err.bytes() };
}

/* A raw protocol session: post the requests to the real worker entry and wait
 * for the terminal message of `terminalId`. This is createWorkerRuntime without
 * its API guards, so the test can drive the protocol directly. */
async function rawSession(requests, terminalId) {
    const worker = newWorker();
    const received = [];
    const terminal = new Promise((resolve, reject) => {
        worker.on('message', (message) => {
            received.push(message);
            if ((message.type === 'exit' || message.type === 'error')
                    && message.id === terminalId) {
                resolve(message);
            }
        });
        worker.on('error', reject);
        worker.on('exit', (code) => reject(new Error(`worker exited early with ${code}`)));
    });
    for (const request of requests)
        worker.postMessage(request);
    let message = null;
    try {
        message = await terminal;
    } finally {
        await worker.terminate();
    }
    return { received, terminal: message };
}

function chunksOf(received, type) {
    return Buffer.concat(received
        .filter((message) => message.type === type)
        .map((message) => Buffer.from(message.data)));
}

/* ------------------------------------------------------------------------- */
leg('surface');
check(marksBytes.length > 8 && marksBytes[0] === 0x00 && marksBytes[1] === 0x61
    && marksBytes[2] === 0x73 && marksBytes[3] === 0x6d, 'the parity fixture is a wasm module');
check(typeof createWorkerRuntime === 'function' && typeof createRuntime === 'function',
    'js/api.mjs exports both runtimes');
check(typeof createNodeWorkerFactory === 'function'
    && typeof createBrowserWorkerFactory === 'function', 'js/api.mjs exports both factories');
check(workerUrl instanceof URL && workerUrl.pathname.endsWith('/js/worker-host.mjs'),
    'workerUrl points at js/worker-host.mjs', String(workerUrl));
check(typeof await createNodeWorkerFactory() === 'function',
    'createNodeWorkerFactory resolves to a factory');
check(typeof createBrowserWorkerFactory(workerUrl) === 'function',
    'createBrowserWorkerFactory returns a factory');
check(shimHost === moduleHost, 'wasm/host-worker.mjs re-exports the new host');

/* ------------------------------------------------------------------------- */
leg('options');
const pathError = await errorOf(() => createWorkerRuntime({ wasm: { path: '/no/such.wasm' } }));
check(pathError instanceof X64HostError && pathError.code === 'options',
    'wasm { path } is an options error', pathError === null ? 'no error' : pathError.code);
check(pathError !== null && pathError.message.includes('read it first'),
    'the { path } error tells the caller to read it first');
const urlError = await errorOf(() =>
    createWorkerRuntime({ wasm: { url: 'http://127.0.0.1/x.wasm' } }));
check(urlError instanceof X64HostError && urlError.code === 'options'
    && urlError.message.includes('fetch it first'), 'wasm { url } is an options error');
const shapeError = await errorOf(() => createWorkerRuntime({ wasm: 7 }));
check(shapeError instanceof X64HostError && shapeError.code === 'options',
    'a non-wasm value is an options error');
const emptyArgv = await errorOf(() => createWorkerRuntime({ wasm: marksBytes, argv: [] }));
check(emptyArgv instanceof TypeError, 'an empty argv keeps the M3-1 TypeError');
const nulArgv = await errorOf(() => createWorkerRuntime({ wasm: marksBytes, argv: ['a\u0000b'] }));
check(nulArgv instanceof TypeError, 'a NUL in argv keeps the M3-1 TypeError');
const badFactory = await errorOf(() => createWorkerRuntime({ wasm: marksBytes, workerFactory: 7 }));
check(badFactory instanceof X64HostError && badFactory.code === 'options',
    'a non-function workerFactory is an options error');
const badUrl = await errorOf(() => createWorkerRuntime({ wasm: marksBytes, workerUrl: 7 }));
check(badUrl instanceof X64HostError && badUrl.code === 'options',
    'a non-URL workerUrl is an options error');
const zeroTimeout = await errorOf(() => createWorkerRuntime({ wasm: marksBytes, timeoutMs: 0 }));
check(zeroTimeout instanceof X64HostError && zeroTimeout.code === 'options',
    'timeoutMs=0 is an options error, as on the main thread');
const badCapture = await errorOf(() =>
    createWorkerRuntime({ wasm: marksBytes, captureLimit: -1 }));
check(badCapture instanceof X64HostError && badCapture.code === 'options',
    'a negative captureLimit is an options error');
const hugeStdin = await errorOf(() => createWorkerRuntime({
    wasm: marksBytes,
    stdin: new Uint8Array(64 * MIB + 1),
}));
check(hugeStdin instanceof X64HostError && hugeStdin.code === 'options',
    'stdin keeps the 64 MiB cap');

/* ------------------------------------------------------------------------- */
leg('shape');
const shapeFake = fakeWorker(exitPlan(0));
const shapeRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    argv: ARGV,
    env: ENV,
    stdin: STDIN,
    workerFactory: () => shapeFake,
});
const shapeResult = await shapeRuntime.run();
check(shapeResult.exitCode === 0, 'the fake run resolves its exit status');
check(shapeFake.posted.length === 1, 'exactly one run request is posted',
    String(shapeFake.posted.length));
const sent = shapeFake.posted[0].message;
check(sent.type === 'run' && sent.id === 1, 'the request is run id 1');
check(Array.isArray(sent.argv) && sent.argv.length === 3 && sent.argv[2] === 'beta',
    'the request carries the argv snapshot');
check(sent.env !== undefined && sent.env.FOO === 'bar', 'the request carries the env snapshot');
check(sent.stdin instanceof Uint8Array && decode(sent.stdin) === 'ping',
    'the request carries the stdin bytes');
check(sent.maxOutputBytes === 64 * MIB, 'the request carries the default output budget');
check(Array.isArray(shapeFake.posted[0].transfer)
    && shapeFake.posted[0].transfer.length === 1, 'the wasm copy is transferred');
check(marksBytes[0] === 0x00, "the caller's wasm view is not detached");
check(shapeFake.posted[0].transfer.indexOf(marksBytes.buffer) < 0,
    "the caller's wasm buffer is never transferred");
await shapeRuntime.dispose();

const transferStdin = new Uint8Array([4, 5, 6]);
const transferFake = fakeWorker(exitPlan(0));
const transferRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    stdin: transferStdin,
    transferStdin: true,
    workerFactory: () => transferFake,
});
const transferResult = await transferRuntime.run();
check(transferResult.exitCode === 0, 'the transferStdin run resolves');
check(transferFake.posted[0].transfer.length === 2,
    'transferStdin adds the stdin snapshot buffer to the transfer list');
check(transferStdin.length === 3, "transferStdin never detaches the caller's buffer");
await transferRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('parity');
let factoryCalls = 0;
const countingFactory = () => {
    factoryCalls += 1;
    return newWorker();
};
const workerOut = collector();
const workerErr = collector();
const parityRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    argv: ARGV,
    env: ENV,
    stdin: STDIN,
    stdout: workerOut.sink,
    stderr: workerErr.sink,
    workerFactory: countingFactory,
});
check(factoryCalls === 0, 'the worker factory is not called before run()');
const workerResult = await parityRuntime.run();
check(factoryCalls === 1, 'the factory ran exactly once for the run');
check(workerResult.exitCode === 9, 'the worker fixture exits 9',
    String(workerResult.exitCode));
check(workerOut.bytes().equals(WANT_OUT),
    'run() resolved only after every stdout chunk arrived');
check(workerErr.bytes().equals(WANT_ERR), 'the worker stderr sink is exact');
check(decode(workerResult.stdoutBytes) === WANT_OUT.toString('utf8'),
    'the worker stdout capture is exact');
check(sameBytes(workerResult.stderrBytes, WANT_ERR), 'the worker stderr capture is exact');
check(workerResult.error === undefined, 'a normal worker exit carries no error');
check(workerResult.cache === 'off', 'both threads report cache off');
check(workerResult.truncated.stdout === false && workerResult.truncated.stderr === false,
    'nothing was truncated');
check(parityRuntime.argv[0] === 'prog' && Object.isFrozen(parityRuntime.argv),
    'the worker runtime exposes a frozen argv snapshot');
check(parityRuntime.env.FOO === 'bar' && Object.isFrozen(parityRuntime.env),
    'the worker runtime exposes a frozen env snapshot');

const main = await runMainThread(marksBytes, {
    argv: ARGV,
    env: ENV,
    stdin: STDIN,
});
check(main.result.exitCode === workerResult.exitCode,
    'the worker and main-thread exit codes are equal');
check(sameBytes(main.result.stdoutBytes, workerResult.stdoutBytes),
    'the worker stdout capture is byte-identical to the main thread');
check(sameBytes(main.result.stderrBytes, workerResult.stderrBytes),
    'the worker stderr capture is byte-identical to the main thread');
check(main.out.equals(workerOut.bytes()) && main.err.equals(workerErr.bytes()),
    'the sink bytes are identical between threads');
check(main.result.cache === workerResult.cache, 'the cache fields are equal');

const reused = await errorOf(() => parityRuntime.run());
check(reused instanceof X64HostError && reused.code === 'worker',
    'a second run is rejected as a worker error',
    reused === null ? 'no error' : reused.code);
await parityRuntime.dispose();
await parityRuntime.dispose();
check(true, 'dispose() is idempotent after the run');
const afterDispose = await errorOf(() => parityRuntime.run());
check(afterDispose instanceof X64HostError && afterDispose.code === 'disposed',
    'run() after dispose is rejected as disposed');

/* ------------------------------------------------------------------------- */
leg('lazy');
const idle = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => {
        factoryCalls += 1;
        return newWorker();
    },
});
const idleBefore = factoryCalls;
await idle.dispose();
await idle.dispose();
check(factoryCalls === idleBefore, 'dispose() before run() creates no worker');
const idleRun = await errorOf(() => idle.run());
check(idleRun instanceof X64HostError && idleRun.code === 'disposed',
    'a disposed runtime that never ran rejects run() with disposed');

const defaultRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    argv: ARGV,
    env: ENV,
    stdin: STDIN,
    stdout: collector().sink,
    stderr: collector().sink,
});
const defaultResult = await defaultRuntime.run();
check(defaultResult.exitCode === 9
    && decode(defaultResult.stdoutBytes) === WANT_OUT.toString('utf8'),
    'the default Node factory runs the fixture');
await defaultRuntime.dispose();

const moduleRuntime = await createWorkerRuntime({
    wasm: new WebAssembly.Module(marksBytes),
    argv: ARGV,
    env: ENV,
    stdin: STDIN,
    stdout: collector().sink,
    stderr: collector().sink,
});
const moduleResult = await moduleRuntime.run();
check(moduleResult.exitCode === 9 && sameBytes(moduleResult.stdoutBytes, WANT_OUT),
    'a compiled Module is structured-cloned to the worker');
await moduleRuntime.dispose();

const noWorker = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: createBrowserWorkerFactory(workerUrl),
});
const noWorkerResult = await noWorker.run();
check(noWorkerResult.exitCode === 1 && noWorkerResult.error instanceof X64HostError
    && noWorkerResult.error.code === 'worker',
    'a browser factory on Node reports a worker error', String(noWorkerResult.error));
await noWorker.dispose();

/* ------------------------------------------------------------------------- */
leg('protocol');
const disposedSession = await rawSession([
    { type: 'dispose', id: 1 },
    { type: 'run', id: 2, wasm: marksBytes, stdin: new TextEncoder().encode('x') },
], 2);
check(disposedSession.terminal.type === 'error'
    && disposedSession.terminal.error.code === 'disposed',
    'a run after dispose is a terminal disposed error');
check(disposedSession.terminal.id === 2, 'the terminal error keeps the request id');
check(disposedSession.received.every((message) => message.id !== 1),
    'dispose itself has no reply');

const defaultIdSession = await rawSession([
    { type: 'run', wasm: marksBytes, stdin: new TextEncoder().encode('x') },
], 1);
check(defaultIdSession.terminal.type === 'exit' && defaultIdSession.terminal.exitCode === 9,
    'a run without an id answers with id 1 and exits 9');
check(chunksOf(defaultIdSession.received, 'stdout').toString('utf8')
    === 'out-1\nargc=-1 envc=0\nstdin=x\n',
    'no argv/env keeps the M2 (argc=-1) mode',
    JSON.stringify(chunksOf(defaultIdSession.received, 'stdout').toString('utf8')));

const emptyArgvSession = await rawSession([
    { type: 'run', id: 3, wasm: marksBytes, argv: [] },
], 3);
check(emptyArgvSession.terminal.type === 'exit' && emptyArgvSession.terminal.exitCode === 9,
    'an empty argv is treated as omitted, keeping the M1 smoke green');
check(chunksOf(emptyArgvSession.received, 'stdout').toString('utf8')
    === 'out-1\nargc=-1 envc=0\nstdin=\n',
    'the empty-argv run stays in legacy mode');

const badArgvSession = await rawSession([
    { type: 'run', id: 4, wasm: marksBytes, argv: 'nope' },
], 4);
check(badArgvSession.terminal.type === 'error'
    && badArgvSession.terminal.error.code === 'options',
    'a malformed argv is a terminal options error');
check(badArgvSession.terminal.exitCode === 1, 'a worker-side option failure exits 1');

const badWasmSession = await rawSession([
    { type: 'run', id: 5, wasm: new Uint8Array([0, 1, 2, 3]) },
], 5);
check(badWasmSession.terminal.type === 'error'
    && badWasmSession.terminal.error.code === 'wasm',
    'uncompilable wasm is a terminal wasm error, not a crash');

/* ------------------------------------------------------------------------- */
leg('failures');
const crashFake = fakeWorker((worker) => worker.emit('error', new Error('boom')));
const crashRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => crashFake,
});
const crashResult = await crashRuntime.run();
check(crashResult.exitCode === 1 && crashResult.error instanceof X64HostError
    && crashResult.error.code === 'worker',
    "a worker 'error' event becomes X64HostError worker");
check(crashResult.error.message.includes('boom'), 'the worker error text is kept');
check(crashFake.posted.length === 1, 'the failed run posted exactly one request');
await crashRuntime.dispose();

const exitFake = fakeWorker((worker) => worker.emit('exit', 3));
const exitRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => exitFake,
});
const exitResult = await exitRuntime.run();
check(exitResult.exitCode === 1 && exitResult.error instanceof X64HostError
    && exitResult.error.code === 'worker' && exitResult.error.message.includes('terminal'),
    'a premature exit becomes X64HostError worker');
await exitRuntime.dispose();

const deniedFake = fakeWorker((worker) => worker.emit('message', {
    type: 'error',
    id: 1,
    exitCode: 1,
    error: { name: 'X64HostError', code: 'denied', message: 'x64lang: denied', exitCode: 1 },
}));
const deniedRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => deniedFake,
});
const deniedResult = await deniedRuntime.run();
check(deniedResult.exitCode === 1 && deniedResult.error instanceof X64HostError
    && deniedResult.error.code === 'denied', 'a terminal error keeps its code');
check(deniedResult.error.message === 'x64lang: denied', 'a terminal error keeps its message');
await deniedRuntime.dispose();

const muteRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => ({
        postMessage() {},
        terminate() {},
    }),
});
const muteResult = await muteRuntime.run();
check(muteResult.exitCode === 1 && muteResult.error.code === 'worker',
    'a worker object that cannot deliver messages is a worker error, not a hang');
await muteRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('traps');
const trapFake = fakeWorker(exitPlan(132, TRAP_PAYLOAD));
const trapRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => trapFake,
});
const trapResult = await trapRuntime.run();
check(trapResult.exitCode === 132, 'a serialised trap keeps exit 132');
check(trapResult.error instanceof X64TrapError, 'the client rebuilds an X64TrapError');
check(trapResult.trap === trapResult.error, 'the result also exposes the trap');
check(trapResult.error.kind === 'trap' && trapResult.error.where === 0x401000
    && trapResult.error.reason === 3, 'the rebuilt trap carries kind/where/reason');
check(trapResult.error.bytes.length === 2 && trapResult.error.bytes[0] === 0x0f
    && trapResult.error.bytes[1] === 0x0b, 'the hex bytes decode back to a Uint8Array');
check(trapResult.error.symbol === '_start' && trapResult.error.module === 'badop'
    && trapResult.error.offset === 0, 'the trap keeps symbol/module/offset');
check(trapResult.error.exitCode === 132, 'the trap error carries 132');
check(trapResult.error.panel.split('\n')[0]
    === 'X64TrapError: undefined instruction at 0x0000000000401000 (reason 3)',
    'the rebuilt panel head names the instruction and reason');
check(trapResult.error.panel.split('\n').includes('  bytes  0f 0b'),
    'the rebuilt panel shows the instruction bytes');
check(trapResult.error.panel.split('\n').includes('  symbol _start (module badop, offset 0x0)'),
    'the rebuilt panel names the symbol and module');
check(trapResult.error.panel.split('\n').includes('  exit   132'),
    'the rebuilt panel ends with the status');
await trapRuntime.dispose();

const badAddrFake = fakeWorker(exitPlan(134, BAD_ADDR_PAYLOAD));
const badAddrRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => badAddrFake,
});
const badAddrResult = await badAddrRuntime.run();
check(badAddrResult.exitCode === 134 && badAddrResult.error instanceof X64TrapError,
    'a bad-address record keeps exit 134');
check(badAddrResult.error.kind === 'bad_addr' && badAddrResult.error.addr === 0x401000
    && badAddrResult.error.value === 4 && badAddrResult.error.reason === null,
    'the bad-address trap carries addr and width');
check(badAddrResult.error.panel.split('\n')[0]
    === 'X64TrapError: bad guest address at 0x0000000000401000 (width 4)',
    'the bad-address panel head is exact');
await badAddrRuntime.dispose();

const brokenFake = fakeWorker(exitPlan(132, { ...TRAP_PAYLOAD, kind: 'nonsense' }));
const brokenRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => brokenFake,
});
const brokenResult = await brokenRuntime.run();
check(brokenResult.exitCode === 1 && brokenResult.error instanceof X64HostError
    && brokenResult.error.code === 'worker', 'an unreadable trap record is a worker error');
await brokenRuntime.dispose();

const lateFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'exit', id: 1, exitCode: 0, cache: 'off' });
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('late') });
});
const lateRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => lateFake,
});
const lateResult = await lateRuntime.run();
check(lateResult.exitCode === 0 && lateResult.stdoutBytes.length === 0,
    'a message after the terminal one is ignored');
await lateRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('sinks');
const sinkOrder = [];
const asyncFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('one') });
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('two') });
    worker.emit('message', { type: 'exit', id: 1, exitCode: 0, cache: 'off' });
});
const asyncRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => asyncFake,
    stdout: (bytes) => new Promise((resolve) => setImmediate(() => {
        sinkOrder.push(decode(bytes));
        resolve();
    })),
});
const asyncResult = await asyncRuntime.run();
check(asyncResult.exitCode === 0 && sinkOrder.join(',') === 'one,two',
    'run() waits for async sinks in guest order');
await asyncRuntime.dispose();

const throwFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('x') });
    worker.emit('message', { type: 'exit', id: 1, exitCode: 3, cache: 'off' });
});
const throwRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => throwFake,
    stdout: () => {
        throw new Error('sink exploded');
    },
});
const throwResult = await throwRuntime.run();
check(throwResult.exitCode === 3 && throwResult.error instanceof X64HostError
    && throwResult.error.code === 'host', 'a throwing sink keeps the guest status');
check(throwResult.error.message.includes('sink exploded'), 'the sink failure text is kept');
await throwRuntime.dispose();

const rejectFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'stderr', id: 1, data: Buffer.from('y') });
    worker.emit('message', { type: 'exit', id: 1, exitCode: 0, cache: 'off' });
});
const rejectRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => rejectFake,
    stderr: () => Promise.reject(new Error('later failure')),
});
const rejectResult = await rejectRuntime.run();
check(rejectResult.exitCode === 0 && rejectResult.error instanceof X64HostError
    && rejectResult.error.code === 'host'
    && rejectResult.error.message.includes('later failure'),
    'a rejecting async sink is recorded, not an unhandled rejection');
await rejectRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('budget');
const capFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('abc') });
    worker.emit('message', { type: 'stdout', id: 1, data: Buffer.from('xyz') });
    worker.emit('message', { type: 'stderr', id: 1, data: Buffer.from('de') });
    worker.emit('message', { type: 'exit', id: 1, exitCode: 0, cache: 'off' });
});
const capOut = collector();
const capErr = collector();
const capRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => capFake,
    captureLimit: 4,
    stdout: capOut.sink,
    stderr: capErr.sink,
});
const capResult = await capRuntime.run();
check(capResult.exitCode === 0 && capResult.error === undefined,
    'a truncated capture is not an error');
check(decode(capResult.stdoutBytes) === 'abcx' && capResult.truncated.stdout === true,
    'captureLimit truncates stdout exactly');
check(capOut.bytes().toString('utf8') === 'abcxyz',
    'the stdout sink still receives every byte');
check(decode(capResult.stderrBytes) === 'de' && capResult.truncated.stderr === false,
    'the other stream keeps its own cap');
await capRuntime.dispose();

const budgetOut = collector();
const budgetFake = fakeWorker((worker) => {
    worker.emit('message', { type: 'stdout', id: 1, data: new Uint8Array(6) });
    worker.emit('message', { type: 'stdout', id: 1, data: new Uint8Array(6) });
    worker.emit('message', { type: 'exit', id: 1, exitCode: 0, cache: 'off' });
});
const budgetRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => budgetFake,
    maxOutputBytes: 10,
    stdout: budgetOut.sink,
});
const budgetResult = await budgetRuntime.run();
check(budgetResult.exitCode === 1 && budgetResult.error instanceof X64HostError
    && budgetResult.error.code === 'budget', 'a budget crossing resolves exit 1 with budget');
check(budgetFake.terminated >= 1, 'crossing maxOutputBytes terminates the worker');
check(budgetResult.stdoutBytes.length === 6 && budgetOut.bytes().length === 6,
    'the crossing chunk is neither captured nor delivered');
await budgetRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('cancel');
const pre = new AbortController();
pre.abort();
let preCalls = 0;
const preRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    signal: pre.signal,
    workerFactory: () => {
        preCalls += 1;
        return newWorker();
    },
});
const preResult = await preRuntime.run();
check(preResult.exitCode === 1 && preResult.error instanceof X64HostError
    && preResult.error.code === 'aborted', 'a pre-aborted signal resolves aborted');
check(preCalls === 0, 'a pre-aborted signal never calls the factory');
await preRuntime.dispose();

const abortFake = fakeWorker(() => {});
const abortController = new AbortController();
const abortRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    signal: abortController.signal,
    workerFactory: () => abortFake,
});
const abortPending = abortRuntime.run();
await immediate();
abortController.abort();
const abortResult = await abortPending;
check(abortResult.exitCode === 1 && abortResult.error instanceof X64HostError
    && abortResult.error.code === 'aborted', 'aborting a live fake run resolves aborted');
check(abortFake.terminated >= 1, 'aborting a live run terminates the worker');
await abortRuntime.dispose();

const disposeFake = fakeWorker(() => {});
const disposeRuntime = await createWorkerRuntime({
    wasm: marksBytes,
    workerFactory: () => disposeFake,
});
const disposePending = disposeRuntime.run();
await immediate();
await disposeRuntime.dispose();
const disposeResult = await disposePending;
check(disposeResult.exitCode === 1 && disposeResult.error instanceof X64HostError
    && disposeResult.error.code === 'aborted', 'dispose() during a run resolves aborted');
check(disposeFake.terminated === 1, 'dispose() terminates the worker once');
await disposeRuntime.dispose();
check(disposeFake.terminated === 1, 'a second dispose() does not terminate again');

const spinController = new AbortController();
let spinAborted = false;
const spinOut = collector();
const spinRuntime = await createWorkerRuntime({
    wasm: spinBytes,
    signal: spinController.signal,
    stdout: (bytes) => {
        spinOut.sink.write(bytes);
        if (!spinAborted) {
            spinAborted = true;
            spinController.abort();
        }
    },
});
const spinResult = await spinRuntime.run();
check(spinResult.exitCode === 1 && spinResult.error instanceof X64HostError
    && spinResult.error.code === 'aborted', 'aborting a real spinning worker resolves aborted');
check(spinOut.bytes().toString('utf8') === 'spin\n',
    'the bytes produced before the abort are captured');
await spinRuntime.dispose();

const timeoutRuntime = await createWorkerRuntime({ wasm: spinBytes, timeoutMs: 25 });
const timeoutResult = await timeoutRuntime.run();
check(timeoutResult.exitCode === 1 && timeoutResult.error instanceof X64HostError
    && timeoutResult.error.code === 'timeout',
    'timeoutMs terminates a spinning worker and resolves timeout');
await timeoutRuntime.dispose();

/* ------------------------------------------------------------------------- */
leg('trap');
if (badcallPath === null) {
    console.log('skip: the real badcall wasm was not provided; the trap leg used a fake message');
} else {
    const badcallBytes = readFileSync(badcallPath);
    const badcallMain = await runMainThread(badcallBytes);
    const badcallWorker = await runWorkerRuntime(badcallBytes);
    check(badcallWorker.result.exitCode === 132 && badcallMain.result.exitCode === 132,
        'badcall exits 132 on both threads');
    check(badcallWorker.result.error instanceof X64TrapError,
        'the real worker run rebuilds an X64TrapError');
    check(badcallWorker.result.error.kind === 'trap'
        && badcallWorker.result.error.where === 3735928559
        && badcallWorker.result.error.reason === 4,
        'the real trap carries where 0xdeadbeef and reason 4');
    check(badcallWorker.result.error.exitCode === 132, 'the real trap carries 132');
    check(badcallWorker.result.error.symbol === null
        && badcallWorker.result.error.module === null,
        'the real badcall trap has no symbol or module');
    check(badcallWorker.result.error.panel.split('\n')[0]
        === 'X64TrapError: unknown control-flow target at 0x00000000deadbeef (reason 4)',
        'the real panel head names the target and reason');
    check(badcallWorker.err.toString('utf8')
        .includes('x64lang: guest trap at 0x00000000deadbeef reason 4'),
        'the stable guest-trap stderr line crosses the worker boundary');
    check(badcallWorker.err.equals(badcallMain.err),
        'the trap stderr is byte-identical between threads');
    check(sameBytes(badcallWorker.result.stdoutBytes, badcallMain.result.stdoutBytes)
        && sameBytes(badcallWorker.result.stderrBytes, badcallMain.result.stderrBytes),
        'the trap captures are byte-identical between threads');

    const wire = await rawSession([{ type: 'run', id: 1, wasm: badcallBytes }], 1);
    check(wire.terminal.type === 'exit' && wire.terminal.exitCode === 132,
        'the traced guest still reports its exit as a terminal exit message');
    const record = wire.terminal.error;
    check(record !== undefined && record.name === 'X64TrapError'
        && record.kind === 'trap', 'the wire record is appendix C\'s trap object');
    check(record.message === 'unknown control-flow target at 0x00000000deadbeef (reason 4)',
        'the wire message is the panel head without the class prefix',
        record === undefined ? 'no record' : JSON.stringify(record.message));
    check(record.where === '0x00000000deadbeef' && record.reason === 4
        && record.addr === '0x0000000000000000' && record.value === null,
        'the wire record spells its addresses as 16 hex digits');
    check(record.bytes === '' && record.symbol === null && record.module === null
        && record.offset === null, 'the unavailable trap fields are empty, not absent');
    check(record.exitCode === 132, 'the wire record carries 132');
}

/* ------------------------------------------------------------------------- */
clearTimeout(watchdog);
if (failures !== 0) {
    console.error(`FAIL: worker parity (${failures} failure(s))`);
    process.exitCode = 1;
} else {
    console.log(`SUMMARY: ${checks} checks`);
}
