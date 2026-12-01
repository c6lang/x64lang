#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_worker.sh — M3-5a: the isomorphic worker protocol, the worker-side
# host, the host-side client and the Node adapter (docs/m3-design.md §4.1-§4.9,
# appendix C). The browser/CDP half is M3-5b and is not covered here.
#
# Legs, all offline:
#
#   static   node --check on every new module, wasm/host-worker.mjs is a
#            re-export shim, no isomorphic file has a top-level node:* import and
#            js/api.mjs exports the worker surface;
#   fixture  clang builds two wasm32 guests. `marks` writes markers to fd 1 and
#            fd 2, reports argc/envc, echoes stdin and exits 9 through
#            __x64_host_exit; `spin` writes one chunk and never returns, so the
#            hard-terminate paths (AbortSignal, timeoutMs) have a real target;
#   parity   tests/worker_parity.mjs drives the public API and the raw protocol:
#            surface/options/shape/parity/lazy/protocol/failures/traps/sinks/
#            budget/cancel, plus a real lifted badcall trap when build/x64lang
#            and gcc are available.
#
# usage: tests/m3_worker.sh       offline; builds and runs are serialised with
#                                 flock $LOCK. Last line: PASS: m3 worker
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m3-worker
FAILED=0
OKS=0
LEGS="surface options shape parity lazy protocol failures traps sinks budget cancel trap"

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
skip() { printf 'skip: %s\n' "$*"; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 worker"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 worker"
    exit 0
}

for tool in "$CLANG" "$NODE"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_worker.sh: missing $tool" >&2
        exit 1
    fi
done

# The documented invocation is `flock $LOCK tests/m3_worker.sh`; the outer flock
# keeps its fd open, so a child flock on the same file would block forever.
# Skip the inner flock when the lock is already inherited (same rule as
# tests/run.sh and tests/m3_api.sh).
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
# Static checks: syntax, the compatibility shim, the lazy Node import and the
# 100-column rule. These cost nothing and catch a duplicated host first.
# ---------------------------------------------------------------------------
say "static: syntax, the shim and no top-level node:* import"
for f in js/worker-host.mjs js/worker-api.mjs js/api.mjs wasm/host-worker.mjs \
        tests/worker_parity.mjs; do
    if lock "$NODE" --check "$f" >"$WORK/check.log" 2>&1; then
        ok "node --check $f"
    else
        cat "$WORK/check.log"
        bad "node --check $f failed"
    fi
done

if grep -q "from '../js/worker-host.mjs'" wasm/host-worker.mjs \
        && grep -q '^export \*' wasm/host-worker.mjs; then
    ok "wasm/host-worker.mjs re-exports ../js/worker-host.mjs"
else
    bad "wasm/host-worker.mjs does not look like a re-export shim"
fi
shim_lines=$(wc -l <wasm/host-worker.mjs)
if [ "$shim_lines" -le 40 ]; then
    ok "wasm/host-worker.mjs stays a ${shim_lines}-line shim"
else
    bad "wasm/host-worker.mjs is $shim_lines lines; the implementation is duplicated"
fi

for f in js/worker-host.mjs js/worker-api.mjs; do
    if grep -nE "^import .*from 'node:|^import 'node:" "$f" >"$WORK/node-import.log"; then
        cat "$WORK/node-import.log"
        bad "$f has a top-level node:* import"
    else
        ok "$f has no top-level node:* import"
    fi
    if grep -q "import('node:worker_threads')" "$f"; then
        ok "$f loads node:worker_threads lazily"
    else
        bad "$f never reaches node:worker_threads"
    fi
done

if grep -q "from './worker-api.mjs'" js/api.mjs; then
    ok "js/api.mjs re-exports js/worker-api.mjs"
else
    bad "js/api.mjs does not re-export the worker client"
fi
for name in createWorkerRuntime createNodeWorkerFactory createBrowserWorkerFactory \
        workerUrl; do
    if grep -q "$name" js/api.mjs; then
        ok "js/api.mjs exports $name"
    else
        bad "js/api.mjs does not export $name"
    fi
done
if grep -q "from './worker-host.mjs'" js/api.mjs js/worker-api.mjs; then
    bad "the client imports the worker entry instead of constructing its URL"
else
    ok "the client never imports the worker entry"
fi
long_lines=$(awk 'length > 100 { print FILENAME ":" FNR ": " length }' \
    js/worker-host.mjs js/worker-api.mjs tests/worker_parity.mjs wasm/host-worker.mjs)
if [ -z "$long_lines" ]; then
    ok "the new modules keep every line within 100 columns"
else
    printf '%s\n' "$long_lines"
    bad "a new line exceeds 100 columns"
fi

# ---------------------------------------------------------------------------
# The wasm32 fixtures. `marks` is the parity guest: it calls the real host
# import names, so it exercises the whole host path in both threads.
# ---------------------------------------------------------------------------
say "build the wasm32 fixtures"
cat >"$WORK/marks.c" <<'MARKS_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_worker.sh: the M3-5a worker parity fixture. */
typedef long long i64;

#define IMPORT(name) __attribute__((import_module("env"), import_name(#name)))

IMPORT(__x64_host_fd_read) extern int __x64_host_fd_read(int fd, void *ptr, int len);
IMPORT(__x64_host_fd_write) extern int __x64_host_fd_write(int fd, void *ptr, int len);
IMPORT(__x64_host_exit) extern void __x64_host_exit(int code);
IMPORT(__x64_host_argc) extern int __x64_host_argc(void);
IMPORT(__x64_host_envc) extern int __x64_host_envc(void);

static int put_int(char *dst, int value)
{
    int n = 0;
    if (value < 0) {
        dst[n] = '-';
        n += 1;
        value = -value;
    }
    if (value >= 10) {
        dst[n] = (char)('0' + value / 10);
        n += 1;
    }
    dst[n] = (char)('0' + value % 10);
    n += 1;
    return n;
}

i64 _start(void)
{
    char digits[4];
    char buf[8];
    int n = 0;

    __x64_host_fd_write(1, (void *)"out-1\n", 6);
    __x64_host_fd_write(2, (void *)"err-1\n", 6);
    __x64_host_fd_write(1, (void *)"argc=", 5);
    n = put_int(digits, __x64_host_argc());
    __x64_host_fd_write(1, digits, n);
    __x64_host_fd_write(1, (void *)" envc=", 6);
    n = put_int(digits, __x64_host_envc());
    __x64_host_fd_write(1, digits, n);
    __x64_host_fd_write(1, (void *)"\n", 1);
    int count = __x64_host_fd_read(0, buf, 8);
    __x64_host_fd_write(1, (void *)"stdin=", 6);
    if (count > 0)
        __x64_host_fd_write(1, buf, count);
    __x64_host_fd_write(1, (void *)"\n", 1);
    __x64_host_exit(9);
    return 0;
}
MARKS_C_EOF
cat >"$WORK/spin.c" <<'SPIN_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_worker.sh: a guest that never yields and never exits. */
typedef long long i64;

#define IMPORT(name) __attribute__((import_module("env"), import_name(#name)))

IMPORT(__x64_host_fd_write) extern int __x64_host_fd_write(int fd, void *ptr, int len);

i64 _start(void)
{
    __x64_host_fd_write(1, (void *)"spin\n", 5);
    for (;;) {
        /* Synchronous wasm: the only honest cancellation is terminate(). */
    }
    return 0;
}
SPIN_C_EOF

build_fixture() { # <source> <output>
    if lock "$CLANG" --target=wasm32 -O2 -nostdlib -Wno-override-module \
            -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
            -Wl,--allow-undefined "$1" -o "$2" >"$WORK/$(basename "$2").log" 2>&1; then
        ok "clang built $(basename "$2")"
    else
        cat "$WORK/$(basename "$2").log"
        bad "clang could not build $2"
    fi
}
build_fixture "$WORK/marks.c" "$WORK/marks.wasm"
build_fixture "$WORK/spin.c" "$WORK/spin.wasm"

# ---------------------------------------------------------------------------
# Optional but preferred: a real lifted badcall trap, so the trap leg proves
# that the real worker host serialised the record instead of a fake message.
# ---------------------------------------------------------------------------
say "build the real badcall trap (optional)"
TRAP_WASM=""
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
-Wl,--unresolved-symbols=ignore-all"
if [ ! -x build/x64lang ]; then
    skip "build/x64lang is absent; the trap leg uses a fake terminal message"
elif ! command -v "$GCC" >/dev/null 2>&1; then
    skip "$GCC is absent; the trap leg uses a fake terminal message"
elif [ ! -x scripts/build-wasm.sh ]; then
    skip "scripts/build-wasm.sh is absent; the trap leg uses a fake terminal message"
else
    if lock "$GCC" $M2_MAIN_FLAGS tests/fixtures/m2/badcall.c -o "$WORK/badcall" \
            >"$WORK/badcall-build.log" 2>&1; then
        ok "gcc built the badcall ELF"
    else
        cat "$WORK/badcall-build.log"
        bad "gcc could not build the badcall ELF"
    fi
    if [ "$FAILED" -eq 0 ] \
            && lock ./scripts/build-wasm.sh "$WORK/badcall" "$WORK/badcall.wasm" \
                >"$WORK/badcall-wasm.log" 2>&1; then
        ok "build-wasm.sh lifted badcall"
        TRAP_WASM=$WORK/badcall.wasm
    else
        cat "$WORK/badcall-wasm.log" 2>/dev/null
        bad "build-wasm.sh could not build the badcall wasm"
    fi
fi
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# ---------------------------------------------------------------------------
# The Node harness: every protocol leg. `marks` and `spin` are always passed;
# the badcall wasm is optional and the harness reports its own skip.
# ---------------------------------------------------------------------------
say "run the Node worker harness"
if [ -n "$TRAP_WASM" ]; then
    set -- "$WORK/marks.wasm" "$WORK/spin.wasm" "$TRAP_WASM"
else
    set -- "$WORK/marks.wasm" "$WORK/spin.wasm"
fi
if lock "$NODE" tests/worker_parity.mjs "$@" >"$WORK/parity.log" 2>&1; then
    ok "tests/worker_parity.mjs exited 0"
else
    bad "tests/worker_parity.mjs failed"
fi
cat "$WORK/parity.log"
helper_oks=$(grep -c '^ok:' "$WORK/parity.log")
ok "the harness reported $helper_oks worker checks"
if grep -q '^FAIL:' "$WORK/parity.log"; then
    bad "the harness logged a failure"
fi
if grep -qE '^SUMMARY: [0-9]+ checks$' "$WORK/parity.log"; then
    ok "the harness reached its summary"
else
    bad "the harness did not reach its summary"
fi
for leg in $LEGS; do
    if grep -Fqx -- "-- $leg" "$WORK/parity.log"; then
        ok "leg $leg ran"
    else
        bad "leg $leg did not run"
    fi
done

finish
