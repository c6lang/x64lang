/* SPDX-License-Identifier: MIT */
/* js/worker-api.mjs — the calling-thread half of the M3 worker protocol: a
 * worker-backed Runtime, the Node and browser factories and the package's
 * worker entry URL (docs/m3-design.md §4.1-§4.7). */

/*
 * createWorkerRuntime() validates the same options as the main-thread
 * createRuntime() (argv/env/stdin snapshots, capture and output limits, signal,
 * timeoutMs) and then posts exactly one run request. Everything that crosses
 * the boundary is resolved here: `{ path }` and `{ url }` inputs are rejected
 * because a worker must never do file or network I/O implicitly, view bytes are
 * copied into an independent buffer, and a compiled Module is structured-
 * cloned (§4.3).
 *
 * The guest runs in the worker, so fd 1/2 arrive as messages. This thread
 * captures each stream, applies the §5.3 sink contract (queue promises, await
 * them before run() resolves, remember the first sink failure), enforces
 * maxOutputBytes on the message stream and turns the terminal message back into
 * a RunResult with a reconstructed X64TrapError. Cancellation is honest: wasm
 * cannot yield, so signal/timeoutMs hard-terminate the worker (§4.4/§4.9).
 *
 * This module has no top-level node:* import and touches no DOM global; the
 * default factory loads node:worker_threads on demand.
 */

import { collectSink, normaliseOptions } from './core.mjs';
import { X64HostError, X64TrapError } from './errors.mjs';

const HOST_ERROR_EXIT = 1;
/* A createWorkerRuntime() sends exactly one run, so the protocol id is 1 (§4.2). */
const RUN_ID = 1;
const DEFAULT_CACHE = 'off';
const CACHE_VALUES = new Set(['off', 'miss', 'hit', 'corrupt']);
const TRAP_BYTES_MAX = 16;
const TRAP_TEXT_MAX = 64;

/* The package's worker entry, for createBrowserWorkerFactory(workerUrl) (§4.7).
 * A browser leg needs this URL; Node callers normally let the default factory
 * pick the entry itself. */
export const workerUrl = new URL('./worker-host.mjs', import.meta.url);

function optionError(detail, cause) {
    return new X64HostError('options', detail, cause);
}

function errorText(error) {
    if (error !== null && error !== undefined && typeof error.message === 'string')
        return error.message;
    return String(error);
}

function isNodeRuntime() {
    return typeof process !== 'undefined'
        && process !== null
        && process.versions !== null
        && process.versions !== undefined
        && typeof process.versions.node === 'string';
}

/* A typed-array or DataView over some buffer. */
function isView(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'number'
        && value.buffer !== null && value.buffer !== undefined;
}

/* A raw byte buffer (ArrayBuffer or its shared sibling): a length and slice()
 * but no offset into another allocation. */
function isRawBytes(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'undefined'
        && typeof value.slice === 'function';
}

/* Only a genuine ArrayBuffer may go into a transfer list; anything else is
 * copied so a cross-realm buffer can never make postMessage throw. */
function isTransferableBuffer(value) {
    return typeof ArrayBuffer !== 'undefined' && value instanceof ArrayBuffer;
}

/**
 * Resolve the worker-side wasm input to bytes or a Module plus its transfer
 * list. `{ path }`/`{ url }` are the caller's job: a worker is not allowed to
 * read files or fetch URLs behind the caller's back (§4.2/§4.3).
 */
function resolveWorkerWasm(input) {
    if (typeof WebAssembly !== 'undefined' && input instanceof WebAssembly.Module)
        return { wasm: input, transfer: [] };
    if (isView(input) || isRawBytes(input)) {
        try {
            if (isRawBytes(input) && isTransferableBuffer(input))
                return { wasm: input, transfer: [input] };
            /* Copy the view into its own buffer so the caller keeps theirs. */
            const bytes = new Uint8Array(input.byteLength);
            if (isView(input))
                bytes.set(new Uint8Array(input.buffer, input.byteOffset, input.byteLength));
            else
                bytes.set(new Uint8Array(input));
            return { wasm: bytes, transfer: [bytes.buffer] };
        } catch (error) {
            throw optionError('wasm bytes are unreadable (detached buffer?)', error);
        }
    }
    if (input !== null && typeof input === 'object') {
        if (input.bytes !== undefined)
            return resolveWorkerWasm(input.bytes);
        if (input.path !== undefined) {
            throw optionError(
                'wasm { path } is not sent to a worker: read it first and pass the bytes');
        }
        if (input.url !== undefined) {
            throw optionError(
                'wasm { url } is not fetched by a worker: fetch it first and pass the bytes');
        }
    }
    throw optionError(
        'wasm must be a WebAssembly.Module, an ArrayBuffer or a typed-array view');
}

/* Appendix C decoding. The calling thread trusts none of these fields: a
 * malformed word becomes null, and bytes are capped at 16. */
function parseHex16(text) {
    if (typeof text !== 'string' || !/^0x[0-9a-fA-F]{1,16}$/.test(text))
        return null;
    const value = Number.parseInt(text.slice(2), 16);
    return Number.isSafeInteger(value) ? value : null;
}

function parseHexBytes(text) {
    if (typeof text !== 'string' || text.length === 0
            || text.length > TRAP_BYTES_MAX * 2 || text.length % 2 !== 0
            || /[^0-9a-fA-F]/.test(text))
        return new Uint8Array(0);
    const bytes = new Uint8Array(text.length / 2);
    for (let i = 0; i < bytes.length; i++)
        bytes[i] = Number.parseInt(text.slice(i * 2, i * 2 + 2), 16);
    return bytes;
}

function intOrNull(value) {
    return Number.isSafeInteger(value) ? value : null;
}

function textOrNull(value) {
    if (typeof value !== 'string' || value.length === 0)
        return null;
    return value.slice(0, TRAP_TEXT_MAX);
}

function restoreTrap(payload) {
    try {
        return new X64TrapError({
            kind: payload.kind,
            where: parseHex16(payload.where),
            reason: intOrNull(payload.reason),
            addr: parseHex16(payload.addr),
            value: parseHex16(payload.value),
            bytes: parseHexBytes(payload.bytes),
            symbol: textOrNull(payload.symbol),
            module: textOrNull(payload.module),
            offset: intOrNull(payload.offset),
            exitCode: Number.isInteger(payload.exitCode) ? payload.exitCode : undefined,
        });
    } catch (error) {
        return new X64HostError('worker',
            `the worker sent an unreadable trap record: ${errorText(error)}`, error);
    }
}

/* Bytes from a stdout/stderr message, whatever view shape arrived. */
function messageBytes(data) {
    try {
        if (data instanceof Uint8Array)
            return data;
        if (ArrayBuffer.isView(data))
            return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
        if (isRawBytes(data))
            return new Uint8Array(data);
    } catch {
        return null;
    }
    return null;
}

/**
 * Create the default Node worker factory (§4.6). The worker_threads module and
 * the package's own worker entry are loaded lazily, so importing the public API
 * on Node never pays for the worker machinery.
 */
export async function createNodeWorkerFactory() {
    return async () => {
        const threads = await import('node:worker_threads');
        return new threads.Worker(new URL('./worker-host.mjs', import.meta.url));
    };
}

/**
 * Create a browser module-worker factory (§4.7). The URL must be same-origin
 * and served with a JavaScript MIME type; `file://` cannot host a module
 * worker. On a platform without a Worker constructor the factory fails at run
 * time with code 'worker', never with a stray ReferenceError.
 */
export function createBrowserWorkerFactory(url) {
    return () => {
        const WorkerCtor = typeof Worker === 'undefined' ? undefined : Worker;
        if (typeof WorkerCtor !== 'function') {
            throw new X64HostError('worker',
                'this platform has no Worker constructor; pass workerFactory on Node');
        }
        return new WorkerCtor(url, { type: 'module' });
    };
}

/**
 * Create a worker-backed runtime (§4.4). Options are validated and argv/env/
 * stdin snapshotted before any worker exists; the factory is called lazily by
 * the first run(). The returned Runtime is single-use: a second run() rejects
 * with code 'worker' (or 'disposed' after dispose()), and dispose() is
 * idempotent and awaits the worker's termination.
 */
export async function createWorkerRuntime(options = {}) {
    if (options === null || typeof options !== 'object' || Array.isArray(options))
        throw optionError('options must be an object');

    /* Resolve the wasm input first: { path }/{ url } need a clearer message than
     * the generic shape error (§4.2). */
    const payload = resolveWorkerWasm(options.wasm);
    const normalised = normaliseOptions(options, undefined);

    let factory = options.workerFactory;
    if (factory !== undefined && typeof factory !== 'function') {
        throw optionError('workerFactory must be a function returning a Worker');
    }
    const url = options.workerUrl;
    if (url !== undefined && !(typeof url === 'string'
            || (typeof URL !== 'undefined' && url instanceof URL)))
        throw optionError('workerUrl must be a string or URL');
    if (options.transferStdin !== undefined && typeof options.transferStdin !== 'boolean')
        throw optionError('transferStdin must be a boolean');
    if (factory === undefined && url === undefined && !isNodeRuntime()) {
        throw optionError(
            'createWorkerRuntime needs workerFactory or workerUrl outside Node');
    }

    const signal = normalised.signal === undefined ? null : normalised.signal;
    const timeoutMs = normalised.timeoutMs === null ? 0 : normalised.timeoutMs;
    const captureLimit = normalised.captureLimit;
    const maxOutputBytes = normalised.maxOutputBytes;
    const stdin = normalised.stdin;
    const stdoutSink = normalised.stdout === undefined ? null : normalised.stdout;
    const stderrSink = normalised.stderr === undefined ? null : normalised.stderr;

    const snapshot = normalised.process;
    const argv = snapshot === null
        ? Object.freeze([]) : Object.freeze([...snapshot.argv]);
    const env = snapshot === null
        ? Object.freeze({}) : Object.freeze({ ...snapshot.env });

    const request = {
        type: 'run',
        id: RUN_ID,
        wasm: payload.wasm,
        maxOutputBytes,
    };
    if (options.argv !== undefined)
        request.argv = argv;
    if (options.env !== undefined)
        request.env = env;
    if (stdin !== null)
        request.stdin = stdin;
    const transfer = [...payload.transfer];
    if (options.transferStdin === true && stdin !== null && isTransferableBuffer(stdin.buffer))
        transfer.push(stdin.buffer);

    const stdoutCapture = collectSink(captureLimit);
    const stderrCapture = collectSink(captureLimit);
    const pendingSinks = [];
    let outputBytes = 0;
    let sinkSequence = 0;
    let sinkFailure = null;

    let worker = null;
    let started = false;
    let disposed = false;
    let closing = false;
    let settled = false;
    let terminalSeen = false;
    let settleRun = null;
    let timer = null;
    let disposePromise = null;

    function makeResult(exitCode, error, cache) {
        const status = Number.isInteger(exitCode) ? exitCode & 0xff : HOST_ERROR_EXIT;
        const result = {
            exitCode: status,
            stdoutBytes: stdoutCapture.toBytes(),
            stderrBytes: stderrCapture.toBytes(),
            truncated: {
                stdout: stdoutCapture.truncated,
                stderr: stderrCapture.truncated,
            },
            cache: typeof cache === 'string' && CACHE_VALUES.has(cache) ? cache : DEFAULT_CACHE,
        };
        if (error !== null && error !== undefined) {
            result.error = error;
            if (error instanceof X64TrapError)
                result.trap = error;
        }
        return result;
    }

    function errorResult(code, detail, cause) {
        return makeResult(HOST_ERROR_EXIT, new X64HostError(code, detail, cause), DEFAULT_CACHE);
    }

    function finish(result) {
        if (settled)
            return;
        settled = true;
        if (timer !== null) {
            clearTimeout(timer);
            timer = null;
        }
        if (signal !== null) {
            try {
                signal.removeEventListener('abort', onAbort);
            } catch {
                /* A fake AbortSignal may not implement removal; harmless. */
            }
        }
        if (settleRun !== null) {
            const resolve = settleRun;
            settleRun = null;
            resolve(result);
        }
    }

    function hardTerminate(target) {
        if (target === null || target === undefined || typeof target.terminate !== 'function')
            return;
        try {
            const outcome = target.terminate();
            if (outcome !== null && outcome !== undefined && typeof outcome.then === 'function')
                outcome.then(() => {}, () => {});
        } catch {
            /* The worker is already gone. */
        }
    }

    function recordSinkFailure(kind, index, error) {
        const failure = new X64HostError('host',
            `${kind} sink write failed: ${errorText(error)} (EIO)`, error);
        if (sinkFailure === null || index < sinkFailure.index)
            sinkFailure = { index, error: failure };
    }

    function notePending(kind, index, value) {
        if (value === null || value === undefined || typeof value.then !== 'function')
            return;
        let promise;
        try {
            promise = Promise.resolve(value).then(() => null, (error) => error);
        } catch (error) {
            recordSinkFailure(kind, index, error);
            return;
        }
        pendingSinks.push({ kind, index, promise });
    }

    /* One message = one host write, so chunk boundaries survive the transfer
     * (§4.3/§5.2). Capture and sink see the same bytes; the budget is checked
     * before either, so the crossing chunk is neither captured nor delivered. */
    function deliverChunk(kind, data) {
        const bytes = messageBytes(data);
        if (bytes === null || bytes.length === 0)
            return;
        if (outputBytes + bytes.length > maxOutputBytes) {
            hardTerminate(worker);
            finish(errorResult('budget',
                `${kind} output would exceed maxOutputBytes=${maxOutputBytes} `
                + `(${outputBytes} + ${bytes.length} bytes)`));
            return;
        }
        outputBytes += bytes.length;
        const capture = kind === 'stdout' ? stdoutCapture : stderrCapture;
        capture.write(bytes);
        const sink = kind === 'stdout' ? stdoutSink : stderrSink;
        if (sink === null)
            return;
        const index = sinkSequence++;
        let outcome;
        try {
            outcome = typeof sink === 'function' ? sink(bytes) : sink.write(bytes);
        } catch (error) {
            recordSinkFailure(kind, index, error);
            return;
        }
        notePending(kind, index, outcome);
    }

    /* §5.3: run() settles only after every returned sink promise has settled;
     * the first failure wins by guest call order, not by promise order. */
    async function settlePendingSinks() {
        if (pendingSinks.length === 0)
            return;
        const outcomes = await Promise.allSettled(
            pendingSinks.map((item) => item.promise));
        for (let i = 0; i < outcomes.length; i++) {
            const outcome = outcomes[i];
            if (outcome.status === 'fulfilled'
                    && outcome.value !== null && outcome.value !== undefined) {
                recordSinkFailure(pendingSinks[i].kind, pendingSinks[i].index,
                    outcome.value);
            }
        }
    }

    async function settleExit(message) {
        const trap = message.error === undefined || message.error === null
            ? null : restoreTrap(message.error);
        await settlePendingSinks();
        if (settled)
            return;
        if (trap instanceof X64HostError) {
            finish(makeResult(HOST_ERROR_EXIT, trap, DEFAULT_CACHE));
            return;
        }
        const error = trap instanceof X64TrapError
            ? trap
            : (sinkFailure === null ? null : sinkFailure.error);
        finish(makeResult(message.exitCode, error, message.cache));
    }

    async function settleError(message) {
        const payload = message.error === null || typeof message.error !== 'object'
            ? {} : message.error;
        const code = typeof payload.code === 'string' && payload.code.length > 0
            ? payload.code : 'worker';
        const detail = typeof payload.message === 'string' && payload.message.length > 0
            ? payload.message : 'the worker reported a protocol error';
        await settlePendingSinks();
        if (settled)
            return;
        finish(makeResult(message.exitCode, new X64HostError(code, detail), DEFAULT_CACHE));
    }

    function onMessage(message) {
        if (settled || closing)
            return;
        if (message === null || typeof message !== 'object')
            return;
        if (message.type === 'stdout' || message.type === 'stderr') {
            if (terminalSeen)
                return;
            deliverChunk(message.type, message.data);
            return;
        }
        if (message.type === 'exit') {
            if (terminalSeen)
                return;
            terminalSeen = true;
            settleExit(message).catch((error) => {
                finish(errorResult('worker',
                    `cannot settle the worker result: ${errorText(error)}`, error));
            });
            return;
        }
        if (message.type === 'error') {
            if (terminalSeen)
                return;
            terminalSeen = true;
            settleError(message).catch((error) => {
                finish(errorResult('worker',
                    `cannot settle the worker result: ${errorText(error)}`, error));
            });
        }
        /* Anything else is ignored: the terminal message is authoritative. */
    }

    function onWorkerError(error) {
        if (settled || closing)
            return;
        hardTerminate(worker);
        finish(errorResult('worker', `worker failed: ${errorText(error)}`, error));
    }

    function onWorkerExit(code) {
        if (settled || closing)
            return;
        finish(errorResult('worker',
            `worker exited before sending a terminal message (exit ${String(code)})`));
    }

    function onAbort() {
        if (settled || closing)
            return;
        const target = worker;
        if (target !== null)
            hardTerminate(target);
        finish(errorResult('aborted', target === null
            ? 'run aborted by AbortSignal before the worker started'
            : 'worker run aborted by AbortSignal'));
    }

    function onTimeout() {
        timer = null;
        if (settled || closing)
            return;
        const target = worker;
        if (target !== null)
            hardTerminate(target);
        finish(errorResult('timeout', `worker run exceeded timeoutMs=${timeoutMs}`));
    }

    /* Subscribe to whichever event form the worker object offers: Node's
     * EventEmitter (on), a browser Worker (addEventListener) or a minimal fake
     * with an onmessage slot. Returns false when nothing can deliver. */
    function attach(target) {
        if (target === null || typeof target !== 'object')
            return false;
        if (typeof target.on === 'function') {
            target.on('message', onMessage);
            target.on('error', onWorkerError);
            target.on('exit', onWorkerExit);
            return true;
        }
        if (typeof target.addEventListener === 'function') {
            target.addEventListener('message', (event) => {
                if (event !== null && event !== undefined)
                    onMessage(event.data);
            });
            target.addEventListener('error', onWorkerError);
            return true;
        }
        if ('onmessage' in target) {
            target.onmessage = (event) => {
                if (event !== null && event !== undefined)
                    onMessage(event.data);
            };
            return true;
        }
        return false;
    }

    async function resolveFactory() {
        if (factory !== undefined)
            return factory;
        if (url !== undefined) {
            factory = createBrowserWorkerFactory(url);
            return factory;
        }
        factory = await createNodeWorkerFactory();
        return factory;
    }

    async function startRun() {
        if (signal !== null) {
            try {
                signal.addEventListener('abort', onAbort);
            } catch {
                /* A fake AbortSignal may not implement listeners; the pending
                 * aborted flag is checked below instead. */
            }
            if (signal.aborted) {
                onAbort();
                return;
            }
        }
        if (timeoutMs > 0)
            timer = setTimeout(onTimeout, timeoutMs);

        let target;
        try {
            const create = await resolveFactory();
            target = await create();
        } catch (error) {
            finish(errorResult('worker', `cannot create the worker: ${errorText(error)}`, error));
            return;
        }
        /* A signal or dispose may have settled the run while the factory was
         * pending; the worker must not leak in that case. */
        if (settled) {
            hardTerminate(target);
            return;
        }
        worker = target;
        if (!attach(target)) {
            hardTerminate(target);
            finish(errorResult('worker', 'the worker object cannot deliver messages'));
            return;
        }
        try {
            target.postMessage(request, transfer);
        } catch (error) {
            hardTerminate(target);
            finish(errorResult('worker', `cannot post the run request: ${errorText(error)}`,
                error));
        }
    }

    function run() {
        if (disposed)
            return Promise.reject(new X64HostError('disposed',
                'this worker runtime has been disposed'));
        if (started) {
            return Promise.reject(new X64HostError('worker',
                'this worker runtime has already run; create a new runtime'));
        }
        started = true;
        const completion = new Promise((resolve) => {
            settleRun = resolve;
        });
        startRun().catch((error) => {
            finish(errorResult('worker', `cannot start the worker: ${errorText(error)}`, error));
        });
        return completion;
    }

    async function doDispose() {
        closing = true;
        disposed = true;
        const target = worker;
        if (target !== null) {
            try {
                target.postMessage({ type: 'dispose', id: RUN_ID });
            } catch {
                /* The worker is already gone. */
            }
            if (typeof target.terminate === 'function') {
                try {
                    await target.terminate();
                } catch {
                    /* Termination already happened. */
                }
            }
        }
        if (!settled)
            finish(errorResult('aborted', 'the worker runtime was disposed during the run'));
    }

    function dispose() {
        if (disposePromise === null)
            disposePromise = doDispose();
        return disposePromise;
    }

    return Object.freeze({ run, dispose, argv, env });
}
