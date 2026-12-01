/* SPDX-License-Identifier: MIT */
/* types/index.d.ts — the package root (`x64lang`). Only the supported public
 * surface is re-exported: the main-thread runtime, the error classes and the
 * worker host API. Core internals stay behind the `x64lang/core` subpath. */

export { createRuntime, X64Exit, X64TrapError, X64HostError } from './api.js';

export type {
    ByteSink,
    CreateRuntimeOptions,
    RunResult,
    Runtime,
    WasmInput,
    X64HostErrorCode,
} from './api.js';

export {
    createBrowserWorkerFactory,
    createNodeWorkerFactory,
    createWorkerRuntime,
    workerUrl,
} from './worker.js';

export type {
    CreateWorkerRuntimeOptions,
    WorkerFactory,
    WorkerLike,
} from './worker.js';
