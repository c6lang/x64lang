/* SPDX-License-Identifier: MIT */
/* wasm/host-worker.mjs — compatibility shim: the standalone M1/M2 worker host
 * now lives in js/worker-host.mjs, which is isomorphic across Node
 * worker_threads and browser module workers (docs/m3-design.md §3.3/§4).
 * Re-export only; keep importing this path, it behaves exactly like the new
 * module. */

export * from '../js/worker-host.mjs';
