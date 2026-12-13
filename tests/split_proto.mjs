#!/usr/bin/env node
/* SPDX-License-Identifier: MIT */
/* tests/split_proto.mjs — the host half of `x64lang --program-module --func-range`.
 *
 * A program lifted twice with two complementary --func-range slices is two wasm
 * modules of ONE program: same ELF, same guest addresses, same imported Memory
 * and Table, and each module carries only the bodies of its own slice. The slice
 * a module does not carry is *declared* there instead of defined, so a call that
 * leaves the slice is a wasm import of that module. This host is what connects
 * the cut:
 *
 *   - it instantiates the first slice only;
 *   - every such import is a lazy loader: the first time the guest calls it, the
 *     host instantiates the second slice and forwards the call to that module's
 *     own @__x64_call(addr, %st) dispatcher, which is the exact path a local
 *     direct call takes (the caller already stored the target in %st.rip, the
 *     callee's guest `ret` pops the frame the caller pushed);
 *   - later calls go straight to the already-instantiated slice.
 *
 * --core <core.wasm> names the module that carries the wasm runtime once
 * (scripts/build-wasm.sh --runtime-core): slices are built with --no-runtime,
 * so every runtime symbol they name is an import the host binds to the core's
 * export. Without --core each slice links its own copy of the runtime.
 *
 * usage:
 *   node tests/split_proto.mjs run <partA.wasm> [--second <partB.wasm>]
 *        [--core <core.wasm>] [--eager] [--expect-out <path>] [--expect-exit N]
 *
 * --eager instantiates the second slice up front (the "both slices loaded"
 * leg); without it the second slice is loaded on first use (the "on demand"
 * leg). Either way the stdout bytes and the exit code must equal the monolithic
 * program's.
 */
import { readFileSync } from 'node:fs';

const PAGE = 65536;
const IMAGE_BYTES = Number(process.env.PM_IMAGE_BYTES || 64 * 1024 * 1024);
const TABLE_SLOTS = Number(process.env.PM_TABLE_SLOTS || 16384);

const memory = new WebAssembly.Memory({
    initial: IMAGE_BYTES / PAGE,
    maximum: IMAGE_BYTES / PAGE,
});
const table = new WebAssembly.Table({
    initial: TABLE_SLOTS, maximum: TABLE_SLOTS, element: 'anyfunc',
});

const bytes = () => new Uint8Array(memory.buffer);
const dv = () => new DataView(memory.buffer);

let sink = '';
let diag = '';
let exitCode = null;

function fdWrite(fd, ptr, len) {
    const chunk = Buffer.from(bytes().subarray(ptr, ptr + len));
    if (fd === 1) sink += chunk.toString('latin1');
    else if (fd === 2) diag += chunk.toString('latin1');
    return len;
}

/* The ten env.__x64_host_* services of the default wasm32 runtime, exactly as
 * tests/program_module.mjs provides them. */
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
    __x64_host_argc: () => -1,
    __x64_host_envc: () => 0,
    __x64_host_arg: () => -1,
    __x64_host_env: () => -1,
    /* Only the core module (which carries wasm/x64_rtld.c) imports these two:
     * nothing in this prototype loads a DSO, so they are honest "no module". */
    __x64_host_load_module: () => -1,
    __x64_host_unload_module: () => -1,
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

/* The guest address a lifted function's wasm name carries: x64.machine's
 * func_ir_name spells it `x64_<16 hex digits>_<symbol>` (plus `m<n>_` in front
 * of the address for a multi-module program). */
const addrOfName = (name) => {
    const m = /^x64_(?:m\d+_)?([0-9a-f]{16})_/.exec(name);
    return m === null ? null : BigInt(`0x${m[1]}`);
};

/* One slice: its own instantiation, sharing this host's Memory and Table. */
const slices = new Map();            /* path -> instance */
const loadOrder = [];                /* paths, in instantiation order */

/* An exported *data* symbol is a wasm global whose value is the symbol's
 * linear-memory offset, so a table is read by dereferencing that offset. */
const addressOf = (instance, name) => {
    const g = instance.exports[name];
    return g === undefined || g === null ? undefined : g.value;
};

/* The slice's published window table: guest base, size and the wasm offset it
 * maps to (tests/program_module.mjs reads the same rows). */
function windowsOf(instance) {
    const baseAt = addressOf(instance, 'x64_win_base');
    const sizeAt = addressOf(instance, 'x64_win_size');
    const ptrAt = addressOf(instance, 'x64_win_ptr');
    const count = Number(dv().getBigUint64(addressOf(instance, 'x64_win_count'), true));
    const rows = [];
    for (let i = 0; i < count; i += 1) {
        rows.push({
            base: Number(dv().getBigUint64(baseAt + 8 * i, true)),
            size: Number(dv().getBigUint64(sizeAt + 8 * i, true)),
            at: dv().getUint32(ptrAt + 4 * i, true),
        });
    }
    return rows;
}

/* The two slices of one program describe the SAME guest address space -- one
 * ELF, one set of process windows -- but each module links its own bookkeeping
 * at its own --global-base, so the window rows of the second slice point at the
 * second slice's (never loaded) copies. Point them at the first slice's bytes
 * instead: this is the loader step tests/program_module.mjs' `coexist` leg
 * performs for a --module DSO, and it is why the two modules can keep disjoint
 * data windows without colliding.
 *
 * Without it the second slice reads zeros: its image window was never filled,
 * because only the slice carrying @_start runs @x64_load_image. */
function shareWindows(from, to) {
    const src = new Map(windowsOf(from).map((w) => [w.base, w]));
    const dst = windowsOf(to);
    const ptrAt = addressOf(to, 'x64_win_ptr');
    let patched = 0;
    for (let i = 0; i < dst.length; i += 1) {
        const row = src.get(dst[i].base);
        if (row === undefined || row.size !== dst[i].size) continue;
        dv().setUint32(ptrAt + 4 * i, row.at, true);
        patched += 1;
    }
    return { patched, rows: dst.length };
}

/* The core module carries the wasm runtime once for every slice. It is
 * instantiated before any slice, and every import a slice names that the core
 * exports is bound straight to the core's export: no JS in the call path. The
 * runtime reaches guest memory through its own copy of @x64_addr, which reads
 * the *core's* window table, so that table has to be pointed at the loader
 * slice's bytes before the first runtime call. That is one 5-row patch, done
 * once, on the first call that crosses into the core. */
let corePath = null;
let core = null;
let corePatched = 0;
function patchCoreWindows() {
    if (core === null || corePatched !== 0) return;
    const first = slices.get(firstPath);
    if (first === undefined) return;
    corePatched = shareWindows(first, core).patched;
    console.log(`info: core: ${corePatched} window row(s) now point at the loader slice's bytes`);
}

function instantiateCore() {
    if (core !== null) return core;
    const mod = new WebAssembly.Module(readFileSync(corePath));
    const env = { memory, __indirect_function_table: table, ...envServices };
    const unresolved = [];
    for (const imp of WebAssembly.Module.imports(mod)) {
        if (imp.module !== 'env') continue;
        if (imp.name === 'memory' || imp.name === '__indirect_function_table') continue;
        if (Object.prototype.hasOwnProperty.call(envServices, imp.name)) continue;
        /* A core that needs a lifted body would be a different design (the
         * bodies live in the slices); record it instead of guessing. */
        unresolved.push(imp.name);
        /* A lifted body the skeleton still names (the core defines no body).
         * Nothing in this prototype reaches it, but binding it by name to
         * whichever slice exports it keeps a stray call honest. */
        env[imp.name] = (...args) => {
            for (const slice of slices.values()) {
                if (Object.prototype.hasOwnProperty.call(slice.exports, imp.name)) {
                    return slice.exports[imp.name](...args);
                }
            }
            throw new Error(`core: no slice exports ${imp.name}`);
        };
    }
    core = new WebAssembly.Instance(mod, { env });
    console.log(`info: core instantiated (${unresolved.length} lifted-body import(s) unresolved: ` +
        `${unresolved.join(' ') || 'none'})`);
    return core;
}

function instantiate(path) {
    if (slices.has(path)) return slices.get(path);
    if (corePath !== null) instantiateCore();
    const mod = new WebAssembly.Module(readFileSync(path));
    const imports = WebAssembly.Module.imports(mod);
    const env = { memory, __indirect_function_table: table, ...envServices };
    /* Every import that is not one of the runtime services above is a function
     * of the other slice: a lazy forwarder. The address comes out of the name,
     * so the forwarder needs no table of its own. */
    for (const imp of imports) {
        if (imp.module !== 'env') continue;
        if (imp.name === 'memory' || imp.name === '__indirect_function_table') continue;
        if (Object.prototype.hasOwnProperty.call(envServices, imp.name)) continue;
        if (core !== null && Object.prototype.hasOwnProperty.call(core.exports, imp.name)) {
            /* A runtime symbol: call the one shared instance. */
            const runtime = core.exports[imp.name];
            env[imp.name] = (...args) => {
                patchCoreWindows();
                runtimeForwarded += 1;
                return runtime(...args);
            };
            continue;
        }
        const addr = addrOfName(imp.name);
        if (addr === null) {
            throw new Error(`split_proto: ${path} imports ${imp.name}, which is ` +
                'neither a host service nor a core export');
        }
        env[imp.name] = (st) => {
            const target = instantiate(secondPath);
            loadedByForwarder += 1;
            const dbg = process.env.SPLIT_DEBUG === '1';
            if (dbg) {
                const g = (i) => dv().getBigUint64(st + i * 8, true);
                console.log(`  [fwd] st=0x${st.toString(16)} rax=${g(0)} rcx=${g(1)} rdx=${g(2)} rsp=${g(4)} rsi=${g(6)} rdi=${g(7)} r8=${g(8)} rip=${dv().getBigUint64(st + 128, true)} expected=${g(11)}`);
            }
            const r = target.exports.__x64_call(addr, st);
            if (dbg) console.log(`  [fwd] rax_after=${dv().getBigUint64(st, true)}`);
            return r;
        };
    }
    const instance = new WebAssembly.Instance(mod, { env });
    slices.set(path, instance);
    loadOrder.push(path);
    /* The first slice owns the process windows; a slice instantiated later is
     * pointed at them the moment it appears. */
    const first = slices.get(firstPath);
    if (first !== undefined && instance !== first) {
        const share = shareWindows(first, instance);
        console.log(`info: ${path.split('/').pop()}: ${share.patched} of ` +
            `${share.rows} window rows now point at the first slice's bytes`);
        sharedRows = share.patched;
    }
    return instance;
}

let secondPath = null;
let loadedByForwarder = 0;
let runtimeForwarded = 0;
let sharedRows = 0;

/* ---- CLI ---------------------------------------------------------------- */
const argv = process.argv.slice(2);
const usage = `usage: node tests/split_proto.mjs run <partA.wasm> [--second <partB.wasm>]
       [--core <core.wasm>] [--eager] [--expect-out <path>] [--expect-exit N]`;
if (argv.length < 2 || argv[0] !== 'run') {
    console.error(usage);
    process.exit(2);
}
const firstPath = argv[1];
let expectOut = null;
let expectExit = null;
let eager = false;
for (let i = 2; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === '--eager') { eager = true; continue; }
    if (i + 1 >= argv.length) {
        console.error(`split_proto.mjs: ${flag} needs a value`);
        process.exit(2);
    }
    const value = argv[++i];
    if (flag === '--second') secondPath = value;
    else if (flag === '--core') corePath = value;
    else if (flag === '--expect-out') expectOut = value;
    else if (flag === '--expect-exit') expectExit = Number(value);
    else {
        console.error(`split_proto.mjs: unknown option ${flag}`);
        process.exit(2);
    }
}
if (expectExit === null) {
    console.error('split_proto.mjs: --expect-exit N is required');
    process.exit(2);
}

/* ---- the two legs ------------------------------------------------------- */
const firstBytes = readFileSync(firstPath);
const firstMod = new WebAssembly.Module(firstBytes);
const extraImports = WebAssembly.Module.imports(firstMod)
    .filter((i) => i.module === 'env' && i.name !== 'memory'
        && i.name !== '__indirect_function_table'
        && !Object.prototype.hasOwnProperty.call(envServices, i.name))
    .map((i) => i.name);
check(extraImports.length > 0,
    `the first slice imports ${extraImports.length} function(s) it does not carry ` +
    `(the core's runtime, or the second slice's bodies) ` +
    `(${extraImports.slice(0, 3).join(' ')}${extraImports.length > 3 ? ' ..' : ''})`);

/* The first slice owns the process windows, so it is always the first one
 * instantiated; --eager then loads the second slice up front instead of on the
 * first call that leaves the first slice. */
const a = instantiate(firstPath);
if (eager && secondPath !== null) instantiate(secondPath);
const loadedBeforeRun = loadOrder.length;

const exitNow = (() => {
    try {
        a.exports._start();
        return null;
    } catch (error) {
        if (exitCode === null) throw error;
        return exitCode;
    }
})();

check(exitNow === expectExit, `exit code ${exitNow} matches --expect-exit ${expectExit}`);
const got = Buffer.from(sink, 'latin1');
const want = expectOut === null ? null : readFileSync(expectOut);
if (want !== null) {
    const same = want.length === got.length && want.equals(got);
    check(same, `stdout is byte-identical to ${expectOut} (${got.length} bytes)` +
        (same ? '' : `: got ${JSON.stringify(got.toString('latin1'))}`));
}
console.log(`info: modules instantiated before _start: ${loadedBeforeRun}, ` +
    `after: ${loadOrder.length} (${loadOrder.length - loadedBeforeRun} loaded on demand)`);
console.log(`info: load order: ${loadOrder.map((p) => p.split('/').pop()).join(' -> ')}`);
console.log(`info: forwarded calls into the second slice: ${loadedByForwarder}`);
if (corePath !== null) {
    console.log(`info: calls into the shared core runtime: ${runtimeForwarded}`);
}
check(loadOrder.length === (secondPath === null ? 1 : 2),
    `exactly ${secondPath === null ? 1 : 2} module(s) instantiated`);
if (eager) {
    check(loadOrder.length - loadedBeforeRun === 0,
        'the eager leg loaded no module during the run (both slices were up already)');
} else if (secondPath !== null) {
    check(loadOrder.length - loadedBeforeRun === 1,
        'the on-demand leg loaded exactly the second slice, and only while _start was running');
}

console.log(failed === 0 ? `ok: ${oks} split-prototype checks` : 'FAIL: split-prototype checks failed');
process.exit(failed === 0 ? 0 : 1);
