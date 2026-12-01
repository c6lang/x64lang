/* SPDX-License-Identifier: MIT */
/* js/worker-host.mjs — the worker side of the M3 worker protocol: one message
 * port, one guest run at a time and the appendix C error records
 * (docs/m3-design.md §4.1-§4.6, appendix C). The file is isomorphic: a scope is
 * anything with postMessage() and an onmessage slot, so the same code serves a
 * node:worker_threads parentPort and a browser module worker. */

/*
 * Protocol (one createWorkerRuntime() sends one run request):
 *
 *   in:  { type: 'run', id, wasm, argv?, env?, stdin?, maxOutputBytes?,
 *          captureLimit? }
 *        { type: 'dispose', id }
 *   out: { type: 'stdout'|'stderr', id, data }        one per host write
 *        { type: 'exit', id, exitCode, error?, cache } guest exit or trap
 *        { type: 'error', id, exitCode, error }        host failure, terminal
 *
 * Exactly one of exit/error is posted per run. A guest trap travels in the exit
 * message's `error` (exitCode stays 132/134); every other failure is an error
 * message with an X64HostError record and exit status 1. The guest itself runs
 * through core.runModule(), so argv/env/stdin validation, the fd table, the
 * output budget and the trap record behave exactly as on the main thread.
 *
 * A wasm engine trap without a frozen record keeps the M1/M2 behaviour: exit
 * 134, the diagnostic on stderr and an exit message without `error`, so old
 * callers that only read exitCode keep working.
 */

import { normaliseOptions, runModule } from './core.mjs';
import { X64HostError, X64TrapError } from './errors.mjs';

const HOST_ERROR_EXIT = 1;
const ENGINE_TRAP_EXIT = 134;
const DEFAULT_RUN_ID = 1;
/* The worker never returns its own capture: the calling thread captures the
 * message stream. Zero keeps that second copy out of the worker (§5.4). */
const DEFAULT_CAPTURE_LIMIT = 0;
/* Safety valve in case the calling thread does not send its own budget. */
const DEFAULT_OUTPUT_BYTES = 64 * 1024 * 1024;
const TRAP_BYTES_MAX = 16;

function errorText(error) {
    if (error !== null && error !== undefined && typeof error.message === 'string')
        return error.message;
    return String(error);
}

/* Appendix C wants 16-digit lowercase hex words (or null when the field does
 * not apply) and lowercase hex bytes (or '' when unavailable). */
function hex16(value) {
    if (value === null || value === undefined)
        return null;
    const number = Number(value);
    if (!Number.isFinite(number) || number < 0 || !Number.isSafeInteger(Math.trunc(number)))
        return null;
    return `0x${Math.trunc(number).toString(16).padStart(16, '0')}`;
}

function hexBytes(bytes) {
    if (!(bytes instanceof Uint8Array) || bytes.length === 0)
        return '';
    const limit = Math.min(bytes.length, TRAP_BYTES_MAX);
    let text = '';
    for (let i = 0; i < limit; i++)
        text += bytes[i].toString(16).padStart(2, '0');
    return text;
}

function intOrNull(value) {
    return Number.isSafeInteger(value) ? value : null;
}

function textOrNull(value) {
    return typeof value === 'string' && value.length > 0 ? value : null;
}

/* One X64TrapError as the plain object appendix C freezes. Everything here is
 * structured-clone safe: strings, numbers, booleans and null. `message` is the
 * panel head without the class prefix, exactly as appendix C writes it. */
function serialiseTrap(error) {
    return {
        name: 'X64TrapError',
        kind: error.kind,
        message: errorText(error).replace(/^X64TrapError: /, ''),
        where: hex16(error.where),
        reason: intOrNull(error.reason),
        addr: hex16(error.addr),
        value: hex16(error.value),
        bytes: hexBytes(error.bytes),
        symbol: textOrNull(error.symbol),
        module: textOrNull(error.module),
        offset: intOrNull(error.offset),
        exitCode: intOrNull(error.exitCode) === null ? ENGINE_TRAP_EXIT : error.exitCode,
    };
}

/* One X64HostError as appendix C's second record. The message already carries
 * the "x64lang: " prefix; the client rebuilds the class from code and text. */
function serialiseHost(error) {
    const code = typeof error.code === 'string' && error.code.length > 0
        ? error.code : 'host';
    return {
        name: 'X64HostError',
        code,
        message: errorText(error),
        exitCode: HOST_ERROR_EXIT,
    };
}

/* Worker-side option failures are TypeError/RangeError (the M3-1 argv/env
 * contract) or X64HostError; map both onto a serialisable host error. */
function toHostError(error) {
    if (error instanceof X64HostError)
        return error;
    if (error instanceof TypeError || error instanceof RangeError)
        return new X64HostError('options', errorText(error), error);
    return new X64HostError('host', errorText(error), error);
}

function runIdOf(request) {
    return Number.isInteger(request.id) ? request.id : DEFAULT_RUN_ID;
}

/* The §4.3 transfer rules apply to the chunk only: core reads bytes.length after
 * the sink returns, and a transferred buffer is detached, so the post gets a
 * private copy whose buffer can be handed over without shortening that read. */
function makeChunkSink(scope, id, type) {
    return (bytes) => {
        if (!(bytes instanceof Uint8Array) || bytes.length === 0)
            return;
        const copy = bytes.slice();
        post(scope, { type, id, data: copy }, [copy.buffer]);
    };
}

function post(scope, message, transfer) {
    try {
        if (transfer === undefined)
            scope.postMessage(message);
        else
            scope.postMessage(message, transfer);
    } catch {
        /* postMessage can throw while the worker is being torn down. */
    }
}

function postError(scope, id, error) {
    post(scope, {
        type: 'error',
        id,
        exitCode: HOST_ERROR_EXIT,
        error: serialiseHost(error),
    });
}

/* §2.6/§2.8 rules, unchanged: an empty argv means "omitted" (the M1 smoke sends
 * argv: []), any other argv/env is validated by normaliseOptions, stdin keeps
 * its 64 MiB cap, and no argv/env keeps the M2 rsp constant. */
function buildOptions(request) {
    const options = {
        wasm: request.wasm,
        captureLimit: request.captureLimit === undefined
            ? DEFAULT_CAPTURE_LIMIT : request.captureLimit,
        maxOutputBytes: request.maxOutputBytes === undefined
            ? DEFAULT_OUTPUT_BYTES : request.maxOutputBytes,
    };
    if (request.argv !== undefined && !(Array.isArray(request.argv) && request.argv.length === 0))
        options.argv = request.argv;
    if (request.env !== undefined)
        options.env = request.env;
    if (request.stdin !== undefined && request.stdin !== null)
        options.stdin = request.stdin;
    return normaliseOptions(options, undefined);
}

/* The M1/M2 engine-trap path: core reports X64HostError('host') with exit 134
 * and no frozen record. Keeping the old shape means an exit message without
 * `error`, exactly what tests/host_worker_smoke.mjs reads. */
function isEngineTrap(result) {
    return result.trap === undefined
        && result.exitCode === ENGINE_TRAP_EXIT
        && result.error instanceof X64HostError
        && result.error.code === 'host';
}

async function runOne(scope, request) {
    const id = runIdOf(request);
    let result;
    try {
        const options = buildOptions(request);
        result = await runModule(request.wasm, {
            ...options,
            stdout: makeChunkSink(scope, id, 'stdout'),
            stderr: makeChunkSink(scope, id, 'stderr'),
        }, {});
    } catch (error) {
        postError(scope, id, toHostError(error));
        return;
    }
    if (result.error instanceof X64TrapError) {
        post(scope, {
            type: 'exit',
            id,
            exitCode: result.exitCode,
            error: serialiseTrap(result.error),
            cache: result.cache,
        });
        return;
    }
    if (result.error !== undefined && result.error !== null) {
        if (isEngineTrap(result)) {
            post(scope, { type: 'exit', id, exitCode: result.exitCode, cache: result.cache });
            return;
        }
        postError(scope, id, toHostError(result.error));
        return;
    }
    post(scope, { type: 'exit', id, exitCode: result.exitCode, cache: result.cache });
}

/**
 * Install the worker-side protocol handler on `scope` and return the scope
 * (§4.1/§4.2). Each run instantiates a fresh wasm module with a fresh stdin
 * cursor, runs are queued in arrival order, and exactly one terminal message is
 * posted per run. A run after `dispose` gets an error terminal with code
 * 'disposed'; `dispose` itself has no reply.
 */
export function createWorkerHost(scope) {
    if (scope === null || typeof scope !== 'object'
            || typeof scope.postMessage !== 'function') {
        throw new TypeError('x64lang: createWorkerHost needs a Worker-like scope');
    }

    const state = { disposed: false };
    let queue = Promise.resolve();

    scope.onmessage = (event) => {
        const request = event !== null && typeof event === 'object' && 'data' in event
            ? event.data : event;
        if (request === null || typeof request !== 'object')
            return;
        if (request.type === 'dispose') {
            state.disposed = true;
            return;
        }
        if (request.type !== 'run')
            return;
        const id = runIdOf(request);
        if (state.disposed) {
            postError(scope, id,
                new X64HostError('disposed', 'this worker host has been disposed'));
            return;
        }
        /* Serialise runs: one wasm instance and one stdin cursor at a time. The
         * catch keeps a surprising throw from leaving the queue rejected or the
         * caller without a terminal message (§4.5). */
        queue = queue.then(() => runOne(scope, request)).catch((error) => {
            postError(scope, id, toHostError(error));
        });
    };

    return scope;
}

/* ------------------------------------------------------------------------- */
/* Environment entry: install automatically only when this module really is a
 * worker entry. A Node main-thread import finds no parentPort and a browser
 * page finds no WorkerGlobalScope, so both stay side-effect free. No top-level
 * node:* import: the thread module is loaded lazily (§4.6). */

function browserWorkerScope() {
    if (typeof WorkerGlobalScope === 'undefined' || typeof self === 'undefined')
        return null;
    if (typeof self.postMessage !== 'function' || !(self instanceof WorkerGlobalScope))
        return null;
    return self;
}

function nodeScopeOf(port) {
    const scope = {
        onmessage: null,
        postMessage(message, transfer) {
            if (transfer === undefined)
                port.postMessage(message);
            else
                port.postMessage(message, transfer);
        },
    };
    port.on('message', (data) => {
        if (typeof scope.onmessage === 'function')
            scope.onmessage({ data });
    });
    return scope;
}

async function nodeWorkerScope() {
    const proc = typeof process === 'undefined' ? undefined : process;
    if (proc === undefined || proc === null || proc.versions === undefined
            || proc.versions === null || typeof proc.versions.node !== 'string')
        return null;
    let threads;
    try {
        threads = await import('node:worker_threads');
    } catch {
        return null;
    }
    const port = threads.parentPort;
    if (port === null || port === undefined)
        return null;
    return nodeScopeOf(port);
}

async function installFromEnvironment() {
    const nodeScope = await nodeWorkerScope();
    if (nodeScope !== null) {
        createWorkerHost(nodeScope);
        return;
    }
    const browserScope = browserWorkerScope();
    if (browserScope !== null)
        createWorkerHost(browserScope);
}

await installFromEnvironment();
