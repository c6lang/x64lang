#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/sigdeliver.sh — guest signal delivery acceptance.
#
# Builds tests/fixtures/sigdeliver.c twice: the native binary (oracle)
# and the x64lang C99-lifted product.  Both are driven the same way:
# wait for READY, send SIGWINCH, expect the process to stay alive and
# print WINCH, then send SIGINT and expect SIGINT-HANDLED plus exit
# code 130.  The lifted run is the regression: before guest signal
# delivery the real handler was refused (-ENOSYS at install) and the
# process died by the signal itself (rc=-2, no marker).
#
#   ./tests/sigdeliver.sh    # exit 0 and "PASS: sigdeliver"

set -u
cd "$(dirname "$0")/.." || exit 1

CC=${CC:-cc}
BUILD=${BUILD:-build}
WORK=$BUILD/sigdeliver
mkdir -p "$WORK" || exit 1

say() { printf '\n== %s\n' "$*"; }
FAILED=0
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

[ -x "$BUILD/x64lang" ] || {
    echo "sigdeliver.sh: $BUILD/x64lang is missing (run ./build.sh)" >&2
    exit 1
}

say "building fixture (native oracle + lifted product)"
# The fixture is -nostdlib with raw syscalls so the lift stays small:
# it issues the same rt_sigaction(13) kernel_sigaction glibc would send.
if ! "$CC" -nostdlib -static -O1 -fno-asynchronous-unwind-tables -fcf-protection=none \
        tests/fixtures/sigdeliver.c -o "$WORK/sigdeliver.native" \
        2>"$WORK/gcc.log"; then
    cat "$WORK/gcc.log"
    bad "gcc failed to build the fixture"
    echo "FAIL: sigdeliver"
    exit 1
fi
ok "gcc built the native oracle"
if ! ./scripts/c99.sh "$WORK/sigdeliver.native" "$WORK/sigdeliver.gen" \
        >"$WORK/c99.log" 2>&1; then
    tail -30 "$WORK/c99.log"
    bad "c99.sh failed to lift/build the fixture"
    echo "FAIL: sigdeliver"
    exit 1
fi
ok "c99.sh built the lifted product"

# drive_one <binary> <label>: READY -> SIGWINCH/WINCH -> SIGINT/130.
# stdin is a FIFO held open on fd 9 (never delivers data, never EOFs):
# the binary is the direct background child, so $! is its pid and
# `wait $pid` reaps it -- the previous `sleep 30 | bin &` form made $!
# the pipeline/subshell pid, signals could miss the real process, and a
# bare `wait` could block on the sleep instead of the binary.
drive_one() {
    bin=$1
    label=$2
    out="$WORK/$label.out"
    fifo="$WORK/stdin.fifo"
    rm -f "$out" "$fifo"
    mkfifo "$fifo" || { bad "$label: mkfifo failed"; return; }
    exec 9<>"$fifo"
    "$bin" <"$fifo" >"$out" 2>&1 &
    pid=$!

    # Wait for READY (bounded poll of the output file).
    i=0
    while [ $i -lt 100 ]; do
        grep -q READY "$out" 2>/dev/null && break
        kill -0 "$pid" 2>/dev/null || break
        i=$((i + 1))
        sleep 0.1
    done
    if ! grep -q READY "$out" 2>/dev/null; then
        bad "$label: no READY from the process"
        kill -9 "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        exec 9>&-
        rm -f "$fifo"
        return
    fi
    ok "$label: READY seen"

    kill -WINCH "$pid" 2>/dev/null
    i=0
    while [ $i -lt 100 ]; do
        grep -q WINCH "$out" 2>/dev/null && break
        kill -0 "$pid" 2>/dev/null || break
        i=$((i + 1))
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null && grep -q WINCH "$out" 2>/dev/null; then
        ok "$label: SIGWINCH delivered, process alive, WINCH printed"
    else
        bad "$label: SIGWINCH not delivered (alive/output mismatch)"
    fi

    kill -INT "$pid" 2>/dev/null
    # Bounded wait: a handler that never exits must fail the test, not hang it.
    i=0
    while kill -0 "$pid" 2>/dev/null && [ $i -lt 100 ]; do
        i=$((i + 1))
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        bad "$label: process did not exit within 10s of SIGINT (killed)"
        kill -9 "$pid" 2>/dev/null
        rc=137
    fi
    wait "$pid" 2>/dev/null
    rc=$?
    exec 9>&-
    rm -f "$fifo"
    if grep -q SIGINT-HANDLED "$out" 2>/dev/null; then
        ok "$label: SIGINT-HANDLED marker printed"
    else
        bad "$label: no SIGINT-HANDLED marker (handler did not run)"
    fi
    if [ "$rc" -eq 130 ]; then
        ok "$label: exit code 130"
    else
        bad "$label: exit code $rc, want 130"
    fi
}

say "driving the native oracle"
drive_one "$WORK/sigdeliver.native" native
say "driving the lifted product"
drive_one "$WORK/sigdeliver.gen" lifted

echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: sigdeliver"
    exit 1
fi
echo "PASS: sigdeliver"
exit 0
