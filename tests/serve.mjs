/* SPDX-License-Identifier: MIT */
/* tests/serve.mjs — the zero-dependency static server for the browser leg
 * (docs/m3-design.md §4.8). It binds 127.0.0.1 on an ephemeral port, serves
 * only regular files under the repository root with the MIME types the browser
 * runtime needs, and refuses traversal, absolute escapes and symlinks that
 * leave the root. `Cache-Control: no-store` keeps every run honest.
 *
 * Run directly it prints one `PORT <n>` line and exits 0 on SIGTERM/SIGINT;
 * tests import createServer({ root }) instead and get { server, port, url,
 * close }. */

import { readFileSync, realpathSync, statSync } from 'node:fs';
import { createServer as createHttpServer } from 'node:http';
import { extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const HOST = '127.0.0.1';
const REPO_ROOT = resolve(fileURLToPath(new URL('..', import.meta.url)));
const NOT_FOUND_BODY = Buffer.from('not found\n');

/* .html/.mjs/.js/.wasm/.json are the only types the harness depends on;
 * .mjs must be a JavaScript MIME or Chromium refuses the module worker
 * (§4.7). Everything else is deliberately opaque. */
const MIME_TYPES = new Map([
    ['.html', 'text/html'],
    ['.mjs', 'text/javascript'],
    ['.js', 'text/javascript'],
    ['.wasm', 'application/wasm'],
    ['.json', 'application/json'],
]);
const DEFAULT_MIME = 'application/octet-stream';

function mimeOf(path) {
    return MIME_TYPES.get(extname(path).toLowerCase()) ?? DEFAULT_MIME;
}

/* Decode the request target once and reject anything that could climb out of
 * the root: NUL, a literal "..", or a backslash (traversal on other hosts). */
function pathnameOf(requestUrl) {
    let pathname;
    try {
        pathname = decodeURIComponent(new URL(requestUrl, `http://${HOST}`).pathname);
    } catch {
        return null;
    }
    if (pathname.includes('\0') || pathname.includes('..') || pathname.includes('\\'))
        return null;
    return pathname;
}

/* Resolve one URL path to a regular file whose real path is under `root`. The
 * realpath check is what stops a symlink from escaping the repository. */
function resolveFile(root, pathname) {
    const candidate = resolve(root, `.${pathname}`);
    if (candidate !== root && !candidate.startsWith(root + sep))
        return null;
    let real;
    try {
        real = realpathSync(candidate);
    } catch {
        return null;
    }
    if (real !== root && !real.startsWith(root + sep))
        return null;
    let info;
    try {
        info = statSync(real);
    } catch {
        return null;
    }
    if (!info.isFile())
        return null;
    return real;
}

function sendNotFound(res, headOnly) {
    res.writeHead(404, {
        'Content-Type': 'text/plain',
        'Content-Length': String(NOT_FOUND_BODY.length),
        'Cache-Control': 'no-store',
    });
    res.end(headOnly ? undefined : NOT_FOUND_BODY);
}

function makeHandler(root) {
    return (req, res) => {
        const headOnly = req.method === 'HEAD';
        /* Only GET/HEAD: a directory listing or any other method is a 404. */
        if (req.method !== 'GET' && req.method !== 'HEAD') {
            sendNotFound(res, false);
            return;
        }
        const pathname = pathnameOf(req.url === undefined ? '/' : req.url);
        if (pathname === null) {
            sendNotFound(res, headOnly);
            return;
        }
        const file = resolveFile(root, pathname);
        if (file === null) {
            sendNotFound(res, headOnly);
            return;
        }
        let body;
        try {
            body = readFileSync(file);
        } catch {
            sendNotFound(res, headOnly);
            return;
        }
        res.writeHead(200, {
            'Content-Type': mimeOf(file),
            'Content-Length': String(body.length),
            'Cache-Control': 'no-store',
        });
        res.end(headOnly ? undefined : body);
    };
}

/**
 * Start the static server on 127.0.0.1:0. `root` defaults to the repository
 * root; the returned close() stops accepting, drops keep-alive sockets and is
 * safe to call twice.
 */
export async function createServer(options = {}) {
    const requested = options.root === undefined ? REPO_ROOT : resolve(String(options.root));
    const root = realpathSync(requested);
    const server = createHttpServer(makeHandler(root));

    await new Promise((resolvePromise, reject) => {
        const onError = (error) => reject(error);
        server.once('error', onError);
        server.listen(0, HOST, () => {
            server.removeListener('error', onError);
            resolvePromise();
        });
    });

    const address = server.address();
    const port = address !== null && typeof address === 'object' ? address.port : 0;
    const url = `http://${HOST}:${port}/`;
    let closing = null;

    function close() {
        if (closing === null) {
            closing = new Promise((resolvePromise) => {
                if (!server.listening) {
                    resolvePromise();
                    return;
                }
                server.close(() => resolvePromise());
                if (typeof server.closeAllConnections === 'function')
                    server.closeAllConnections();
            });
        }
        return closing;
    }

    return Object.freeze({ server, port, url, close });
}

/* True only when this file is the process entry point, so importing
 * createServer from a test never starts a listener by accident. */
function executedDirectly() {
    if (typeof process === 'undefined' || !Array.isArray(process.argv)
            || typeof process.argv[1] !== 'string')
        return false;
    try {
        return realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url));
    } catch {
        return false;
    }
}

async function main() {
    const serving = await createServer({ root: REPO_ROOT });
    process.stdout.write(`PORT ${serving.port}\n`);

    let stopping = false;
    function shutdown() {
        if (stopping)
            return;
        stopping = true;
        serving.close().then(() => process.exit(0), () => process.exit(1));
    }

    process.once('SIGTERM', shutdown);
    process.once('SIGINT', shutdown);
    return serving;
}

if (executedDirectly()) {
    main().catch((error) => {
        process.stderr.write(`serve.mjs: ${error.message}\n`);
        process.exit(1);
    });
}
