/* SPDX-License-Identifier: MIT */
/* tests/run_host.mjs — run one lifted .wasm through the real M1 Node host.
 *
 * This is the single host adapter every wasm leg of tests/run.sh uses. It
 * collects fd 1 and fd 2 in synchronous byte sinks, optionally injects stdin
 * bytes, and compares three observable results with the flags below:
 *
 *   node tests/run_host.mjs <file.wasm> --expect-exit N
 *        [--expect-out PATH] [--expect-err-regex REGEX]
 *        [--stdin PATH] [--save-out PATH] [--save-err PATH]
 *        [--argv a,b,c] [--env K=V,K2=V2]
 *
 * --expect-out is compared byte-for-byte (Buffers, never decoded text), and
 * --expect-err-regex is a JavaScript RegExp applied to stderr bytes as UTF-8.
 * Every satisfied check prints one "ok:" line; every mismatch prints "FAIL:"
 * and the process exits 1. It has no dependencies beyond node:fs and the
 * repository's own wasm/host-node.mjs, so it stays offline.
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { createRuntime } from '../wasm/host-node.mjs';

const USAGE = `usage: node tests/run_host.mjs <file.wasm> --expect-exit N
       [--expect-out PATH] [--expect-err-regex REGEX] [--stdin PATH]
       [--save-out PATH] [--save-err PATH] [--argv a,b,c] [--env K=V]`;

function usage(message) {
    console.error(`run_host.mjs: ${message}`);
    console.error(USAGE);
    process.exit(2);
}

/* A synchronous byte sink: host-node.mjs calls write(bytes) and never waits.
 * Buffer.from() copies, so a later guest write into linear memory cannot
 * change a chunk that was already collected. */
function makeSink() {
    const chunks = [];
    return {
        write(bytes) {
            chunks.push(Buffer.from(bytes));
        },
        bytes() {
            return Buffer.concat(chunks);
        },
    };
}

/* Offset of the first differing byte, or the shorter length when one buffer
 * is a prefix of the other. */
function firstDifference(got, want) {
    const shared = Math.min(got.length, want.length);
    for (let i = 0; i < shared; i++) {
        if (got[i] !== want[i])
            return i;
    }
    return shared;
}

function hex(bytes) {
    return Buffer.from(bytes).subarray(0, 64).toString('hex');
}

if (process.argv.length < 3) {
    usage('missing the .wasm path');
}

const wasmPath = process.argv[2];
const options = {
    expectExit: null,
    expectOut: null,
    expectErrRegex: null,
    stdin: null,
    saveOut: null,
    saveErr: null,
    argv: null,
    env: null,
};

for (let i = 3; i < process.argv.length; i++) {
    const flag = process.argv[i];
    if (i + 1 >= process.argv.length) {
        usage(`${flag} needs a value`);
    }
    const value = process.argv[++i];
    switch (flag) {
    case '--expect-exit':
        options.expectExit = Number(value);
        break;
    case '--expect-out':
        options.expectOut = value;
        break;
    case '--expect-err-regex':
        options.expectErrRegex = value;
        break;
    case '--stdin':
        options.stdin = value;
        break;
    case '--save-out':
        options.saveOut = value;
        break;
    case '--save-err':
        options.saveErr = value;
        break;
    /* The process-mode initial stack: what the loader would hand a native
     * process. The direct backend writes the same image into its module, so a
     * leg that compares the two paths needs the IR side to be given the same
     * argv and env. */
    case '--argv':
        options.argv = value.split(',');
        break;
    case '--env': {
        const env = {};
        for (const pair of value.split(',')) {
            if (pair === '')
                continue;
            const at = pair.indexOf('=');
            if (at <= 0)
                usage(`--env wants K=V, got '${pair}'`);
            env[pair.slice(0, at)] = pair.slice(at + 1);
        }
        options.env = env;
        break;
    }
    default:
        usage(`unknown option ${flag}`);
    }
}

if (options.expectExit === null || !Number.isInteger(options.expectExit)
        || options.expectExit < 0 || options.expectExit > 255) {
    usage('--expect-exit N is required and must be an integer in 0..255');
}

/* Compile the expected values first so a typo in the test script is reported
 * before any guest code runs. */
const wantOut = options.expectOut === null ? null : readFileSync(options.expectOut);
let wantErr = null;
if (options.expectErrRegex !== null) {
    try {
        wantErr = new RegExp(options.expectErrRegex);
    } catch (error) {
        usage(`--expect-err-regex is not a valid RegExp: ${error.message}`);
    }
}
const stdin = options.stdin === null ? undefined : readFileSync(options.stdin);

const stdout = makeSink();
const stderr = makeSink();
const runtimeOptions = {
    wasm: readFileSync(wasmPath),
    stdin,
    stdout,
    stderr,
};
if (options.argv !== null)
    runtimeOptions.argv = options.argv;
if (options.env !== null)
    runtimeOptions.env = options.env;
const runtime = await createRuntime(runtimeOptions);
const { exitCode } = await runtime.run();

const out = stdout.bytes();
const err = stderr.bytes();

/* Save the captured bytes even when a check fails: the test script shows them
 * as evidence and can compare them with another leg. */
if (options.saveOut !== null)
    writeFileSync(options.saveOut, out);
if (options.saveErr !== null)
    writeFileSync(options.saveErr, err);

let failed = 0;
function ok(text) {
    console.log(`ok: ${text}`);
}
function bad(text) {
    console.log(`FAIL: ${text}`);
    failed = 1;
}

if (exitCode === options.expectExit) {
    ok(`${wasmPath}: exit code ${exitCode} matches --expect-exit ${options.expectExit}`);
} else {
    bad(`${wasmPath}: exit code ${exitCode}, want ${options.expectExit}`);
}

if (wantOut !== null) {
    if (out.equals(wantOut)) {
        ok(`${wasmPath}: stdout is byte-for-byte ${options.expectOut} (${out.length} bytes)`);
    } else {
        bad(`${wasmPath}: stdout differs from ${options.expectOut} `
            + `(got ${out.length} bytes, want ${wantOut.length})`);
        console.log(`     first difference at byte ${firstDifference(out, wantOut)}`);
        console.log(`     got  ${hex(out)}`);
        console.log(`     want ${hex(wantOut)}`);
    }
}

if (wantErr !== null) {
    const text = err.toString('utf8');
    if (wantErr.test(text)) {
        ok(`${wasmPath}: stderr matches /${options.expectErrRegex}/`);
    } else {
        bad(`${wasmPath}: stderr does not match /${options.expectErrRegex}/`);
        console.log(`     stderr ${JSON.stringify(text)}`);
    }
}

process.exit(failed === 0 ? 0 : 1);
