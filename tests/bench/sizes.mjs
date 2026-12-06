/* SPDX-License-Identifier: MIT */
/* bench/sizes.mjs -- module size and initial linear-memory bytes for the
 * soft-MMU artifacts.  usage: node bench/sizes.mjs <dir> */
import { readFileSync, statSync } from 'node:fs';

const dir = process.argv[2] || 'build/mmu-sw';
const names = ['hello-mmu', 'mmu-all', 'bench-hot-mmu', 'bench-cold-mmu',
    'bench-wide-mmu', 'bench-mprotect-mmu', 'bench-hot-default'];

for (const n of names) {
    const f = `${dir}/${n}.wasm`;
    let size;
    try { size = statSync(f).size; } catch { continue; }
    const mod = new WebAssembly.Module(readFileSync(f));
    /* Memory is exported; instantiate with the ten host imports to read the
     * initial page count the linker reserved. */
    const noop = () => 0;
    const imports = {
        env: {
            __x64_host_fd_write: noop, __x64_host_fd_read: noop,
            __x64_host_fd_close: noop, __x64_host_clock_gettime: noop,
            __x64_host_getpid: noop, __x64_host_exit: noop,
            __x64_host_argc: () => -1, __x64_host_envc: noop,
            __x64_host_arg: noop, __x64_host_env: noop,
        },
    };
    let mem = 0;
    try {
        const inst = new WebAssembly.Instance(mod, imports);
        const m = inst.exports.memory;
        if (m) mem = m.buffer.byteLength;
    } catch (e) {
        mem = -1;
    }
    console.log(`${n.padEnd(22)} ${String(size).padStart(7)} B  initial memory `
        + `${mem} B (${(mem / 65536).toFixed(0)} wasm pages)`);
}