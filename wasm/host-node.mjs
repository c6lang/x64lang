/* SPDX-License-Identifier: MIT */
/* wasm/host-node.mjs — Node host layer for lifted wasm-linux modules. */

/*
 * The lifted module calls the runtime's __x64_syscall, which reaches the host
 * through six imports from wasm module "env":
 *
 *   __x64_host_fd_write(fd, ptr, len)         bytes written or -errno
 *   __x64_host_fd_read(fd, ptr, len)          bytes read or -errno
 *   __x64_host_fd_close(fd)                   0 or -errno
 *   __x64_host_clock_gettime(clk, sec, nsec)  0 or -errno
 *   __x64_host_getpid()                       a pid, 1 in the sandbox
 *   __x64_host_exit(code)                     throws X64Exit
 *
 * Pointers are HOST pointers: the runtime translated the guest address with
 * x64_addr() before calling, so they index the exported linear memory.
 *
 *   const runtime = await createRuntime({ wasm, stdin, stdout, stderr });
 *   const { exitCode } = await runtime.run();
 *
 * fd 0 reads synchronously from fs.readSync(0) unless stdin bytes were
 * injected; fd 1/2 write to a Node Writable or a { write(bytes) } sink; every
 * other descriptor is -EBADF. Memory is read through instance.exports.memory
 * and imports are only ever called after instantiation.
 */

import { readSync } from 'node:fs';

/* errno numbers shared with wasm/x64_runtime.c. */
const EBADF = 9;
const EFAULT = 14;
const EIO = 5;
const EINVAL = 22;

/* Trap and host failure statuses: the same ones the native reference uses. */
const TRAP_EXIT = 134;
const HOST_ERROR_EXIT = 1;

/* A guest exit(2) crossing the wasm stack. Host code throws it, run() turns
 * it back into a normal exit status. The low eight bits are what a POSIX
 * wait(2) status keeps, so that is what the caller sees. */
export class X64Exit extends Error {
    constructor(code) {
        const status = Number(code) & 0xff;
        super(`guest called exit(${status})`);
        this.name = 'X64Exit';
        this.code = status;
    }
}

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

export async function createRuntime(options = {}) {
    /* argv/env are accepted for the M3 process interface; M1 has no guest
     * entry point that receives them yet, so they are only carried here. */
    const argv = options.argv ?? [];
    const env = options.env ?? {};
    const wasmInput = options.wasm;
    const stdout = asSink(options.stdout ?? process.stdout, 'stdout');
    const stderr = asSink(options.stderr ?? process.stderr, 'stderr');
    const stdinSource = makeStdinSource(options.stdin);

    let memory = null;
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

    const imports = {
        env: {
            __x64_host_fd_write: writeFd,
            __x64_host_fd_read: readFd,
            __x64_host_fd_close: closeFd,
            __x64_host_clock_gettime: clockGetTime,
            __x64_host_getpid: getPid,
            __x64_host_exit: exitGuest,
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

        try {
            const status = instance.exports._start();
            return { exitCode: Number(status) & 0xff };
        } catch (error) {
            if (error instanceof X64Exit)
                return { exitCode: error.code };
            if (error instanceof WebAssembly.RuntimeError) {
                diagnose(`x64lang: wasm trap: ${errorText(error)}\n`);
                return { exitCode: TRAP_EXIT };
            }
            diagnose(`x64lang: host error: ${errorText(error)}\n`);
            return { exitCode: HOST_ERROR_EXIT };
        }
    }

    return { run, argv, env };
}
