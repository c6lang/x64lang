/* SPDX-License-Identifier: MIT */
/* types/api.d.ts — main-thread API: createRuntime, Runtime, RunResult and the
 * three error classes (docs/m3-design.md §3.4-§3.6). */

/**
 * Where `wasm` may come from.
 *
 * - `WebAssembly.Module`: used as-is.
 * - `ArrayBuffer` / `ArrayBufferView`: compiled before the first run.
 * - `{ bytes }`: the same bytes behind an explicit object.
 * - `{ path }`: Node only; the Node adapter reads the file. Passing this in a
 *   browser is an `X64HostError` with `code: 'options'`.
 * - `{ url }`: fetched with the platform `fetch` (browser and Node http/https).
 */
export type WasmInput =
    | WebAssembly.Module
    | ArrayBuffer
    | ArrayBufferView
    | { bytes: ArrayBuffer | ArrayBufferView }
    | { path: string }
    | { url: string | URL };

/**
 * A destination for guest fd 1/2 bytes.
 *
 * A function is called with a private copy of each write; an object form must
 * expose `write`. A returned promise is awaited in stream order before
 * `run()` resolves; a `false` return (Node `Writable`) only means the internal
 * buffer is full and never blocks the guest (docs/m3-design.md §5.3).
 */
export type ByteSink =
    | ((bytes: Uint8Array) => void | Promise<void>)
    | { write(bytes: Uint8Array): void | Promise<void> | boolean };

/** Options accepted by {@link createRuntime}. */
export interface CreateRuntimeOptions {
    /**
     * The lifted wasm module or its bytes. Missing or malformed input rejects
     * with `X64HostError` (`code: 'options'`) before anything is instantiated.
     */
    wasm: WasmInput;
    /**
     * Guest argv, snapshotted at `createRuntime` time. 1..256 entries, each at
     * most 8192 UTF-8 bytes, 49152 bytes in total for argv plus env. Passing
     * `argv` or `env` turns on the M3 process interface; leaving both out keeps
     * the M2 `rsp` constant (docs/m3-design.md §2.8).
     */
    argv?: readonly string[];
    /**
     * Guest environment, snapshotted at `createRuntime` time. Keys are non-empty,
     * contain no `=` or NUL, and are at most 255 UTF-8 bytes; values are
     * well-formed Unicode and at most 8192 UTF-8 bytes (docs/m3-design.md §3.7).
     */
    env?: Readonly<Record<string, string>>;
    /**
     * Injected fd 0 bytes or a UTF-8 string; `null`/omitted means the host stdin
     * (synchronous `fs.readSync(0)` on Node, immediate EOF in a worker/browser).
     * At most 64 MiB (docs/m3-design.md §5.4).
     */
    stdin?: Uint8Array | ArrayBuffer | string | null;
    /**
     * fd 1 sink. Omitted or `null` means `process.stdout` on the Node main
     * thread and discard inside a worker or browser. Every write is also
     * captured, up to {@link CreateRuntimeOptions.captureLimit}.
     */
    stdout?: ByteSink | null;
    /** fd 2 sink; the same defaults and capture rules as `stdout`. */
    stderr?: ByteSink | null;
    /**
     * Host-side cancellation. Aborting before `run()` resolves the result as an
     * `X64HostError` (`code: 'aborted'`); a main-thread run notices it at the
     * next host import boundary, and a worker run terminates the worker. This
     * is not a POSIX signal to the guest.
     */
    signal?: AbortSignal;
    /**
     * Host-side deadline in milliseconds, an integer 1..3600000; omitted means
     * no deadline. When it expires the run resolves as an `X64HostError`
     * (`code: 'timeout'`) with `exitCode: 1`.
     *
     * The guest is synchronous wasm on the calling thread, so this is a
     * cooperative host cancellation: the deadline is checked at host import
     * boundaries (fd read/write/close, clock, exit, argv/env). A guest that
     * never calls one cannot be preempted. This is not a POSIX signal and not a
     * guest-visible timer.
     */
    timeoutMs?: number;
    /**
     * Node only: absolute directory for the built-wasm cache (docs/m3-design.md
     * §7.6/§7.7). Omitted keeps the cache off (`cache: 'off'`). Passing it in a
     * browser is an options error.
     *
     * With a `{ path }` or `{ url }` source the bytes are read, hashed with
     * SHA-256 and stored as `<cacheDir>/wasm/<sha256>.wasm` plus a four-line
     * `<sha256>.manifest` (`x64lang-wasm-cache 1`, `sha256`, `size`, `abi 3`).
     * A validated entry answers `'hit'`; an absent one is written and answers
     * `'miss'`; a damaged entry is deleted, rebuilt and answers `'corrupt'`.
     * Byte and Module inputs have no artifact to cache and stay `'off'`.
     *
     * Cache failures never fail the load: a cache that cannot be written only
     * prints one `x64lang: cache: ...` warning on the Node process stderr and
     * the freshly read bytes are used. There is no default directory: the
     * cache is opt-in only, so nothing is written to the user's home.
     */
    cacheDir?: string;
    /** Per-stream capture cap in bytes, an integer 0..64 MiB. Default 8 MiB. */
    captureLimit?: number;
    /**
     * Combined stdout and stderr budget in bytes, an integer 1..256 MiB.
     * Default 64 MiB. Exceeding it is a host failure, not guest semantics
     * (docs/m3-design.md §5.4).
     */
    maxOutputBytes?: number;
}

/** The value `run()` resolves with (docs/m3-design.md §3.5). */
export interface RunResult {
    /** Guest exit status, always a number in 0..255. Traps keep 132/134. */
    readonly exitCode: number;
    /** Captured stdout copy, at most `captureLimit` bytes. Not a Node Buffer. */
    readonly stdoutBytes: Uint8Array;
    /** Captured stderr copy, at most `captureLimit` bytes. */
    readonly stderrBytes: Uint8Array;
    /**
     * Present only when the guest trapped or the host failed; a normal guest
     * `exit` has no `error`.
     */
    readonly error?: X64TrapError | X64HostError;
    /** Which capture stopped early because `captureLimit` was reached. */
    readonly truncated: { readonly stdout: boolean; readonly stderr: boolean };
    /**
     * Deterministic cache outcome observed when the source was loaded, so a
     * trap or cancellation still reports the same state:
     *
     * - `'off'` — no `cacheDir`, or a Module/byte input;
     * - `'miss'` — no usable entry, so the source bytes were used (an entry was
     *   written unless the cache directory could not be written);
     * - `'hit'` — a validated entry was used;
     * - `'corrupt'` — an entry failed its manifest/size/SHA check, was deleted
     *   and rebuilt, and the freshly read source bytes were used.
     *
     * `cache` is the only field that differs between runs of the same guest
     * with the same inputs (docs/m3-design.md §5.6).
     */
    readonly cache: 'off' | 'miss' | 'hit' | 'corrupt';
}

/** A created runtime; `run()` may be called after the async factory resolves. */
export interface Runtime {
    /** Runs the guest and settles after every sink promise has settled. */
    run(): Promise<RunResult>;
    /** Idempotent teardown; a later `run()` fails with `code: 'disposed'`. */
    dispose(): Promise<void>;
    /** Frozen snapshot taken by `createRuntime`; later caller edits do not leak. */
    readonly argv: readonly string[];
    /** Frozen snapshot taken by `createRuntime`; later caller edits do not leak. */
    readonly env: Readonly<Record<string, string>>;
}

/**
 * Creates a main-thread runtime. Always async: invalid options reject with an
 * `X64HostError` (`code: 'options'`) and never instantiate a wasm module.
 */
export declare function createRuntime(
    options: CreateRuntimeOptions,
): Promise<Runtime>;

/** A guest `exit(2)` crossing the wasm stack. `run()` turns it into a status. */
export declare class X64Exit extends Error {
    readonly name: 'X64Exit';
    /** Exit status; the low eight bits of the value the guest passed. */
    readonly code: number;
}

/**
 * A runtime trap recorded by `__x64_host_exit`, rendered as the diagnostic
 * panel. Only trap paths produce this class (docs/m3-design.md §6.2/§6.4).
 */
export declare class X64TrapError extends Error {
    readonly name: 'X64TrapError';
    /** Which guest check fired. */
    readonly kind: 'trap' | 'bad_addr' | 'smc';
    /** Trapping (or faulting) guest address, or `null` when unavailable. */
    readonly where: number | null;
    /** Trap reason 1..4, or `null` for a bad address/self-modifying code. */
    readonly reason: number | null;
    /** Faulting or written guest address, or `null` when not applicable. */
    readonly addr: number | null;
    /** Reason or width word from the trap record, or `null` when not applicable. */
    readonly value: number | null;
    /** Instruction bytes at `where`, at most 16; empty when unavailable. */
    readonly bytes: Uint8Array;
    /** Diagnostics-table symbol name, a `<module>+0x<hex>` fallback, or null. */
    readonly symbol: string | null;
    /** Module name, or `null` when the address is outside every module window. */
    readonly module: string | null;
    /** Offset from the module base, or `null` when it is not known. */
    readonly offset: number | null;
    /** Host exit status for this trap (132, or 134 for a bad address). */
    readonly exitCode: number;
    /** Exact multi-line panel; `message` is its first line. */
    readonly panel: string;
}

/**
 * Which non-guest failure produced an {@link X64HostError}:
 * `'options'` invalid arguments, `'wasm'` bad/uncompilable module,
 * `'link'` import/link failure, `'host'` host import failure, `'worker'`
 * worker protocol/lifecycle failure, `'aborted'` an abort signal,
 * `'timeout'` a timeout, `'budget'` an output budget, `'cache'` a cache
 * failure, `'abi'` an unsupported runtime ABI, `'disposed'` a disposed runtime.
 */
export type X64HostErrorCode =
    | 'options'
    | 'wasm'
    | 'link'
    | 'host'
    | 'worker'
    | 'aborted'
    | 'timeout'
    | 'budget'
    | 'cache'
    | 'abi'
    | 'disposed';

/**
 * Every failure that is not the guest exiting on its own: bad options, wasm
 * instantiation, host imports, worker lifecycle, cancellation and budgets.
 */
export declare class X64HostError extends Error {
    readonly name: 'X64HostError';
    readonly code: X64HostErrorCode;
    readonly cause?: unknown;
}
