/* SPDX-License-Identifier: MIT */
/* tests/x87zero.mjs — the canonical x87 zero, asserted under node alone.
 *
 * x87 has exactly one encoding for zero: mantissa 0 and exponent field 0, with
 * only the sign free (IEEE -0.0). A result that keeps the scale it was computed
 * at -- 0 * 1e9 with the field still at 0x401c - 0x3fff = 29 -- is an unnormal
 * zero, the encoding fcomi/fucomi compare unequal to zero and fistp converts to
 * the integer indefinite. musl's fmt_fp loop is
 *
 *     y = (y - trunc(y)) * 1e9;  while (y != 0) *big++ = trunc(y);
 *
 * so an unnormal zero is an unbounded loop, not a rounding difference: it is
 * why `seq 1 0.5 2`, `printf %.2f` and `awk '{print 1.5}'` died with
 * "bad guest address" before the lowering normalised it.
 *
 * This runner drives the whole path with node only: build the C fixture
 * (tests/fixtures/x87zero.c, freestanding, syscalls only), lift it with the
 * direct backend, run the module through tests/direct_host.mjs, and assert on
 * the transcript the *lifted* code printed:
 *
 *   - every zero case prints exponent field 0000 and the sign IEEE gives it
 *     (+0 -> se=0000, -0 -> se=8000) and mantissa 0000000000000000;
 *   - fucomi against +0 answers "equal" (eq0=1) and fistp gives 0;
 *   - the non-zero controls (0.75 * 1e9 -> 7.5e8, 1e9 / 1e9 -> 1) keep their
 *     exponent and mantissa, so the normalisation did not flatten the stack;
 *   - the fmt_fp digit loop terminates in the iterations the FPU's own run
 *     of the same code reports.
 *
 * The native run of the same ELF is the oracle in tests/run.sh's `x87zero`
 * case; this file is the pure-node half: it needs no native execution, no
 * IR toolchain and no shell.
 *
 *   node tests/x87zero.mjs [--x64lang build/x64lang] [--elf PATH]
 *                           [--wasm PATH] [--keep DIR]
 *
 * Exit 0 and "PASS: x87 zero canonical (node)" is the pass condition.
 */
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const opt = {
	x64lang: path.join(ROOT, 'build', 'x64lang'),
	elf: path.join(ROOT, 'build', 'fixtures', 'x87zero'),
	wasm: null,
	keep: null,
};
for (let i = 0; i < args.length; i++) {
	const a = args[i];
	const next = () => {
		if (i + 1 >= args.length) {
			console.error('x87zero: ' + a + ' needs a value');
			process.exit(2);
		}
		i++;
		return args[i];
	};
	switch (a) {
	case '--x64lang': opt.x64lang = next(); break;
	case '--elf': opt.elf = next(); break;
	case '--wasm': opt.wasm = next(); break;
	case '--keep': opt.keep = next(); break;
	case '--help': console.log(fs.readFileSync(fileURLToPath(import.meta.url), 'utf8').split('*/')[0]); process.exit(0);
	default:
		console.error('x87zero: unknown argument ' + a);
		process.exit(2);
	}
}

const work = opt.keep || fs.mkdtempSync(path.join(os.tmpdir(), 'x87zero-'));
fs.mkdirSync(work, { recursive: true });
let failures = 0;
const ok = (label) => console.log('ok: ' + label);
const bad = (label, detail) => {
	failures++;
	console.log('FAIL: ' + label + (detail ? '  [' + detail + ']' : ''));
};

/* 1. the ELF and the lifter ------------------------------------------------- */
if (!fs.existsSync(opt.elf)) {
	bad('the x87zero ELF is missing', opt.elf + ' — run tests/run.sh, or build it:'
		+ ' gcc -nostdlib -static -no-pie -O1 -fcf-protection=none'
		+ ' tests/fixtures/x87zero.c -o build/fixtures/x87zero');
	console.log('FAIL: x87 zero canonical (node)');
	process.exit(1);
}

/* 2. lift it with the direct backend, or take an already-lifted module ------ */
let wasm = opt.wasm;
if (!wasm) {
	if (!fs.existsSync(opt.x64lang)) {
		bad('the lifter is missing', opt.x64lang + ' — run ./build.sh');
		console.log('FAIL: x87 zero canonical (node)');
		process.exit(1);
	}
	wasm = path.join(work, 'x87zero.wasm');
	try {
		execFileSync(opt.x64lang,
			[opt.elf, '-o', wasm, '--backend=direct', '--soft-mmu'],
			{ encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
		ok('lifted ' + path.relative(ROOT, opt.elf) + ' -> '
			+ path.relative(ROOT, wasm));
	} catch (err) {
		bad('the direct lift failed', String((err && err.message) || err).split('\n')[0]);
		console.log('FAIL: x87 zero canonical (node)');
		process.exit(1);
	}
}

/* 3. run the module through the page's own host ---------------------------- */
const hostOut = path.join(work, 'guest.out');
const hostLog = path.join(work, 'host.log');
let hostRc = 0;
let transcript = '';
try {
	const log = execFileSync(process.execPath,
		[path.join(ROOT, 'tests', 'direct_host.mjs'), wasm,
			'--expect-exit', '0', '--save-out', hostOut],
		{ encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
	transcript = log;
} catch (err) {
	hostRc = (err && typeof err.status === 'number') ? err.status : 1;
	transcript = String((err && err.stdout) || '') + String((err && err.stderr) || '');
}
fs.writeFileSync(hostLog, transcript);
if (hostRc !== 0) {
	bad('the lifted guest did not exit 0', 'node tests/direct_host.mjs rc=' + hostRc
		+ ' — see ' + hostLog);
	console.log(transcript.slice(0, 2000));
	console.log('FAIL: x87 zero canonical (node)');
	process.exit(1);
}
const out = fs.readFileSync(hostOut, 'utf8');
const lines = out.split('\n').filter((l) => l.length > 0);
ok('the lifted guest ran to exit 0 and printed ' + lines.length + ' record(s)');

/* 4. the records ----------------------------------------------------------- */
const ZERO = [
	['mul_zero_big', '0000'],
	['mul_negzero_big', '8000'],
	['frac_of_int_times_big', '0000'],
	['load_poszero', '0000'],
	['load_negzero', '8000'],
	['add_zero_zero', '0000'],
	['div_zero_big', '0000'],
];
const record = new Map();
for (const line of lines) {
	const m = /^([a-z0-9_]+) se=([0-9a-f]{4}) mant=([0-9a-f]{16})(.*)$/.exec(line);
	if (m)
		record.set(m[1], { se: m[2], mant: m[3], rest: m[4] });
}
for (const [name, se] of ZERO) {
	const r = record.get(name);
	if (!r) {
		bad('record ' + name + ' is missing from the transcript');
		continue;
	}
	const exp = parseInt(r.se, 16) & 0x7fff;
	if (r.mant !== '0000000000000000') {
		bad(name + ': the mantissa is not zero', 'mant=' + r.mant);
		continue;
	}
	if (exp !== 0) {
		bad(name + ': the zero is not canonical', 'se=' + r.se
			+ ' (exponent field ' + exp + '), want ' + se);
		continue;
	}
	if (r.se !== se) {
		bad(name + ': the sign is wrong for a ' + (se === '8000' ? '-0.0' : '+0.0'),
			'se=' + r.se + ', want ' + se);
		continue;
	}
	const eq = /eq0=([01])/.exec(r.rest);
	if (!eq || eq[1] !== '1') {
		bad(name + ': fucomi says this zero is not equal to +0',
			'eq0=' + (eq ? eq[1] : '?'));
		continue;
	}
	const fi = /fist=(-?\d+)/.exec(r.rest);
	if (!fi || fi[1] !== '0') {
		bad(name + ': fistp of the zero is not 0', 'fist=' + (fi ? fi[1] : '?'));
		continue;
	}
	ok(name + ': se=' + r.se + ', fucomi equal, fistp 0');
}

/* the controls: the normalisation must not have touched a non-zero result */
const frac = record.get('frac_of_frac_times_big');
if (!frac || frac.mant === '0000000000000000')
	bad('0.75 * 1e9 came out as zero; the normalisation is flattening results');
else if (frac.se !== '401a' || frac.mant !== 'ee6b280000000000')
	bad('0.75 * 1e9 is not 7.5e8', 'se=' + frac.se + ' mant=' + frac.mant);
else
	ok('0.75 * 1e9 is still 7.5e8 (se=401a mant=ee6b28…)');

const one = record.get('div_big_big');
if (!one || one.se !== '3fff' || one.mant !== '8000000000000000')
	bad('1e9 / 1e9 is not exactly 1', one ? 'se=' + one.se + ' mant=' + one.mant : 'missing');
else
	ok('1e9 / 1e9 is still exactly 1 (se=3fff mant=8000…)');

/* the loop that used to be unbounded */
for (const label of ['fmt_fp_rounds(0.0)=0', 'fmt_fp_rounds(5.0)=0',
	'fmt_fp_rounds(0.5)=1']) {
	if (!lines.includes(label))
		bad('the digit loop did not report ' + label);
	else
		ok('the fmt_fp digit loop terminates: ' + label);
}
if (!lines.includes('PASS: x87 zero canonical'))
	bad('the fixture did not report PASS on the lifted path');

if (failures === 0) {
	console.log('PASS: x87 zero canonical (node)');
	process.exit(0);
}
console.log('FAIL: x87 zero canonical (node) — ' + failures + ' failure(s); transcript '
	+ path.relative(process.cwd(), hostOut));
process.exit(1);