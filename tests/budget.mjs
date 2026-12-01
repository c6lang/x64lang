/* SPDX-License-Identifier: MIT */
/* tests/budget.mjs — the M3 §7.8 size and cold-start budgets, measured offline.
 *
 *   node tests/budget.mjs <repo-root> <build-dir>
 *
 * Every number is measured, printed and then compared with the hard budget;
 * nothing is skipped because a budget is a delivery gate, not a host probe.
 * The four .wasm sizes come from `statSync`, the npm tarball from
 * `npm pack --dry-run --json` (cache pinned under <build>/budget), and the
 * main-thread cold start from one warmup plus five `createRuntime({ wasm:
 * bytes })` + `run()` samples, with the median compared against 25 ms.
 *
 * Only 127.0.0.1-free local work: no network, no user-home writes, and every
 * temporary path stays under <build>/budget/. */

import { spawnSync } from 'node:child_process';
import { mkdirSync, readFileSync, statSync } from 'node:fs';

import { createRuntime } from '../js/api.mjs';

const SIZE_BUDGETS = [
    ['hello.wasm', 8 * 1024],
    ['m2/main_add.wasm', 16 * 1024],
    ['m2/dlopen.wasm', 32 * 1024],
    ['multi.wasm', 32 * 1024],
];
const TARBALL_BUDGET = 256 * 1024;
const COLD_START_BUDGET_MS = 25;
const WARMUP_RUNS = 1;
const SAMPLE_RUNS = 5;
const PACKED_PATHS = [
    'LICENSE', 'NOTICE', 'README.md', 'package.json', 'types/', 'js/',
    'wasm/host-node.mjs', 'wasm/host-worker.mjs', 'wasm/x64_runtime.c',
];

function absolute(path) {
    return path.startsWith('/') ? path : `${process.cwd()}/${path}`;
}

const ROOT = absolute(process.argv[2] === undefined ? '.' : process.argv[2]);
const BUILD = absolute(process.argv[3] === undefined ? `${ROOT}/build` : process.argv[3]);
let failed = 0;

function ok(text) {
    console.log(`ok: ${text}`);
}

function bad(text) {
    failed = 1;
    console.log(`FAIL: ${text}`);
}

function check(condition, good, wrong) {
    if (condition)
        ok(good);
    else
        bad(wrong);
}

function mebibytes(bytes) {
    return `${(bytes / 1024).toFixed(1)} KiB`;
}

/* ------------------------------------------------------------------------- */
/* 1. The four §7.8 wasm artifacts.                                          */
/* ------------------------------------------------------------------------- */
console.log('== artifact sizes');
for (const [relative, budget] of SIZE_BUDGETS) {
    const path = `${BUILD}/${relative}`;
    let size = null;
    try {
        size = statSync(path).size;
    } catch {
        size = null;
    }
    if (size === null) {
        bad(`${relative} is missing at ${path}; the test builds it before measuring`);
        continue;
    }
    check(size <= budget,
        `${relative} ${size} bytes (${mebibytes(size)}) <= ${budget} bytes`,
        `${relative} ${size} bytes > budget ${budget} bytes`);
}

/* ------------------------------------------------------------------------- */
/* 2. The npm tarball, plus the shipped file list (no node_modules leak).    */
/* ------------------------------------------------------------------------- */
console.log('== npm tarball');
function measureTarball() {
    const cache = `${BUILD}/budget/npm-cache`;
    mkdirSync(cache, { recursive: true });
    const result = spawnSync('npm', ['pack', '--dry-run', '--json'], {
        cwd: ROOT,
        encoding: 'utf8',
        timeout: 120000,
        env: {
            ...process.env,
            npm_config_cache: cache,
            npm_config_offline: 'true',
            npm_config_prefer_offline: 'true',
            npm_config_audit: 'false',
            npm_config_fund: 'false',
            npm_config_update_notifier: 'false',
        },
    });
    if (result.error !== undefined && result.error !== null)
        return { error: result.error };
    if (result.status !== 0) {
        const detail = (result.stderr === null || result.stderr === undefined
            ? '' : result.stderr).trim().split('\n').slice(-1)[0];
        return { error: new Error(`npm pack exited ${result.status}: ${detail}`) };
    }
    let parsed;
    try {
        parsed = JSON.parse(result.stdout);
    } catch (error) {
        return { error: new Error(`npm pack did not print JSON: ${error.message}`) };
    }
    if (!Array.isArray(parsed) || parsed.length !== 1 || typeof parsed[0].size !== 'number')
        return { error: new Error('npm pack JSON has no size field') };
    return parsed[0];
}

const tarball = measureTarball();
if (tarball.error !== undefined) {
    bad(`cannot measure the npm tarball: ${tarball.error.message}`);
} else {
    check(tarball.size <= TARBALL_BUDGET,
        `npm tarball ${tarball.size} bytes (${mebibytes(tarball.size)}) <= `
        + `${TARBALL_BUDGET} bytes, ${tarball.entryCount} files, `
        + `unpacked ${mebibytes(tarball.unpackedSize)}`,
        `npm tarball ${tarball.size} bytes > budget ${TARBALL_BUDGET} bytes`);
    const paths = tarball.files.map((file) => file.path);
    const stray = paths.filter((path) => !PACKED_PATHS.some(
        (allowed) => path === allowed || path.startsWith(allowed)));
    check(stray.length === 0,
        `npm tarball ships only the documented paths (${paths.length} files)`,
        `npm tarball ships unexpected files: ${stray.join(', ')}`);
    check(!paths.some((path) => path.includes('node_modules')),
        'npm tarball has no node_modules leak');
    check(paths.includes('js/cache.mjs'),
        'npm tarball ships js/cache.mjs',
        'npm tarball is missing js/cache.mjs');
}

/* ------------------------------------------------------------------------- */
/* 3. Main-thread cold start: createRuntime({ wasm: bytes }) + run().        */
/* ------------------------------------------------------------------------- */
console.log('== main-thread cold start');
const helloPath = `${BUILD}/hello.wasm`;
let helloBytes = null;
try {
    helloBytes = readFileSync(helloPath);
} catch {
    helloBytes = null;
}
if (helloBytes === null) {
    bad(`hello.wasm is missing at ${helloPath}; the test builds it before measuring`);
} else {
    function silentSink() {
        return {
            write() {},
        };
    }

    async function coldRun() {
        const start = performance.now();
        const runtime = await createRuntime({
            wasm: helloBytes,
            stdout: silentSink(),
            stderr: silentSink(),
        });
        const result = await runtime.run();
        await runtime.dispose();
        const elapsed = performance.now() - start;
        if (result.exitCode !== 0)
            throw new Error(`hello exited ${result.exitCode} under measurement`);
        return elapsed;
    }

    try {
        for (let i = 0; i < WARMUP_RUNS; i++)
            await coldRun();
        const samples = [];
        for (let i = 0; i < SAMPLE_RUNS; i++)
            samples.push(await coldRun());
        const ordered = [...samples].sort((left, right) => left - right);
        const median = ordered[Math.floor(ordered.length / 2)];
        const printed = samples.map((sample) => sample.toFixed(2)).join(' ');
        check(median <= COLD_START_BUDGET_MS,
            `main-thread cold start median ${median.toFixed(2)} ms <= `
            + `${COLD_START_BUDGET_MS} ms (warmup ${WARMUP_RUNS}, samples ${printed})`,
            `main-thread cold start median ${median.toFixed(2)} ms > `
            + `${COLD_START_BUDGET_MS} ms (samples ${printed})`);
    } catch (error) {
        bad(`the cold-start measurement failed: ${error.message}`);
    }
}

console.log(failed === 0 ? 'PASS: m3 budget' : 'FAIL: m3 budget');
process.exit(failed === 0 ? 0 : 1);
