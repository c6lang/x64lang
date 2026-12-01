/* SPDX-License-Identifier: MIT */
/* tests/host_worker_smoke.mjs — exercise wasm/host-worker.mjs with a fake scope. */

/*
 * The browser Worker adapter is pure platform code, so it does not need a
 * browser to be tested: a fake scope object with onmessage/postMessage is the
 * whole environment it uses. The module it runs is a tiny wasm32 program,
 * built here with clang, that calls the real host import names:
 *
 *   stdin 'abc' -> stdout "worker-stdout\nabc", stderr "worker-stderr\n",
 *                  exit 7 (__x64_host_exit)
 *   stdin 'r'   -> _start returns 5: the adapter's normal-return path
 *   stdin 't'   -> __builtin_trap(): a RuntimeError must become exit 134 and
 *                  a diagnostic, never silence
 *
 * usage: node tests/host_worker_smoke.mjs
 */

import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { createWorkerHost } from '../wasm/host-worker.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const CLANG = process.env.CLANG ?? 'clang';
const WORK = join(ROOT, 'build', 'host-worker-smoke');

let failures = 0;

function check(label, condition, detail) {
    if (condition) {
        console.log(`ok: ${label}`);
    } else {
        failures += 1;
        console.error(`FAIL: ${label}${detail === undefined ? '' : ` (${detail})`}`);
    }
}

/* The adapter only needs these two methods; waitFor lets the async run finish
 * without sleeps or polling. */
function createFakeScope() {
    const messages = [];
    const waiters = [];

    function postMessage(message) {
        messages.push(message);
        for (const waiter of waiters.splice(0)) {
            if (waiter.predicate(message))
                waiter.resolve(message);
            else
                waiters.push(waiter);
        }
    }

    function waitFor(predicate, timeoutMs = 10000) {
        for (const message of messages) {
            if (predicate(message))
                return Promise.resolve(message);
        }
        return new Promise((resolve, reject) => {
            const timer = setTimeout(() => {
                reject(new Error('timed out waiting for a worker message'));
            }, timeoutMs);
            waiters.push({
                predicate,
                resolve(message) {
                    clearTimeout(timer);
                    resolve(message);
                },
            });
        });
    }

    return { messages, postMessage, waitFor, onmessage: null };
}

function collect(scope) {
    const stdout = [];
    const stderr = [];
    for (const message of scope.messages) {
        if (message.type === 'stdout')
            stdout.push(Buffer.from(message.data));
        else if (message.type === 'stderr')
            stderr.push(Buffer.from(message.data));
    }
    return {
        stdout: Buffer.concat(stdout).toString('utf8'),
        stderr: Buffer.concat(stderr).toString('utf8'),
    };
}

async function runOnce(host, scope, wasm, stdin) {
    scope.onmessage({ data: { type: 'run', wasm, stdin, argv: [], env: {} } });
    const exit = await scope.waitFor((message) => message.type === 'exit');
    const output = collect(scope);
    return { exitCode: exit.exitCode, ...output };
}

function buildTinyModule() {
    const source = join(WORK, 'tiny.c');
    const output = join(WORK, 'tiny.wasm');
    mkdirSync(WORK, { recursive: true });
    writeFileSync(source, `/* SPDX-License-Identifier: MIT */
/* tiny.c -- minimal wasm module for tests/host_worker_smoke.mjs. */
typedef long long i64;

#define IMPORT(name) __attribute__((import_module("env"), import_name(#name)))

IMPORT(__x64_host_fd_read) extern int __x64_host_fd_read(int fd, void *ptr, int len);
IMPORT(__x64_host_fd_write) extern int __x64_host_fd_write(int fd, void *ptr, int len);
IMPORT(__x64_host_exit) extern void __x64_host_exit(int code);

static const char kStdout[] = "worker-stdout\\n";
static const char kStderr[] = "worker-stderr\\n";

i64 _start(void)
{
    char buf[8];
    int count = __x64_host_fd_read(0, buf, 8);

    if (count == 1 && buf[0] == 'r')
        return 5;
    if (count == 1 && buf[0] == 't')
        __builtin_trap();

    __x64_host_fd_write(1, (void *)kStdout, 14);
    if (count > 0)
        __x64_host_fd_write(1, buf, count);
    __x64_host_fd_write(2, (void *)kStderr, 14);
    __x64_host_exit(7);
    return 0;
}
`);
    execFileSync(CLANG, [
        '--target=wasm32', '-O2', '-nostdlib', '-Wno-override-module',
        '-Wl,--no-entry', '-Wl,--export=_start', '-Wl,--export-memory',
        '-Wl,--allow-undefined', source, '-o', output,
    ], { stdio: 'inherit' });
    return readFileSync(output);
}

async function main() {
    let wasm;
    try {
        wasm = buildTinyModule();
    } catch (error) {
        console.error(`host_worker_smoke: cannot build tiny.wasm with ${CLANG}: ${error.message}`);
        process.exitCode = 2;
        return;
    }
    check('clang built the tiny wasm32 module', wasm.length > 0, `${wasm.length} bytes`);

    const scope = createFakeScope();
    const host = createWorkerHost(scope);
    check('createWorkerHost installs scope.onmessage', typeof scope.onmessage === 'function');
    check('createWorkerHost returns the scope', host === scope);

    const echo = await runOnce(host, scope, wasm, Buffer.from('abc', 'utf8'));
    check('stdin bytes are read and echoed to stdout',
        echo.stdout === 'worker-stdout\nabc', JSON.stringify(echo.stdout));
    check('stderr is streamed as its own message',
        echo.stderr === 'worker-stderr\n', JSON.stringify(echo.stderr));
    check('__x64_host_exit(7) becomes an exit message', echo.exitCode === 7,
        `exit ${echo.exitCode}`);

    const plain = createFakeScope();
    const plainHost = createWorkerHost(plain);
    const returned = await runOnce(plainHost, plain, wasm, Buffer.from('r', 'utf8'));
    check('a normal _start return becomes the exit status', returned.exitCode === 5,
        `exit ${returned.exitCode}`);
    check('the normal-return path writes nothing', returned.stdout === '', returned.stdout);

    const trapped = createFakeScope();
    const trappedHost = createWorkerHost(trapped);
    const trap = await runOnce(trappedHost, trapped, wasm, Buffer.from('t', 'utf8'));
    check('a wasm trap is reported as exit 134', trap.exitCode === 134, `exit ${trap.exitCode}`);
    check('the trap diagnostic is posted to stderr',
        trap.stderr.includes('x64lang: wasm trap:'), JSON.stringify(trap.stderr));
    check('the trap writes no stdout', trap.stdout === '', trap.stdout);

    if (failures !== 0) {
        console.error(`FAIL: host worker smoke (${failures} failure(s))`);
        process.exitCode = 1;
        return;
    }
    console.log('PASS: host worker smoke');
}

await main();
