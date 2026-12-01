/* SPDX-License-Identifier: MIT */
/* types/core.d.ts — the DOM-free/Node-free core that the Node and browser
 * adapters share: option validation, wasm input reading, sinks and the run
 * loop (docs/m3-design.md §3.3). Core never imports `node:*` and never touches
 * `process`, `document` or `window`; the adapters inject those hooks. */

import type {
    ByteSink,
    CreateRuntimeOptions,
    RunResult,
    WasmInput,
} from './api.js';

/** A byte sink that also keeps a capped copy and reports truncation. */
export interface CaptureSink {
    /** True once `limit` bytes arrived; capture stops but writes keep succeeding. */
    readonly truncated: boolean;
    /** The captured prefix, copied every call; at most `limit` bytes. */
    toBytes(): Uint8Array;
    /** Never throws; bytes beyond the cap are dropped from the copy. */
    write(bytes: Uint8Array): void;
}

/**
 * Creates the per-stream capture used for `RunResult.stdoutBytes` and
 * `stderrBytes`. The sink is synchronous and ignores its return value, so it
 * can be used directly as a guest `ByteSink` (§3.5/§5.3).
 */
export declare function collectSink(limit: number): CaptureSink;

/** A resolved wasm input: an already compiled module or an independent copy. */
export type WasmSource = WebAssembly.Module | Uint8Array;

/** Host hooks `readWasmInput` needs for the source forms core cannot read. */
export interface WasmInputReaders {
    /**
     * Node only: reads a `{ path }` input. Omitted means `{ path }` is an
     * `X64HostError` with `code: 'options'` (the browser adapter leaves it out).
     */
    readonly readFile?: (path: string) => Promise<Uint8Array>;
    /**
     * Resolves `{ url }`. Defaults to the platform global `fetch`, which is a
     * baseline in Node 20 and in supported browsers (§4.7).
     */
    readonly fetch?: (url: string | URL) => Promise<ArrayBuffer>;
}

/**
 * Validates a `WasmInput` and resolves it to bytes or a module, copying views
 * into an independent buffer so the caller's memory is never aliased. Bad
 * shapes reject with `X64HostError` (`code: 'options'`); read/fetch failures
 * reject with `code: 'wasm'`.
 */
export declare function readWasmInput(
    input: WasmInput,
    readers?: WasmInputReaders,
): Promise<WasmSource>;

/** The frozen argv/env snapshot, pre-encoded to UTF-8. */
export interface NormalisedProcess {
    readonly argv: readonly string[];
    /** `argv` plus a NUL byte per entry, as the runtime's `__x64_host_arg` wants. */
    readonly argvBytes: readonly Uint8Array[];
    readonly env: Readonly<Record<string, string>>;
    /** `KEY=VALUE` plus a NUL byte per entry. */
    readonly envBytes: readonly Uint8Array[];
}

/**
 * Validated and defaulted runtime options. `process` is `null` when neither
 * `argv` nor `env` was passed, which keeps the M2 legacy `rsp` (§2.8).
 */
export interface NormalisedOptions {
    readonly wasm: WasmInput;
    readonly process: NormalisedProcess | null;
    /** Normalised bytes; `null` means "use the host stdin hook or EOF". */
    readonly stdin: Uint8Array | null;
    /** `null` means discard; the Node adapter substitutes `process.stdout`. */
    readonly stdout: ByteSink | null;
    readonly stderr: ByteSink | null;
    readonly signal?: AbortSignal;
    /**
     * Host cancellation deadline in milliseconds (integer 1..3600000), or
     * `null` when the run is untimed. Checked only at host import boundaries:
     * synchronous wasm cannot be preempted mid-run (§5.5).
     */
    readonly timeoutMs: number | null;
    /**
     * The explicit Node wasm-cache directory, or `null` when the cache is off
     * (docs/m3-design.md §7.6). Core only validates it; `js/api.mjs` resolves a
     * `{ path }`/`{ url }` source through `js/cache.mjs` with this value and
     * reports the outcome in `RunResult.cache`.
     */
    readonly cacheDir: string | null;
    /** Per-stream capture cap; default 8 MiB, integer 0..64 MiB. */
    readonly captureLimit: number;
    /** Combined stdout+stderr budget; default 64 MiB, integer 1..256 MiB. */
    readonly maxOutputBytes: number;
}

/** What the calling adapter allows; core itself cannot detect the host. */
export interface CoreCapabilities {
    /**
     * True only on the Node main thread. Enables `cacheDir` and the `fs`-backed
     * stdin hook; omitted is treated as browser-like (cacheDir is an error).
     */
    readonly node: boolean;
}

/**
 * Snapshots and validates `CreateRuntimeOptions` before any wasm is touched.
 * Applies the documented defaults, throws `X64HostError` (`code: 'options'`)
 * for every §3.7 violation, and is safe to call once per runtime.
 */
export declare function normaliseOptions(
    options: CreateRuntimeOptions,
    capabilities?: CoreCapabilities,
): NormalisedOptions;

/** Host hooks for the run loop; each one is optional and adapter-supplied. */
export interface CoreRunHooks {
    /**
     * Node main-thread only: synchronous fd 0 read into `view`, returning the
     * byte count (0 at EOF). Omitted means EOF unless `stdin` was injected.
     */
    readonly readStdin?: (view: Uint8Array) => number;
}

/**
 * Compiles/instantiates a fresh wasm instance, runs `_start` and settles with a
 * `RunResult`. A guest exit becomes `exitCode`; a trap becomes an
 * `X64TrapError` in `error`; a host failure becomes `X64HostError` with exit
 * status 1. Sink errors keep the first `X64HostError` and return `-EIO` to the
 * guest; `maxOutputBytes` throws `'budget'` before the crossing chunk is
 * delivered; `signal`/`timeoutMs` throw `'aborted'`/`'timeout'` at host import
 * boundaries. `options` must come from `normaliseOptions`.
 */
export declare function runModule(
    wasm: WasmSource,
    options: NormalisedOptions,
    hooks?: CoreRunHooks,
): Promise<RunResult>;
