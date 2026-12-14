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

/* --slice-table-dispatch host state. A table-dispatch artifact exports
 * @x64_slice_slot_base/_count/_addr (the stable guest-address -> global table
 * slot map) and @x64_slice_stub (the loader stub the host puts into every
 * not-yet-loaded slot). The first such module instantiated (the core in shape
 * A, the loader slice in shape B) initialises the table: every slot starts as
 * the stub, then each instantiated slice replaces the slots of the bodies it
 * exports with the real wasm functions. Steady state is a plain call_indirect;
 * a call into a not-yet-loaded slice hits the stub, whose __x64_slice_missing
 * import brings that slice up and forwards this one call. */
let sliceTable = null;
let sliceStubCalls = 0;

/* Install one table-dispatch module: initialise the slot map/stubs from the
 * first one, then fill the global slots with this module's exported bodies.
 * Returns false for an old (import-forwarding) artifact, which leaves every
 * line above untouched. */
function installSliceTable(instance) {
    if (instance.exports.x64_slice_slot_addr === undefined
        || instance.exports.x64_slice_stub === undefined) {
        return false;
    }
    const base = Number(dv().getBigUint64(
        addressOf(instance, 'x64_slice_slot_base'), true));
    const count = Number(dv().getBigUint64(
        addressOf(instance, 'x64_slice_slot_count'), true));
    const arr = addressOf(instance, 'x64_slice_slot_addr');
    if (sliceTable === null) {
        const stub = instance.exports.x64_slice_stub;
        if (typeof stub !== 'function') {
            throw new Error('split_proto: x64_slice_stub is not a function');
        }
        if (base + count > table.length) {
            throw new Error(`split_proto: slice table needs ${base + count} ` +
                `slot(s), host table has ${table.length}`);
        }
        sliceTable = { base, count, stub, slots: new Map(), filled: new Set() };
        for (let i = 0; i < count; i += 1) {
            sliceTable.slots.set(dv().getBigUint64(arr + 8 * i, true), base + i);
        }
        for (let i = 0; i < count; i += 1) {
            table.set(base + i, stub);
        }
    } else if (sliceTable.base !== base || sliceTable.count !== count) {
        throw new Error(`split_proto: slice slot map mismatch ` +
            `(${base}+${count} vs ${sliceTable.base}+${sliceTable.count})`);
    }
    for (const [name, val] of Object.entries(instance.exports)) {
        if (typeof val !== 'function') continue;
        const addr = addrOfName(name);
        if (addr === null) continue;
        const slot = sliceTable.slots.get(addr);
        if (slot === undefined) continue;
        table.set(slot, val);
        sliceTable.filled.add(addr);
    }
    return true;
}

/* The host half of @x64_slice_stub: a call_indirect landed on an unloaded
 * slot. Bring the slice that owns the target up (which replaces the slot with
 * the real function), then forward this call once; later calls go straight
 * through call_indirect. */
function sliceMissing(target, st) {
    const addr = typeof target === 'bigint' ? target : BigInt(target);
    sliceStubCalls += 1;
    if (sliceTable === null) {
        throw new Error('split_proto: __x64_slice_missing before table init');
    }
    const inst = instantiate(slicePathFor(addr));
    const slot = sliceTable.slots.get(addr);
    if (slot !== undefined && sliceTable.filled.has(addr)) {
        const fn = table.get(slot);
        if (typeof fn === 'function') {
            fn(st);
            return;
        }
    }
    for (const slice of [inst, ...slices.values()]) {
        for (const [name, val] of Object.entries(slice.exports)) {
            if (typeof val === 'function' && addrOfName(name) === addr) {
                val(st);
                return;
            }
        }
        if (enterBody(slice, addr, st)) return;
    }
    throw new Error(`split_proto: unloaded slot target 0x${addr.toString(16)} ` +
        'is not carried by any slice');
}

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

/* Enter the lifted body at `addr` of an instantiated slice. With --no-skeleton a
 * slice exports no dispatcher of its own and no body names, so the host uses the
 * same rows the dispatcher does: @x64_module_table_addrs/_slots are the slice's
 * (guest address -> shared-table slot) window, published by its elem segment.
 * Returns true when the call was made. A kind-1 row is a runtime trampoline,
 * which pops the guest frame itself -- the host cannot do that, so it refuses. */
function enterBody(instance, addr, st) {
    const countAt = addressOf(instance, 'x64_module_table_count');
    const addrs = addressOf(instance, 'x64_module_table_addrs');
    const slots = addressOf(instance, 'x64_module_table_slots');
    const kinds = addressOf(instance, 'x64_module_table_kinds');
    if (countAt === undefined || addrs === undefined || slots === undefined) {
        return false;
    }
    const n = Number(dv().getBigUint64(countAt, true));
    for (let i = 0; i < n; i += 1) {
        if (dv().getBigUint64(addrs + 8 * i, true) !== addr) continue;
        if (kinds !== undefined && dv().getUint8(kinds + i) !== 0) return false;
        const fn = table.get(dv().getUint32(slots + 4 * i, true));
        if (typeof fn !== 'function') return false;
        fn(st);
        return true;
    }
    return false;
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
        if (imp.name === '__x64_slice_missing') {
            env[imp.name] = sliceMissing;
            continue;
        }
        /* A core that needs a lifted body would be a different design (the
         * bodies live in the slices); record it instead of guessing. */
        unresolved.push(imp.name);
        /* A lifted body the skeleton still names (the core defines no body).
         * With --no-skeleton the core's @__x64_call is the one dispatcher for
         * the whole program, so every row of its table lands here: resolve the
         * address out of the name, instantiate the slice that carries it, and
         * call that slice's exported body. */
        env[imp.name] = (st) => {
            const addr = addrOfName(imp.name) ?? -1n;
            const guess = instantiate(slicePathFor(addr));
            dispatcherInto += 1;
            if (enterBody(guess, addr, st)) return undefined;
            for (const slice of [guess, ...slices.values()]) {
                if (enterBody(slice, addr, st)) return undefined;
            }
            /* The row is not in any slice's dispatch table (a slice's table only
             * covers the addresses ITS lift saw a reason to dispatch at), but the
             * body is exported by name: --export-file publishes exactly the names
             * of the functions in that slice's range. %st.rip was already set by
             * the core's dispatcher before it called this import. */
            for (const slice of [guess, ...slices.values()]) {
                if (typeof slice.exports[imp.name] === 'function') {
                    return slice.exports[imp.name](st);
                }
            }
            throw new Error(`core: no slice exports ${imp.name}`);
        };
    }
    core = new WebAssembly.Instance(mod, { env });
    installSliceTable(core);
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
        if (imp.name === '__x64_slice_missing') {
            env[imp.name] = sliceMissing;
            continue;
        }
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
            const target = instantiate(slicePathFor(addr));
            loadedByForwarder += 1;
            if (enterBody(target, addr, st)) return undefined;
            /* A slice that does export the body by name (no --no-skeleton: its
             * own @__x64_call and body names are in its export section). */
            if (typeof target.exports[imp.name] === 'function') {
                return target.exports[imp.name](st);
            }
            if (typeof target.exports.__x64_call === 'function') {
                return target.exports.__x64_call(addr, st);
            }
            throw new Error(`split_proto: slice ${target} carries no row for ` +
                `${imp.name}`);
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
    installSliceTable(instance);
    return instance;
}

/* The slices of one program beyond the first, each with the guest-address range
 * its --func-range covers: `--slice <path>,<lo>,<hi>`. The range is what lets a
 * forwarder (and the core's dispatcher) instantiate exactly the module that
 * carries a body instead of guessing or loading everything. */
const extras = [];
let secondPath = null;
let loadedByForwarder = 0;
let dispatcherInto = 0;
let runtimeForwarded = 0;
let sharedRows = 0;

/* Which module carries the body at this guest address: the slice whose range
 * contains it, the loader slice if it owns the address, and otherwise the first
 * slice that was named at all (a --second without a range, or the whole program
 * in one module). */
function slicePathFor(addr) {
    for (const e of extras) {
        if (addr >= e.lo && addr < e.hi) return e.path;
    }
    if (secondPath !== null) return secondPath;
    return extras.length > 0 ? extras[0].path : firstPath;
}

/* ---- CLI ---------------------------------------------------------------- */
const argv = process.argv.slice(2);
const usage = `usage: node tests/split_proto.mjs run <partA.wasm> [--second <partB.wasm>]
       [--slice <part.wasm>,<lo>,<hi>]... [--core <core.wasm>] [--eager]
       [--expect-loaded N] [--expect-order a.wasm,b.wasm,...]
       [--expect-out <path>] [--expect-exit N]`;
if (argv.length < 2 || argv[0] !== 'run') {
    console.error(usage);
    process.exit(2);
}
const firstPath = argv[1];
let expectOut = null;
let expectExit = null;
let expectLoaded = null;
let expectOrder = null;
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
    else if (flag === '--slice') {
        const p = value.split(',');
        if (p.length !== 3) {
            console.error(`split_proto.mjs: --slice wants <path>,<lo>,<hi>, got ${value}`);
            process.exit(2);
        }
        extras.push({ path: p[0], lo: BigInt(p[1]), hi: BigInt(p[2]) });
    }
    else if (flag === '--expect-loaded') expectLoaded = Number(value);
    else if (flag === '--expect-order') expectOrder = value.split(',');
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
if (eager) {
    if (secondPath !== null) instantiate(secondPath);
    for (const e of extras) instantiate(e.path);
}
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
console.log(`info: forwarded calls into another slice: ${loadedByForwarder}`);
if (sliceTable !== null) {
    console.log(`info: table-dispatch slots: ${sliceTable.base}..` +
        `${sliceTable.base + sliceTable.count - 1} (${sliceTable.count}), ` +
        `stub calls: ${sliceStubCalls}, filled bodies: ${sliceTable.filled.size}`);
}
console.log(`info: core-dispatcher calls into a slice body: ${dispatcherInto}`);
if (corePath !== null) {
    console.log(`info: calls into the shared core runtime: ${runtimeForwarded}`);
}
const named = 1 + (secondPath === null ? 0 : 1) + extras.length;
const wantLoaded = expectLoaded === null ? named : expectLoaded;
check(loadOrder.length === wantLoaded,
    `${wantLoaded} of ${named} module(s) instantiated (load order: ` +
    `${loadOrder.map((p) => p.split('/').pop()).join(' ')})`);
if (expectOrder !== null) {
    check(loadOrder.map((p) => p.split('/').pop()).join(',') === expectOrder.join(','),
        `the load order is exactly ${expectOrder.join(',')}`);
}
if (eager) {
    check(loadedBeforeRun === named,
        `the eager leg had all ${named} module(s) up before _start ran`);
    check(loadOrder.length - loadedBeforeRun === 0,
        'the eager leg loaded no module during the run (all slices were up already)');
} else if (named > 1) {
    check(loadedBeforeRun === 1,
        'the on-demand leg had only the loader slice up before _start ran');
    check(loadOrder.length - loadedBeforeRun >= 1,
        `the on-demand leg loaded ${loadOrder.length - 1} slice(s) while _start was running`);
}

console.log(failed === 0 ? `ok: ${oks} split-prototype checks` : 'FAIL: split-prototype checks failed');
process.exit(failed === 0 ? 0 : 1);
