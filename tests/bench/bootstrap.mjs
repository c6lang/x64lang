/* SPDX-License-Identifier: MIT */
/* bench/bootstrap.mjs -- what the soft-MMU bootstrap costs at process start:
 * frames/arena bytes allocated before the guest touches anything, and the
 * _start wall time.  Baseline for the lazy/plain-mode item. */
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';
const f = process.argv[2];
const bytes = readFileSync(f);
const state = { mem: null, out: [] };
const sink = (fd, ptr, len) => {
    state.out.push(Buffer.from(new Uint8Array(state.mem.buffer, ptr, len)));
    return len;
};
const imports = { env: {
    __x64_host_fd_write: sink, __x64_host_fd_read: () => 0,
    __x64_host_fd_close: () => 0, __x64_host_clock_gettime: () => 0,
    __x64_host_getpid: () => 1,
    __x64_host_exit: (c) => { throw { code: Number(c) }; },
    __x64_host_argc: () => -1, __x64_host_envc: () => 0,
    __x64_host_arg: () => 0, __x64_host_env: () => 0 } };
const { instance } = await WebAssembly.instantiate(bytes, imports);
const ex = instance.exports;
state.mem = ex.memory;
const stat = (n) => Number(ex.x64_mmu_stat(BigInt(n)));
const memBefore = state.mem.buffer.byteLength;
ex.x64_mmu_init();
const memAfterInit = state.mem.buffer.byteLength;
let code = 0;
const t0 = performance.now();
try { code = Number(ex._start()); } catch (e) { code = e.code ?? -1; }
const dt = performance.now() - t0;
console.log(`${f.split('/').pop()}: exit=${code} out=${Buffer.concat(state.out).toString().trim()}`);
console.log(`  linear memory: before=${memBefore} after_init=${memAfterInit} after_run=${state.mem.buffer.byteLength}`);
console.log(`  frames=${stat(23)} frame_allocs=${stat(29)} pool_tables=${stat(25)} `
    + `accesses=${stat(0)} walks=${stat(6)} tlb_hits=${stat(4)} tlb_misses=${stat(5)} `
    + `c_tlb_sets=${stat(22)}`);
console.log(`  arena bytes for frames ~= ${stat(23) * 4096} B; _start wall ${dt.toFixed(2)} ms`);
