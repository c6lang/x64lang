/* SPDX-License-Identifier: MIT */
/* js/api.mjs — public ESM entry: createRuntime, createWorkerRuntime, the worker
 * factories, workerUrl and the error classes (docs/m3-design.md §3.3/§3.4/§4).
 * The Node capabilities are imported lazily and only when this code actually
 * runs on the Node main thread, so a browser bundle never reaches
 * js/node-api.mjs. */

import {
    X64Exit,
    X64TrapError,
    X64HostError,
} from './errors.mjs';
import {
    normaliseOptions,
    readWasmInput,
    runModule,
} from './core.mjs';

export { X64Exit, X64TrapError, X64HostError };

/* The worker half of the public surface (§3.3/§4). Importing this re-export is
 * side-effect free: js/worker-api.mjs only reaches the DOM-free core, and the
 * default factory loads node:worker_threads when a run first needs it. */
export {
    createBrowserWorkerFactory,
    createNodeWorkerFactory,
    createWorkerRuntime,
    workerUrl,
} from './worker-api.mjs';

/* `typeof process` is the only portable probe: a browser has no such global. */
function isNodeMainThread() {
    return typeof process !== 'undefined'
        && process !== null
        && process.versions !== null
        && process.versions !== undefined
        && typeof process.versions.node === 'string';
}

async function loadNodeHelpers(supported) {
    if (!supported)
        return null;
    return import('./node-api.mjs');
}

/**
 * Create a main-thread runtime. Options are validated and argv/env snapshotted
 * before any wasm is touched; an invalid input rejects with X64HostError
 * (`code: 'options'`/`'wasm'`) and never instantiates a module.
 *
 * The returned Runtime is single-use: the first run() consumes it, a later
 * run() rejects with `code: 'disposed'`, and dispose() is idempotent. In-flight
 * cancellation is M3-4/M3-5; `signal` is validated and kept but not yet acted
 * on, so a caller must not rely on aborting a run in this card.
 */
export async function createRuntime(options = {}) {
    const node = isNodeMainThread();
    const normalised = normaliseOptions(options, { node });
    const helpers = await loadNodeHelpers(node);

    const readers = helpers === null ? {} : { readFile: helpers.readFile };
    const wasm = await readWasmInput(normalised.wasm, readers);

    const stdout = normalised.stdout !== null && normalised.stdout !== undefined
        ? normalised.stdout
        : (helpers === null ? null : helpers.stdoutSink());
    const stderr = normalised.stderr !== null && normalised.stderr !== undefined
        ? normalised.stderr
        : (helpers === null ? null : helpers.stderrSink());
    const runOptions = Object.freeze({
        ...normalised,
        stdout,
        stderr,
    });
    const hooks = helpers === null ? {} : { readStdin: helpers.readStdin };

    const processSnapshot = normalised.process;
    const argv = processSnapshot === null
        ? Object.freeze([])
        : Object.freeze([...processSnapshot.argv]);
    const env = processSnapshot === null
        ? Object.freeze({})
        : Object.freeze({ ...processSnapshot.env });

    let disposed = false;
    let started = false;
    let lastTrapError = null;

    async function run() {
        if (disposed)
            throw new X64HostError('disposed', 'this runtime has been disposed');
        if (started) {
            throw new X64HostError('disposed',
                'this runtime has already run; create a new runtime');
        }
        started = true;
        const result = await runModule(wasm, runOptions, hooks);
        if (result.error instanceof X64TrapError)
            lastTrapError = result.error;
        return result;
    }

    async function dispose() {
        /* Idempotent teardown. An in-flight run is synchronous wasm and cannot
         * be stopped here; that is M3-4 (main thread) and M3-5 (worker). */
        disposed = true;
    }

    return Object.freeze({
        run,
        dispose,
        argv,
        env,
        lastTrap() {
            return lastTrapError;
        },
    });
}
