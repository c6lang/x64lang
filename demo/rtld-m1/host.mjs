#!/usr/bin/env node
/*
 * demo/rtld-m1/host.mjs -- the Node host of the runtime loader E2E demo.
 *
 * It provides the two things an embedder provides and nothing else: ONE
 * WebAssembly.Memory and ONE WebAssembly.Table (docs/wasm.md §2.6), and the
 * module bytes for a path.  Everything the guest does is real lifted code:
 * main.wasm's constructor calls dlopen()/dlsym()/write(), which are
 * @__x64_dlopen, @__x64_dlsym and the syscall runtime of the lifted module,
 * and the call into libfoo goes through @__x64_call -> item 2's addr->slot map
 * -> call_indirect into libfoo's wasm instance.
 *
 * The loader below implements the host half of docs/x64lang-runtime-loader.md
 * (items 5/6) in the order the contract fixes:
 *   path -> already loaded? -> bytes -> compile -> instantiate with the same
 *   memory/table by identity -> read x64_rtld_desc() -> register_module ->
 *   register_export per row (a null table slot is refused) -> _initialize ->
 *   x64_init_module(0) -> finish_module.
 *
 * Three steps are demo-local because the tree does not emit them yet (see
 * INTEGRATION.md):
 *   - the 32-byte export rows come from demo/rtld-m1/desc.c, a hand-written
 *     descriptor linked into the real lifted module (items 4/8 emit it);
 *   - the process windows: a --module lift declares @x64_mem/@x64_stack/... as
 *     external, so every row of its window table starts with a null pointer.
 *     The host owns the Memory, so it places each window in it and writes the
 *     pointer into the exported @x64_win_ptr table (and copies the ELF's
 *     PT_LOAD bytes into the image window);
 *   - the descriptor's name strings: every --module image claims guest base
 *     0x10000000 (module slot 0), so one module's data cannot be addressed
 *     through another module's window table.  The host reads the strings as
 *     linear-memory offsets and re-materialises them in a loader-owned guest
 *     window added with item 1's @x64_win_add, which is exactly the "window of
 *     a module the lift never saw" that item exists for.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const BUILD = path.join(HERE, 'build');
const PAGES = 2048;                       /* 128 MiB, declared by both modules */
const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES });
const table = new WebAssembly.Table({ initial: 8192, maximum: 8192, element: 'anyfunc' });

let pass = 0;
const failures = [];
const check = (ok, label, detail = '') => {
    if (ok) { pass += 1; console.log(`PASS ${label}${detail ? `  (${detail})` : ''}`); }
    else { failures.push(label); console.log(`FAIL ${label}${detail ? `  (${detail})` : ''}`); }
};
const note = (text) => console.log(`     ${text}`);

const dv = () => new DataView(memory.buffer);
const u64at = (addr) => dv().getBigUint64(addr, true);
const rawStr = (addr) => {
    const bytes = new Uint8Array(memory.buffer);
    let end = addr;
    while (end < bytes.length && bytes[end] !== 0) end += 1;
    return new TextDecoder().decode(bytes.subarray(addr, end));
};

/* ---- process windows ----------------------------------------------------- */
/* Bump allocator for the guest windows.  The linker's own data (the runtime's
 * tables) sits below 1 MiB in both modules, so this starts well clear of it. */
let windowCursor = 0x800000;
const WINDOW_ALIGN = 16;
const windows = new WeakMap();            /* instance -> [{base,size,at}] */
/* The *process* windows (stack, heap, mmap, rt) are one process's memory: every
 * module that declares the same guest base must get the same bytes, or a frame
 * one module pushed would be invisible to the module that pops it.  Keyed by
 * guest base; a module's own image window is never shared (each has its own). */
const processWindows = new Map();

function allocWindow(size) {
    const at = (windowCursor + WINDOW_ALIGN - 1) & ~(WINDOW_ALIGN - 1);
    windowCursor = at + size;
    if (windowCursor > memory.buffer.byteLength)
        throw new Error(`the windows do not fit in the ${memory.buffer.byteLength}-byte image`);
    return at;
}

/* Copy an ELF's PT_LOAD segments to `dst`: the lift's image window covers
 * [image_base, image_base + image_size) and the ELF's vaddrs start at 0, so a
 * segment's p_vaddr lands at dst + p_vaddr. */
function loadElfImage(elfPath, dst) {
    const buf = fs.readFileSync(elfPath);
    const phoff = Number(buf.readBigUInt64LE(0x20));
    const phentsize = buf.readUInt16LE(0x36);
    const phnum = buf.readUInt16LE(0x38);
    let copied = 0;
    for (let i = 0; i < phnum; i += 1) {
        const at = phoff + i * phentsize;
        if (buf.readUInt32LE(at) !== 1 /* PT_LOAD */) continue;
        const off = Number(buf.readBigUInt64LE(at + 0x08));
        const vaddr = Number(buf.readBigUInt64LE(at + 0x10));
        const filesz = Number(buf.readBigUInt64LE(at + 0x20));
        if (filesz === 0) continue;
        new Uint8Array(memory.buffer, dst + vaddr, filesz)
            .set(buf.subarray(off, off + filesz));
        copied += filesz;
    }
    return copied;
}

/* Install every window the module's lifted @x64_win_* table names: allocate the
 * bytes in the one Memory, write the pointer into the (mutable, item 1) row,
 * and for the image row place the module's own PT_LOAD bytes. */
function installWindows(instance, elfPath, label) {
    const e = instance.exports;
    const basePtr = e.x64_win_base.value;
    const sizePtr = e.x64_win_size.value;
    const ptrPtr = e.x64_win_ptr.value;
    const count = Number(u64at(e.x64_win_count.value));
    const imageBase = Number(u64at(e.x64_module_base.value));
    const imageSize = Number(u64at(e.x64_module_size.value));
    const rows = [];
    for (let i = 0; i < count; i += 1) {
        const base = Number(u64at(basePtr + i * 8));
        const size = Number(u64at(sizePtr + i * 8));
        let at;
        if (base === imageBase) {
            at = allocWindow(size);
            loadElfImage(elfPath, at);
        } else if (processWindows.has(base)) {
            at = processWindows.get(base);
        } else {
            at = allocWindow(size);
            processWindows.set(base, at);
        }
        dv().setUint32(ptrPtr + i * 4, at, true);
        rows.push({ base, size, at });
    }
    windows.set(instance, rows);
    check(rows.length >= 5 && rows.every((r) => r.at !== 0),
        `${label}: the host installed all ${count} process windows`,
        rows.map((r) => `0x${r.base.toString(16)}`).join(' '));
    check(imageSize > 0 && rows.some((r) => r.base === imageBase),
        `${label}: the image window is ${imageSize} bytes of the module's own image`);
    return rows;
}

/* Guest address -> linear offset, through the window table this host filled in.
 * The reverse of the guest's own @x64_addr. */
function rawOf(instance, guestAddr) {
    for (const row of windows.get(instance) ?? []) {
        if (guestAddr >= row.base && guestAddr < row.base + row.size)
            return row.at + (guestAddr - row.base);
    }
    return null;
}

const guestStr = (instance, guestAddr) => {
    const raw = rawOf(instance, guestAddr);
    return raw === null ? '<unmapped guest address>' : rawStr(raw);
};

/* ---- loader-owned guest window for the descriptor strings ---------------- */
const STR_BASE = 0x30000000;               /* free: no module, no other window */
const STR_SIZE = 0x10000;
let strWindow = null;
let strCursor = 0;

/* Materialise one descriptor string at a guest address the *caller* can read
 * through its own window table (item 1's @x64_win_add). */
function relocateString(caller, rawPtr, what) {
    const s = rawStr(rawPtr);
    if (strWindow === null) {
        const at = allocWindow(STR_SIZE);
        const row = Number(caller.exports.x64_win_add(
            BigInt(STR_BASE), BigInt(at), BigInt(STR_SIZE)));
        check(row >= 0, 'the loader added its own guest window with @x64_win_add', `row ${row}`);
        strWindow = { base: STR_BASE, size: STR_SIZE, at };
        windows.get(caller).push(strWindow);
    }
    const guestAddr = STR_BASE + strCursor;
    const bytes = new TextEncoder().encode(`${s}\0`);
    new Uint8Array(memory.buffer, strWindow.at + strCursor, bytes.length).set(bytes);
    strCursor += bytes.length;
    note(`[rtld]   ${what} "${s}" -> guest 0x${guestAddr.toString(16)}`);
    return guestAddr;
}

/* ---- guest imports ------------------------------------------------------ */
let mainInstance = null;
const out = { 1: [], 2: [] };

function fdWrite(fd, ptr, len) {
    const bytes = new Uint8Array(memory.buffer, ptr, len).slice();
    if (out[fd] !== undefined) {
        out[fd].push(bytes);
        (fd === 1 ? process.stdout : process.stderr).write(bytes);
    }
    return len;
}

function hostExit(code) {
    throw new Error(`guest exit ${code}`);
}

/* ---- the loader (host half of items 5/6) -------------------------------- */
const modules = new Map();          /* id -> { instance, desc, rows } */
const byPath = new Map();
const REASON = { NOTFOUND: 1, BADBYTES: 2, LINK: 3, REGISTER: 4, INIT: 5, INTERNAL: 7 };

function descend(instance) {
    const p = Number(instance.exports.x64_rtld_desc());
    const h = {
        version: Number(u64at(p)),
        base: Number(u64at(p + 8)),
        size: Number(u64at(p + 16)),
        sonamePtr: Number(u64at(p + 24)),
        nexports: Number(u64at(p + 32)),
        exportsPtr: Number(u64at(p + 40)),
        nneeded: Number(u64at(p + 48)),
        neededPtr: Number(u64at(p + 56)),
        initPtr: Number(u64at(p + 64)),
        finiPtr: Number(u64at(p + 72)),
        rows: [],
    };
    if (h.version === 1) {
        for (let i = 0; i < h.nexports; i += 1) {
            const r = h.exportsPtr + i * 32;
            h.rows.push({
                addr: Number(u64at(r)),
                slot: Number(u64at(r + 8)),
                namePtr: Number(u64at(r + 16)),
                kind: Number(u64at(r + 24)),
            });
        }
    }
    return h;
}

function loadModule(caller, pathPtr, pathLen) {
    const reqPath = new TextDecoder().decode(
        new Uint8Array(memory.buffer, pathPtr, pathLen).slice());
    note(`[rtld] dlopen "${reqPath}"`);
    if (byPath.has(reqPath)) {
        note(`[rtld]   already loaded as module ${byPath.get(reqPath)}`);
        return byPath.get(reqPath);
    }
    const bytes = firmware.get(reqPath) ?? null;
    if (bytes === null) {
        note(`[rtld]   no .c6wasm bytes for "${reqPath}"`);
        return -REASON.NOTFOUND;
    }
    let mod;
    try { mod = new WebAssembly.Module(bytes); }
    catch (e) { note(`[rtld]   compile failed: ${e.message}`); return -REASON.BADBYTES; }
    let inst;
    try { inst = new WebAssembly.Instance(mod, imports()); }
    catch (e) { note(`[rtld]   link failed: ${e.message}`); return -REASON.LINK; }
    installWindows(inst, path.join(BUILD, `${reqPath.replace(/\.so$/, '')}.so`), reqPath);
    const desc = descend(inst);
    const lib = caller.exports;
    const id = Number(lib.x64_rtld_register_module(
        BigInt(relocateString(caller, pathPtr, 'module name')),
        BigInt(relocateString(caller, desc.sonamePtr, 'DT_SONAME')),
        BigInt(desc.base), BigInt(desc.size)));
    if (id <= 0) {
        note(`[rtld]   register_module refused (${id})`);
        return -REASON.REGISTER;
    }
    for (const row of desc.rows) {
        const namePtr = relocateString(caller, row.namePtr, 'export');
        const ok = Number(lib.x64_rtld_register_export(
            BigInt(id), BigInt(namePtr), BigInt(row.addr), BigInt(row.slot), BigInt(row.kind)));
        if (ok !== 1) { note(`[rtld]   register_export refused row at 0x${row.addr.toString(16)}`); return -REASON.REGISTER; }
        if (row.kind === 0 && table.get(row.slot) === null) {
            note(`[rtld]   slot ${row.slot} is not in the shared table`);
            return -REASON.REGISTER;
        }
    }
    if (typeof inst.exports._initialize === 'function')
        inst.exports._initialize();
    try {
        if (typeof inst.exports.x64_init_module === 'function')
            inst.exports.x64_init_module(0n);
    } catch (e) {
        note(`[rtld]   init failed: ${e.message}`);
        return -REASON.INIT;
    }
    if (Number(lib.x64_rtld_finish_module(BigInt(id))) !== 1) {
        note(`[rtld]   finish_module refused module ${id}`);
        return -REASON.REGISTER;
    }
    modules.set(id, { instance: inst, desc, rows: desc.rows });
    byPath.set(reqPath, id);
    note(`[rtld]   -> module ${id} (base 0x${desc.base.toString(16)}, ` +
        `${desc.rows.length} export rows, slots ${desc.rows.map((r) => r.slot).join(',')})`);
    return id;
}

const firmware = new Map();

function unloadModule() {
    return 0;                                  /* no dlclose in this demo */
}

const imports = () => ({
    env: {
        memory,
        __indirect_function_table: table,
        __x64_host_fd_write: fdWrite,
        __x64_host_exit: hostExit,
        __x64_host_load_module: (pathPtr, pathLen) =>
            BigInt(loadModule(mainInstance, Number(pathPtr), Number(pathLen))),
        __x64_host_unload_module: () => BigInt(unloadModule()),
    },
});

/* ---- the run ------------------------------------------------------------ */
const mainBytes = fs.readFileSync(path.join(BUILD, 'main.wasm'));
const dsoBytes = fs.readFileSync(path.join(BUILD, 'libfoo.wasm'));

console.log('== runtime loader E2E: two modules lifted with `x64lang --module` ==');
console.log(`main.wasm ${mainBytes.length} B, libfoo.wasm ${dsoBytes.length} B`);
console.log(`one Memory ${memory.buffer.byteLength} B, one Table ${table.length} slots`);

const mainModule = new WebAssembly.Module(mainBytes);
mainInstance = new WebAssembly.Instance(mainModule, imports());
const guest = mainInstance.exports;

check(WebAssembly.Module.imports(mainModule).some((i) => i.kind === 'memory' && i.name === 'memory'),
    'main.wasm imports the host memory (--import-memory)');
check(WebAssembly.Module.imports(mainModule).some((i) =>
    i.kind === 'table' && i.name === '__indirect_function_table'),
    'main.wasm imports the shared table (--import-table)');
check(WebAssembly.Module.imports(mainModule).some((i) => i.name === '__x64_host_load_module'),
    'main.wasm imports env.__x64_host_load_module (the host half of dlopen)');

installWindows(mainInstance, path.join(BUILD, 'mainstub.so'), 'main');

/* 1. the module does not exist yet: dlopen must fail, not trap. */
console.log('\n-- 1. before the .c6wasm bytes exist --');
let mark = out[2].length;
guest.x64_init_module(0n);
const beforeText = Buffer.concat(out[2].slice(mark)).toString().trim();
check(beforeText.includes('dlopen("libfoo.so") failed'),
    'the lifted dlopen() failed softly and the guest wrote a diagnostic', beforeText);
check(modules.size === 0, 'no module is registered after the failed load');
check(Number(guest.x64_rtld_stat(3n)) === REASON.NOTFOUND,
    'the guest recorded host reason 1 (NOTFOUND)', `stat(3)=${guest.x64_rtld_stat(3n)}`);

/* 2. the bytes arrive: the same constructor now loads, resolves and calls. */
console.log('\n-- 2. the firmware gains libfoo.so --');
firmware.set('libfoo.so', dsoBytes);
mark = out[1].length;
guest.x64_init_module(0n);
const text = Buffer.concat(out[1].slice(mark)).toString();
check(text === 'foo(7,5)=12\n', 'the lifted guest printed foo(7,5)=12', JSON.stringify(text));
check(modules.size === 1, 'exactly one module is registered');
const [id, rec] = [...modules.entries()][0];
check(Number(guest.x64_rtld_stat(0n)) === 1, 'the guest registered one module');
check(Number(guest.x64_rtld_stat(1n)) === 2, 'the guest registered two exported symbols');
check(Number(guest.x64_rtld_stat(2n)) === 2, 'the guest filled two addr -> slot rows');
check(Number(guest.x64_rtld_stat(3n)) === 0, 'no host failure reason is pending');
check(guestStr(mainInstance, STR_BASE) === 'libfoo.so',
    'the registered module name is the dlopen path', guestStr(mainInstance, STR_BASE));
check(rec.desc.rows.length === 2, 'the descriptor published two export rows');
for (const row of rec.desc.rows) {
    check(table.get(row.slot) !== null, `shared table slot ${row.slot} is a real function`);
    check(Number(guest.x64_slot_lookup(BigInt(row.addr))) === row.slot,
        `the guest's addr -> slot map agrees for 0x${row.addr.toString(16)}`);
}
/* AT_BASE: the loader's base is the first module it mapped (the descriptor's
 * base), which is what a guest's dladdr/AT_BASE lookup reads.  (A direct host
 * call into a slot is not asserted: a lifted function's arguments live in the
 * guest stack frame its caller pushed, so only the guest can drive it -- the
 * printed value above is that call.) */
check(Number(guest.x64_rtld_stat(4n)) === rec.desc.base,
    'AT_BASE is the first dynamically loaded module base',
    `0x${Number(guest.x64_rtld_stat(4n)).toString(16)}`);

console.log('\n== summary ==');
console.log(`module ${id}: base 0x${rec.desc.base.toString(16)}, slots ` +
    `${rec.desc.rows.map((r) => r.slot).join(',')}`);
if (failures.length === 0) {
    console.log(`ALL DEMO CHECKS PASSED (${pass}/${pass})`);
    process.exit(0);
}
console.log(`${failures.length} FAILED, ${pass} passed`);
for (const f of failures) console.log(`  - ${f}`);
process.exit(1);
