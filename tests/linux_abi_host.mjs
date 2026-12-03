#!/usr/bin/env node
/* SPDX-License-Identifier: MIT */
/*
 * tests/linux_abi_host.mjs -- acceptance helper for the opt-in X64_LINUX_ABI
 * variant of wasm/x64_runtime.c (scripts/build-wasm.sh --linux-abi).
 *
 * The variant's whole point is its import surface and its behaviour through
 * the canonical c6os `linux.syscall` entry, so this helper checks both:
 *
 *   node tests/linux_abi_host.mjs --guest build/hello-linux-abi.wasm \
 *        --bytes 27 --sha256 <hex> --exit 0 [--c6os <kernel.wasm>]
 *
 * It asserts the guest's WebAssembly imports are exactly one function,
 * `linux.syscall`, runs the guest through the rtos-c6 loader
 * (tools/wasm-linux-abi/run-x64lang-guest.mjs), and compares the captured
 * bytes (the loader merges fd 1 and fd 2 into one stream), the sha256, the
 * exit code and the exit syscall number.
 *
 * The default build is checked without running it:
 *
 *   node tests/linux_abi_host.mjs --guest build/hello.wasm --default-imports
 *
 * which requires exactly the ten `env.__x64_host_*` imports and nothing else.
 *
 * Environment:
 *   C6OS_ROOT              rtos-c6 checkout (default /home/winger/rtos-c6)
 *   WASM_LINUX_ABI_C6OS    kernel wasm (default $C6OS_ROOT/build/wasm-core/c6os.wasm)
 *   NODE                   node binary (default node)
 */

import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const X64LANG_ROOT = path.resolve(HERE, '..');
const C6OS_ROOT = path.resolve(process.env.C6OS_ROOT || '/home/winger/rtos-c6');
const RUNNER = path.join(C6OS_ROOT, 'tools/wasm-linux-abi/run-x64lang-guest.mjs');
const NODE = process.env.NODE || process.env.NODE_BIN || 'node';

const DEFAULT_IMPORTS = [
	'env.__x64_host_exit',
	'env.__x64_host_fd_write',
	'env.__x64_host_argc',
	'env.__x64_host_envc',
	'env.__x64_host_env',
	'env.__x64_host_arg',
	'env.__x64_host_clock_gettime',
	'env.__x64_host_getpid',
	'env.__x64_host_fd_close',
	'env.__x64_host_fd_read',
];

function fail(message) {
	console.error(`FAIL: ${message}`);
	process.exit(1);
}

function parseArgs(argv) {
	const opts = {
		guest: '',
		c6os: process.env.WASM_LINUX_ABI_C6OS || '',
		bytes: null,
		sha256: '',
		hex: '',
		exit: null,
		exitNr: null,
		defaultImports: false,
	};
	for (let i = 0; i < argv.length; i += 1) {
		const arg = argv[i];
		const next = () => {
			if (i + 1 >= argv.length) fail(`${arg} needs a value`);
			i += 1;
			return argv[i];
		};
		switch (arg) {
			case '--guest':
				opts.guest = next();
				break;
			case '--c6os':
				opts.c6os = next();
				break;
			case '--bytes':
				opts.bytes = Number(next());
				break;
			case '--sha256':
				opts.sha256 = next();
				break;
			case '--hex':
				opts.hex = next();
				break;
			case '--exit':
				opts.exit = Number(next());
				break;
			case '--exit-nr':
				opts.exitNr = Number(next());
				break;
			case '--default-imports':
				opts.defaultImports = true;
				break;
			case '-h':
			case '--help':
				console.log(
					'usage: tests/linux_abi_host.mjs --guest <wasm> [--bytes N] ' +
						'[--sha256 HEX] [--hex HEX] [--exit N] [--exit-nr N] ' +
						'[--c6os <kernel.wasm>] | --default-imports'
				);
				process.exit(0);
				break;
			default:
				fail(`unknown argument ${arg}`);
		}
	}
	return opts;
}

function importsOf(guest) {
	const module = new WebAssembly.Module(fs.readFileSync(guest));
	return WebAssembly.Module.imports(module).map((imp) =>
		`${imp.module}.${imp.name}`
	);
}

function checkImports(guest, opts) {
	const imports = importsOf(guest);
	if (opts.defaultImports) {
		if (imports.length !== DEFAULT_IMPORTS.length) {
			fail(
				`default guest must import exactly ${DEFAULT_IMPORTS.length} ` +
					`functions, got ${imports.length}: ${imports.join(',')}`
			);
		}
		const want = [...DEFAULT_IMPORTS].sort().join(',');
		const got = [...imports].sort().join(',');
		if (got !== want) {
			fail(`default guest imports are not the ten env services: ${got}`);
		}
		console.log(`imports=10 env.__x64_host_*`);
		return null;
	}
	if (imports.length !== 1 || imports[0] !== 'linux.syscall') {
		fail(
			'canonical guest must import exactly linux.syscall(function), got ' +
				(imports.join(',') || '(none)')
		);
	}
	console.log('imports=1 linux.syscall');
	return imports;
}

function runGuest(guest, opts) {
	const kernel = opts.c6os || path.join(C6OS_ROOT, 'build/wasm-core/c6os.wasm');
	if (!fs.existsSync(RUNNER)) fail(`rtos-c6 loader not found: ${RUNNER}`);
	if (!fs.existsSync(kernel)) fail(`kernel wasm not found: ${kernel}`);
	const res = spawnSync(NODE, [RUNNER], {
		cwd: C6OS_ROOT,
		env: {
			...process.env,
			WASM_LINUX_ABI_C6OS: kernel,
			WASM_LINUX_ABI_GUEST: path.resolve(guest),
		},
		encoding: 'utf8',
		maxBuffer: 64 * 1024 * 1024,
	});
	const out = `${res.stdout || ''}${res.stderr || ''}`;
	if (res.status !== 0) {
		console.error(out);
		fail(`loader exited ${res.status}`);
	}
	if (!out.includes('PASS: wasm-linux-abi x64lang-shaped guest')) {
		console.error(out);
		fail('loader did not print PASS');
	}

	const hexMatch = out.match(/^stdout_hex=([0-9a-f]*)$/m);
	if (!hexMatch) {
		console.error(out);
		fail('loader printed no stdout_hex');
	}
	const bytes = Buffer.from(hexMatch[1], 'hex');
	const byteMatch = out.match(/stdout_bytes=(\d+)/);
	if (!byteMatch) {
		console.error(out);
		fail('loader printed no stdout_bytes');
	}
	const exitMatch = out.match(/guest_exit=(\d+)/);
	const exitNrMatch = out.match(/exit_nr=(\d+)/);
	if (!exitMatch || !exitNrMatch) {
		console.error(out);
		fail('loader printed no guest exit result');
	}
	const gotBytes = bytes.length;
	const gotExit = Number(exitMatch[1]);
	const gotExitNr = Number(exitNrMatch[1]);
	const gotSha = createHash('sha256').update(bytes).digest('hex');

	console.log(
		`stdout_bytes=${gotBytes} exit=${gotExit} exit_nr=${gotExitNr} sha256=${gotSha}`
	);

	if (byteMatch[1] !== String(gotBytes)) {
		fail(`loader byte count ${byteMatch[1]} != decoded ${gotBytes}`);
	}
	if (opts.bytes !== null && gotBytes !== opts.bytes) {
		fail(`stdout ${gotBytes} bytes, expected ${opts.bytes}`);
	}
	if (opts.hex && hexMatch[1] !== opts.hex) {
		fail(`stdout_hex ${hexMatch[1]}, expected ${opts.hex}`);
	}
	if (opts.sha256 && gotSha !== opts.sha256) {
		fail(`stdout sha256 ${gotSha}, expected ${opts.sha256}`);
	}
	if (opts.exit !== null && gotExit !== opts.exit) {
		fail(`guest exit ${gotExit}, expected ${opts.exit}`);
	}
	if (opts.exitNr !== null && gotExitNr !== opts.exitNr) {
		fail(`guest exit syscall ${gotExitNr}, expected ${opts.exitNr}`);
	}
	console.log('PASS: linux-abi guest');
}

const opts = parseArgs(process.argv.slice(2));
if (!opts.guest) fail('--guest is required');
checkImports(opts.guest, opts);
if (!opts.defaultImports) runGuest(opts.guest, opts);
else console.log('PASS: default import set');
