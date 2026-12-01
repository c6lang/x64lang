#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_notice.sh -- M3-6: the --notice / --help / --version CLI text.
#
# The CLI half of the card's gate (docs/m3-design.md 6.7 and 10.2 M3-6).
# `x64lang --notice` is informational like --version/--help:
#
#   text     stdout carries the version line, the licensing stance, the M3
#            limits and the no-warranty paragraph, with no "x64lang:" prefix;
#   exit     exit code 0 and empty stderr, no input file needed and nothing
#            lifted, so no IR appears and no output file is written;
#   source   the frontend license id is read from LICENSE at run time: a
#            different LICENSE file changes the line and a missing one reports
#            "unknown", which a hardcoded "MIT" could not do;
#   sync     every key paragraph is byte-identical to NOTICE's runtime section;
#   surface  --help lists --notice and --version prints 0.4.0-m3.
#
# Everything is offline and deterministic. The one build and every execution
# are serialised with flock /tmp/x64lang-verify.lock; the documented
# invocation `flock $LOCK tests/m3_notice.sh` keeps its fd open across exec, so
# an inherited lock is detected and calls run directly instead of deadlocking
# on a second flock.
#
#   ./tests/m3_notice.sh      # exit 0 and "PASS: m3 notice"
#
# tools can be overridden: C6C=... LOCK=...
set -u
cd "$(dirname "$0")/.." || exit 1

ROOT=$(pwd)
C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
BUILD=build
WORK=$BUILD/m3-notice
VERSION=0.4.0-m3
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 notice"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 notice"
    exit 0
}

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

[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)" >&2; exit 1; }
mkdir -p "$WORK"

say "building x64lang"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "$(tail -1 "$WORK/build.log")"
else
    bad "build.sh failed"
    tail -20 "$WORK/build.log"
    finish
fi

X64LANG=./$BUILD/x64lang

# --- 1. the notice text ---------------------------------------------------
say "--notice: stdout, exit 0, empty stderr, no input file"
NOTICE_OUT=$WORK/notice.out
NOTICE_ERR=$WORK/notice.err
: >"$NOTICE_OUT"
: >"$NOTICE_ERR"
lock "$X64LANG" --notice >"$NOTICE_OUT" 2>"$NOTICE_ERR"
rc=$?
if [ "$rc" -eq 0 ]; then
    ok "--notice exits 0 without an input file"
else
    bad "--notice exited $rc"
fi
if [ ! -s "$NOTICE_ERR" ]; then
    ok "--notice leaves stderr empty"
else
    bad "--notice wrote to stderr: $(cat "$NOTICE_ERR")"
fi

notice_head="x64lang $VERSION -- x86-64 machine code as an LLVM source language"
if grep -Fqx "$notice_head" "$NOTICE_OUT"; then
    ok "--notice starts with the version line: $notice_head"
else
    bad "--notice is missing its version line"
fi
if grep -Fqx 'Frontend license: MIT (see LICENSE).' "$NOTICE_OUT"; then
    ok "--notice names the license from LICENSE"
else
    bad "--notice does not print 'Frontend license: MIT (see LICENSE).'"
fi
if grep -Fq 'Translation is not relicensing.' "$NOTICE_OUT"; then
    ok "--notice states that translation is not relicensing"
else
    bad "--notice is missing the translation-not-relicensing paragraph"
fi
if grep -Fq 'No authorization bypass:' "$NOTICE_OUT"; then
    ok "--notice states that it does no authorization bypass"
else
    bad "--notice is missing the no-authorization-bypass paragraph"
fi
if grep -Fqx 'The runtime and the lifted output are provided "as is", without warranty.' \
        "$NOTICE_OUT"; then
    ok "--notice states the as-is/no-warranty position"
else
    bad "--notice is missing the no-warranty line"
fi
if grep -Eq '^(define|declare|; ModuleID|target (datalayout|triple))' "$NOTICE_OUT"; then
    bad "--notice emitted IR"
else
    ok "--notice emitted no IR"
fi

# --- 2. the M3 limits list ------------------------------------------------
say "the M3 limits list"
limits_missing=0
while IFS= read -r want; do
    if ! grep -Fqx "$want" "$NOTICE_OUT"; then
        bad "--notice is missing the limit line: $want"
        limits_missing=$((limits_missing + 1))
    fi
done <<'EOF'
Limits (M3):
  - static ELF64 inputs with a closed set of DSOs; no TLS, threads,
    signals, fork/exec, arbitrary dlopen, interpreter or JIT
  - self-modifying code is a diagnosed trap; unknown instructions are
    hard errors with the guest address
  - no real libc userland and no kernel fidelity
EOF
if [ "$limits_missing" -eq 0 ]; then
    ok "--notice prints the header and all three M3 limits"
fi

# --- 3. NOTICE stays in sync ----------------------------------------------
say "NOTICE's runtime section matches --notice"
KEYS=$WORK/notice.keys
awk '/^Runtime / { seen = 1; next } seen && /^  / { sub(/^  /, ""); print }' \
    NOTICE >"$KEYS"
key_count=$(wc -l <"$KEYS" | tr -d ' ')
if [ "$key_count" -eq 8 ]; then
    ok "NOTICE lists all $key_count --notice key lines"
else
    bad "NOTICE's runtime section has $key_count key lines, want 8"
fi
keys_missing=0
while IFS= read -r key_line; do
    if ! grep -Fqx "$key_line" "$NOTICE_OUT"; then
        bad "--notice is missing the NOTICE line: $key_line"
        keys_missing=$((keys_missing + 1))
    fi
done <"$KEYS"
if [ "$keys_missing" -eq 0 ] && [ "$key_count" -eq 8 ]; then
    ok "every NOTICE key line appears verbatim in --notice"
fi

# --- 4. the license id is read, not guessed -------------------------------
say "the license id comes from LICENSE at run time"
FAKE=$WORK/fake-license
rm -rf "$FAKE"
mkdir -p "$FAKE"
printf 'Apache License\nVersion 2.0, January 2004\n' >"$FAKE/LICENSE"
(cd "$FAKE" && "$ROOT/$BUILD/x64lang" --notice >notice.out 2>notice.err)
if grep -Fqx 'Frontend license: Apache-2.0 (see LICENSE).' "$FAKE/notice.out"; then
    ok "a different LICENSE changes the printed id"
else
    bad "a different LICENSE did not change the id: $(sed -n '3p' "$FAKE/notice.out")"
fi

BARE=$WORK/bare
BARE_BIN=$WORK/bare-bin
rm -rf "$BARE" "$BARE_BIN"
mkdir -p "$BARE" "$BARE_BIN"
ln -f "$ROOT/$BUILD/x64lang" "$BARE_BIN/x64lang" 2>/dev/null \
    || cp "$ROOT/$BUILD/x64lang" "$BARE_BIN/x64lang"
(cd "$BARE" && "$ROOT/$BARE_BIN/x64lang" --notice >notice.out 2>notice.err)
if grep -Fqx 'Frontend license: unknown (see LICENSE).' "$BARE/notice.out"; then
    ok "a missing LICENSE reports 'unknown' instead of guessing MIT"
else
    bad "a missing LICENSE printed: $(sed -n '3p' "$BARE/notice.out")"
fi

# --- 5. --help and --version ----------------------------------------------
say "--help lists --notice; --version prints $VERSION"
lock "$X64LANG" --help >"$WORK/help.out" 2>"$WORK/help.err"
help_rc=$?
if [ "$help_rc" -eq 0 ]; then
    ok "--help exits 0"
else
    bad "--help exited $help_rc"
fi
if grep -Fqx "$notice_head" "$WORK/help.out"; then
    ok "--help's header names the same version as --notice"
else
    bad "--help's header does not name $VERSION"
fi
if grep -Eq '^  --notice +print license/limits and exit$' "$WORK/help.out"; then
    ok "--help lists --notice"
else
    bad "--help does not list --notice"
fi
if [ ! -s "$WORK/help.err" ]; then
    ok "--help leaves stderr empty"
else
    bad "--help wrote to stderr: $(cat "$WORK/help.err")"
fi

lock "$X64LANG" --version >"$WORK/version.out" 2>"$WORK/version.err"
version_rc=$?
if [ "$version_rc" -eq 0 ] && grep -Fqx "x64lang $VERSION" "$WORK/version.out"; then
    ok "--version prints 'x64lang $VERSION'"
else
    bad "--version did not print 'x64lang $VERSION': $(cat "$WORK/version.out")"
fi
if [ ! -s "$WORK/version.err" ]; then
    ok "--version leaves stderr empty"
else
    bad "--version wrote to stderr: $(cat "$WORK/version.err")"
fi
if grep -Fq "\"version\": \"$VERSION\"" package.json; then
    ok "package.json declares the same version"
else
    bad "package.json does not declare $VERSION"
fi

# --- 6. informational precedence: the first option wins -------------------
say "informational options: the first one wins"
lock "$X64LANG" --notice --version >"$WORK/notice-version.out" \
    2>"$WORK/notice-version.err"
nv_rc=$?
if [ "$nv_rc" -eq 0 ] && cmp -s "$NOTICE_OUT" "$WORK/notice-version.out" \
        && [ ! -s "$WORK/notice-version.err" ]; then
    ok "--notice --version prints the notice once and ignores --version"
else
    bad "--notice --version did not print only the notice (exit $nv_rc)"
fi
lock "$X64LANG" --version --notice >"$WORK/version-notice.out" \
    2>"$WORK/version-notice.err"
vn_rc=$?
if [ "$vn_rc" -eq 0 ] && cmp -s "$WORK/version.out" "$WORK/version-notice.out" \
        && [ ! -s "$WORK/version-notice.err" ]; then
    ok "--version --notice prints only the version"
else
    bad "--version --notice did not print only the version (exit $vn_rc)"
fi

# --- 7. no input, no lift, no output file ---------------------------------
say "--notice ignores a positional argument instead of lifting it"
lock "$X64LANG" --notice "$WORK/no-such-input" >"$WORK/positional.out" \
    2>"$WORK/positional.err"
pos_rc=$?
if [ "$pos_rc" -eq 0 ] && cmp -s "$NOTICE_OUT" "$WORK/positional.out" \
        && [ ! -s "$WORK/positional.err" ]; then
    ok "a positional argument after --notice is ignored, not opened"
else
    bad "--notice with a positional argument misbehaved (exit $pos_rc)"
fi

say "--notice from another directory still finds the repository LICENSE"
ELSEWHERE=$WORK/elsewhere
rm -rf "$ELSEWHERE"
mkdir -p "$ELSEWHERE"
(cd "$ELSEWHERE" && "$ROOT/$BUILD/x64lang" --notice >notice.out 2>notice.err)
else_rc=$?
if [ "$else_rc" -eq 0 ] && [ ! -s "$ELSEWHERE/notice.err" ] \
        && grep -Fqx 'Frontend license: MIT (see LICENSE).' "$ELSEWHERE/notice.out"; then
    ok "--notice reads LICENSE next to the binary when the cwd has none"
else
    bad "--notice could not find LICENSE from another directory (exit $else_rc)"
fi
written=$(ls -A "$ELSEWHERE" | sort | tr '\n' ' ')
if [ "$written" = "notice.err notice.out " ]; then
    ok "--notice wrote no output file"
else
    bad "--notice left unexpected files behind: $written"
fi

finish
