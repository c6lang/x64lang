#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_chromium.sh — M3-5b: the offline static server and the
# Chromium-vs-Node worker parity (docs/m3-design.md §4.7-§4.8, L25).
#
# Legs, all offline:
#
#   static   node --check on the new modules, the 100-column rule and the
#            browser-runner constraints (no SharedArrayBuffer/Atomics/eval and
#            no absolute URL);
#   fixture  clang builds build/m3-chromium/args.wasm: the same tiny wasm32
#            guest style as tests/m3_worker.sh, but it reports argc/envc, every
#            argv and env entry from the M3-1 initial stack, echoes stdin,
#            writes a stderr marker and exits 7;
#   server   tests/m3_chromium.mjs --serve unit-tests tests/serve.mjs (the PORT
#            line, MIME, HEAD, no-store, traversal, directory and symlink
#            rejection). Always runs, so the server has evidence without a
#            browser;
#   parity   tests/m3_chromium.mjs runs the fixture through the main-thread
#            createRuntime and through tests/browser-runner.html in headless
#            Chromium over CDP, then compares exitCode and stdout/stderr hex
#            byte-for-byte. Chromium missing is a skip; present but broken is a
#            failure (§8.5).
#
# usage: tests/m3_chromium.sh     offline; builds and runs are serialised with
#                                 flock $LOCK. Last line: PASS: m3 chromium
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
NODE=${NODE:-node}
CHROMIUM=${CHROMIUM:-${X64LANG_CHROMIUM:-chromium}}
export CHROMIUM
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m3-chromium
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
skip() { printf 'skip: %s\n' "$*"; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 chromium"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 chromium"
    exit 0
}

for tool in "$NODE" timeout; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_chromium.sh: missing $tool" >&2
        exit 1
    fi
done

# The documented invocation is `flock $LOCK tests/m3_chromium.sh`; the outer
# flock keeps its fd open, so a child flock on the same file would block
# forever. Skip the inner flock when the lock is already inherited (same rule
# as tests/run.sh, tests/m3_api.sh and tests/m3_worker.sh).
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
# Static checks: syntax, the 100-column rule and the browser constraints.
# ---------------------------------------------------------------------------
say "static: syntax, line width and browser constraints"
for f in tests/serve.mjs tests/browser-runner.mjs tests/m3_chromium.mjs; do
    if lock "$NODE" --check "$f" >"$WORK/check.log" 2>&1; then
        ok "node --check $f"
    else
        cat "$WORK/check.log"
        bad "node --check $f failed"
    fi
done

long_lines=$(awk 'length > 100 { print FILENAME ":" FNR ": " length }' \
    tests/serve.mjs tests/browser-runner.mjs tests/browser-runner.html \
    tests/m3_chromium.mjs tests/m3_chromium.sh)
if [ -z "$long_lines" ]; then
    ok "the browser-harness files keep every line within 100 columns"
else
    printf '%s\n' "$long_lines"
    bad "a browser-harness line exceeds 100 columns"
fi

if grep -nE 'SharedArrayBuffer|Atomics[.(\[]|eval\(|new Function' \
        tests/browser-runner.mjs tests/browser-runner.html \
        >"$WORK/forbidden.log" 2>&1; then
    cat "$WORK/forbidden.log"
    bad "the browser runner uses a forbidden shared-memory/eval feature"
else
    ok "the browser runner uses no SharedArrayBuffer, Atomics, eval or Function"
fi

if grep -nE 'https?://' tests/browser-runner.mjs tests/browser-runner.html \
        >"$WORK/absolute-url.log" 2>&1; then
    cat "$WORK/absolute-url.log"
    bad "the browser runner names an absolute URL instead of a same-origin path"
else
    ok "the browser runner only requests same-origin paths"
fi

if grep -q "from '../js/api.mjs'" tests/browser-runner.mjs \
        && grep -q 'createBrowserWorkerFactory(workerUrl)' tests/browser-runner.mjs \
        && grep -q 'createWorkerRuntime' tests/browser-runner.mjs; then
    ok "the page uses createWorkerRuntime and createBrowserWorkerFactory(workerUrl)"
else
    bad "the page does not use the public worker surface"
fi

if grep -q "window.m3Result" tests/browser-runner.mjs \
        && grep -q 'browser-runner.mjs' tests/browser-runner.html; then
    ok "the page loads browser-runner.mjs and publishes window.m3Result"
else
    bad "the page does not publish window.m3Result"
fi

if grep -q "127.0.0.1" tests/serve.mjs && grep -q 'no-store' tests/serve.mjs \
        && grep -q 'application/wasm' tests/serve.mjs; then
    ok "tests/serve.mjs binds 127.0.0.1, sets no-store and the wasm MIME"
else
    bad "tests/serve.mjs lost one of its §4.8 invariants"
fi

# ---------------------------------------------------------------------------
# The wasm32 parity fixture: reads the initial stack through the four process
# imports, writes argv/env/stdin markers to fd 1, a marker to fd 2 and exits 7.
# ---------------------------------------------------------------------------
say "build the wasm32 parity fixture"
HAVE_WASM=0
if ! command -v "$CLANG" >/dev/null 2>&1; then
    skip "clang not found ($CLANG); the fixture and the Chromium leg are skipped"
else
    cat >"$WORK/args.c" <<'ARGS_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/m3_chromium.sh: the M3-5b Chromium/Node parity fixture. */
typedef long long i64;

#define IMPORT(name) __attribute__((import_module("env"), import_name(#name)))

IMPORT(__x64_host_fd_read) extern int __x64_host_fd_read(int fd, void *ptr, int len);
IMPORT(__x64_host_fd_write) extern int __x64_host_fd_write(int fd, void *ptr, int len);
IMPORT(__x64_host_exit) extern void __x64_host_exit(int code);
IMPORT(__x64_host_argc) extern int __x64_host_argc(void);
IMPORT(__x64_host_envc) extern int __x64_host_envc(void);
IMPORT(__x64_host_arg) extern int __x64_host_arg(int index, void *dst, int cap);
IMPORT(__x64_host_env) extern int __x64_host_env(int index, void *dst, int cap);

static int text_len(const char *text)
{
    int n = 0;
    while (text[n] != 0)
        n += 1;
    return n;
}

static void put_text(int fd, const char *text)
{
    __x64_host_fd_write(fd, (void *)text, text_len(text));
}

static void put_int(int fd, int value)
{
    char digits[12];
    int n = 0;
    int i;
    if (value < 0) {
        put_text(fd, "-");
        value = -value;
    }
    do {
        digits[n] = (char)('0' + value % 10);
        n += 1;
        value /= 10;
    } while (value > 0);
    for (i = n - 1; i >= 0; i--)
        __x64_host_fd_write(fd, (void *)&digits[i], 1);
}

static void put_indexed(int fd, const char *kind, int index, const char *bytes, int length)
{
    put_text(fd, kind);
    put_text(fd, "[");
    put_int(fd, index);
    put_text(fd, "]=");
    if (length >= 0)
        __x64_host_fd_write(fd, (void *)bytes, length);
    else
        put_text(fd, "<unreadable>");
    put_text(fd, "\n");
}

i64 _start(void)
{
    char value[64];
    char input[64];
    int argc = __x64_host_argc();
    int envc = __x64_host_envc();
    int count;
    int i;

    put_text(1, "argc=");
    put_int(1, argc);
    put_text(1, "\n");
    for (i = 0; i < argc; i++)
        put_indexed(1, "argv", i, value, __x64_host_arg(i, value, 64));
    for (i = 0; i < envc; i++)
        put_indexed(1, "env", i, value, __x64_host_env(i, value, 64));
    count = __x64_host_fd_read(0, input, 64);
    put_text(1, "stdin=");
    if (count > 0)
        __x64_host_fd_write(1, input, count);
    else if (count == 0)
        put_text(1, "<eof>");
    else
        put_text(1, "<error>");
    put_text(1, "\n");
    put_text(2, "chromium-parity: stderr\n");
    __x64_host_exit(7);
    return 0;
}
ARGS_C_EOF
    if lock "$CLANG" --target=wasm32 -O2 -nostdlib -Wno-override-module \
            -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
            -Wl,--allow-undefined "$WORK/args.c" -o "$WORK/args.wasm" \
            >"$WORK/args-wasm.log" 2>&1; then
        ok "clang built build/m3-chromium/args.wasm"
        HAVE_WASM=1
    else
        cat "$WORK/args-wasm.log"
        bad "clang could not build the parity fixture"
    fi
fi

# ---------------------------------------------------------------------------
# Server leg: the static server unit tests. No browser and no clang needed.
# ---------------------------------------------------------------------------
say "server: unit-test tests/serve.mjs"
lock "$NODE" tests/m3_chromium.mjs --serve >"$WORK/serve.log" 2>&1
serve_rc=$?
cat "$WORK/serve.log"
serve_oks=$(grep -c '^ok:' "$WORK/serve.log" || true)
OKS=$((OKS + serve_oks))
if [ "$serve_rc" -eq 0 ]; then
    ok "tests/m3_chromium.mjs --serve exited 0"
else
    bad "tests/m3_chromium.mjs --serve failed (exit $serve_rc)"
fi
if grep -q '^SERVE: PASS$' "$WORK/serve.log"; then
    ok "the server leg reported SERVE: PASS"
else
    bad "the server leg did not reach SERVE: PASS"
fi
if grep -qE '^FAIL:' "$WORK/serve.log"; then
    bad "the server leg logged a failure"
fi

# ---------------------------------------------------------------------------
# Browser leg: only when both clang and Chromium are present.
# ---------------------------------------------------------------------------
say "parity: Chromium Worker vs the Node main thread"
HAVE_CHROMIUM=0
if command -v "$CHROMIUM" >/dev/null 2>&1; then
    HAVE_CHROMIUM=1
    if "$CHROMIUM" --version >"$WORK/chromium-version.log" 2>&1; then
        ok "chromium: $(head -n 1 "$WORK/chromium-version.log")"
    else
        cat "$WORK/chromium-version.log"
        bad "chromium is installed but --version failed"
        HAVE_CHROMIUM=0
    fi
else
    skip "chromium not found ($CHROMIUM)"
fi

if [ "$FAILED" -ne 0 ]; then
    finish
fi
if [ "$HAVE_WASM" -eq 0 ]; then
    skip "the wasm fixture is missing; the Chromium parity leg is skipped"
elif [ "$HAVE_CHROMIUM" -eq 0 ]; then
    skip "chromium is unavailable; the Chromium parity leg is skipped"
else
    lock timeout 120 "$NODE" tests/m3_chromium.mjs "$WORK/args.wasm" \
        >"$WORK/parity.log" 2>&1
    parity_rc=$?
    cat "$WORK/parity.log"
    parity_oks=$(grep -c '^ok:' "$WORK/parity.log" || true)
    OKS=$((OKS + parity_oks))

    if grep -q '^skip: chromium not found$' "$WORK/parity.log"; then
        skip "the driver could not find chromium; the parity leg is skipped"
    elif [ "$parity_rc" -eq 124 ]; then
        bad "the Chromium driver timed out after 120 s"
    elif [ "$parity_rc" -ne 0 ]; then
        bad "tests/m3_chromium.mjs failed (exit $parity_rc)"
    else
        ok "tests/m3_chromium.mjs exited 0"
    fi

    if [ "$parity_rc" -eq 0 ] \
            && ! grep -q '^skip: chromium not found$' "$WORK/parity.log"; then
        if grep -q '^PARITY: matched' "$WORK/parity.log"; then
            ok "the Chromium Worker result is byte-identical to Node"
        else
            bad "the Chromium result did not match Node (no PARITY: matched)"
        fi
        for line in 'PARITY: node ' 'PARITY: browser '; do
            if grep -q "^$line" "$WORK/parity.log"; then
                ok "the driver reported $line"
            else
                bad "the driver did not report $line"
            fi
        done
        if grep -qE '^FAIL:' "$WORK/parity.log"; then
            bad "the Chrome parity harness logged a failure"
        fi
    fi
fi

finish
