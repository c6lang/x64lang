/* SPDX-License-Identifier: MIT */
/* tests/wasm_cache.mjs — M3-6c: the explicit Node wasm artifact cache behind
 * `createRuntime({ cacheDir })` (docs/m3-design.md §7.6/§7.7).
 *
 * Run from the repository root by tests/m3_wasm_cache.sh:
 *
 *   node tests/wasm_cache.mjs <hello.wasm> <badcall.wasm> <work-dir> <hello.out>
 *
 * The harness owns the whole functional contract: miss/hit on `{ path }` and
 * `{ url }`, the exact four-line manifest, `'off'` for byte/Module inputs and
 * for an absent cacheDir, every documented corruption (short/long/wrong
 * manifest, size, digest, directory, symlink), a cache that cannot be written
 * (warning only), unreadable sources, traps, cancellation and the §5.6 rule
 * that `cache` is the only field that differs between two runs. Every check is
 * offline; the `{ url }` leg talks to a 127.0.0.1 server started here. */

import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
    appendFileSync,
    chmodSync,
    existsSync,
    mkdirSync,
    readFileSync,
    readdirSync,
    rmSync,
    statSync,
    symlinkSync,
    unlinkSync,
    writeFileSync,
} from 'node:fs';
import { createServer } from 'node:http';
import { isDeepStrictEqual } from 'node:util';

import { createRuntime, X64HostError, X64TrapError } from '../js/api.mjs';
import { readWasmCache, sha256Hex } from '../js/cache.mjs';
import { normaliseOptions } from '../js/core.mjs';

const [helloArg, badcallArg, workArg, helloOutArg] = process.argv.slice(2);
if (helloArg === undefined || badcallArg === undefined || workArg === undefined
        || helloOutArg === undefined) {
    console.error('usage: node tests/wasm_cache.mjs <hello.wasm> <badcall.wasm> '
        + '<work-dir> <hello.out>');
    process.exit(2);
}

const utf8 = new TextEncoder();
let CHECKS = 0;

function absolute(path) {
    return path.startsWith('/') ? path : `${process.cwd()}/${path}`;
}

/* The work tree is recreated on every run so a stale entry cannot fake a hit. */
const WORK = absolute(workArg);
rmSync(WORK, { recursive: true, force: true });
mkdirSync(WORK, { recursive: true });

const hello = readFileSync(helloArg);
const helloWanted = readFileSync(helloOutArg);
const helloSha = createHash('sha256').update(hello).digest('hex');
const badcall = readFileSync(badcallArg);
const ZERO64 = '0'.repeat(64);

function ok(text) {
    CHECKS += 1;
    console.log(`ok: ${text}`);
}

function check(condition, text) {
    if (!condition) {
        console.error(`FAIL: ${text}`);
        process.exit(1);
    }
    ok(text);
}

function collector() {
    const chunks = [];
    return {
        sink: {
            write(bytes) {
                chunks.push(Buffer.from(bytes));
            },
        },
        bytes() {
            return Buffer.concat(chunks);
        },
    };
}

function resultWithoutCache(result) {
    const copy = { ...result };
    delete copy.cache;
    return copy;
}

/* One createRuntime + run pair with captured sinks. `cacheDir` null means "no
 * cacheDir option at all"; `extra` adds signal/stdin style options. */
async function runOnce(input, cacheDir, extra) {
    const out = collector();
    const err = collector();
    const options = { wasm: input, stdout: out.sink, stderr: err.sink };
    if (cacheDir !== null)
        options.cacheDir = cacheDir;
    if (extra !== undefined)
        Object.assign(options, extra);
    const runtime = await createRuntime(options);
    const result = await runtime.run();
    await runtime.dispose();
    return { result, out: out.bytes(), err: err.bytes() };
}

/* Captures the process-level stderr lines the cache warning uses: the warning
 * happens before a run exists, so it is not part of the guest stderr sink. */
async function withCapturedStderr(fn) {
    const saved = process.stderr.write;
    const lines = [];
    process.stderr.write = (chunk) => {
        lines.push(String(chunk));
        return true;
    };
    try {
        return { value: await fn(), lines };
    } finally {
        process.stderr.write = saved;
    }
}

async function rejection(fn) {
    try {
        await fn();
    } catch (error) {
        return error;
    }
    return null;
}

function cacheEntry(cacheDir) {
    const dir = `${cacheDir}/wasm`;
    return {
        dir,
        wasm: `${dir}/${helloSha}.wasm`,
        manifest: `${dir}/${helloSha}.manifest`,
    };
}

function entryNames(cacheDir) {
    const dir = `${cacheDir}/wasm`;
    return existsSync(dir) ? readdirSync(dir).sort() : [];
}

function expectedManifest(sha, size, over) {
    const fields = over === undefined ? {} : over;
    const shaText = fields.sha === undefined ? sha : fields.sha;
    const sizeText = fields.size === undefined ? size : fields.size;
    const abi = fields.abi === undefined ? '3' : fields.abi;
    return `x64lang-wasm-cache 1\nsha256 ${shaText}\nsize ${sizeText}\nabi ${abi}\n`;
}

/* ------------------------------------------------------------------------- */
/* 1. sha256Hex: NIST vectors, a big buffer, a view and the node:crypto path. */
/* ------------------------------------------------------------------------- */
console.log('== sha256Hex');
const abcSha = await sha256Hex(utf8.encode('abc'));
check(abcSha === 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'sha256Hex matches the NIST "abc" vector');
check(await sha256Hex(new Uint8Array(0))
    === 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'sha256Hex matches the empty-string vector');
const big = new Uint8Array(1024 * 1024);
for (let i = 0; i < big.length; i++)
    big[i] = i & 0xff;
const bigWant = createHash('sha256').update(big).digest('hex');
check(await sha256Hex(big) === bigWant, 'sha256Hex matches node:crypto over 1 MiB');
const backing = new Uint8Array(64);
backing.set(big.subarray(0, 32), 16);
const view = new Uint8Array(backing.buffer, 16, 32);
const viewWant = createHash('sha256').update(big.subarray(0, 32)).digest('hex');
check(await sha256Hex(view) === viewWant,
    'sha256Hex honours a view byteOffset/byteLength');
const cryptoDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'crypto');
delete globalThis.crypto;
let fallbackSha = null;
try {
    fallbackSha = await sha256Hex(utf8.encode('abc'));
} finally {
    Object.defineProperty(globalThis, 'crypto', cryptoDescriptor);
}
check(fallbackSha === abcSha, 'sha256Hex falls back to the lazy node:crypto import');
const shapeError = await rejection(() => sha256Hex(42));
check(shapeError instanceof TypeError, 'sha256Hex rejects a non-byte value');

/* ------------------------------------------------------------------------- */
/* 2. readWasmCache: byte/Module inputs and an absent cacheDir stay 'off'.   */
/* ------------------------------------------------------------------------- */
console.log('== readWasmCache off paths');
const offDir = `${WORK}/off`;
const bytesResult = await readWasmCache({ bytes: hello }, { cacheDir: offDir });
check(bytesResult.cache === 'off' && bytesResult.bytes.bytes === hello,
    'readWasmCache keeps a { bytes } input off and passes it through');
check(!existsSync(offDir), 'a { bytes } input never creates the cache directory');
const moduleInput = new WebAssembly.Module(hello);
const moduleResult = await readWasmCache(moduleInput, { cacheDir: offDir });
check(moduleResult.cache === 'off' && moduleResult.bytes === moduleInput,
    'readWasmCache keeps a Module input off and passes it through');
check(!existsSync(offDir), 'a Module input never creates the cache directory');
check((await readWasmCache({ path: helloArg }, {})).cache === 'off',
    'readWasmCache without a cacheDir is off');
check((await readWasmCache(hello, { cacheDir: offDir })).bytes === hello,
    'a raw byte buffer is off and returned as-is');
check((await readWasmCache({ path: helloArg }, { cacheDir: offDir })).cache === 'off',
    'a { path } without an injected readFile falls back to the core');

/* ------------------------------------------------------------------------- */
/* 3. readWasmCache: a direct miss/hit with injected capabilities.           */
/* ------------------------------------------------------------------------- */
console.log('== readWasmCache path and url entries');
const directDir = `${WORK}/direct`;
const directReader = async (path) => readFileSync(path);
const directFirst = await readWasmCache({ path: helloArg },
    { cacheDir: directDir, readFile: directReader });
check(directFirst.cache === 'miss' && Buffer.from(directFirst.bytes).equals(hello),
    'the first readWasmCache is a miss with the source bytes');
const directEntry = cacheEntry(directDir);
check(existsSync(directEntry.wasm) && existsSync(directEntry.manifest),
    'the miss writes <sha256>.wasm and <sha256>.manifest');
check(readFileSync(directEntry.wasm).equals(hello),
    'the cached .wasm is byte-equal to the source');
check(readFileSync(directEntry.manifest, 'utf8') === expectedManifest(helloSha, hello.length),
    'the manifest is exactly the four documented lines');
check((statSync(directEntry.dir).mode & 0o777) === 0o700,
    'the wasm cache directory is mode 0700');
const directNames = entryNames(directDir);
check(directNames.length === 2 && directNames[0] === `${helloSha}.manifest`
    && directNames[1] === `${helloSha}.wasm`,
    'the entry directory holds only the manifest and the .wasm');
const directSecond = await readWasmCache({ path: helloArg },
    { cacheDir: directDir, readFile: directReader });
check(directSecond.cache === 'hit' && Buffer.from(directSecond.bytes).equals(hello),
    'the second readWasmCache is a hit with the source bytes');
check(entryNames(directDir).length === 2, 'a hit adds no files');

const urlDir = `${WORK}/direct-url`;
const responseLike = {
    ok: true,
    status: 200,
    async arrayBuffer() {
        return hello.buffer.slice(hello.byteOffset, hello.byteOffset + hello.byteLength);
    },
};
const urlFirst = await readWasmCache({ url: 'x64lang://hello' },
    { cacheDir: urlDir, fetchBytes: async () => responseLike });
check(urlFirst.cache === 'miss', 'a Response-like fetch is a miss on the first read');
const urlSecond = await readWasmCache({ url: 'x64lang://hello' },
    { cacheDir: urlDir, fetchBytes: async () => hello });
check(urlSecond.cache === 'hit', 'a hit accepts a fetch that returns plain bytes');
const fetchFailure = await rejection(() => readWasmCache({ url: 'x64lang://bad' },
    { cacheDir: urlDir, fetchBytes: async () => {
        throw new Error('offline');
    } }));
check(fetchFailure instanceof X64HostError && fetchFailure.code === 'wasm',
    'an unreadable URL rejects with X64HostError wasm');
const notFound = await rejection(() => readWasmCache({ url: 'x64lang://404' },
    { cacheDir: urlDir, fetchBytes: async () => ({
        ok: false,
        status: 404,
        async arrayBuffer() {
            return hello;
        },
    }) }));
check(notFound instanceof X64HostError && notFound.code === 'wasm'
    && notFound.message.includes('HTTP 404'),
    'a non-OK response rejects with X64HostError wasm');
const neverDir = `${WORK}/never`;
const readFailure = await rejection(() => readWasmCache({ path: `${WORK}/missing.wasm` },
    { cacheDir: neverDir, readFile: directReader }));
check(readFailure instanceof X64HostError && readFailure.code === 'wasm',
    'an unreadable path rejects with X64HostError wasm');
check(!existsSync(neverDir), 'an unreadable source creates no cache directory');

/* ------------------------------------------------------------------------- */
/* 4. createRuntime: { path } miss then hit, byte-exact output.              */
/* ------------------------------------------------------------------------- */
console.log('== createRuntime { path }');
const e2eDir = `${WORK}/e2e`;
const e2eFirst = await runOnce({ path: helloArg }, e2eDir);
check(e2eFirst.result.cache === 'miss', 'a fresh cacheDir reports cache=miss');
check(e2eFirst.result.exitCode === 0 && e2eFirst.out.equals(helloWanted),
    'the miss run exits 0 with the exact hello bytes');
check(e2eFirst.err.length === 0 && e2eFirst.result.stderrBytes.length === 0,
    'the miss run writes no stderr');
const e2eEntry = cacheEntry(e2eDir);
check(existsSync(e2eEntry.wasm) && existsSync(e2eEntry.manifest),
    'the miss created both entry files under the fresh cacheDir');
check(statSync(e2eEntry.wasm).size === hello.length,
    'the cached .wasm has the source size');
check(readFileSync(e2eEntry.wasm).equals(hello), 'the cached .wasm is the source bytes');
const e2eSecond = await runOnce({ path: helloArg }, e2eDir);
check(e2eSecond.result.cache === 'hit', 'the second run with the same path reports cache=hit');
check(e2eSecond.result.exitCode === 0 && e2eSecond.out.equals(helloWanted),
    'the hit run has the same exit and output');
check(e2eSecond.err.length === 0, 'the hit run writes no stderr');
check(entryNames(e2eDir).every((name) => !name.includes('.tmp.')),
    'a successful write leaves no temporary file behind');

/* ------------------------------------------------------------------------- */
/* 5. §5.6: cache is the only field that differs.                            */
/* ------------------------------------------------------------------------- */
console.log('== result stability');
const plainHello = await runOnce({ path: helloArg }, null);
check(plainHello.result.cache === 'off', 'a run without a cacheDir reports cache=off');
check(isDeepStrictEqual(resultWithoutCache(e2eSecond.result),
    resultWithoutCache(plainHello.result)),
    'cache is the only field that differs between cached and uncached runs');

/* ------------------------------------------------------------------------- */
/* 6. Corruption: every damaged entry is 'corrupt', never used, rebuilt.     */
/* ------------------------------------------------------------------------- */
console.log('== corrupt entries');
const corruptRoot = `${WORK}/corrupt`;

function damageEntry(entry, label) {
    switch (label) {
    case 'truncated':
        writeFileSync(entry.wasm, new Uint8Array(0));
        break;
    case 'tampered-size-unchanged': {
        const bytes = readFileSync(entry.wasm);
        bytes[bytes.length - 1] ^= 0xff;
        writeFileSync(entry.wasm, bytes);
        break;
    }
    case 'appended':
        appendFileSync(entry.wasm, Buffer.from('junk'));
        break;
    case 'manifest-sha':
        writeFileSync(entry.manifest, expectedManifest(helloSha, hello.length, { sha: ZERO64 }));
        break;
    case 'manifest-size':
        writeFileSync(entry.manifest,
            expectedManifest(helloSha, hello.length, { size: hello.length + 1 }));
        break;
    case 'manifest-abi':
        writeFileSync(entry.manifest,
            expectedManifest(helloSha, hello.length, { abi: '2' }));
        break;
    case 'manifest-short':
        writeFileSync(entry.manifest,
            expectedManifest(helloSha, hello.length).split('\n').slice(0, 2).join('\n') + '\n');
        break;
    case 'manifest-extra':
        appendFileSync(entry.manifest, 'extra 1\n');
        break;
    case 'manifest-missing':
        unlinkSync(entry.manifest);
        break;
    case 'entry-directory':
        unlinkSync(entry.wasm);
        mkdirSync(entry.wasm);
        break;
    case 'entry-symlink':
        unlinkSync(entry.wasm);
        symlinkSync(absolute(helloArg), entry.wasm);
        break;
    default:
        throw new Error(`unknown damage: ${label}`);
    }
}

const damages = [
    'truncated', 'tampered-size-unchanged', 'appended', 'manifest-sha', 'manifest-size',
    'manifest-abi', 'manifest-short', 'manifest-extra', 'manifest-missing',
    'entry-directory', 'entry-symlink',
];
for (const label of damages) {
    const dir = `${corruptRoot}/${label}`;
    const prime = await runOnce({ path: helloArg }, dir);
    check(prime.result.cache === 'miss' && prime.out.equals(helloWanted),
        `${label}: the priming run is a clean miss`);
    const entry = cacheEntry(dir);
    damageEntry(entry, label);
    const damaged = await runOnce({ path: helloArg }, dir);
    check(damaged.result.cache === 'corrupt',
        `${label}: the damaged entry reports cache=corrupt`);
    check(damaged.result.exitCode === 0 && damaged.result.error === undefined
        && damaged.out.equals(helloWanted),
        `${label}: the freshly read source bytes still run`);
    const rebuilt = await runOnce({ path: helloArg }, dir);
    check(rebuilt.result.cache === 'hit', `${label}: the entry was rebuilt and hits again`);
    check(rebuilt.out.equals(helloWanted), `${label}: the rebuilt entry serves the right bytes`);
}

/* ------------------------------------------------------------------------- */
/* 7. A cache that cannot be written only warns and never fails the run.     */
/* ------------------------------------------------------------------------- */
console.log('== unwritable cache');
const cacheFile = `${WORK}/cache-is-a-file`;
writeFileSync(cacheFile, 'not a directory\n');
const fileCapture = await withCapturedStderr(() => runOnce({ path: helloArg }, cacheFile));
const fileWarnings = fileCapture.lines.filter((line) => line.startsWith('x64lang: cache: '));
check(fileWarnings.length === 1, 'an unwritable cacheDir prints exactly one warning');
check(fileWarnings[0] !== undefined && fileWarnings[0].includes('cannot write the wasm entry'),
    'the warning names the failed wasm entry write');
check(fileCapture.value.result.exitCode === 0
    && fileCapture.value.out.equals(helloWanted),
    'the run still succeeds with the freshly read bytes');
check(fileCapture.value.result.cache === 'miss' || fileCapture.value.result.cache === 'corrupt',
    'a failed cache write stays a non-fatal miss/corrupt');
check(readFileSync(cacheFile, 'utf8') === 'not a directory\n',
    'the file at cacheDir was not replaced');

if (typeof process.getuid === 'function' && process.getuid() !== 0) {
    const readOnly = `${WORK}/read-only`;
    mkdirSync(readOnly);
    chmodSync(readOnly, 0o500);
    const roCapture = await withCapturedStderr(() => runOnce({ path: helloArg }, readOnly));
    check(roCapture.value.result.exitCode === 0 && roCapture.value.out.equals(helloWanted),
        'a read-only cacheDir still runs the guest');
    check(roCapture.lines.some((line) => line.startsWith('x64lang: cache: ')),
        'a read-only cacheDir warns once instead of failing');
    chmodSync(readOnly, 0o700);
    rmSync(readOnly, { recursive: true, force: true });
}

/* ------------------------------------------------------------------------- */
/* 8. { url } end to end through a 127.0.0.1 server (no external network).   */
/* ------------------------------------------------------------------------- */
console.log('== { url } over http://127.0.0.1');
const server = createServer((request, response) => {
    if (request.url === '/hello.wasm') {
        response.writeHead(200, { 'content-type': 'application/wasm' });
        response.end(Buffer.from(hello));
        return;
    }
    response.writeHead(404);
    response.end('missing');
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const base = `http://127.0.0.1:${server.address().port}`;
const httpDir = `${WORK}/http`;
const httpFirst = await runOnce({ url: `${base}/hello.wasm` }, httpDir);
check(httpFirst.result.cache === 'miss' && httpFirst.out.equals(helloWanted),
    'a { url } source is fetched and cached on the first run');
check(readFileSync(cacheEntry(httpDir).wasm).equals(hello),
    'the { url } entry is the fetched source');
const httpSecond = await runOnce({ url: `${base}/hello.wasm` }, httpDir);
check(httpSecond.result.cache === 'hit' && httpSecond.out.equals(helloWanted),
    'the second { url } run is a hit with the same output');
const httpMissing = await rejection(() => createRuntime({
    wasm: { url: `${base}/missing.wasm` }, cacheDir: httpDir,
    stdout: collector().sink, stderr: collector().sink,
}));
check(httpMissing instanceof X64HostError && httpMissing.code === 'wasm',
    'a fetching { url } failure is X64HostError wasm');
server.closeAllConnections();
await new Promise((resolve) => server.close(resolve));

/* ------------------------------------------------------------------------- */
/* 9. Traps and cancellation keep the load-time cache state.                 */
/* ------------------------------------------------------------------------- */
console.log('== traps and cancellation');
const trapDir = `${WORK}/trap`;
const trapFirst = await runOnce({ path: badcallArg }, trapDir);
check(trapFirst.result.exitCode === 132 && trapFirst.result.error instanceof X64TrapError,
    'badcall still traps 132 with a cacheDir');
check(trapFirst.result.cache === 'miss', 'a trapping run reports its load-time cache state');
const trapSecond = await runOnce({ path: badcallArg }, trapDir);
check(trapSecond.result.cache === 'hit' && trapSecond.result.exitCode === 132,
    'the cached trap still exits 132');
check(trapSecond.result.error instanceof X64TrapError
    && trapSecond.result.error.panel === trapFirst.result.error.panel,
    'the trap panel is unchanged by the cache');
const plainTrap = await runOnce({ path: badcallArg }, null);
check(plainTrap.result.error instanceof X64TrapError
    && plainTrap.result.error.panel === trapFirst.result.error.panel,
    'the cached and uncached trap panels are identical');
check(isDeepStrictEqual(resultWithoutCache(trapSecond.result),
    resultWithoutCache(plainTrap.result)),
    'a trap result differs only in its cache field');

const abortDir = `${WORK}/abort`;
const controller = new AbortController();
controller.abort();
const abortFirst = await runOnce({ path: helloArg }, abortDir, { signal: controller.signal });
check(abortFirst.result.exitCode === 1 && abortFirst.result.error instanceof X64HostError
    && abortFirst.result.error.code === 'aborted',
    'an aborted run still reports exit 1 with code aborted');
check(abortFirst.result.cache === 'miss', 'the aborted run reports its load-time cache state');
const abortSecond = await runOnce({ path: helloArg }, abortDir, { signal: controller.signal });
check(abortSecond.result.cache === 'hit', 'a second aborted run hits the entry it loaded');

/* ------------------------------------------------------------------------- */
/* 10. Option validation: Node main thread only.                             */
/* ------------------------------------------------------------------------- */
console.log('== options');
const relative = await rejection(() => createRuntime({
    wasm: { path: helloArg }, cacheDir: 'rel/dir',
    stdout: collector().sink, stderr: collector().sink,
}));
check(relative instanceof X64HostError && relative.code === 'options',
    'a relative cacheDir is an options error');
const browserLike = await rejection(
    () => normaliseOptions({ wasm: hello, cacheDir: `${WORK}/x` }, { node: false }));
check(browserLike instanceof X64HostError && browserLike.code === 'options'
    && browserLike.message.includes('Node main thread'),
    'the capability check rejects cacheDir off the Node main thread');

const apiUrl = new URL('../js/api.mjs', import.meta.url).href;
const childPath = `${WORK}/browser-check.mjs`;
writeFileSync(childPath, `import { createRuntime } from ${JSON.stringify(apiUrl)};

/* Simulate a non-Node host: createRuntime probes process.versions.node. */
delete process.versions.node;
try {
    await createRuntime({ wasm: { path: ${JSON.stringify(absolute(helloArg))} },
        cacheDir: ${JSON.stringify(`${WORK}/browser`)} });
    console.log('RESOLVED');
} catch (error) {
    console.log('REJECTED ' + error.name + ' ' + error.code + ' ' + error.message);
}
`);
const child = spawnSync(process.execPath, [childPath], { encoding: 'utf8' });
check(child.status === 0, 'the browser-capability child exits 0');
const childOut = child.stdout === null ? '' : child.stdout;
check(childOut.includes('REJECTED X64HostError options')
    && childOut.includes('Node main thread'),
    'createRuntime rejects cacheDir when the Node probe is absent');
check(!existsSync(`${WORK}/browser`),
    'a rejected cacheDir leaves no cache directory behind');

console.log(`SUMMARY: ${CHECKS} checks`);
