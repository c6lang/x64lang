/* run_wasm.mjs -- instantiate and run a lifted module compiled to wasm32.
 *
 * The wasm leg proves the emitted LLVM IR is target neutral: the same .ll that
 * clang turned into a native ELF also turns into a wasm32 module, instantiates
 * and runs. There is no wasm syscall ABI here, so the shim records guest
 * syscalls instead of performing them:
 *
 *   write  -> x64_wasm_get_writes()
 *   exit   -> x64_wasm_get_exit()
 *
 * usage: node run_wasm.mjs <module.wasm> [expected-exit] [expected-writes]
 *
 * A guest that ends by calling exit falls through to the emitted trap, which
 * is an `unreachable` instruction: the RuntimeError below is the expected end
 * of the program, not a failure.
 */
import { readFileSync } from 'node:fs';

const [, , path, expectedExit = '0', expectedWrites = '1'] = process.argv;
if (!path) {
    console.error('usage: node run_wasm.mjs <module.wasm> [expected-exit] [expected-writes]');
    process.exit(2);
}

const { instance } = await WebAssembly.instantiate(readFileSync(path), {});
const exports = instance.exports;

let trapped = false;
try {
    exports._start();
} catch (err) {
    if (!(err instanceof WebAssembly.RuntimeError)) {
        console.error(`wasm: unexpected error: ${err}`);
        process.exit(1);
    }
    trapped = true;
}

const writes = Number(exports.x64_wasm_get_writes());
const exit = Number(exports.x64_wasm_get_exit());
const seen = Number(exports.x64_wasm_get_exit_seen());
/* The shim records the full 64-bit value the guest passed to exit(2), while a
 * POSIX host truncates the process status to 8 bits. Compare like the host
 * does, and print both so a real mismatch (beyond 8 bits) stays visible. */
const exitCode = exit & 0xff;

console.log(`wasm: writes=${writes} exit=${exit} exit_code=${exitCode} exit_seen=${seen} trapped=${trapped}`);

if (writes !== Number(expectedWrites)) {
    console.error(`wasm: expected ${expectedWrites} write(s), recorded ${writes}`);
    process.exit(1);
}
if (seen !== 1 || exitCode !== Number(expectedExit)) {
    console.error(`wasm: expected exit(${expectedExit}), recorded exit=${exit} (${exitCode}) seen=${seen}`);
    process.exit(1);
}
console.log('wasm: OK');
