/* SPDX-License-Identifier: MIT */
/* tests/m4_table_dispatch.mjs — the cross-instance dispatch proof for
 * docs/x64lang-runtime-loader.md item 2 (contract: docs/wasm.md §2.6).
 *
 * It is driven by tests/m4_table_dispatch.sh, which builds the three artifacts:
 *
 *   main.wasm    a real `x64lang --module --rtld` lift of tests/fixtures/m2/
 *                libadd.so, linked by scripts/build-wasm.sh --module with
 *                --import-memory --import-table --table-base=4096. Its
 *                @__x64_call keeps the local binary search (the fast path) and
 *                falls back to the loader-filled @x64_rtld_slot_* map plus a
 *                call_indirect on the imported table.
 *   probe.wasm   tests/fixtures/m4/modprobe.c: a second wasm32 module with the
 *                same imports that publishes its target at slot 8192.
 *   hello.wasm   a real `x64lang --rtld` whole-program lift of
 *                tests/fixtures/hello.c: the same link, no --module, so it also
 *                proves the mode is transparent for local dispatch.
 *
 * Everything the checks read is real artifact data, never a text pattern the
 * tool was asked to print:
 *
 *   1. main.wasm imports env.memory and env.__indirect_function_table and
 *      defines no table of its own, so the host's single Table is the one its
 *      elem segment filled;
 *   2. reading main.wasm's published @x64_dispatch_* rows out of the shared
 *      memory shows slots inside [table_base, table_base+count), and
 *      table.get(slot) is non-null for every one -- the module really is in
 *      the shared table;
 *   3. before the second module exists, dispatching a foreign guest address is
 *      the runtime's reason-4 trap: exit 132 and the exact
 *      "unknown control-flow target" message, at that address;
 *   4. instantiating probe.wasm fills its window (table.get non-null) but the
 *      map is still empty, so the dispatch must still trap: the map, not the
 *      table, is what binds an address;
 *   5. once the host writes the map row, the same call reaches the other
 *      module's function -- the marker 0xc6 appears in the shared memory and
 *      the call returns;
 *   6. a slot with the wrong wasm signature traps with a RuntimeError instead
 *      of returning a wrong value;
 *   7. clearing the map makes it trap again (`dlclose` = zero the row);
 *   8. the --rtld hello program still prints its line through the imported
 *      memory and table and exits 0.
 *
 * usage: node tests/m4_table_dispatch.mjs <main.wasm> <probe.wasm> <hello.wasm>
 *                                        <hello.expected.out>
 * Last line on success: "ok: N table-dispatch checks". Exit 1 on any mismatch.
 */
import { readFileSync } from 'node:fs';

const argv = process.argv.slice(2);
if (argv.length !== 4) {
    console.error('usage: node tests/m4_table_dispatch.mjs <main.wasm> <probe.wasm> <hello.wasm> <hello.expected.out>');
    process.exit(2);
}
const [mainPath, probePath, helloPath, helloExpectPath] = argv;

let oks = 0;
let failed = 0;
const ok = (what) => {
    oks++;
    console.log(`ok: ${what}`);
};
const bad = (what) => {
    failed = 1;
    console.log(`FAIL: ${what}`);
};
const check = (cond, what) => {
    if (cond)
        ok(what);
    else
        bad(what);
};

/* ------------------------------------------------------------------------ *
 * The host side of the contract: one Memory, one Table, one import object,
 * shared by identity. Every module of the process imports the same two.
 * ------------------------------------------------------------------------ */
const PAGE = 65536;
const IMAGE_BYTES = 64 * 1024 * 1024;
const TABLE_SLOTS = 16384;
const memory = new WebAssembly.Memory({ initial: IMAGE_BYTES / PAGE, maximum: IMAGE_BYTES / PAGE });
const table = new WebAssembly.Table({ initial: TABLE_SLOTS, maximum: TABLE_SLOTS, element: 'anyfunc' });

const bytes = () => new Uint8Array(memory.buffer);
const dv = () => new DataView(memory.buffer);
const load64 = (at) => dv().getBigUint64(at, true);
const load32 = (at) => dv().getUint32(at, true);
const load8 = (at) => bytes()[at];
const store64 = (at, v) => dv().setBigUint64(at, v, true);

/* The host services x64_runtime.c imports. --x64_host_exit is required to
 * unwind by throwing (the runtime says so), which is how the reason-4 trap
 * below is observed as a value rather than a hang. */
let sink = '';
let diag = '';
let exitCode = null;
const env = {
    memory,
    __indirect_function_table: table,
    __x64_host_fd_write(fd, ptr, len) {
        const chunk = Buffer.from(bytes().subarray(ptr, ptr + len));
        if (fd === 1)
            sink += chunk.toString('latin1');
        else if (fd === 2)
            diag += chunk.toString('latin1');
        return len;
    },
    __x64_host_fd_read: () => -1,
    __x64_host_fd_close: () => 0,
    __x64_host_clock_gettime: () => 0,
    __x64_host_getpid: () => 1,
    __x64_host_exit(code) {
        exitCode = code;
        throw new Error(`__x64_host_exit(${code})`);
    },
    __x64_host_argc: () => -1,
    __x64_host_envc: () => -1,
    __x64_host_arg: () => -1,
    __x64_host_env: () => -1,
};

function instantiate(path) {
    const mod = new WebAssembly.Module(readFileSync(path));
    return { module: mod, instance: new WebAssembly.Instance(mod, { env }) };
}

/* An exported *data* symbol is a wasm global whose value is the symbol's
 * linear-memory offset, so the loader reads the symbol's value by dereferencing
 * that offset. This is the whole loader-side address discovery. */
const addressOf = (instance, name) => {
    const g = instance.exports[name];
    return g === undefined ? undefined : g.value;
};

/* A scratch %st: @__x64_call writes the guest target into %st.rip before the
 * callee runs, so the state region must be writable memory that belongs to no
 * module. 3 MiB is above every window this test places. */
const ST = 0x300000;

/* Call one `(i64, i32)` dispatcher entry and turn the runtime's exit into a
 * value: { trap: true, code, message } or { trap: false }. */
function dispatch(call, target) {
    sink = '';
    diag = '';
    exitCode = null;
    try {
        call(target, ST);
        return { trap: false, code: null, message: '' };
    } catch (e) {
        if (e instanceof WebAssembly.RuntimeError)
            return { trap: 'wasm', code: null, message: e.message };
        if (exitCode !== null)
            return { trap: true, code: exitCode, message: diag };
        throw e;
    }
}

/* ------------------------------------------------------------------------ *
 * 1. main.wasm: a module of the shared image, not of its own.
 * ------------------------------------------------------------------------ */
const main = instantiate(mainPath);
const imports = WebAssembly.Module.imports(main.module);
const hasImport = (name) => imports.some((i) => i.module === 'env' && i.name === name);
check(hasImport('memory'), 'main.wasm imports env.memory (one shared image)');
check(hasImport('__indirect_function_table'),
    'main.wasm imports env.__indirect_function_table (one shared table)');

/* No `(table ...)` section of its own: every function reference it has is an
 * index into the host's table. A module that defines its own table would still
 * import this one, so the negative is checked through the type rather than the
 * name: the elem segment must have landed in the host's table, which the slots
 * read below prove directly. */
const tableBase = Number(load64(addressOf(main.instance, 'x64_module_table_base')));
const mainCount = Number(load64(addressOf(main.instance, 'x64_module_table_count')));
check(tableBase === 4096, `main.wasm records its table window base 4096 (got ${tableBase})`);
check(mainCount > 0, `main.wasm publishes ${mainCount} dispatch row(s)`);

const mainAddrAt = addressOf(main.instance, 'x64_dispatch_addr');
const mainSlotAt = addressOf(main.instance, 'x64_dispatch_fn');
const mainKindAt = addressOf(main.instance, 'x64_dispatch_kind');
let windowOk = mainCount > 0;
let sortOk = true;
let prev = -1n;
for (let i = 0; i < mainCount; i++) {
    const addr = load64(mainAddrAt + 8 * i);
    const slot = load32(mainSlotAt + 4 * i);
    const kind = load8(mainKindAt + i);
    if (slot < tableBase || slot >= tableBase + mainCount) {
        console.log(`  row ${i}: slot ${slot} outside [${tableBase}, ${tableBase + mainCount})`);
        windowOk = 0;
    }
    if (addr <= prev)
        sortOk = 0;
    prev = addr;
}
check(windowOk, 'every published slot lies inside the recorded table window');
check(sortOk, 'the published rows are strictly ascending by guest address (binary-search precondition)');

let allNonNull = mainCount > 0;
for (let i = 0; i < mainCount; i++)
    if (table.get(load32(mainSlotAt + 4 * i)) === null)
        allNonNull = 0;
check(allNonNull, 'table.get(slot) is non-null for every slot main.wasm published');
check(table.get(tableBase + mainCount) === null,
    'the slot just past the window is still empty (the window is exactly sized)');

/* ------------------------------------------------------------------------ *
 * 2. A foreign guest address, before the other module exists.
 * ------------------------------------------------------------------------ */
const call = main.instance.exports.__x64_call;
const FOREIGN = 0xdeadbeefn;
const before = dispatch(call, FOREIGN);
check(before.trap === true, 'dispatching a foreign address before any module is loaded traps');
check(before.code === 132, `the trap exits 132 like every x64lang trap (got ${before.code})`);
check(/reason 4 \(unknown control-flow target\)/.test(before.message),
    'the trap is the runtime\'s reason 4 (unknown control-flow target)');
check(before.message.includes('deadbeef'),
    'the trap names the cross-instance guest address, not a local one');

/* The map, not the table, is the gate. */
check(Number(load64(addressOf(main.instance, 'x64_rtld_slot_count'))) === 0,
    'the runtime map starts empty (count 0)');

/* ------------------------------------------------------------------------ *
 * 3. Load the second module: its elem segment fills its own window.
 * ------------------------------------------------------------------------ */
const probe = instantiate(probePath);
const probeSlot = load32(addressOf(probe.instance, 'x64_probe_slots'));
const probeBadSlot = load32(addressOf(probe.instance, 'x64_probe_bad_slots'));
check(probeSlot >= 8192 && probeSlot < 8192 + 16,
    `the loaded module publishes its target inside its own window (slot ${probeSlot})`);
check(table.get(probeSlot) !== null, 'table.get(the loaded module\'s slot) is non-null');
check(dispatch(call, FOREIGN).trap === true,
    'the target is in the table but still traps while the map has no row for it');

/* ------------------------------------------------------------------------ *
 * 4. Fill the map (what the loader does at dlopen) and dispatch again.
 * ------------------------------------------------------------------------ */
const mapAddrAt = addressOf(main.instance, 'x64_rtld_slot_addr');
const mapSlotAt = addressOf(main.instance, 'x64_rtld_slot_slot');
const mapCountAt = addressOf(main.instance, 'x64_rtld_slot_count');
const MARK = 0x2ff000;
check(load8(MARK) === 0, 'the marker the loaded module writes is untouched before the call');
store64(mapAddrAt, FOREIGN);
store64(mapSlotAt, BigInt(probeSlot));
store64(mapCountAt, 1n);
const after = dispatch(call, FOREIGN);
check(after.trap === false, 'after the loader fills the map the same dispatch returns instead of trapping');
check(load8(MARK) === 0xc6,
    `the call reached the other module's function (marker 0x${load8(MARK).toString(16)})`);
check(after.message === '', 'no diagnostic was written on the successful cross-module call');

/* A second row, out of order in the map, to prove the binary search uses the
 * count and the sort order rather than the first row. */
store64(mapAddrAt + 8, FOREIGN + 0x1000n);
store64(mapSlotAt + 8, BigInt(probeSlot));
store64(mapCountAt, 2n);
check(dispatch(call, FOREIGN).trap === false, 'the first row still resolves with two rows in the map');
check(dispatch(call, FOREIGN + 0x1000n).trap === false, 'the second row resolves too (the search uses the count)');

/* ------------------------------------------------------------------------ *
 * 5. Signature safety: the shared signature is uniform, a mismatch traps.
 * ------------------------------------------------------------------------ */
store64(mapSlotAt, BigInt(probeBadSlot));
store64(mapCountAt, 1n);
const badsig = dispatch(call, FOREIGN);
check(badsig.trap === 'wasm' && /signature mismatch/.test(badsig.message),
    `a slot with a different wasm signature traps instead of returning a value (${badsig.message})`);

/* ------------------------------------------------------------------------ *
 * 6. dlclose: zeroing the row makes the address unresolvable again.
 * ------------------------------------------------------------------------ */
store64(mapCountAt, 0n);
const closed = dispatch(call, FOREIGN);
check(closed.trap === true && closed.code === 132,
    'after the row is cleared the address is a reason-4 trap again');

/* A local address still takes the fast path: no map row is needed for it. */
let localOk = 1;
for (let i = 0; i < mainCount; i++) {
    const addr = load64(mainAddrAt + 8 * i);
    const r = dispatch(call, addr);
    /* The lifted body runs and its guest `ret` pops a frame this host never
     * pushed, so it may trap further down; what must not happen is the
     * dispatcher's own reason-4 trap at this address before it runs. */
    if (r.trap === true && r.message.includes(`guest trap at 0x${addr.toString(16).padStart(16, '0')} reason 4`))
        localOk = 0;
}
check(localOk === 1, 'a local address never falls through to the cross-module map');

/* ------------------------------------------------------------------------ *
 * 7. --rtld on a whole program: the mode is transparent.
 * ------------------------------------------------------------------------ */
const hello = instantiate(helloPath);
const helloExpected = readFileSync(helloExpectPath, 'latin1');
sink = '';
diag = '';
exitCode = null;
let helloValue = null;
try {
    helloValue = hello.instance.exports._start();
} catch (e) {
    if (exitCode === null)
        throw e;
}
check(sink === helloExpected,
    `the --rtld hello program printed its expected bytes through the imported memory (${JSON.stringify(sink.trimEnd())})`);
check(exitCode === 0 || helloValue === 0n || helloValue === 0,
    `the --rtld hello program exited 0 (got ${exitCode !== null ? exitCode : helloValue})`);

console.log(failed === 0 ? `ok: ${oks} table-dispatch checks` : `FAIL: table-dispatch checks failed`);
process.exit(failed === 0 ? 0 : 1);