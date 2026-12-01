#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_wasm_cache.sh -- M3-6c: the explicit Node wasm artifact cache and the
# §7.8 size/startup budgets.
#
# Two legs behind one PASS line:
#
#   cache   tests/wasm_cache.mjs drives js/cache.mjs through every documented
#           state: a miss/hit pair for { path } and for { url }, the exact
#           four-line manifest, 'off' for byte/Module inputs and for an absent
#           cacheDir, 'corrupt' for every damaged entry (short/extra/wrong
#           manifest, size, digest, directory, symlink), a cache that cannot
#           be written (warning only, never a failed run), traps and
#           cancellation, and the §5.6 rule that `cache` is the only field that
#           differs between a cached and an uncached run. The entry files are
#           then re-checked here with sha256sum/stat, independently of the
#           harness' own node:crypto arithmetic.
#   budget  tests/budget.mjs measures the four §7.8 artifacts with stat, the
#           npm tarball with `npm pack --dry-run` and the main-thread cold
#           start (1 warmup + 5 runs, median) against the hard budgets.
#
# Everything is offline; the only network leg is a 127.0.0.1 server started by
# the harness itself. Missing budget artifacts are built here with the same
# commands tests/run.sh uses, because a budget is never skipped.
#
#   ./tests/m3_wasm_cache.sh        # exit 0 and "PASS: m3 wasm cache"
#
# tools can be overridden: C6C=... CLANG=... GCC=... NODE=... LOCK=...
set -u
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
BUILD=build
WORK=$BUILD/m3-wasm-cache
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 wasm cache"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 wasm cache"
    exit 0
}

for tool in "$GCC" "$CLANG" "$NODE"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "m3_wasm_cache.sh: missing $tool" >&2
        exit 1
    fi
done
[ -x "$C6C" ] || { echo "m3_wasm_cache.sh: missing c6c at $C6C (set C6C=...)" >&2; exit 1; }
[ -x scripts/build-wasm.sh ] || {
    echo "m3_wasm_cache.sh: scripts/build-wasm.sh is missing or not executable" >&2
    exit 1
}

# The documented invocation `flock $LOCK tests/m3_wasm_cache.sh` keeps its fd
# open across exec, so an inherited lock is detected and calls run directly
# (same rule as tests/run.sh and tests/m3_api.sh).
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
# Static checks: the cache module is isomorphic, the API reaches it, and there
# is no implicit cache directory anywhere (the cache is opt-in only).
# ---------------------------------------------------------------------------
say "static: js/cache.mjs stays isomorphic and the cache is explicit"
if grep -nE "^import .*from 'node:" js/cache.mjs >"$WORK/cache-node.log"; then
    cat "$WORK/cache-node.log"
    bad "js/cache.mjs has a top-level node:* import"
else
    ok "js/cache.mjs has no top-level node:* import"
fi
if grep -q "import('node:crypto')" js/cache.mjs \
        && grep -q "import('node:fs/promises')" js/cache.mjs; then
    ok "js/cache.mjs loads node:crypto and node:fs/promises lazily"
else
    bad "js/cache.mjs is missing one of the lazy node:* imports"
fi
if grep -n "homedir\|XDG_CACHE\|\.cache/x64lang" js/cache.mjs \
        >"$WORK/cache-home.log" 2>/dev/null; then
    cat "$WORK/cache-home.log"
    bad "js/cache.mjs implies a default cache directory"
else
    ok "js/cache.mjs has no implicit user-home cache directory"
fi
if grep -q "from './cache.mjs'" js/api.mjs; then
    ok "js/api.mjs imports the cache helper"
else
    bad "js/api.mjs does not import js/cache.mjs"
fi
if grep -nE "^import .*from 'node:" js/api.mjs >"$WORK/api-node.log"; then
    cat "$WORK/api-node.log"
    bad "js/api.mjs has a top-level node:* import"
else
    ok "js/api.mjs keeps every node:* import lazy"
fi
for f in js/cache.mjs js/api.mjs js/node-api.mjs tests/wasm_cache.mjs tests/budget.mjs; do
    if lock "$NODE" --check "$f" >"$WORK/check.log" 2>&1; then
        ok "node --check $f"
    else
        cat "$WORK/check.log"
        bad "node --check $f failed"
    fi
done

# ---------------------------------------------------------------------------
# Build the front end and the two cache fixtures (hello for the byte-exact
# output, badcall for a structured trap under the cache).
# ---------------------------------------------------------------------------
say "build x64lang and the cache fixtures"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "build.sh produced $BUILD/x64lang"
else
    cat "$WORK/build.log"
    bad "build.sh failed"
    finish
fi

FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,--unresolved-symbols=ignore-all"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,-rpath,\$ORIGIN -L$BUILD/fixtures/m2"

if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/hello.c -o "$WORK/hello" \
        >"$WORK/hello-gcc.log" 2>&1; then
    ok "gcc built the hello fixture"
else
    cat "$WORK/hello-gcc.log"
    bad "cannot build the hello fixture"
fi
if lock "$GCC" $M2_MAIN_FLAGS tests/fixtures/m2/badcall.c -o "$WORK/badcall" \
        >"$WORK/badcall-gcc.log" 2>&1; then
    ok "gcc built the badcall fixture"
else
    cat "$WORK/badcall-gcc.log"
    bad "cannot build the badcall fixture"
fi
if lock ./scripts/build-wasm.sh "$WORK/hello" "$WORK/hello.wasm" \
        >"$WORK/hello-wasm.log" 2>&1; then
    ok "build-wasm.sh built the hello .wasm"
else
    cat "$WORK/hello-wasm.log"
    bad "build-wasm.sh could not build hello.wasm"
fi
if lock ./scripts/build-wasm.sh "$WORK/badcall" "$WORK/badcall.wasm" \
        >"$WORK/badcall-wasm.log" 2>&1; then
    ok "build-wasm.sh built the badcall .wasm"
else
    cat "$WORK/badcall-wasm.log"
    bad "build-wasm.sh could not build badcall.wasm"
fi
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# ---------------------------------------------------------------------------
# The functional harness.
# ---------------------------------------------------------------------------
say "run the wasm-cache harness"
if lock "$NODE" tests/wasm_cache.mjs "$WORK/hello.wasm" "$WORK/badcall.wasm" \
        "$WORK/harness" tests/expected/hello.out >"$WORK/harness.log" 2>&1; then
    harness_checks=$(grep -c '^ok:' "$WORK/harness.log")
    summary=$(grep '^SUMMARY: ' "$WORK/harness.log" | tail -1)
    ok "tests/wasm_cache.mjs passed ($harness_checks checks; ${summary:-no summary})"
else
    cat "$WORK/harness.log"
    bad "the wasm-cache harness failed"
fi

# ---------------------------------------------------------------------------
# Independent verification of the { path } entry with sha256sum/stat: the
# harness left its e2e cache dir in place for exactly this.
# ---------------------------------------------------------------------------
say "sha256sum/stat check of the cached entry"
HELLO_SHA=$(sha256sum "$WORK/hello.wasm" | awk '{print $1}')
ENTRY=$WORK/harness/e2e/wasm/$HELLO_SHA.wasm
MANIFEST=$WORK/harness/e2e/wasm/$HELLO_SHA.manifest
if [ "$(printf '%s' "$HELLO_SHA" | wc -c | tr -d ' ')" -eq 64 ] \
        && [ -f "$ENTRY" ] && [ -f "$MANIFEST" ]; then
    ok "the entry is named by the 64-hex sha256sum of the source"
else
    bad "the harness left no $HELLO_SHA entry under $WORK/harness/e2e/wasm"
fi
ENTRY_SHA=$(sha256sum "$ENTRY" 2>/dev/null | awk '{print $1}')
if [ "$ENTRY_SHA" = "$HELLO_SHA" ]; then
    ok "sha256sum of the cached .wasm equals its entry name"
else
    bad "cached .wasm sha256 is [$ENTRY_SHA], want $HELLO_SHA"
fi
if cmp -s "$ENTRY" "$WORK/hello.wasm"; then
    ok "the cached .wasm is byte-identical to the source"
else
    bad "the cached .wasm differs from the source"
fi
ENTRY_SIZE=$(stat -c %s "$ENTRY" 2>/dev/null)
if [ -n "$ENTRY_SIZE" ] && grep -Fqx "size $ENTRY_SIZE" "$MANIFEST" 2>/dev/null; then
    ok "the manifest size matches stat(1) of the .wasm ($ENTRY_SIZE bytes)"
else
    bad "the manifest size does not match stat of the .wasm"
fi
if grep -Fqx "sha256 $HELLO_SHA" "$MANIFEST" 2>/dev/null; then
    ok "the manifest sha256 line matches sha256sum"
else
    bad "the manifest sha256 line does not match sha256sum"
fi
MANIFEST_OK=1
for line in 'x64lang-wasm-cache 1' 'abi 3'; do
    if ! grep -Fqx "$line" "$MANIFEST" 2>/dev/null; then
        bad "the manifest is missing the exact line: $line"
        MANIFEST_OK=0
    fi
done
if [ "$(wc -l <"$MANIFEST" 2>/dev/null | tr -d ' ')" = "4" ]; then
    ok "the manifest is exactly four lines"
else
    bad "the manifest does not have exactly four lines"
fi
if [ "$MANIFEST_OK" -eq 1 ]; then
    ok "the manifest header and abi 3 are exact"
fi
if [ "$(stat -c %a "$(dirname "$ENTRY")" 2>/dev/null)" = "700" ]; then
    ok "the wasm cache directory is mode 0700"
else
    bad "the wasm cache directory mode is $(stat -c %a "$(dirname "$ENTRY")" 2>/dev/null)"
fi
if find "$WORK/harness/e2e/wasm" -maxdepth 1 -name '*.tmp.*' 2>/dev/null | grep -q .; then
    bad "the harness left a temporary entry file behind"
else
    ok "no .tmp file is left in the entry directory"
fi

# ---------------------------------------------------------------------------
# The §7.8 budgets. Missing artifacts are built with the tests/run.sh command
# lines; a budget never skips, so a build failure here is a FAIL.
# ---------------------------------------------------------------------------
say "§7.8 budget: build any missing artifact"
mkdir -p "$BUILD/fixtures/m2"

# build_static_wasm <output> <source> [extra gcc flags...]
build_static_wasm() {
    out=$1
    src=$2
    shift 2
    [ -f "$out" ] && return 0
    lock "$GCC" $FIXTURE_FLAGS "$@" "tests/fixtures/$src.c" \
        -o "$BUILD/fixtures/$src" >"$WORK/budget-$src-gcc.log" 2>&1 || return 1
    lock ./scripts/build-wasm.sh "$BUILD/fixtures/$src" "$out" \
        >"$WORK/budget-$src-wasm.log" 2>&1
}

# build_m2_wasm <output> <source> <flags after the source>
build_m2_wasm() {
    out=$1
    src=$2
    after=$3
    [ -f "$out" ] && return 0
    if [ ! -f "$BUILD/fixtures/m2/libadd.so" ]; then
        lock "$GCC" -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
            tests/fixtures/m2/libadd.c -Wl,-soname,libadd.so \
            -o "$BUILD/fixtures/m2/libadd.so" >"$WORK/budget-libadd.log" 2>&1 \
            || return 1
    fi
    lock "$GCC" $M2_MAIN_FLAGS "tests/fixtures/m2/$src.c" $after \
        -o "$BUILD/fixtures/m2/$src" >"$WORK/budget-$src-gcc.log" 2>&1 || return 1
    lock ./scripts/build-wasm.sh "$BUILD/fixtures/m2/$src" "$out" \
        --lib "$BUILD/fixtures/m2/libadd.so" >"$WORK/budget-$src-wasm.log" 2>&1
}

build_static_wasm "$BUILD/hello.wasm" hello || bad "cannot build $BUILD/hello.wasm"
build_static_wasm "$BUILD/multi.wasm" multi -O0 || bad "cannot build $BUILD/multi.wasm"
build_m2_wasm "$BUILD/m2/main_add.wasm" main_add "-Wl,--emit-relocs -ladd" \
    || bad "cannot build $BUILD/m2/main_add.wasm"
build_m2_wasm "$BUILD/m2/dlopen.wasm" dlopen "-Wl,-E -Wl,--emit-relocs" \
    || bad "cannot build $BUILD/m2/dlopen.wasm"
if [ "$FAILED" -eq 0 ]; then
    ok "the four §7.8 wasm artifacts are present"
fi

say "§7.8 budget: sizes, tarball and cold start"
lock "$NODE" tests/budget.mjs "$PWD" "$PWD/$BUILD" >"$WORK/budget.log" 2>&1
budget_rc=$?
cat "$WORK/budget.log"
if [ "$budget_rc" -eq 0 ] && grep -qx 'PASS: m3 budget' "$WORK/budget.log"; then
    ok "tests/budget.mjs: $(grep -c '^ok:' "$WORK/budget.log") budget checks passed"
elif [ "$budget_rc" -eq 0 ]; then
    bad "tests/budget.mjs exited 0 without its PASS line"
else
    bad "tests/budget.mjs failed (exit $budget_rc)"
fi

finish
