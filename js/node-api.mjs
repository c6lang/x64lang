/* SPDX-License-Identifier: MIT */
/* js/node-api.mjs — lazy Node main-thread helpers for js/api.mjs: file reading,
 * the synchronous fd 0 hook and the default process streams. Importing this
 * module is only safe on Node; js/api.mjs dynamic-imports it behind a runtime
 * check, and nothing here runs at import time (docs/m3-design.md §3.3). */

import { readSync } from 'node:fs';
import { readFile as readFileAsync } from 'node:fs/promises';

const EIO = 5;

function errnoOf(error) {
    if (error && typeof error.errno === 'number' && error.errno < 0)
        return error.errno;
    return -EIO;
}

/** Node-only `{ path }` reader: the core copies the returned bytes. */
export async function readFile(path) {
    return readFileAsync(path);
}

/**
 * Synchronous fd 0 read into `view`, exactly like the M1/M2 host: the guest
 * never yields and a host read error becomes -errno (or -EIO).
 */
export function readStdin(view) {
    try {
        return readSync(0, view, 0, view.length, null);
    } catch (error) {
        return errnoOf(error);
    }
}

/** Default fd 1 sink on the Node main thread. */
export function stdoutSink() {
    return process.stdout;
}

/** Default fd 2 sink on the Node main thread. */
export function stderrSink() {
    return process.stderr;
}

/**
 * One-line warning for the Node wasm cache. The cache is loaded before a run
 * exists, so there is no sink to route it through; process stderr is the
 * documented diagnostic stream. A warning never throws, because a broken cache
 * must not fail the load (docs/m3-design.md §7.6).
 */
export function warnCache(text) {
    try {
        process.stderr.write(`x64lang: ${text}\n`);
    } catch {
        /* a diagnostic that cannot be written is not an error */
    }
}
