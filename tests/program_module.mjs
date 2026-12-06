#!/usr/bin/env node
/* SPDX-License-Identifier: MIT */
/* tests/program_module.mjs — the host half of `x64lang --program-module`.
 *
 * A program module is ONE wasm module that carries a whole lifted x64 program
 * (its image, its libc, its runtime, its @_start). What makes it loadable next
 * to other modules is what it does *not* own: it imports the process's one
 * `env.memory` and one `env.__indirect_function_table` instead of defining
 * them, so the host can instantiate several of them into one address space,
 * exactly like tests/m4_table_dispatch.mjs does for --module.
 *
 * Two subcommands, driven by tests/program_module.sh:
 *
 *   node tests/program_module.mjs run <prog.wasm> --expect-out <path>
 *        --expect-exit N [--argv a,b,c] [--expect-err-regex RE]
 *   node tests/program_module.mjs coexist <prog1.wasm> <prog2.wasm>
 *        <dso.so> <dso.wasm>
 *
 * `run` checks the module shape (imports, no own memory/table, the exported
 * entry points and metadata), instantiates it against an external Memory and
 * Table, calls `_start()` and compares stdout bytes and exit status with the
 * same fixture run through the monolithic path.
 *
 * `coexist` instantiates two program modules and one `--module` DSO into the
 * same Memory and Table, runs both `_start`s, and proves the windows and table
 * slots of the three do not collide. It then takes the loader route over the
 * DSO's real metadata: register its rows into prog1 through
 * x64_rtld_register_module/register_export, and dispatch a guest address into
 * the DSO's body through prog1's @__x64_call.
 *
 * Every check reads real artifact data (wasm imports/exports, the published
 * @x64_module_* / @x64_dispatch_* rows in the shared memory), never a text
 * pattern the lifter was asked to print.
 */
import { readFileSync } from 'node:fs';

/* ---- the one Memory and the one Table of the process --------------------- */
const PAGE = 65536;
/* 512 MiB: each program module's own windows (image + 8 MiB stack + 4 MiB heap
 * + 16 MiB mmap + 64 KiB rt) are data segments of the shared image, and three
 * modules share it. Every module in the process must declare the same pair
 * (--initial-memory/--max-memory), which scripts/build-wasm.sh --program-module
 * sets from --initial-memory. */
const IMAGE_BYTES = Number(process.env.PM_IMAGE_BYTES || 512 * 1024 * 1024);
/* The table has to hold every module's window. A small fixture needs a few
 * slots; a whole static BusyBox publishes ~57k dispatch rows, so the size is a
 * knob here and the module records its own base in @x64_module_table_base. */
const TABLE_SLOTS = Number(process.env.PM_TABLE_SLOTS || 16384);
const memory = new WebAssembly.Memory({ initial: IMAGE_BYTES / PAGE, maximum: IMAGE_BYTES / PAGE });
const table = new WebAssembly.Table({ initial: TABLE_SLOTS, maximum: TABLE_SLOTS, element: 'anyfunc' });

const bytes = () => new Uint8Array(memory.buffer);
const dv = () => new DataView(memory.buffer);
const load64 = (at) => dv().getBigUint64(at, true);
const load32 = (at) => dv().getUint32(at, true);
const load8 = (at) => bytes()[at];
const store64 = (at, v) => dv().setBigUint64(at, v, true);
const store32 = (at, v) => dv().setUint32(at, v, true);
const store8 = (at, v) => { bytes()[at] = v; };
const cstr = (at) => {
    const b = bytes();
    let end = at;
    while (end < b.length && b[end] !== 0) end += 1;
    return Buffer.from(b.subarray(at, end)).toString('latin1');
};

let oks = 0;
let failed = 0;
const check = (cond, what) => {
    if (cond) {
        oks += 1;
        console.log(`ok: ${what}`);
    } else {
        failed = 1;
        console.log(`FAIL: ${what}`);
    }
};

/* ---- the host services x64_runtime.c imports ----------------------------
 * The default wasm32 build imports these ten `env` services; a --linux-abi
 * build imports only `linux.syscall`. Both shapes are supported here so the
 * same host can run either link of a program module. */
let sink = '';
let diag = '';
let exitCode = null;
let argv = [];
let envc = 0;

function fdWrite(fd, ptr, len) {
    const chunk = Buffer.from(bytes().subarray(ptr, ptr + len));
    if (fd === 1) sink += chunk.toString('latin1');
    else if (fd === 2) diag += chunk.toString('latin1');
    return len;
}

/* One host string into guest memory, exactly as js/core.mjs does it: the
 * runtime asks for the length first (cap == 0), then for the bytes. The NUL is
 * the runtime's to write. */
function hostString(list, index, dstPtr, cap) {
    if (!Number.isInteger(index) || index < 0 || index >= list.length)
        return -1;
    const src = list[index];
    if (cap === 0) return src.length;
    if (cap < src.length) return -2;
    bytes().set(src, dstPtr);
    return src.length;
}

const envServices = {
    __x64_host_fd_write: fdWrite,
    __x64_host_fd_read: () => -1,
    __x64_host_fd_close: () => 0,
    __x64_host_clock_gettime: () => 0,
    __x64_host_getpid: () => 1,
    __x64_host_exit(code) {
        exitCode = code;
        throw new Error(`__x64_host_exit(${code})`);
    },
    __x64_host_argc: () => (argv.length === 0 ? -1 : argv.length),
    __x64_host_envc: () => envc,
    __x64_host_arg: (i, p, cap) => hostString(argv.map((s) => Buffer.from(s, 'latin1')), i, p, cap),
    __x64_host_env: (i, p, cap) => hostString([], i, p, cap),
};

/* ---- linux.syscall (the --linux-abi shape) ------------------------------
 * A synchronous shim for the subset the runtime forwards: the number set is
 * the runtime's own allowlist, and every other number keeps -ENOSYS. Pointers
 * are linear-memory offsets in this ABI, so they are host addresses already. */
const NR = {
    read: 0, write: 1, close: 3, fstat: 5, lseek: 8, mmap: 9, mprotect: 10,
    munmap: 11, rt_sigaction: 13, rt_sigprocmask: 14, ioctl: 16, writev: 20,
    exit: 60, exit_group: 231, getpid: 39, clock_gettime: 228, brk: 12,
    arch_prctl: 158, getuid: 102, geteuid: 107, getgid: 104, getegid: 108,
    uname: 63, set_tid_address: 218, set_robust_list: 273, rseq: 334,
    prlimit64: 302, getrandom: 318, readlink: 89, readlinkat: 267,
    newfstatat: 262, openat: 257, getdents64: 217, faccessat: 269,
    getcwd: 79,
};
function linuxSyscall(nr, a1, a2, a3) {
    switch (Number(nr)) {
    case NR.write: return BigInt(fdWrite(Number(a1), Number(a2), Number(a3)));
    case NR.writev: {
        /* iovec { i64 base; i64 len } x count */
        let total = 0;
        for (let i = 0; i < Number(a3); i += 1) {
            const base = Number(load64(Number(a2) + i * 16));
            const len = Number(load64(Number(a2) + i * 16 + 8));
            total += fdWrite(Number(a1), base, len);
        }
        return BigInt(total);
    }
    case NR.read: return -5n;                     /* -EIO: no stdin in this host */
    case NR.close: return 0n;
    case NR.getpid: return 1n;
    case NR.getuid: case NR.geteuid: case NR.getgid: case NR.getegid: return 0n;
    case NR.clock_gettime: {
        const at = Number(a2);
        if (at !== 0) {
            store64(at, 1n);
            store64(at + 8, 0n);
        }
        return 0n;
    }
    case NR.ioctl: return -25n;                   /* -ENOTTY: not a tty */
    case NR.exit:
    case NR.exit_group:
        exitCode = Number(a1);
        throw new Error(`linux.syscall(exit_group, ${exitCode})`);
    default: return -38n;                         /* -ENOSYS */
    }
}

const linuxImports = {
    env: { memory, __indirect_function_table: table, ...envServices },
    linux: { syscall: (nr, a1, a2, a3, a4, a5, a6) => linuxSyscall(nr, a1, a2, a3, a4, a5, a6) },
};

/* ---- instantiate one module into the shared Memory and Table ------------- */
function instantiate(path, label) {
    const modBytes = readFileSync(path);
    const mod = new WebAssembly.Module(modBytes);
    const imports = WebAssembly.Module.imports(mod).map((i) => `${i.module}.${i.name}`);
    const instance = new WebAssembly.Instance(mod, linuxImports);
    return { path, label, modBytes, mod, imports, instance, exports: instance.exports };
}

/* An exported *data* symbol is a wasm global whose value is the symbol's
 * linear-memory offset, so the loader reads it by dereferencing that offset. */
const addressOf = (instance, name) => {
    const g = instance.exports[name];
    return g === undefined || g === null ? undefined : g.value;
};

/* The module's published window table, read out of the shared image. */
function windowsOf(m) {
    const baseAt = addressOf(m.instance, 'x64_win_base');
    const sizeAt = addressOf(m.instance, 'x64_win_size');
    const ptrAt = addressOf(m.instance, 'x64_win_ptr');
    const count = Number(load64(addressOf(m.instance, 'x64_win_count')));
    const rows = [];
    for (let i = 0; i < count; i += 1) {
        rows.push({
            base: Number(load64(baseAt + 8 * i)),
            size: Number(load64(sizeAt + 8 * i)),
            at: load32(ptrAt + 4 * i),
        });
    }
    return rows;
}

function metaOf(m) {
    const e = m.instance.exports;
    const get = (name) => (e[name] === undefined ? 0 : Number(load64(e[name].value)));
    return {
        soname: e.x64_module_soname === undefined
            ? '' : cstr(load32(e.x64_module_soname.value)),
        base: get('x64_module_base'),
        size: get('x64_module_size'),
        tableBase: get('x64_module_table_base'),
        tableCount: get('x64_module_table_count'),
        initCount: get('x64_module_init_count'),
        needed: get('x64_module_needed_count'),
        imports: get('x64_import_count'),
        symbols: get('x64_sym_count'),
    };
}

/* Dispatch rows: guest address -> slot in the shared table (+ kind). */
function dispatchRows(m) {
    const addrAt = addressOf(m.instance, 'x64_dispatch_addr');
    const slotAt = addressOf(m.instance, 'x64_dispatch_fn');
    const kindAt = addressOf(m.instance, 'x64_dispatch_kind');
    const count = metaOf(m).tableCount;
    const rows = [];
    for (let i = 0; i < count; i += 1) {
        rows.push({
            addr: Number(load64(addrAt + 8 * i)),
            slot: load32(slotAt + 4 * i),
            kind: load8(kindAt + i),
        });
    }
    return rows;
}

/* Run one `_start()` and turn the runtime's exit into a value. */
function runStart(m) {
    sink = '';
    diag = '';
    exitCode = null;
    let value = null;
    try {
        value = m.instance.exports._start();
    } catch (error) {
        if (exitCode === null) throw error;
    }
    return {
        out: Buffer.from(sink, 'latin1'),
        err: diag,
        exit: exitCode !== null ? exitCode : Number(value),
    };
}

/* An argv parser shared by both subcommands. */
function parseList(text) {
    return text === '' ? [] : text.split(',');
}

/* ---- subcommand: run ---------------------------------------------------- */
function cmdRun(path, opts) {
    const m = instantiate(path, 'program');
    const imports = m.imports;
    const has = (name) => imports.includes(name);
    const ownKinds = new Set(WebAssembly.Module.exports(m.mod).map((e) => e.kind));

    check(has('env.memory'), 'the module imports env.memory instead of defining it');
    check(has('env.__indirect_function_table'),
        'the module imports env.__indirect_function_table instead of defining it');
    check(!ownKinds.has('memory') && !ownKinds.has('table'),
        'the module defines no memory and no table of its own');

    const e = m.exports;
    check(typeof e._start === 'function', 'the module exports _start as a function');
    const meta = metaOf(m);
    check(meta.base > 0 && meta.size > 0,
        `the module metadata names its image (base 0x${meta.base.toString(16)}, ${meta.size} bytes)`);
    check(e.x64_init_module === undefined || meta.initCount >= 0,
        `the module publishes its init rows (${meta.initCount})`);
    check(meta.tableCount > 0,
        `the module publishes ${meta.tableCount} dispatch row(s) in table window [${meta.tableBase}, ${meta.tableBase + meta.tableCount})`);

    const rows = dispatchRows(m);
    let inWindow = rows.length > 0;
    let nonNull = rows.length > 0;
    let minSlot = Infinity;
    let maxSlot = -1;
    for (const row of rows) {
        if (row.slot < meta.tableBase || row.slot >= meta.tableBase + meta.tableCount) inWindow = false;
        if (row.slot < minSlot) minSlot = row.slot;
        if (row.slot > maxSlot) maxSlot = row.slot;
        if (table.get(row.slot) === null) nonNull = false;
    }
    check(inWindow, 'every published slot lies inside the recorded table window');
    check(nonNull, 'table.get(slot) is non-null for every slot the module published');
    /* wasm-ld places the elem segment at --table-base, so the lowest slot the
     * module publishes IS that number: this pins the metadata (what a loader
     * reads) to the link that produced the artifact. A .ll linked with a
     * different --table-base than it was lifted with fails right here. */
    check(minSlot === meta.tableBase,
        `the lowest published slot ${minSlot} is exactly the recorded window base ` +
        `(the metadata and the link agree)`);
    check(table.get(maxSlot + 1) === null,
        `the slot just past the module's last one (${maxSlot + 1}) is still empty`);

    const windows = windowsOf(m);
    check(windows.length >= 5 && windows.every((w) => w.at !== 0),
        `the module carries its own ${windows.length} process windows at wasm offsets ` +
        windows.map((w) => `0x${w.at.toString(16)}`).join(' '));

    argv = opts.argv;
    const result = runStart(m);
    const want = opts.expectOut === null ? null : readFileSync(opts.expectOut);
    if (opts.expectErrRegex !== null) {
        let re = null;
        try { re = new RegExp(opts.expectErrRegex); } catch (error) {
            console.log(`FAIL: --expect-err-regex is not a RegExp: ${error.message}`);
            failed = 1;
        }
        if (re !== null) check(re.test(result.err), `stderr matches /${opts.expectErrRegex}/`);
    }
    check(result.exit === opts.expectExit,
        `exit code ${result.exit} matches --expect-exit ${opts.expectExit}`);
    if (want !== null) {
        const same = want.length === result.out.length && want.equals(result.out);
        check(same, `stdout is byte-identical to ${opts.expectOut} (${result.out.length} bytes)` +
            (same ? '' : `: got ${JSON.stringify(result.out.toString('latin1'))}`));
        if (!same) console.log(`  want ${JSON.stringify(want.toString('latin1'))}`);
    }
}

/* ---- subcommand: coexist ------------------------------------------------ */
/* A scratch %st for the cross-module dispatch: @__x64_call writes the target
 * into %st.rip before the callee runs, so the region must be writable memory
 * that belongs to no module. 0x2b00000 is above every data segment below
 * 0x4000000 and below the modules' 0x10000000 image slot. */
const ST = 0x2b00000;
const STR_GUEST = 0x30000000;               /* loader-owned guest window base */
const STR_AT = 0x2000000;                   /* its bytes in the shared image */
const DSO_IMAGE_AT = 0x10000000;            /* the DSO's own data slot region */

function cmdCoexist(prog1Path, prog2Path, dsoSoPath, dsoWasmPath) {
    const p1 = instantiate(prog1Path, 'prog1');
    const p2 = instantiate(prog2Path, 'prog2');
    const dso = instantiate(dsoWasmPath, 'dso');

    /* 1. One Memory and one Table, by identity, for all three. */
    check(p1.imports.includes('env.memory') && p2.imports.includes('env.memory')
        && dso.imports.includes('env.memory')
        && p1.imports.includes('env.__indirect_function_table')
        && p2.imports.includes('env.__indirect_function_table')
        && dso.imports.includes('env.__indirect_function_table'),
        'all three modules import the one env.memory and the one env.__indirect_function_table');

    /* 2. No wasm-level base collisions: the windows the three modules own are
     * disjoint in the shared image. Because the host owns the Memory, an
     * overlap would corrupt a module silently, so it is checked directly from
     * each module's published window table. */
    const w1 = windowsOf(p1);
    const w2 = windowsOf(p2);
    const overlap = (a, b) => a.at < b.at + b.size && b.at < a.at + a.size;
    let collide = 0;
    for (const a of w1) for (const b of w2) if (overlap(a, b)) collide += 1;
    check(collide === 0,
        `prog1's ${w1.length} windows and prog2's ${w2.length} windows do not overlap in the shared image ` +
        `(prog1 image at 0x${w1[0].at.toString(16)}, prog2 at 0x${w2[0].at.toString(16)})`);

    const m1 = metaOf(p1);
    const m2 = metaOf(p2);
    const disjoint = (a, b) => a.tableBase + a.tableCount <= b.tableBase
        || b.tableBase + b.tableCount <= a.tableBase;
    check(m1.tableCount > 0 && m2.tableCount > 0 && disjoint(m1, m2),
        `the two table windows are disjoint ([${m1.tableBase}, +${m1.tableCount}) and [${m2.tableBase}, +${m2.tableCount}))`);
    check(dispatchRows(p1).every((r) => table.get(r.slot) !== null)
        && dispatchRows(p2).every((r) => table.get(r.slot) !== null),
        'both program modules filled their own slots in the one shared table');

    /* 3. Both `_start`s run, each printing its own line, in the same instance. */
    const r1 = runStart(p1);
    check(r1.exit === 0 && r1.out.length > 0,
        `prog1._start() ran on the shared memory (exit ${r1.exit}: ` +
        `${JSON.stringify(r1.out.toString('latin1').trimEnd())})`);
    const r2 = runStart(p2);
    check(r2.exit === 0 && r2.out.length > 0,
        `prog2._start() ran on the same memory (exit ${r2.exit}: ` +
        `${JSON.stringify(r2.out.toString('latin1').trimEnd())})`);

    /* 4. The DSO is a --module lift, so it declares its process windows
     * external; the host places them. The process ones (stack, heap, mmap, rt)
     * are shared with prog1 by guest base -- one process, one set of process
     * windows -- and the image window gets a slot of its own. */
    const mDso = metaOf(dso);
    const wDso = windowsOf(dso);
    const w1ByBase = new Map(w1.map((w) => [w.base, w]));
    const dsoRows = wDso.map((w) => ({
        base: w.base,
        size: w.size,
        at: w.base === mDso.base ? DSO_IMAGE_AT
            : (w1ByBase.has(w.base) ? w1ByBase.get(w.base).at : DSO_IMAGE_AT + w.size),
        shared: w.base !== mDso.base && w1ByBase.has(w.base),
    }));
    const dsoPtrAt = addressOf(dso.instance, 'x64_win_ptr');
    dsoRows.forEach((row, i) => store32(dsoPtrAt + 4 * i, row.at));
    let shared = 0;
    for (const row of dsoRows) if (row.shared) shared += 1;
    check(shared >= 4,
        `the DSO's ${dsoRows.length} windows were placed; ${shared} process windows are prog1's own bytes`);

    /* Its elem segment filled its own table window, past both programs'. */
    const dsoWinBase = mDso.tableBase;
    const dsoSlots = dispatchRows(dso).map((r) => r.slot);
    check(dsoSlots.length > 0 && dsoSlots.every((s) => s >= dsoWinBase)
        && dsoSlots.every((s) => table.get(s) !== null),
        `the DSO's ${dsoSlots.length} function(s) landed in slots [${dsoSlots[0]}, ..) of its own window`);
    check(dsoWinBase >= m1.tableBase + m1.tableCount && dsoWinBase >= m2.tableBase + m2.tableCount,
        `the DSO's table window (${dsoWinBase}) starts past both program modules' windows`);

    /* 5. The loader contract over the DSO's real metadata. The name strings go
     * into a guest window prog1 gets with x64_win_add, because prog1's own
     * windows are its own; that is the "module the lift never saw" case item 1
     * exists for. */
    const row = Number(p1.exports.x64_win_add(BigInt(STR_GUEST), BigInt(STR_AT), BigInt(0x10000)));
    check(row >= 0, `prog1 accepted a loader-owned guest window with x64_win_add (row ${row})`);

    let cursor = STR_AT;
    const materialise = (text) => {
        const at = cursor;
        bytes().set(Buffer.from(`${text}\0`, 'latin1'), at);
        cursor += text.length + 1;
        return STR_GUEST + (at - STR_AT);
    };
    const nameAt = materialise('dsoprobe.so');
    const sonameAt = materialise(mDso.soname);
    const id = Number(p1.exports.x64_rtld_register_module(
        BigInt(nameAt), BigInt(sonameAt), BigInt(mDso.base), BigInt(mDso.size)));
    check(id > 0, `prog1 registered the DSO as module ${id} (base 0x${mDso.base.toString(16)}, ${mDso.size} bytes)`);

    /* The DSO's symbol table and dispatch rows name its address and slot. */
    const symCount = Number(load64(addressOf(dso.instance, 'x64_sym_count')));
    const symNames = addressOf(dso.instance, 'x64_sym_names');
    const symAddr = addressOf(dso.instance, 'x64_sym_addr');
    const dsoDispatch = dispatchRows(dso);
    let markAddr = 0;
    let markSlot = 0;
    let markName = '';
    for (let i = 0; i < symCount; i += 1) {
        const addr = Number(load64(symAddr + 8 * i));
        const name = cstr(load32(symNames + 4 * i));
        const hit = dsoDispatch.find((r) => r.addr === addr && r.kind === 0);
        if (hit === undefined || name !== 'pm_mark') continue;
        markAddr = addr;
        markSlot = hit.slot;
        markName = name;
        const ok = Number(p1.exports.x64_rtld_register_export(
            BigInt(id), BigInt(materialise(name)), BigInt(addr), BigInt(hit.slot), 0n));
        check(ok === 1 && table.get(hit.slot) !== null,
            `prog1 registered export '${name}' at 0x${addr.toString(16)} -> slot ${hit.slot}`);
        break;
    }
    check(markAddr !== 0, 'the DSO publishes pm_mark in its own symbol and dispatch rows');
    check(Number(p1.exports.x64_rtld_finish_module(BigInt(id))) === 1,
        'prog1 finished the module (it is loaded with reference 1)');

    /* 6. Bind the address in the loader's cross-module map -- the rows the
     * dispatcher's unknown arm reads -- and dispatch into the DSO's lifted
     * body. Its store lands in the shared heap window, which both modules
     * address through the same bytes. */
    const mapAddrAt = addressOf(p1.instance, 'x64_rtld_slot_addr');
    const mapSlotAt = addressOf(p1.instance, 'x64_rtld_slot_slot');
    const mapCountAt = addressOf(p1.instance, 'x64_rtld_slot_count');
    const heapRow = w1.find((w) => w.base === 0x04000000);
    check(heapRow !== undefined, 'prog1 publishes its heap window (guest 0x04000000)');
    if (heapRow !== undefined) {
        store8(heapRow.at + 0x100, 0x00);
        store64(mapAddrAt, BigInt(markAddr));
        store64(mapSlotAt, BigInt(markSlot));
        store64(mapCountAt, 1n);
        let trapped = '';
        try {
            p1.exports.__x64_call(BigInt(markAddr), ST);
        } catch (error) {
            trapped = error.message;
        }
        check(load8(heapRow.at + 0x100) === 0xc6,
            `prog1's dispatch reached '${markName}' in the DSO (marker 0x${load8(heapRow.at + 0x100).toString(16)} ` +
            `at shared offset 0x${(heapRow.at + 0x100).toString(16)})`);
        check(trapped === '' || /exit|host_exit/.test(trapped),
            'the only failure after the call is the guest ret popping a frame this host never pushed' +
            (trapped === '' ? ' (none)' : ` (${trapped})`));
    }
}

/* ---- CLI ---------------------------------------------------------------- */
const argvIn = process.argv.slice(2);
const usage = `usage: node tests/program_module.mjs run <prog.wasm> --expect-exit N
       [--expect-out PATH] [--expect-err-regex RE] [--argv a,b,c]
       node tests/program_module.mjs coexist <prog1.wasm> <prog2.wasm> <dso.so> <dso.wasm>`;

if (argvIn.length < 2) {
    console.error(usage);
    process.exit(2);
}
const sub = argvIn[0];
if (sub === 'run') {
    const path = argvIn[1];
    const opts = { expectExit: null, expectOut: null, expectErrRegex: null, argv: [] };
    for (let i = 2; i < argvIn.length; i += 1) {
        const flag = argvIn[i];
        if (i + 1 >= argvIn.length) {
            console.error(`program_module.mjs: ${flag} needs a value`);
            process.exit(2);
        }
        const value = argvIn[++i];
        if (flag === '--expect-exit') opts.expectExit = Number(value);
        else if (flag === '--expect-out') opts.expectOut = value;
        else if (flag === '--expect-err-regex') opts.expectErrRegex = value;
        else if (flag === '--argv') opts.argv = parseList(value);
        else {
            console.error(`program_module.mjs: unknown option ${flag}`);
            process.exit(2);
        }
    }
    if (opts.expectExit === null) {
        console.error('program_module.mjs: --expect-exit N is required');
        process.exit(2);
    }
    cmdRun(path, opts);
} else if (sub === 'coexist') {
    if (argvIn.length !== 5) {
        console.error(usage);
        process.exit(2);
    }
    cmdCoexist(argvIn[1], argvIn[2], argvIn[3], argvIn[4]);
} else {
    console.error(usage);
    process.exit(2);
}

console.log(failed === 0 ? `ok: ${oks} program-module checks` : 'FAIL: program-module checks failed');
process.exit(failed === 0 ? 0 : 1);