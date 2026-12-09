/* SPDX-License-Identifier: MIT */
/* js/errors.mjs — error classes and the frozen trap record (docs/m3-design.md §6). */

/*
 * This module is deliberately dependency-free: no DOM, no Node built-ins, no
 * imports. It is shared by the Node host (wasm/host-node.mjs), the worker
 * protocol (M3-5) and the browser adapters, so everything here is plain ESM
 * plus the standard TextDecoder/DataView.
 *
 * The runtime keeps a static 144-byte record (wasm/x64_runtime.c, §6.2); a
 * host pointer to it comes out of x64_last_trap() and readTrapRecord() turns
 * it into ordinary JS values. The record is only meaningful while its magic
 * is set: a normal exit leaves magic 0 and readTrapRecord() returns null.
 */

/* Frozen layout: docs/m3-design.md §6.2. */
const TRAP_MAGIC = 0x3350415254583436n; /* "X64TRAP3" little-endian */
const TRAP_VERSION = 1n;
const TRAP_RECORD_SIZE = 144;
const TRAP_BYTES_OFF = 64;
const TRAP_NAME_OFF = 80;
const TRAP_BYTES_MAX = 16;
const TRAP_NAME_MAX = 64;
const TRAP_EXIT = 132;

/* The runtime's reason table (docs/m3-design.md §6.2), used verbatim in the
 * panel's first line. */
const REASON_TEXT = {
    1: 'fell off the end of a lifted function',
    2: 'divide error',
    3: 'undefined instruction',
    4: 'unknown control-flow target',
    5: 'privileged instruction',
    6: 'misaligned SSE memory operand',
    7: 'misaligned guest call stack',
    8: 'guest return address mismatch',
    9: 'host refused a service',
};

function toNumber(value) {
    if (value === null || value === undefined)
        return null;
    const number = typeof value === 'bigint' ? Number(value) : Number(value);
    return Number.isFinite(number) ? number : null;
}

function hex16(value) {
    const number = toNumber(value);
    if (number === null)
        return '0x0000000000000000';
    return `0x${Math.trunc(number).toString(16).padStart(16, '0')}`;
}

function hexOffset(value) {
    const number = toNumber(value);
    if (number === null)
        return '0x0';
    return `0x${Math.trunc(number).toString(16)}`;
}

function reasonText(reason) {
    return REASON_TEXT[reason] ?? 'unknown reason';
}

/* Read one trap record out of the exported linear memory.
 *
 * `memory` is the WebAssembly.Memory and `ptr` the host pointer returned by
 * x64_last_trap() (a BigInt or Number). Returns null when the pointer is out
 * of range, the magic/version is not ours, or the kind is unknown, so an M2
 * artifact (which has no record at all) simply yields null instead of
 * throwing. Fields are copied immediately because memory may grow later. */
export function readTrapRecord(memory, ptr) {
    if (memory === null || memory === undefined
        || memory.buffer === null || memory.buffer === undefined)
        return null;
    const at = toNumber(ptr);
    if (at === null || at < 0 || at + TRAP_RECORD_SIZE > memory.buffer.byteLength)
        return null;
    const view = new DataView(memory.buffer);
    if (view.getBigUint64(at, true) !== TRAP_MAGIC)
        return null;
    if (view.getBigUint64(at + 8, true) !== TRAP_VERSION)
        return null;
    const kindCode = view.getBigUint64(at + 16, true);
    const kind = kindCode === 1n ? 'trap'
        : kindCode === 2n ? 'bad_addr'
            : kindCode === 3n ? 'smc' : null;
    if (kind === null)
        return null;
    let nbytes = toNumber(view.getBigUint64(at + 48, true));
    if (nbytes === null || !Number.isInteger(nbytes)
        || nbytes < 0 || nbytes > TRAP_BYTES_MAX)
        nbytes = 0;
    let nameLen = toNumber(view.getBigUint64(at + 56, true));
    if (nameLen === null || !Number.isInteger(nameLen)
        || nameLen < 0 || nameLen > TRAP_NAME_MAX - 1)
        nameLen = 0;
    const bytes = new Uint8Array(memory.buffer, at + TRAP_BYTES_OFF, nbytes).slice();
    let symbol = null;
    if (nameLen > 0) {
        const nameBytes =
            new Uint8Array(memory.buffer, at + TRAP_NAME_OFF, nameLen).slice();
        const text = new TextDecoder().decode(nameBytes);
        const nul = text.indexOf('\u0000');
        const trimmed = nul < 0 ? text : text.slice(0, nul);
        if (trimmed.length > 0)
            symbol = trimmed;
    }
    return {
        kind,
        where: toNumber(view.getBigUint64(at + 24, true)),
        addr: toNumber(view.getBigUint64(at + 32, true)),
        value: toNumber(view.getBigUint64(at + 40, true)),
        nbytes,
        bytes,
        symbol,
    };
}

/* Build the fixed multi-line panel of docs/m3-design.md §6.4. The fields are
 * the X64TrapError properties; `reason` is only used by kind 'trap' and
 * `value` (the width) by 'bad_addr'/'smc'. */
export function formatPanel(fields) {
    const kind = fields.kind;
    const reason = toNumber(fields.reason);
    const width = toNumber(fields.value);
    const exitCode = fields.exitCode === undefined
        ? TRAP_EXIT : Number(fields.exitCode);
    let header;
    if (kind === 'bad_addr')
        header = `X64TrapError: bad guest address at ${hex16(fields.where)} (width ${width ?? 0})`;
    else if (kind === 'smc')
        header = `X64TrapError: self-modifying code at ${hex16(fields.where)}`;
    else
        header = `X64TrapError: ${reasonText(reason)} at ${hex16(fields.where)}`
            + ` (reason ${reason ?? 0})`;
    const lines = [header];
    if (kind === 'smc')
        lines.push(`  write  ${hex16(fields.addr)} width ${width ?? 0}`);
    const bytes = fields.bytes instanceof Uint8Array ? fields.bytes : null;
    const byteText = bytes !== null && bytes.length > 0
        ? Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join(' ')
        : '(unavailable)';
    lines.push(`  bytes  ${byteText}`);
    const symbol = fields.symbol === null || fields.symbol === undefined
        || fields.symbol === '' ? null : String(fields.symbol);
    const module = fields.module === null || fields.module === undefined
        || fields.module === '' ? null : String(fields.module);
    const offset = toNumber(fields.offset);
    if (symbol !== null) {
        const suffix = module === null
            ? '' : ` (module ${module}, offset ${hexOffset(offset)})`;
        lines.push(`  symbol ${symbol}${suffix}`);
    } else if (module !== null && offset !== null) {
        lines.push(`  symbol ${module}+${hexOffset(offset)}`);
    } else {
        lines.push('  symbol (none)');
    }
    lines.push(`  exit   ${exitCode}`);
    return lines.join('\n');
}

/* The original M2 guest-exit error, byte-for-byte: host-node re-exports this
 * exact class so existing `instanceof X64Exit` checks keep working. */
export class X64Exit extends Error {
    constructor(code) {
        const status = Number(code) & 0xff;
        super(`guest called exit(${status})`);
        this.name = 'X64Exit';
        this.code = status;
    }
}

/* A trap reported by the runtime's frozen record (docs/m3-design.md §3.6).
 * `message` is the panel's first line; `panel` is the whole fixed text. */
export class X64TrapError extends Error {
    constructor(fields = {}) {
        const kind = fields.kind;
        if (kind !== 'trap' && kind !== 'bad_addr' && kind !== 'smc')
            throw new TypeError(`x64lang: unknown trap kind: ${String(kind)}`);
        const where = toNumber(fields.where);
        /* The record's single `value` slot holds the reason for kind 'trap'
         * and the width for the other two (§6.2). */
        const reason = kind === 'trap'
            ? toNumber(fields.reason ?? fields.value) : null;
        const value = kind === 'trap' ? null : toNumber(fields.value);
        const addr = toNumber(fields.addr);
        const bytes = fields.bytes instanceof Uint8Array
            ? fields.bytes.slice(0, TRAP_BYTES_MAX) : new Uint8Array(0);
        const symbol = fields.symbol === null || fields.symbol === undefined
            || fields.symbol === '' ? null : String(fields.symbol);
        const module = fields.module === null || fields.module === undefined
            || fields.module === '' ? null : String(fields.module);
        const offset = module === null ? null : toNumber(fields.offset);
        const exitCode = fields.exitCode === undefined
            ? TRAP_EXIT : Number(fields.exitCode);
        const panel = formatPanel({
            kind, where, reason, addr, value, bytes, symbol, module, offset,
            exitCode,
        });
        super(panel.split('\n')[0]);
        this.name = 'X64TrapError';
        this.kind = kind;
        this.where = where;
        this.reason = reason;
        this.addr = addr;
        this.value = value;
        this.bytes = bytes;
        this.symbol = symbol;
        this.module = module;
        this.offset = offset;
        this.exitCode = exitCode;
        this.panel = panel;
    }
}

/* Every failure that is not the guest's own exit (docs/m3-design.md §3.6).
 * `code` is the stable X64HostErrorCode the caller can branch on. */
export class X64HostError extends Error {
    constructor(code, detail, cause) {
        const text = detail === null || detail === undefined
            ? String(code) : String(detail);
        super(text.startsWith('x64lang: ') ? text : `x64lang: ${text}`);
        this.name = 'X64HostError';
        this.code = code;
        this.detail = detail === null || detail === undefined ? null : detail;
        if (cause !== undefined)
            this.cause = cause;
    }
}
