#!/usr/bin/env node
/* SPDX-License-Identifier: MIT */
/* tests/direct_host_split.mjs — structural contract checks for the direct
 * backend's `--split-module K` artifacts, plus a synthetic small-module check
 * that a follower sees the leader's memory grow and shared global writes.
 *
 *   node tests/direct_host_split.mjs verify <leader.wasm> --part <follower.wasm>...
 *   node tests/direct_host_split.mjs synthetic-grow
 *
 * The runtime contract itself (instantiate leader first, share memory/table/
 * globals, fill the table, then call _start) lives in tests/direct_host.mjs.
 * This file pins the artifact side of the same contract:
 *
 *   - module 0 imports the host services and defines/exports memory, table,
 *     __w_g0..__w_{G-1}, optional __w_win_table and _start;
 *   - every follower imports the same host services, then the table, memory and
 *     globals in order, and carries no data segments;
 *   - every module has at most one active element segment, and the segments
 *     partition the shared table rows [0, table.min) contiguously in module
 *     order (a slice whose weighted split is empty has no segment at all).
 */
import { readFileSync } from 'node:fs';

const PAGE = 65536;

function fail(message) {
    console.log(`FAIL: ${message}`);
    process.exit(1);
}
let oks = 0;
function check(cond, message) {
    if (cond) {
        oks += 1;
        console.log(`ok: ${message}`);
    } else {
        fail(message);
    }
}

/* ---- raw wasm section reader (only the pieces the contract names) -------- */
function readUleb(bytes, cursor) {
    let value = 0;
    let shift = 0;
    for (;;) {
        const byte = bytes[cursor.at++];
        if (byte === undefined)
            fail('truncated LEB128');
        value |= (byte & 0x7f) << shift;
        if ((byte & 0x80) === 0)
            return value >>> 0;
        shift += 7;
        if (shift > 35)
            fail('overlong LEB128');
    }
}
function readSleb(bytes, cursor) {
    let value = 0;
    let shift = 0;
    let byte = 0;
    do {
        byte = bytes[cursor.at++];
        if (byte === undefined)
            fail('truncated signed LEB128');
        value |= (byte & 0x7f) << shift;
        shift += 7;
    } while (byte & 0x80);
    if (shift < 32 && (byte & 0x40))
        value |= -1 << shift;
    return value;
}
function readName(bytes, cursor) {
    const len = readUleb(bytes, cursor);
    const text = bytes.subarray(cursor.at, cursor.at + len).toString('utf8');
    cursor.at += len;
    return text;
}
function readLimits(bytes, cursor) {
    const flags = readUleb(bytes, cursor);
    const min = readUleb(bytes, cursor);
    const hasMax = (flags & 1) !== 0;
    const max = hasMax ? readUleb(bytes, cursor) : null;
    return { flags, min, max, hasMax };
}
function sectionList(bytes) {
    const list = [];
    const cursor = { at: 8 };
    while (cursor.at < bytes.length) {
        const id = bytes[cursor.at++];
        const size = readUleb(bytes, cursor);
        const start = cursor.at;
        const end = start + size;
        if (end > bytes.length)
            fail(`section ${id} runs past end of file`);
        list.push({ id, start, end });
        cursor.at = end;
    }
    return list;
}
function parseModule(path) {
    const bytes = readFileSync(path);
    const mod = new WebAssembly.Module(bytes);
    const sections = sectionList(bytes);
    const out = {
        path,
        bytes,
        mod,
        imports: WebAssembly.Module.imports(mod),
        exports: WebAssembly.Module.exports(mod),
        tables: [],
        memories: [],
        globals: [],
        elems: [],
        dataCount: 0,
    };
    for (const sec of sections) {
        const cursor = { at: sec.start };
        if (sec.id === 2) {
            const count = readUleb(bytes, cursor);
            out.importDetails = [];
            for (let i = 0; i < count; i++) {
                const module = readName(bytes, cursor);
                const name = readName(bytes, cursor);
                const kind = bytes[cursor.at++];
                const entry = { module, name, kind };
                if (kind === 0) {
                    entry.kindName = 'function';
                    entry.type = readUleb(bytes, cursor);
                } else if (kind === 1) {
                    entry.kindName = 'table';
                    entry.elemType = bytes[cursor.at++];
                    entry.limits = readLimits(bytes, cursor);
                } else if (kind === 2) {
                    entry.kindName = 'memory';
                    entry.limits = readLimits(bytes, cursor);
                } else if (kind === 3) {
                    entry.kindName = 'global';
                    entry.valType = bytes[cursor.at++];
                    entry.mutable = bytes[cursor.at++] === 1;
                } else {
                    fail(`${path}: unsupported import kind ${kind}`);
                }
                out.importDetails.push(entry);
            }
        } else if (sec.id === 4) {
            const count = readUleb(bytes, cursor);
            for (let i = 0; i < count; i++) {
                const elemType = bytes[cursor.at++];
                out.tables.push({ elemType, limits: readLimits(bytes, cursor) });
            }
        } else if (sec.id === 5) {
            const count = readUleb(bytes, cursor);
            for (let i = 0; i < count; i++)
                out.memories.push(readLimits(bytes, cursor));
        } else if (sec.id === 6) {
            const count = readUleb(bytes, cursor);
            for (let i = 0; i < count; i++) {
                const valType = bytes[cursor.at++];
                const mutable = bytes[cursor.at++] === 1;
                const op = bytes[cursor.at++];
                if (op === 0x41 || op === 0x42)
                    readSleb(bytes, cursor);
                else if (op !== 0x0b)
                    fail(`${path}: unsupported global init opcode ${op}`);
                if (op !== 0x0b && bytes[cursor.at++] !== 0x0b)
                    fail(`${path}: global init has no end`);
                out.globals.push({ valType, mutable });
            }
        } else if (sec.id === 9) {
            const count = readUleb(bytes, cursor);
            for (let i = 0; i < count; i++) {
                const flags = readUleb(bytes, cursor);
                if (flags !== 0)
                    fail(`${path}: element segment flags ${flags} (only active table 0 expected)`);
                if (bytes[cursor.at++] !== 0x41)
                    fail(`${path}: element segment offset is not i32.const`);
                const offset = readSleb(bytes, cursor);
                if (bytes[cursor.at++] !== 0x0b)
                    fail(`${path}: element segment offset has no end`);
                const n = readUleb(bytes, cursor);
                const funcs = [];
                for (let j = 0; j < n; j++)
                    funcs.push(readUleb(bytes, cursor));
                out.elems.push({ offset, count: n, funcs });
            }
        } else if (sec.id === 11) {
            const count = readUleb(bytes, cursor);
            out.dataCount = count;
            for (let i = 0; i < count; i++) {
                const flags = readUleb(bytes, cursor);
                if (flags !== 0)
                    fail(`${path}: data segment flags ${flags} (only active memory 0 expected)`);
                if (bytes[cursor.at++] !== 0x41)
                    fail(`${path}: data segment offset is not i32.const`);
                readSleb(bytes, cursor);
                if (bytes[cursor.at++] !== 0x0b)
                    fail(`${path}: data segment offset has no end`);
                const len = readUleb(bytes, cursor);
                cursor.at += len;
            }
        }
    }
    return out;
}

/* ---- structural contract ------------------------------------------------ */
const HOST_BASE = ['linux.syscall', 'env.__x64_bad_addr', 'env.__x64_trap'];
const HOST_SIG = [
    'env.__x64_host_signal_take',
    'env.__x64_host_signal_info',
    'env.__x64_host_signal_pending',
    'env.__x64_host_signal_blocked',
];
function isHostImport(imp) {
    return HOST_BASE.includes(`${imp.module}.${imp.name}`)
        || HOST_SIG.includes(`${imp.module}.${imp.name}`);
}

function verify(leaderPath, partPaths) {
    check(partPaths.length >= 1, `at least one follower --part is given (${partPaths.length})`);
    const leader = parseModule(leaderPath);
    const parts = partPaths.map(parseModule);
    check(true, `all ${1 + parts.length} slice modules pass new WebAssembly.Module`);

    /* Leader's imports: only the host services; no shared-object imports. */
    const leaderFuncImports = leader.importDetails.filter((imp) => imp.kind === 0);
    const leaderSharedImports = leader.importDetails.filter((imp) => imp.kind !== 0);
    check(leaderSharedImports.length === 0,
        'leader imports no memory/table/global (it defines and exports them)');
    const hostNames = leaderFuncImports.map((imp) => `${imp.module}.${imp.name}`);
    const wantHost = hostNames.length === HOST_BASE.length
        ? HOST_BASE
        : HOST_BASE.concat(HOST_SIG);
    check(hostNames.length === wantHost.length
            && hostNames.every((name, i) => name === wantHost[i]),
        `leader imports the host service row ${wantHost.length === 7 ? '(3 base + 4 signals)' : '(3 base)'}`);
    check(leader.exports.some((e) => e.name === '_start' && e.kind === 'function'),
        'leader exports _start');

    /* Leader's exports and definitions. */
    const leaderGlobals = leader.exports
        .filter((e) => e.kind === 'global' && /^__w_g[0-9]+$/.test(e.name))
        .map((e) => Number(e.name.slice('__w_g'.length)))
        .sort((a, b) => a - b);
    check(leaderGlobals.length >= 6
            && leaderGlobals.every((g, i) => g === i),
        `leader exports __w_g0..__w_g${leaderGlobals.length - 1} (${leaderGlobals.length} globals)`);
    check(leader.exports.some((e) => e.name === 'memory' && e.kind === 'memory')
            && leader.exports.some((e) => e.name === '__indirect_function_table'
                                     && e.kind === 'table'),
        'leader exports memory and __indirect_function_table');
    const winExport = leader.exports.some(
        (e) => e.name === '__w_win_table' && e.kind === 'global');
    check(winExport || leaderGlobals.length === 6,
        winExport ? 'soft-MMU leader exports __w_win_table' : '1:1 leader has no __w_win_table');
    const allowedLeader = new Set([
        'memory', '__indirect_function_table', '__w_win_table', '_start',
        ...leaderGlobals.map((g) => `__w_g${g}`),
    ]);
    check(leader.exports.every((e) => allowedLeader.has(e.name)),
        'leader exports only the documented names');
    check(leader.tables.length === 1 && leader.tables[0].elemType === 0x70
            && leader.tables[0].limits.min > 0,
        `leader defines a funcref table of ${leader.tables[0].limits.min} rows`);
    check(leader.memories.length === 1 && leader.memories[0].min > 0,
        `leader defines a memory of ${leader.memories[0].min} page(s)`);
    check(leader.globals.length === leaderGlobals.length
            && leader.globals.every((g) => g.valType === 0x7e),
        'leader defines all shared globals as i64');
    if (winExport)
        check(leader.globals[9] !== undefined && leader.globals[9].mutable === false,
            'soft-MMU WG_WIN_TABLE (__w_g9) is immutable');
    check(leader.dataCount > 0, `leader writes ${leader.dataCount} active data segment(s)`);

    const tableRows = leader.tables[0].limits.min;
    const memoryPages = leader.memories[0].min;
    let nextRow = 0;
    let sliceIdx = 0;
    const modules = [leader, ...parts];
    for (let m = 0; m < modules.length; m++) {
        const mod = modules[m];
        if (m > 0) {
            /* Follower imports: same host functions, then table, memory and
             * __w_g* in order. */
            const funcs = mod.importDetails.filter((imp) => imp.kind === 0);
            const funcNames = funcs.map((imp) => `${imp.module}.${imp.name}`);
            check(funcNames.length === hostNames.length
                    && funcNames.every((name, i) => name === hostNames[i]),
                `follower ${m} imports the same ${funcNames.length} host function(s)`);
            const shared = mod.importDetails.filter((imp) => imp.kind !== 0);
            check(shared.length === 2 + leaderGlobals.length,
                `follower ${m} imports table + memory + ${leaderGlobals.length} globals`);
            const tableImp = shared[0];
            check(tableImp.module === 'env' && tableImp.name === '__indirect_function_table'
                    && tableImp.kind === 1 && tableImp.elemType === 0x70
                    && tableImp.limits.min === tableRows && !tableImp.limits.hasMax,
                `follower ${m} imports env.__indirect_function_table (${tableRows} rows)`);
            const memImp = shared[1];
            check(memImp.module === 'env' && memImp.name === 'memory'
                    && memImp.kind === 2 && memImp.limits.min === memoryPages
                    && !memImp.limits.hasMax,
                `follower ${m} imports env.memory (${memoryPages} page(s))`);
            for (let g = 0; g < leaderGlobals.length; g++) {
                const imp = shared[2 + g];
                check(imp.module === 'env' && imp.name === `__w_g${g}`
                        && imp.kind === 3 && imp.valType === 0x7e
                        && imp.mutable === leader.globals[g].mutable,
                    `follower ${m} imports env.__w_g${g} i64${imp.mutable ? ' mutable' : ' immutable'}`);
            }
            const ex = mod.exports.map((e) => `${e.name}:${e.kind}`).sort();
            const wantEx = ['__indirect_function_table:table', 'memory:memory'].sort();
            check(ex.length === wantEx.length && ex.every((v, i) => v === wantEx[i]),
                `follower ${m} exports only the shared memory and table`);
            check(mod.dataCount === 0, `follower ${m} has no data segment`);
        }
        check(mod.elems.length <= 1,
            `slice ${m} has at most one active element segment (${mod.elems.length})`);
        if (mod.elems.length === 1) {
            const elem = mod.elems[0];
            check(elem.offset === nextRow,
                `slice ${m} fills table rows [${elem.offset}, ${elem.offset + elem.count})`);
            nextRow += elem.count;
        } else {
            check(true, `slice ${m} fills no table rows (empty slice)`);
        }
        if (mod.elems.length !== 0)
            sliceIdx += 1;
    }
    check(nextRow === tableRows,
        `element segments partition all ${tableRows} shared table rows without gaps or overlap`);
    check(sliceIdx >= 1, 'at least one slice carries table rows');
    console.log(`ok: direct split contract (${modules.length} modules, ${tableRows} table rows)`);
}

/* ---- synthetic memory.grow / shared global / table fill check ------------ */
function uleb(n) {
    const out = [];
    let v = n >>> 0;
    do {
        let b = v & 0x7f;
        v >>>= 7;
        if (v !== 0) b |= 0x80;
        out.push(b);
    } while (v !== 0);
    return out;
}
function sleb(n) {
    const out = [];
    let v = n | 0;
    for (;;) {
        const b = v & 0x7f;
        v >>= 7;
        const done = (v === 0 && (b & 0x40) === 0) || (v === -1 && (b & 0x40) !== 0);
        out.push(done ? b : b | 0x80);
        if (done) return out;
    }
}
function name(text) {
    const b = [...Buffer.from(text, 'utf8')];
    return [...uleb(b.length), ...b];
}
function section(id, payload) {
    return [id, ...uleb(payload.length), ...payload];
}
function wasm(sections) {
    return Uint8Array.from([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        ...sections.flat()]);
}
function syntheticGrow() {
    /* Leader: memory 1 page (no max), funcref table 1 row, mutable i64 g0,
     * exports memory/table/__w_g0. No functions and no data. */
    const leaderBytes = wasm([
        section(4, [0x01, 0x70, 0x00, 0x01]),             /* table funcref min 1 */
        section(5, [0x01, 0x00, 0x01]),                   /* memory min 1 page */
        section(6, [0x01, 0x7e, 0x01, 0x42, 0x00, 0x0b]), /* i64 mut global 0 */
        section(7, [0x03,
            ...name('memory'), 0x02, 0x00,
            ...name('__indirect_function_table'), 0x01, 0x00,
            ...name('__w_g0'), 0x03, 0x00]),
    ]);
    /* Follower: imports table, memory, mutable i64 global; exports memory,
     * table and run()->i32. run stores 42 at byte 65536 (the first byte of the
     * second page), increments the shared global, and loads that byte back. */
    const body = [
        0x00,                         /* local decl count 0 */
        0x41, ...sleb(65536),         /* i32.const 65536 */
        0x41, 0x2a,                   /* i32.const 42 */
        0x36, 0x02, 0x00,             /* i32.store align=4 offset=0 */
        0x23, 0x00,                   /* global.get 0 */
        0x42, 0x01,                   /* i64.const 1 */
        0x7c,                         /* i64.add */
        0x24, 0x00,                   /* global.set 0 */
        0x41, ...sleb(65536),         /* i32.const 65536 */
        0x28, 0x02, 0x00,             /* i32.load align=4 offset=0 */
        0x0b,                         /* end */
    ];
    const followerBytes = wasm([
        section(1, [0x01, 0x60, 0x00, 0x01, 0x7f]),       /* () -> i32 */
        section(2, [0x03,
            ...name('env'), ...name('__indirect_function_table'), 0x01, 0x70, 0x00, 0x01,
            ...name('env'), ...name('memory'), 0x02, 0x00, 0x01,
            ...name('env'), ...name('__w_g0'), 0x03, 0x7e, 0x01]),
        section(3, [0x01, 0x00]),                          /* one function, type 0 */
        section(7, [0x03,
            ...name('memory'), 0x02, 0x00,
            ...name('__indirect_function_table'), 0x01, 0x00,
            ...name('run'), 0x00, 0x00]),
        section(9, [0x01, 0x00, 0x41, 0x00, 0x0b, 0x01, 0x00]),
        section(10, [0x01, ...uleb(body.length), ...body]),
    ]);
    const leaderMod = new WebAssembly.Module(leaderBytes);
    const followerMod = new WebAssembly.Module(followerBytes);
    const leader = new WebAssembly.Instance(leaderMod);
    const memory = leader.exports.memory;
    const table = leader.exports.__indirect_function_table;
    const global = leader.exports.__w_g0;
    check(memory instanceof WebAssembly.Memory && table instanceof WebAssembly.Table
            && global instanceof WebAssembly.Global,
        'synthetic leader exports memory, table and i64 global');
    check(table.get(0) === null,
        'shared table row 0 is null before the follower is instantiated');
    const follower = new WebAssembly.Instance(followerMod, {
        env: { memory, __indirect_function_table: table, __w_g0: global },
    });
    check(typeof table.get(0) === 'function',
        'follower active element segment fills shared table row 0');
    check(follower.exports.memory === memory
            && follower.exports.__indirect_function_table === table,
        'follower exports the exact shared memory and table objects');
    check(memory.buffer.byteLength === PAGE,
        `shared memory starts at 1 page (${PAGE} B)`);
    const old = memory.grow(1);
    check(old === 1 && memory.buffer.byteLength === 2 * PAGE,
        'memory.grow(1) grows the shared memory to 2 pages');
    const result = follower.exports.run();
    check(result === 42, 'follower run() reads back 42 from the newly grown page');
    check(global.value === 1n,
        'follower global.set is visible through the leader-exported Global');
    const view = new DataView(memory.buffer);
    check(view.getInt32(65536, true) === 42,
        'host sees the follower store in the grown shared memory');
    console.log(`ok: direct split synthetic memory.grow/shared-global/table-fill checks`);
}

/* ---- CLI ---------------------------------------------------------------- */
const argv = process.argv.slice(2);
if (argv[0] === 'synthetic-grow') {
    syntheticGrow();
    console.log(`ok: ${oks} direct split host contract checks`);
    process.exit(0);
}
if (argv[0] === 'verify' && argv.length >= 4) {
    const leaderPath = argv[1];
    const parts = [];
    for (let i = 2; i < argv.length; i++) {
        if (argv[i] !== '--part' || i + 1 >= argv.length) {
            console.error(`direct_host_split.mjs: expected --part <path>, got ${argv[i]}`);
            process.exit(2);
        }
        parts.push(argv[++i]);
    }
    verify(leaderPath, parts);
    console.log(`ok: ${oks} direct split contract checks`);
    process.exit(0);
}
console.error('usage: node tests/direct_host_split.mjs verify <leader.wasm> '
    + '--part <follower.wasm>...\n'
    + '       node tests/direct_host_split.mjs synthetic-grow');
process.exit(2);
