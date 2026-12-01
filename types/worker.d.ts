/* SPDX-License-Identifier: MIT */
/* types/worker.d.ts — the M3 worker protocol and its two host APIs
 * (docs/m3-design.md §4). Everything here is structural: no DOM-only globals
 * and no Node-only globals leak into the shared types. */

import type { ByteSink, RunResult, Runtime, X64HostErrorCode } from './api.js';

/**
 * What crosses the worker boundary. `{ path }` and `{ url }` are resolved
 * before `createWorkerRuntime` posts the `run` request, so the worker itself
 * only ever sees bytes or an already compiled module (§4.2/§4.3).
 */
export type WorkerWasmInput = WebAssembly.Module | ArrayBuffer | Uint8Array;

/** A message from the main thread/page to the worker. */
export interface RunRequest {
    readonly type: 'run';
    readonly id: number;
    /** Bytes are transferred; a `Module` is cloned (§4.3). */
    readonly wasm: WorkerWasmInput;
    readonly argv?: readonly string[];
    readonly env?: Readonly<Record<string, string>>;
    /** Normalised stdin bytes; copied unless `transferStdin` was requested. */
    readonly stdin?: Uint8Array | null;
    /**
     * Worker-side safety valve: the run stops with a host error (`code:
     * 'budget'`) once stdout plus stderr cross this many bytes. Omitted means
     * 64 MiB, as on the main thread (§5.4).
     */
    readonly maxOutputBytes?: number;
    /**
     * Worker-side capture cap. Omitted means 0: the calling thread captures the
     * message stream, so the worker keeps no second copy (§5.4).
     */
    readonly captureLimit?: number;
}

/** Sent once when a runtime is disposed; the worker replies nothing. */
export interface DisposeRequest {
    readonly type: 'dispose';
    readonly id: number;
}

/** Requests accepted by `createWorkerHost`; `id` starts at 1. */
export type WorkerRequest = RunRequest | DisposeRequest;

/** One stdout chunk, one `write(2)` or one non-empty `writev` iovec. */
export interface StdoutMessage {
    readonly type: 'stdout';
    readonly id: number;
    /** The sending worker detaches this buffer when it posts the message. */
    readonly data: Uint8Array;
}

/** One stderr chunk, with the same framing rules as {@link StdoutMessage}. */
export interface StderrMessage {
    readonly type: 'stderr';
    readonly id: number;
    readonly data: Uint8Array;
}

/**
 * A trap serialised by the worker (docs/m3-design.md §4.5 and appendix C).
 * Address words are 16-digit lowercase hex strings, or `null` when the field
 * does not apply; `bytes` is lowercase hex and `''` means unavailable.
 */
export interface SerializedTrapError {
    readonly name: 'X64TrapError';
    readonly kind: 'trap' | 'bad_addr' | 'smc';
    readonly message: string;
    readonly where: string | null;
    readonly reason: number | null;
    readonly addr: string | null;
    readonly value: string | null;
    readonly bytes: string;
    readonly symbol: string | null;
    readonly module: string | null;
    readonly offset: number | null;
    readonly exitCode: number;
}

/** A host-side failure serialised by the worker; always exit status 1. */
export interface SerializedHostError {
    readonly name: 'X64HostError';
    readonly code: X64HostErrorCode;
    readonly message: string;
    readonly exitCode: number;
}

/** The error payload carried by a terminal message. */
export type SerializedWorkerError = SerializedTrapError | SerializedHostError;

/**
 * Terminal message for a guest exit or trap: exactly one of `exit`/`error`
 * arrives, and `error` here only covers a guest trap (§4.2).
 */
export interface ExitMessage {
    readonly type: 'exit';
    readonly id: number;
    readonly exitCode: number;
    readonly error?: SerializedTrapError;
    readonly cache: RunResult['cache'];
}

/**
 * Terminal message for a worker-level failure (bad options, instantiation
 * failure, worker crash). The run result gets `code: 'worker'` by default.
 */
export interface ErrorMessage {
    readonly type: 'error';
    readonly id: number;
    readonly exitCode: number;
    readonly error: SerializedHostError;
}

/** Messages a worker sends back to the main thread/page. */
export type WorkerResponse =
    | StdoutMessage
    | StderrMessage
    | ExitMessage
    | ErrorMessage;

/** The message shape both `self.onmessage` and a fake scope receive. */
export interface WorkerMessageEvent<T> {
    readonly data: T;
}

/**
 * The minimum surface the host-side client needs from a worker object. It is
 * satisfied by `node:worker_threads.Worker` (the `on` form) and by a browser
 * `Worker` (the `onmessage`/`addEventListener` form) without importing either.
 */
export interface WorkerLike {
    postMessage(message: WorkerRequest, transfer?: readonly ArrayBuffer[]): void;
    /** Terminates the worker; a returned promise is awaited by `dispose()`. */
    terminate(): unknown;
    /** Browser form: the client receives whole message events. */
    onmessage?: ((event: WorkerMessageEvent<WorkerResponse>) => void) | null;
    /** Browser form: `addEventListener('message' | 'error', ...)`. */
    addEventListener?(
        type: string,
        listener: (event: WorkerMessageEvent<WorkerResponse>) => void,
    ): void;
    /** Node form: the listener receives the message/error value directly. */
    on?(type: string, listener: (value: WorkerResponse) => void): unknown;
}

/** Creates one worker; called lazily by `createWorkerRuntime` on first `run()`. */
export type WorkerFactory = () => WorkerLike | Promise<WorkerLike>;

/**
 * Options for `createWorkerRuntime`. Process options follow the main-thread API;
 * `stdout`/`stderr`, capture and the output budget are applied by the calling
 * thread to the message stream, so the worker's `run` request stays limited to
 * wasm/argv/env/stdin (§4.2/§5.3).
 */
export interface CreateWorkerRuntimeOptions {
    /** Resolved bytes or module; `{ path }`/`{ url }` must be read first. */
    readonly wasm: WorkerWasmInput;
    /** The same argv snapshot and limits as {@link CreateRuntimeOptions}. */
    readonly argv?: readonly string[];
    /** The same env snapshot and limits as {@link CreateRuntimeOptions}. */
    readonly env?: Readonly<Record<string, string>>;
    /** Injected fd 0 bytes or a UTF-8 string; omitted means EOF in the worker. */
    readonly stdin?: Uint8Array | ArrayBuffer | string | null;
    /** Optional live fd 1 sink on the calling thread; `null`/omitted discards. */
    readonly stdout?: ByteSink | null;
    /** Optional live fd 2 sink on the calling thread; `null`/omitted discards. */
    readonly stderr?: ByteSink | null;
    /** Aborting before/after `run()` hard-terminates the worker (§4.4). */
    readonly signal?: AbortSignal;
    /**
     * Milliseconds before the run is hard-terminated, an integer 1..3600000;
     * omitted means never. As on the main thread, 0 is an options error (§4.4).
     */
    readonly timeoutMs?: number;
    /** Per-stream capture cap; default 8 MiB, as on the main thread. */
    readonly captureLimit?: number;
    /** Combined output budget; default 64 MiB, as on the main thread. */
    readonly maxOutputBytes?: number;
    /** Node/Browser worker constructor; the default is Node's worker_threads. */
    readonly workerFactory?: WorkerFactory;
    /** Browser module-worker URL; alternative to `workerFactory`. */
    readonly workerUrl?: string | URL;
    /**
     * Transfer rather than structured-clone the stdin bytes when the run
     * request is posted (§4.3). The runtime snapshots stdin at creation, so the
     * caller's own buffer is never detached; this only avoids the post copy.
     */
    readonly transferStdin?: boolean;
}

/**
 * Creates a worker-backed runtime. Lazy: the factory runs on the first `run()`;
 * `run()` is single-use, `dispose()` is idempotent (docs/m3-design.md §4.4).
 */
export declare function createWorkerRuntime(
    options: CreateWorkerRuntimeOptions,
): Promise<Runtime>;

/**
 * Returns the default Node factory, using a lazy `import('node:worker_threads')`
 * and the package's own worker entry. Call it from Node only (§4.6).
 */
export declare function createNodeWorkerFactory(): Promise<WorkerFactory>;

/**
 * Returns a browser factory that constructs `new Worker(url, { type: 'module' })`.
 * The URL must be same-origin and served as a JavaScript MIME (§4.7).
 */
export declare function createBrowserWorkerFactory(
    url: string | URL,
): WorkerFactory;

/**
 * The package's worker entry URL, for `createBrowserWorkerFactory(workerUrl)`.
 * Node callers normally let `createNodeWorkerFactory()` pick the entry instead.
 */
export declare const workerUrl: URL;

/** The smallest scope `createWorkerHost` can run against (worker `self`). */
export interface WorkerHostScope {
    onmessage: ((event: WorkerMessageEvent<WorkerRequest>) => void) | null;
    postMessage(message: WorkerResponse, transfer?: readonly ArrayBuffer[]): void;
}

/**
 * Installs the worker-side protocol handler on a scope and returns that scope.
 * In a real worker the entry script calls this with `self`/`parentPort`; tests
 * pass a plain object with `postMessage` and an `onmessage` slot. Runs are
 * serialised and each one receives a fresh wasm instance (§4.5).
 */
export declare function createWorkerHost(scope: WorkerHostScope): WorkerHostScope;
