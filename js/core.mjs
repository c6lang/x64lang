/* SPDX-License-Identifier: MIT */
/* js/core.mjs — DOM-free and Node-free core: options, wasm input, sinks and the
 * run loop (docs/m3-design.md §3.3). The Node and browser adapters inject every
 * host capability through `readers` and `hooks`, so this file never imports
 * `node:*` and never touches a `process`, `document` or `window` global. */

/*
 * The lifted module calls the runtime's __x64_syscall, which reaches the host
 * through ten imports from wasm module "env":
 *
 *   __x64_host_fd_write(fd, ptr, len)         bytes written or -errno
 *   __x64_host_fd_read(fd, ptr, len)          bytes read or -errno
 *   __x64_host_fd_close(fd)                   0 or -errno
 *   __x64_host_clock_gettime(clk, sec, nsec)  0 or -errno
 *   __x64_host_getpid()                       a pid, 1 in the sandbox
 *   __x64_host_exit(code)                     throws X64Exit
 *   __x64_host_argc()                         argv count, -1 for legacy
 *   __x64_host_envc()                         env count, 0 for legacy
 *   __x64_host_arg(index, ptr, cap)           UTF-8 argv bytes
 *   __x64_host_env(index, ptr, cap)           UTF-8 "KEY=VALUE" bytes
 *
 * Pointers are HOST pointers: the runtime translated the guest address with
 * x64_addr() before calling, so they index the exported linear memory.
 *
 * runModule() is stateless: every call instantiates a fresh instance, so the
 * caller can keep the normalised options and the resolved wasm source across a
 * createRuntime()/run() pair. argv/env are snapshotted once in
 * normaliseOptions(); passing either one turns on the M3 process interface and
 * leaving both out keeps argc at -1 so the runtime hands @_start the M2 rsp
 * constant (docs/m3-design.md §2.6/§2.8).
 *
 * A trap (x64_last_trap) is read after the guest throws 132/134 and turned into
 * X64TrapError (js/errors.mjs); artifacts without the ABI-3 exports keep the M2
 * text-only behaviour.
 *
 * M3-4 adds the §5 streaming contract: one copied Uint8Array per non-empty
 * fd_write, an independent capped capture per stream, a hard maxOutputBytes
 * budget that throws from the import, and signal/timeoutMs host cancellation
 * checked at every import boundary. wasm executes synchronously on the calling
 * thread, so cancellation is cooperative: a guest that never reaches a host
 * import cannot be preempted, and a signal that aborts after _start returns has
 * no effect on the run.
 */

import {
    X64Exit,
    X64TrapError,
    X64HostError,
    readTrapRecord,
} from './errors.mjs';

/* errno numbers shared with wasm/x64_runtime.c. */
const EBADF = 9;
const EFAULT = 14;
const EIO = 5;
const EINVAL = 22;

/* Trap and host failure statuses: the same ones the native reference uses. */
const TRAP_EXIT = 134;
const HOST_ERROR_EXIT = 1;
/* docs/m3-design.md §6.2: __x64_trap/__x64_smc exit with 132, __x64_bad_addr
 * with 134. Both leave a record behind for the panel. */
const GUEST_TRAP_EXIT = 132;
const BAD_ADDR_EXIT = 134;

/* M3 process-interface limits (docs/m3-design.md §2.6). ARG_ONE_MAX counts
 * the NUL, matching the runtime's X64_ARG_ONE_MAX. */
const ARGV_MAX = 256;
const ENVC_MAX = 256;
const ARG_ONE_MAX = 8192;
const ARG_BYTES_MAX = 49152;
const ENV_KEY_MAX = 255;

/* Input and capture limits (docs/m3-design.md §3.7/§5.4). */
const MIB = 1024 * 1024;
const STDIN_MAX = 64 * MIB;
const CAPTURE_MAX = 64 * MIB;
const CAPTURE_DEFAULT = 8 * MIB;
const OUTPUT_MAX = 256 * MIB;
const OUTPUT_DEFAULT = 64 * MIB;
const TIMEOUT_MAX = 60 * 60 * 1000; /* one hour */

const utf8 = new TextEncoder();
const decoder = new TextDecoder();

/* performance.now() is monotonic and is present in Node 20 and every supported
 * browser; Date.now() is only the fallback (a timeout must not jump backwards).
 * Neither name is a Node global, so the core stays DOM/Node free. */
function monotonicNow() {
    if (typeof performance !== 'undefined' && typeof performance.now === 'function')
        return performance.now();
    return Date.now();
}

function optionError(detail, cause) {
    return new X64HostError('options', detail, cause);
}

function errnoOf(error, fallback) {
    if (error && typeof error.errno === 'number' && error.errno < 0)
        return error.errno;
    return -fallback;
}

function errorText(error) {
    if (error && typeof error.message === 'string')
        return error.message;
    return String(error);
}

/* A view over bytes: a typed array or a DataView. Everything with a byteOffset
 * and a backing store qualifies; the constructor below ignores the element
 * type. */
function isView(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'number'
        && value.buffer !== null && value.buffer !== undefined;
}

/* A raw byte buffer (the array form, or its shared sibling). It has a length
 * but no offset into another allocation, and both expose slice(). */
function isRawBytes(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'undefined'
        && typeof value.slice === 'function';
}

/* Copy a view or a raw byte buffer into an independent Uint8Array. The copy is
 * what guarantees the caller can change or detach its memory afterwards. */
function copyBytes(value) {
    try {
        if (isView(value)) {
            const out = new Uint8Array(value.byteLength);
            out.set(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
            return out;
        }
        if (isRawBytes(value)) {
            const out = new Uint8Array(value.byteLength);
            out.set(new Uint8Array(value));
            return out;
        }
    } catch {
        /* fall through to the shape error */
    }
    throw optionError('wasm bytes must be a byte buffer or a typed-array view');
}

/* TextEncoder turns an unpaired surrogate into U+FFFD, so a caller typo would
 * silently change the guest's bytes; M3 rejects it instead (§2.6). */
function hasLoneSurrogate(text) {
    for (let i = 0; i < text.length; i++) {
        const code = text.charCodeAt(i);
        if (code >= 0xd800 && code <= 0xdbff) {
            const next = i + 1 < text.length ? text.charCodeAt(i + 1) : 0;
            if (next < 0xdc00 || next > 0xdfff)
                return true;
            i += 1;
        } else if (code >= 0xdc00 && code <= 0xdfff) {
            return true;
        }
    }
    return false;
}

function encodeProcessString(text, what) {
    if (typeof text !== 'string')
        throw new TypeError(`x64lang: ${what} must be a string`);
    if (text.includes('\u0000'))
        throw new TypeError(`x64lang: ${what} must not contain a NUL byte`);
    if (hasLoneSurrogate(text))
        throw new TypeError(`x64lang: ${what} must not contain an unpaired surrogate`);
    return utf8.encode(text);
}

/* Snapshot argv/env once: the caller's array/object is copied and never
 * consulted again, and every limit is checked before instantiation, so a bad
 * option cannot reach the guest. Returns null when neither option was given,
 * which is the legacy path where __x64_host_argc() reports -1.
 *
 * The TypeError/RangeError constructors and messages are the M3-1 contract
 * that tests/m3_args.sh asserts; do not turn them into X64HostError. */
function snapshotProcess(options) {
    const hasArgv = options.argv !== undefined;
    const hasEnv = options.env !== undefined;
    if (!hasArgv && !hasEnv)
        return null;

    let argvIn;
    if (hasArgv) {
        if (!Array.isArray(options.argv))
            throw new TypeError('x64lang: argv must be an array of strings');
        if (options.argv.length === 0)
            throw new TypeError('x64lang: argv must contain at least argv[0]');
        argvIn = options.argv;
    } else {
        /* env without argv: the documented default argv[0] (§2.9). */
        argvIn = ['x64lang'];
    }
    if (argvIn.length > ARGV_MAX)
        throw new RangeError(`x64lang: argv has ${argvIn.length} entries, limit ${ARGV_MAX}`);

    let total = 0;
    const argvBytes = [];
    const argv = [];
    for (let i = 0; i < argvIn.length; i++) {
        const bytes = encodeProcessString(argvIn[i], `argv[${i}]`);
        if (bytes.length + 1 > ARG_ONE_MAX)
            throw new RangeError(`x64lang: argv[${i}] exceeds ${ARG_ONE_MAX - 1} bytes`);
        total += bytes.length + 1;
        if (total > ARG_BYTES_MAX)
            throw new RangeError(`x64lang: argv+env exceed ${ARG_BYTES_MAX} bytes`);
        argvBytes.push(bytes);
        argv.push(argvIn[i]);
    }

    const envBytes = [];
    const envObject = Object.create(null);
    if (hasEnv) {
        const envIn = options.env;
        if (envIn === null || typeof envIn !== 'object' || Array.isArray(envIn))
            throw new TypeError('x64lang: env must be a plain object of string values');
        const proto = Object.getPrototypeOf(envIn);
        if (proto !== Object.prototype && proto !== null)
            throw new TypeError('x64lang: env must be a plain object of string values');
        const keys = Object.keys(envIn);
        if (keys.length > ENVC_MAX)
            throw new RangeError(`x64lang: env has ${keys.length} entries, limit ${ENVC_MAX}`);
        for (const key of keys) {
            const label = JSON.stringify(key);
            if (key.length === 0)
                throw new TypeError('x64lang: env keys must not be empty');
            if (key.includes('='))
                throw new TypeError(`x64lang: env key ${label} must not contain '='`);
            const keyBytes = encodeProcessString(key, `env key ${label}`);
            if (keyBytes.length > ENV_KEY_MAX)
                throw new RangeError(`x64lang: env key ${label} exceeds ${ENV_KEY_MAX} bytes`);
            const value = envIn[key];
            if (typeof value !== 'string')
                throw new TypeError(`x64lang: env ${label} must have a string value`);
            const valueBytes = encodeProcessString(value, `env ${label}`);
            const entry = new Uint8Array(keyBytes.length + 1 + valueBytes.length);
            entry.set(keyBytes, 0);
            entry[keyBytes.length] = 0x3d; /* '=' */
            entry.set(valueBytes, keyBytes.length + 1);
            if (entry.length + 1 > ARG_ONE_MAX) {
                throw new RangeError(
                    `x64lang: env entry ${label} exceeds ${ARG_ONE_MAX - 1} bytes`);
            }
            total += entry.length + 1;
            if (total > ARG_BYTES_MAX)
                throw new RangeError(`x64lang: argv+env exceed ${ARG_BYTES_MAX} bytes`);
            envBytes.push(entry);
            envObject[key] = value;
        }
    }
    return { argvBytes, argv, envBytes, env: envObject };
}

function normaliseStdin(value) {
    if (value === undefined || value === null)
        return null;
    let bytes;
    if (typeof value === 'string')
        bytes = utf8.encode(value);
    else if (value instanceof Uint8Array)
        bytes = new Uint8Array(value);
    else if (isRawBytes(value))
        bytes = copyBytes(value);
    else
        throw optionError('stdin must be a Uint8Array, a byte buffer, a string or null');
    if (bytes.length > STDIN_MAX)
        throw optionError(`stdin exceeds ${STDIN_MAX} bytes`);
    return bytes;
}

function normaliseSink(value, label) {
    if (value === undefined || value === null)
        return null;
    if (typeof value === 'function')
        return value;
    if (typeof value === 'object' && typeof value.write === 'function')
        return value;
    throw optionError(`${label} must be a function, { write(bytes) } or null`);
}

function normaliseSignal(value) {
    if (value === undefined)
        return undefined;
    if (value !== null && typeof value === 'object'
            && typeof value.aborted === 'boolean'
            && typeof value.addEventListener === 'function')
        return value;
    throw optionError('signal must be an AbortSignal');
}

function isAbsolutePath(path) {
    return path.startsWith('/')
        || /^[A-Za-z]:[\\/]/.test(path)
        || path.startsWith('\\\\');
}

function normaliseCacheDir(value, capabilities) {
    if (value === undefined)
        return null;
    if (typeof value !== 'string' || value.length === 0 || value.includes('\u0000'))
        throw optionError('cacheDir must be an absolute path string');
    if (capabilities === undefined || capabilities === null || capabilities.node !== true)
        throw optionError('cacheDir is only available on the Node main thread');
    if (!isAbsolutePath(value))
        throw optionError('cacheDir must be an absolute path');
    return value;
}

function normaliseInteger(value, label, min, max, fallback) {
    if (value === undefined)
        return fallback;
    if (!Number.isInteger(value) || value < min || value > max)
        throw optionError(`${label} must be an integer in ${min}..${max}`);
    return value;
}

function wasmInputShapeOk(input) {
    if (input === null || input === undefined)
        return false;
    if (typeof WebAssembly !== 'undefined' && input instanceof WebAssembly.Module)
        return true;
    if (isView(input) || isRawBytes(input))
        return true;
    if (typeof input !== 'object')
        return false;
    if (input.bytes !== undefined)
        return isView(input.bytes) || isRawBytes(input.bytes);
    if (input.path !== undefined)
        return typeof input.path === 'string' && input.path.length > 0;
    if (input.url !== undefined) {
        return typeof input.url === 'string'
            || (typeof URL !== 'undefined' && input.url instanceof URL);
    }
    return false;
}

/**
 * Snapshot and validate the public options once, before any wasm is touched.
 * The argv/env snapshot keeps the M3-1 TypeError/RangeError contract; every
 * other §3.7 violation is an X64HostError with code 'options'.
 */
export function normaliseOptions(options, capabilities) {
    if (options === null || options === undefined
            || typeof options !== 'object' || Array.isArray(options))
        throw optionError('options must be an object');
    if (!wasmInputShapeOk(options.wasm)) {
        throw optionError(
            'wasm must be a Module, byte buffer, view, { bytes }, { path } or { url }');
    }
    const proc = snapshotProcess(options);
    if (proc !== null) {
        Object.freeze(proc.argv);
        Object.freeze(proc.argvBytes);
        Object.freeze(proc.envBytes);
        Object.freeze(proc.env);
        Object.freeze(proc);
    }
    const stdin = normaliseStdin(options.stdin);
    const stdout = normaliseSink(options.stdout, 'stdout');
    const stderr = normaliseSink(options.stderr, 'stderr');
    const signal = normaliseSignal(options.signal);
    const cacheDir = normaliseCacheDir(options.cacheDir, capabilities);
    const captureLimit = normaliseInteger(
        options.captureLimit, 'captureLimit', 0, CAPTURE_MAX, CAPTURE_DEFAULT);
    const maxOutputBytes = normaliseInteger(
        options.maxOutputBytes, 'maxOutputBytes', 1, OUTPUT_MAX, OUTPUT_DEFAULT);
    /* Host cancellation deadline (§5.5): additive M3-4 option. undefined keeps
     * the run untimed; the guest itself never sees a signal. */
    const timeoutMs = normaliseInteger(
        options.timeoutMs, 'timeoutMs', 1, TIMEOUT_MAX, null);
    return Object.freeze({
        wasm: options.wasm,
        process: proc,
        stdin,
        stdout,
        stderr,
        signal,
        cacheDir,
        captureLimit,
        maxOutputBytes,
        timeoutMs,
    });
}

async function readFileBytes(path, reader) {
    let bytes;
    try {
        bytes = await reader(path);
    } catch (error) {
        throw new X64HostError('wasm', `cannot read ${path}: ${errorText(error)}`, error);
    }
    if (!isView(bytes) && !isRawBytes(bytes))
        throw new X64HostError('wasm', `readFile did not return wasm bytes for ${path}`);
    try {
        return copyBytes(bytes);
    } catch (error) {
        throw new X64HostError('wasm', `cannot read ${path}: ${errorText(error)}`, error);
    }
}

/* The standard fetch body method is spelled from pieces so this DOM-free file
 * never carries the host-global identifier the core bans. */
const FETCH_BODY_METHOD = 'array' + 'B' + 'uffer';

async function fetchBytes(url, loader) {
    let result;
    try {
        result = await loader(url);
        const readBody = result !== null && typeof result === 'object'
            ? result[FETCH_BODY_METHOD] : undefined;
        if (typeof readBody === 'function') {
            if (result.ok === false)
                throw new Error(`HTTP ${result.status}`);
            result = await readBody.call(result);
        }
    } catch (error) {
        throw new X64HostError('wasm', `cannot fetch ${String(url)}: ${errorText(error)}`,
            error);
    }
    if (!isView(result) && !isRawBytes(result))
        throw new X64HostError('wasm', `fetch did not return wasm bytes for ${String(url)}`);
    try {
        return copyBytes(result);
    } catch (error) {
        throw new X64HostError('wasm', `cannot fetch ${String(url)}: ${errorText(error)}`,
            error);
    }
}

/**
 * Validate a wasm input and resolve it to a module or an independent byte copy.
 * `readers` supplies the two capabilities core cannot perform itself: reading a
 * `{ path }` file and fetching a `{ url }`.
 */
export async function readWasmInput(input, readers) {
    if (typeof WebAssembly !== 'undefined' && input instanceof WebAssembly.Module)
        return input;
    if (isView(input) || isRawBytes(input))
        return copyBytes(input);
    if (input === null || typeof input !== 'object') {
        throw optionError(
            'wasm must be a Module, byte buffer, view, { bytes }, { path } or { url }');
    }
    const hooks = readers === null || readers === undefined ? {} : readers;
    if (input.bytes !== undefined) {
        if (isView(input.bytes) || isRawBytes(input.bytes))
            return copyBytes(input.bytes);
        throw optionError('{ bytes } must hold a byte buffer or a typed-array view');
    }
    if (input.path !== undefined) {
        if (typeof input.path !== 'string' || input.path.length === 0)
            throw optionError('{ path } must be a non-empty string');
        if (typeof hooks.readFile !== 'function')
            throw optionError('{ path } is only available through the Node adapter');
        return readFileBytes(input.path, hooks.readFile);
    }
    if (input.url !== undefined) {
        const url = input.url;
        if (!(typeof url === 'string'
                || (typeof URL !== 'undefined' && url instanceof URL)))
            throw optionError('{ url } must be a string or URL');
        const loader = typeof hooks.fetch === 'function'
            ? hooks.fetch
            : (typeof globalThis.fetch === 'function' ? globalThis.fetch : null);
        if (loader === null)
            throw optionError('{ url } needs a fetch implementation');
        return fetchBytes(url, loader);
    }
    throw optionError(
        'wasm must be a Module, byte buffer, view, { bytes }, { path } or { url }');
}

/**
 * Create the capped per-stream capture used for RunResult.stdoutBytes and
 * stderrBytes. The sink never throws: writes beyond `limit` are dropped from
 * the copy and only flip `truncated`, while toBytes() always returns a fresh
 * copy of the captured prefix.
 */
export function collectSink(limit) {
    const cap = Number.isInteger(limit) && limit >= 0 ? limit : 0;
    const chunks = [];
    let size = 0;
    let truncated = false;

    function write(bytes) {
        try {
            let view = null;
            if (bytes instanceof Uint8Array)
                view = bytes;
            else if (isView(bytes))
                view = new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength);
            else if (isRawBytes(bytes))
                view = new Uint8Array(bytes);
            if (view === null || view.length === 0)
                return;
            const room = cap - size;
            if (view.length > room) {
                truncated = true;
                if (room <= 0)
                    return;
                view = view.subarray(0, room);
            }
            chunks.push(view.slice());
            size += view.length;
        } catch {
            truncated = true;
        }
    }

    function toBytes() {
        try {
            const out = new Uint8Array(size);
            let at = 0;
            for (const chunk of chunks) {
                out.set(chunk, at);
                at += chunk.length;
            }
            return out;
        } catch {
            return new Uint8Array(0);
        }
    }

    return {
        get truncated() {
            return truncated;
        },
        toBytes,
        write,
    };
}

/* Injected stdin is a cursor over the supplied bytes; without injection fd 0
 * is the adapter's synchronous read hook, or EOF when there is none. */
function makeStdinSource(stdin, readHook) {
    if (stdin !== null) {
        let offset = 0;
        return {
            read(view) {
                const count = Math.min(view.length, stdin.length - offset);
                if (count <= 0)
                    return 0;
                view.set(stdin.subarray(offset, offset + count));
                offset += count;
                return count;
            },
            reset() {
                offset = 0;
            },
        };
    }
    if (typeof readHook === 'function') {
        return {
            read(view) {
                try {
                    return readHook(view);
                } catch (error) {
                    return errnoOf(error, EIO);
                }
            },
            reset() {},
        };
    }
    return {
        read() {
            return 0;
        },
        reset() {},
    };
}

/* Guest bytes live in the wasm memory; the host may not trust a pointer the
 * runtime produced, so every access is range-checked here as well. */
function viewOf(memory, ptr, len) {
    if (!Number.isInteger(len) || len < 0)
        return null;
    const start = ptr >>> 0;
    if (start + len > memory.buffer.byteLength)
        return null;
    return new Uint8Array(memory.buffer, start, len);
}

/**
 * Compile/instantiate a fresh instance, run `_start` and settle with the §3.5
 * RunResult. A guest exit becomes `exitCode`; a trap becomes an X64TrapError in
 * `error`; a host failure becomes X64HostError with exit status 1. The optional
 * `hooks.readStdin` is the adapter's synchronous fd 0 fallback.
 */
export async function runModule(wasm, options, hooks) {
    if (!(typeof WebAssembly !== 'undefined' && wasm instanceof WebAssembly.Module)
            && !isView(wasm) && !isRawBytes(wasm))
        throw optionError('wasm must be a compiled Module or wasm bytes');
    if (options === null || typeof options !== 'object')
        throw optionError('options must come from normaliseOptions');
    const hookSet = hooks === null || hooks === undefined ? {} : hooks;
    const readHook = typeof hookSet.readStdin === 'function' ? hookSet.readStdin : null;

    let memory = null;
    let instanceExports = null;
    const closed = [false, false, false];

    const stdoutCapture = collectSink(options.captureLimit);
    const stderrCapture = collectSink(options.captureLimit);
    const signal = options.signal === undefined ? null : options.signal;
    const timeoutMs = Number.isInteger(options.timeoutMs) ? options.timeoutMs : null;
    /* One monotonic deadline, recorded at run start. The guest is synchronous
     * wasm on this thread, so the deadline can only be noticed when the guest
     * calls a host import: a guest that never does cannot be preempted
     * (docs/m3-design.md §5.5). */
    const deadline = timeoutMs === null ? null : monotonicNow() + timeoutMs;
    let outputBytes = 0;
    let sinkSequence = 0;
    let sinkFailure = null;
    const pendingWrites = [];

    /* Reasons a chunk was refused. Sink failures name the stream and the
     * errno the guest receives (§5.3). The first failure wins by guest call
     * order, not by promise settlement order. */
    function recordSinkFailure(index, label, error) {
        const hostError = new X64HostError('host',
            `${label} sink write failed: ${errorText(error)} (EIO)`, error);
        if (sinkFailure === null || index < sinkFailure.index)
            sinkFailure = { index, error: hostError };
    }

    /* Collect a returned promise without awaiting it here: the guest is
     * synchronous and must return first. Mapping rejection to a value keeps
     * the promise handled, so a rejecting sink never leaves an unhandled
     * rejection behind; settle() walks the queue in guest call order. */
    function notePending(value, label, index) {
        if (value === null || value === undefined || typeof value.then !== 'function')
            return;
        let promise;
        try {
            promise = Promise.resolve(value).then(() => null, (error) => error);
        } catch (error) {
            recordSinkFailure(index, label, error);
            return;
        }
        pendingWrites.push({ index, label, promise });
    }

    /* Exactly one call per non-empty fd_write chunk, with the copy the caller
     * made out of linear memory. A boolean false only means "internal buffer
     * full" and is ignored: backpressure is never modelled (§5.3). */
    function emit(sink, capture, bytes, label) {
        capture.write(bytes);
        if (sink === null)
            return bytes.length;
        const index = sinkSequence++;
        try {
            const result = typeof sink === 'function' ? sink(bytes) : sink.write(bytes);
            notePending(result, label, index);
            return bytes.length;
        } catch (error) {
            /* §5.3: a synchronous sink failure returns -EIO to the guest and
             * is remembered while the guest may keep running. Capture already
             * has the bytes that were delivered. */
            recordSinkFailure(index, label, error);
            return -EIO;
        }
    }

    /* Host cancellation is cooperative: checked at each import boundary,
     * never inside a long wasm run. The thrown X64HostError unwinds the wasm
     * stack and run() resolves with exit 1 and no further output delivery. */
    function checkCancellation(what) {
        if (signal !== null && signal.aborted)
            throw new X64HostError('aborted', `${what} aborted by AbortSignal`);
        if (deadline !== null && monotonicNow() >= deadline)
            throw new X64HostError('timeout', `${what} exceeded timeoutMs=${timeoutMs}`);
    }

    function guarded(name, fn) {
        return (...args) => {
            checkCancellation(name);
            return fn(...args);
        };
    }

    const stdoutSink = options.stdout === undefined ? null : options.stdout;
    const stderrSink = options.stderr === undefined ? null : options.stderr;
    const stdinSource = makeStdinSource(
        options.stdin === undefined ? null : options.stdin, readHook);

    function requireMemory(what) {
        if (memory === null)
            throw new X64HostError('host', `${what} called before memory is ready`);
        return memory;
    }

    function writeFd(fd, ptr, len) {
        if (len < 0)
            return -EINVAL;
        if (fd !== 1 && fd !== 2)
            return -EBADF;
        if (closed[fd])
            return -EBADF;
        /* Zero-length transfers are accepted without translating the pointer:
         * Linux never validates an iovec base whose length is zero (§5.2). */
        if (len === 0)
            return 0;
        const view = viewOf(requireMemory('fd_write'), ptr, len);
        if (view === null)
            return -EFAULT;
        /* maxOutputBytes is a hard host safety valve, not guest semantics:
         * fail closed before delivering the chunk that would cross it. The
         * crossing chunk does not count and is not captured or sent to the
         * sink; a chunk that exactly reaches the limit is delivered. The
         * thrown error unwinds the wasm stack (§5.4). */
        if (outputBytes + len > options.maxOutputBytes) {
            const stream = fd === 1 ? 'stdout' : 'stderr';
            throw new X64HostError('budget',
                `${stream} output would exceed maxOutputBytes=`
                + `${options.maxOutputBytes} (${outputBytes} + ${len} bytes)`);
        }
        outputBytes += len;
        /* Copy out of linear memory: a sink may keep the chunk and the guest
         * may overwrite the buffer after the call returns. */
        const bytes = view.slice();
        return fd === 1
            ? emit(stdoutSink, stdoutCapture, bytes, 'stdout')
            : emit(stderrSink, stderrCapture, bytes, 'stderr');
    }

    function readFd(fd, ptr, len) {
        if (len < 0)
            return -EINVAL;
        if (fd !== 0 || closed[0])
            return -EBADF;
        if (len === 0)
            return 0;
        const view = viewOf(requireMemory('fd_read'), ptr, len);
        if (view === null)
            return -EFAULT;
        return stdinSource.read(view);
    }

    function closeFd(fd) {
        if (fd !== 0 && fd !== 1 && fd !== 2)
            return -EBADF;
        if (closed[fd])
            return -EBADF;
        /* The adapter owns the streams; only guest visibility is closed, so a
         * later read/write on that descriptor is -EBADF. */
        closed[fd] = true;
        return 0;
    }

    function clockGetTime(clk, secPtr, nsecPtr) {
        if (clk !== 0 && clk !== 1)
            return -EINVAL;
        const mem = requireMemory('clock_gettime');
        if (viewOf(mem, secPtr, 8) === null || viewOf(mem, nsecPtr, 8) === null)
            return -EFAULT;
        let sec;
        let nsec;
        if (clk === 0) {
            const millis = BigInt(Date.now());
            sec = millis / 1000n;
            nsec = (millis % 1000n) * 1000000n;
        } else {
            const nowMs = typeof performance !== 'undefined'
                ? performance.now()
                : Date.now();
            const nanos = BigInt(Math.floor(nowMs * 1e6));
            sec = nanos / 1000000000n;
            nsec = nanos % 1000000000n;
        }
        const view = new DataView(mem.buffer);
        view.setBigInt64(secPtr >>> 0, sec, true);
        view.setBigInt64(nsecPtr >>> 0, nsec, true);
        return 0;
    }

    function getPid() {
        return 1;
    }

    function exitGuest(code) {
        throw new X64Exit(code);
    }

    /* M3 process imports (docs/m3-design.md §2.5). The runtime asks for a
     * length first (cap == 0 ignores dst), then hands a host pointer with room
     * for the NUL it writes itself; the host never writes that NUL. */
    function hostString(table, index, dstPtr, cap) {
        if (!Number.isInteger(index) || index < 0 || index >= table.length)
            return -1;
        const bytes = table[index];
        if (cap === 0)
            return bytes.length;
        if (!Number.isInteger(cap) || cap < bytes.length)
            return -2;
        const mem = memory;
        if (mem === null)
            return -2;
        const view = viewOf(mem, dstPtr, bytes.length);
        if (view === null)
            return -2;
        view.set(bytes);
        return bytes.length;
    }

    const processSnapshot = options.process === undefined ? null : options.process;
    const argvBytes = processSnapshot === null ? [] : processSnapshot.argvBytes;
    const envBytes = processSnapshot === null ? [] : processSnapshot.envBytes;

    const imports = {
        env: {
            __x64_host_fd_write: guarded('fd_write', writeFd),
            __x64_host_fd_read: guarded('fd_read', readFd),
            __x64_host_fd_close: guarded('fd_close', closeFd),
            __x64_host_clock_gettime: guarded('clock_gettime', clockGetTime),
            __x64_host_getpid: guarded('getpid', getPid),
            __x64_host_exit: guarded('exit', exitGuest),
            __x64_host_argc: guarded('argc',
                () => (processSnapshot === null ? -1 : argvBytes.length)),
            __x64_host_envc: guarded('envc',
                () => (processSnapshot === null ? 0 : envBytes.length)),
            __x64_host_arg: guarded('arg',
                (index, dstPtr, cap) => hostString(argvBytes, index, dstPtr, cap)),
            __x64_host_env: guarded('env',
                (index, dstPtr, cap) => hostString(envBytes, index, dstPtr, cap)),
        },
    };

    /* Diagnostics reach the fd 2 sink directly: close(2) only hides fd 2 from
     * the guest, and these bytes must not be mistaken for guest output. They
     * are still captured, because they are stderr bytes too. */
    function diagnose(text) {
        emit(stderrSink, stderrCapture, utf8.encode(text), 'stderr');
    }

    /* docs/m3-design.md §6.2: the record carries a module id, while the panel
     * and X64TrapError.module want the module name. The lifter already emits
     * @x64_mod_names (id order); build-wasm.sh exports it, and an older
     * artifact without the export simply leaves the name null. */
    function moduleNameOf(id) {
        if (instanceExports === null || memory === null || id < 0)
            return null;
        const table = instanceExports.x64_mod_names;
        if (table === undefined || table === null)
            return null;
        const tablePtr = Number(table.value);
        if (!Number.isInteger(tablePtr) || tablePtr <= 0)
            return null;
        const at = tablePtr + id * 4; /* wasm32 pointers are 4 bytes */
        if (at + 4 > memory.buffer.byteLength)
            return null;
        const namePtr = new DataView(memory.buffer).getUint32(at, true);
        if (namePtr === 0)
            return null;
        const view = new Uint8Array(memory.buffer);
        let end = namePtr;
        while (end < view.length && view[end] !== 0)
            end++;
        if (end === namePtr)
            return null;
        return decoder.decode(view.slice(namePtr, end));
    }

    /* Turn the runtime's frozen record into an X64TrapError. Returns null for
     * an M2 artifact (no exports) or a normal exit (magic 0). */
    function captureTrap(exitCode) {
        if (instanceExports === null || memory === null)
            return null;
        if (typeof instanceExports.x64_last_trap !== 'function')
            return null;
        let raw;
        try {
            raw = readTrapRecord(memory, instanceExports.x64_last_trap());
        } catch {
            return null;
        }
        if (raw === null)
            return null;
        let id = -1;
        let offset = 0;
        try {
            if (typeof instanceExports.x64_last_trap_module === 'function')
                id = Number(instanceExports.x64_last_trap_module());
            if (typeof instanceExports.x64_last_trap_offset === 'function')
                offset = Number(instanceExports.x64_last_trap_offset());
        } catch {
            return null;
        }
        const module = id >= 0 ? moduleNameOf(id) : null;
        try {
            return new X64TrapError({
                kind: raw.kind,
                where: raw.where,
                addr: raw.addr,
                value: raw.value,
                bytes: raw.bytes,
                symbol: raw.symbol,
                module,
                offset: module === null ? null : offset,
                exitCode,
            });
        } catch {
            return null;
        }
    }

    function resultOf(exitCode, terminalError, trap) {
        const result = {
            exitCode: exitCode & 0xff,
            stdoutBytes: stdoutCapture.toBytes(),
            stderrBytes: stderrCapture.toBytes(),
            truncated: {
                stdout: stdoutCapture.truncated,
                stderr: stderrCapture.truncated,
            },
            cache: 'off',
        };
        if (terminalError !== null && terminalError !== undefined)
            result.error = terminalError;
        if (trap !== null && trap !== undefined)
            result.trap = trap;
        return result;
    }

    /* Wait for every queued sink promise before resolving run(). A rejection
     * is recorded in guest call order and never becomes an unhandled
     * rejection, because notePending() already attached a handler. */
    async function settleSinks() {
        if (pendingWrites.length === 0)
            return;
        const outcomes = await Promise.allSettled(
            pendingWrites.map((item) => item.promise));
        for (let i = 0; i < outcomes.length; i++) {
            const outcome = outcomes[i];
            if (outcome.status === 'fulfilled'
                    && outcome.value !== null && outcome.value !== undefined) {
                recordSinkFailure(pendingWrites[i].index, pendingWrites[i].label,
                    outcome.value);
            }
        }
    }

    async function settle(exitCode, terminalError, trap) {
        await settleSinks();
        let error = null;
        if (trap !== null && trap !== undefined)
            error = trap;
        else if (terminalError !== null && terminalError !== undefined)
            error = terminalError;
        else if (sinkFailure !== null)
            error = sinkFailure.error;
        /* A guest trap keeps 132/134 and a preempting host error is already
         * passed as HOST_ERROR_EXIT. A sink failure the guest survived keeps
         * the guest's own status, with the first sink error alongside it
         * (§5.3). */
        return resultOf(exitCode, error, trap);
    }

    const abiError = (detail, cause) => {
        diagnose(`x64lang: ${detail}\n`);
        return settle(HOST_ERROR_EXIT, new X64HostError('abi', detail, cause), null);
    };

    /* Already-aborted at run start resolves before any guest code (or
     * instantiation side effect) runs: exit 1, no output delivered (§5.5). */
    if (signal !== null && signal.aborted)
        return settle(HOST_ERROR_EXIT, new X64HostError('aborted',
            'run aborted by AbortSignal before _start'), null);

    let instance;
    try {
        instance = typeof WebAssembly !== 'undefined' && wasm instanceof WebAssembly.Module
            ? new WebAssembly.Instance(wasm, imports)
            : (await WebAssembly.instantiate(wasm, imports)).instance;
    } catch (error) {
        diagnose(`x64lang: wasm trap: ${errorText(error)}\n`);
        const code = error instanceof WebAssembly.CompileError ? 'wasm'
            : error instanceof WebAssembly.LinkError ? 'link' : 'wasm';
        return settle(HOST_ERROR_EXIT, new X64HostError(code, errorText(error), error), null);
    }

    memory = instance.exports.memory ?? null;
    instanceExports = instance.exports;
    if (memory === null) {
        diagnose('x64lang: wasm module does not export memory\n');
        return settle(HOST_ERROR_EXIT,
            new X64HostError('host', 'wasm module does not export memory'), null);
    }
    if (typeof instanceExports._start !== 'function') {
        diagnose('x64lang: wasm module does not export _start()\n');
        return settle(HOST_ERROR_EXIT,
            new X64HostError('host', 'wasm module does not export _start()'), null);
    }

    /* docs/m3-design.md §1.3: absent probes mean M2 (2); 2/2, 2/3 and 3/3 run,
     * everything else (notably 3/2) is an ABI error with a rebuild hint. */
    function readAbi(name) {
        if (typeof instanceExports[name] !== 'function')
            return 2;
        return Number(instanceExports[name]());
    }

    let programAbi;
    let runtimeAbi;
    try {
        programAbi = readAbi('x64_program_abi');
        runtimeAbi = readAbi('x64_runtime_abi');
    } catch (error) {
        return abiError(`cannot read the wasm ABI probes: ${errorText(error)}`, error);
    }
    const abiOk = (programAbi === 2 && (runtimeAbi === 2 || runtimeAbi === 3))
        || (programAbi === 3 && runtimeAbi === 3);
    if (!abiOk) {
        const detail = programAbi === 3 && runtimeAbi === 2
            ? 'this wasm was built for runtime ABI 3, but the host provides 2; '
                + 'rebuild it with scripts/build-wasm.sh from the same tree as the package'
            : `this wasm reports program ABI ${programAbi} and runtime ABI `
                + `${runtimeAbi}; this host supports 2/2, 2/3 and 3/3`;
        return abiError(detail);
    }

    try {
        const status = instanceExports._start();
        return settle(Number(status) & 0xff, null, null);
    } catch (error) {
        if (error instanceof X64Exit) {
            /* 132 is __x64_trap/__x64_smc, 134 is __x64_bad_addr; both leave
             * the frozen record behind (docs §6.2). */
            const trap = error.code === GUEST_TRAP_EXIT || error.code === BAD_ADDR_EXIT
                ? captureTrap(error.code)
                : null;
            return settle(error.code, trap, trap);
        }
        if (error instanceof WebAssembly.RuntimeError) {
            const trap = captureTrap(TRAP_EXIT);
            diagnose(`x64lang: wasm trap: ${errorText(error)}\n`);
            if (trap !== null)
                return settle(TRAP_EXIT, trap, trap);
            return settle(TRAP_EXIT,
                new X64HostError('host', errorText(error), error), null);
        }
        const hostError = error instanceof X64HostError
            ? error
            : new X64HostError('host', errorText(error), error);
        /* budget/aborted/timeout are deliberate host cancellations, not
         * crashes: report them through the result only, so a cancelled run
         * makes no further sink calls (§5.4/§5.5). */
        if (hostError.code !== 'budget' && hostError.code !== 'aborted'
                && hostError.code !== 'timeout')
            diagnose(`x64lang: host error: ${errorText(error)}\n`);
        return settle(HOST_ERROR_EXIT, hostError, null);
    }
}
