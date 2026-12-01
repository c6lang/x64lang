/* SPDX-License-Identifier: MIT */
/* tests/browser-runner.mjs — the in-page half of the Chromium leg
 * (docs/m3-design.md §4.7-§4.8). It fetches the parity fixture from the same
 * origin, runs it through the public worker API with a real module Worker and
 * publishes the promise as window.m3Result for the CDP driver.
 *
 * The driver passes argv/env/stdin/wasm as query parameters so the browser and
 * the Node reference run the exact same inputs; without them the page falls
 * back to the §4.8 example. Every failure becomes a resolved result with an
 * `error` record, so window.m3Result never stays pending because of a throw.
 * No shared memory, no dynamic code evaluation, no cross-origin requests. */

import {
    createBrowserWorkerFactory,
    createWorkerRuntime,
    workerUrl,
} from '../js/api.mjs';

const DEFAULT_WASM = '/build/m3-chromium/args.wasm';
const DEFAULT_ARGV = ['prog', 'alpha', 'beta'];
const DEFAULT_ENV = { FOO: 'bar' };
const DEFAULT_STDIN = 'ping\n';
const HEX = '0123456789abcdef';

function parseJson(text, fallback) {
    if (text === null || text.length === 0)
        return fallback;
    try {
        return JSON.parse(text);
    } catch {
        return fallback;
    }
}

/* The driver owns the real values; the defaults keep the page runnable by hand
 * at the §4.8 example inputs. */
function readConfig() {
    const params = new URLSearchParams(location.search);
    const argv = parseJson(params.get('argv'), DEFAULT_ARGV);
    const env = parseJson(params.get('env'), DEFAULT_ENV);
    return {
        wasm: params.get('wasm') === null || params.get('wasm') === ''
            ? DEFAULT_WASM : params.get('wasm'),
        argv: Array.isArray(argv) ? argv : DEFAULT_ARGV,
        env: env !== null && typeof env === 'object' && !Array.isArray(env)
            ? env : DEFAULT_ENV,
        stdin: params.get('stdin') === null ? DEFAULT_STDIN : params.get('stdin'),
    };
}

function hex(bytes) {
    const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
    let text = '';
    for (let i = 0; i < view.length; i += 1) {
        const byte = view[i];
        text += HEX[byte >> 4] + HEX[byte & 0x0f];
    }
    return text;
}

function errorInfo(error) {
    if (error === null || error === undefined)
        return { name: 'Error', message: String(error), code: null };
    return {
        name: typeof error.name === 'string' ? error.name : 'Error',
        message: typeof error.message === 'string' ? error.message : String(error),
        code: typeof error.code === 'string' ? error.code : null,
    };
}

function setStatus(text) {
    const status = document.getElementById('m3-status');
    if (status !== null)
        status.textContent = text;
}

window.m3Result = (async () => {
    const config = readConfig();
    let runtime = null;
    try {
        const response = await fetch(config.wasm, { cache: 'no-store' });
        if (!response.ok)
            throw new Error(`cannot fetch ${config.wasm}: HTTP ${response.status}`);
        const wasm = await response.arrayBuffer();
        runtime = await createWorkerRuntime({
            workerFactory: createBrowserWorkerFactory(workerUrl),
            wasm,
            argv: config.argv,
            env: config.env,
            stdin: new TextEncoder().encode(config.stdin),
        });
        const result = await runtime.run();
        const output = {
            exitCode: result.exitCode,
            stdout: hex(result.stdoutBytes),
            stderr: hex(result.stderrBytes),
            cache: result.cache,
        };
        if (result.error !== undefined && result.error !== null)
            output.error = errorInfo(result.error);
        setStatus(output.error === undefined ? `exit ${output.exitCode}` : 'error');
        return output;
    } catch (error) {
        setStatus('error');
        return { error: errorInfo(error) };
    } finally {
        if (runtime !== null)
            await runtime.dispose();
    }
})();
