/* SPDX-License-Identifier: MIT */
/* tests/direct_host.mjs — run one --backend=direct .wasm through a minimal host.
 *
 * The direct backend's module imports exactly one thing, `linux.syscall`
 * ((i64 x7) -> i64, the ABI scripts/build-wasm.sh --linux-abi uses), and exports
 * its guest memory as `memory`. Unlike the IR chain's env.__x64_host_* modules it
 * needs no runtime built into it, so the whole host is this file: a syscall shim
 * that serves write(1)/(2) and exit/exit_group and refuses everything else, plus
 * the byte comparison the other wasm legs do.
 *
 *   node tests/direct_host.mjs <file.wasm> --expect-exit N
 *        [--expect-out PATH] [--save-out PATH]
 *
 * Why write is served from the module's *initial* memory image: module.c6 emits
 * a start section, so the guest runs inside `new WebAssembly.Instance` and
 * throws (exit) before JavaScript holds the instance — the JS API hands out
 * `instance.exports.memory` only after instantiation returns, so a shim called
 * from the start function cannot read linear memory at all. The write payload is
 * therefore taken from the module's own data segments, which are byte-identical
 * to what the guest reads until it stores to them: the D1 slice contains no
 * store instruction (src/x64/wasm/lower.c6 refuses everything outside the slice,
 * and the module's unit tests pin every emitted instruction), and the
 * byte-for-byte comparison with the IR chain's stdout below would fail otherwise.
 * A host that would rather hand the memory in does not need that image: if the
 * module has no start section this harness instantiates it, then calls the
 * exported `_start`, and the shim reads `instance.exports.memory` directly. Both
 * host shapes are therefore covered by one adapter.
 */
import { readFileSync, writeFileSync } from 'node:fs';

const USAGE = `usage: node tests/direct_host.mjs <file.wasm> --expect-exit N
       [--expect-out PATH] [--save-out PATH]`;

function usage(message) {
    console.error(`direct_host.mjs: ${message}`);
    console.error(USAGE);
    process.exit(2);
}

/* Section walk of the raw module: enough to find the data section (id 11) and
 * whether a start section (id 8) is present. Both are payload-ordered after the
 * header, and every section is id + LEB128 length + payload. */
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

/* LEB128 readers over a cursor {at} into the module bytes. */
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

/* Initial memory image: the bytes the guest sees before it stores anything. */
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
const options = { expectExit: null, expectOut: null, saveOut: null };
for (let i = 3; i < process.argv.length; i++) {
    const flag = process.argv[i];
    if (i + 1 >= process.argv.length)
        usage(`${flag} needs a value`);
    const value = process.argv[++i];
    switch (flag) {
    case '--expect-exit': options.expectExit = Number(value); break;
    case '--expect-out': options.expectOut = value; break;
    case '--save-out': options.saveOut = value; break;
    default: usage(`unknown option ${flag}`);
    }
}
if (options.expectExit === null || !Number.isInteger(options.expectExit)
        || options.expectExit < 0 || options.expectExit > 255)
    usage('--expect-exit N is required and must be an integer in 0..255');

const wantOut = options.expectOut === null ? null : readFileSync(options.expectOut);
const bytes = readFileSync(wasmPath);
const module = new WebAssembly.Module(bytes);

/* The declared initial page count comes from the memory section (id 5): the
 * image has to cover every address the guest may write out. */
let memoryPages = 0;
if (!WebAssembly.Module.exports(module).some((entry) => entry.kind === 'memory'))
    usage(`${wasmPath}: no memory export`);
for (const section of sections(bytes)) {
    if (section.id !== 5)
        continue;
    const cursor = { at: section.start };
    if (uleb(bytes, cursor) !== 1)
        usage(`${wasmPath}: expected exactly one memory`);
    const flags = uleb(bytes, cursor);
    if (flags & 1)
        usage(`${wasmPath}: a memory with a maximum is not expected in D1`);
    memoryPages = uleb(bytes, cursor);
    if (memoryPages === 0)
        usage(`${wasmPath}: cannot read the memory's initial page count`);
}
const image = initialMemory(bytes, memoryPages);

class X64Exit extends Error {
    constructor(code) {
        super(`guest exit ${code}`);
        this.code = code;
    }
}

const outChunks = [];
const errChunks = [];
let memory = null;

function read(addr, len) {
    if (memory !== null)
        return Buffer.from(memory.buffer, addr, len).subarray(0, len);
    return image.subarray(addr, addr + len);
}

function syscall(nr, a1, a2, a3, a4, a5, a6) {
    void a4; void a5; void a6;
    const number = Number(nr);
    switch (number) {
    case 1: { /* write */
        const fd = Number(a1);
        const bytesOut = read(Number(a2), Number(a3));
        const sink = fd === 1 ? outChunks : fd === 2 ? errChunks : null;
        if (sink === null)
            throw new Error(`unsupported write fd ${fd}`);
        sink.push(Buffer.from(bytesOut));
        return BigInt(bytesOut.length);
    }
    case 60: /* exit */
    case 231: /* exit_group */
        throw new X64Exit(Number(a1));
    default:
        throw new Error(`unsupported syscall ${number}`);
    }
}

const imports = { linux: { syscall } };
const hasStart = sections(bytes).some((section) => section.id === 8);
let exitCode = 0;
let failure = null;
let instance = null;
try {
    /* With a start section the guest runs here; without one, run it below. */
    instance = new WebAssembly.Instance(module, imports);
    memory = instance.exports.memory;
    if (!hasStart) {
        const entry = instance.exports._start;
        if (entry === undefined)
            usage(`${wasmPath}: no start section and no _start export`);
        entry();
    }
} catch (error) {
    if (error instanceof X64Exit) {
        exitCode = error.code;
    } else {
        failure = error;
    }
}

if (failure !== null) {
    console.log(`FAIL: ${wasmPath}: the guest could not run: ${failure.message}`);
    process.exit(1);
}

const out = Buffer.concat(outChunks);
const err = Buffer.concat(errChunks);
if (err.length !== 0)
    process.stderr.write(err);
if (options.saveOut !== null)
    writeFileSync(options.saveOut, out);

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

if (wantOut !== null) {
    if (out.equals(wantOut)) {
        ok(`${wasmPath}: stdout is byte-for-byte ${options.expectOut} (${out.length} bytes)`);
    } else {
        let at = 0;
        while (at < Math.min(out.length, wantOut.length) && out[at] === wantOut[at])
            at++;
        bad(`${wasmPath}: stdout differs from ${options.expectOut} `
            + `(got ${out.length} bytes, want ${wantOut.length})`);
        console.log(`     first difference at byte ${at}`);
        console.log(`     got  ${out.subarray(0, 64).toString('hex')}`);
        console.log(`     want ${wantOut.subarray(0, 64).toString('hex')}`);
    }
}

/* Report the host shape that was exercised, so a log shows which path ran. */
ok(`${wasmPath}: host ran the guest `
    + (hasStart ? 'from the start section' : 'through the exported _start'));

process.exit(failed === 0 ? 0 : 1);
