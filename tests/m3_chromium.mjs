/* SPDX-License-Identifier: MIT */
/* tests/m3_chromium.mjs — the offline browser leg (M3-5b, docs/m3-design.md
 * §4.7-§4.8, L25). Two modes:
 *
 *   --serve   unit-test tests/serve.mjs: the PORT line, MIME types, HEAD and
 *             no-store, directory and traversal rejection, the symlink
 *             realpath check and the exported createServer() helper. It never
 *             touches Chromium, so the server has evidence on a machine
 *             without a browser.
 *   <wasm>    run the parity fixture through the main-thread createRuntime and
 *             through tests/browser-runner.html in headless Chromium over CDP,
 *             then compare exitCode and the stdout/stderr hex byte-for-byte.
 *             The shell builds the fixture; this file only consumes it.
 *
 * The driver starts and stops everything itself: the static server, the
 * Chromium child and the CDP socket. Chromium missing is a skip; Chromium
 * present but a failed CDP run is a failure (§8.5). No network beyond
 * 127.0.0.1, no sleeps for synchronisation except the two protocol-mandated
 * startup polls (DevToolsActivePort and window.m3Result). */

import { spawn, spawnSync } from 'node:child_process';
import {
    existsSync,
    mkdirSync,
    mkdtempSync,
    readFileSync,
    rmSync,
    symlinkSync,
    unlinkSync,
    writeFileSync,
} from 'node:fs';
import { readFile } from 'node:fs/promises';
import { connect } from 'node:net';
import { basename, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

import { createRuntime } from '../js/api.mjs';
import { createServer } from './serve.mjs';

const ROOT = resolve(fileURLToPath(new URL('..', import.meta.url)));
const WORK = join(ROOT, 'build', 'm3-chromium');
const DEFAULT_WASM = join(WORK, 'args.wasm');

/* The same inputs on both sides: the driver serialises them into the page URL
 * so the browser cannot silently run something else. */
const ARGV = Object.freeze(['prog', 'alpha', 'beta']);
const ENV = Object.freeze({ FOO: 'bar' });
const STDIN_TEXT = 'ping\n';
const EXPECTED_EXIT = 7;
const STDERR_MARKER = 'chromium-parity: stderr\n';

const SERVER_START_MS = 10000;
const CHROMIUM_START_MS = 10000;
const CONNECT_MS = 10000;
const PARITY_MS = 30000;
const POLL_MS = 50;
const MAX_LOG = 8192;

const serveOnly = process.argv[2] === '--serve';
const wasmPath = serveOnly
    ? DEFAULT_WASM
    : resolve(process.argv[2] === undefined ? DEFAULT_WASM : process.argv[2]);

let checks = 0;
let failures = 0;

function ok(label) {
    checks += 1;
    console.log(`ok: ${label}`);
}

function fail(label, detail) {
    failures += 1;
    console.error(`FAIL: ${label}${detail === undefined ? '' : `: ${detail}`}`);
}

function check(condition, label, detail) {
    if (condition) {
        ok(label);
        return;
    }
    fail(label, detail);
}

function leg(name) {
    console.log(`-- ${name}`);
}

function delay(ms) {
    return new Promise((resolvePromise) => setTimeout(resolvePromise, ms));
}

function tail(text) {
    return text.length <= MAX_LOG ? text : text.slice(-MAX_LOG);
}

function errorMessage(error) {
    if (error !== null && error !== undefined && typeof error.message === 'string')
        return error.message;
    return String(error);
}

/* Emergency teardown: a `timeout` in tests/m3_chromium.sh must not leave a
 * Chromium or a static server behind. The normal path unregisters these. */
let liveServe = null;
let liveChrome = null;

function killLeftovers() {
    if (liveServe !== null) {
        try {
            liveServe.child.kill('SIGKILL');
        } catch {
            /* Already gone. */
        }
        liveServe = null;
    }
    if (liveChrome !== null) {
        try {
            liveChrome.child.kill('SIGKILL');
        } catch {
            /* Already gone. */
        }
        liveChrome = null;
    }
}

process.once('exit', killLeftovers);
process.once('SIGTERM', () => {
    killLeftovers();
    process.exit(1);
});
process.once('SIGINT', () => {
    killLeftovers();
    process.exit(1);
});

/* ------------------------------------------------------------------------- */
/* HTTP helpers: a raw socket client so the traversal paths are not
 * normalised away by fetch() before they reach the server. */

function rawRequest(port, target, method = 'GET') {
    return new Promise((resolvePromise, reject) => {
        const socket = connect({ host: '127.0.0.1', port });
        const chunks = [];
        let done = false;

        function settle(error, value) {
            if (done)
                return;
            done = true;
            socket.destroy();
            if (error !== null) {
                reject(error);
                return;
            }
            resolvePromise(value);
        }

        socket.setTimeout(5000, () => settle(
            new Error(`raw request timed out: ${method} ${target}`)));
        socket.on('connect', () => {
            socket.write(`${method} ${target} HTTP/1.1\r\n`
                + `Host: 127.0.0.1:${port}\r\nConnection: close\r\n\r\n`);
        });
        socket.on('error', (error) => settle(error));
        socket.on('data', (chunk) => chunks.push(chunk));
        socket.on('end', () => {
            const raw = Buffer.concat(chunks);
            const split = raw.indexOf('\r\n\r\n');
            const head = (split < 0 ? raw : raw.subarray(0, split)).toString('latin1');
            const body = split < 0 ? Buffer.alloc(0) : raw.subarray(split + 4);
            const lines = head.split('\r\n');
            const status = /^HTTP\/1\.[01] (\d{3})/.exec(lines[0] === undefined ? '' : lines[0]);
            const headers = new Map();
            for (const line of lines.slice(1)) {
                const at = line.indexOf(':');
                if (at > 0)
                    headers.set(line.slice(0, at).toLowerCase(), line.slice(at + 1).trim());
            }
            settle(null, {
                status: status === null ? 0 : Number(status[1]),
                headers,
                body,
            });
        });
    });
}

function portClosed(port) {
    return new Promise((resolvePromise) => {
        const socket = connect({ host: '127.0.0.1', port });
        const timer = setTimeout(() => {
            socket.destroy();
            resolvePromise(false);
        }, 1000);
        socket.on('connect', () => {
            clearTimeout(timer);
            socket.destroy();
            resolvePromise(false);
        });
        socket.on('error', () => {
            clearTimeout(timer);
            resolvePromise(true);
        });
    });
}

/* ------------------------------------------------------------------------- */
/* Static-server checks (--serve). */

function startServeProcess() {
    const child = spawn(process.execPath, [join(ROOT, 'tests', 'serve.mjs')], {
        cwd: ROOT,
        stdio: ['ignore', 'pipe', 'pipe'],
    });
    const logs = { stdout: '', stderr: '' };
    child.stdout.on('data', (chunk) => {
        logs.stdout = tail(logs.stdout + chunk);
    });
    child.stderr.on('data', (chunk) => {
        logs.stderr = tail(logs.stderr + chunk);
    });
    const page = { child, logs };
    return new Promise((resolvePromise, reject) => {
        let done = false;
        const timer = setTimeout(() => {
            if (done)
                return;
            done = true;
            child.kill('SIGKILL');
            reject(new Error(`tests/serve.mjs printed no PORT line in ${SERVER_START_MS} ms: `
                + logs.stderr));
        }, SERVER_START_MS);
        child.stdout.on('data', () => {
            const match = /^PORT (\d+)$/m.exec(logs.stdout);
            if (match === null || done)
                return;
            done = true;
            clearTimeout(timer);
            page.port = Number(match[1]);
            resolvePromise(page);
        });
        child.once('error', (error) => {
            if (done)
                return;
            done = true;
            clearTimeout(timer);
            reject(error);
        });
        child.once('exit', (code) => {
            if (done)
                return;
            done = true;
            clearTimeout(timer);
            reject(new Error(`tests/serve.mjs exited before printing PORT (${String(code)}): `
                + logs.stderr));
        });
    });
}

function waitForExit(child, timeoutMs) {
    if (child.exitCode !== null || child.signalCode !== null)
        return Promise.resolve(true);
    return new Promise((resolvePromise) => {
        let done = false;
        const timer = setTimeout(() => {
            if (done)
                return;
            done = true;
            child.removeListener('exit', onExit);
            resolvePromise(false);
        }, timeoutMs);
        function onExit() {
            if (done)
                return;
            done = true;
            clearTimeout(timer);
            resolvePromise(true);
        }
        child.once('exit', onExit);
    });
}

async function stopServe(page) {
    if (page === null || page === undefined)
        return null;
    if (page.child.exitCode === null && page.child.signalCode === null)
        page.child.kill('SIGTERM');
    const exited = await waitForExit(page.child, 5000);
    if (!exited) {
        page.child.kill('SIGKILL');
        await waitForExit(page.child, 2000);
        return 'SIGKILL';
    }
    return page.child.exitCode;
}

async function runServeChecks() {
    leg('server');
    mkdirSync(WORK, { recursive: true });
    const probePath = join(WORK, `mime-probe-${process.pid}.wasm`);
    const escapePath = join(WORK, `escape-${process.pid}.json`);
    let started = null;
    let helper = null;

    try {
        started = await startServeProcess();
        liveServe = started;
        ok(`tests/serve.mjs prints PORT ${started.port}`);
        check(Number.isInteger(started.port) && started.port > 0,
            'the PORT line names a real ephemeral port');

        /* The reusable helper: shape, one real fetch and idempotent close. */
        helper = await createServer({ root: ROOT });
        check(typeof helper.server === 'object' && helper.server !== null
            && typeof helper.close === 'function'
            && typeof helper.port === 'number' && helper.port > 0,
            'createServer({root}) returns {server, port, url, close}');
        check(helper.url === `http://127.0.0.1:${helper.port}/`,
            'createServer({root}).url points at 127.0.0.1', helper.url);
        const helperResponse = await fetch(`${helper.url}package.json`, { cache: 'no-store' });
        check(helperResponse.status === 200
            && helperResponse.headers.get('content-type') === 'application/json',
            'the exported server serves /package.json as application/json');
        await helper.close();
        check(helper.server.listening === false,
            'createServer().close() stops the listener');
        await helper.close();
        ok('createServer().close() is idempotent twice');
        helper = null;

        const port = started.port;
        const html = await rawRequest(port, '/tests/browser-runner.html');
        check(html.status === 200, 'GET /tests/browser-runner.html is 200', html.status);
        check(html.headers.get('content-type') === 'text/html',
            'the .html MIME is text/html', html.headers.get('content-type'));
        check(html.headers.get('cache-control') === 'no-store',
            'GET responses carry Cache-Control: no-store',
            html.headers.get('cache-control'));
        check(html.body.includes(Buffer.from('browser-runner.mjs')),
            'the served page loads tests/browser-runner.mjs');

        const head = await rawRequest(port, '/tests/browser-runner.html', 'HEAD');
        check(head.status === 200 && head.body.length === 0,
            'HEAD returns the status and no body', `${head.status}/${head.body.length}`);
        check(head.headers.get('content-length') === String(html.body.length),
            'HEAD reports the same Content-Length as GET',
            `${head.headers.get('content-length')} vs ${html.body.length}`);
        check(head.headers.get('content-type') === 'text/html'
            && head.headers.get('cache-control') === 'no-store',
            'HEAD keeps the MIME and no-store headers');

        const module = await rawRequest(port, '/js/api.mjs');
        check(module.status === 200 && module.headers.get('content-type') === 'text/javascript',
            'the .mjs MIME is text/javascript', module.headers.get('content-type'));

        const json = await rawRequest(port, '/package.json');
        check(json.status === 200 && json.headers.get('content-type') === 'application/json',
            'the .json MIME is application/json', json.headers.get('content-type'));

        const opaque = await rawRequest(port, '/LICENSE');
        check(opaque.status === 200
            && opaque.headers.get('content-type') === 'application/octet-stream',
            'other extensions are application/octet-stream',
            opaque.headers.get('content-type'));

        writeFileSync(probePath, Buffer.from([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]));
        const wasm = await rawRequest(port, `/build/m3-chromium/${basename(probePath)}`);
        check(wasm.status === 200 && wasm.headers.get('content-type') === 'application/wasm',
            'the .wasm MIME is application/wasm', wasm.headers.get('content-type'));

        const traversal = await rawRequest(port, '/../etc/passwd');
        check(traversal.status === 404, 'a literal .. path is rejected', traversal.status);
        const encoded = await rawRequest(port, '/%2e%2e/etc/passwd');
        check(encoded.status === 404, 'a percent-encoded .. path is rejected', encoded.status);
        const nested = await rawRequest(port, '/tests/../../etc/passwd');
        check(nested.status === 404, 'a nested .. path is rejected', nested.status);
        const absolute = await rawRequest(port, '/etc/passwd');
        check(absolute.status === 404, 'an absolute-looking path outside the root is 404',
            absolute.status);

        const rootDir = await rawRequest(port, '/');
        check(rootDir.status === 404, 'the root is not a directory listing', rootDir.status);
        const testsDir = await rawRequest(port, '/tests');
        check(testsDir.status === 404, 'a directory is not listed', testsDir.status);
        const missing = await rawRequest(port, '/no-such-file.txt');
        check(missing.status === 404, 'a missing file is 404', missing.status);
        const posted = await rawRequest(port, '/package.json', 'POST');
        check(posted.status === 404, 'a non-GET/HEAD method is rejected', posted.status);

        let symlinked = false;
        try {
            symlinkSync('/etc/passwd', escapePath);
            symlinked = true;
        } catch (error) {
            console.log(`skip: symlink check unavailable: ${errorMessage(error)}`);
        }
        if (symlinked) {
            const escape = await rawRequest(port, `/build/m3-chromium/${basename(escapePath)}`);
            check(escape.status === 404,
                'a symlink outside the root is not followed', escape.status);
            unlinkSync(escapePath);
        }

        const exitCode = await stopServe(started);
        check(exitCode === 0, 'tests/serve.mjs exits 0 on SIGTERM', String(exitCode));
        check(await portClosed(port), 'tests/serve.mjs closes the listener on SIGTERM');
        liveServe = null;
        started = null;
    } catch (error) {
        fail('the static-server checks threw', errorMessage(error));
    } finally {
        if (started !== null)
            await stopServe(started);
        liveServe = null;
        if (helper !== null)
            await helper.close();
        rmSync(probePath, { force: true });
        rmSync(escapePath, { force: true });
    }
}

/* ------------------------------------------------------------------------- */
/* Chromium detection and lifecycle. */

function chromiumStatus() {
    const configured = process.env.CHROMIUM || process.env.X64LANG_CHROMIUM;
    const command = configured === undefined || configured === ''
        ? 'chromium' : configured;
    const probe = spawnSync(command, ['--version'], { encoding: 'utf8', timeout: 10000 });
    if (probe.error !== null && probe.error !== undefined) {
        if (probe.error.code === 'ENOENT')
            return { missing: true, command };
        return { missing: false, command, error: errorMessage(probe.error) };
    }
    if (probe.status !== 0) {
        return {
            missing: false,
            command,
            error: `--version exited ${String(probe.status)}: ${String(probe.stderr)}`,
        };
    }
    return { missing: false, command, version: String(probe.stdout).trim() };
}

async function launchChromium(command) {
    mkdirSync(WORK, { recursive: true });
    /* A fresh profile per launch. Reusing one directory leaves Chromium's
     * SingletonLock/SingletonSocket behind; when that lock names a pid that is
     * gone the next launch silently exits before writing DevToolsActivePort. */
    const userDataDir = mkdtempSync(join(WORK, 'chrome-'));
    const portFile = join(userDataDir, 'DevToolsActivePort');
    rmSync(portFile, { force: true });

    const args = [
        '--headless=new',
        '--no-sandbox',
        '--disable-gpu',
        '--remote-debugging-port=0',
        `--user-data-dir=${userDataDir}`,
        '--no-first-run',
        '--disable-background-networking',
        '--disable-sync',
        '--disable-component-update',
        '--metrics-recording-only',
        '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
    ];
    const child = spawn(command, args, {
        cwd: ROOT,
        stdio: ['ignore', 'pipe', 'pipe'],
    });
    const page = {
        child,
        portFile,
        userDataDir,
        logs: { stdout: '', stderr: '' },
        exited: false,
    };
    child.stdout.on('data', (chunk) => {
        page.logs.stdout = tail(page.logs.stdout + chunk);
    });
    child.stderr.on('data', (chunk) => {
        page.logs.stderr = tail(page.logs.stderr + chunk);
    });
    child.once('exit', () => {
        page.exited = true;
    });
    return page;
}

async function waitForDevToolsPort(page) {
    const deadline = Date.now() + CHROMIUM_START_MS;
    for (;;) {
        if (page.exited)
            throw new Error('chromium exited before writing DevToolsActivePort: '
                + page.logs.stderr);
        let text = '';
        try {
            text = await readFile(page.portFile, 'utf8');
        } catch {
            /* Not written yet. */
        }
        const lines = text.split('\n')
            .map((line) => line.trim())
            .filter((line) => line.length > 0);
        if (lines.length > 0) {
            const port = Number.parseInt(lines[0], 10);
            if (Number.isInteger(port) && port > 0)
                return { port, browserPath: lines.length > 1 ? lines[1] : null };
        }
        if (Date.now() >= deadline) {
            throw new Error(`chromium wrote no usable DevToolsActivePort in `
                + `${CHROMIUM_START_MS} ms: ${page.logs.stderr}`);
        }
        await delay(POLL_MS);
    }
}

async function stopChromium(page) {
    if (page === null || page === undefined)
        return;
    if (page.child.exitCode === null && page.child.signalCode === null)
        page.child.kill('SIGTERM');
    if (!await waitForExit(page.child, 5000)) {
        page.child.kill('SIGKILL');
        await waitForExit(page.child, 2000);
    }
}

/* ------------------------------------------------------------------------- */
/* CDP client over Node's global WebSocket. */

class Cdp {
    constructor(socket) {
        this.socket = socket;
        this.pending = new Map();
        this.nextId = 1;
        this.exceptions = [];
        socket.addEventListener('message', (event) => this.onMessage(event));
        socket.addEventListener('close', () => this.onClose());
    }

    onMessage(event) {
        const text = typeof event.data === 'string'
            ? event.data : Buffer.from(event.data).toString('utf8');
        let message;
        try {
            message = JSON.parse(text);
        } catch {
            return;
        }
        if (message.id === undefined) {
            this.onEvent(message);
            return;
        }
        const entry = this.pending.get(message.id);
        if (entry === undefined)
            return;
        this.pending.delete(message.id);
        if (entry.timer !== null)
            clearTimeout(entry.timer);
        if (message.error !== undefined && message.error !== null) {
            entry.reject(new Error(`${entry.method}: ${String(message.error.message)}`));
            return;
        }
        entry.resolve(message.result === undefined ? {} : message.result);
    }

    onEvent(message) {
        if (message.method !== 'Runtime.exceptionThrown')
            return;
        const details = message.params === undefined || message.params === null
            ? null : message.params.exceptionDetails;
        if (details === null || details === undefined)
            return;
        const exception = details.exception;
        const text = exception !== undefined && exception !== null
            && typeof exception.description === 'string'
            ? exception.description : String(details.text);
        this.exceptions.push(text);
    }

    onClose() {
        for (const entry of this.pending.values()) {
            if (entry.timer !== null)
                clearTimeout(entry.timer);
            entry.reject(new Error(`${entry.method}: the CDP socket closed`));
        }
        this.pending.clear();
    }

    send(method, params = {}, sessionId = undefined, timeoutMs = CONNECT_MS) {
        const id = this.nextId;
        this.nextId += 1;
        const payload = { id, method, params };
        if (sessionId !== undefined)
            payload.sessionId = sessionId;
        return new Promise((resolvePromise, reject) => {
            let timer = null;
            if (timeoutMs > 0) {
                timer = setTimeout(() => {
                    this.pending.delete(id);
                    reject(new Error(`${method}: timed out after ${timeoutMs} ms`));
                }, timeoutMs);
            }
            this.pending.set(id, { resolve: resolvePromise, reject, method, timer });
            try {
                this.socket.send(JSON.stringify(payload));
            } catch (error) {
                clearTimeout(timer);
                this.pending.delete(id);
                reject(error);
            }
        });
    }

    consoleText() {
        return this.exceptions.length === 0
            ? '' : `\n${this.exceptions.slice(-5).join('\n')}`;
    }

    close() {
        try {
            this.socket.close();
        } catch {
            /* Already closed. */
        }
    }
}

async function openSocket(url) {
    const socket = new WebSocket(url);
    await new Promise((resolvePromise, reject) => {
        let done = false;
        const timer = setTimeout(() => {
            if (done)
                return;
            done = true;
            reject(new Error(`timed out opening the CDP socket after ${CONNECT_MS} ms`));
        }, CONNECT_MS);
        socket.addEventListener('open', () => {
            if (done)
                return;
            done = true;
            clearTimeout(timer);
            resolvePromise();
        }, { once: true });
        socket.addEventListener('error', () => {
            if (done)
                return;
            done = true;
            clearTimeout(timer);
            reject(new Error('the CDP socket reported an error while connecting'));
        }, { once: true });
    });
    return new Cdp(socket);
}

async function browserSocketUrl(port) {
    const response = await fetch(`http://127.0.0.1:${port}/json/version`, {
        signal: AbortSignal.timeout(CONNECT_MS),
    });
    if (!response.ok)
        throw new Error(`/json/version answered HTTP ${response.status}`);
    const version = await response.json();
    if (version === null || typeof version.webSocketDebuggerUrl !== 'string')
        throw new Error('/json/version carries no webSocketDebuggerUrl');
    return version.webSocketDebuggerUrl;
}

/* The page assigns window.m3Result inside a module script, so the first polls
 * legitimately see undefined. Once it is a Promise, awaitPromise makes each
 * call wait for the settlement (bounded by the §4.8 30 s deadline). */
async function evaluateResult(cdp, sessionId, deadline) {
    for (;;) {
        const remaining = deadline - Date.now();
        if (remaining <= 0)
            throw new Error(`window.m3Result did not settle within ${PARITY_MS} ms`);
        let reply;
        try {
            reply = await cdp.send('Runtime.evaluate', {
                expression: 'window.m3Result',
                awaitPromise: true,
                returnByValue: true,
            }, sessionId, remaining);
        } catch (error) {
            throw new Error(`Runtime.evaluate failed: ${errorMessage(error)}${cdp.consoleText()}`);
        }
        const details = reply.exceptionDetails;
        if (details !== undefined && details !== null) {
            const exception = details.exception;
            const text = exception !== undefined && exception !== null
                && typeof exception.description === 'string'
                ? exception.description : String(details.text);
            throw new Error(`window.m3Result rejected: ${text}${cdp.consoleText()}`);
        }
        const result = reply.result;
        if (result !== undefined && result !== null && result.value !== undefined)
            return result.value;
        await delay(POLL_MS);
    }
}

/* ------------------------------------------------------------------------- */
/* The Node reference and the parity comparison. */

async function runNodeReference(wasmBytes) {
    leg('node reference');
    const runtime = await createRuntime({
        wasm: wasmBytes,
        argv: [...ARGV],
        env: { ...ENV },
        stdin: new TextEncoder().encode(STDIN_TEXT),
    });
    let result;
    try {
        result = await runtime.run();
    } finally {
        await runtime.dispose();
    }
    const stdout = Buffer.from(result.stdoutBytes).toString('hex');
    const stderr = Buffer.from(result.stderrBytes).toString('hex');
    const text = Buffer.from(result.stdoutBytes).toString('utf8');
    check(result.exitCode === EXPECTED_EXIT,
        `createRuntime exits ${EXPECTED_EXIT}`, String(result.exitCode));
    check(result.cache === 'off', "createRuntime reports cache 'off'", String(result.cache));
    check(text.includes('argc=3\n'), 'the fixture reads argc from the initial stack',
        JSON.stringify(text));
    check(text.includes('argv[0]=prog\n') && text.includes('argv[1]=alpha\n')
        && text.includes('argv[2]=beta\n'),
        'the fixture reads argv[0..2] from the initial stack', JSON.stringify(text));
    check(text.includes('env[0]=FOO=bar\n'),
        'the fixture reads env[0] from the initial stack', JSON.stringify(text));
    check(text.includes('stdin=ping'), 'the fixture reads stdin', JSON.stringify(text));
    check(stderr === Buffer.from(STDERR_MARKER).toString('hex'),
        'the fixture writes the stderr marker');
    console.log(`PARITY: node exit=${result.exitCode} cache=${result.cache} `
        + `stdout=${stdout} stderr=${stderr}`);
    return {
        exitCode: result.exitCode,
        stdout,
        stderr,
        cache: result.cache,
    };
}

function sameResult(reference, browser) {
    return browser.exitCode === reference.exitCode
        && browser.stdout === reference.stdout
        && browser.stderr === reference.stderr
        && browser.cache === reference.cache;
}

async function runParity() {
    const status = chromiumStatus();

    if (status.missing) {
        console.log('skip: chromium not found');
        return;
    }
    if (status.error !== undefined) {
        fail('chromium is installed but cannot run', status.error);
        return;
    }
    leg('chromium');
    const versionLine = status.version.split('\n')[0];
    ok(`chromium --version: ${versionLine === '' ? status.command : versionLine}`);

    if (!existsSync(wasmPath)) {
        fail('the parity fixture is missing',
            `${wasmPath}; tests/m3_chromium.sh builds it with clang`);
        return;
    }
    const within = relative(ROOT, wasmPath);
    if (within.length === 0 || within.startsWith('..') || within.includes(`..${sep}`)) {
        fail('the parity fixture is outside the served root', wasmPath);
        return;
    }

    let reference;
    try {
        reference = await runNodeReference(readFileSync(wasmPath));
    } catch (error) {
        fail('the Node reference threw', errorMessage(error));
        return;
    }

    const serving = await createServer({ root: ROOT });
    let page = null;
    let cdp = null;
    try {
        page = await launchChromium(status.command);
        liveChrome = page;
        const devtools = await waitForDevToolsPort(page);
        ok(`chromium wrote DevToolsActivePort ${devtools.port}`);
        const socketUrl = await browserSocketUrl(devtools.port);
        cdp = await openSocket(socketUrl);
        ok('connected to the browser CDP socket');

        const runnerUrl = new URL('tests/browser-runner.html', serving.url);
        runnerUrl.searchParams.set('wasm', `/${within.split(sep).join('/')}`);
        runnerUrl.searchParams.set('argv', JSON.stringify(ARGV));
        runnerUrl.searchParams.set('env', JSON.stringify(ENV));
        runnerUrl.searchParams.set('stdin', STDIN_TEXT);

        const created = await cdp.send('Target.createTarget', { url: runnerUrl.href });
        const targetId = created.targetId;
        if (typeof targetId !== 'string')
            throw new Error('Target.createTarget returned no targetId');
        const attached = await cdp.send('Target.attachToTarget',
            { targetId, flatten: true });
        const sessionId = attached.sessionId;
        if (typeof sessionId !== 'string')
            throw new Error('Target.attachToTarget returned no sessionId');
        await cdp.send('Runtime.enable', {}, sessionId);
        ok('opened tests/browser-runner.html in a fresh target');

        const browser = await evaluateResult(cdp, sessionId, Date.now() + PARITY_MS);
        if (browser === null || typeof browser !== 'object') {
            fail('window.m3Result is not a result object', JSON.stringify(browser));
            return;
        }
        if (browser.error !== undefined && browser.error !== null) {
            const name = typeof browser.error.name === 'string' ? browser.error.name : 'Error';
            const message = typeof browser.error.message === 'string'
                ? browser.error.message : String(browser.error);
            fail('the browser worker reported an error',
                `${name}: ${message}${cdp.consoleText()}`);
            return;
        }
        console.log(`PARITY: browser exit=${String(browser.exitCode)} `
            + `cache=${String(browser.cache)} stdout=${String(browser.stdout)} `
            + `stderr=${String(browser.stderr)}`);
        check(browser.exitCode === reference.exitCode,
            `browser exitCode matches Node (${reference.exitCode})`,
            String(browser.exitCode));
        check(browser.stdout === reference.stdout,
            'browser stdout is byte-identical to Node');
        check(browser.stderr === reference.stderr,
            'browser stderr is byte-identical to Node');
        check(browser.cache === 'off', "browser cache is 'off'", String(browser.cache));
        if (sameResult(reference, browser))
            console.log('PARITY: matched (exitCode + stdout/stderr hex byte-identical)');
    } catch (error) {
        fail('the Chromium CDP run failed',
            `${errorMessage(error)}${cdp === null ? '' : cdp.consoleText()}`);
        if (page !== null)
            console.log(`chromium log: ${page.logs.stderr}`);
    } finally {
        if (cdp !== null) {
            try {
                await cdp.send('Browser.close', {}, undefined, 2000);
            } catch {
                /* The browser may already be gone; the child is killed below. */
            }
            cdp.close();
        }
        if (page !== null) {
            await stopChromium(page);
            liveChrome = null;
            console.log(`ok: chromium stopped (pid ${page.child.pid})`);
        }
        if (page !== null && typeof page.userDataDir === 'string') {
            try {
                rmSync(page.userDataDir, { recursive: true, force: true, maxRetries: 3 });
            } catch {
                /* Best effort: a stray profile directory must not fail the run. */
            }
        }
        await serving.close();
    }
}

/* ------------------------------------------------------------------------- */

async function main() {
    if (serveOnly) {
        await runServeChecks();
        console.log(`SUMMARY: ${checks} checks`);
        if (failures === 0)
            console.log('SERVE: PASS');
        process.exitCode = failures === 0 ? 0 : 1;
        return;
    }
    await runParity();
    console.log(`SUMMARY: ${checks} checks`);
    process.exitCode = failures === 0 ? 0 : 1;
}

main().catch((error) => {
    fail('the harness itself failed', error !== null && typeof error === 'object'
        && typeof error.stack === 'string' ? error.stack : errorMessage(error));
    console.log(`SUMMARY: ${checks} checks`);
    process.exitCode = 1;
});
