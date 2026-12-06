/* SPDX-License-Identifier: MIT */
/* tests/mmu_host.mjs -- Node driver for the X2d opt-in software-MMU build.
 *
 * It instantiates the lifted wasm with the same ten host imports the normal
 * runtime uses, drives the exported x64_mmu_* API, runs the lifted fixture
 * under two address spaces, checks deterministic protection faults, COW
 * isolation, and reports helper-call benchmark numbers.
 *
 * usage: node tests/mmu_host.mjs [--dir build/mmu-sw] [--baseline <dir>]
 *                                [--bench]
 */
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';

const args = process.argv.slice(2);
let dir = 'build/mmu-sw';
let baselineDir = '';
let bench = false;
for (let i = 0; i < args.length; i++) {
    if (args[i] === '--dir') {
        dir = args[++i];
    } else if (args[i] === '--baseline') {
        baselineDir = args[++i];
    } else if (args[i] === '--bench') {
        bench = true;
    } else {
        console.error(`mmu_host.mjs: unknown option ${args[i]}`);
        process.exit(2);
    }
}

const VA = 0x0000000040000000n;       /* custom mapping, far from x64lang windows */
const VA2 = 0x0000000040001000n;
const VA3 = 0x0000000040002000n;
const CMD = 0x000000004000f000n;      /* command page for the all-in-one fixture */
const HEAP_VA = 0x0000000004000000n;  /* default x64lang heap window base */

const PROT_NONE = 0;
const PROT_READ = 1;
const PROT_WRITE = 2;
const PROT_EXEC = 4;
const RW = PROT_READ | PROT_WRITE;

let okCount = 0;
let failCount = 0;
function ok(text) {
    console.log(`ok: ${text}`);
    okCount++;
}
function bad(text) {
    console.log(`FAIL: ${text}`);
    failCount = 1;
}
function check(cond, text) {
    if (cond) ok(text);
    else bad(text);
}

class GuestExit {
    constructor(code) {
        this.code = code;
    }
}

async function loadGuest(file) {
    const bytes = readFileSync(file);
    const state = { mem: null, out: [], err: [] };
    const sink = (fd, ptr, len) => {
        const bytesView = new Uint8Array(state.mem.buffer, ptr, len);
        const copy = Buffer.from(bytesView);
        if (fd === 1) state.out.push(copy);
        else state.err.push(copy);
        return len;
    };
    const imports = {
        env: {
            __x64_host_fd_write: (fd, ptr, len) => sink(fd, ptr, len),
            __x64_host_fd_read: () => 0,
            __x64_host_fd_close: () => 0,
            __x64_host_clock_gettime: (clk, sec, nsec) => {
                const dv = new DataView(state.mem.buffer);
                dv.setBigUint64(sec, 0n, true);
                dv.setBigUint64(nsec, 0n, true);
                return 0;
            },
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
    const ex = instance.exports;

    return {
        ex,
        state,
        reset() {
            state.out = [];
            state.err = [];
        },
        run() {
            this.reset();
            let code = 0;
            let trapped = false;
            try {
                const r = ex._start();
                code = typeof r === 'bigint' ? Number(r) : Number(r);
            } catch (e) {
                if (e instanceof GuestExit) {
                    code = e.code;
                    trapped = true;
                } else {
                    throw e;
                }
            }
            return {
                code,
                trapped,
                out: Buffer.concat(state.out).toString('utf8'),
                err: Buffer.concat(state.err).toString('utf8'),
            };
        },
        scratch() {
            return Number(ex.x64_mmu_scratch_ptr());
        },
        pokeBytes(offset, bytes) {
            new Uint8Array(state.mem.buffer, this.scratch() + offset,
                bytes.length).set(bytes);
        },
        peekBytes(offset, n) {
            return Buffer.from(new Uint8Array(state.mem.buffer,
                this.scratch() + offset, n));
        },
        fault() {
            const p = Number(ex.x64_mmu_fault_ptr());
            const dv = new DataView(state.mem.buffer);
            return {
                type: Number(dv.getBigInt64(p, true)),
                pid: dv.getUint32(p + 8, true),
                vaddr: dv.getBigUint64(p + 16, true),
                size: dv.getBigUint64(p + 24, true),
                access: Number(dv.getBigInt64(p + 32, true)),
                pte: dv.getBigUint64(p + 40, true),
            };
        },
    };
}

function map(g, pid, va, size, prot) {
    return Number(g.ex.x64_mmu_map(pid, va, size, prot));
}
function unmap(g, pid, va, size) {
    return Number(g.ex.x64_mmu_unmap(pid, va, size));
}
function protect(g, pid, va, size, prot) {
    return Number(g.ex.x64_mmu_protect(pid, va, size, prot));
}
function fork(g, parent, child) {
    return Number(g.ex.x64_mmu_fork(parent, child));
}
function switchTo(g, pid) {
    return Number(g.ex.x64_mmu_context_switch(pid));
}
function translate(g, pid, va) {
    const base = g.scratch() + 256;
    const rc = Number(g.ex.x64_mmu_translate(pid, va, base, base + 4));
    if (rc !== 0) return null;
    /* Re-create the view: any API call may grow linear memory, and growing it
     * detaches the old ArrayBuffer. */
    const dv = new DataView(g.state.mem.buffer);
    return { pfn: dv.getUint32(base, true), prot: dv.getUint32(base + 4, true) };
}
function apiStore(g, pid, va, value, size = 8n, access = 1n) {
    const scratch = g.scratch();
    new DataView(g.state.mem.buffer).setBigUint64(scratch, BigInt.asUintN(64, value), true);
    return Number(g.ex.x64_mmu_store(pid, va, scratch, size, access));
}
function apiLoad(g, pid, va, size = 8n) {
    const scratch = g.scratch();
    new DataView(g.state.mem.buffer).setBigUint64(scratch, 0n, true);
    const rc = Number(g.ex.x64_mmu_load(pid, va, scratch, size, 0n));
    /* The call may have grown (and therefore detached) linear memory. */
    const value = new DataView(g.state.mem.buffer).getBigUint64(scratch, true);
    return { rc, value };
}
function poke32(g, pid, va, value) {
    const scratch = g.scratch();
    new DataView(g.state.mem.buffer).setUint32(scratch, value >>> 0, true);
    return Number(g.ex.x64_mmu_store(pid, va, scratch, 4n, 1n));
}
function stat(g, n) {
    return Number(g.ex.x64_mmu_stat(BigInt(n)));
}
function setCmd(g, pid, mode) {
    return poke32(g, pid, CMD, mode);
}
/* Item 4: what the 2 MiB chunk owning `va` is -- 0 absent, 1 a leaf table
 * with 512 PTEs, 2 one huge entry. */
function chunkKind(g, pid, va) {
    return Number(g.ex.x64_mmu_chunk_kind(pid, va));
}
function setHuge(g, on) {
    g.ex.x64_mmu_set_huge_enabled(on ? 1n : 0n);
}
/* poke32 at an arbitrary command page (mmu-huge-mmu puts its own elsewhere so
 * that the huge test chunk is never written by the mode switch). */
function setCmdAt(g, pid, cmd, mode) {
    return poke32(g, pid, cmd, mode);
}

async function testApiCore() {
    console.log('\n== API core: page tables, TLB, PROT_NONE, mprotect, unmap');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();

    check(map(g, 0, VA, 4096n, RW) === 0, 'map pid0 page RW');
    check(map(g, 1, VA, 4096n, RW) === 0, 'map pid1 same VA RW');
    const t0 = translate(g, 0, VA);
    const t1 = translate(g, 1, VA);
    check(t0 !== null && t1 !== null, 'translate both mappings');
    check(t0.pfn !== t1.pfn, 'same VA maps to different physical frames');

    check(apiStore(g, 0, VA, 0x1122334455667788n) === 0, 'pid0 store');
    const b = apiLoad(g, 1, VA);
    check(b.rc === 0 && b.value === 0n, 'pid1 cannot see pid0 write');
    const a = apiLoad(g, 0, VA);
    check(a.rc === 0 && a.value === 0x1122334455667788n, 'pid0 reads its own value');

    check(apiStore(g, 1, VA, 0xdeadbeefcafebaben) === 0, 'pid1 store');
    const a2 = apiLoad(g, 0, VA);
    check(a2.value === 0x1122334455667788n, 'pid0 value survives pid1 write');

    /* PROT_NONE read/write faults. */
    check(map(g, 0, VA2, 4096n, PROT_NONE) === 0, 'map PROT_NONE page');
    let r = apiLoad(g, 0, VA2);
    check(r.rc === -1 && g.fault().type === 2, 'PROT_NONE read -> protection fault');
    r = apiStore(g, 0, VA2, 1n);
    check(r === -1 && g.fault().type === 2, 'PROT_NONE write -> protection fault');
    check(protect(g, 0, VA2, 4096n, RW) === 0, 'mprotect PROT_NONE -> RW succeeds');
    check(apiStore(g, 0, VA2, 0xabcdef0123456789n) === 0, 'write succeeds after mprotect RW');
    check(apiLoad(g, 0, VA2).value === 0xabcdef0123456789n, 'read-back sees mprotect value');

    /* mprotect on unmapped / wrong context. */
    check(protect(g, 0, 0x0000000050000000n, 4096n, RW) === -1, 'mprotect unmapped -> -1');
    check(protect(g, 3, VA2, 4096n, RW) === -1, 'mprotect wrong pid -> -1');
    /* The process table grows on demand, so a switch to a fresh pid is legal;
     * only the CURRENT_PID sentinel and the sanity bound are rejected. */
    check(Number(e.x64_mmu_context_switch(99)) === 0
        && Number(e.x64_mmu_current_pid()) === 99,
        'context switch to a new high pid succeeds (process table grows)');
    check(Number(e.x64_mmu_context_switch(0xffffffff)) === -1,
        'context switch to the sentinel pid -> -1');
    check(Number(e.x64_mmu_context_switch(1 << 20)) === -1,
        'context switch past the pid bound -> -1');
    check(switchTo(g, 1) === 0 && Number(e.x64_mmu_current_pid()) === 1,
        'context switch pid1 succeeds');

    /* Overlap / alignment errors. */
    check(map(g, 0, VA2, 4096n, RW) === -1, 'overlapping map -> -1');
    check(map(g, 0, 0x0000000030000001n, 4096n, RW) === -1,
        'unaligned map -> -1');

    /* unmap and unmapped fault. */
    check(unmap(g, 0, VA, 4096n) === 0, 'unmap pid0 page');
    check(translate(g, 0, VA) === null, 'translate after unmap fails');
    r = apiLoad(g, 0, VA);
    check(r.rc === -1 && g.fault().type === 1, 'unmapped load -> MMU_FAULT_UNMAPPED');

    /* EXEC permission is explicit: fetch checks it, load does not. */
    check(map(g, 0, VA3, 4096n, RW | PROT_EXEC) === 0, 'map RWX page');
    g.pokeBytes(0, Buffer.from([0x90, 0x90, 0xc3]));
    check(Number(e.x64_mmu_store(0, VA3, g.scratch(), 3n, 1n)) === 0,
        'store instruction bytes');
    check(Number(e.x64_mmu_fetch(0, VA3, g.scratch() + 64, 3n)) === 0,
        'fetch on PROT_EXEC succeeds');
    check(g.peekBytes(64, 3).equals(Buffer.from([0x90, 0x90, 0xc3])),
        'fetched bytes match');
    check(protect(g, 0, VA3, 4096n, PROT_READ) === 0, 'mprotect drops PROT_EXEC');
    check(Number(e.x64_mmu_fetch(0, VA3, g.scratch() + 64, 3n)) === -1
        && g.fault().type === 2, 'fetch without PROT_EXEC -> protection fault');
    check(apiLoad(g, 0, VA3).rc === 0, 'read still allowed without PROT_EXEC');

    /* Out of bounds. */
    r = apiLoad(g, 0, 0xfffffffffffffff0n, 16n);
    check(r.rc === -1 && g.fault().type === 3, 'VA wrap -> MMU_FAULT_OOB');

    check(stat(g, 4) > 0 && stat(g, 5) > 0 && stat(g, 6) > 0,
        'TLB has hits, misses and page walks');
}

async function testApiCow() {
    console.log('\n== API core: fork / COW page isolation');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    check(map(g, 0, VA, 4096n, RW) === 0, 'map parent page');
    check(apiStore(g, 0, VA, 0x1111222233334444n) === 0, 'parent writes A');
    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    const p0 = translate(g, 0, VA);
    const p1 = translate(g, 1, VA);
    check(p0 !== null && p1 !== null && p0.pfn === p1.pfn,
        'after fork both map the same physical page');
    check(apiStore(g, 1, VA, 0xaaaabbbbccccddddn) === 0, 'child writes B (COW)');
    const p1b = translate(g, 1, VA);
    check(p1b !== null && p1b.pfn !== p0.pfn, 'child COW allocated a different frame');
    check(apiLoad(g, 0, VA).value === 0x1111222233334444n, 'parent still sees A');
    check(apiLoad(g, 1, VA).value === 0xaaaabbbbccccddddn, 'child sees B');
    check(stat(g, 7) === 1, 'exactly one COW page copy');
    check(fork(g, 0, 1) === -1, 'fork into a non-empty child -> -1');
}

async function testLiftedIsolation() {
    console.log('\n== lifted fixture: two address spaces, same VA different PA');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    check(map(g, 0, VA, 4096n, RW) === 0, 'map pid0 test page');
    check(map(g, 0, CMD, 4096n, RW) === 0, 'map pid0 command page');
    check(setCmd(g, 0, 0) === 0, 'set pid0 fixture mode 0');
    let run = g.run();
    check(run.code === 0 && run.out === '0000000000000000 1122334455667788\n',
        `pid0 lifted write: ${JSON.stringify(run.out)}`);

    check(fork(g, 0, 1) === 0, 'fork pid0 -> pid1 after first run');
    check(unmap(g, 1, VA, 4096n) === 0, 'drop inherited pid1 test page');
    check(map(g, 1, VA, 4096n, RW) === 0, 'map a fresh pid1 page at the same VA');
    const p0 = translate(g, 0, VA);
    const p1 = translate(g, 1, VA);
    check(p0.pfn !== p1.pfn, 'same guest VA holds different physical frames');
    check(setCmd(g, 1, 0) === 0, 'set pid1 fixture mode 0');
    check(switchTo(g, 1) === 0, 'switch to pid1');
    run = g.run();
    check(run.code === 0 && run.out === '0000000000000000 1122334455667788\n',
        'pid1 lifted fixture reads zero, then its own value');
    check(switchTo(g, 0) === 0, 'switch back to pid0');
    check(setCmd(g, 0, 1) === 0, 'set pid0 fixture mode 1');
    run = g.run();
    check(run.out === '1122334455667788\n',
        `pid0 still sees its original value (got ${JSON.stringify(run)})`);
}

async function testLiftedProtection() {
    console.log('\n== lifted fixture: PROT_NONE trap and mprotect recovery');
    let g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, VA, 4096n, PROT_NONE);
    map(g, 0, CMD, 4096n, RW);
    setCmd(g, 0, 2);
    let run = g.run();
    check(run.code === 134 && /guest protection fault/.test(run.err),
        `PROT_NONE read traps (exit ${run.code})`);

    g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, VA, 4096n, PROT_NONE);
    map(g, 0, CMD, 4096n, RW);
    setCmd(g, 0, 3);
    run = g.run();
    check(run.code === 134 && /guest protection fault/.test(run.err),
        `PROT_NONE write traps (exit ${run.code})`);

    g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, VA, 4096n, PROT_NONE);
    map(g, 0, CMD, 4096n, RW);
    check(protect(g, 0, VA, 4096n, RW) === 0, 'mprotect PROT_NONE -> RW');
    setCmd(g, 0, 4);
    run = g.run();
    check(run.code === 0 && run.out === '1234567890abcdef\n',
        'lifted write/read succeeds after mprotect RW');

    g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, VA, 4096n, PROT_READ);
    map(g, 0, CMD, 4096n, RW);
    setCmd(g, 0, 11);
    run = g.run();
    check(run.code === 134 && /guest protection fault/.test(run.err),
        'write to PROT_READ page traps');
}

async function testLiftedCow() {
    console.log('\n== lifted fixture: fork/COW write isolates child');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    check(map(g, 0, VA, 4096n, RW) === 0, 'map parent page');
    check(map(g, 0, CMD, 4096n, RW) === 0, 'map parent command page');
    check(apiStore(g, 0, VA, 0x1122334455667788n) === 0, 'parent writes A');
    setCmd(g, 0, 1);
    let run = g.run();
    check(run.out === '1122334455667788\n',
        `parent warm-up read sees A (got ${JSON.stringify(run)})`);
    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    const p0 = translate(g, 0, VA);
    const p1 = translate(g, 1, VA);
    check(p0.pfn === p1.pfn, 'COW pages shared after fork');
    check(switchTo(g, 1) === 0 && setCmd(g, 1, 5) === 0, 'switch child and arm mode 5');
    run = g.run();
    check(run.code === 0 && run.out === '1122334455667788 deadbeefcafebabe\n',
        'child sees parent value then writes its own copy');
    const p1b = translate(g, 1, VA);
    check(p1b.pfn !== p0.pfn, 'child write COW-copied the page');
    check(switchTo(g, 0) === 0 && setCmd(g, 0, 1) === 0, 'switch parent and arm mode 1');
    run = g.run();
    check(run.out === '1122334455667788\n',
        `parent value is unchanged (got ${JSON.stringify(run)})`);
}

/* W2c: the inline level-2 block TLB.  A 2 MiB chunk gets one entry that the
 * lifted probe compares after the 4 KiB L1 misses, so a working set larger
 * than the L1 entries stays on the inline path.  W2w grew the L1 to 4096 sets,
 * so this 2048-page (8 MiB) loop now fits in L1 and the block TLB is only the
 * fallback -- which is exactly what the collapsed hit count below measures. */
async function testInlineL2Wide() {
    console.log('\n== inline L2: 8 MiB working set (2048 pages, 4 chunks)');
    const g = await loadGuest(`${dir}/bench-wide-mmu.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    /* 0x30000000 (768 MiB): 2 MiB aligned, outside every emitted window (the
     * heap window is [0x04000000, 0x06000000) now) and outside the module
     * slots [0x10000000, 0x20000000).  A map inside a window is refused
     * (X64_MMU_ERR_WINDOW), and before that rule it installed a huge chunk the
     * bootstrap could not seed. */
    const WIDE = 0x0000000030000000n;
    const SIZE = 8n * 1024n * 1024n;
    const N = 204800;
    check(map(g, 0, WIDE, SIZE, RW) === 0, 'map 8 MiB (2048 pages) in one call');
    /* First run bootstraps the default windows; measure a second, warm run so
     * the counters describe the wide loop alone. */
    check(g.run().code === 0, 'wide warm-up run');
    e.x64_mmu_stats_reset();
    const run = g.run();
    /* The fixture writes page index i into each of the 2048 pages, then does
     * N reads over all of them; each pass sums 0..2047. */
    const want = (100n * 2047n * 2048n / 2n).toString(16).padStart(16, '0');
    check(run.code === 0 && run.out.trim() === want,
        `8 MiB loop checksum (${run.out.trim()})`);
    const hits = stat(g, 32);
    /* 2048 pages in 4096 direct-mapped sets: every page keeps its own set, so
     * after the warm-up run the whole loop is L1-resident and the block TLB
     * serves only residual first-touch misses.  Before the capacity change
     * this counter sat at ~934480 for 204800 accesses (every access a 2 MiB
     * block hit); a regression here means the loop fell back out of L1. */
    check(hits < 4096,
        `inline L2 served only ${hits} accesses (< 4096; was ~934480 at 1024 sets)`);
    check(stat(g, 5) === 0 && stat(g, 6) === 0,
        `no helper miss and no page walk for 8 MiB (misses=${stat(g, 5)}, walks=${stat(g, 6)})`);
}

/* The 4096-set capacity change, measured where it matters: a 16 MiB working
 * set (exactly the L1 size) and a 32 MiB one that conflicts by construction.
 * The counter is the pass criterion -- "fits in L1" is a different claim from
 * "got faster", and only the counter separates them. */
async function testInlineL1Capacity() {
    console.log('\n== inline L1 capacity: 4096 sets (16 MiB fits, 32 MiB conflicts)');
    const WIDE = 0x0000000030000000n;   /* outside every window, see testInlineL2Wide */
    const N = 204800;
    const wide = await loadGuest(`${dir}/bench-wide4096-mmu.wasm`);
    wide.ex.x64_mmu_init();
    const S16 = 16n * 1024n * 1024n;
    check(map(wide, 0, WIDE, S16, RW) === 0, 'map 16 MiB (4096 pages) in one call');
    check(wide.run().code === 0, '16 MiB warm-up run');
    wide.ex.x64_mmu_stats_reset();
    let run = wide.run();
    const want16 = (50n * 4095n * 4096n / 2n).toString(16).padStart(16, '0');
    check(run.code === 0 && run.out.trim() === want16,
        `16 MiB loop checksum (${run.out.trim()})`);
    check(stat(wide, 32) < 4096,
        `4096-page loop is L1-resident (L2_hits=${stat(wide, 32)})`);
    check(stat(wide, 5) === 0 && stat(wide, 6) === 0,
        `4096-page loop never calls the helper (misses=${stat(wide, 5)}, walks=${stat(wide, 6)})`);

    /* Conflict case: 8192 pages over 4096 sets, two per set.  Correctness is
     * the point; the block TLB must serve every miss (no helper, no walk). */
    const conf = await loadGuest(`${dir}/bench-conflict-mmu.wasm`);
    conf.ex.x64_mmu_init();
    const S32 = 32n * 1024n * 1024n;
    check(map(conf, 0, WIDE, S32, RW) === 0, 'map 32 MiB (8192 pages) in one call');
    check(conf.run().code === 0, '32 MiB warm-up run');
    conf.ex.x64_mmu_stats_reset();
    run = conf.run();
    const want32 = (25n * 8191n * 8192n / 2n).toString(16).padStart(16, '0');
    check(run.code === 0 && run.out.trim() === want32,
        `32 MiB conflict loop checksum (${run.out.trim()})`);
    check(stat(conf, 32) > N / 4,
        `conflicting loop is served by the block TLB (L2_hits=${stat(conf, 32)})`);
    check(stat(conf, 5) === 0 && stat(conf, 6) === 0,
        `conflicting loop never calls the helper (misses=${stat(conf, 5)}, walks=${stat(conf, 6)})`);

    /* Same-shape loops: the 16 MiB row must not be slower than the 8 MiB row
     * by more than noise.  A hard +10% bound is not measurable on a shared
     * machine, so the guard is the 2x that would mean "fell back to the block
     * TLB"; the ratio is printed either way. */
    const wide8 = await loadGuest(`${dir}/bench-wide-mmu.wasm`);
    wide8.ex.x64_mmu_init();
    map(wide8, 0, WIDE, 8n * 1024n * 1024n, RW);
    wide8.run();
    const t8 = sampleTimes(wide8, () => {});
    const t16 = sampleTimes(wide, () => {});
    const nsPer = (t) => pct(t, 0.5) * 1e6 / N;
    console.log(`   8 MiB loop: p50 ${nsPer(t8).toFixed(2)} ns/access, `
        + `16 MiB loop: p50 ${nsPer(t16).toFixed(2)} ns/access `
        + `(ratio ${(nsPer(t16) / nsPer(t8)).toFixed(2)})`);
    check(nsPer(t16) < nsPer(t8) * 1.5,
        `16 MiB loop is not a block-TLB fallback (ratio ${(nsPer(t16) / nsPer(t8)).toFixed(2)} < 1.5)`);
}

/* The epoch: a whole-array L1 flush is one store, so a context switch or fork
 * retires 4096 sets without clearing 64 KiB.  The trap this guards is a stale
 * L1 hit *after* such a flush -- the tags are vpn-only, so without the epoch a
 * pid switch would hand pid B pid A's frame, silently. */
async function testInlineL1FlushReuse() {
    console.log('\n== inline L1: epoch flush survives context switch and fork');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    check(map(g, 0, VA, SIZE, RW) === 0, 'map pid0 2 MiB (CMD page included)');
    check(setCmd(g, 0, 0) === 0, 'pid0 writes page 0 (mode 0)');
    let run = g.run();
    check(run.code === 0 && run.out === '0000000000000000 1122334455667788\n',
        `pid0 page 0 holds its value (${JSON.stringify(run.out)})`);
    const epoch0 = stat(g, 33);
    check(epoch0 > 0, `flush epoch is live (${epoch0})`);

    /* pid1 gets the same VA over different frames: fork inherits the default
     * windows (the child needs a stack to run at all), then the test mapping is
     * replaced with a fresh, zeroed block.  If the L1 hit were not
     * epoch-checked, the read below would return pid0's 0x1122... value. */
    check(fork(g, 0, 1) === 0, 'fork pid0 -> pid1 (windows inherited)');
    check(unmap(g, 1, VA, SIZE) === 0, 'drop pid1 inherited block');
    check(map(g, 1, VA, SIZE, RW) === 0, 'map pid1 a fresh block at the same VA');
    check(switchTo(g, 1) === 0, 'switch to pid1');
    const epoch1 = stat(g, 33);
    check(epoch1 > epoch0, `context switch retired the L1 in O(1) (epoch ${epoch1})`);
    check(setCmd(g, 1, 1) === 0, 'pid1 reads page 0 (mode 1)');
    run = g.run();
    check(run.code === 0 && run.out === '0000000000000000\n',
        `pid1 does not inherit pid0's translation (${JSON.stringify(run.out)})`);
    check(switchTo(g, 0) === 0 && setCmd(g, 0, 1) === 0,
        'switch back to pid0 and read page 0');
    run = g.run();
    check(run.code === 0 && run.out === '1122334455667788\n',
        `pid0 keeps its own translation (${JSON.stringify(run.out)})`);

    /* fork() arms COW on every writable page, which revokes exactly the write
     * entries: the read tags still name the same frames with the same read
     * permission, so they survive (item 6) and a fork retires the write tags
     * alone (item 2's O(1) flush, now a separate write epoch -- stat 33 is the
     * read epoch, stat 35 the write one).  The child's first write must still
     * copy and the parent must keep its frame; testInlineL2Cow asserts those
     * values, this pins the flush semantics. */
    const beforeFork = stat(g, 33);
    const beforeForkW = stat(g, 35);
    check(fork(g, 0, 2) === 0, 'fork pid0 -> pid2');
    check(stat(g, 33) === beforeFork && stat(g, 35) !== beforeForkW,
        'fork retires the write tags in O(1) and keeps the read tags '
        + `(read epoch ${stat(g, 33)}, write epoch ${stat(g, 35)})`);
    check(stat(g, 34) === (stat(g, 33) & 0xfff),
        `the published read epoch field matches the counter (${stat(g, 34)})`);
    check(setCmd(g, 2, 0) === 0 && g.run().code === 0,
        'child writes page 0 through a refilled L1');
    const p0 = translate(g, 0, VA);
    const p2 = translate(g, 2, VA);
    check(p0 !== null && p2 !== null && p0.pfn !== p2.pfn,
        'child write COW-copied the page after the epoch flush');
    check(switchTo(g, 0) === 0 && setCmd(g, 0, 1) === 0, 'parent reads page 0 again');
    run = g.run();
    check(run.code === 0 && run.out === '1122334455667788\n',
        `parent value survived the child's COW write (${JSON.stringify(run.out)})`);
}

/* A range invalidation that covers more than half of the 4096 sets takes the
 * wholesale branch of ftlb_inval_range, which is an epoch bump rather than a
 * page-by-page walk.  With two epochs (read + write, see ftlb_bump_wepoch)
 * that branch has to bump *both*: a write entry published before the mprotect
 * would otherwise survive it, and a write to the now-read-only page would land
 * silently through the inline probe.  This is the one path where the two
 * epochs are not interchangeable, so it is exercised at the threshold
 * (2048 pages = SETS/2) through real lifted accesses, not the API. */
async function testInlineL1BigRangeWrites() {
    console.log('\n== inline L1: a wholesale mprotect retires the write tags too');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const BIG = VA;                       /* the fixture's MMU_TEST_VA */
    const PAGES = 2048;                   /* 8 MiB: >= SETS/2, wholesale */
    const SIZE = BigInt(PAGES) * 4096n;
    check(map(g, 0, BIG, SIZE, RW) === 0,
        `map ${PAGES} pages RW (the command page is inside the range)`);
    /* Mode 17 writes all 2048 pages and then reads them: it publishes a write
     * entry for every page through the inline probe. */
    check(setCmd(g, 0, 17) === 0, 'set mode 17 (write + read 2048 pages)');
    let run = g.run();
    check(run.code === 0, `2048-page warm-up run (exit ${run.code})`);
    const r0 = stat(g, 33);
    const w0 = stat(g, 35);
    check(protect(g, 0, BIG, SIZE, PROT_READ) === 0,
        `mprotect ${PAGES} pages -> R (wholesale retire)`);
    check(stat(g, 33) > r0,
        `the wholesale mprotect bumped the read epoch (${r0} -> ${stat(g, 33)})`);
    check(stat(g, 35) !== w0,
        `the wholesale mprotect bumped the write epoch (${w0} -> ${stat(g, 35)})`);

    /* The command page is inside the range, so it has to come back to RW
     * before the next scenario can be armed. */
    check(protect(g, 0, CMD, 4096n, RW) === 0, 'restore the command page to RW');
    check(setCmd(g, 0, 11) === 0, 'set mode 11 (write a PROT_READ page)');
    run = g.run();
    check(run.code === 134 && /guest protection fault/.test(run.err),
        `the write traps instead of hitting a stale write entry (code ${run.code})`);
    check(g.fault().type === 2 && g.fault().vaddr === BIG,
        `the fault names the mprotected page (type ${g.fault().type} at `
        + `0x${g.fault().vaddr.toString(16)})`);

    /* And nothing was written: mode 17 left page 0 at zero, and restoring RW
     * must show zero, not mode 11's 0x5555... value. */
    check(protect(g, 0, BIG, SIZE, RW) === 0, 'restore the range to RW');
    check(apiLoad(g, 0, BIG).value === 0n,
        `the trapped write did not land (${apiLoad(g, 0, BIG).value.toString(16)})`);
    check(apiStore(g, 0, BIG, 0x5555n) === 0 && apiLoad(g, 0, BIG).value === 0x5555n,
        'the inline write path works again after restoring RW');
}

/* mprotect one page inside a 2 MiB chunk retires the block entry: the next
 * write must take the fault path, not a stale writable L2 hit, and restoring
 * the page lets the helper publish the chunk again. */
async function testInlineL2Invalidation() {
    console.log('\n== inline L2: mprotect one page inside a 2 MiB block');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    check(map(g, 0, VA, SIZE, RW) === 0,
        'map 2 MiB RW at the test VA (CMD page included)');
    e.x64_mmu_stats_reset();
    check(setCmd(g, 0, 1) === 0, 'set mode 1 (read page 0)');
    let run = g.run();
    check(run.code === 0 && run.out === '0000000000000000\n',
        'page 0 reads zero');
    check(stat(g, 32) >= 1, 'page 0 read was served by the inline L2');

    check(protect(g, 0, VA, 4096n, PROT_READ) === 0,
        'mprotect page 0 of the block to PROT_READ');
    e.x64_mmu_stats_reset();
    check(setCmd(g, 0, 3) === 0, 'set mode 3 (write page 0)');
    run = g.run();
    check(run.code === 134 && /guest protection fault/.test(run.err),
        'write after mprotect traps: no stale writable block entry');

    check(protect(g, 0, VA, 4096n, RW) === 0, 'restore page 0 to RW');
    check(setCmd(g, 0, 4) === 0, 'set mode 4 (write then read page 0)');
    run = g.run();
    check(run.code === 0 && run.out === '1234567890abcdef\n',
        'write/read succeeds after restoring RW');
    /* That write walked the page table and re-published the whole uniform
     * chunk; page 1 is a fresh L1 miss, so it must be an inline L2 hit. */
    e.x64_mmu_stats_reset();
    check(setCmd(g, 0, 18) === 0, 'set mode 18 (read page 1)');
    run = g.run();
    check(run.code === 0 && run.out === '0000000000000000\n',
        'page 1 reads zero');
    check(stat(g, 32) >= 1,
        'page 1 after the refill is served by the inline L2');

    /* Dropping one page of the chunk retires the block too: the next access
     * must fault as unmapped, not read the retired frame. */
    check(unmap(g, 0, VA + 4096n, 4096n) === 0, 'unmap page 1 inside the block');
    check(setCmd(g, 0, 18) === 0, 'set mode 18 again');
    run = g.run();
    check(run.code === 134 && /bad guest address/.test(run.err),
        'read of the unmapped block page traps: no stale block entry');
}

/* A COW copy inside a shared block must retire the block entry: the child's
 * write goes through the page table, gets a private frame, and the parent's
 * copy of the block is unchanged. */
async function testInlineL2Cow() {
    console.log('\n== inline L2: COW child write inside a shared 2 MiB block');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    const SENTINEL = 0x5555555555555555n;
    check(map(g, 0, VA, SIZE, RW) === 0,
        'map 2 MiB RW in the parent (CMD page included)');
    check(setCmd(g, 0, 0) === 0, 'set mode 0 (parent writes page 0)');
    let run = g.run();
    check(run.code === 0 && run.out === '0000000000000000 1122334455667788\n',
        'parent writes page 0 through the inline L2');
    check(apiStore(g, 0, VA + 4096n, SENTINEL) === 0,
        'parent writes page 1');
    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    const p0 = translate(g, 0, VA + 4096n);
    const p1 = translate(g, 1, VA + 4096n);
    check(p0 !== null && p1 !== null && p0.pfn === p1.pfn,
        'page 1 is shared COW after fork');
    check(switchTo(g, 1) === 0 && setCmd(g, 1, 19) === 0,
        'switch to child and set mode 19 (COW write page 1)');
    run = g.run();
    check(run.code === 0
        && run.out === '5555555555555555 deadbeefcafebabe\n',
        `child sees the shared value then its own copy (${JSON.stringify(run.out)})`);
    const p1b = translate(g, 1, VA + 4096n);
    check(p1b !== null && p1b.pfn !== p0.pfn,
        'child COW write allocated a private frame');
    check(switchTo(g, 0) === 0 && setCmd(g, 0, 18) === 0,
        'switch back to parent and set mode 18 (read page 1)');
    run = g.run();
    check(run.code === 0 && run.out === '5555555555555555\n',
        `parent still sees its own block page (${JSON.stringify(run.out)})`);
}

/* Item 6: a COW copy invalidates one page and one 2 MiB chunk, not the whole
 * pid.  Two siblings of one 2 MiB block, both shared COW, written one after the
 * other in a single lifted run:
 *
 *   - exactly one frame copy per written page (counters, not timing);
 *   - the sibling still COWs on its own write -- the narrow invalidation must
 *     not have left a live writable translation that lets the sibling write
 *     through to the shared frame;
 *   - the parent's two pages are unchanged and still name the original frames;
 *   - the child reads its own copy back through the C-TLB path immediately
 *     after the copy (this is the check that the old translation of the copied
 *     page is *removed* and not merely displaced: a refill installs the new
 *     translation into the first free way, so a surviving entry would still be
 *     found first by the next lookup). */
async function testCowSiblingPages() {
    console.log('\n== COW siblings: one 2 MiB block, one copy per written page');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;      /* VA is 2 MiB aligned: one chunk */
    const P0 = 0x1122334455667788n;       /* written by the parent into page 0 */
    const P1 = 0x5555555555555555n;       /* ... and into its sibling, page 1 */
    const C0 = 0xa0a0a0a0a0a0a0a0n;       /* the child's values */
    const C1 = 0xb1b1b1b1b1b1b1b1n;
    check(map(g, 0, VA, SIZE, RW) === 0, 'map one 2 MiB chunk RW');
    check(setCmd(g, 0, 0) === 0, 'parent: mode 0 writes page 0');
    let run = g.run();
    check(run.code === 0 && run.out === '0000000000000000 1122334455667788\n',
        'parent writes page 0 through the inline path');
    check(apiStore(g, 0, VA + 4096n, P1) === 0, 'parent writes sibling page 1');
    const frames0 = stat(g, 23);
    const copies0 = stat(g, 7);
    const p0 = translate(g, 0, VA);
    const p1 = translate(g, 0, VA + 4096n);

    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    check(stat(g, 23) === frames0 && stat(g, 7) === copies0,
        'fork allocated no frame and copied no page');
    check(translate(g, 1, VA).pfn === p0.pfn
        && translate(g, 1, VA + 4096n).pfn === p1.pfn,
        'both siblings are shared COW in the child');

    check(switchTo(g, 1) === 0, 'switch to the child');
    /* Leave a live C-TLB entry for page 0 while it is still COW. */
    check(apiLoad(g, 1, VA).value === P0, 'child reads the shared page 0');
    check(stat(g, 7) === copies0, 'that read did not copy');
    /* The child's own stack/.data pages are COW too, and the first lifted run
     * copies them.  Warm them with read-only runs so the measured counters
     * describe the two test pages alone. */
    for (let i = 0; i < 4; i++) {
        const before = stat(g, 7);
        check(setCmd(g, 1, 18) === 0, 'child: mode 18 (window warm-up)');
        check(g.run().code === 0, 'child window warm-up run');
        if (stat(g, 7) === before) break;
    }
    const warm = stat(g, 7);
    const warmFrames = stat(g, 23);
    check(setCmd(g, 1, 27) === 0, 'child: mode 27 writes page 0 then page 1');
    run = g.run();
    check(run.code === 0
        && run.out === `${P0.toString(16).padStart(16, '0')} `
            + `${P1.toString(16).padStart(16, '0')} `
            + `${C0.toString(16).padStart(16, '0')} `
            + `${C1.toString(16).padStart(16, '0')}\n`,
        `child sees both shared values, then its own copies (${JSON.stringify(run.out)})`);
    check(stat(g, 7) === warm + 2,
        `exactly one frame copy per written page (${stat(g, 7) - warm})`);
    check(stat(g, 23) === warmFrames + 2,
        `exactly two frames allocated (${stat(g, 23) - warmFrames})`);
    const cp0 = translate(g, 1, VA);
    const cp1 = translate(g, 1, VA + 4096n);
    check(cp0.pfn !== p0.pfn && cp1.pfn !== p1.pfn,
        'each written page got its own frame');
    check(cp0.pfn !== cp1.pfn, 'the two copies are distinct frames');
    /* The C-TLB path, immediately after the copy: a stale entry for page 0
     * would still name the shared frame. */
    check(apiLoad(g, 1, VA).value === C0, 'child reads its own page 0 copy');
    check(apiLoad(g, 1, VA + 4096n).value === C1,
        'child reads its own page 1 copy');

    check(switchTo(g, 0) === 0, 'switch back to the parent');
    check(apiLoad(g, 0, VA).value === P0 && apiLoad(g, 0, VA + 4096n).value === P1,
        'the parent still sees both of its values');
    check(translate(g, 0, VA).pfn === p0.pfn
        && translate(g, 0, VA + 4096n).pfn === p1.pfn,
        'the parent still owns the original frames');
    check(stat(g, 7) === warm + 2, 'the parent did not copy anything');
}

/* Item 6, the scope half: a COW copy retires the translations of its own page
 * and of its own 2 MiB chunk, and nothing else.  The C block TLB makes that
 * observable without timing: after the copy, a page of the copied chunk that
 * nobody has touched has to be re-walked (its block entry describes the old,
 * uniform, shared chunk), while a page of a *different* chunk is still served
 * by its block entry.  A pid-wide invalidation fails the second half; no
 * invalidation at all fails the first. */
async function testCowChunkScope() {
    console.log('\n== COW scope: one page and one 2 MiB chunk, not the whole pid');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    const CH_B = VA + SIZE;               /* a second, distinct 2 MiB chunk */
    const P0 = 0x1122334455667788n;
    const P9 = 0x9999999999999999n;
    const QB0 = 0x7777777777777777n;
    const C0 = 0xc0c0c0c0c0c0c0c0n;
    check(map(g, 0, VA, SIZE, RW) === 0, 'map chunk A (2 MiB, holds the CMD page)');
    check(map(g, 0, CH_B, SIZE, RW) === 0, 'map chunk B (2 MiB, adjacent)');
    check(apiStore(g, 0, VA, P0) === 0, 'parent writes A page 0');
    check(apiStore(g, 0, VA + 9n * 4096n, P9) === 0, 'parent writes A page 9');
    check(apiStore(g, 0, CH_B, QB0) === 0, 'parent writes B page 0');
    /* Bootstrap the default windows before the fork so the child inherits
     * them (the fixture is not run in this test, so `translate` is enough). */
    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    check(switchTo(g, 1) === 0, 'switch to the child');

    /* First touches promote both chunks to block entries for the child. */
    const f0 = stat(g, 23);
    check(apiLoad(g, 1, VA).value === P0, 'child reads A page 0');
    check(apiLoad(g, 1, CH_B).value === QB0, 'child reads B page 0');
    e.x64_mmu_stats_reset();
    check(apiLoad(g, 1, VA + 9n * 4096n).value === P9,
        'child reads A page 9 (untouched, block entry)');
    check(stat(g, 30) >= 1 && stat(g, 6) === 0,
        `A's block entry served the read (blk=${stat(g, 30)} walks=${stat(g, 6)})`);
    e.x64_mmu_stats_reset();
    check(apiLoad(g, 1, CH_B + 9n * 4096n).value === 0n, 'child reads B page 9');
    check(stat(g, 30) >= 1 && stat(g, 6) === 0,
        `B's block entry served the read (blk=${stat(g, 30)} walks=${stat(g, 6)})`);

    /* A COW copy of A page 0. */
    const copies0 = stat(g, 7);
    check(apiStore(g, 1, VA, C0) === 0, 'child COWs A page 0');
    check(stat(g, 7) === copies0 + 1, 'exactly one copy');
    check(stat(g, 23) === f0 + 1, 'exactly one new frame');
    check(apiLoad(g, 1, VA).value === C0, 'the child reads its own copy back');
    const copiesAfterCow = stat(g, 7);

    /* Chunk A is no longer uniform: its block entry must be gone. */
    e.x64_mmu_stats_reset();
    check(apiLoad(g, 1, VA + 10n * 4096n).value === 0n,
        'child reads A page 10 (untouched)');
    check(stat(g, 30) === 0 && stat(g, 6) >= 1,
        `A's block entry was retired by the copy (blk=${stat(g, 30)} walks=${stat(g, 6)})`);
    /* Chunk B was not touched by the copy: its block entry must survive.  This
     * is what a pid-wide invalidation costs, and the reason the COW path no
     * longer does one. */
    e.x64_mmu_stats_reset();
    check(apiLoad(g, 1, CH_B + 10n * 4096n).value === 0n, 'child reads B page 10');
    check(stat(g, 30) >= 1 && stat(g, 6) === 0,
        `B's block entry survived the copy (blk=${stat(g, 30)} walks=${stat(g, 6)})`);

    /* The parent is untouched. */
    check(apiLoad(g, 0, VA).value === P0 && apiLoad(g, 0, VA + 9n * 4096n).value === P9,
        'the parent still sees its own chunk A values');
    /* The stats_reset calls above zero the counters, so compare against the
     * value sampled right after the copy: nothing else may have copied. */
    check(stat(g, 7) === 0 && copiesAfterCow === copies0 + 1,
        'the parent copied nothing');
}

/* Item 6: fork no longer clears the inline read tags, because arming COW keeps
 * every read translation true (same frame, same read permission) and only
 * revokes the write ones.  This checks both halves: the retained read entry
 * still yields the parent's value, and the dropped write entry means the
 * parent's first write after the fork really copies. */
async function testForkKeepsReadEntries() {
    console.log('\n== fork: read entries survive, write entries do not');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    const P0 = 0x1122334455667788n;
    check(map(g, 0, VA, SIZE, RW) === 0, 'map one 2 MiB chunk RW');
    check(setCmd(g, 0, 0) === 0, 'parent: mode 0 writes page 0');
    check(g.run().code === 0, 'parent warm-up run');
    check(setCmd(g, 0, 1) === 0, 'parent: mode 1 reads page 0 back');
    let run = g.run();
    check(run.code === 0 && run.out === `${P0.toString(16).padStart(16, '0')}\n`,
        'the parent page 0 read is warm');
    const pfn0 = translate(g, 0, VA).pfn;
    check(fork(g, 0, 1) === 0, 'fork parent -> child');
    check(stat(g, 7) === 0, 'fork copied no page');
    /* Parent: its page 0 is COW now, so the read entry must still be usable
     * (it names the same frame) and the write must not be. */
    check(setCmd(g, 0, 1) === 0, 'parent: mode 1 reads page 0 after the fork');
    run = g.run();
    check(run.code === 0 && run.out === `${P0.toString(16).padStart(16, '0')}\n`,
        `the parent still reads its value after the fork (${JSON.stringify(run.out)})`);
    for (let i = 0; i < 4; i++) {
        const before = stat(g, 7);
        check(setCmd(g, 0, 1) === 0, 'parent: mode 1 (window warm-up)');
        check(g.run().code === 0, 'parent window warm-up run');
        if (stat(g, 7) === before) break;
    }
    const copiesWarm = stat(g, 7);
    check(setCmd(g, 0, 5) === 0, 'parent: mode 5 COW-writes page 0');
    run = g.run();
    check(run.code === 0
        && run.out === `${P0.toString(16).padStart(16, '0')} deadbeefcafebabe\n`,
        `the parent write saw the shared value then its own (${JSON.stringify(run.out)})`);
    check(stat(g, 7) === copiesWarm + 1,
        `the parent's first write still copied (no stale writable entry, `
        + `${stat(g, 7) - copiesWarm})`);
    check(translate(g, 0, VA).pfn !== pfn0, 'the parent got its own frame');
    check(apiLoad(g, 1, VA).value === P0,
        'the child still sees the shared (unmodified) frame');
}

/* Two processes map the same VA to different frames and hold live 2 MiB block
 * entries at the same time.  The (chunk,pid,generation) tag must keep them
 * apart: each process reads its own value, and both hits are inline. */
async function testInlineL2CrossPid() {
    console.log('\n== inline L2: two pids, same VA, different PA');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SIZE = 2n * 1024n * 1024n;
    const A = 0xaaaaaaaaaaaaaaaan;
    const B = 0xbbbbbbbbbbbbbbbbn;
    check(map(g, 0, VA, SIZE, RW) === 0,
        'map pid0 2 MiB RW (CMD page included)');
    /* Bootstrap the default image/stack windows before fork so the child
     * inherits them (the same reason testLiftedIsolation runs pid0 first). */
    check(setCmd(g, 0, 0) === 0, 'set pid0 mode 0');
    check(g.run().code === 0, 'pid0 warm-up run bootstraps its windows');
    check(apiStore(g, 0, VA, A) === 0, 'pid0 writes A');
    check(fork(g, 0, 1) === 0, 'fork pid0 -> pid1 (windows inherited)');
    check(unmap(g, 1, VA, SIZE) === 0, 'drop pid1 inherited block');
    check(map(g, 1, VA, SIZE, RW) === 0, 'map pid1 a fresh block at the same VA');
    check(apiStore(g, 1, VA, B) === 0, 'pid1 writes B');
    const p0 = translate(g, 0, VA);
    const p1 = translate(g, 1, VA);
    check(p0 !== null && p1 !== null && p0.pfn !== p1.pfn,
        'same VA holds different frames in the two processes');

    /* pid1's block entry came straight from map(); run it first. */
    check(switchTo(g, 1) === 0 && setCmd(g, 1, 1) === 0, 'switch to pid1, mode 1');
    let run = g.run();
    check(run.code === 0 && run.out === 'bbbbbbbbbbbbbbbb\n',
        `pid1 reads its own block value (${JSON.stringify(run)})`);
    /* pid0's entry was retired by fork; this run walks and refills it. */
    check(switchTo(g, 0) === 0 && setCmd(g, 0, 1) === 0, 'switch to pid0, mode 1');
    run = g.run();
    check(run.code === 0 && run.out === 'aaaaaaaaaaaaaaaa\n',
        `pid0 reads its own block value (${JSON.stringify(run.out)})`);

    /* Both blocks are resident now.  Alternate without touching either one:
     * every read must be an inline L2 hit and must return the right frame. */
    e.x64_mmu_stats_reset();
    check(switchTo(g, 1) === 0, 'switch back to pid1');
    run = g.run();
    const pid1Hit = run.code === 0 && run.out === 'bbbbbbbbbbbbbbbb\n';
    check(pid1Hit, 'pid1 still reads B (no cross-pid hit)');
    check(switchTo(g, 0) === 0, 'switch back to pid0');
    run = g.run();
    check(run.code === 0 && run.out === 'aaaaaaaaaaaaaaaa\n',
        'pid0 still reads A (no cross-pid hit)');
    check(stat(g, 32) >= 2,
        `both cross-pid reads were inline L2 hits (${stat(g, 32)})`);
}

async function testDefaultWindows() {
    console.log('\n== lifted fixture: default windows work in MMU mode');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, CMD, 4096n, RW);
    setCmd(g, 0, 10);
    const run = g.run();
    check(run.code === 0
        && run.out === '1122334455667788 8877665544332211 0123456789abcdef\n',
        `image .data and stack accesses work (${JSON.stringify(run.out)})`);
    const hello = await loadGuest(`${dir}/hello-mmu.wasm`);
    const h = hello.run();
    check(h.code === 0 && h.out === 'hello from c6 x64 frontend\n',
        'ordinary lifted hello runs in MMU mode');
}

function windowCount(g) {
    return Number(g.ex.x64_mmu_window_count());
}

/* One emitted window row (item 3): base, power-of-two span, mapped bytes and
 * kind.  Read through the runtime API rather than the wasm globals so the same
 * check works for a native build.  The row lands at scratch+768, clear of the
 * offsets translate/store/fetch use. */
function windowAt(g, i) {
    const at = g.scratch() + 768;
    if (Number(g.ex.x64_mmu_window_get(BigInt(i), at)) !== 0) return null;
    const dv = new DataView(g.state.mem.buffer);
    return {
        base: dv.getBigUint64(at, true),
        span: dv.getBigUint64(at + 8, true),
        data: dv.getBigUint64(at + 16, true),
        kind: Number(dv.getBigUint64(at + 24, true)),
    };
}

/* The item-3 window layout: the base is the data base (the ELF base for the
 * image, the machine.c6 constant for the rest), the span is the power-of-two
 * window that holds it, and the data is what the bootstrap maps.  Every row
 * here keeps its guard page *inside* its span (span >= data + 4 KiB), and no
 * two rows' data ranges overlap -- the heap's stops one page below RT_BASE on
 * purpose, because dem_find() resolves by data range and a heap row covering
 * 0x06000000 would swallow the rt window.  The guard modes in
 * tests/fixtures/mmu_sw.c address these numbers; if the layout moves, this
 * table fails first. */
const WANT_WINDOWS = [
    { name: 'image', base: 0x00400000n, span: null, data: null, kind: 1 },
    { name: 'stack', base: 0x7fffff010000n, span: 0x1000000n, data: 0x801000n, kind: 2 },
    { name: 'heap', base: 0x04000000n, span: 0x2000000n, data: 0x1fff000n, kind: 2 },
    { name: 'mmap', base: 0x80000000n, span: 0x8000000n, data: 0x7fff000n, kind: 3 },
    { name: 'rt', base: 0x06000000n, span: 0x20000n, data: 0x10000n, kind: 2 },
];

async function testWindowTable() {
    console.log('\n== item 3: power-of-two windows with a guard page inside each');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    check(Number(g.ex.x64_mmu_bootstrap()) === 0,
        'x64_mmu_bootstrap maps the window data and accepts the table');
    check(Number(g.ex.x64_mmu_window_check()) === 0,
        'x64_mmu_window_check accepts every emitted window');
    const n = windowCount(g);
    check(n === WANT_WINDOWS.length,
        `the fixture emits ${n} windows (image, stack, heap, mmap, rt)`);
    const rows = [];
    for (let i = 0; i < n; i++)
        rows.push(windowAt(g, i));

    let geomOk = true;
    let guardOk = true;
    for (const w of rows) {
        const winBase = w.base & ~(w.span - 1n);
        const mapped = (w.data + 4095n) & ~4095n;
        if (!(w.span > 4096n && (w.span & (w.span - 1n)) === 0n
              && (w.base & 0xfffn) === 0n && w.data > 0n
              && winBase <= w.base && w.base + mapped <= winBase + w.span))
            geomOk = false;
        /* one whole unmapped page above the data, still inside the window */
        if (!(winBase + w.span >= w.base + mapped + 4096n))
            guardOk = false;
    }
    check(geomOk, 'every window: power-of-two span, page-aligned base, data inside');
    check(guardOk, 'every window: at least one unmapped guard page below its span end');

    for (let i = 0; i < Math.min(n, WANT_WINDOWS.length); i++) {
        const want = WANT_WINDOWS[i];
        const got = rows[i];
        const same = got.base === want.base && got.kind === want.kind
            && (want.span === null || got.span === want.span)
            && (want.data === null || got.data === want.data);
        check(same, `${want.name} window is base 0x${want.base.toString(16)}`
            + (want.span === null ? '' : `, span 0x${want.span.toString(16)}`)
            + `, data 0x${want.data === null ? got.data.toString(16) : want.data.toString(16)}`
            + ` (got 0x${got.base.toString(16)}/0x${got.span.toString(16)}/0x${got.data.toString(16)})`);
    }

    /* The guard byte of every window is unmapped through the API too, and the
     * last mapped byte still works: this is the one-byte-past property with no
     * guest involved, so a failure names the window. */
    for (let i = 0; i < rows.length; i++) {
        const w = rows[i];
        const guard = w.base + ((w.data + 4095n) & ~4095n);
        const r = apiLoad(g, 0, guard);
        check(r.rc === -1 && g.fault().type === 1,
            `${WANT_WINDOWS[i].name} guard page 0x${guard.toString(16)} is unmapped`);
        if (w.kind === 3)
            continue;   /* the mmap window is sys_mmap's, see testWindowGuards */
        check(apiLoad(g, 0, guard - 8n).rc === 0,
            `${WANT_WINDOWS[i].name} last mapped byte is readable`);
        check(apiLoad(g, 0, w.base).rc === 0,
            `${WANT_WINDOWS[i].name} first data byte is readable`);
    }
    /* The stack's window base is 64 KiB below its data; that slack is unmapped
     * as well, so an under-run below the stack window traps too. */
    const stackWinBase = rows[1].base & ~(rows[1].span - 1n);
    check(stackWinBase === 0x7fffff000000n && stackWinBase < rows[1].base,
        `stack window starts 0x${(rows[1].base - stackWinBase).toString(16)} below the data`);
    check(apiLoad(g, 0, stackWinBase).rc === -1 && g.fault().type === 1,
        'the slack below the stack window base is unmapped');
}

/* Item 1's layout rule, enforced where the caller can see it: a host map into
 * a kind-1/2 window's data range is refused with X64_MMU_ERR_WINDOW (-2).  The
 * bootstrap owns those PTEs, so before this check a mapping there was either
 * silently replaced by a demand marker (leaking its frame) or -- for a request
 * of a whole 2 MiB chunk -- installed as a huge entry that dem_seed() could not
 * seed, which failed the bootstrap and turned the emitted _start into a
 * reason-3 trap at address 0.  The ranges are read back from the emitted table,
 * so this test follows the layout instead of repeating it. */
async function testWindowMapRefused() {
    console.log('\n== item 1: a map inside a demand window is refused');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    const rows = [];
    for (let i = 0; i < windowCount(g); i++) rows.push(windowAt(g, i));
    const IMAGE = 0, HEAP = 2, MMAP = 3, RT = 4;
    check(rows.length > RT, `the fixture emits the five-row window table (got ${rows.length})`);
    const REFUSED = -2;   /* X64_MMU_ERR_WINDOW, wasm/x64_mmu.c */
    const hex = (v) => `0x${v.toString(16)}`;
    check(map(g, 0, rows[HEAP].base, 4096n, RW) === REFUSED,
        `a 4 KiB map at the heap window base (${hex(rows[HEAP].base)}) is refused`);
    /* The request that used to break the bootstrap: one whole 2 MiB chunk. */
    check(map(g, 0, rows[HEAP].base, 2n * 1024n * 1024n, RW) === REFUSED,
        'a 2 MiB map inside the heap window is refused (no huge chunk to demote)');
    check(map(g, 0, rows[RT].base, 4096n, RW) === REFUSED,
        `a map at the rt window base (${hex(rows[RT].base)}) is refused`);
    check(map(g, 0, rows[IMAGE].base, 4096n, RW) === REFUSED,
        `a map at the image window base (${hex(rows[IMAGE].base)}) is refused`);
    /* Nothing was half-installed: the bootstrap still seeds every window and
     * the heap is still a demand window afterwards. */
    check(Number(g.ex.x64_mmu_bootstrap()) === 0,
        'x64_mmu_bootstrap still succeeds after the refused maps');
    check(translate(g, 0, rows[HEAP].base) === null
        && apiLoad(g, 0, rows[HEAP].base).rc === 0,
        'the heap window is still a demand window after the refusals');
    /* The other two answers stay what they were: a range outside every row is a
     * plain mapping, and the kind-3 mmap window is sys_mmap's to map. */
    check(map(g, 0, 0x30000000n, 4096n, RW) === 0,
        'a map outside every window still succeeds');
    check(map(g, 0, rows[MMAP].base, 4096n, RW) === 0,
        `a map in the mmap window (${hex(rows[MMAP].base)}, kind 3) still succeeds`);
    /* The refusal is pid 0's: only the bootstrap's own address space is seeded.
     * Another pid has no window PTEs (it either forked the markers, which the
     * overlap check answers, or has no address space at all), so mapping the
     * same range there stays legal -- the item-1 per-pid plain test does it. */
    check(map(g, 1, rows[IMAGE].base, 4096n, RW) === 0,
        'another pid may still map the image window range (it has no seeded window)');
}

/* Item 3's guard pages through real lifted guest accesses (modes 20-24 of
 * tests/fixtures/mmu_sw.c), not the API: the trap record must name the guard
 * address, because that is what a window overrun used to turn into a silent
 * alias. */
async function testWindowGuards() {
    console.log('\n== item 3: guard pages and the mmap bump limit, in the lifted guest');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    g.ex.x64_mmu_init();
    map(g, 0, CMD, 4096n, RW);
    check(setCmd(g, 0, 10) === 0, 'set mode 10 (default-window smoke)');
    check(g.run().code === 0, 'warm-up run bootstraps the windows');

    const trapAt = (mode, want, label) => {
        check(setCmd(g, 0, mode) === 0, `set ${label} mode ${mode}`);
        const r = g.run();
        check(r.code === 134 && /bad guest address/.test(r.err),
            `${label}: guest access traps (code ${r.code}, err ${JSON.stringify(r.err.trim())})`);
        check(g.fault().type === 1 && g.fault().vaddr === want,
            `${label}: unmapped fault at 0x${want.toString(16)}`
            + ` (got type ${g.fault().type} at 0x${g.fault().vaddr.toString(16)})`);
        return r;
    };

    trapAt(22, 0x05fff000n, 'heap guard');            /* HEAP_BASE + heap data */
    trapAt(23, 0x06010000n, 'rt guard');              /* RT_BASE + RT_SIZE */

    /* The stack pad: the 4 KiB above the initial top is mapped (the
     * LF_STACK_PAD contract), and STACK_SIZE + 4096 + 16 past the stack base
     * is the first byte of the guard. */
    check(setCmd(g, 0, 24) === 0, 'set stack pad mode 24');
    let r = g.run();
    check(r.out === 'pad-ok\n',
        `stack pad reads work above the initial top (${JSON.stringify(r.out)})`);
    check(r.code === 134 && /bad guest address/.test(r.err),
        `stack guard: STACK_SIZE+4096+16 traps (code ${r.code})`);
    check(g.fault().type === 1 && g.fault().vaddr === 0x7fffff811010n,
        `stack guard: fault at 0x7fffff811010 (got 0x${g.fault().vaddr.toString(16)})`);

    /* mmap guard: a fresh instance allocates the whole usable window and then
     * touches its guard page. */
    const m = await loadGuest(`${dir}/mmu-all.wasm`);
    m.ex.x64_mmu_init();
    map(m, 0, CMD, 4096n, RW);
    check(setCmd(m, 0, 21) === 0, 'set mmap guard mode 21');
    r = m.run();
    check(r.out === '7766554433221100 last-ok\n',
        `mmap guard: the last mapped bytes are usable (${JSON.stringify(r.out)})`);
    check(r.code === 134 && /bad guest address/.test(r.err),
        `mmap guard: one byte past the window data traps (code ${r.code})`);
    check(m.fault().type === 1 && m.fault().vaddr === 0x87fff000n,
        `mmap guard: fault at MMAP_BASE + usable (got 0x${m.fault().vaddr.toString(16)})`);

    /* mmap bump accounting: one page more than the whole window cannot fit
     * (the window gives up its top page to the guard), the full usable window
     * maps at MMAP_BASE, and one more page is -ENOMEM instead of wrapping past
     * the window.  The window is 128 MiB, small enough to map for real; the
     * numbers come from tests/fixtures/mmu_sw.c's WIN_MMAP_* (machine.c6
     * soft_mmu_mmap_size). */
    const a = await loadGuest(`${dir}/mmu-all.wasm`);
    a.ex.x64_mmu_init();
    map(a, 0, CMD, 4096n, RW);
    check(setCmd(a, 0, 20) === 0, 'set mmap accounting mode 20');
    r = a.run();
    const ENOMEM = 'fffffffffffffff4';   /* -12 */
    check(r.code === 0
        && r.out === `${ENOMEM} 0000000080000000 ${ENOMEM}\n`,
        `mmap bump: >window -ENOMEM, usable -> MMAP_BASE, +1 page -ENOMEM`
        + ` (${JSON.stringify(r.out)})`);
    check(apiLoad(a, 0, 0x87ffe000n).rc === 0,
        'the last page of the usable mmap window is mapped');
    check(apiLoad(a, 0, 0x87fff000n).rc === -1 && a.fault().type === 1,
        'the guard page past the last mapping is unmapped');
    check(apiLoad(a, 0, 0x88000000n).rc === -1 && a.fault().type === 1,
        'the first byte past the mmap window span is unmapped too');
    check(apiLoad(a, 0, 0x06000000n).rc === 0,
        'the rt window is still mapped on its own, below the mmap window');
}

function medianTime(g, setup, runs = 3) {
    const times = [];
    for (let i = 0; i < runs; i++) {
        setup();
        const t0 = performance.now();
        const r = g.run();
        const dt = performance.now() - t0;
        if (r.code !== 0) throw new Error(`benchmark run exited ${r.code}: ${r.err}`);
        times.push(dt);
    }
    times.sort((a, b) => a - b);
    return times[Math.floor(times.length / 2)];
}

/* Repeated runs of the same loop, sorted, so the report can carry p50/p95
 * instead of a single number.  Each run is a whole fixture execution (the loop
 * plus _start), so the distribution includes the harness's own noise -- which
 * is what a reader comparing two builds cares about. */
function sampleTimes(g, setup, runs = 9) {
    const times = [];
    for (let i = 0; i < runs; i++) {
        setup();
        const t0 = performance.now();
        const r = g.run();
        const dt = performance.now() - t0;
        if (r.code !== 0) throw new Error(`benchmark run exited ${r.code}: ${r.err}`);
        times.push(dt);
    }
    times.sort((a, b) => a - b);
    return times;
}

function pct(times, p) {
    if (times.length === 0) return 0;
    const i = Math.min(times.length - 1, Math.floor((times.length - 1) * p));
    return times[i];
}


/* ------------------------------------------------------------------ */
/* Item 1: the lazy bootstrap and the plain fast path                 */
/* ------------------------------------------------------------------ */
/* The fixture layout this section addresses.  Like WANT_WINDOWS above, these
 * are the numbers the emitted window table must produce; the first checks
 * derive them from the table, so a layout change fails here with a name. */
const DATA_SENTINEL = 0x1122334455667788n;  /* g_data in tests/fixtures/mmu_sw.c */
const G_DATA_VA = 0x0000000000403060n;      /* its address in mmu-all.native */
const HEAP_LAST_PAGE = 0x00000000043ff000n; /* a page in the heap window (the
                                             * plain window's last page); the
                                             * soft window reaches 0x05fff000 */
const STACK_LAST_WORD = 0x00007fffff80fff8n;/* last 8 bytes of the stack window */

async function testItem1LazyWindows() {
    console.log('\n== item 1: demand windows (lazy bootstrap, first-touch frames)');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    check(stat(g, 23) === 0, 'x64_mmu_init hands out no frame');
    check(Number(e.x64_mmu_bootstrap()) === 0,
        'x64_mmu_bootstrap accepts the window table');
    /* The whole point of item 1: bootstrap used to map image + stack + heap +
     * rt eagerly, which cost a hello process 3092 frames / 12.66 MB. */
    check(stat(g, 23) === 0,
        `bootstrap gives out no frame (${stat(g, 23)}; was 3092 / 12.66 MB)`);
    check(stat(g, 47) === 0, 'no demand page materialized yet');
    check(Number(e.x64_mmu_plain_state(0)) === 0,
        'pid0 starts on the checked page-table path');
    const img = windowAt(g, 0);
    check(img !== null && img.kind === 1, 'window 0 is the main image (kind 1)');
    const imgLen = (img.data + 4095n) & ~4095n;
    const imgPages = Number(imgLen / 4096n);
    check(imgLen === 0x4000n, `the fixture image is ${imgPages} pages (${imgLen})`);

    /* Demand-zero: the heap window's last page has no frame, reads as zero, and
     * keeps what is written to it.  translate() is the "is there a frame yet"
     * probe: a demand page is mapped but has no translation to report. */
    check(translate(g, 0, HEAP_LAST_PAGE) === null,
        'a never-touched heap page has no translation yet');
    let r = apiLoad(g, 0, HEAP_LAST_PAGE);
    check(r.rc === 0 && r.value === 0n,
        `its first read is zero (${r.value.toString(16)})`);
    check(stat(g, 23) === 1,
        `the first touch allocated exactly one frame (${stat(g, 23)})`);
    check(stat(g, 47) === 1,
        `the demand counter recorded it (${stat(g, 47)})`);
    check(translate(g, 0, HEAP_LAST_PAGE) !== null,
        'the touched page has a translation now');
    check(apiStore(g, 0, HEAP_LAST_PAGE, 0xfeedface0badf00dn) === 0,
        'a write lands on the demand-zero page');
    check(apiLoad(g, 0, HEAP_LAST_PAGE).value === 0xfeedface0badf00dn,
        'and reads back');
    check(stat(g, 23) === 1, 'the page kept its one frame');

    /* The stack window is demand-zero too (the M3 initial stack is written
     * through the same hook, which is what keeps a first-touch zero frame from
     * losing data: the bytes are stored after the frame exists). */
    check(translate(g, 0, STACK_LAST_WORD) === null,
        'a never-touched stack page has no translation yet');
    check(apiLoad(g, 0, STACK_LAST_WORD).value === 0n,
        'the stack window first touch is zero');
    check(stat(g, 23) === 2, 'one more frame for the stack page');

    /* The image is the one window materialized as a whole contiguous run, which
     * is exactly what the plain fast path addresses.  It happens once. */
    check(stat(g, 23) === 2, 'no image frame before the first image touch');
    check(apiLoad(g, 0, img.base).rc === 0, 'the first image touch resolves');
    check(stat(g, 23) === 2 + imgPages,
        `the image materialized as one run of ${imgPages} pages (${stat(g, 23)} frames)`);
    check(Number(e.x64_mmu_plain_state(0)) === 1,
        'the contiguous run arms the plain fast path');
    check(Number(e.x64_mmu_plain_addr(0)) !== 0,
        'and publishes an arena base for it');
    check(apiLoad(g, 0, img.base).rc === 0 && stat(g, 23) === 2 + imgPages,
        'a second image touch allocates nothing (the run is remembered)');
    check(apiLoad(g, 0, img.base + imgLen).rc === -1 && g.fault().type === 1,
        'the guard page past the image data still traps');

    /* A mprotect on the plain window must retire the plain path, and the PTE
     * must then be the authority: a write to the page that used to be reachable
     * through the shortcut faults instead of landing. */
    check(protect(g, 0, img.base, 4096n, PROT_READ) === 0,
        'mprotect the first image page read-only');
    check(Number(e.x64_mmu_plain_state(0)) === 0,
        'the mprotect retired the plain path');
    check(apiStore(g, 0, img.base, 1n) === -1 && g.fault().type === 2,
        'a write to the former plain page is a protection fault (PTE backstop)');
    check(apiLoad(g, 0, img.base).rc === 0,
        'a read of it still works');
    check(protect(g, 0, img.base, 4096n, RW | PROT_EXEC) === 0,
        'restore the bootstrap protection');
    check(Number(e.x64_mmu_plain_state(0)) === 1,
        'restoring it brings the plain path back');
    check(unmap(g, 0, img.base + imgLen - 4096n, 4096n) === 0,
        'unmap the last image page');
    check(Number(e.x64_mmu_plain_state(0)) === 0,
        'the munmap retired the plain path');
    check(apiLoad(g, 0, img.base + imgLen - 4096n).rc === -1,
        'the unmapped image page faults instead of coming back as demand zero');

    /* A demand page carries its protection in the marker, so mprotect on a page
     * nobody has touched neither allocates a frame nor loses the protection. */
    const m = await loadGuest(`${dir}/mmu-all.wasm`);
    m.ex.x64_mmu_init();
    check(Number(m.ex.x64_mmu_bootstrap()) === 0, 'second instance bootstraps');
    check(protect(m, 0, HEAP_LAST_PAGE, 4096n, PROT_READ) === 0,
        'mprotect a never-touched demand page to read-only');
    check(stat(m, 23) === 0,
        'mprotect of a demand page allocates no frame (the marker carries the prot)');
    check(apiStore(m, 0, HEAP_LAST_PAGE, 1n) === -1 && m.fault().type === 2,
        'a write to it faults before it is materialized');
    check(apiLoad(m, 0, HEAP_LAST_PAGE).rc === 0 && stat(m, 23) === 1,
        'the read materializes it with the protection mprotect asked for');
    check(apiStore(m, 0, HEAP_LAST_PAGE, 1n) === -1 && m.fault().type === 2,
        'a write to it still faults after materialization');
    check(apiLoad(m, 0, HEAP_LAST_PAGE).value === 0n, 'and its content is zero');

    /* The plain flag is per pid.  pid 0 is plain (its image is the contiguous
     * run); pid 1 mapping the same range read-write is not, because its window
     * is not the image run -- and neither pid's accesses can reach the other's
     * frames. */
    const two = await loadGuest(`${dir}/mmu-all.wasm`);
    two.ex.x64_mmu_init();
    check(Number(two.ex.x64_mmu_bootstrap()) === 0, 'third instance bootstraps');
    check(apiLoad(two, 0, img.base).rc === 0, 'materialize pid0 image');
    check(Number(two.ex.x64_mmu_plain_state(0)) === 1, 'pid0 is plain');
    check(map(two, 1, img.base, imgLen, RW) === 0,
        'pid1 maps the same range read-write');
    check(Number(two.ex.x64_mmu_plain_state(1)) === 0,
        'pid1 is on the checked path (its window is not the image run)');
    check(Number(two.ex.x64_mmu_plain_state(0)) === 1,
        'pid0 is still plain: the flag is per pid, never global');
    check(apiStore(two, 1, img.base, 0xaaaabbbbccccddddn) === 0,
        'pid1 writes its own frame at img.base');
    check(apiLoad(two, 0, img.base).value === 0n,
        "pid0's image page is untouched (the test mappings are separate frames)");

    /* A hello run is what the frame budget is about, and only the emitted probe
     * can take the plain branch -- so this half needs a real guest. */
    const h = await loadGuest(`${dir}/hello-mmu.wasm`);
    h.ex.x64_mmu_init();
    const r1 = h.run();
    check(r1.code === 0 && r1.out === 'hello from c6 x64 frontend\n',
        'hello runs in MMU mode');
    const helloFrames = stat(h, 23);
    check(helloFrames > 0 && helloFrames < 64,
        `a hello run materializes ${helloFrames} frames (< 64; was 3092)`);
    check(Number(h.ex.x64_mmu_plain_state(0)) === 1,
        'hello ends on the plain path');
    check(stat(h, 48) > 0, 'the plain path was published at least once');

    /* Only the emitted probe can take the plain branch, and only an L1 miss
     * reaches it: a warm image page is served by the inline L1 (the loader's
     * first store filled it through the helper).  So drive a fixture that does
     * static loads and stores of a .data global -- mode 10 -- once warm, then
     * with the inline TLB turned off so every access is an L1 miss. */
    const p = await loadGuest(`${dir}/mmu-all.wasm`);
    p.ex.x64_mmu_init();
    check(map(p, 0, CMD, 4096n, RW) === 0, 'map the command page');
    check(setCmd(p, 0, 10) === 0, 'set mode 10 (.data global + stack value)');
    /* The mode writes g_data, so a second run sees its own value. */
    const want10 = '1122334455667788 8877665544332211 0123456789abcdef\n';
    const again10 = '8877665544332211 8877665544332211 0123456789abcdef\n';
    const p1 = p.run();
    check(p1.code === 0 && p1.out === want10, 'mode 10 run');
    check(Number(p.ex.x64_mmu_plain_state(0)) === 1,
        'its .data page made the image window plain');
    check(stat(p, 45) === 0,
        `the warm L1 serves that page (${stat(p, 45)} plain hits)`);
    p.ex.x64_mmu_stats_reset();
    p.ex.x64_mmu_set_tlb_enabled(0n);
    const p2 = p.run();
    check(p2.code === 0 && p2.out === again10,
        'mode 10 still runs with the inline TLB off');
    check(stat(p, 45) > 0,
        `the plain block served ${stat(p, 45)} .data accesses with an empty L1`);
    check(Number(p.ex.x64_mmu_plain_state(0)) === 1,
        'the plain path is still armed after that run');
    p.ex.x64_mmu_set_tlb_enabled(1n);
    check(fork(p, 0, 1) === 0, 'fork that process');
    check(Number(p.ex.x64_mmu_plain_state(0)) === 0,
        "fork retires the parent's plain path (every writable leaf is COW)");
    p.ex.x64_mmu_stats_reset();
    const p3 = p.run();
    check(p3.code === 0 && p3.out === again10,
        'it still runs after the fork (COW copies the writes)');
    check(stat(p, 45) === 0,
        `the checked path took over after the fork (${stat(p, 45)} plain hits)`);
}

async function benchmark() {
    console.log('\n== benchmark: inline L1+L2 vs L1-only vs default window path');
    const N = 1000000;
    const baseDir = baselineDir || dir;
    const hotDefault = await loadGuest(`${dir}/bench-hot-default.wasm`);
    const hotMmu = await loadGuest(`${dir}/bench-hot-mmu.wasm`);
    const coldDefault = await loadGuest(`${dir}/bench-cold-default.wasm`);
    const coldMmu = await loadGuest(`${dir}/bench-cold-mmu.wasm`);
    const hotBase = baselineDir
        ? await loadGuest(`${baseDir}/bench-hot-mmu.wasm`) : hotMmu;
    const coldBase = baselineDir
        ? await loadGuest(`${baseDir}/bench-cold-mmu.wasm`) : coldMmu;
    const wideMmu = await loadGuest(`${dir}/bench-wide-mmu.wasm`);
    const wideBase = baselineDir
        ? await loadGuest(`${baseDir}/bench-wide-mmu.wasm`) : wideMmu;

    hotMmu.ex.x64_mmu_init();
    map(hotMmu, 0, CMD, 4096n, RW);
    setCmd(hotMmu, 0, 6);
    coldMmu.ex.x64_mmu_init();
    map(coldMmu, 0, CMD, 4096n, RW);
    setCmd(coldMmu, 0, 7);
    for (const g of [hotBase, coldBase]) {
        if (g === hotMmu || g === coldMmu) continue;
        g.ex.x64_mmu_init();
        map(g, 0, CMD, 4096n, RW);
        setCmd(g, 0, g === hotBase ? 6 : 7);
    }
    const WIDE = 0x0000000030000000n;   /* the bench fixtures' MMU_TEST_VA */
    const WIDE_SIZE = 8n * 1024n * 1024n;
    const WIDE_N = 204800;
    for (const g of [wideMmu, wideBase]) {
        g.ex.x64_mmu_init();
        map(g, 0, WIDE, WIDE_SIZE, RW);
    }
    /* The 4096-set capacity rows, and their `--baseline` counterparts so the
     * before/after pair is measured in one process (the counter checks in
     * testInlineL1Capacity are the pass criteria; these are the wall times). */
    const opt = async (p) => {
        try {
            return await loadGuest(p);
        } catch {
            return null;
        }
    };
    const wide4096 = await opt(`${dir}/bench-wide4096-mmu.wasm`);
    const conflict = await opt(`${dir}/bench-conflict-mmu.wasm`);
    const wide4096Base = wide4096 && baselineDir
        ? await opt(`${baseDir}/bench-wide4096-mmu.wasm`) : wide4096;
    const conflictBase = conflict && baselineDir
        ? await opt(`${baseDir}/bench-conflict-mmu.wasm`) : conflict;
    for (const [g, size] of [[wide4096, 16n], [wide4096Base, 16n],
        [conflict, 32n], [conflictBase, 32n]]) {
        if (!g) continue;
        g.ex.x64_mmu_init();
        map(g, 0, WIDE, size * 1024n * 1024n, RW);
    }

    const hotDefaultT = sampleTimes(hotDefault, () => {});
    const hotMmuT = sampleTimes(hotMmu, () => {});
    const hotBaseT = sampleTimes(hotBase, () => {});
    const coldDefaultT = sampleTimes(coldDefault, () => {});
    const coldMmuT = sampleTimes(coldMmu, () => {});
    const coldBaseT = sampleTimes(coldBase, () => {});
    /* The wide fixture writes its 2048 pages on every run; that fixed cost is
     * identical for both builds, so the ns/access figure uses the read count. */
    const wideMmuT = sampleTimes(wideMmu, () => {});
    const wideBaseT = sampleTimes(wideBase, () => {});
    const wide4096T = wide4096 ? sampleTimes(wide4096, () => {}) : null;
    const wide4096BaseT = wide4096Base ? sampleTimes(wide4096Base, () => {}) : null;
    const conflictT = conflict ? sampleTimes(conflict, () => {}) : null;
    const conflictBaseT = conflictBase ? sampleTimes(conflictBase, () => {}) : null;

    const ns = (ms, n = N) => (ms * 1e6 / n).toFixed(2);
    const line = (name, t, n = N) =>
        `${name}: p50 ${ns(pct(t, 0.5), n)} ns/access, `
        + `p95 ${ns(pct(t, 0.95), n)} ns/access `
        + `(${pct(t, 0.5).toFixed(2)} ms/run, ${t.length} runs)`;
    console.log(line('direct hot (8 pages)', hotDefaultT));
    console.log(line('L1-only W2 hot (8 pages)', hotBaseT));
    console.log(line('L1+L2 inline hot (8 pages)', hotMmuT));
    console.log(line('direct cold (1024 pages)', coldDefaultT));
    console.log(line('L1-only W2 cold (1024 pages)', coldBaseT));
    console.log(line('L1+L2 inline cold (1024 pages)', coldMmuT));
    console.log(line('L1-only W2 wide (8 MiB / 2048 pages)', wideBaseT, WIDE_N));
    console.log(line('L1+L2 inline wide (8 MiB / 2048 pages)', wideMmuT, WIDE_N));
    if (wide4096BaseT && wide4096Base !== wide4096)
        console.log(line('L1 before wide4096 (16 MiB / 4096 pages)', wide4096BaseT, WIDE_N));
    if (wide4096T)
        console.log(line('L1+L2 inline wide4096 (16 MiB / 4096 pages)', wide4096T, WIDE_N));
    if (conflictBaseT && conflictBase !== conflict)
        console.log(line('L1 before conflict (32 MiB / 8192 pages)', conflictBaseT, WIDE_N));
    if (conflictT)
        console.log(line('L1+L2 inline conflict (32 MiB / 8192 pages)', conflictT, WIDE_N));
    const tlbLine = (name, g, n = N) =>
        `${name}: L2_hits=${stat(g, 32)} helper_misses=${stat(g, 5)} `
        + `walks=${stat(g, 6)} C_blk_hits=${stat(g, 30)} `
        + `L1_hits~=${n * 9 - stat(g, 32) - stat(g, 5)}`;
    console.log(tlbLine('L1+L2 hot ', hotMmu));
    console.log(tlbLine('L1+L2 cold', coldMmu));
    console.log(tlbLine('L1+L2 wide', wideMmu, WIDE_N));
    console.log(tlbLine('L1-only wide', wideBase, WIDE_N));
    if (wide4096) console.log(tlbLine('L1+L2 wide4096', wide4096, WIDE_N));
    if (conflict) console.log(tlbLine('L1+L2 conflict', conflict, WIDE_N));

    /* mprotect through the lifted syscall path. */
    const mpDefault = await loadGuest(`${dir}/bench-mprotect-default.wasm`);
    const mpMmu = await loadGuest(`${dir}/bench-mprotect-mmu.wasm`);
    mpMmu.ex.x64_mmu_init();
    map(mpMmu, 0, CMD, 4096n, RW);
    setCmd(mpMmu, 0, 8);
    const mpN = 20000;
    const mpD = medianTime(mpDefault, () => {});
    const mpM = medianTime(mpMmu, () => {});
    let mpBaseM = null;
    if (baselineDir) {
        const mpMmuBase = await opt(`${baseDir}/bench-mprotect-mmu.wasm`);
        if (mpMmuBase && mpMmuBase !== mpMmu) {
            mpMmuBase.ex.x64_mmu_init();
            map(mpMmuBase, 0, CMD, 4096n, RW);
            setCmd(mpMmuBase, 0, 8);
            mpBaseM = medianTime(mpMmuBase, () => {});
        }
    }
    if (mpBaseM !== null)
        console.log(`mprotect MMU (before): ${(mpBaseM * 1e6 / mpN).toFixed(0)} ns/op`);
    console.log(`mprotect direct: ${(mpD * 1e6 / mpN).toFixed(0)} ns/op`);
    console.log(`mprotect MMU: ${(mpM * 1e6 / mpN).toFixed(0)} ns/op`);

    /* COW: 64 pages shared, then one write per page in the child.  Measure a
     * no-fork run of the same fixture as the fixture-startup baseline so the
     * reported number is the COW cost, not _start's image load. */
    function cowSetup(withFork) {
        return async () => {
            const g = await loadGuest(`${dir}/mmu-all.wasm`);
            g.ex.x64_mmu_init();
            for (let i = 0; i < 64; i++)
                map(g, 0, VA + BigInt(i) * 4096n, 4096n, RW);
            map(g, 0, CMD, 4096n, RW);
            setCmd(g, 0, 1);
            g.run(); /* bootstrap image/stack and touch the first page */
            /* One read-only run pays the process's own window COWs (stack and
             * .data), which are not what this benchmark is about, so the
             * measured run copies exactly the 64 test pages. */
            if (withFork) {
                fork(g, 0, 1);
                switchTo(g, 1);
                setCmd(g, 1, 1);
                g.run();
                setCmd(g, 1, 9);
            } else {
                setCmd(g, 0, 1);
                g.run();
                setCmd(g, 0, 9);
            }
            return g;
        };
    }
    const cowBaseGuest = await cowSetup(false)();
    const tBase = performance.now();
    const baseRun = cowBaseGuest.run();
    const cowBaseMs = performance.now() - tBase;
    const cowGuest = await cowSetup(true)();
    const t0 = performance.now();
    const cr = cowGuest.run();
    const cowMs = performance.now() - t0;
    check(baseRun.code === 0 && cr.code === 0
        && /^100000000000003f$/.test(cr.out.trim()),
        'COW benchmark wrote 64 private pages');
    console.log(`COW write-64 baseline: ${(cowBaseMs * 1e6).toFixed(0)} ns total`);
    console.log(`COW write-64 forked: ${(cowMs * 1e6).toFixed(0)} ns total`);
    console.log(`COW per page: ${(Math.max(0, cowMs - cowBaseMs) * 1e6 / 64).toFixed(0)} ns/page`);
    /* The timing is a two-run delta and drifts ±25 % on this machine, so assert
     * the counters: every one of the 64 pages is copied exactly once, and a
     * copy allocates exactly one frame.  (A couple of the process's own window
     * pages may still be armed COW from the fork, hence the small ceiling.) */
    const cowCopies = stat(cowGuest, 7) - stat(cowBaseGuest, 7);
    const cowFrames = stat(cowGuest, 23) - stat(cowBaseGuest, 23);
    check(cowCopies >= 64 && cowCopies <= 68,
        `COW benchmark copied one frame per page (${cowCopies} copies for 64 pages)`);
    check(cowFrames === cowCopies,
        `each COW copy allocated exactly one frame (${cowFrames} frames)`);
    console.log(`COW copies=${cowCopies} extra frames=${cowFrames}`);
    console.log(`MMU cold stats: tlb_hits=${stat(coldMmu, 4)} tlb_misses=${stat(coldMmu, 5)} walks=${stat(coldMmu, 6)}`);
}

/* The range engine: one four-level walk per 2 MiB instead of one per 4 KiB
 * page, 64 KiB block summaries that let an idempotent mprotect skip 16 PTEs at
 * a time, and the level-2 2 MiB block TLB. */
async function testRangeEngine() {
    console.log('\n== range engine: 2 MiB chunks, 64 KiB block summaries, block TLB');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    /* This section is the page-granular engine: 512 PTEs per chunk, 32 block
     * summaries, one level-2 entry.  Item 4's huge chunks (testHugeChunks
     * below) cover the same operations with one entry per chunk, so the switch
     * keeps both paths tested instead of letting the huge path hide the PTE
     * one. */
    setHuge(g, 0);

    const VAB = 0x0000000080000000n;   /* 2 MiB aligned, outside every window */
    const SIZE = 2n * 1024n * 1024n;   /* 512 pages: exactly one leaf chunk */
    const PAGES = 512;

    check(map(g, 0, VAB, SIZE, RW) === 0, 'map 2 MiB (512 pages) in one call');
    check(stat(g, 20) === 32, `map published ${stat(g, 20)} uniform 64 KiB blocks`);

    /* First touch of every page: the whole chunk is one level-2 entry, so not
     * one of the 512 first touches needs a page walk. */
    e.x64_mmu_stats_reset();
    let bad = 0;
    for (let i = 0; i < PAGES; i++)
        if (apiStore(g, 0, VAB + BigInt(i) * 4096n, BigInt(i) + 1n) !== 0)
            bad++;
    check(bad === 0, 'wrote one word into each of the 512 pages');
    check(stat(g, 30) === PAGES,
        `level-2 block TLB served ${stat(g, 30)} of ${PAGES} first touches`);
    check(stat(g, 6) === 0, `zero page walks for ${PAGES} first touches`);

    /* A whole-chunk mprotect is uniform: 32 blocks rewritten wholesale. */
    const protBefore = stat(g, 14);
    check(protect(g, 0, VAB, SIZE, PROT_READ) === 0, 'mprotect 2 MiB to R in one call');
    check(stat(g, 14) - protBefore === PAGES,
        `mprotect rewrote ${stat(g, 14) - protBefore} PTEs`);
    const skip0 = stat(g, 19);
    check(protect(g, 0, VAB, SIZE, PROT_READ) === 0, 'identical mprotect again');
    check(stat(g, 14) === protBefore + PAGES, 'identical mprotect changed no PTE');
    check(stat(g, 19) - skip0 === 32,
        `identical mprotect skipped ${stat(g, 19) - skip0} uniform blocks`);

    /* Making one page differ must retire exactly that block's summary. */
    check(protect(g, 0, VAB, 4096n, RW) === 0, 'mprotect one page back to RW');
    const skip1 = stat(g, 19);
    check(protect(g, 0, VAB, SIZE, PROT_READ) === 0, 'mprotect whole chunk to R again');
    check(stat(g, 19) - skip1 === 31,
        `only the mixed block was re-examined (${stat(g, 19) - skip1} skipped)`);

    /* Bulk unmap in one call. */
    const unmapBefore = stat(g, 13);
    check(unmap(g, 0, VAB, SIZE) === 0, 'unmap 2 MiB in one call');
    check(stat(g, 13) - unmapBefore === PAGES, 'bulk unmap released 512 pages');
    check(translate(g, 0, VAB) === null, 'translate after bulk unmap fails');
    check(unmap(g, 0, VAB, SIZE) === -1, 'unmap of an unmapped range -> -1');

    /* ---- no capacity limits -------------------------------------- */
    console.log('\n== no capacity limits: processes, arena, TLB');
    e.x64_mmu_init();

    /* 32 MiB of arena in one mapping, far beyond any fixed pool. */
    const BIG = 0x0000000100000000n;   /* 4 GiB VA, 2 MiB aligned */
    const BIGPAGES = 8192;
    const BIGSIZE = BigInt(BIGPAGES) * 4096n;
    check(map(g, 0, BIG, BIGSIZE, RW) === 0, 'map 32 MiB (8192 pages) in one call');
    check(apiStore(g, 0, BIG, 0x1234n) === 0
        && apiStore(g, 0, BIG + BIGSIZE - 8n, 0x5678n) === 0,
        'write the first and last page of the 32 MiB mapping');
    check(apiLoad(g, 0, BIG).value === 0x1234n
        && apiLoad(g, 0, BIG + BIGSIZE - 8n).value === 0x5678n,
        'read both back');
    check(stat(g, 23) >= BIGPAGES, `arena handed out ${stat(g, 23)} frames`);

    /* A 4096-page working set: the level-1 TLB has to grow to hold it, and once
     * it has, the whole loop must be served without a miss or a walk.  Two
     * warm-up passes -- the table grows when a fill evicts a live entry, which
     * is what a pass over a set larger than the table does on every page. */
    const setsBefore = stat(g, 22);
    for (let round = 0; round < 2; round++)
        for (let i = 0; i < 4096; i++)
            apiLoad(g, 0, BIG + BigInt(i) * 4096n);
    const setsAfter = stat(g, 22);
    check(setsAfter >= 1024,
        `level-1 TLB grew from ${setsBefore} to ${setsAfter} sets for 4096 pages`);
    e.x64_mmu_stats_reset();
    for (let i = 0; i < 4096; i++)
        apiLoad(g, 0, BIG + BigInt(i) * 4096n);
    console.log(`TLB 4096-page loop: ${stat(g, 4)} hits, ${stat(g, 5)} misses, `
        + `${stat(g, 6)} walks, ${stat(g, 30)} block hits`);
    check(stat(g, 5) <= 64, `4096-page loop after growth: ${stat(g, 5)} misses`);
    check(stat(g, 6) === 0, 'no page walk for any of the 4096 pages');

    /* 200 processes, each with its own address space. */
    let okAll = true;
    for (let pid = 0; pid < 200; pid++) {
        if (map(g, pid, VAB, 4096n, RW) !== 0)
            okAll = false;
        if (apiStore(g, pid, VAB, BigInt(pid) + 1n) !== 0)
            okAll = false;
    }
    check(okAll, 'mapped and wrote one page in each of 200 processes');
    check(stat(g, 24) === 200, `process table holds ${stat(g, 24)} address spaces`);
    let mism = 0;
    for (let pid = 0; pid < 200; pid++)
        if (apiLoad(g, pid, VAB).value !== BigInt(pid) + 1n)
            mism++;
    check(mism === 0, 'every one of the 200 processes reads its own value');
}

/* Item 4: huge 2 MiB chunks.  One level-1 entry describes 512 consecutive
 * 4 KiB frames, so map/mprotect/unmap/fork over a large mapping cost O(chunks)
 * instead of O(pages).  The granule stays 4 KiB: a write to a COW page of a
 * huge chunk demotes the chunk to a leaf table and copies exactly the page that
 * was written, leaving the siblings shared and read-only. */
async function testHugeChunks() {
    console.log('\n== item 4: huge 2 MiB chunks (one entry for 512 pages)');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();

    const VAB = 0x0000000080000000n;        /* 2 MiB aligned, outside a window */
    const CH = 2n * 1024n * 1024n;
    const BIG = 32n * 1024n * 1024n;        /* 16 chunks / 8192 pages */
    const P0 = 0x1122334455667788n;
    const P1 = 0x8877665544332211n;

    /* --- map: one entry per chunk -- and no page-table pool growth ----- */
    const pools0 = stat(g, 25);
    check(map(g, 0, VAB, BIG, RW) === 0, 'map 32 MiB (8192 pages) in one call');
    check(stat(g, 36) === 16, `16 huge entries installed (${stat(g, 36)})`);
    check(stat(g, 25) - pools0 === 3,
        `32 MiB of huge mappings cost ${stat(g, 25) - pools0} pool tables, not 19`);
    check(chunkKind(g, 0, VAB) === 2 && chunkKind(g, 0, VAB + CH) === 2,
        'the mapped chunks are huge entries, not leaf tables');
    const t0 = translate(g, 0, VAB);
    const t0b = translate(g, 0, VAB + 4096n);
    check(t0 !== null && t0b !== null && t0b.pfn === t0.pfn + 1,
        'the 512 pages of a huge chunk are consecutive frames');
    const tlast = translate(g, 0, VAB + CH - 4096n);
    check(tlast !== null && tlast.pfn === t0.pfn + 511,
        'the last page of the chunk is pfn_base + 511');
    check(apiStore(g, 0, VAB, P0) === 0 && apiLoad(g, 0, VAB).value === P0
        && apiStore(g, 0, VAB + CH - 8n, P1) === 0
        && apiLoad(g, 0, VAB + CH - 8n).value === P1,
        'first and last page of a huge chunk store and load');
    /* One value in the second half of chunk 1, written while the chunk is
     * private, so the unmap-half test below has data to preserve. */
    check(apiStore(g, 0, VAB + CH + CH - 8n, 0x1234n) === 0,
        'parent writes inside the second half of chunk 1');

    /* --- one-chunk mprotect: one entry, not 512 PTEs ------------------- */
    const hp = stat(g, 38);
    const mp = stat(g, 14);
    check(protect(g, 0, VAB, CH, PROT_READ) === 0, 'mprotect one 2 MiB chunk to R');
    check(stat(g, 38) - hp === 1 && stat(g, 14) - mp === 512,
        `one chunk-level rewrite (${stat(g, 38) - hp} entry, `
        + `${stat(g, 14) - mp} pages)`);
    check(chunkKind(g, 0, VAB) === 2, 'the chunk is still one huge entry');
    check(translate(g, 0, VAB).prot === PROT_READ, 'translate reports PROT_READ');
    check(apiStore(g, 0, VAB, 1n) === -1 && g.fault().type === 2,
        'a write to the read-only huge chunk is a protection fault');
    check(apiLoad(g, 0, VAB).value === P0, 'the trapped write did not land');
    const hs = stat(g, 42);
    check(protect(g, 0, VAB, CH, PROT_READ) === 0 && stat(g, 42) - hs === 1,
        'an identical mprotect is one chunk compare, zero PTE writes');
    check(protect(g, 0, VAB, BIG, RW) === 0, 'mprotect all 16 chunks to RW');
    check(chunkKind(g, 0, VAB + 15n * CH) === 2, 'a 32 MiB mprotect kept every chunk huge');

    /* --- fork: 16 entries, no PTE walk, no frame copy ------------------ */
    const hf = stat(g, 40);
    const frames = stat(g, 23);
    const splits = stat(g, 41);
    check(fork(g, 0, 1) === 0, 'fork the 32 MiB space');
    check(stat(g, 40) - hf === 16,
        `fork copied ${stat(g, 40) - hf} chunk entries, not 8192 PTEs`);
    check(stat(g, 41) === splits, 'fork demoted nothing');
    check(stat(g, 23) === frames, 'fork allocated no frame');
    const pfn0 = translate(g, 0, VAB).pfn;
    check(Number(e.x64_mmu_frame_refcount(pfn0)) === 2,
        'every frame of a huge chunk gained exactly one owner');
    check(translate(g, 1, VAB).pfn === pfn0, 'both sides still share the frames');
    check(chunkKind(g, 1, VAB) === 2, 'the child inherits the huge entry');

    /* --- split on write: exactly one 4 KiB copy ------------------------ */
    const copies = stat(g, 7);
    check(apiStore(g, 1, VAB + 3n * 4096n, P1) === 0, 'child writes page 3');
    check(stat(g, 41) - splits === 1, 'the child chunk was demoted exactly once');
    check(stat(g, 7) - copies === 1,
        `exactly one COW copy (${stat(g, 7) - copies})`);
    check(stat(g, 23) === frames + 1, 'the split allocated one frame');
    check(chunkKind(g, 1, VAB) === 1, 'the child chunk is a leaf table now');
    check(chunkKind(g, 0, VAB) === 2, 'the parent chunk is still one huge entry');
    check(apiLoad(g, 0, VAB + 3n * 4096n).value === 0n, 'the parent page is unchanged');
    check(apiLoad(g, 1, VAB + 3n * 4096n).value === P1, 'the child sees its value');
    const psib = translate(g, 0, VAB + 4n * 4096n).pfn;
    const csib = translate(g, 1, VAB + 4n * 4096n).pfn;
    check(psib === csib, 'the sibling page is still shared after the split');
    check(translate(g, 1, VAB + 4n * 4096n).prot === PROT_READ,
        'the demoted sibling stays read-only');
    check(apiStore(g, 1, VAB + 4n * 4096n, P0) === 0 && stat(g, 7) - copies === 2,
        'the sibling copies on its own first write');
    check(translate(g, 1, VAB + CH - 4096n).pfn ===
        translate(g, 0, VAB + CH - 4096n).pfn,
        'the untouched pages of the demoted chunk still share their frames');

    /* --- unmap half a chunk: demote instead of corrupting --------------- */
    const unmaps = stat(g, 39);
    check(unmap(g, 0, VAB + CH, CH / 2n) === 0, 'unmap the first half of chunk 1');
    check(stat(g, 41) - splits === 2,
        `a partial unmap demoted the chunk (${stat(g, 41) - splits} demotions)`);
    check(chunkKind(g, 0, VAB + CH) === 1,
        'the chunk is a leaf table now, not a corrupt huge entry');
    check(translate(g, 0, VAB + CH) === null, 'the unmapped half is gone');
    check(translate(g, 0, VAB + CH + CH / 2n) !== null, 'the second half is mapped');
    check(apiLoad(g, 0, VAB + CH + CH - 8n).value === 0x1234n,
        'the surviving half kept its data');
    check(translate(g, 1, VAB + CH + CH - 8n) !== null
        && chunkKind(g, 1, VAB + CH) === 2,
        'the child still owns its huge entry for that chunk');
    const shared = translate(g, 1, VAB + CH + CH - 8n).pfn;
    check(Number(e.x64_mmu_frame_refcount(shared)) === 2,
        `the surviving frames kept both owners (refcount `
        + `${e.x64_mmu_frame_refcount(shared)})`);
    check(apiLoad(g, 1, VAB + CH + CH - 8n).value === 0x1234n,
        'the child sees the value it shared');

    /* --- whole-chunk unmap of a huge entry ----------------------------- */
    check(unmap(g, 1, VAB + CH, CH) === 0, 'unmap the child\'s whole chunk in one call');
    check(stat(g, 39) - unmaps === 1, 'the whole-chunk unmap was one entry');
    check(chunkKind(g, 1, VAB + CH) === 0, 'the huge entry was released');
    check(Number(e.x64_mmu_frame_refcount(shared)) === 1,
        'the released half dropped one owner, it did not free a shared frame');
    check(apiLoad(g, 0, VAB + CH + CH - 8n).value === 0x1234n,
        'the parent still reads the frame the child released');

    /* --- the huge and the page-granular engine agree -------------------- */
    const g2 = await loadGuest(`${dir}/mmu-all.wasm`);
    g2.ex.x64_mmu_init();
    setHuge(g2, 1);
    const p1 = stat(g2, 25);
    check(map(g2, 0, VAB, CH, RW) === 0 && chunkKind(g2, 0, VAB) === 2,
        'a 2 MiB chunk maps as one huge entry');
    check(stat(g2, 25) - p1 === 3, `huge chunk costs ${stat(g2, 25) - p1} tables`);
    setHuge(g2, 0);
    check(map(g2, 0, VAB + CH, CH, RW) === 0 && chunkKind(g2, 0, VAB + CH) === 1,
        'with huge mapping off the same request is a leaf table');
    check(stat(g2, 25) - p1 === 4, `leaf chunk costs ${stat(g2, 25) - p1} tables`);
    check(translate(g2, 0, VAB + CH + 5n * 4096n).pfn ===
        translate(g2, 0, VAB + 5n * 4096n).pfn + 512,
        'both chunk shapes map the same consecutive frames');
    check(protect(g2, 0, VAB + CH, CH, PROT_READ) === 0
        && chunkKind(g2, 0, VAB + CH) === 1,
        'a page-granular chunk stays a leaf table under mprotect');
    check(apiStore(g2, 0, VAB + CH, 1n) === -1 && g2.fault().type === 2,
        'the page-granular chunk is read-only too');
}

/* The same split-on-write, through the lifted inline probe instead of the API:
 * the child writes page 0 and page 1 of a huge COW chunk, so the first write
 * demotes the chunk and the second finds a leaf PTE -- both through the
 * emitted probe, which must not have kept a stale 2 MiB block translation. */
async function testHugeLifted() {
    console.log('\n== item 4: huge chunk split-on-write through the lifted probe');
    const g = await loadGuest(`${dir}/mmu-huge-mmu.wasm`);
    const e = g.ex;
    const VAH = 0x0000000040000000n;        /* the fixture's MMU_TEST_VA */
    const CMD2 = 0x0000000040200000n;       /* its own command page, next chunk */
    e.x64_mmu_init();
    check(map(g, 0, CMD2, 4096n, RW) === 0, 'map the command page');
    check(map(g, 0, VAH, 2n * 1024n * 1024n, RW) === 0, 'map one 2 MiB chunk huge');
    check(chunkKind(g, 0, VAH) === 2, 'the lifted fixture maps a huge chunk');
    /* The parent's first run bootstraps pid 0's windows (the child inherits
     * them through the fork) and only *reads* page 0, so nothing is armed COW
     * by it. */
    check(setCmdAt(g, 0, CMD2, 1) === 0 && g.run().code === 0,
        'parent read-only warm-up run');
    check(apiStore(g, 0, VAH, 0n) === 0 && apiStore(g, 0, VAH + 4096n, 0n) === 0,
        'zero both test pages so the COW values are visible');
    const frames = stat(g, 23);
    const splits = stat(g, 41);
    check(fork(g, 0, 1) === 0, 'fork the huge chunk');
    check(stat(g, 41) === splits && stat(g, 23) === frames,
        'fork demoted nothing and copied no frame');
    check(switchTo(g, 1) === 0, 'switch to the child');
    /* The child's own stack/.data pages are COW too and its first lifted runs
     * copy them; warm those with read-only runs so the counters below describe
     * the two test pages alone (the same idiom as testCowSiblingPages). */
    for (let i = 0; i < 4; i++) {
        const before = stat(g, 7);
        check(setCmdAt(g, 1, CMD2, 18) === 0, 'child: mode 18 (window warm-up)');
        check(g.run().code === 0, 'child window warm-up run');
        if (stat(g, 7) === before) break;
    }
    check(chunkKind(g, 1, VAH) === 2, 'the warm-up only read, the chunk is still huge');
    const copies = stat(g, 7);
    const framesWarm = stat(g, 23);
    check(setCmdAt(g, 1, CMD2, 27) === 0, 'child: mode 27 writes page 0 then page 1');
    /* mode 27: reads page 0, writes it, reads page 1, writes it, prints all
     * four values.  Both writes go through the emitted load/store path. */
    const run = g.run();
    check(run.code === 0
        && run.out === '0000000000000000 0000000000000000 '
            + 'a0a0a0a0a0a0a0a0 b1b1b1b1b1b1b1b1\n',
        `the child sees the shared zeros, then its own writes `
        + `(${JSON.stringify(run.out)})`);
    check(stat(g, 41) - splits === 1, 'the first lifted write demoted the chunk');
    check(stat(g, 7) - copies === 2,
        `each lifted write copied one page (${stat(g, 7) - copies})`);
    check(stat(g, 23) - framesWarm === 2, 'two frames allocated');
    check(apiLoad(g, 1, VAH).value === 0xa0a0a0a0a0a0a0a0n
        && apiLoad(g, 1, VAH + 4096n).value === 0xb1b1b1b1b1b1b1b1n,
        'the child reads its own copies back');
    check(switchTo(g, 0) === 0, 'switch back to the parent');
    check(apiLoad(g, 0, VAH).value === 0n && apiLoad(g, 0, VAH + 4096n).value === 0n,
        'the parent still sees the shared zeros');
    check(chunkKind(g, 0, VAH) === 2, 'the parent chunk is still one huge entry');
}

/* Item 5: the per-leaf present/writable/COW bitsets.  They must be an *exact*
 * mirror of the 512 PTEs after every operation -- a wrong present bit would let
 * unmap pass its preflight and put a frame it never mapped -- and they are what
 * lets the range preflight answer 64 pages per word and fork skip a read-only
 * block instead of walking it. */
async function testBitsets() {
    console.log('\n== item 5: permission bitsets stay equal to the PTEs');
    const VAB = 0x0000000080000000n;        /* 2 MiB aligned, one chunk */
    const CH = 2n * 1024n * 1024n;

    /* ---- agreement after every mutating operation --------------------- */
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const agree = (guest, pid, what) => check(
        Number(guest.ex.x64_mmu_bits_agree(pid)) === 0,
        `bits==PTE after ${what}`);
    setHuge(g, 0);                          /* the PTE engine has them too */
    agree(g, 0, 'init');
    check(map(g, 0, VAB, CH, PROT_READ) === 0, 'map 2 MiB read-only');
    agree(g, 0, 'map 2 MiB R');
    check(protect(g, 0, VAB, CH, RW) === 0, 'mprotect the chunk RW');
    agree(g, 0, 'mprotect RW');
    check(protect(g, 0, VAB + 4096n, 4096n, PROT_READ) === 0, 'mprotect one page back to R');
    agree(g, 0, 'mixed 64 KiB block mprotect');
    check(protect(g, 0, VAB, CH, RW) === 0, 'mprotect the chunk RW again');
    agree(g, 0, 'mprotect RW again');
    check(fork(g, 0, 1) === 0, 'fork the chunk');
    agree(g, 0, 'fork (parent)');
    agree(g, 1, 'fork (child)');
    check(apiStore(g, 1, VAB + 5n * 4096n, 0x1234n) === 0, 'child COW write');
    agree(g, 0, 'COW copy (parent)');
    agree(g, 1, 'COW copy (child)');
    check(unmap(g, 0, VAB, CH / 2n) === 0, 'unmap half the chunk');
    agree(g, 0, 'unmap half');
    check(unmap(g, 1, VAB, CH) === 0, 'unmap the child chunk');
    agree(g, 1, 'unmap the whole chunk');
    check(unmap(g, 0, VAB + CH / 2n, CH / 2n) === 0, 'unmap the remaining half');
    agree(g, 0, 'unmap the rest');

    /* ---- fork skips blocks that are entirely read-only ---------------- */
    const g2 = await loadGuest(`${dir}/mmu-all.wasm`);
    g2.ex.x64_mmu_init();
    setHuge(g2, 0);
    check(map(g2, 0, VAB, CH, PROT_READ) === 0, 'map 2 MiB read-only (fork skip)');
    let skips = stat(g2, 44);
    check(fork(g2, 0, 1) === 0, 'fork the read-only chunk');
    check(stat(g2, 44) - skips === 32,
        `fork skipped ${stat(g2, 44) - skips} of 32 read-only 64 KiB blocks`);
    agree(g2, 0, 'the skipping fork (parent)');
    agree(g2, 1, 'the skipping fork (child)');
    /* One page that becomes *privately* writable puts its 64-page word back on
     * the per-page path; the other seven words still skip.  (mprotect first:
     * the page is still read-only, and the COW rule arms it rather than making
     * it plainly writable, because the frame is shared with pid 1.) */
    check(protect(g2, 0, VAB, 4096n, RW) === 0, 'mprotect page 0 RW (COW-armed)');
    agree(g2, 0, 'the COW-arming mprotect');
    check(apiStore(g2, 0, VAB, 0x42n) === 0,
        'parent takes a private copy of page 0 (COW write)');
    agree(g2, 0, 'the COW write');
    skips = stat(g2, 44);
    check(fork(g2, 0, 2) === 0, 'fork again with one writable page');
    check(stat(g2, 44) - skips === 28,
        `only the 7 read-only words skipped (${stat(g2, 44) - skips} blocks)`);
    agree(g2, 0, 'the second fork (parent)');
    agree(g2, 2, 'the second fork (child)');

    /* ---- mixed chunk presence ----------------------------------------- */
    const g3 = await loadGuest(`${dir}/mmu-all.wasm`);
    g3.ex.x64_mmu_init();
    setHuge(g3, 0);
    check(map(g3, 0, VAB, 4096n, RW) === 0, 'map one page of a 2 MiB chunk');
    check(protect(g3, 0, VAB, CH, PROT_READ) === -1,
        'mprotect the whole chunk -> -1 while pages are missing');
    agree(g3, 0, 'the rejected mprotect');
    check(map(g3, 0, VAB + 4096n, CH - 4096n, RW) === 0, 'map the rest of the chunk');
    check(protect(g3, 0, VAB, CH, PROT_READ) === 0,
        'the now-complete chunk protects in one call');
    agree(g3, 0, 'the mixed-presence map and mprotect');
    check(map(g3, 0, VAB, CH, RW) === -1,
        'an overlapping map is refused (any-present from the bitset)');
    check(unmap(g3, 0, VAB + 8n * 4096n, 4096n) === 0, 'unmap one page inside the chunk');
    agree(g3, 0, 'the single-page unmap');
    check(protect(g3, 0, VAB, CH, RW) === -1,
        'the hole makes the range no longer all present');

    /* ---- huge chunks and bitsets together ----------------------------- */
    const g4 = await loadGuest(`${dir}/mmu-all.wasm`);
    g4.ex.x64_mmu_init();
    check(map(g4, 0, VAB, CH, RW) === 0 && chunkKind(g4, 0, VAB) === 2,
        'map one huge chunk');
    agree(g4, 0, 'a huge chunk (no leaf table to compare)');
    check(protect(g4, 0, VAB, 4096n, PROT_READ) === 0,
        'mprotect one page of the huge chunk');
    check(chunkKind(g4, 0, VAB) === 1, 'the partial mprotect demoted the chunk');
    agree(g4, 0, 'the demotion (bits filled from the huge entry)');
    check(fork(g4, 0, 1) === 0, 'fork the demoted chunk');
    agree(g4, 0, 'the fork (parent)');
    agree(g4, 1, 'the fork (child)');
    check(apiStore(g4, 1, VAB + 4096n, 0x99n) === 0, 'child COW write on the demoted chunk');
    agree(g4, 0, 'the COW copy (parent)');
    agree(g4, 1, 'the COW copy (child)');
    check(unmap(g4, 0, VAB, CH) === 0, 'unmap the demoted chunk');
    agree(g4, 0, 'the unmap');
}

/* Syscall buffers are validated through the page tables: a page the guest may
 * not write is -EFAULT (-14), not the fatal fault a guest store raises, and an
 * out-parameter on a COW page is copied for the writer only. */
async function testSyscallBuffers() {
    console.log('\n== syscall buffers: -EFAULT and COW out-parameters');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();

    const EFAULT = 0xfffffffffffffff2n;
    const allEfault = (out) => {
        const f = out.trim().split(' ');
        return f.length === 3 && f.every((v) => BigInt('0x' + v) === EFAULT);
    };

    check(map(g, 0, VA, 4096n, RW) === 0, 'map the syscall buffer page RW');
    check(map(g, 0, CMD, 4096n, RW) === 0, 'map the command page');
    setCmd(g, 0, 10);           /* smoke: bootstrap the image/stack windows */
    check(g.run().code === 0, 'bootstrap run');

    /* Positive path: a writable buffer succeeds for all three syscalls. */
    setCmd(g, 0, 12);
    let r = g.run();
    check(r.code === 0 && r.out.trim().split(' ')
        .every((v) => v === '0000000000000000'),
        `writable buffer: clock_gettime/read/arch_prctl succeed (${r.out.trim()})`);

    /* Read-only, then PROT_NONE, then unmapped: -EFAULT, never a trap. */
    check(protect(g, 0, VA, 4096n, PROT_READ) === 0, 'mprotect the buffer to R');
    r = g.run();
    check(r.code === 0 && allEfault(r.out),
        `PROT_READ buffer: all three -EFAULT (${r.out.trim()})`);

    check(protect(g, 0, VA, 4096n, PROT_NONE) === 0, 'mprotect the buffer to PROT_NONE');
    r = g.run();
    check(r.code === 0 && allEfault(r.out),
        `PROT_NONE buffer: all three -EFAULT (${r.out.trim()})`);

    check(unmap(g, 0, VA, 4096n) === 0, 'unmap the buffer page');
    r = g.run();
    check(r.code === 0 && allEfault(r.out),
        `unmapped buffer: all three -EFAULT (${r.out.trim()})`);

    /* The out-parameter path applies COW: the child's clock_gettime must write
     * into its own copy of the .data page, not the parent's. */
    check(map(g, 0, VA, 4096n, RW) === 0, 're-map the buffer page RW');
    setCmd(g, 0, 13);
    r = g.run();
    check(r.out.trim() === '1111111111111111 2222222222222222'
        + ' 0000000000000000 0000000000000000',
        `clock_gettime wrote through the out-parameter path (${r.out.trim()})`);

    setCmd(g, 0, 14);
    r = g.run();
    check(r.out.trim() === '1111111111111111 2222222222222222',
        'parent wrote the COW sentinel');
    check(fork(g, 0, 1) === 0, 'fork for the COW out-parameter test');
    check(switchTo(g, 1) === 0, 'switch to the child');
    setCmd(g, 1, 15);
    r = g.run();
    check(r.out.trim() === '0000000000000000 0000000000000000',
        `child clock_gettime wrote its own copy (${r.out.trim()})`);
    check(switchTo(g, 0) === 0, 'switch back to the parent');
    setCmd(g, 0, 16);
    r = g.run();
    check(r.out.trim() === '1111111111111111 2222222222222222',
        `parent copy still holds the sentinel (${r.out.trim()})`);
}

/* COW refcounts: fork must not copy a page, only the first write to a shared
 * page may copy it, and with two children and a parent each writer ends up with
 * exactly one private frame. */
async function testCowRefcounts() {
    console.log('\n== COW refcounts: parent and two children');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const SENTINEL = 0x0123456789abcdefn;
    /* pfn is a u32 parameter (Number); the refcount comes back as i64. */
    const refcount = (pfn) => Number(e.x64_mmu_frame_refcount(pfn));

    check(map(g, 0, VA, 4096n, RW) === 0, 'map the shared page RW');
    check(apiStore(g, 0, VA, SENTINEL) === 0, 'parent writes the sentinel');
    const pfn0 = translate(g, 0, VA).pfn;
    const frames0 = stat(g, 23);
    const copies0 = stat(g, 7);

    check(fork(g, 0, 1) === 0, 'fork child 1');
    check(fork(g, 0, 2) === 0, 'fork child 2');
    check(stat(g, 23) === frames0,
        `fork allocated no page frame (${stat(g, 23)} frames before and after)`);
    check(stat(g, 7) === copies0, 'fork copied no page');
    check(refcount(pfn0) === 3, `shared frame refcount is 3 (got ${refcount(pfn0)})`);

    /* A read in a child must not copy. */
    check(apiLoad(g, 1, VA).value === SENTINEL, 'child 1 reads the parent value');
    check(stat(g, 7) === copies0, 'child read did not copy');

    /* First write copies, second does not. */
    check(apiStore(g, 1, VA, 0x1111111111111111n) === 0, 'child 1 writes');
    const pfn1 = translate(g, 1, VA).pfn;
    check(pfn1 !== pfn0, 'child 1 first write copied the page');
    check(stat(g, 7) === copies0 + 1, 'exactly one copy so far');
    check(refcount(pfn0) === 2,
        `original frame refcount dropped to 2 (got ${refcount(pfn0)})`);
    check(refcount(pfn1) === 1, 'the copy is private');
    check(apiStore(g, 1, VA, 0x2222222222222222n) === 0, 'child 1 writes again');
    check(translate(g, 1, VA).pfn === pfn1 && stat(g, 7) === copies0 + 1,
        'second write reused the private frame');

    /* Child 2 copies on its own first write. */
    check(apiStore(g, 2, VA, 0x3333333333333333n) === 0, 'child 2 writes');
    const pfn2 = translate(g, 2, VA).pfn;
    check(pfn2 !== pfn0 && pfn2 !== pfn1, 'child 2 has its own frame');
    check(stat(g, 7) === copies0 + 2, 'two copies total');

    /* The parent still owns the original frame, now private to it. */
    check(apiLoad(g, 0, VA).value === SENTINEL, 'parent value is untouched');
    check(translate(g, 0, VA).pfn === pfn0, 'parent still maps the original frame');
    check(refcount(pfn0) === 1,
        `original frame is private to the parent (got ${refcount(pfn0)})`);
    check(apiStore(g, 0, VA, 0x4444444444444444n) === 0, 'parent writes');
    check(stat(g, 7) === copies0 + 2 && translate(g, 0, VA).pfn === pfn0,
        'parent write did not copy');
    check(apiLoad(g, 1, VA).value === 0x2222222222222222n
        && apiLoad(g, 2, VA).value === 0x3333333333333333n,
        'each child still sees its own value');
}

/* PROT_EXEC is recorded in the PTE and enforced by the API-level fetch.  It is
 * *not* enforced for lifted code, which has no fetch path at all -- see
 * docs/wasm.md 4a.2.  This checks the part that is real. */
async function testExecHonesty() {
    console.log('\n== PROT_EXEC: recorded, enforced at the fetch API');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    const VX = 0x0000000090000000n;
    const dst = g.scratch() + 512;
    const fetch = (va) => Number(e.x64_mmu_fetch(0, va, dst, 4n));

    check(map(g, 0, VX, 4096n, PROT_READ) === 0, 'map a page PROT_READ');
    check(fetch(VX) === -1 && g.fault().type === 2,
        'fetch from a non-executable page -> protection fault');
    check(protect(g, 0, VX, 4096n, PROT_READ | PROT_EXEC) === 0, 'mprotect it R|X');
    check(fetch(VX) === 0, 'fetch from an executable page succeeds');
    check(translate(g, 0, VX).prot === (PROT_READ | PROT_EXEC),
        'translate reports R|X');
    check(protect(g, 0, VX, 4096n, PROT_NONE) === 0, 'mprotect it PROT_NONE');
    check(fetch(VX) === -1 && g.fault().type === 2,
        'fetch from a PROT_NONE page -> protection fault');
    check(apiLoad(g, 0, VX).rc === -1 && g.fault().type === 2,
        'read of the same PROT_NONE page is also a protection fault');
}

/* ------------------------------------------------------------------ */
/* Runtime-owned linear memory (boundary suite)                        */
/* ------------------------------------------------------------------ */
/* The MMU's own state (inline TLB arrays, frame table, page tables, the
 * scratch/fault records) lives in the module's linear memory.  Those bytes are
 * *host* addresses: the guest VA space is a separate 64-bit space that the page
 * table translates into frames.  The tests below assert that separation from
 * the outside -- first by locating the runtime's own words in linear memory,
 * then by driving the public API and real lifted guest accesses at those exact
 * numeric addresses.
 *
 * The addresses are found by content, because the runtime does not export them:
 * a filled inline-TLB entry is `frame_linear_address | pte_flags`, the frame
 * table is a u32 array of frame addresses, and the page table holds
 * `pfn << 12 | flags`.  All of those are values the host can compute from
 * x64_mmu_translate/x64_mmu_frame_addr, so a search over linear memory
 * identifies the state exactly, and the check that follows does not depend on
 * the search being right: whatever address the search returns is a
 * runtime-owned address and must be unreachable from the guest.
 *
 * Adapted from the pad-tree suite to this tree's internals (item 2's two
 * epochs, item 1's demand markers, item 4's huge chunks, item 5's bitsets):
 *
 *   - a tag word is now `(epoch << X64_MMU_FTLB_EPOCH_SHIFT) | vpn`, not
 *     `vpn + 1`, and the read and write arrays carry *different* epochs
 *     (x64_ftlb_etag / x64_ftlb_wetag).  Both come from x64_mmu_stat 34/35, the
 *     shift and the set count from stat 50/49, so no encoding constant is
 *     hard-coded here;
 *   - the arrays are X64_MMU_FTLB_SETS entries (4096), i.e. 32768 bytes each,
 *     so the read/write pair is `SETS * 8` apart (a multiple, because the
 *     four arrays are not necessarily adjacent);
 *   - which of the pair is the *read* array is decided the same way the pad
 *     suite did it: mprotect the probe page to PROT_READ and read it again.
 *     Only the read half refills; the write tag is retired to 0 (item 6's
 *     per-page invalidation zeroes the tag, not the stale entry), so the read
 *     array is the one that still holds the tag and the read entry is the one
 *     that now holds PRESENT|READ while the write entry still holds
 *     PRESENT|READ|WRITABLE.
 *
 * If any of that changes, the identification checks fail loudly instead of
 * silently testing nothing.
 */

const PROBE_VAS = [0x0000000040a0a000n, 0x0000000040a0b000n, 0x0000000040a0c000n];

function memView(g) {
    return new DataView(g.state.mem.buffer);
}
function readLinear(g, addr, width) {
    const d = memView(g);
    return width === 8 ? d.getBigUint64(addr, true)
        : BigInt(d.getUint32(addr, true));
}
function scanU64(g, pred) {
    const big = new BigUint64Array(g.state.mem.buffer);
    const out = [];
    for (let i = 0; i < big.length; i++)
        if (pred(big[i])) out.push(i * 8);
    return out;
}
/* Byte-granular search for a 64-bit little-endian value.  Someone else's
 * buffer (the module's image window) has no alignment guarantee. */
function findBytePattern(g, value) {
    const bytes = Buffer.from(g.state.mem.buffer);
    const pat = Buffer.alloc(8);
    pat.writeBigUInt64LE(BigInt(value));
    const out = [];
    let at = bytes.indexOf(pat);
    while (at >= 0) {
        out.push(at);
        at = bytes.indexOf(pat, at + 1);
    }
    return out;
}
function scanU32Triple(g, a, b, c) {
    const u32 = new Uint32Array(g.state.mem.buffer);
    const out = [];
    for (let i = 0; i + 2 < u32.length; i++)
        if (u32[i] === a && u32[i + 1] === b && u32[i + 2] === c) out.push(i * 4);
    return out;
}
/* The inline-L1 geometry, read out of the runtime (stat 49/50) so a change to
 * X64_MMU_FTLB_SETS or the epoch shift fails the stride check below instead of
 * silently locating the wrong words. */
function ftlbGeometry(g) {
    const sets = stat(g, 49);
    const shift = BigInt(stat(g, 50));
    return { sets, shift, stride: sets * 8 };
}
/* The tag a page's entry carries in the read (write == false) or write array,
 * from the *current* published epochs. */
function tlbTag(g, vpn, write) {
    const { shift } = ftlbGeometry(g);
    return (BigInt(stat(g, write ? 35 : 34)) << shift) | BigInt(vpn);
}
/* Two arrays at the same set index are `SETS * 8` apart, so the read/write tag
 * pair differs by a multiple of the stride (1..3 arrays, whatever the layout). */
function stridePair(hits, stride) {
    for (let i = 0; i < hits.length; i++)
        for (let j = i + 1; j < hits.length; j++) {
            const d = hits[j] - hits[i];
            if (d > 0 && d % stride === 0 && d / stride <= 3) return [hits[i], hits[j], d];
        }
    return null;
}
/* Find the 8-byte words of an inline-TLB array holding frame `frame`. */
function findEntryWords(g, frame) {
    const want = BigInt(frame);
    const mask = ~0xfffn;
    return scanU64(g, (w) => (w & mask) === want && (w & 0xfffn) !== 0n);
}
/* The live frame table holds the probe pages' frames, indexed by pfn.  The
 * scan finds the three consecutive u32 words; the table base is pfn*4 bytes
 * before the first of them. */
function findFrameTables(g, pfns, frames) {
    const out = [];
    for (const t of scanU32Triple(g, frames[0], frames[1], frames[2])) {
        const base = t - pfns[0] * 4;
        if (base < 0) continue;
        const d = memView(g);
        if (pfns.every((p, k) => d.getUint32(base + p * 4, true) === frames[k]))
            out.push(base);
    }
    return out;
}
/* Leaf page tables hold `pfn << 12 | pte_flags` for consecutive VAs.  A page
 * of a huge chunk (item 4) has no PTE of its own, and a demand marker (item 1)
 * has no frame, so the probe pages have to be ordinary materialized leaf PTEs
 * for this to find anything -- which probePages() guarantees. */
function findLeafTables(g, pfns) {
    const u32 = new Uint32Array(g.state.mem.buffer);
    const out = [];
    for (let i = 0; i + 2 < u32.length; i++) {
        let ok = true;
        for (let k = 0; k < 3 && ok; k++)
            ok = (u32[i + k] >>> 12) === pfns[k] && (u32[i + k] & 0xfff) !== 0;
        if (ok) out.push(i * 4);
    }
    return out;
}

/* Map the three probe pages (if needed) and read their frames back.  Returns
 * null when the mapping cannot be established, which the caller reports as a
 * failed identification rather than an exception. */
function probePages(g, pid) {
    for (const va of PROBE_VAS) {
        if (translate(g, pid, va) === null) {
            if (map(g, pid, va, 4096n, RW) !== 0) return null;
        }
    }
    for (const va of PROBE_VAS)
        if (apiLoad(g, pid, va).rc !== 0) return null;
    const pfn = PROBE_VAS.map((va) => translate(g, pid, va).pfn);
    const frames = pfn.map((p) => Number(g.ex.x64_mmu_frame_addr(p)));
    if (frames.some((f) => f < 0)) return null;
    return { pfn, frames };
}

/* One runtime-owned address, as a test subject. */
function stateWord(label, addr, width) {
    return { label, addr, width };
}

/* The guest must not be able to resolve a linear address as a guest VA: no
 * translation, no read, no write, and the syscall-buffer range predicate says
 * no.  `phase` names the state change this run of the matrix follows. */
function checkStateUnreachable(g, pid, w, phase, live) {
    const va = BigInt(w.addr);
    const t = translate(g, pid, va);
    check(t === null, `${w.label} @0x${w.addr.toString(16)}: translate fails (${phase})`);
    let r = apiLoad(g, pid, va, BigInt(w.width));
    let f = g.fault();
    check(r.rc === -1 && f.type === 1 && f.vaddr === va,
        `${w.label}: load faults MMU_FAULT_UNMAPPED at the guest VA (${phase})`);
    r = apiStore(g, pid, va, 0xdeadbeefn, BigInt(w.width));
    f = g.fault();
    check(r === -1 && f.type === 1 && f.vaddr === va,
        `${w.label}: store faults MMU_FAULT_UNMAPPED at the guest VA (${phase})`);
    if (live) {
        const pr = Number(g.ex.x64_mmu_probe_range(va, BigInt(w.width), 0n));
        const pw = Number(g.ex.x64_mmu_probe_range(va, BigInt(w.width), 1n));
        check(pr === 0 && pw === 0,
            `${w.label}: probe_range says no read and no write (${phase})`);
    }
}

/* Run the whole matrix for one address space and phase label. */
function checkStateMatrix(g, pid, words, phase, live) {
    for (const w of words) checkStateUnreachable(g, pid, w, phase, live);
}

/* Write the 64-bit argument in the second word of the command page. */
function setArg(g, pid, value) {
    const scratch = g.scratch();
    memView(g).setBigUint64(scratch, BigInt(value), true);
    return Number(g.ex.x64_mmu_store(pid, CMD + 8n, scratch, 8n, 1n));
}

/* Shared setup for the runtime-state tests: read the bump pointer of a fresh
 * instance (== round16(__heap_base), the end of the module's static data),
 * initialise the MMU, and run the fixture once so the default image/stack
 * windows exist before anything is identified. */
async function runtimeStateGuest() {
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    const arenaBase = Number(e.x64_mmu_bytes_used());
    e.x64_mmu_init();
    check(map(g, 0, CMD, 4096n, RW) === 0, 'map the command page');
    setCmd(g, 0, 10);
    const boot = g.run();
    check(boot.code === 0, 'bootstrap run of the lifted fixture');
    return { g, arenaBase, boot };
}

/* Locate the MMU's own words in linear memory and check that they sit where the
 * design says they do.  Returns the address book the tests below use. */
function identifyRuntimeState(g, arenaBase) {
    const e = g.ex;
    const pages = probePages(g, 0);
    if (pages === null) {
        bad('the MMU probe pages could not be mapped');
        return null;
    }
    const frames = pages.frames;
    const vpn0 = Number(PROBE_VAS[0] >> 12n);
    const geom = ftlbGeometry(g);
    check(geom.sets >= 64 && (geom.sets & (geom.sets - 1)) === 0
        && geom.shift > 36n,
        `the inline L1 reports ${geom.sets} direct-mapped sets and an epoch`
        + ` shift of ${geom.shift}`);
    const readTag = tlbTag(g, vpn0, false);
    const writeTag = tlbTag(g, vpn0, true);

    const tagHits = scanU64(g, (w) => w === readTag || w === writeTag);
    const tagPair = stridePair(tagHits, geom.stride);
    check(tagPair !== null,
        `two tag arrays ${geom.stride} bytes apart hold the read/write tag of`
        + ` the probe page (0x${readTag.toString(16)}/0x${writeTag.toString(16)}:`
        + ` ${tagHits.length} words, `
        + `${tagPair ? '0x' + tagPair[0].toString(16) + '/0x' + tagPair[1].toString(16)
            + ' (' + tagPair[2] + ' bytes)' : 'not found'})`);
    const entHits = findEntryWords(g, frames[0]);
    const entPair = stridePair(entHits, geom.stride);
    check(entPair !== null,
        `two entry arrays ${geom.stride} bytes apart hold frame`
        + ` 0x${frames[0].toString(16)}`
        + ` (${entHits.length} words, `
        + `${entPair ? '0x' + entPair[0].toString(16) + '/0x' + entPair[1].toString(16) : 'not found'})`);
    if (tagPair === null || entPair === null) return null;

    /* A read-only page refills only the read half: the read array keeps its
     * tag, the write array's tag is retired to 0, the read entry becomes
     * PRESENT|READ and the stale write entry keeps PRESENT|READ|WRITABLE.
     * That is what names the four arrays. */
    check(protect(g, 0, PROBE_VAS[0], 4096n, PROT_READ) === 0,
        'mprotect the probe page to PROT_READ');
    check(apiLoad(g, 0, PROBE_VAS[0]).rc === 0, 'read the PROT_READ probe page');
    const readEntryFlags = frames[0] | 5;   /* PRESENT|READ */
    const writeEntryFlags = frames[0] | 7;  /* PRESENT|READ|WRITABLE */
    const tagHolds = [tagPair[0], tagPair[1]].map((a) => readLinear(g, a, 8));
    const tagRetired = tagHolds.filter((v) => v === 0n).length;
    check(tagHolds.filter((v) => v === readTag).length === 1
        && tagRetired === 1,
        'a read-only page refills exactly one tag array and retires the other'
        + ` (0x${tagHolds.map((v) => v.toString(16)).join(', 0x')})`);
    if (tagHolds.filter((v) => v === readTag).length !== 1) return null;
    const rtag = tagHolds[0] === readTag ? tagPair[0] : tagPair[1];
    const wtag = rtag === tagPair[0] ? tagPair[1] : tagPair[0];
    const entVals = [entPair[0], entPair[1]].map((a) => readLinear(g, a, 8));
    check(entVals.filter((v) => v === BigInt(readEntryFlags)).length === 1
        && entVals.filter((v) => v === BigInt(writeEntryFlags)).length === 1,
        'the read entry now holds PRESENT|READ while the retired write entry'
        + ' still holds PRESENT|READ|WRITABLE');
    if (entVals.filter((v) => v === BigInt(writeEntryFlags)).length !== 1) return null;
    const rent = entVals[0] === BigInt(readEntryFlags) ? entPair[0] : entPair[1];
    const went = rent === entPair[0] ? entPair[1] : entPair[0];

    check(protect(g, 0, PROBE_VAS[0], 4096n, RW) === 0,
        'restore the probe page to PROT_READ|PROT_WRITE');
    check(apiStore(g, 0, PROBE_VAS[0], 0x1234n) === 0, 'write the restored page');
    check(readLinear(g, rtag, 8) === tlbTag(g, vpn0, false)
        && readLinear(g, wtag, 8) === tlbTag(g, vpn0, true)
        && readLinear(g, rent, 8) === BigInt(writeEntryFlags)
        && readLinear(g, went, 8) === BigInt(writeEntryFlags),
        'a writable page refills both tag and both entry arrays');

    const ftabs = findFrameTables(g, pages.pfn, frames);
    check(ftabs.length >= 1,
        `frame table found at 0x${ftabs.map((a) => a.toString(16)).join(', 0x')}`);
    /* The static words that hold a frame table address: the C pointer
     * (g_frame_addr) and the exported-to-the-IR x64_mmu_frame_tab.  They are
     * u64 globals the wasm32 ABI only 4-aligns, so scan u32 halves. */
    const ftabVar = [];
    {
        const u32 = new Uint32Array(g.state.mem.buffer);
        for (let i = 0; i * 4 < arenaBase; i++)
            if (ftabs.includes(u32[i]) && !ftabVar.includes(i * 4)) ftabVar.push(i * 4);
    }
    check(ftabVar.length >= 2,
        `g_frame_addr and x64_mmu_frame_tab hold it`
        + ` (0x${ftabVar.map((a) => a.toString(16)).join(', 0x')})`);
    const leaves = findLeafTables(g, pages.pfn);
    check(leaves.length >= 1,
        `leaf page table found at 0x${leaves.map((a) => a.toString(16)).join(', 0x')}`);
    if (ftabs.length < 1 || ftabVar.length < 1 || leaves.length < 1) return null;

    const scratch = Number(e.x64_mmu_scratch_ptr());
    const fault = Number(e.x64_mmu_fault_ptr());
    const arena = Number(e.x64_mmu_bytes_used());

    const staticWords = [
        stateWord('inline-TLB read tag', rtag, 8),
        stateWord('inline-TLB write tag', wtag, 8),
        stateWord('inline-TLB read entry', rent, 8),
        stateWord('inline-TLB write entry', went, 8),
    ];
    for (const a of ftabVar) staticWords.push(stateWord('x64_mmu_frame_tab', a, 8));
    staticWords.push(stateWord('x64_mmu_scratch_ptr', scratch, 8));
    staticWords.push(stateWord('x64_mmu_fault_ptr', fault, 4));

    let below = 0;
    for (const w of staticWords)
        if (w.addr < arenaBase) below++;
    check(below === staticWords.length,
        `all ${staticWords.length} static state words are below the arena base`);
    check(ftabs[0] >= arenaBase && ftabs[0] < arena,
        'the frame table itself is a bump-allocated arena block');
    check(leaves[0] >= arenaBase && leaves[0] < arena,
        'the leaf page table is a bump-allocated arena block');
    check(frames.every((f) => f >= arenaBase && f < arena),
        'every frame the guest mapped lives in the arena, above the statics');

    console.log(`   arena base (round16 __heap_base) 0x${arenaBase.toString(16)}`);
    console.log(`   arena top  (x64_mmu_bytes_used)  0x${arena.toString(16)}`);
    console.log(`   inline TLB read  tag/entry       0x${rtag.toString(16)} / 0x${rent.toString(16)}`);
    console.log(`   inline TLB write tag/entry       0x${wtag.toString(16)} / 0x${went.toString(16)}`);
    console.log(`   frame table                      0x${ftabs[0].toString(16)}`
        + ` (pointer word 0x${ftabVar[0].toString(16)})`);
    console.log(`   leaf page table                  0x${leaves[0].toString(16)}`);
    console.log(`   scratch / fault record           0x${scratch.toString(16)} / 0x${fault.toString(16)}`);
    console.log(`   probe frames                     ${frames.map((f) => '0x' + f.toString(16)).join(' ')}`);

    return { arenaBase, arena, staticWords, ftabs, ftabVar, leaves, frames, pfn: pages.pfn,
        rtag, wtag, rent, went, scratch, fault, vpn0, geom };
}

/* The arena half of the state: the live frame table and leaf page tables, which
 * the bump allocator may move or copy as the address space changes. */
function liveArenaWords(g, id) {
    const pages = probePages(g, 0);
    if (pages === null) return { words: [], pages: null };
    const out = [];
    upTo(findFrameTables(g, pages.pfn, pages.frames), 3)
        .forEach((a) => out.push(stateWord('live frame table', a, 4)));
    upTo(findLeafTables(g, pages.pfn), 3)
        .forEach((a) => out.push(stateWord('live leaf page table', a, 4)));
    return { words: out, pages };
}
function upTo(list, n) {
    return list.length > n ? list.slice(0, n) : list;
}

/* Assertions 1 and 2: for every runtime-owned linear address, the public MMU
 * API must refuse to translate, read, write or accept it as a syscall buffer --
 * before and after each state change a guest can cause. */
async function testRuntimeStateIsolation() {
    console.log('\n== runtime state: the MMU\'s own linear memory is not guest memory');
    const { g, arenaBase } = await runtimeStateGuest();
    const e = g.ex;
    check(arenaBase > 0x100000 && (arenaBase & 0xf) === 0,
        `arena base is a plausible end of static data: 0x${arenaBase.toString(16)}`);

    const id = identifyRuntimeState(g, arenaBase);
    if (id === null) {
        bad('runtime state identification failed; the matrix cannot run');
        return;
    }

    /* A generic sweep: every page of the runtime's own linear ranges, asked for
     * as a guest VA.  The identified words are inside it; the sweep is what
     * makes the claim cover the rest of the state too. */
    const brk = Number(e.x64_mmu_bytes_used());
    const stateLo = Math.min(...id.staticWords.map((w) => w.addr)) & ~0xfff;
    check(stateLo > 0 && stateLo < arenaBase, 'the state words sit in the static data segment');

    /* The whole MMU state range -- static data above the lowest identified
     * word, and the bump arena up to its current top -- asked for as guest VAs.
     * Not one page may translate.
     *
     * One exemption has to be stated: the emitted window table can put a
     * *legitimate* guest VA inside these numbers (this fixture's image window
     * is at 0x00400000, below the statics, and the heap/rt/mmap windows are at
     * 0x04000000 and above -- see the window table).  Item 1 makes the windows
     * lazy, so an untouched window page does not even translate; but a window
     * that *is* mapped and overlaps [stateLo, brk) must be excluded by
     * construction, not by luck.  The sweep asserts the layout invariant that
     * none does, and excludes any window page defensively. */
    const winRanges = [];
    for (let i = 0; i < windowCount(g); i++) {
        const w = windowAt(g, i);
        if (w === null || w.data === 0n) continue;
        const mapped = (w.data + 4095n) & ~4095n;
        winRanges.push([Number(w.base), Number(w.base + mapped)]);
    }
    check(winRanges.every(([lo, hi]) => hi <= stateLo || lo >= brk),
        'no emitted window VA range overlaps the runtime state range'
        + ` [0x${stateLo.toString(16)}, 0x${brk.toString(16)})`
        + ` (windows: ${winRanges.map(([lo, hi]) => '0x' + lo.toString(16)
            + '..0x' + hi.toString(16)).join(' ')})`);

    let stateMapped = 0;
    let exempt = 0;
    for (let a = stateLo; a < brk; a += 4096) {
        if (winRanges.some(([lo, hi]) => a >= lo && a < hi)) { exempt++; continue; }
        if (translate(g, 0, BigInt(a)) !== null) stateMapped++;
    }
    check(stateMapped === 0,
        `no page of [0x${stateLo.toString(16)}, 0x${brk.toString(16)})`
        + ` (the MMU state and the frame arena) is mapped as a guest VA`
        + ` (${stateMapped} were, ${exempt} window pages exempted)`);

    /* Every linear address below the arena, though, including the region the
     * module's own data segment and windows occupy.  Some of those numbers are
     * legitimately guest VAs too -- the fixture's image window is at 0x400000,
     * which is inside linear memory -- so the claim that matters is not "never
     * translates" but "never aliases": a mapped guest VA resolves to an arena
     * frame, never to the linear address itself and never to a state page. */
    const metaPages = new Set();
    for (const w of id.staticWords) metaPages.add(w.addr & ~0xfff);
    for (const a of id.ftabs.concat(id.leaves)) metaPages.add(a & ~0xfff);
    let swept = 0;
    let mapped = 0;
    let identity = 0;
    let metaHit = 0;
    const mappedVas = [];
    for (let a = 0; a < brk; a += 4096) {
        swept++;
        const t = translate(g, 0, BigInt(a));
        if (t === null) continue;
        mapped++;
        mappedVas.push(a);
        const frame = Number(e.x64_mmu_frame_addr(t.pfn));
        if (frame === a) identity++;
        if (metaPages.has(frame)) metaHit++;
    }
    check(identity === 0,
        `${swept} linear addresses swept: none is identity-mapped into the guest`
        + ` VA space (${identity} were)`);
    check(metaHit === 0,
        `none of the ${mapped} mapped default-window pages resolves onto a page`
        + ` holding MMU state (${metaHit} did)`);
    console.log(`   swept linear [0, 0x${brk.toString(16)}) = ${swept} pages,`
        + ` ${mapped} are also guest VAs`
        + ` (${mappedVas.slice(0, 8).map((a) => '0x' + a.toString(16)).join(' ')})`);

    /* Item 1's lazy windows make the layout safe for a second reason: the bump
     * arena must stay below the lowest window above the statics (the heap at
     * 0x04000000), or an arena address would become a *demand* window VA and
     * materialize a frame instead of faulting. */
    check(brk <= 0x04000000,
        `the arena top 0x${brk.toString(16)} stays below the heap window VA`
        + ` 0x4000000`);

    /* Also the low data segment, sampled, and the null page. */
    for (const a of [0, 0x1000, 0x10000, 0x100000, 0x1c0000])
        check(translate(g, 0, BigInt(a)) === null,
            `guest VA 0x${a.toString(16)} (runtime static data) is unmapped`);

    const matrix = (phase) => {
        checkStateMatrix(g, 0, id.staticWords, phase, true);
        const live = liveArenaWords(g, id);
        check(live.words.length >= 1, `live frame/page tables re-identified (${phase})`);
        checkStateMatrix(g, 0, live.words, phase, true);
        return live;
    };

    matrix('pristine');

    /* --- after a guest mmap ---------------------------------------- */
    check(setArg(g, 0, 0) === 0, 'clear the mmap hint');
    check(setCmd(g, 0, 42) === 0, 'arm mode 42 (guest mmap)');
    let run = g.run();
    const mmapFields = run.out.trim().split(' ');
    check(run.code === 0 && mmapFields.length === 2
        && mmapFields[1] === '0123456789abcdef',
        `guest mmap returned and round-tripped a mapping (${run.out.trim()})`);
    const mmapVa = BigInt('0x' + (mmapFields[0] || '0'));
    check(mmapVa > 0n, `guest mmap VA is 0x${mmapVa.toString(16)}`);
    matrix('after guest mmap');

    /* --- after a guest mprotect of a runtime address ---------------- */
    const rtagPage = id.rtag & ~0xfff;
    check(setArg(g, 0, rtagPage) === 0,
        `pass the page holding the tag (0x${rtagPage.toString(16)}) to the guest`);
    check(setCmd(g, 0, 43) === 0, 'arm mode 43 (guest mprotect of that address)');
    run = g.run();
    check(run.code === 0 && run.out.trim() === 'fffffffffffffff4',
        `guest mprotect(runtime page, RW) -> -ENOMEM (${run.out.trim()})`);
    check(translate(g, 0, BigInt(rtagPage)) === null,
        'the guest mprotect created no mapping for the runtime page');
    const afterMprotect = apiLoad(g, 0, BigInt(id.rtag));
    check(afterMprotect.rc === -1 && g.fault().type === 1,
        'the runtime address is still unreadable after the guest mprotect');
    /* The same syscall with the unaligned word address is -EINVAL (the
     * documented answer for a misaligned addr); no mapping either. */
    check(setArg(g, 0, id.rtag) === 0, 'pass the unaligned tag word to the guest');
    run = g.run();
    check(run.code === 0 && run.out.trim() === 'ffffffffffffffea',
        `guest mprotect(unaligned runtime word) -> -EINVAL (${run.out.trim()})`);
    check(translate(g, 0, BigInt(id.rtag)) === null,
        'still no mapping for the unaligned runtime address');
    check(protect(g, 0, BigInt(rtagPage), 4096n, RW) === -1,
        'host mprotect of the runtime page -> -1');
    matrix('after guest mprotect');

    /* --- after fork ------------------------------------------------- */
    check(fork(g, 0, 1) === 0, 'fork the address space');
    matrix('after fork');
    check(switchTo(g, 1) === 0, 'switch to the child');
    checkStateMatrix(g, 1, id.staticWords, 'after fork (child)', true);
    const childLive = liveArenaWords(g, id);
    checkStateMatrix(g, 1, childLive.words, 'after fork (child)', true);

    /* --- after a COW write in the child ---------------------------- */
    const childPage = PROBE_VAS[0];
    check(setArg(g, 1, childPage) === 0, 'pass the probe page to the child');
    check(setCmd(g, 1, 41) === 0, 'arm mode 41 (COW write through the probe page)');
    run = g.run();
    check(run.code === 0 && run.out.trim().split(' ').length === 2,
        `child COW write succeeded (${run.out.trim()})`);
    const parentFrame = Number(e.x64_mmu_frame_addr(translate(g, 0, childPage).pfn));
    const childFrame = Number(e.x64_mmu_frame_addr(translate(g, 1, childPage).pfn));
    check(parentFrame !== childFrame, 'the child COW write allocated a private frame');
    checkStateMatrix(g, 1, id.staticWords, 'after COW write (child)', true);
    const cowLive = liveArenaWords(g, id);
    checkStateMatrix(g, 1, cowLive.words, 'after COW write (child)', true);
    check(switchTo(g, 0) === 0, 'switch back to the parent');
    checkStateMatrix(g, 0, id.staticWords, 'after COW write (parent)', true);
}

/* Assertion 3: a mapping the guest creates must resolve into the arena, and its
 * frame must never be the page that holds MMU state. */
function checkMappedFrame(g, pid, va, id, phase) {
    const t = translate(g, pid, va);
    check(t !== null, `mmap VA 0x${va.toString(16)} translates (${phase})`);
    if (t === null) return;
    const frame = Number(g.ex.x64_mmu_frame_addr(t.pfn));
    const brk = Number(g.ex.x64_mmu_bytes_used());
    check(frame >= id.arenaBase && frame < brk,
        `its frame 0x${frame.toString(16)} is inside the arena`
        + ` [0x${id.arenaBase.toString(16)}, 0x${brk.toString(16)}) (${phase})`);
    check((frame & 0xfff) === 0, `its frame is page aligned (${phase})`);
    check(BigInt(frame) !== va,
        `the guest VA 0x${va.toString(16)} is not its own physical address (${phase})`);
    let alias = 0;
    for (const w of id.staticWords)
        if ((w.addr & ~0xfff) === frame) alias++;
    for (const a of id.ftabs.concat(id.leaves))
        if ((a & ~0xfff) === frame) alias++;
    check(alias === 0,
        `its frame is not the page of any MMU state word (${phase})`);
}

async function testRuntimeMmapContainment() {
    console.log('\n== guest mmap: VAs resolve into the arena, never into MMU state');
    const { g, arenaBase } = await runtimeStateGuest();
    const id = identifyRuntimeState(g, arenaBase);
    if (id === null) {
        bad('runtime state identification failed; containment cannot be checked');
        return;
    }
    const vas = [];
    for (let i = 0; i < 4; i++) {
        check(setArg(g, 0, 0) === 0, `clear the mmap hint (${i})`);
        check(setCmd(g, 0, 42) === 0, `arm mode 42 (guest mmap ${i})`);
        const run = g.run();
        const f = run.out.trim().split(' ');
        check(run.code === 0 && f.length === 2 && f[1] === '0123456789abcdef',
            `guest mmap ${i} round-tripped (${run.out.trim()})`);
        const va = BigInt('0x' + (f[0] || '0'));
        check(va > 0n && !vas.includes(va), `guest mmap ${i} returned a fresh VA 0x${va.toString(16)}`);
        vas.push(va);
        checkMappedFrame(g, 0, va, id, `allocation ${i}`);
    }

    /* A hint that names MMU state is ignored: the sandbox owns the layout, so
     * asking for a runtime linear address still returns a window VA whose frame
     * is ordinary arena memory. */
    for (const [label, hint] of [['inline-TLB page', id.rtag & ~0xfff],
        ['frame table', id.ftabs[0]], ['arena base', id.arenaBase]]) {
        check(setArg(g, 0, hint) === 0, `ask for a mapping at ${label} 0x${hint.toString(16)}`);
        check(setCmd(g, 0, 42) === 0, 'arm mode 42 with the hint');
        const run = g.run();
        const f = run.out.trim().split(' ');
        check(run.code === 0 && f.length === 2 && f[1] === '0123456789abcdef',
            `mmap with a ${label} hint still succeeded (${run.out.trim()})`);
        const va = BigInt('0x' + (f[0] || '0'));
        check(va !== BigInt(hint & ~0xfff),
            `the ${label} hint 0x${hint.toString(16)} was ignored (got 0x${va.toString(16)})`);
        checkMappedFrame(g, 0, va, id, `hint ${label}`);
    }

    check(fork(g, 0, 1) === 0, 'fork the address space');
    for (const [i, va] of vas.entries())
        checkMappedFrame(g, 1, va, id, `inherited mapping ${i} (child)`);
    check(switchTo(g, 1) === 0, 'switch to the child');
    check(setCmd(g, 1, 42) === 0, 'arm mode 42 in the child');
    let run = g.run();
    let f = run.out.trim().split(' ');
    check(run.code === 0 && f.length === 2 && f[1] === '0123456789abcdef',
        `the child's own mmap round-tripped (${run.out.trim()})`);
    const childVa = BigInt('0x' + (f[0] || '0'));
    checkMappedFrame(g, 1, childVa, id, 'child allocation after fork');
    check(switchTo(g, 0) === 0, 'switch back to the parent');
}

/* Assertions 4 and 5: a real lifted guest load/store at a runtime linear
 * address.  Unmapped it must trap with the deterministic bad-address exit; once
 * the host maps that VA the guest gets its own frame and the runtime's word at
 * the same numeric address must be untouched. */
async function testRuntimeStateGuestAccess() {
    console.log('\n== lifted guest load/store at a runtime linear address');
    const { g, arenaBase } = await runtimeStateGuest();
    const e = g.ex;
    const id = identifyRuntimeState(g, arenaBase);
    if (id === null) {
        bad('runtime state identification failed; the alias test cannot run');
        return;
    }
    const targets = [
        ['inline-TLB read tag', id.rtag],
        ['inline-TLB read entry', id.rent],
        ['frame table', id.ftabs[0]],
        ['x64_mmu_scratch_ptr', id.scratch],
    ];
    for (const [label, addr] of targets) {
        const va = BigInt(addr);
        /* Unmapped: the lifted load must raise the bad-address exit. */
        check(setArg(g, 0, addr) === 0, `pass ${label} 0x${addr.toString(16)} to the guest`);
        check(setCmd(g, 0, 40) === 0, 'arm mode 40 (lifted load)');
        let run = g.run();
        check(run.code === 134 && /bad guest address/.test(run.err),
            `guest load of ${label} traps (exit ${run.code}: ${JSON.stringify(run.err.trim())})`);
        check(translate(g, 0, va) === null, `${label} is still unmapped after the trap`);
        /* Unmapped write, too. */
        check(setCmd(g, 0, 41) === 0, 'arm mode 41 (lifted load/store/load)');
        run = g.run();
        check(run.code === 134 && /bad guest address/.test(run.err),
            `guest store to ${label} traps (exit ${run.code})`);
    }

    /* Now map the VA the guest asked for.  The page table gives it a frame; the
     * runtime's own word at that numeric address must not change. */
    const label = 'inline-TLB read tag';
    const va = BigInt(id.rtag);
    const pageVa = va & ~0xfffn;
    check(map(g, 0, pageVa, 4096n, RW) === 0,
        `map the guest VA 0x${pageVa.toString(16)} that equals MMU state`);
    /* Re-read the live frame tables: mapping a page may have grown (and
     * therefore moved) the frame table. */
    const ftCands = findFrameTables(g, id.pfn, id.frames);
    const ftBefore = ftCands.map((a) => readLinear(g, a, 4));
    const before = readLinear(g, id.rtag, 8);
    check(setArg(g, 0, id.rtag) === 0, 'pass the tag address to the guest again');
    check(setCmd(g, 0, 41) === 0, 'arm mode 41 (lifted load/store/load)');
    let run = g.run();
    const parts = run.out.trim().split(' ');
    check(run.code === 0 && parts.length === 2
        && parts[1] === '5a5a5a5a5a5a5a5a',
        `the guest wrote its own frame, not the runtime's (${run.out.trim()})`);
    check(parts.length === 2 && parts[0] === '0000000000000000',
        'the guest read zeros from its fresh frame, not the TLB state');
    const after = readLinear(g, id.rtag, 8);
    check(after === before,
        `the ${label} word at 0x${id.rtag.toString(16)} is unchanged`
        + ` (0x${before.toString(16)} -> 0x${after.toString(16)})`);
    check(after !== 0x5a5a5a5a5a5a5a5an, 'the guest sentinel never reached linear memory');
    check(ftCands.length >= 1
        && ftCands.every((a, i) => readLinear(g, a, 4) === ftBefore[i]),
        `the ${ftCands.length} frame table candidate(s) are unchanged`);
    const t = translate(g, 0, pageVa);
    const frame = Number(e.x64_mmu_frame_addr(t.pfn));
    check(frame !== Number(pageVa),
        `the mapped frame 0x${frame.toString(16)} is not the guest VA`);
    check((frame & ~0xfff) !== (id.rtag & ~0xfff),
        'the frame is not the page holding the inline TLB');
    check(apiLoad(g, 0, va).value === 0x5a5a5a5a5a5a5a5an,
        'the host API reads the guest frame through the page table');
}

/* The bootstrap window is a *copy*, not an alias: the module keeps the image
 * bytes in its own linear buffer and the guest's image window is backed by
 * arena frames copied out of it (item 1: dem_run() copies the window's backing
 * into one contiguous frame run on first touch; before that the pages are
 * demand markers with no frame at all).  The fixture's .data sentinel is a
 * convenient marker -- it is in linear memory from instantiation (the wasm data
 * segment) and the guest writes it in mode 10. */
async function testImageWindowIsACopy() {
    console.log('\n== bootstrap window: the guest image is a copy, not an alias');
    const SENTINEL = 0x1122334455667788n;
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    /* Before anything runs, every copy of the sentinel is runtime-owned linear
     * memory (the module's window buffer / data segment). */
    const copies = findBytePattern(g, SENTINEL);
    check(copies.length >= 1,
        `the fixture's .data sentinel is in linear memory at`
        + ` ${copies.length} place(s) (0x${copies.map((a) => a.toString(16)).join(', 0x')})`);
    e.x64_mmu_init();
    check(map(g, 0, CMD, 4096n, RW) === 0, 'map the command page');
    setCmd(g, 0, 10);
    const run = g.run();
    check(run.code === 0
        && run.out === '1122334455667788 8877665544332211 0123456789abcdef\n',
        `the guest read and wrote its image window (${run.out.trim()})`);
    let changed = 0;
    for (const a of copies)
        if (readLinear(g, a, 8) !== SENTINEL) changed++;
    check(changed === 0,
        `none of the ${copies.length} runtime-owned copies changed`
        + ` (${changed} did) -- the guest wrote a frame, not linear memory`);
    /* And the guest's own image page is an arena frame, not the buffer. */
    const text = translate(g, 0, 0x0000000000400000n);
    check(text !== null, 'the image window VA is mapped');
    const frame = Number(e.x64_mmu_frame_addr(text.pfn));
    check(!copies.some((a) => (a & ~0xfff) === frame),
        'the image window frame is not the page holding the window buffer');
}

/* Item 1 x items 4/5: the interactions the merge has to get right.  Each of
 * these was a real collision between the two patches (both touch mmu_resolve,
 * the fork leaf case and the range engine), so they are asserted together
 * instead of relying on the per-item sections exercising them by accident. */
async function testDemandVsHugeMerge() {
    console.log('\n== merge: demand markers vs huge chunks, bitsets and fork');
    const g = await loadGuest(`${dir}/mmu-all.wasm`);
    const e = g.ex;
    e.x64_mmu_init();
    check(Number(e.x64_mmu_bootstrap()) === 0, 'bootstrap seeds the windows');
    const rows = [];
    for (let i = 0; i < windowCount(g); i++) rows.push(windowAt(g, i));
    const heap = rows.find((w) => w.kind === 2 && w.base === 0x04000000n);
    check(heap !== undefined, 'the heap window is a kind-2 row at 0x4000000');
    const CH = 2n * 1024n * 1024n;

    /* (a) A seeded window chunk stays a leaf table: item 4's huge entry is
     * only ever installed by map(), and mmu_map_refuses a range whose pages are
     * present -- a demand marker counts as present, so the window can neither
     * be overwritten nor turned into a chunk entry. */
    check(chunkKind(g, 0, heap.base) === 1,
        `a demand-seeded window chunk is a leaf chunk (kind ${chunkKind(g, 0, heap.base)}),`
        + ' not a huge entry');
    check(translate(g, 0, heap.base) === null,
        'its pages are markers: no translation before the first touch');
    /* -2 is X64_MMU_ERR_WINDOW: the range is a demand window, which is a
     * different answer from "the pages are already present" (-1) and is what
     * names the conflict instead of leaving it to the next bootstrap. */
    check(map(g, 0, heap.base, CH, RW) === -2,
        'mapping a whole 2 MiB chunk over a demand window is refused');
    check(chunkKind(g, 0, heap.base) === 1,
        'the refused map did not turn the window chunk into a huge entry');
    check(Number(e.x64_mmu_bits_agree(0)) === 0,
        'bits == PTE after the refused map');

    /* (b) fork of a pid whose windows are entirely markers: the word-wide
     * marker path copies them with no frame and no COW, and the two address
     * spaces then materialize independently. */
    const frames = stat(g, 23);
    const skips = stat(g, 44);
    const cows = stat(g, 7);
    check(fork(g, 0, 1) === 0, 'fork a pid whose windows are still all markers');
    check(stat(g, 23) === frames, 'fork allocated no frame for the markers');
    check(stat(g, 7) === cows, 'fork armed no COW on a marker');
    check(stat(g, 44) - skips >= 64,
        `fork skipped ${stat(g, 44) - skips} 64 KiB marker blocks in one`
        + ' word-wide pass per 64 pages');
    check(Number(e.x64_mmu_bits_agree(0)) === 0
        && Number(e.x64_mmu_bits_agree(1)) === 0,
        'bits == PTE for both pids after forking markers');
    check(translate(g, 1, heap.base) === null,
        'the child inherited the markers (still no frame)');
    const SENT = 0xfeedfacecafebeefn;
    check(apiStore(g, 1, heap.base, SENT) === 0,
        'the child materializes one heap page on write');
    check(stat(g, 23) === frames + 1, 'exactly one frame for it');
    check(translate(g, 0, heap.base) === null,
        'the parent page is still a marker');
    check(apiLoad(g, 0, heap.base).value === 0n, 'the parent reads demand zero');
    check(stat(g, 23) === frames + 2,
        'the parent touch allocated its own frame');
    check(translate(g, 0, heap.base).pfn !== translate(g, 1, heap.base).pfn,
        'the two address spaces got different frames');
    check(apiLoad(g, 1, heap.base).value === SENT,
        'the child still reads its own value');
    check(apiLoad(g, 0, heap.base).value === 0n,
        'the parent never saw the child value');
    check(Number(e.x64_mmu_bits_agree(0)) === 0
        && Number(e.x64_mmu_bits_agree(1)) === 0,
        'bits == PTE after both materializations');

    /* (c) The plain path and item 4's huge entries coexist: a huge chunk
     * installed elsewhere in the address space leaves the plain window alone,
     * and the plain window can never be a huge chunk (its pages are leaf PTEs,
     * which is what makes the run addressable as one base). */
    const imageVa = 0x0000000000400000n;
    check(apiLoad(g, 0, imageVa).rc === 0, 'first touch of the image window');
    check(Number(e.x64_mmu_plain_state(0)) === 1,
        'the image window is on the plain fast path');
    const VBIG = 0x0000000080000000n;
    check(map(g, 0, VBIG, 32n * 1024n * 1024n, RW) === 0,
        'map 32 MiB somewhere else as huge chunks');
    check(chunkKind(g, 0, VBIG) === 2, 'that mapping is one huge entry per chunk');
    check(Number(e.x64_mmu_plain_state(0)) === 1,
        'the plain window survived the huge mapping');
    check(chunkKind(g, 0, imageVa) === 1,
        'the image window chunk is still a leaf table, never a huge entry');
    check(protect(g, 0, imageVa, 4096n, PROT_READ) === 0,
        'mprotect one image page');
    check(Number(e.x64_mmu_plain_state(0)) === 0,
        'which retires the plain path (the run is no longer uniform)');
    check(protect(g, 0, imageVa, 4096n, RW | PROT_EXEC) === 0,
        'restore the bootstrap protection');
    check(Number(e.x64_mmu_plain_state(0)) === 1,
        'which brings the plain path back');
    check(Number(e.x64_mmu_bits_agree(0)) === 0
        && Number(e.x64_mmu_bits_agree(1)) === 0,
        'bits == PTE after the plain/huge round trip');
}

async function main() {
    await testApiCore();
    await testApiCow();
    await testCowRefcounts();
    await testRangeEngine();
    await testHugeChunks();
    await testHugeLifted();
    await testBitsets();
    await testSyscallBuffers();
    await testExecHonesty();
    await testLiftedIsolation();
    await testLiftedProtection();
    await testLiftedCow();
    await testInlineL2Wide();
    await testInlineL1Capacity();
    await testInlineL1FlushReuse();
    await testInlineL1BigRangeWrites();
    await testInlineL2Invalidation();
    await testInlineL2Cow();
    await testCowSiblingPages();
    await testCowChunkScope();
    await testForkKeepsReadEntries();
    await testInlineL2CrossPid();
    await testDefaultWindows();
    await testWindowTable();
    await testWindowMapRefused();
    await testWindowGuards();
    await testItem1LazyWindows();
    await testDemandVsHugeMerge();
    /* Boundary suite: the MMU's own linear memory is not guest memory. */
    await testRuntimeStateIsolation();
    await testRuntimeMmapContainment();
    await testRuntimeStateGuestAccess();
    await testImageWindowIsACopy();
    if (bench) await benchmark();
    console.log(`\nMMU-HOST: ${okCount} ok, ${failCount} fail`);
    process.exit(failCount === 0 ? 0 : 1);
}

main().catch((e) => {
    console.error('mmu_host.mjs: uncaught', e);
    process.exit(1);
});
