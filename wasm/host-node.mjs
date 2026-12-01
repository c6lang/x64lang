/* SPDX-License-Identifier: MIT */
/* wasm/host-node.mjs — Node host layer for lifted wasm-linux modules. */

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
 *   const runtime = await createRuntime({ wasm, stdin, stdout, stderr,
 *                                         argv, env });
 *   const { exitCode } = await runtime.run();
 *
 * argv/env are snapshotted and validated once, here: passing either one turns
 * on the M3 process interface, and leaving both out keeps argc at -1 so the
 * runtime hands @_start the M2 rsp constant (docs/m3-design.md §2.6/§2.8).
 *
 * fd 0 reads synchronously from fs.readSync(0) unless stdin bytes were
 * injected; fd 1/2 write to a Node Writable or a { write(bytes) } sink; every
 * other descriptor is -EBADF. Memory is read through instance.exports.memory
 * and imports are only ever called after instantiation.
 *
 * A trap (x64_last_trap) is read after the guest throws 132/134 and turned
 * into X64TrapError (js/errors.mjs); run() returns it as an extra `trap`
 * field and lastTrap() remembers it. Artifacts without the ABI-3 exports keep
 * the M2 text-only behaviour.
 */

import { readSync } from 'node:fs';

import {
    X64Exit,
    X64TrapError,
    X64HostError,
    readTrapRecord,
} from '../js/errors.mjs';

/* The error surface lives in js/errors.mjs so the worker and browser adapters
 * share it; re-export it here because these names are part of the public
 * host-node surface today. */
export { X64Exit, X64TrapError, X64HostError };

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

/* A guest exit(2) crossing the wasm stack. Host code throws it, run() turns
 * it back into a normal exit status. The low eight bits are what a POSIX
 * wait(2) status keeps, so that is what the caller sees. */
/* X64Exit now lives in js/errors.mjs (imported and re-exported above). */

function errnoOf(error, fallback) {
    if (error && typeof error.errno === 'number' && error.errno < 0)
        return error.errno;
    return -fallback;
}

/* Accept a Node Writable stream (async, chunked) or a byte sink object with a
 * synchronously called write(bytes). A Node stream is recognised by its event
 * emitter surface, not by write(), because both kinds have write(). */
function asSink(target, label) {
    if (target === null || target === undefined)
        return { write() {} };
    if (typeof target.write !== 'function')
        throw new TypeError(`x64lang: ${label} must be a Writable or { write(bytes) }`);
    const isStream = typeof target.on === 'function'
        || typeof target.cork === 'function'
        || typeof target.writable !== 'undefined';
    return {
        write(bytes) {
            if (isStream)
                target.write(Buffer.from(bytes));
            else
                target.write(bytes);
        },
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

/* Injected stdin is a cursor over the supplied bytes; without injection fd 0
 * is the real process stdin, read synchronously so the guest never yields. */
function makeStdinSource(stdin) {
    if (stdin === null || stdin === undefined) {
        return {
            read(view) {
                try {
                    return readSync(0, view, 0, view.length, null);
                } catch (error) {
                    return errnoOf(error, EIO);
                }
            },
            reset() {},
        };
    }
    const bytes = typeof stdin === 'string' ? Buffer.from(stdin, 'utf8') : Buffer.from(stdin);
    let offset = 0;
    return {
        read(view) {
            const count = Math.min(view.length, bytes.length - offset);
            if (count <= 0)
                return 0;
            view.set(bytes.subarray(offset, offset + count));
            offset += count;
            return count;
        },
        reset() {
            offset = 0;
        },
    };
}

function errorText(error) {
    if (error && typeof error.message === 'string')
        return error.message;
    return String(error);
}

const utf8 = new TextEncoder();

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
 * which is the legacy path where __x64_host_argc() reports -1. */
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
    const argvText = [];
    for (let i = 0; i < argvIn.length; i++) {
        const bytes = encodeProcessString(argvIn[i], `argv[${i}]`);
        if (bytes.length + 1 > ARG_ONE_MAX)
            throw new RangeError(`x64lang: argv[${i}] exceeds ${ARG_ONE_MAX - 1} bytes`);
        total += bytes.length + 1;
        if (total > ARG_BYTES_MAX)
            throw new RangeError(`x64lang: argv+env exceed ${ARG_BYTES_MAX} bytes`);
        argvBytes.push(bytes);
        argvText.push(argvIn[i]);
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
    return { argvBytes, argvText, envBytes, envObject };
}

export async function createRuntime(options = {}) {
    /* The process interface is snapshotted and validated here, before any
     * module is instantiated; null keeps argc at -1 (legacy, §2.8). */
    const proc = snapshotProcess(options);
    const argv = proc === null ? [] : proc.argvText;
    const env = proc === null ? {} : proc.envObject;
    const argvBytes = proc === null ? [] : proc.argvBytes;
    const envBytes = proc === null ? [] : proc.envBytes;
    const wasmInput = options.wasm;
    const stdout = asSink(options.stdout ?? process.stdout, 'stdout');
    const stderr = asSink(options.stderr ?? process.stderr, 'stderr');
    const stdinSource = makeStdinSource(options.stdin);

    let memory = null;
    let instanceExports = null;
    let lastTrapError = null;
    const closed = [false, false, false];

    function requireMemory(what) {
        if (memory === null)
            throw new Error(`x64lang: ${what} called before memory is ready`);
        return memory;
    }

    function emit(sink, bytes) {
        try {
            sink.write(bytes);
            return bytes.length;
        } catch (error) {
            return errnoOf(error, EIO);
        }
    }

    function writeFd(fd, ptr, len) {
        if (len < 0)
            return -EINVAL;
        if (fd !== 1 && fd !== 2)
            return -EBADF;
        if (closed[fd])
            return -EBADF;
        if (len === 0)
            return 0;
        const view = viewOf(requireMemory('fd_write'), ptr, len);
        if (view === null)
            return -EFAULT;
        /* Copy out of linear memory: a sink may keep the chunk and the guest
         * may overwrite the buffer after the call returns. */
        return emit(fd === 1 ? stdout : stderr, view.slice());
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
        /* The adapter owns the process streams; only guest visibility is
         * closed, so a later read/write on that descriptor is -EBADF. */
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
    function hostArgc() {
        return proc === null ? -1 : argvBytes.length;
    }

    function hostEnvc() {
        return proc === null ? 0 : envBytes.length;
    }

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

    function hostArg(index, dstPtr, cap) {
        return hostString(argvBytes, index, dstPtr, cap);
    }

    function hostEnv(index, dstPtr, cap) {
        return hostString(envBytes, index, dstPtr, cap);
    }

    const imports = {
        env: {
            __x64_host_fd_write: writeFd,
            __x64_host_fd_read: readFd,
            __x64_host_fd_close: closeFd,
            __x64_host_clock_gettime: clockGetTime,
            __x64_host_getpid: getPid,
            __x64_host_exit: exitGuest,
            __x64_host_argc: hostArgc,
            __x64_host_envc: hostEnvc,
            __x64_host_arg: hostArg,
            __x64_host_env: hostEnv,
        },
    };

    function diagnose(text) {
        const bytes = Buffer.from(text, 'utf8');
        try {
            stderr.write(bytes);
        } catch {
            /* The diagnostic sink is the only reporting channel; if it is
             * closed there is nowhere left to report. */
        }
    }

    function hostError(error) {
        diagnose(`x64lang: wasm trap: ${errorText(error)}\n`);
        return { exitCode: HOST_ERROR_EXIT };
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
        return new TextDecoder().decode(view.slice(namePtr, end));
    }

    /* Turn the runtime's frozen record into an X64TrapError. Returns null for
     * an M2 artifact (no exports) or a normal exit (magic 0), which is the
     * signal to fall back to the old text-only result. */
    function captureTrap() {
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
            });
        } catch {
            return null;
        }
    }

    async function instantiate() {
        if (wasmInput instanceof WebAssembly.Module)
            return new WebAssembly.Instance(wasmInput, imports);
        if (wasmInput instanceof ArrayBuffer || ArrayBuffer.isView(wasmInput)) {
            const result = await WebAssembly.instantiate(wasmInput, imports);
            return result.instance;
        }
        throw new TypeError('x64lang: wasm must be a Module, ArrayBuffer or Uint8Array');
    }

    async function run() {
        closed[0] = false;
        closed[1] = false;
        closed[2] = false;
        stdinSource.reset();
        memory = null;
        instanceExports = null;
        lastTrapError = null;

        let instance;
        try {
            instance = await instantiate();
        } catch (error) {
            return hostError(error);
        }

        memory = instance.exports.memory ?? null;
        if (memory === null) {
            diagnose('x64lang: wasm module does not export memory\n');
            return { exitCode: HOST_ERROR_EXIT };
        }
        if (typeof instance.exports._start !== 'function') {
            diagnose('x64lang: wasm module does not export _start()\n');
            return { exitCode: HOST_ERROR_EXIT };
        }
        instanceExports = instance.exports;

        try {
            const status = instance.exports._start();
            return { exitCode: Number(status) & 0xff };
        } catch (error) {
            if (error instanceof X64Exit) {
                /* 132 is __x64_trap/__x64_smc, 134 is __x64_bad_addr; both
                 * leave the frozen record behind (docs §6.2). */
                const trap = error.code === GUEST_TRAP_EXIT
                    || error.code === BAD_ADDR_EXIT ? captureTrap() : null;
                if (trap === null)
                    return { exitCode: error.code };
                lastTrapError = trap;
                return { exitCode: error.code, trap };
            }
            if (error instanceof WebAssembly.RuntimeError) {
                const trap = captureTrap();
                diagnose(`x64lang: wasm trap: ${errorText(error)}\n`);
                if (trap === null)
                    return { exitCode: TRAP_EXIT };
                lastTrapError = trap;
                return { exitCode: TRAP_EXIT, trap };
            }
            diagnose(`x64lang: host error: ${errorText(error)}\n`);
            return { exitCode: HOST_ERROR_EXIT };
        }
    }

    /* The most recent structured trap of this runtime, or null. */
    function lastTrap() {
        return lastTrapError;
    }

    return { run, argv, env, lastTrap };
}
