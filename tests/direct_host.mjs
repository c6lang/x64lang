/* SPDX-License-Identifier: MIT */
/* tests/direct_host.mjs — run one direct-backend .wasm through a minimal host.
 *
 * The direct wasm32 backend is the default (`x64lang app -o app.wasm`;
 * --backend=ir is the explicit LLVM-IR escape hatch), so this host runs the
 * artifact the bare command produces. The direct backend's module imports
 * exactly three things and exports its guest memory as `memory`:
 *
 *   linux.syscall(nr: i64, a1..a6: i64) -> i64    the ABI
 *                                                 scripts/build-wasm.sh
 *                                                 --linux-abi uses
 *   env.__x64_bad_addr(addr: i64, width: i64)     the runtime's soft-MMU
 *                                                 diagnostic
 *   env.__x64_trap(where: i64, reason: i64)       the runtime's trap record
 *
 * so the whole host is this file: a syscall shim that serves the numbers the
 * fixtures use, the two diagnostics with the runtime's exact bytes and exit
 * statuses (134 and 132), and the comparisons the other wasm legs do.
 *
 * A module built with --soft-mmu adds one export and one obligation:
 *
 *   __w_win_table: i32 global                     the window table's address
 *
 * The host reads that table (u32 count, u32 spare, then 24-byte rows of i64
 * base, i64 size, i32 host, i32 kind) and serves mmap and brk *out of the rows*
 * instead of out of a single linear address space: kind 4 is the brk window and
 * kind 3 the mmap window, so every address the shim returns to the guest is a
 * guest VA that the module's own translation maps back to the row's bytes. The
 * module translates the pointer *arguments* of the syscalls it knows
 * (__w_syscall), so the shim always receives linear-memory offsets; only the
 * return value is a guest VA, exactly like the IR runtime's sys_mmap/sys_brk.
 * A module without the export is the 1:1 shape and this host behaves exactly as
 * it did before -- no table, no mmap, no brk.
 *
 *   node tests/direct_host.mjs <file.wasm> --expect-exit N [--expect-out PATH]
 *        [--save-out PATH] [--save-err PATH] [--expect-err PATH] [--stdin PATH] [--stdin-text S]
 *
 * The module exports `_start` instead of installing a start section, and that is
 * deliberate: a wasm start function runs inside `new WebAssembly.Instance`, and
 * the JavaScript API only hands out `instance.exports.memory` once instantiation
 * returns, so a shim called from the start function cannot read linear memory.
 * D1 could avoid the problem because it emitted no store at all (its writes were
 * served from the module's initial data image); D2 spills the call-boundary
 * state and rewrites guest memory, so the guest is started from the host after
 * instantiation and every byte it writes is read back from live memory.
 *
 * Both host shapes are still accepted: a module with a start section is simply
 * instantiated and run by the engine, which is what a host that does hand its
 * memory in that shape does.
 */
import { readFileSync, writeFileSync } from 'node:fs';

const USAGE = `usage: node tests/direct_host.mjs <file.wasm> --expect-exit N
       [--expect-out PATH] [--save-out PATH] [--save-err PATH] [--expect-err PATH]
       [--stdin PATH] [--stdin-text TEXT] [--save-mem PATH] [--dump-mem BASE:LEN]
       [--part <follower.wasm>]... [--grow-pages N] [--timing] [--trap-dump]`;

function usage(message) {
    console.error(`direct_host.mjs: ${message}`);
    console.error(USAGE);
    process.exit(2);
}

/* Section walk of the raw module: enough to find the data section (id 11), the
 * memory's page count (id 5) and whether a start section (id 8) is present.
 * Every section is id + LEB128 length + payload, in payload order. */
function sections(bytes) {
    const found = [];
    let at = 8; /* skip \0asm + version */
    function uleb() {
        let value = 0;
        let shift = 0;
        for (;;) {
            const byte = bytes[at++];
            value |= (byte & 0x7f) << shift;
            if ((byte & 0x80) === 0)
                return value >>> 0;
            shift += 7;
        }
    }
    while (at < bytes.length) {
        const id = bytes[at++];
        const size = uleb();
        found.push({ id, start: at, end: at + size });
        at += size;
    }
    return found;
}

function uleb(bytes, cursor) {
    let value = 0;
    let shift = 0;
    for (;;) {
        const byte = bytes[cursor.at++];
        value |= (byte & 0x7f) << shift;
        if ((byte & 0x80) === 0)
            return value >>> 0;
        shift += 7;
    }
}

function sleb(bytes, cursor) {
    let value = 0;
    let shift = 0;
    let byte = 0;
    do {
        byte = bytes[cursor.at++];
        value |= (byte & 0x7f) << shift;
        shift += 7;
    } while (byte & 0x80);
    if (shift < 32 && (byte & 0x40))
        value |= -1 << shift;
    return value;
}

/* Initial memory image: only used by the start-section shape, where the guest
 * has already run by the time the host sees the instance. */
function initialMemory(bytes, memoryPages) {
    const image = Buffer.alloc(memoryPages * 65536);
    for (const section of sections(bytes)) {
        if (section.id !== 11)
            continue;
        const cursor = { at: section.start };
        const count = uleb(bytes, cursor);
        for (let i = 0; i < count; i++) {
            const flags = uleb(bytes, cursor);
            if (flags !== 0)
                usage('a passive data segment has no initial address');
            /* i32.const <offset> end */
            if (bytes[cursor.at++] !== 0x41)
                usage('a data segment does not start with i32.const');
            const offset = sleb(bytes, cursor);
            if (bytes[cursor.at++] !== 0x0b)
                usage('a data segment offset has no end');
            const len = uleb(bytes, cursor);
            bytes.copy(image, offset, cursor.at, cursor.at + len);
            cursor.at += len;
        }
    }
    return image;
}

if (process.argv.length < 3)
    usage('missing the .wasm path');

const wasmPath = process.argv[2];
const options = {
    expectExit: null,
    expectOut: null,
    saveOut: null,
    saveErr: null,
    expectErr: null,
    stdin: null,
    stdinText: null,
    saveMem: null,
    dumpMem: null,
    parts: [],
    growPages: 0,
    timing: false,
    trapDump: false,
};
for (let i = 3; i < process.argv.length; i++) {
    const flag = process.argv[i];
    if (flag === '--timing') {
        options.timing = true;
        continue;
    }
    if (flag === '--trap-dump') {
        options.trapDump = true;
        continue;
    }
    if (i + 1 >= process.argv.length)
        usage(`${flag} needs a value`);
    const value = process.argv[++i];
    switch (flag) {
    case '--expect-exit': options.expectExit = Number(value); break;
    case '--expect-out': options.expectOut = value; break;
    case '--save-out': options.saveOut = value; break;
    case '--save-err': options.saveErr = value; break;
    case '--expect-err': options.expectErr = value; break;
    case '--stdin': options.stdin = value; break;
    case '--stdin-text': options.stdinText = value; break;
    case '--save-mem': options.saveMem = value; break;
    case '--dump-mem': options.dumpMem = value; break;
    case '--part': options.parts.push(value); break;
    case '--grow-pages':
        options.growPages = Number(value);
        if (!Number.isInteger(options.growPages) || options.growPages < 0)
            usage('--grow-pages N must be a non-negative integer');
        break;
    default: usage(`unknown option ${flag}`);
    }
}
if (options.expectExit === null || !Number.isInteger(options.expectExit)
        || options.expectExit < 0 || options.expectExit > 255)
    usage('--expect-exit N is required and must be an integer in 0..255');

const wantOut = options.expectOut === null ? null : readFileSync(options.expectOut);
const wantErr = options.expectErr === null ? null : readFileSync(options.expectErr);
let stdinBytes = Buffer.alloc(0);
if (options.stdin !== null)
    stdinBytes = readFileSync(options.stdin);
else if (options.stdinText !== null)
    stdinBytes = Buffer.from(options.stdinText);

const nowMs = () => Number(process.hrtime.bigint()) / 1000000;
function compileModule(path, alreadyRead) {
    const t0 = nowMs();
    const data = alreadyRead === undefined ? readFileSync(path) : alreadyRead;
    const t1 = nowMs();
    const mod = new WebAssembly.Module(data);
    const t2 = nowMs();
    return {
        path,
        bytes: data,
        module: mod,
        readMs: t1 - t0,
        compileMs: t2 - t1,
        instantiateMs: null,
    };
}
const read0 = nowMs();
const bytes = readFileSync(wasmPath);
const leaderReadMs = nowMs() - read0;
const leader = compileModule(wasmPath, bytes);
leader.readMs = leaderReadMs;
/* --part <file> (repeatable): the follower modules of a --split-module build.
 * Module 0 (the positional path) defines memory/table/globals and exports
 * _start; each follower imports them and fills its rows of the shared table. */
const parts = options.parts.map((path) => compileModule(path));

let memoryPages = 0;
if (!WebAssembly.Module.exports(leader.module).some((entry) => entry.kind === 'memory'))
    usage(`${wasmPath}: no memory export`);
for (const section of sections(bytes)) {
    if (section.id !== 5)
        continue;
    const cursor = { at: section.start };
    if (uleb(bytes, cursor) !== 1)
        usage(`${wasmPath}: expected exactly one memory`);
    const flags = uleb(bytes, cursor);
    if (flags & 1)
        usage(`${wasmPath}: a memory with a maximum is not expected`);
    memoryPages = uleb(bytes, cursor);
    if (memoryPages === 0)
        usage(`${wasmPath}: cannot read the memory's initial page count`);
}
const image = initialMemory(bytes, memoryPages);
const hasStart = sections(bytes).some((section) => section.id === 8);

/* The trap reasons, in the runtime's own words (wasm/x64_runtime.c). */
function trapReasonText(reason) {
    switch (reason) {
    case 1: return 'fell off the end of a lifted function';
    case 2: return 'divide error';
    case 3: return 'undefined instruction';
    case 4: return 'unknown control-flow target';
    case 5: return 'privileged instruction';
    case 6: return 'misaligned SSE memory operand';
    case 7: return 'misaligned guest call stack';
    case 8: return 'guest return address mismatch';
    /* 9 is the direct backend's own addition (docs/semantics.md 2.14): the host
     * refused a service the guest cannot proceed without -- the negative errno
     * of the clock_gettime(228) call an rdtsc lowers to. A guest that gets this
     * has no honest timestamp to read, so it stops instead of inventing one. */
    case 9: return 'host refused a service';
    default: return 'unknown reason';
    }
}

function hex64(value) {
    let text = (value < 0 ? value >>> 0 : value).toString(16);
    while (text.length < 16)
        text = `0${text}`;
    return `0x${text}`;
}

/* A guest exit, or a diagnostic that ends the guest with the runtime's status. */
class X64Exit extends Error {
    constructor(code) {
        super(`guest exit ${code}`);
        this.code = code;
    }
}

class X64Diag extends Error {
    constructor(code, text) {
        super(text);
        this.code = code;
        this.text = text;
    }
}

const outChunks = [];
const errChunks = [];
/* The descriptor table. A guest may redirect one stream onto another -- busybox
 * does exactly that for `--list` (`dup2(1, 2)` and then every byte goes to fd 2)
 * -- so a descriptor is modelled as the *sink* it names, not as a number the
 * shim compares against 1 and 2. dup/dup2 then mean what the kernel means by
 * them, and two descriptors that name one sink interleave in call order. */
const fds = new Map([[0, 'in'], [1, 'out'], [2, 'err']]);
let memory = null;
let stdinAt = 0;

/* The --soft-mmu window table, read from the live instance. `mmap` and `brk`
 * are the two rows the host allocates from; the rest (image, stack, rt, tls) are
 * the module's business. */
let wins = null;

/* ---- the signal row (--host-signals) -------------------------------------
 *
 * A direct module built with --host-signals imports four services and delivers
 * at its own syscall boundaries (docs/signals-direct.md):
 *
 *   env.__x64_host_signal_take() -> i64     next pending & unblocked signo,
 *                                           0 for none, cleared by the take
 *   env.__x64_host_signal_info(sig, kind)   kind 0 handler, 1 flags,
 *                                           2 restorer, 3 mask
 *   env.__x64_host_signal_pending() -> i64  pending & ~blocked
 *   env.__x64_host_signal_blocked() -> i64  the blocked mask
 *
 * This is the same four-call contract the c6os adapter serves (adapter.mjs
 * _signalTake/_signalInfo/_signalPending/_signalBlocked), so a module that runs
 * here runs there. A module without the imports gets none of this: the object
 * below stays empty and every existing fixture is served exactly as before.
 *
 * ITIMER_REAL lives on the *host* side in this model, the way it does in c6os
 * (_fireDueTimers): the guest arms it, the shim turns the expiry into a pending
 * SIGALRM at the next syscall boundary, and the guest's own handler runs. The
 * timer is expressed in boundaries rather than milliseconds so two runs of the
 * same module produce the same bytes. */
const sigs = {
    used: false,          /* the module imports the signal services */
    pending: 0n,
    blocked: 0n,
    act: new Map(),       /* signo -> { handler, flags, restorer, mask } */
    timerAt: 0,           /* boundary count at which SIGALRM fires, 0 = disarmed */
    bounds: 0,            /* syscall boundaries seen */
};
/* The x86-64 sigset_t is 8 bytes of bitmask, signal n at bit n-1. */
function sigBit(signo) {
    return 1n << BigInt(signo - 1);
}
function sigTake() {
    const ready = sigs.pending & ~sigs.blocked;
    if (ready === 0n)
        return 0n;
    let signo = 1;
    while ((ready & sigBit(signo)) === 0n)
        signo++;
    sigs.pending &= ~sigBit(signo);
    return BigInt(signo);
}
function sigInfo(sig, kind) {
    const act = sigs.act.get(Number(sig));
    if (act === undefined)
        return 0n;
    switch (Number(kind)) {
    case 0: return act.handler;
    case 1: return act.flags;
    case 2: return act.restorer;
    case 3: return act.mask;
    default: return 0n;
    }
}
function sigPending() {
    return sigs.pending & ~sigs.blocked;
}
function sigBlocked() {
    return sigs.blocked;
}
/* One syscall boundary: the timer's expiry becomes a pending signal *before* the
 * call runs, which is where a kernel delivers it too. */
function sigBoundary() {
    if (sigs.timerAt === 0)
        return;
    sigs.bounds++;
    if (sigs.bounds < sigs.timerAt)
        return;
    sigs.timerAt = 0;
    sigs.pending |= sigBit(14);       /* SIGALRM */
}

function loadWindows(instance) {
    const table = instance.exports.__w_win_table;
    if (table === undefined)
        return null;
    const at = Number(table.value);
    const view = new DataView(memory.buffer);
    const count = view.getUint32(at, true);
    const rows = [];
    for (let i = 0; i < count; i++) {
        const row = at + 8 + i * 24;
        rows.push({
            base: view.getBigUint64(row, true),
            size: view.getBigUint64(row + 8, true),
            host: view.getUint32(row + 16, true),
            kind: view.getUint32(row + 20, true),
        });
    }
    const out = { rows, mmap: null, brk: null };
    for (const row of rows) {
        if (row.kind === 3)
            out.mmap = { row, at: Number(row.host) };
        else if (row.kind === 4)
            out.brk = { row, used: 0n };
    }
    return out;
}

function read(addr, len) {
    if (memory !== null) {
        if (addr + len > memory.buffer.byteLength)
            throw new X64Diag(134,
                `x64lang: bad guest address ${hex64(addr)} width ${len}\n`);
        return Buffer.from(memory.buffer, addr, len).subarray(0, len);
    }
    return image.subarray(addr, addr + len);
}

/* A guest buffer the module does *not* translate for us. The module's
 * __w_syscall rewrites the pointer arguments of the numbers in its WM_SYS_PTR
 * table (read/write/mmap/brk/fstat/uname/...), and for those the shim receives a
 * linear-memory offset. The remaining numbers -- a signal mask, a tid slot, the
 * rseq area -- arrive as guest addresses, so this host maps one through the
 * published window rows before touching memory. In the 1:1 shape the guest
 * address *is* the offset, so there is nothing to do. */
function buffer(addr, len) {
    const va = Number(addr);
    if (memory === null)
        return image.subarray(va, va + len);
    let at = va;
    if (wins !== null) {
        let hit = null;
        for (const row of wins.rows) {
            if (BigInt(va) >= row.base && BigInt(va + len) <= row.base + row.size) {
                hit = Number(row.host) + (va - Number(row.base));
                break;
            }
        }
        if (hit === null)
            throw new X64Diag(134,
                `x64lang: bad guest address ${hex64(va)} width ${len}\n`);
        at = hit;
    }
    if (at + len > memory.buffer.byteLength)
        throw new X64Diag(134,
            `x64lang: bad guest address ${hex64(va)} width ${len}\n`);
    return Buffer.from(memory.buffer, at, len);
}

function syscall(nr, a1, a2, a3, a4, a5, a6) {
    void a4; void a5; void a6;
    /* Every syscall is a delivery point: the engine probes here (__w_sigcall),
     * so the host's pending set has to be current before the call runs. */
    sigBoundary();
    const number = Number(nr);
    switch (number) {
    case 0: { /* read */
        const fd = Number(a1);
        if (fds.get(fd) !== 'in')
            throw new Error(`unsupported read fd ${fd}`);
        const want = Number(a3);
        const take = Math.max(0, Math.min(want, stdinBytes.length - stdinAt));
        const target = Number(a2);
        if (take > 0) {
            if (memory === null)
                throw new Error('read into memory needs a live instance');
            stdinBytes.copy(Buffer.from(memory.buffer), target, stdinAt, stdinAt + take);
            stdinAt += take;
        }
        return BigInt(take);
    }
    case 1: { /* write */
        const fd = Number(a1);
        const bytesOut = read(Number(a2), Number(a3));
        const sink = fds.get(fd);
        const chunks = sink === 'out' ? outChunks : sink === 'err' ? errChunks : null;
        if (chunks === null)
            throw new Error(`unsupported write fd ${fd}`);
        chunks.push(Buffer.from(bytesOut));
        return BigInt(bytesOut.length);
    }
    case 20: { /* writev: the vector's base arrives as a guest address (writev
                  is not a row of the module's WM_SYS_PTR table), and so does
                  every `iov_base`, so both are mapped through the window rows.
                  The descriptors name the same sinks write does. */
        const fd = Number(a1);
        const sink = fds.get(fd);
        const chunks = sink === 'out' ? outChunks : sink === 'err' ? errChunks : null;
        if (chunks === null)
            throw new Error(`unsupported writev fd ${fd}`);
        const count = Number(a3);
        let total = 0;
        for (let i = 0; i < count; i++) {
            const ent = buffer(Number(a2) + i * 16, 16);
            const base = Number(ent.readBigUInt64LE(0));
            const len = Number(ent.readBigUInt64LE(8));
            if (len === 0)
                continue;
            chunks.push(Buffer.from(buffer(base, len)));
            total += len;
        }
        return BigInt(total);
    }
    case 72: /* fcntl: F_GETFD/F_GETFL/F_SETFD/F_SETFL on a descriptor this
                 host hands out are all answered with "the flag is clear" /
                 "accepted"; F_DUPFD is a dup onto the next number. */
        if (Number(a2) === 0)                        /* F_DUPFD */
            return 3n;
        if (Number(a2) === 1 || Number(a2) === 3)    /* F_GETFD / F_GETFL */
            return 0n;
        return 0n;
    case 2:   /* open: the host serves no filesystem, so every path is absent;
                 busybox applets that probe /proc/mounts (df) or /proc/self/*
                 take their missing-file fallback instead of hitting an
                 unsupported-syscall host error. */
    case 4:   /* stat: the host serves no filesystem, so every path is absent */
    case 21:  /* access: the same answer the path's absence gets */
    case 89:  /* readlink: no symlink can exist without a filesystem */
    case 217: /* getdents64: no directory is ever open */
    case 257: /* openat: the host serves no filesystem */
    case 262: /* newfstatat: the same as stat */
        return -2n;                                  /* -ENOENT */
    case 5:   /* fstat: descriptors are pipes with no inode, and -EBADF is the
                 answer the model gives for a number it never handed out */
        return fds.has(Number(a1)) ? 0n : -9n;
    case 8:   /* lseek: every descriptor here is a stream */
        return -29n;                                 /* -ESPIPE */
    case 28:  /* madvise: the soft-MMU table carries no advice to apply */
        return 0n;
    case 204: { /* sched_getaffinity: the model runs on one CPU, and nproc(1)
                   believes the mask rather than the count, so CPU 0 is set. */
        const len = Number(a2);
        const mask = buffer(Number(a3), Math.min(len, 8));
        mask.fill(0);
        if (mask.length >= 8)
            mask[0] = 1;
        return BigInt(Math.min(len, 8));
    }
    case 9: { /* mmap: a bump allocation out of the mmap window */
        /* No table: the 1:1 module has no mmap window at all, so the guest gets
         * -ENOSYS -- the honest answer, and the observable difference the D5
         * differential asserts. */
        if (wins === null || wins.mmap === null)
            return -38n;
        const row = wins.mmap.row;
        const want = Number(a2);
        if (want <= 0)
            return -22n;
        let at = wins.mmap.at;
        if (Number(a1) !== 0) {
            const hint = BigInt(a1);
            if (hint < row.base || hint >= row.base + row.size)
                return -22n;                    /* outside the window */
            at = Number(row.host) + Number(hint - row.base);
        }
        if (at + want > Number(row.host) + Number(row.size))
            return -12n;                        /* -ENOMEM: the window is full */
        Buffer.from(memory.buffer, at, want).fill(0);
        wins.mmap.at = at + want;
        return row.base + BigInt(at - Number(row.host));
    }
    case 10: /* mprotect: the table carries no permissions */
    case 11: /* munmap: the bump allocator never reuses a run */
        return wins === null ? -38n : 0n;
    case 12: { /* brk: the heap window's used length, in guest addresses */
        if (wins === null || wins.brk === null)
            return -38n;
        const row = wins.brk.row;
        const want = BigInt(a1);
        if (want !== 0n) {
            if (want < row.base || want > row.base + row.size)
                return row.base + wins.brk.used; /* the kernel keeps the break */
            wins.brk.used = want - row.base;
        }
        return row.base + wins.brk.used;
    }
    case 13: { /* rt_sigaction. Without --host-signals the model has no signals
                  to deliver, so a handler is recorded by nobody and never runs:
                  answering 0 is the honest "installed and cannot fire" instead
                  of an error a program would treat as fatal. With the flag the
                  action is recorded and the services above hand it back to the
                  guest's own delivery point. */
        if (!sigs.used)
            return 0n;
        const signo = Number(a1);
        const act = Number(a2);
        if (signo < 1 || signo > 64)
            return -22n;                        /* -EINVAL */
        if (act !== 0) {
            /* struct sigaction { handler, flags, restorer, mask } -- the whole
             * 32 bytes, because the union member for SA_SIGINFO is stored in
             * the handler slot. */
            const st = buffer(act, 32);
            sigs.act.set(signo, {
                handler: st.readBigUInt64LE(0),
                flags: st.readBigUInt64LE(8),
                restorer: st.readBigUInt64LE(16),
                mask: st.readBigUInt64LE(24),
            });
        } else {
            sigs.act.delete(signo);
        }
        return 0n;
    }
    case 38: { /* setitimer: the host owns ITIMER_REAL (see sigs above). A guest
                  that asks for one gets it fired at the next boundary, and one
                  that asks for zero disarms it. */
        if (!sigs.used)
            return -38n;                        /* -ENOSYS */
        const which = Number(a1);
        const itv = Number(a2);
        if (which !== 0)
            return -22n;                        /* only ITIMER_REAL exists */
        if (itv !== 0) {
            const v = buffer(itv, 32);
            const usec = v.readBigInt64LE(24);
            if (usec !== 0n || v.readBigInt64LE(16) !== 0n) {
                sigs.timerAt = sigs.bounds + 1;
                sigs.pending &= ~sigBit(14);
            } else {
                sigs.timerAt = 0;
            }
        }
        return 0n;
    }
    case 14: { /* rt_sigprocmask. Without --host-signals there is nothing to
                  mask: musl asks for the old mask on the way into a critical
                  section, so the caller's buffer has to be filled -- an
                  untouched mask would be a value nobody computed. With the flag
                  this is the engine's own mask install (how=SIG_SETMASK, an
                  8-byte set) and the blocked mask is part of the contract: a
                  masked signal must not be delivered. */
        if (!sigs.used) {
            const oldset = Number(a3);
            if (oldset !== 0)
                buffer(oldset, 8).fill(0);
            return 0n;
        }
        const how = Number(a1);
        const set = Number(a2);
        const oldset = Number(a3);
        if (oldset !== 0)
            buffer(oldset, 8).writeBigUInt64LE(sigs.blocked, 0);
        if (set !== 0) {
            const want = buffer(set, 8).readBigUInt64LE(0);
            if (how === 0)
                sigs.blocked |= want;                   /* SIG_BLOCK */
            else if (how === 1)
                sigs.blocked &= ~want;                  /* SIG_UNBLOCK */
            else if (how === 2)
                sigs.blocked = want;                    /* SIG_SETMASK */
            else
                return -22n;                            /* -EINVAL */
            /* SIGKILL and SIGSTOP cannot be blocked. */
            sigs.blocked &= ~(sigBit(9) | sigBit(19));
        }
        return 0n;
    }
    case 16: /* ioctl: this host has no terminal, no interface table and no
                other device behind a descriptor, and the honest answer for that
                is -ENOTTY. A program that probes its stdin (busybox does, with
                TCGETS 0x5401) falls back to its non-tty behaviour instead of
                stopping, and nothing is invented on the guest's behalf. */
        return -25n;
    case 228: { /* clock_gettime(clk, ts) -- the model's clock.
                   *
                   * This is the one host service an *instruction* needs: the
                   * direct backend lowers `rdtsc` to a call of this number
                   * through the module's only ABI import (docs/semantics.md
                   * 2.14), so a host that does not answer it turns every rdtsc
                   * into the reason-9 trap instead of a value. The module has
                   * already translated the pointer to a linear-memory offset
                   * (WM_SYS_PTR row {228, 2, 0}), exactly like uname's buffer,
                   * so this reads the raw offset with read() and never maps it
                   * through the window rows again.
                   *
                   * CLOCK_MONOTONIC (1) is `process.hrtime.bigint()`, which is
                   * monotonic by definition and has an arbitrary epoch -- the
                   * same shape the runtime's clock_gettime has. CLOCK_REALTIME
                   * (0) is Date.now(), in the same 8+8 nanosecond layout the
                   * kernel writes: 64-bit seconds at +0, 64-bit nanoseconds at
                   * +8. Every other clock id is -EINVAL, never a made-up time. */
        const clk = Number(a1);
        const at = Number(a2);
        let sec = 0n;
        let nsec = 0n;
        if (clk === 1) {
            const now = process.hrtime.bigint();
            sec = now / 1000000000n;
            nsec = now % 1000000000n;
        } else if (clk === 0) {
            const ms = BigInt(Date.now());
            sec = ms / 1000n;
            nsec = (ms % 1000n) * 1000000n;
        } else {
            return -22n;
        }
        const ts = read(at, 16);
        ts.writeBigInt64LE(sec, 0);
        ts.writeBigInt64LE(nsec, 8);
        return 0n;
    }
    case 60: /* exit */
    case 231: /* exit_group */
        throw new X64Exit(Number(a1));
    case 158: /* arch_prctl: the module answers SET_FS/SET_GS itself */
        return -22n;
    /* ---- the identity and start-up numbers a real program asks for first ----
     *
     * The fixtures never ask: they are freestanding. A libc-linked static binary
     * (busybox) opens with set_tid_address/set_robust_list/rseq and a getuid
     * family, all before the first line of its own code. This host models one
     * process: uid/gid 0, pid/tid 1, one CPU. The values are fixed so two runs
     * of the same module produce the same bytes, which is what makes the
     * native-vs-direct comparison meaningful; nothing here is derived from the
     * host the test happens to run on. */
    case 39:  /* getpid */
    case 110: /* getppid */
    case 186: /* gettid */
        return 1n;
    case 32: { /* dup: the lowest free descriptor naming the same sink */
        const sink = fds.get(Number(a1));
        if (sink === undefined)
            return -9n;                         /* -EBADF */
        let fd = 3;
        while (fds.has(fd))
            fd++;
        fds.set(fd, sink);
        return BigInt(fd);
    }
    case 33: { /* dup2: `new` starts naming what `old` names */
        const sink = fds.get(Number(a1));
        if (sink === undefined)
            return -9n;
        fds.set(Number(a2), sink);
        return a2;
    }
    case 3: /* close: a descriptor the model has not handed out is EBADF */
        if (!fds.has(Number(a1)) || Number(a1) < 3)
            return fds.has(Number(a1)) ? 0n : -9n;
        fds.delete(Number(a1));
        return 0n;
    case 63: { /* uname: the fixed utsname the model advertises. The module's
                  WM_SYS_PTR row translated the buffer to a linear-memory
                  offset already, so this writes straight into the view. */
        const out = read(Number(a1), 390);
        out.fill(0);
        const put64 = (at, text) => out.write(text, at, 65, 'utf8');
        put64(0, 'Linux');
        put64(65, 'x64lang');
        put64(130, '6.1.0');
        put64(195, '#1');
        put64(260, 'x86_64');
        put64(325, '');
        return 0n;
    }
    case 102: /* getuid */
    case 107: /* geteuid */
        return 0n;
    case 104: /* getgid */
    case 108: /* getegid */
        return 0n;
    case 131: /* sigaltstack: accepted, never used (no signal can arrive) */
        return 0n;
    case 218: { /* set_tid_address: the kernel stores the tid at the pointer;
                   the model's single tid is 1, and a caller that reads the slot
                   back must find that value. */
        const at = Number(a1);
        if (at !== 0)
            buffer(at, 4).writeInt32LE(1, 0);
        return 1n;
    }
    case 273: /* set_robust_list: no futex is ever contended here */
        return 0n;
    case 79: { /* getcwd: the model's working directory is always "/" -- a
                  fixed value, so the answer cannot drift with the host the
                  test runs on. Returns the length including the NUL. */
        const cwd = Buffer.from('/\0', 'utf8');
        if (Number(a2) < cwd.length)
            return -34n;                        /* -ERANGE */
        cwd.copy(Buffer.from(memory.buffer), Number(a1));
        return BigInt(cwd.length);
    }
    case 318: { /* getrandom(buf, len, flags): buf arrives as a translated
                   * linear offset; deterministic bytes, the len on success.
                   * This is the first real syscall glibc/Chrome makes. */
        const len = Number(a2);
        const out = read(Number(a1), len);
        for (let i = 0; i < len; i++)
            out[i] = (i * 37 + 11) & 0xff;
        return BigInt(len);
    }
    case 302: /* prlimit64: the rlimit table is not modelled, so report the
                 unlimited defaults without writing them. */
        return 0n;
    case 160: /* setrlimit: the same table as prlimit64, so the same answer.
                  A guest that lowers its own RLIMIT_CORE at start-up treats a
                  refusal as fatal, and "the limit is unlimited and the write
                  was accepted" is the honest model answer for a host that has
                  no rlimit table to write. */
        return 0n;
    case 267: /* readlinkat: this host serves no filesystem, so every path is
                  absent. -ENOENT is the model's answer for a path the firmware
                  does not serve, and a caller looking for its own
                  /proc/self/exe takes the fallback for it instead of dying. */
        return -2n;
    case 334: /* rseq: -ENOSYS is the kernel's answer on a machine without the
                  registration, and musl's start-up takes the fallback for it
                  (a registered rseq area is not needed to run single-threaded). */
        return -38n;
    case 157: /* prctl: every operation the model's guests ask for here
                  (PR_SET_NAME, PR_SET_DUMPABLE, PR_SET_VMA_ANON_NAME) is a
                  no-op, and the kernel's answer for an accepted one is 0. */
        return 0n;
    default:
        throw new Error(`unsupported syscall ${number}`);
    }
}

/* The runtime's two diagnostics, byte for byte (wasm/x64_runtime.c): the soft
 * MMU's "bad guest address" line ends the guest with 134, a trap with 132. */
function badAddr(addr, width) {
    throw new X64Diag(134,
        `x64lang: bad guest address ${hex64(Number(addr))} width ${Number(width)}\n`);
}

function trap(where, reason) {
    if (options.trapDump)
        dumpTrapState(Number(where), Number(reason));
    throw new X64Diag(132,
        `x64lang: guest trap at ${hex64(Number(where))} reason ${Number(reason)} `
        + `(${trapReasonText(Number(reason))})\n`);
}

/* --trap-dump (opt-in diagnostic): the direct backend's shared GPR spill block
 * lives at guest-linear offset 0x100 (state_base: rax,rcx,rdx,rbx,rsp,rbp,rsi,
 * rdi,r8..r15, then the packed flag word at +128). wl_trap does not re-spill
 * the current wasm locals, so the block holds the state at the last call
 * boundary -- which for an SSE fault after a call is the same frame's rsp/rbp.
 * Reading it out and walking [rbp] plus the stack around rsp is what names a
 * frame whose ABI alignment is off by 8. */
function dumpTrapState(where, reason) {
    const names = ['rax', 'rcx', 'rdx', 'rbx', 'rsp', 'rbp', 'rsi', 'rdi',
        'r8', 'r9', 'r10', 'r11', 'r12', 'r13', 'r14', 'r15'];
    const line = (s) => process.stderr.write(`trap-dump: ${s}\n`);
    const h = (v) => `0x${v.toString(16).padStart(16, '0')}`;
    line(`rip=${h(BigInt(where))} reason=${reason} (${trapReasonText(reason)})`);
    if (memory === null) {
        line('no live memory');
        return;
    }
    const view = new DataView(memory.buffer);
    const gpr = [];
    for (let i = 0; i < 16; i++)
        gpr.push(view.getBigUint64(0x100 + i * 8, true));
    for (let i = 0; i < 16; i++)
        line(`${names[i]}=${h(gpr[i])}`);
    line(`flags=${h(view.getBigUint64(0x180, true))}`);
    const rsp = gpr[4];
    const rbp = gpr[5];
    line(`rsp%16=${Number(rsp & 15n)} rbp%16=${Number(rbp & 15n)}`);
    /* guest VA -> host offset through the published window rows */
    const qword = (va) => {
        try {
            return buffer(va, 8).readBigUInt64LE(0);
        } catch (e) {
            return null;
        }
    };
    if (rsp !== 0n) {
        let top = rsp + 0x400n;
        if (wins !== null) {
            for (const row of wins.rows)
                if (row.kind === 2 && rsp >= row.base && rsp < row.base + row.size)
                    top = row.base + row.size;
        }
        line('stack words from rsp upward (code-looking values in [0x1263a000,0x20300000]):');
        for (let va = rsp; va < top; va += 8n) {
            const v = qword(va);
            if (v === null)
                break;
            const code = v >= 0x1263a000n && v < 0x20300000n;
            const nonzero = v !== 0n || (va - rsp) < 0x40n;
            if (code || nonzero)
                line(`  [${h(va)}] (rsp+0x${(va - rsp).toString(16)}) = ${h(v)}${code ? '  <code>' : ''}`);
        }
    }
    if (rbp !== 0n) {
        line('stack at rbp:');
        for (let off = -0x40; off <= 0x80; off += 8) {
            const v = qword(rbp + BigInt(off));
            line(`  [rbp${off < 0 ? '-' : '+'}0x${Math.abs(off).toString(16)}] = ${v === null ? '?' : h(v)}`);
        }
        line('rbp chain:');
        let bp = rbp;
        for (let depth = 0; depth < 16 && bp !== 0n; depth++) {
            const next = qword(bp);
            const ret = qword(bp + 8n);
            line(`  #${depth} rbp=${h(bp)} [rbp]=${next === null ? '?' : h(next)} [rbp+8]=${ret === null ? '?' : h(ret)} ret%16=${ret === null ? '?' : Number(ret & 15n)}`);
            if (next === null || next === bp || next === 0n)
                break;
            bp = next;
        }
    }
}

/* Host services the direct backend imports. Each module's real import section
 * decides which of these it receives; nothing is handed to a module that did
 * not ask for it. */
const hostFns = {
    'linux.syscall': syscall,
    'env.__x64_bad_addr': badAddr,
    'env.__x64_trap': trap,
};
const allModules = [leader, ...parts];
/* A build with --host-signals imports the four signal services in every slice;
 * any one of them turns the model's signal row on (same contract as before). */
const usesHostSignals = allModules.some((entry) =>
    WebAssembly.Module.imports(entry.module).some(
        (imp) => imp.module === 'env' && imp.name.startsWith('__x64_host_signal_')));
if (usesHostSignals) {
    sigs.used = true;
    hostFns['env.__x64_host_signal_take'] = sigTake;
    hostFns['env.__x64_host_signal_info'] = sigInfo;
    hostFns['env.__x64_host_signal_pending'] = sigPending;
    hostFns['env.__x64_host_signal_blocked'] = sigBlocked;
}

/* Shared wasm objects, defined/exported by module 0 and imported by followers.
 * Filled from module 0's actual export descriptors, never guessed. */
const shared = { memory: null, table: null, globals: new Map() };
const partInstances = [];

/* Build the import object for one module from its actual import section:
 * function imports bind to the host shims, env.memory / env.__indirect_function_table
 * / env.__w_gN bind to the exact objects module 0 exported (the same Memory,
 * Table and Global instances, not copies). Anything else is a link error we
 * name before instantiation. */
function moduleImports(entry) {
    const imports = { linux: {}, env: {} };
    for (const imp of WebAssembly.Module.imports(entry.module)) {
        const key = `${imp.module}.${imp.name}`;
        if (Object.prototype.hasOwnProperty.call(hostFns, key)) {
            if (imp.kind !== 'function')
                throw new Error(`${entry.path}: host import ${key} is a ${imp.kind}, not a function`);
            imports[imp.module][imp.name] = hostFns[key];
            continue;
        }
        if (imp.module !== 'env')
            throw new Error(`${entry.path}: cannot bind import ${key} (${imp.kind})`);
        if (imp.kind === 'memory' && imp.name === 'memory') {
            if (shared.memory === null)
                throw new Error(`${entry.path}: imports env.memory before module 0 ` +
                    'exported it (module 0 must be the split leader; followers are --part)');
            imports.env.memory = shared.memory;
            continue;
        }
        if (imp.kind === 'table' && imp.name === '__indirect_function_table') {
            if (shared.table === null)
                throw new Error(`${entry.path}: imports env.__indirect_function_table ` +
                    'before module 0 exported it');
            imports.env.__indirect_function_table = shared.table;
            continue;
        }
        if (imp.kind === 'global' && /^__w_g[0-9]+$/.test(imp.name)) {
            const global = shared.globals.get(imp.name);
            if (global === undefined)
                throw new Error(`${entry.path}: imports env.${imp.name}, which module 0 ` +
                    'did not export');
            imports.env[imp.name] = global;
            continue;
        }
        throw new Error(`${entry.path}: unsupported import ${key} (${imp.kind})`);
    }
    return imports;
}

let exitCode = 0;
let failure = null;
let instance = null;
const tRun0 = nowMs();
try {
    /* Instantiation order: module 0 first (it defines memory/table/globals and
     * writes every data segment), then each follower in --part order (its
     * active element segment fills its own rows of the shared table). `_start`
     * runs only after every slice is up. */
    let t = nowMs();
    instance = new WebAssembly.Instance(leader.module, moduleImports(leader));
    leader.instantiateMs = nowMs() - t;
    memory = instance.exports.memory;
    if (!(memory instanceof WebAssembly.Memory))
        throw new Error(`${leader.path}: module 0 exports no memory`);
    for (const exp of WebAssembly.Module.exports(leader.module)) {
        const value = instance.exports[exp.name];
        if (exp.kind === 'memory' && value instanceof WebAssembly.Memory)
            shared.memory = value;
        else if (exp.kind === 'table' && value instanceof WebAssembly.Table)
            shared.table = value;
        else if (exp.kind === 'global' && value instanceof WebAssembly.Global)
            shared.globals.set(exp.name, value);
    }
    if (shared.memory === null)
        throw new Error(`${leader.path}: module 0 exports no memory`);
    wins = loadWindows(instance);
    for (const part of parts) {
        t = nowMs();
        const partInstance = new WebAssembly.Instance(part.module, moduleImports(part));
        part.instantiateMs = nowMs() - t;
        partInstances.push(partInstance);
        for (const exp of WebAssembly.Module.exports(part.module)) {
            if (exp.kind === 'memory' && partInstance.exports[exp.name] !== shared.memory)
                throw new Error(`${part.path}: exported memory ${exp.name} is not the shared memory`);
            if (exp.kind === 'table'
                    && partInstance.exports[exp.name] !== shared.table)
                throw new Error(`${part.path}: exported table ${exp.name} is not the shared table`);
        }
    }
    if (options.growPages > 0) {
        const oldPages = memory.grow(options.growPages);
        if (options.timing)
            console.log(`info: memory.grow(${options.growPages}) returned ${oldPages}; ` +
                `${memory.buffer.byteLength / 65536} page(s) shared by all instances`);
    }
    if (!hasStart) {
        const entry = instance.exports._start;
        if (entry === undefined)
            usage(`${wasmPath}: no start section and no _start export`);
        entry();
        /* The wrapper traps reason 1 if the entry returns, so reaching here
         * means the module does not follow the ABI the tests assume. */
        failure = new Error('the guest returned from _start without exiting');
    }
} catch (error) {
    if (error instanceof X64Exit) {
        /* A process status is eight bits wide: js/core.mjs's resultOf() does the
         * same mask, and the kernel does it to the native run, so a guest that
         * exits 1069 is observed as 45 everywhere. */
        exitCode = error.code & 0xff;
    } else if (error instanceof X64Diag) {
        exitCode = error.code;
        errChunks.push(Buffer.from(error.text, 'utf8'));
    } else {
        failure = error;
    }
}
const runMs = nowMs() - tRun0;
if (options.timing) {
    const entries = [leader, ...parts];
    for (const entry of entries) {
        const inst = entry.instantiateMs === null
            ? 'failed' : `${entry.instantiateMs.toFixed(3)}ms`;
        console.log(`info: timing ${entry.path}: read=${entry.readMs.toFixed(3)}ms ` +
            `compile=${entry.compileMs.toFixed(3)}ms instantiate=${inst}`);
    }
    const compileMs = entries.reduce((sum, e) => sum + e.compileMs, 0);
    const instantiateMs = entries.reduce((sum, e) => sum + (e.instantiateMs ?? 0), 0);
    console.log(`info: timing total: modules=${entries.length} ` +
        `compile=${compileMs.toFixed(3)}ms instantiate=${instantiateMs.toFixed(3)}ms ` +
        `run=${runMs.toFixed(3)}ms` +
        (partInstances.length !== 0
            ? ` table_rows=${shared.table === null ? 0 : shared.table.length} ` +
              `shared_globals=${[...shared.globals.keys()].filter(
                  (name) => /^__w_g[0-9]+$/.test(name)).length}` : ''));
}

if (failure !== null) {
    console.log(`FAIL: ${wasmPath}: the guest could not run: ${failure.message}`);
    process.exit(1);
}

const out = Buffer.concat(outChunks);
const err = Buffer.concat(errChunks);
if (err.length !== 0 && options.expectErr === null)
    process.stderr.write(err);
if (options.saveOut !== null)
    writeFileSync(options.saveOut, out);
if (options.saveErr !== null)
    writeFileSync(options.saveErr, err);

let failed = 0;
function ok(text) {
    console.log(`ok: ${text}`);
}
function bad(text) {
    console.log(`FAIL: ${text}`);
    failed = 1;
}

if (exitCode === options.expectExit) {
    ok(`${wasmPath}: exit code ${exitCode} matches --expect-exit ${options.expectExit}`);
} else {
    bad(`${wasmPath}: exit code ${exitCode}, want ${options.expectExit}`);
}

function compare(label, got, want, path) {
    if (got.equals(want)) {
        ok(`${wasmPath}: ${label} is byte-for-byte ${path} (${got.length} bytes)`);
        return;
    }
    let at = 0;
    while (at < Math.min(got.length, want.length) && got[at] === want[at])
        at++;
    bad(`${wasmPath}: ${label} differs from ${path} `
        + `(got ${got.length} bytes, want ${want.length})`);
    console.log(`     first difference at byte ${at}`);
    console.log(`     got  ${got.subarray(0, 64).toString('hex')}`);
    console.log(`     want ${want.subarray(0, 64).toString('hex')}`);
}

if (options.saveMem !== null) {
    if (memory === null)
        usage('--save-mem needs a live instance');
    writeFileSync(options.saveMem, Buffer.from(memory.buffer));
}
if (options.dumpMem !== null) {
    const [base, len] = options.dumpMem.split(':').map(Number);
    const view = Buffer.from(memory.buffer).subarray(base, base + len);
    for (let at = 0; at < view.length; at += 16) {
        const row = view.subarray(at, at + 16);
        console.log(`${(base + at).toString(16).padStart(6, '0')}  `
            + row.toString('hex').padEnd(32) + '  '
            + row.toString('latin1').replace(/[^\x20-\x7e]/g, '.'));
    }
}
if (wantOut !== null)
    compare('stdout', out, wantOut, options.expectOut);
if (wantErr !== null)
    compare('stderr', err, wantErr, options.expectErr);

/* Report the host shape that was exercised, so a log shows which path ran. */
ok(`${wasmPath}: host ran the guest `
    + (hasStart ? 'from the start section' : 'through the exported _start'));

process.exit(failed === 0 ? 0 : 1);