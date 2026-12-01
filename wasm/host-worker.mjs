/* SPDX-License-Identifier: MIT */
/* wasm/host-worker.mjs — browser Worker host layer for lifted wasm modules. */

/*
 * Same six host imports as wasm/host-node.mjs (module "env"):
 *
 *   __x64_host_fd_write(fd, ptr, len)         bytes written or -errno
 *   __x64_host_fd_read(fd, ptr, len)          bytes read or -errno
 *   __x64_host_fd_close(fd)                   0 or -errno
 *   __x64_host_clock_gettime(clk, sec, nsec)  0 or -errno
 *   __x64_host_getpid()                       1
 *   __x64_host_exit(code)                     throws X64Exit
 *
 * Pointers are HOST pointers into the exported linear memory: the runtime
 * translated guest addresses with x64_addr() before calling.
 *
 * The worker protocol is message based:
 *
 *   in:  { type: 'run', wasm: ArrayBuffer|Uint8Array|Module, argv, env,
 *          stdin: Uint8Array }
 *   out: { type: 'stdout', data: Uint8Array }
 *        { type: 'stderr', data: Uint8Array }
 *        { type: 'exit', exitCode: number }
 *
 * fd 0 reads from the injected stdin bytes, fd 1/2 post copies of the bytes
 * out of wasm memory, and exit is reported as a message instead of letting a
 * JavaScript exception cross the worker boundary. There are no imports beyond
 * the platform globals, so a fake scope object is enough to test it.
 */

const EBADF = 9;
const EFAULT = 14;
const EINVAL = 22;

const TRAP_EXIT = 134;
const HOST_ERROR_EXIT = 1;

/* A guest exit crossing the wasm stack inside the worker. */
export class X64Exit extends Error {
    constructor(code) {
        const status = Number(code) & 0xff;
        super(`guest called exit(${status})`);
        this.name = 'X64Exit';
        this.code = status;
    }
}

function encoder() {
    return new TextEncoder();
}

function errorText(error) {
    if (error && typeof error.message === 'string')
        return error.message;
    return String(error);
}

/* Range-check a guest-derived pointer against the exported linear memory. */
function viewOf(memory, ptr, len) {
    if (!Number.isInteger(len) || len < 0)
        return null;
    const start = ptr >>> 0;
    if (start + len > memory.buffer.byteLength)
        return null;
    return new Uint8Array(memory.buffer, start, len);
}

function makeStdinSource(stdin) {
    if (stdin === undefined || stdin === null)
        return { read() { return 0; }, reset() {} };
    let bytes;
    if (typeof stdin === 'string') {
        bytes = encoder().encode(stdin);
    } else if (stdin instanceof ArrayBuffer) {
        bytes = new Uint8Array(stdin.slice(0));
    } else if (ArrayBuffer.isView(stdin)) {
        bytes = new Uint8Array(stdin.buffer, stdin.byteOffset, stdin.byteLength).slice();
    } else {
        throw new TypeError('x64lang: stdin must be a Uint8Array, ArrayBuffer or string');
    }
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

function wasmSource(wasm) {
    if (typeof WebAssembly.Module !== 'undefined' && wasm instanceof WebAssembly.Module)
        return wasm;
    if (wasm instanceof ArrayBuffer || ArrayBuffer.isView(wasm))
        return wasm;
    throw new TypeError('x64lang: wasm must be an ArrayBuffer, Uint8Array or Module');
}

export function createWorkerHost(scope) {
    if (scope === null || typeof scope !== 'object'
        || typeof scope.postMessage !== 'function') {
        throw new TypeError('x64lang: createWorkerHost needs a Worker-like scope');
    }

    let queue = Promise.resolve();

    function postError(text) {
        try {
            scope.postMessage({ type: 'stderr', data: encoder().encode(text) });
        } catch {
            /* No channel left: the worker is being torn down. */
        }
    }

    async function runOne(message) {
        const diagnostics = [];
        let memory = null;
        let stdinSource = { read() { return 0; }, reset() {} };

        function post(type, payload) {
            try {
                scope.postMessage({ type, ...payload });
            } catch {
                /* postMessage can throw during teardown; nothing to report. */
            }
        }

        function postOut(fd, bytes) {
            post(fd === 1 ? 'stdout' : 'stderr', { data: bytes });
        }

        function requireMemory(what) {
            if (memory === null)
                throw new Error(`x64lang: ${what} called before memory is ready`);
            return memory;
        }

        const closed = [false, false, false];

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
            postOut(fd, view.slice());
            return len;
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

        function exitGuest(code) {
            throw new X64Exit(code);
        }

        const imports = {
            env: {
                __x64_host_fd_write: writeFd,
                __x64_host_fd_read: readFd,
                __x64_host_fd_close: closeFd,
                __x64_host_clock_gettime: clockGetTime,
                __x64_host_getpid: () => 1,
                __x64_host_exit: exitGuest,
            },
        };

        let exitCode;
        try {
            stdinSource = makeStdinSource(message.stdin);
            const source = wasmSource(message.wasm);
            const instance = source instanceof WebAssembly.Module
                ? new WebAssembly.Instance(source, imports)
                : (await WebAssembly.instantiate(source, imports)).instance;
            memory = instance.exports.memory ?? null;
            if (memory === null)
                throw new Error('x64lang: wasm module does not export memory');
            if (typeof instance.exports._start !== 'function')
                throw new Error('x64lang: wasm module does not export _start()');
            exitCode = Number(instance.exports._start()) & 0xff;
        } catch (error) {
            if (error instanceof X64Exit) {
                exitCode = error.code;
            } else if (error instanceof WebAssembly.RuntimeError) {
                diagnostics.push(`x64lang: wasm trap: ${errorText(error)}\n`);
                exitCode = TRAP_EXIT;
            } else {
                diagnostics.push(`x64lang: host error: ${errorText(error)}\n`);
                exitCode = HOST_ERROR_EXIT;
            }
        }

        for (const text of diagnostics)
            postOut(2, encoder().encode(text));
        post('exit', { exitCode });
        return exitCode;
    }

    scope.onmessage = (event) => {
        const message = event && typeof event === 'object' && 'data' in event
            ? event.data
            : event;
        if (message === null || typeof message !== 'object') {
            postError('x64lang: worker message is not an object\n');
            return;
        }
        if (message.type !== 'run') {
            postError(`x64lang: unknown worker message type: ${String(message.type)}\n`);
            return;
        }
        /* Serialise runs: one wasm instance and one stdin cursor at a time.
         * runOne reports its own failures; the catch keeps a surprising throw
         * from leaving the queue permanently rejected. */
        queue = queue.then(() => runOne(message)).catch((error) => {
            postError(`x64lang: worker host error: ${errorText(error)}\n`);
        });
    };

    return scope;
}
