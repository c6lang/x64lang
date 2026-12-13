#!/usr/bin/env node
/* SPDX-License-Identifier: MIT */
/* scripts/wasm-strip-zero-data.mjs — drop the data segments that are all zeros.
 *
 * wasm-ld emits .bss as an active data segment whose bytes are all zero: a
 * module that reserves a 16 MiB arena ships 16 MiB of zeros. WebAssembly
 * memory starts zeroed, so those bytes are pure payload weight -- the same
 * rewrite binaryen's memory-packing pass performs. This script only removes
 * segments that are *entirely* zero; a segment with even one non-zero byte is
 * left untouched, so nothing that carries an initialiser changes.
 *
 * It is safe exactly when the memory the module is instantiated against starts
 * zeroed, which is the contract of every loader link here (the host owns the
 * Memory and creates it; `x64_win_*` windows are disjoint per module).
 *
 * usage: node scripts/wasm-strip-zero-data.mjs <file.wasm> [--check]
 *        --check  report the sizes and exit 1 if anything would be removed
 *
 * The file is rewritten in place. Last line: `strip-zero-data: <in> -> <out>`.
 */
import { readFileSync, writeFileSync } from 'node:fs';

const path = process.argv[2];
const check = process.argv.includes('--check');
if (path === undefined) {
    console.error('usage: node scripts/wasm-strip-zero-data.mjs <file.wasm> [--check]');
    process.exit(2);
}

const input = readFileSync(path);
if (input.length < 8 || input.readUInt32LE(0) !== 0x6d736100) {
    console.error(`strip-zero-data: ${path} is not a wasm module`);
    process.exit(2);
}

/* LEB128 in both directions, over an explicit cursor. */
function reader(buf) {
    let at = 0;
    return {
        byte: () => buf[at++],
        u32() {
            let result = 0;
            let shift = 0;
            let byte;
            do {
                byte = buf[at++];
                result |= (byte & 0x7f) << shift;
                shift += 7;
            } while ((byte & 0x80) !== 0);
            return result >>> 0;
        },
        take(n) { const s = buf.subarray(at, at + n); at += n; return s; },
        at: () => at,
        get position() { return at; },
    };
}

function u32(value) {
    const out = [];
    do {
        let byte = value & 0x7f;
        value >>>= 7;
        if (value !== 0) byte |= 0x80;
        out.push(byte);
    } while (value !== 0);
    return Buffer.from(out);
}

const out = [input.subarray(0, 8)];
const r = reader(input.subarray(8));
const body = input.subarray(8);
let droppedSegments = 0;
let droppedBytes = 0;
let dataCountAt = -1;

while (r.position < body.length) {
    const start = r.position;
    const id = r.byte();
    const size = r.u32();
    const payload = r.take(size);
    if (id !== 11) {
        if (id === 12) dataCountAt = out.length;
        out.push(body.subarray(start, r.position));
        continue;
    }
    /* data section: vec(segment) */
    const pr = reader(payload);
    const count = pr.u32();
    const kept = [];
    for (let i = 0; i < count; i += 1) {
        const segStart = pr.position;
        const flags = pr.u32();
        if (flags !== 1) {
            /* active segment: memidx (flags 2) then an i32.const offset expr */
            if (flags === 2) pr.u32();
            if (pr.byte() !== 0x41) throw new Error('strip-zero-data: bad offset expression');
            pr.u32();
            if (pr.byte() !== 0x0b) throw new Error('strip-zero-data: bad offset expression end');
        }
        const len = pr.u32();
        const bytes = pr.take(len);
        let nonzero = false;
        for (const b of bytes) {
            if (b !== 0) { nonzero = true; break; }
        }
        if (nonzero) kept.push(payload.subarray(segStart, pr.position));
        else { droppedSegments += 1; droppedBytes += len; }
    }
    const rebuilt = Buffer.concat([u32(kept.length), ...kept]);
    out.push(Buffer.from([11]), u32(rebuilt.length), rebuilt);
}

const result = Buffer.concat(out);
const before = input.length;
const after = result.length;
if (dataCountAt >= 0 && droppedSegments !== 0) {
    /* The data-count section (bulk memory) counts segments; rewriting it here
     * would mean patching an already-emitted buffer. No module in this tree
     * carries one, so refuse instead of writing a wrong count. */
    console.error(`strip-zero-data: ${path} has a data-count section; refusing`);
    process.exit(2);
}
if (check) {
    console.log(`strip-zero-data: ${path}: ${before} -> ${after} bytes ` +
        `(${droppedSegments} zero segment(s), ${droppedBytes} bytes)`);
    process.exit(droppedSegments === 0 ? 0 : 1);
}
writeFileSync(path, result);
console.log(`strip-zero-data: ${path}: ${before} -> ${after} bytes ` +
    `(${droppedSegments} zero segment(s), ${droppedBytes} bytes dropped)`);
