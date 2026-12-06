/* SPDX-License-Identifier: MIT */
/* bench/fork_bench_pte.mjs -- the fork/mprotect harness with item 4's huge
 * chunks switched off, so the rows describe the page-granular PTE + item 5
 * bitset engine rather than one entry per 2 MiB chunk.
 *
 * usage: node bench/fork_bench_pte.mjs <mmu-all.wasm> [runs]
 *
 * The guest is never run (_start is not called): only the exported x64_mmu_*
 * API is driven, so the numbers are pure MMU bookkeeping.
 */
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';

const file = process.argv[2];
const RUNS = Number(process.argv[3] || 7);

class GuestExit {
    constructor(code) { this.code = code; }
}

async function loadGuest(f) {
    const bytes = readFileSync(f);
    const state = { mem: null, out: [] };
    const sink = (fd, ptr, len) => {
        const copy = Buffer.from(new Uint8Array(state.mem.buffer, ptr, len));
        if (fd === 1) state.out.push(copy);
        return len;
    };
    const imports = {
        env: {
            __x64_host_fd_write: (fd, ptr, len) => sink(fd, ptr, len),
            __x64_host_fd_read: () => 0,
            __x64_host_fd_close: () => 0,
            __x64_host_clock_gettime: () => 0,
            __x64_host_getpid: () => 1,
            __x64_host_exit: (code) => { throw new GuestExit(Number(code)); },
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
const protect = (g, pid, va, size, prot) => Number(g.ex.x64_mmu_protect(pid, va, size, prot));
const switchTo = (g, pid) => Number(g.ex.x64_mmu_context_switch(pid));

function pct(xs, p) {
    const s = [...xs].sort((a, b) => a - b);
    return s[Math.min(s.length - 1, Math.floor((s.length - 1) * p))];
}
const us = (ns) => (ns / 1000).toFixed(1);

const g = await loadGuest(file);
g.ex.x64_mmu_init();
/* Item 5: the page-granular engine (huge chunks off), so the numbers describe
 * the PTEs + bitsets, not item 4's one-entry-per-chunk path. */
if (typeof g.ex.x64_mmu_set_huge_enabled === 'function')
    g.ex.x64_mmu_set_huge_enabled(0n);

/* 32 MiB = 8192 pages = 16 chunks of 2 MiB, the documented "big mapping". */
const BIG = 0x0000000100000000n;
const BIG_SIZE = 32n * 1024n * 1024n;
const rc = map(g, 0, BIG, BIG_SIZE, 3);
if (rc !== 0) throw new Error(`map 32 MiB failed: ${rc}`);
console.log(`mapped 32 MiB: frames=${stat(g, 23)} pool_tables=${stat(g, 25)}`);

function timeIt(n, fn) {
    const t = [];
    for (let i = 0; i < n; i++) {
        const t0 = performance.now();
        fn(i);
        t.push((performance.now() - t0) * 1e6);
    }
    return t;
}

/* fork: a child with an empty address space, parent keeps its 8192 pages. */
/* A distinct child pid per run: fork refuses a non-empty target space, so
 * reusing one pid would measure the fast -1 path instead. */
let childPid = 1;
const fTimes = timeIt(RUNS, () => {
    const child = childPid++;
    if (fork(g, 0, child) !== 0) throw new Error(`fork failed (child ${child})`);
    if (switchTo(g, 0) !== 0) throw new Error('switch back to 0 failed');
});
console.log(`fork 32 MiB (8192 pages, COW arm): p50 ${us(pct(fTimes, 0.5))} us `
    + `p95 ${us(pct(fTimes, 0.95))} us; frames=${stat(g, 23)} `
    + `(fork must not copy a frame) tlb_sets=${stat(g, 22)}`);

/* mprotect 4 KiB of the big mapping back and forth (already idempotent cost). */
const mpTimes = timeIt(RUNS * 4, (i) => {
    protect(g, 0, BIG + 4096n * 64n, 4096n, (i & 1) ? 3 : 1);
});
console.log(`mprotect 1 page: p50 ${us(pct(mpTimes, 0.5))} us p95 ${us(pct(mpTimes, 0.95))} us`);

/* mprotect the whole 32 MiB: 8192 PTEs, 512 per chunk, 32 blocks per chunk. */
const bigTimes = timeIt(Math.max(3, RUNS - 2), (i) => {
    protect(g, 0, BIG, BIG_SIZE, (i & 1) ? 3 : 1);
});
console.log(`mprotect 32 MiB (8192 pages): p50 ${us(pct(bigTimes, 0.5))} us `
    + `p95 ${us(pct(bigTimes, 0.95))} us  (blk_skipped=${stat(g, 19)} blk_uniform=${stat(g, 20)})`);

/* context switch cost with a big pid space (one TLB flush + pid bump). */
const swTimes = timeIt(RUNS * 2, (i) => { switchTo(g, (i & 1) ? 0 : 1); });
console.log(`context switch: p50 ${us(pct(swTimes, 0.5))} us p95 ${us(pct(swTimes, 0.95))} us`);
console.log(`totals: frames=${stat(g, 23)} pool_tables=${stat(g, 25)} `
    + `c_tlb_sets=${stat(g, 22)} cows=${stat(g, 7)} maps=${stat(g, 12)}`);