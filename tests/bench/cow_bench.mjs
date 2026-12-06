/* SPDX-License-Identifier: MIT */
/* bench/cow_bench.mjs -- per-page first-write cost of a COW page, measured one
 * write at a time through the exported API instead of as a whole lifted run.
 *
 * usage: node bench/cow_bench.mjs <mmu-all.wasm> [pages] [runs]
 *
 * The lifted-fixture measurement in tests/mmu_host.mjs subtracts two whole
 * process runs and is therefore ±25% on this machine.  Here every first write
 * is timed individually, so the p50 is a per-page number and the counters next
 * to it say how many copies and frames it took.
 *
 * Three rows, all on a contiguous N-page mapping so they are directly
 * comparable:
 *   priv      the same first writes on a mapping nobody shares (no COW)
 *   cow       the child's first writes on a forklike-shared mapping
 *   cow-chunk same, but one page per 2 MiB chunk (isolation per chunk)
 */
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';

const file = process.argv[2];
const PAGES = Number(process.argv[3] || 64);
const RUNS = Number(process.argv[4] || 9);

async function loadGuest(f) {
    const bytes = readFileSync(f);
    const state = { mem: null };
    const imports = {
        env: {
            __x64_host_fd_write: () => 0,
            __x64_host_fd_read: () => 0,
            __x64_host_fd_close: () => 0,
            __x64_host_clock_gettime: () => 0,
            __x64_host_getpid: () => 1,
            __x64_host_exit: () => { throw new Error('exit'); },
            __x64_host_argc: () => -1,
            __x64_host_envc: () => 0,
            __x64_host_arg: () => 0,
            __x64_host_env: () => 0,
        },
    };
    const { instance } = await WebAssembly.instantiate(bytes, imports);
    state.mem = instance.exports.memory;
    return { ex: instance.exports, state };
}

const stat = (g, n) => Number(g.ex.x64_mmu_stat(BigInt(n)));
const map = (g, pid, va, size, prot) => Number(g.ex.x64_mmu_map(pid, va, size, prot));
const fork = (g, p, c) => Number(g.ex.x64_mmu_fork(p, c));
const switchTo = (g, pid) => Number(g.ex.x64_mmu_context_switch(pid));
const scratch = (g) => Number(g.ex.x64_mmu_scratch ? g.ex.x64_mmu_scratch() : 0);

function pct(xs, p) {
    const s = [...xs].sort((a, b) => a - b);
    return s[Math.min(s.length - 1, Math.floor((s.length - 1) * p))];
}

/* 2 MiB aligned base outside every default window. */
const VA = 0x0000000100000000n;
const CHUNK = 2n * 1024n * 1024n;
const SIZE = 64n * CHUNK;           /* one page per chunk needs 64 chunks */

const results = {};
let pid = 1;

for (const mode of ['priv', 'cow', 'cow-chunk']) {
    const times = [];
    let copies = 0;
    let frames = 0;
    for (let run = 0; run < RUNS; run++) {
        const g = await loadGuest(file);
        g.ex.x64_mmu_init();
        if (map(g, 0, VA, SIZE, 3) !== 0) throw new Error('map failed');
        /* Touch the parent's pages so the mapping is warm (and, for the COW
         * rows, so the frames are private before the fork). */
        const scr = 8;   /* low linear memory: the arena starts well above this */
        const dv = () => new DataView(g.state.mem.buffer);
        for (let i = 0; i < PAGES; i++) {
            const off = mode === 'cow-chunk' ? BigInt(i) * CHUNK : BigInt(i) * 4096n;
            dv().setBigInt64(scr, BigInt(i + 1), true);
            g.ex.x64_mmu_store(0, VA + off, scr, 8n, 1n);
        }
        let worker = 0;
        if (mode !== 'priv') {
            const child = pid++;
            if (fork(g, 0, child) !== 0) throw new Error('fork failed');
            if (switchTo(g, child) !== 0) throw new Error('switch failed');
            worker = child;
        }
        const copies0 = stat(g, 7);
        const frames0 = stat(g, 23);
        for (let i = 0; i < PAGES; i++) {
            const off = mode === 'cow-chunk' ? BigInt(i) * CHUNK : BigInt(i) * 4096n;
            dv().setBigInt64(scr, BigInt(0x1000 + i), true);
            const t0 = performance.now();
            const rc = Number(g.ex.x64_mmu_store(worker, VA + off, scr, 8n, 1n));
            times.push((performance.now() - t0) * 1e6);
            if (rc !== 0) throw new Error(`store page ${i} failed`);
        }
        copies += stat(g, 7) - copies0;
        frames += stat(g, 23) - frames0;
    }
    results[mode] = { times, copies, frames };
    const r = results[mode];
    console.log(`${mode.padEnd(10)} first write p50 ${pct(r.times, 0.5).toFixed(0)} ns `
        + `p95 ${pct(r.times, 0.95).toFixed(0)} ns  (${PAGES} pages x ${RUNS} runs) `
        + `copies=${r.copies / RUNS} frames=${r.frames / RUNS}`);
}

const per = (r) => pct(r.times, 0.5);
console.log('');
console.log(`COW copy overhead : ${(per(results.cow) - per(results.priv)).toFixed(0)} ns/page`);
console.log(`chunk-isolated COW: ${(per(results['cow-chunk']) - per(results.priv)).toFixed(0)} ns/page`);
console.log(`private first write (baseline): ${per(results.priv).toFixed(0)} ns/page`);
