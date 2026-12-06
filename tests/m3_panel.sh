#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_panel.sh — M3-2: structured traps, the diagnostic table and badop.
#
# Five legs, one command (docs/m3-design.md §1.1-1.3 and §6):
#
#   L1 badop   the lift-time decode error keeps the M1 text and byte list and
#              only appends " in <symbol>" (§6.5);
#   L2 badcall an unknown indirect target outside every module: exit 132, a
#              kind=trap record (reason 4, no bytes, no symbol, no module) and
#              stderr byte-identical to the M2 line;
#   L3 smc     a write into executable bytes: exit 132, kind=smc, where/addr/
#              width from the record, 16 bytes read from where that match the
#              fixture ELF, symbol _start with its module name, and stderr
#              byte-identical to the M2 line;
#   L4 table   @x64_diag_fn_* and @x64_program_abi in the IR, the four new
#              runtime exports plus the two probes in the wasm, and a stripped
#              M2-era IR without the tables/probe that still runs;
#   L5 reset   two different traps and then a normal run on one instance: the
#              magic is cleared by x64_init_stack, and the second record is a
#              fresh one rather than a stale copy.
#
# usage: tests/m3_panel.sh       offline; every build and run is serialised
#                                with flock $LOCK. Last line: PASS: m3 panel
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
OPT=${OPT:-opt}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m3-panel
EXPECTED=tests/expected
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 panel"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 panel"
    exit 0
}

for tool in "$CLANG" "$GCC" "$NODE" "$OPT"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_panel.sh: missing $tool" >&2
        exit 1
    fi
done
if [ ! -x scripts/build-wasm.sh ]; then
    echo "m3_panel.sh: scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
fi

# The documented invocation is `flock $LOCK tests/m3_panel.sh`; the outer flock
# keeps its fd open, so a child flock on the same file would block forever.
# Skip the inner flock when the lock is already inherited (same rule as
# tests/run.sh).
LOCK_ABS=$(readlink -f "$LOCK" 2>/dev/null || printf '%s' "$LOCK")
under_lock=0
for fd in /proc/self/fd/*; do
    if [ "$(readlink -f "$fd" 2>/dev/null)" = "$LOCK_ABS" ]; then
        under_lock=1
        break
    fi
done
if [ "$under_lock" -eq 1 ]; then
    lock() { "$@"; }
else
    lock() { flock "$LOCK" "$@"; }
fi

mkdir -p "$WORK"

# ---------------------------------------------------------------------------
# Build the front end and the C fixtures. badop is M1-shaped (static ET_EXEC);
# smc_trap and badcall use the M2 PIE command line from tests/run.sh.
# ---------------------------------------------------------------------------
say "build x64lang and the panel fixtures"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "build.sh produced build/x64lang"
else
    cat "$WORK/build.log"
    bad "build.sh failed"
    finish
fi

FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
-Wl,--unresolved-symbols=ignore-all"

build_fixture() { # <source> <output> <flags>
    if lock "$GCC" $3 "$1" -o "$2"; then
        ok "gcc built $2"
    else
        bad "cannot build the $1 fixture"
    fi
}

build_fixture tests/fixtures/hello.c "$WORK/hello" "$FIXTURE_FLAGS"
build_fixture tests/fixtures/badop.c "$WORK/badop" "$FIXTURE_FLAGS"
build_fixture tests/fixtures/m2/smc_trap.c "$WORK/smc_trap" "$M2_MAIN_FLAGS"
build_fixture tests/fixtures/m2/badcall.c "$WORK/badcall" "$M2_MAIN_FLAGS"
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# ---------------------------------------------------------------------------
# The three Node probes. panel_run.mjs drives the public host; inspect.mjs
# reads the wasm export surface; panel_reset.mjs talks to the L5 mock directly
# so it can call _start three times on one instance.
# ---------------------------------------------------------------------------
cat >"$WORK/panel_run.mjs" <<'PANEL_RUN_MJS_EOF'
import { readFileSync, writeFileSync } from 'node:fs';
import { createRuntime } from '../../wasm/host-node.mjs';

const args = process.argv.slice(2);
const wasmPath = args[0];
const outPath = args[1];
const errPath = args[2];
const panelPath = args[3];
const elfPath = args[4] || null;
const moduleBase = args[5] || null;

const outChunks = [];
const errChunks = [];
const runtime = await createRuntime({
    wasm: readFileSync(wasmPath),
    stdout: { write(bytes) { outChunks.push(Buffer.from(bytes)); } },
    stderr: { write(bytes) { errChunks.push(Buffer.from(bytes)); } },
});
const result = await runtime.run();
writeFileSync(outPath, Buffer.concat(outChunks));
writeFileSync(errPath, Buffer.concat(errChunks));

const trap = result.trap === undefined ? null : result.trap;
function hexOf(bytes) {
    return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join(' ');
}
function numOf(value) {
    return value === null || value === undefined ? 'null' : String(value);
}
const lines = [];
lines.push(`exitCode=${result.exitCode}`);
lines.push(`hasTrap=${trap === null ? 'no' : 'yes'}`);
lines.push(`lastTrap=${runtime.lastTrap() === null ? 'null' : 'object'}`);
if (trap !== null) {
    lines.push(`kind=${trap.kind}`);
    lines.push(`where=${numOf(trap.where)}`);
    lines.push(`reason=${numOf(trap.reason)}`);
    lines.push(`addr=${numOf(trap.addr)}`);
    lines.push(`value=${numOf(trap.value)}`);
    lines.push(`bytesLen=${trap.bytes.length}`);
    lines.push(`bytes=${hexOf(trap.bytes)}`);
    lines.push(`symbol=${trap.symbol === null ? 'null' : trap.symbol}`);
    lines.push(`module=${trap.module === null ? 'null' : trap.module}`);
    lines.push(`offset=${numOf(trap.offset)}`);
    lines.push(`trapExitCode=${trap.exitCode}`);
    lines.push(`lastSame=${runtime.lastTrap() === trap ? 'yes' : 'no'}`);
    writeFileSync(panelPath, trap.panel);
} else {
    writeFileSync(panelPath, '');
}

/* Compare the recorded bytes with the fixture ELF's load image at `where`.
 * The image base of these PIE fixtures is 0, so guest offset = where - base. */
if (elfPath !== null && trap !== null) {
    const elf = readFileSync(elfPath);
    const view = new DataView(elf.buffer, elf.byteOffset, elf.byteLength);
    const phoff = Number(view.getBigUint64(0x20, true));
    const phentsize = view.getUint16(0x36, true);
    const phnum = view.getUint16(0x38, true);
    const imageByte = (vaddr) => {
        for (let i = 0; i < phnum; i++) {
            const at = phoff + i * phentsize;
            if (view.getUint32(at, true) !== 1)
                continue;
            const off = Number(view.getBigUint64(at + 8, true));
            const va = Number(view.getBigUint64(at + 16, true));
            const filesz = Number(view.getBigUint64(at + 32, true));
            const memsz = Number(view.getBigUint64(at + 40, true));
            if (vaddr >= va && vaddr - va < memsz) {
                return vaddr - va < filesz ? elf[off + (vaddr - va)] : 0;
            }
        }
        return null;
    };
    const want = [];
    for (let i = 0; i < trap.bytes.length; i++)
        want.push(imageByte(trap.where - Number(moduleBase) + i));
    lines.push(`fixtureMatch=${hexOf(want) === hexOf(trap.bytes) ? 'yes' : 'no'}`);
}
process.stdout.write(`${lines.join('\n')}\n`);
PANEL_RUN_MJS_EOF

cat >"$WORK/inspect.mjs" <<'INSPECT_MJS_EOF'
import { readFileSync } from 'node:fs';

const module = new WebAssembly.Module(readFileSync(process.argv[2]));
const exportsList = WebAssembly.Module.exports(module);
const imports = {
    env: {
        __x64_host_fd_write() { return 0; },
        __x64_host_fd_read() { return 0; },
        __x64_host_fd_close() { return 0; },
        __x64_host_clock_gettime() { return 0; },
        __x64_host_getpid() { return 1; },
        __x64_host_exit() { return 0; },
        __x64_host_argc() { return -1; },
        __x64_host_envc() { return 0; },
        __x64_host_arg() { return -1; },
        __x64_host_env() { return -1; },
    },
};
const instance = new WebAssembly.Instance(module, imports);
const ex = instance.exports;
const program = typeof ex.x64_program_abi === 'function'
    ? String(Number(ex.x64_program_abi())) : 'absent';
const runtime = typeof ex.x64_runtime_abi === 'function'
    ? String(Number(ex.x64_runtime_abi())) : 'absent';
const probes = ['x64_runtime_abi', 'x64_last_trap', 'x64_last_trap_module',
    'x64_last_trap_offset'];
const trapExports = probes.every((name) => typeof ex[name] === 'function')
    ? 'ok' : 'missing';
console.log(`programAbi=${program}`);
console.log(`runtimeAbi=${runtime}`);
console.log(`trapExports=${trapExports}`);
console.log(`exports=${exportsList.map((entry) => entry.name).join(',')}`);
INSPECT_MJS_EOF

cat >"$WORK/panel_reset.mjs" <<'PANEL_RESET_MJS_EOF'
import { readFileSync } from 'node:fs';

const imports = {
    env: {
        __x64_host_fd_write() { return 0; },
        __x64_host_fd_read() { return 0; },
        __x64_host_fd_close() { return 0; },
        __x64_host_clock_gettime() { return 0; },
        __x64_host_getpid() { return 1; },
        __x64_host_exit(code) {
            const error = new Error(`guest exit ${Number(code)}`);
            error.x64exit = Number(code);
            throw error;
        },
        __x64_host_argc() { return -1; },
        __x64_host_envc() { return 0; },
        __x64_host_arg() { return -1; },
        __x64_host_env() { return -1; },
    },
};
const instance = new WebAssembly.Instance(
    new WebAssembly.Module(readFileSync(process.argv[2])), imports);
const ex = instance.exports;
const memory = ex.memory;

function record() {
    const view = new DataView(memory.buffer);
    const at = Number(ex.x64_last_trap());
    return {
        magic: view.getBigUint64(at, true).toString(16),
        kind: Number(view.getBigUint64(at + 16, true)),
        where: Number(view.getBigUint64(at + 24, true)),
        addr: Number(view.getBigUint64(at + 32, true)),
        value: Number(view.getBigUint64(at + 40, true)),
    };
}

function run(selector) {
    ex.set_sel(BigInt(selector));
    let code = 0;
    try {
        ex._start();
    } catch (error) {
        if (error && typeof error.x64exit === 'number')
            code = error.x64exit;
        else
            throw error;
    }
    return { code, rec: record() };
}

const lines = [];
const runs = [['first', run(1)], ['second', run(2)], ['third', run(0)]];
for (const [tag, value] of runs) {
    lines.push(`${tag}Exit=${value.code}`);
    lines.push(`${tag}Magic=${value.rec.magic}`);
    lines.push(`${tag}Kind=${value.rec.kind}`);
    lines.push(`${tag}Where=${value.rec.where}`);
    lines.push(`${tag}Addr=${value.rec.addr}`);
    lines.push(`${tag}Value=${value.rec.value}`);
}
process.stdout.write(`${lines.join('\n')}\n`);
PANEL_RESET_MJS_EOF


say "L4: lift hello twice and check the IR tables"
if lock ./build/x64lang --backend=ir "$WORK/hello" -o "$WORK/hello.ll"; then
    ok "lifted hello"
else
    bad "x64lang failed on hello"
fi
if lock ./build/x64lang --backend=ir "$WORK/hello" -o "$WORK/hello-2.ll"; then
    ok "lifted hello a second time"
else
    bad "the second hello lift failed"
fi
if cmp -s "$WORK/hello.ll" "$WORK/hello-2.ll"; then
    ok "two lifts of the same ELF are byte-identical"
else
    bad "the same ELF produced two different IR files"
fi
if lock "$OPT" -passes=verify "$WORK/hello.ll" -o /dev/null \
        >"$WORK/opt.log" 2>&1; then
    ok "opt -passes=verify accepts the generated IR"
else
    cat "$WORK/opt.log"
    bad "opt -passes=verify rejected the generated IR"
fi

ir=$WORK/hello.ll
if grep -qx '@x64_diag_fn_count = global i64 1, align 8' "$ir"; then
    ok "@x64_diag_fn_count has one entry for hello"
else
    bad "@x64_diag_fn_count is missing or wrong"
fi
if grep -q '^@x64_diag_fn_addr = global \[1 x i64\] \[i64 4198400\], align 8$' "$ir"
then
    ok "@x64_diag_fn_addr points at _start (0x401000)"
else
    bad "@x64_diag_fn_addr is missing or does not point at _start"
fi
if grep -q '^@x64_diag_fn_size = global \[1 x i64\] \[i64 ' "$ir"; then
    ok "@x64_diag_fn_size carries the function size"
else
    bad "@x64_diag_fn_size is missing"
fi
if grep -q '^@x64_diag_fn_name = global \[1 x ptr\] \[ptr @x64_diag_name_0\]' "$ir"
then
    ok "@x64_diag_fn_name points at the escaped symbol constant"
else
    bad "@x64_diag_fn_name is missing"
fi
if grep -q '^@x64_diag_name_0 = private unnamed_addr constant \[7 x i8\]' "$ir"; then
    ok "@x64_diag_name_0 exists with the _start length"
else
    bad "@x64_diag_name_0 is missing"
fi
abi_defs=$(grep -c '^define i64 @x64_program_abi() {$' "$ir")
if [ "$abi_defs" = 1 ] \
        && grep -A2 '^define i64 @x64_program_abi() {$' "$ir" \
            | grep -qx '  ret i64 3'; then
    ok "@x64_program_abi is defined exactly once and returns 3"
else
    bad "@x64_program_abi is missing, duplicated, or does not return 3"
fi

# ---------------------------------------------------------------------------
# L1 badop: the decoder prefix and byte list stay byte-identical, and only the
# function symbol is appended (docs/m3-design.md §6.5).
# ---------------------------------------------------------------------------
say "L1: badop appends the symbol without changing the decoder text"
if lock ./build/x64lang --backend=ir "$WORK/badop" -o "$WORK/badop.ll" \
        2>"$WORK/badop.err"; then
    bad "x64lang accepted the unsupported opcode"
else
    ok "x64lang refused the unsupported opcode"
fi
badop_addr=$(nm "$WORK/badop" | awk '$3 == "_start" { print $1 }')
if [ -n "${badop_addr:-}" ]; then
    badop_padded=$(printf '%016x' "0x$badop_addr")
    printf 'x64lang: %s: unsupported opcode at 0x%s [06] in _start\n' \
        "$WORK/badop" "$badop_padded" >"$WORK/badop.expected"
    if cmp -s "$WORK/badop.expected" "$WORK/badop.err"; then
        ok "the error is byte-identical to the M1 line plus ' in _start'"
    else
        bad "the badop error changed: $(cat "$WORK/badop.err")"
    fi
fi
if grep -q '\[06\]' "$WORK/badop.err"; then
    ok "the unsupported byte list is still [06]"
else
    bad "the unsupported byte list is missing"
fi
badop_symbol=$(sed -n 's/.* in //p' "$WORK/badop.err" | tail -1)
if [ -n "$badop_symbol" ]; then
    ok "the decoder error names the function: $badop_symbol"
else
    bad "the decoder error does not name the function"
fi
if [ "$badop_symbol" = "_start" ]; then
    ok "the appended symbol is _start"
else
    bad "the appended symbol is $badop_symbol, want _start"
fi

# ---------------------------------------------------------------------------
# Build the three wasm modules used by L2-L4.
# ---------------------------------------------------------------------------
say "build the wasm modules"
build_wasm() { # <input.ll> <output.wasm> <tag>
    if lock ./scripts/build-wasm.sh "$1" "$2" >"$WORK/$3-wasm.log" 2>&1; then
        ok "build-wasm.sh built $2"
    else
        cat "$WORK/$3-wasm.log"
        bad "build-wasm.sh could not build $2"
    fi
}
build_wasm "$WORK/hello.ll" "$WORK/hello.wasm" hello
build_wasm "$WORK/smc_trap" "$WORK/smc_trap.wasm" smc_trap
build_wasm "$WORK/badcall" "$WORK/badcall.wasm" badcall
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# panel_run <wasm> <tag> [fixture-elf] [module-base]: the driver captures
# stdout/stderr/panel and prints key=value fields. The optional ELF lets it
# compare the record's bytes against the file image at `where`.
panel_run() {
    if lock "$NODE" "$WORK/panel_run.mjs" "$1" "$WORK/$2.out" \
            "$WORK/$2.err" "$WORK/$2.panel" "${3:-}" "${4:-}" \
            >"$WORK/$2.fields" 2>"$WORK/$2.log"; then
        ok "the $2 run produced a trap record"
    else
        cat "$WORK/$2.log"
        bad "the $2 run failed"
    fi
}

expect_field() { # <fields-file> <key> <value> <description>
    if grep -Fqx "$2=$3" "$1"; then
        ok "$4"
    else
        bad "$4 (got $(grep -F "$2=" "$1" 2>/dev/null | head -1))"
    fi
}

# ---------------------------------------------------------------------------
# L2 badcall: the target is outside every module window, so the record has a
# reason but no symbol, no module, and no bytes; stderr is the M2 line.
# ---------------------------------------------------------------------------
say "L2: badcall is a kind=trap record with reason 4 and no bytes"
panel_run "$WORK/badcall.wasm" badcall
expect_field "$WORK/badcall.fields" exitCode 132 "badcall exits 132"
expect_field "$WORK/badcall.fields" hasTrap yes "badcall leaves a record"
expect_field "$WORK/badcall.fields" lastTrap object "lastTrap() remembers it"
expect_field "$WORK/badcall.fields" kind trap "the record kind is trap"
expect_field "$WORK/badcall.fields" where 3735928559 "where is 0xdeadbeef"
expect_field "$WORK/badcall.fields" reason 4 "the reason is 4"
expect_field "$WORK/badcall.fields" addr 0 "a trap has no addr"
expect_field "$WORK/badcall.fields" value null "a trap has no width"
expect_field "$WORK/badcall.fields" bytesLen 0 "no bytes outside a module"
expect_field "$WORK/badcall.fields" symbol null "no symbol outside a module"
expect_field "$WORK/badcall.fields" module null "no module outside a window"
expect_field "$WORK/badcall.fields" offset null "no offset outside a window"
expect_field "$WORK/badcall.fields" trapExitCode 132 "the error carries 132"
expect_field "$WORK/badcall.fields" lastSame yes "run() returns the last trap"

printf 'x64lang: guest trap at 0x00000000deadbeef reason 4 ' \
    >"$WORK/badcall.expected"
printf '(unknown control-flow target)\n' >>"$WORK/badcall.expected"
if cmp -s "$WORK/badcall.expected" "$WORK/badcall.err"; then
    ok "badcall stderr is byte-identical to the M2 line"
else
    bad "badcall stderr changed: $(cat "$WORK/badcall.err")"
fi
if head -1 "$WORK/badcall.panel" \
        | grep -qx 'X64TrapError: unknown control-flow target at 0x00000000deadbeef (reason 4)'
then
    ok "the panel's first line names the reason and address"
else
    bad "the panel's first line is wrong: $(head -1 "$WORK/badcall.panel")"
fi
if grep -qx '  bytes  (unavailable)' "$WORK/badcall.panel" \
        && grep -qx '  symbol (none)' "$WORK/badcall.panel" \
        && grep -qx '  exit   132' "$WORK/badcall.panel"; then
    ok "the panel shows unavailable bytes, no symbol, and exit 132"
else
    bad "the panel's fixed lines are wrong"
fi

# ---------------------------------------------------------------------------
# L3 smc: where is the writing instruction the lifter reports (%st.rip), the
# bytes at where match the fixture, and stderr stays the M2 line.
# ---------------------------------------------------------------------------
say "L3: smc records the write and reads the instruction bytes"
# 0x10000000 is the linker's single-module base (src/x64/link.c6 MODULE_BASE).
panel_run "$WORK/smc_trap.wasm" smc "$WORK/smc_trap" 268435456
expect_field "$WORK/smc.fields" exitCode 132 "smc exits 132"
expect_field "$WORK/smc.fields" kind smc "the record kind is smc"
expect_field "$WORK/smc.fields" where 268439552 "where is the writing instruction"
expect_field "$WORK/smc.fields" addr 268439552 "addr is the written address"
expect_field "$WORK/smc.fields" value 1 "the write width is 1"
expect_field "$WORK/smc.fields" bytesLen 16 "16 instruction bytes are recorded"
expect_field "$WORK/smc.fields" symbol _start "the symbol is _start"
expect_field "$WORK/smc.fields" module smc_trap "the module name is smc_trap"
expect_field "$WORK/smc.fields" offset 0 "where is the function entry here"
expect_field "$WORK/smc.fields" fixtureMatch yes \
    "the recorded bytes equal the fixture image at where"
expect_field "$WORK/smc.fields" trapExitCode 132 "the error carries 132"
expect_field "$WORK/smc.fields" lastSame yes "run() returns the last trap"

printf 'x64lang: self-modifying code at 0x0000000010001000: ' \
    >"$WORK/smc.expected"
printf 'write to 0x0000000010001000 width 1\n' >>"$WORK/smc.expected"
if cmp -s "$WORK/smc.expected" "$WORK/smc.err"; then
    ok "smc stderr is byte-identical to the M2 line"
else
    bad "smc stderr changed: $(cat "$WORK/smc.err")"
fi
if head -1 "$WORK/smc.panel" \
        | grep -qx 'X64TrapError: self-modifying code at 0x0000000010001000'
then
    ok "the panel's first line names the write site"
else
    bad "the panel's first line is wrong: $(head -1 "$WORK/smc.panel")"
fi
if grep -qx '  write  0x0000000010001000 width 1' "$WORK/smc.panel" \
        && grep -qx '  exit   132' "$WORK/smc.panel"; then
    ok "the panel has the write line and exit 132"
else
    bad "the panel's smc lines are wrong"
fi

# ---------------------------------------------------------------------------
# L4 (wasm half): the exports and the ABI probes, then a stripped M2-era IR
# (no diagnostic table, no program probe) that must still instantiate and run.
# ---------------------------------------------------------------------------
say "L4: wasm exports, ABI probes, and an M2-era IR"
inspect_module() { # <wasm> <tag>
    if lock "$NODE" "$WORK/inspect.mjs" "$1" >"$WORK/$2.inspect" \
            2>"$WORK/$2.inspect.log"; then
        ok "inspected the $2 exports"
    else
        cat "$WORK/$2.inspect.log"
        bad "cannot inspect the $2 exports"
    fi
}
inspect_module "$WORK/hello.wasm" hello
expect_field "$WORK/hello.inspect" programAbi 3 "hello exports @x64_program_abi = 3"
expect_field "$WORK/hello.inspect" runtimeAbi 3 "hello exports x64_runtime_abi = 3"
expect_field "$WORK/hello.inspect" trapExports ok \
    "the four trap-record exports are all functions"
for name in x64_runtime_abi x64_last_trap x64_last_trap_module \
        x64_last_trap_offset x64_program_abi; do
    if grep -q "$name" "$WORK/hello.inspect"; then
        ok "the wasm exports $name"
    else
        bad "the wasm does not export $name"
    fi
done

panel_run "$WORK/hello.wasm" hello-run
expect_field "$WORK/hello-run.fields" exitCode 0 "hello still exits 0"
expect_field "$WORK/hello-run.fields" hasTrap no "a normal exit has no record"
expect_field "$WORK/hello-run.fields" lastTrap null "lastTrap() stays null"
if cmp -s "$EXPECTED/hello.out" "$WORK/hello-run.out"; then
    ok "hello stdout is byte-identical to the M1/M2 expectation"
else
    bad "hello stdout changed"
fi
if [ ! -s "$WORK/hello-run.err" ]; then
    ok "hello writes nothing to stderr"
else
    bad "hello wrote to stderr: $(cat "$WORK/hello-run.err")"
fi

# Strip the M3 tables/probe to model an M2-era IR. The runtime's weak externs
# must resolve to zero (wasm-ld's weak semantics) instead of becoming imports.
awk '
    /^define i64 @x64_program_abi\(\) \{/ { skip = 1 }
    skip == 1 && /^\}$/ { skip = 0; next }
    skip == 1 { next }
    /^@x64_diag_/ { next }
    { print }
' "$WORK/hello.ll" >"$WORK/hello-m2.ll"
if ! grep -q 'x64_diag_fn' "$WORK/hello-m2.ll" \
        && ! grep -q 'x64_program_abi' "$WORK/hello-m2.ll"; then
    ok "stripped the diagnostic table and the program probe from the IR"
else
    bad "the M2-era IR still contains M3 symbols"
fi
build_wasm "$WORK/hello-m2.ll" "$WORK/hello-m2.wasm" hello-m2
inspect_module "$WORK/hello-m2.wasm" hello-m2
expect_field "$WORK/hello-m2.inspect" programAbi absent \
    "the M2-era wasm has no @x64_program_abi"
expect_field "$WORK/hello-m2.inspect" runtimeAbi 3 \
    "the M3 runtime still reports ABI 3"
expect_field "$WORK/hello-m2.inspect" trapExports ok \
    "the trap-record exports survive an M2-era input"
panel_run "$WORK/hello-m2.wasm" hello-m2-run
expect_field "$WORK/hello-m2-run.fields" exitCode 0 \
    "the M2-era wasm still runs and exits 0"
expect_field "$WORK/hello-m2-run.fields" hasTrap no \
    "the M2-era wasm produces no trap"
if cmp -s "$EXPECTED/hello.out" "$WORK/hello-m2-run.out"; then
    ok "the M2-era wasm stdout is unchanged"
else
    bad "the M2-era wasm stdout changed"
fi

# ---------------------------------------------------------------------------
# L5 reset: one mock instance, two traps, then a normal run. The third record
# must be cleared by x64_init_stack (magic 0), and the second trap must carry
# its own kind/where rather than the first one's.
# ---------------------------------------------------------------------------
say "L5: x64_init_stack clears the record and each trap is fresh"
record_size=$(sed -n 's/.*sizeof(struct X64TrapRecord) == \([0-9][0-9]*\).*/\1/p' \
    wasm/x64_runtime.c)
if [ "$record_size" = 144 ]; then
    ok "the frozen trap record is 144 bytes (static_assert in x64_runtime.c)"
else
    bad "the trap record size is $record_size, want 144"
fi
cat >"$WORK/panel_mock.c" <<'MOCK_C_EOF'
/* M3-2 L5 mock: a tiny wasm module that drives the real runtime's trap
 * record on one instance. set_sel(1) traps reason 2, set_sel(2) writes code,
 * set_sel(0) returns normally; every run starts in x64_init_stack(). */
typedef unsigned long long u64;
typedef long long i64;

static unsigned char g_mem[64];
u64 x64_image_base = 0x400000ULL;
u64 x64_image_size = 0x1000ULL;
u64 x64_stack_base = 0x40000000ULL;
u64 x64_stack_size = 0x10000ULL;
u64 x64_heap_base = 0x1000000ULL;
u64 x64_heap_size = 0x100000ULL;
u64 x64_mmap_base = 0x2000000ULL;
u64 x64_mmap_size = 0x100000ULL;

void *x64_addr(i64 addr, i64 width)
{
    (void)addr;
    (void)width;
    return g_mem;
}

void x64_check_range(i64 addr, i64 len)
{
    (void)addr;
    (void)len;
}

/* The runtime's arch_prctl links against the lifted module's FS/GS accessors
 * and the non-trapping window probe (src/x64/lift.c6). This mock never sets a
 * segment base and never probes, so the symbols only have to exist. */
i64 x64_state_seg_base(void *st, i64 which)
{
    (void)st;
    (void)which;
    return 0;
}

void x64_state_set_seg_base(void *st, i64 which, i64 base)
{
    (void)st;
    (void)which;
    (void)base;
}

i64 x64_probe(i64 addr, i64 width)
{
    (void)addr;
    (void)width;
    return 0;
}

void __x64_trap(i64 where, i64 reason);
void __x64_smc(i64 where, i64 addr, i64 width);
unsigned long long x64_init_stack(void);

static i64 g_sel;

i64 set_sel(i64 value)
{
    g_sel = value;
    return value;
}

i64 _start(void)
{
    (void)x64_init_stack();
    if (g_sel == 1) {
        __x64_trap(0x401000, 2);
    } else if (g_sel == 2) {
        __x64_smc(0x401100, 0x401200, 1);
    }
    return 0;
}
MOCK_C_EOF
if lock "$CLANG" --target=wasm32 -O2 -S -emit-llvm -nostdlib \
        "$WORK/panel_mock.c" -o "$WORK/panel_mock.ll" \
        >"$WORK/panel_mock-clang.log" 2>&1; then
    ok "clang emitted the L5 mock IR"
else
    cat "$WORK/panel_mock-clang.log"
    bad "clang could not emit the L5 mock IR"
fi
if lock ./scripts/build-wasm.sh "$WORK/panel_mock.ll" "$WORK/panel_mock.wasm" \
        -Wl,--export=set_sel >"$WORK/panel_mock-wasm.log" 2>&1; then
    ok "build-wasm.sh built the L5 mock"
else
    cat "$WORK/panel_mock-wasm.log"
    bad "build-wasm.sh could not build the L5 mock"
fi
if [ "$FAILED" -ne 0 ]; then
    finish
fi
if lock "$NODE" "$WORK/panel_reset.mjs" "$WORK/panel_mock.wasm" \
        >"$WORK/reset.fields" 2>"$WORK/reset.log"; then
    ok "the reset probe ran"
else
    cat "$WORK/reset.log"
    bad "the reset probe failed"
fi
expect_field "$WORK/reset.fields" firstExit 132 "the first trap exits 132"
expect_field "$WORK/reset.fields" firstMagic 3350415254583436 \
    "the first record has the frozen magic"
expect_field "$WORK/reset.fields" firstKind 1 "the first record is a trap"
expect_field "$WORK/reset.fields" firstWhere 4198400 "the first where is 0x401000"
expect_field "$WORK/reset.fields" firstValue 2 "the first reason is 2"
expect_field "$WORK/reset.fields" secondExit 132 "the second trap exits 132"
expect_field "$WORK/reset.fields" secondMagic 3350415254583436 \
    "the second record has the frozen magic"
expect_field "$WORK/reset.fields" secondKind 3 "the second record is smc"
expect_field "$WORK/reset.fields" secondWhere 4198656 \
    "the second where is 0x401100, not the first one"
expect_field "$WORK/reset.fields" secondAddr 4198912 \
    "the second addr is 0x401200"
expect_field "$WORK/reset.fields" secondValue 1 "the second width is 1"
expect_field "$WORK/reset.fields" thirdExit 0 "the normal run exits 0"
expect_field "$WORK/reset.fields" thirdMagic 0 \
    "x64_init_stack cleared the record before the normal run"
expect_field "$WORK/reset.fields" thirdKind 0 "the cleared kind is 0"

finish
