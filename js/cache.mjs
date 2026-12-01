/* SPDX-License-Identifier: MIT */
/* js/cache.mjs — the explicit Node wasm artifact cache behind `cacheDir`
 * (docs/m3-design.md §7.6/§7.7). Isomorphic and dependency-free: this file has
 * no top-level `node:*` import, SHA-256 uses WebCrypto when the host has it,
 * and `node:crypto`/`node:fs` are loaded lazily inside the functions that need
 * them. The browser Cache API is not implemented here; it stays a later card.
 *
 * The cache is enabled only by an explicit `cacheDir` and only for a source
 * that has bytes to re-read (`{ path }` or `{ url }`). A Module or a byte
 * buffer has no artifact to cache, so those inputs answer 'off' honestly.
 *
 * Entry layout — the source bytes' SHA-256 is the only name taken from data,
 * so no caller-supplied path fragment reaches the filesystem:
 *
 *   <cacheDir>/wasm/<sha256>.wasm
 *   <cacheDir>/wasm/<sha256>.manifest
 *
 * The manifest is four exact lines and is written last, so a partial write is
 * always detectable. `size` counts the .wasm bytes:
 *
 *   x64lang-wasm-cache 1
 *   sha256 <64 lowercase hex digits>
 *   size <decimal byte count>
 *   abi 3
 *
 * `readWasmCache()` is the one entry point: it reads the source, hashes it and
 * answers 'off'/'miss'/'hit'/'corrupt'. Cache I/O never fails a load: a damaged
 * entry is deleted and rebuilt ('corrupt'), and an unwritable cache only
 * produces one `warn()` line while the freshly read bytes are still used.
 */

import { X64HostError } from './errors.mjs';

const CACHE_HEADER = 'x64lang-wasm-cache 1';
/* Manifest ABI 3 pins the cache format to the M3 host ABI: an entry written by
 * another ABI is damage, not a hit (docs/m3-design.md §7.6/§7.7). */
const CACHE_ABI = '3';
const SHA256_HEX = /^[0-9a-f]{64}$/;
/* A real manifest is about 110 bytes; anything larger is not ours. */
const MANIFEST_MAX = 4096;
const DIR_MODE = 0o700;
const FILE_MODE = 0o600;

function errorText(error) {
    if (error !== null && error !== undefined && typeof error.message === 'string')
        return error.message;
    return String(error);
}

/* A view over bytes: a typed array or a DataView. Everything with a byteOffset
 * and a backing store qualifies. */
function isView(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'number'
        && value.buffer !== null && value.buffer !== undefined;
}

/* A raw byte buffer: a length and slice(), but no offset into another
 * allocation (ArrayBuffer and its shared sibling). */
function isRawBytes(value) {
    return value !== null && typeof value === 'object'
        && typeof value.byteLength === 'number'
        && typeof value.byteOffset === 'undefined'
        && typeof value.slice === 'function';
}

/* An independent Uint8Array copy, so a caller's buffer can be detached or
 * rewritten after the call; null when the value is not bytes. */
function copyBytes(value) {
    try {
        if (isView(value)) {
            const out = new Uint8Array(value.byteLength);
            out.set(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
            return out;
        }
        if (isRawBytes(value)) {
            const out = new Uint8Array(value.byteLength);
            out.set(new Uint8Array(value));
            return out;
        }
    } catch {
        return null;
    }
    return null;
}

/* A non-copying view, for hashing where mutation is not a concern. */
function viewOfBytes(value) {
    if (value instanceof Uint8Array)
        return value;
    if (isView(value))
        return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
    if (isRawBytes(value))
        return new Uint8Array(value);
    return null;
}

function hexOf(bytes) {
    let text = '';
    for (const byte of bytes)
        text += byte.toString(16).padStart(2, '0');
    return text;
}

/**
 * Lowercase SHA-256 hex of a byte buffer or view.
 *
 * WebCrypto (`globalThis.crypto.subtle.digest`) covers every browser and Node
 * 20+; the `node:crypto` fallback is imported lazily and only reached on a
 * host without WebCrypto (or with a WebCrypto that refuses the buffer). When
 * neither implementation works this throws `X64HostError` (`code: 'cache'`),
 * because without a digest there is no safe cache key.
 */
export async function sha256Hex(bytes) {
    const view = viewOfBytes(bytes);
    if (view === null)
        throw new TypeError('x64lang: sha256Hex needs a byte buffer or a typed-array view');

    let failure = null;
    const crypto = globalThis.crypto;
    const subtle = crypto === null || crypto === undefined ? null : crypto.subtle;
    if (subtle !== null && subtle !== undefined && typeof subtle.digest === 'function') {
        try {
            const digest = await subtle.digest('SHA-256', view);
            return hexOf(new Uint8Array(digest));
        } catch (error) {
            failure = error;
        }
    }
    try {
        const { createHash } = await import('node:crypto');
        return createHash('sha256').update(view).digest('hex');
    } catch (error) {
        if (failure === null)
            failure = error;
    }
    throw new X64HostError('cache',
        `cannot compute a SHA-256 digest: ${errorText(failure)}`, failure);
}

/* The cacheable source form, or null when the input has no artifact to cache.
 * The precedence mirrors core.readWasmInput(): bytes first, then path, then
 * url. A malformed `{ path }`/`{ url }` is left to the core's usual error. */
function cacheableSource(input) {
    if (input === null || typeof input !== 'object')
        return null;
    if (input.bytes !== undefined)
        return null;
    if (input.path !== undefined) {
        return typeof input.path === 'string' && input.path.length > 0 ? 'path' : null;
    }
    if (input.url !== undefined) {
        const ok = typeof input.url === 'string'
            || (typeof URL !== 'undefined' && input.url instanceof URL);
        return ok ? 'url' : null;
    }
    return null;
}

async function readPathSource(path, readFile) {
    let value;
    try {
        value = await readFile(path);
    } catch (error) {
        throw new X64HostError('wasm', `cannot read ${path}: ${errorText(error)}`, error);
    }
    const bytes = copyBytes(value);
    if (bytes === null)
        throw new X64HostError('wasm', `readFile did not return wasm bytes for ${path}`);
    return bytes;
}

/* The standard fetch body method; a Response-like object is accepted as well
 * as plain bytes, so an injected fetch may skip Response altogether. */
async function readUrlSource(url, fetchBytes) {
    let result;
    try {
        result = await fetchBytes(url);
        const readBody = result !== null && typeof result === 'object'
            ? result.arrayBuffer : undefined;
        if (typeof readBody === 'function') {
            if (result.ok === false)
                throw new Error(`HTTP ${result.status}`);
            result = await readBody.call(result);
        }
    } catch (error) {
        throw new X64HostError('wasm', `cannot fetch ${String(url)}: ${errorText(error)}`,
            error);
    }
    const bytes = copyBytes(result);
    if (bytes === null)
        throw new X64HostError('wasm', `fetch did not return wasm bytes for ${String(url)}`);
    return bytes;
}

function manifestText(sha, size) {
    return `${CACHE_HEADER}\nsha256 ${sha}\nsize ${size}\nabi ${CACHE_ABI}\n`;
}

function fieldIs(line, name, want) {
    const prefix = `${name} `;
    return line.startsWith(prefix) && line.slice(prefix.length) === want;
}

/* Exact four-line manifest check: unknown fields, extra lines, a leading zero,
 * a different ABI or a different digest are all damage (§7.6). */
function manifestMatches(text, sha, size) {
    const lines = text.split('\n');
    if (lines.length > 0 && lines[lines.length - 1] === '')
        lines.pop();
    if (lines.length !== 4 || lines[0] !== CACHE_HEADER)
        return false;
    if (!SHA256_HEX.test(sha) || !fieldIs(lines[1], 'sha256', sha))
        return false;
    if (!fieldIs(lines[2], 'size', String(size)))
        return false;
    return lines[3] === `abi ${CACHE_ABI}`;
}

function isMissing(error) {
    return error !== null && error !== undefined
        && (error.code === 'ENOENT' || error.code === 'ENOTDIR');
}

/* lstat, never stat: a symlink at an entry path must stay visible so it can be
 * rejected instead of followed (§7.7). */
async function lstatOrNull(fs, path) {
    try {
        return await fs.lstat(path);
    } catch (error) {
        if (isMissing(error))
            return null;
        throw error;
    }
}

/* Best-effort removal of an entry path. A directory is only removed when it is
 * empty (never recursive) and a symlink is unlinked, never traversed. */
async function removePath(fs, path) {
    try {
        const stats = await fs.lstat(path);
        if (stats.isDirectory())
            await fs.rmdir(path);
        else
            await fs.unlink(path);
    } catch {
        /* a cache entry must never turn into a load failure */
    }
}

async function removeEntry(fs, dir, sha) {
    await removePath(fs, `${dir}/${sha}.wasm`);
    await removePath(fs, `${dir}/${sha}.manifest`);
}

/* Read and validate one entry. 'miss' means nothing is on disk yet; anything
 * else that cannot be trusted is 'corrupt', including a half entry, a
 * directory, a symlink, a short/extra manifest and a size or digest mismatch.
 * Bytes are only returned after the digest of the file matches its name. */
async function readEntry(fs, dir, sha) {
    const wasmPath = `${dir}/${sha}.wasm`;
    const manifestPath = `${dir}/${sha}.manifest`;
    const wasmStats = await lstatOrNull(fs, wasmPath);
    if (wasmStats === null) {
        const manifestStats = await lstatOrNull(fs, manifestPath);
        return { state: manifestStats === null ? 'miss' : 'corrupt' };
    }
    const manifestStats = await lstatOrNull(fs, manifestPath);
    if (manifestStats === null)
        return { state: 'corrupt' };
    if (!wasmStats.isFile() || !manifestStats.isFile())
        return { state: 'corrupt' };
    if (manifestStats.size > MANIFEST_MAX)
        return { state: 'corrupt' };
    const text = await fs.readFile(manifestPath, 'utf8');
    if (!manifestMatches(text, sha, wasmStats.size))
        return { state: 'corrupt' };
    const bytes = new Uint8Array(await fs.readFile(wasmPath));
    if (bytes.length !== wasmStats.size)
        return { state: 'corrupt' };
    if (await sha256Hex(bytes) !== sha)
        return { state: 'corrupt' };
    return { state: 'hit', bytes };
}

function pidText() {
    if (typeof process !== 'undefined' && process !== null
            && Number.isInteger(process.pid))
        return String(process.pid);
    return '0';
}

/* Write a private entry file, flush it, close it and leave the rename to the
 * caller so the manifest can land last. */
async function writeFlushed(fs, path, data) {
    const handle = await fs.open(path, 'w', FILE_MODE);
    try {
        await handle.writeFile(data);
        await handle.sync();
    } finally {
        await handle.close();
    }
}

/* Returns null on success, the error on failure. The .wasm tmp is flushed,
 * closed and renamed before the manifest is even created; a failure after the
 * rename removes the half entry rather than leaving a manifest-less artifact
 * for the next run to call corrupt. */
async function writeEntry(fs, dir, sha, bytes) {
    const wasmPath = `${dir}/${sha}.wasm`;
    const manifestPath = `${dir}/${sha}.manifest`;
    const suffix = pidText();
    const wasmTmp = `${wasmPath}.tmp.${suffix}`;
    const manifestTmp = `${manifestPath}.tmp.${suffix}`;
    let renamed = false;
    try {
        await fs.mkdir(dir, { recursive: true, mode: DIR_MODE });
        await writeFlushed(fs, wasmTmp, bytes);
        await fs.rename(wasmTmp, wasmPath);
        renamed = true;
        await writeFlushed(fs, manifestTmp, manifestText(sha, bytes.length));
        await fs.rename(manifestTmp, manifestPath);
        return null;
    } catch (error) {
        await removePath(fs, wasmTmp);
        await removePath(fs, manifestTmp);
        if (renamed)
            await removePath(fs, wasmPath);
        return error instanceof Error ? error : new Error(String(error));
    }
}

let fileSystemPromise = null;

/* `node:fs/promises` is imported on first use and never at module load, so a
 * browser bundle can import this file. A failure is remembered as null. */
function nodeFileSystem() {
    if (fileSystemPromise === null) {
        fileSystemPromise = import('node:fs/promises').then(
            (mod) => mod,
            () => null);
    }
    return fileSystemPromise;
}

function warnSafely(warn, text) {
    if (warn === null)
        return;
    try {
        warn(text);
    } catch {
        /* a warning may not fail the load either */
    }
}

/**
 * Resolve a wasm source through the explicit Node artifact cache.
 *
 * `input` is a `WasmInput`; `options` supplies `cacheDir` (required for any
 * caching) plus the injected `readFile`/`fetchBytes` capabilities and an
 * optional `warn(text)` hook. The answer is `{ bytes, cache }`:
 *
 * - `'off'` — no `cacheDir`, or a Module/byte input with no artifact;
 * - `'miss'` — the entry was absent (or could not be written) and the freshly
 *   read source bytes are returned;
 * - `'hit'` — the validated entry's bytes are returned;
 * - `'corrupt'` — an entry failed a check, was deleted and rebuilt, and the
 *   freshly read source bytes are returned.
 *
 * Unreadable sources reject with `X64HostError` (`code: 'wasm'`), exactly like
 * the uncached `{ path }`/`{ url }` path in the core.
 */
export async function readWasmCache(input, options) {
    const settings = options === null || options === undefined ? {} : options;
    const cacheDir = settings.cacheDir;
    const kind = cacheableSource(input);
    if (typeof cacheDir !== 'string' || cacheDir.length === 0 || kind === null)
        return { bytes: input, cache: 'off' };

    const reader = kind === 'path' ? settings.readFile : settings.fetchBytes;
    if (typeof reader !== 'function')
        return { bytes: input, cache: 'off' };

    const fresh = kind === 'path'
        ? await readPathSource(input.path, reader)
        : await readUrlSource(input.url, reader);
    const sha = await sha256Hex(fresh);
    if (!SHA256_HEX.test(sha))
        throw new X64HostError('cache', 'the SHA-256 helper returned a malformed digest');

    const dir = `${cacheDir}/wasm`;
    const warn = typeof settings.warn === 'function' ? settings.warn : null;
    const fs = await nodeFileSystem();
    if (fs === null) {
        warnSafely(warn, `cache: cannot open the wasm cache under ${dir}`);
        return { bytes: fresh, cache: 'miss' };
    }

    let entry;
    try {
        entry = await readEntry(fs, dir, sha);
    } catch {
        /* An entry that cannot even be inspected is treated as damage; the
         * freshly read source bytes are still valid, so the load continues. */
        entry = { state: 'corrupt' };
    }
    if (entry.state === 'hit')
        return { bytes: entry.bytes, cache: 'hit' };
    if (entry.state === 'corrupt')
        await removeEntry(fs, dir, sha);

    const failure = await writeEntry(fs, dir, sha, fresh);
    if (failure !== null) {
        warnSafely(warn,
            `cache: cannot write the wasm entry under ${dir}: ${errorText(failure)}`);
    }
    return { bytes: fresh, cache: entry.state === 'corrupt' ? 'corrupt' : 'miss' };
}
