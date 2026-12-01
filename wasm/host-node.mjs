/* SPDX-License-Identifier: MIT */
/* wasm/host-node.mjs — compatibility shim for the M1/M2 import path.
 *
 * tests/run_host.mjs, tests/m2_runtime.sh, tests/m3_args.sh, tests/m3_panel.sh
 * and tests/wasm_runtime.sh import createRuntime from this exact path, so the
 * file must stay. The implementation moved to js/api.mjs in M3-3b; keeping a
 * second copy here would let the two drift apart. */

export {
    createRuntime,
    X64Exit,
    X64TrapError,
    X64HostError,
} from '../js/api.mjs';
