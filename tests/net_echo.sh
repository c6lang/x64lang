#!/bin/sh
# tests/net_echo.sh — X64_ENABLE_NET end-to-end TCP fixture.
#
# Builds tests/fixtures/net_echo.c as a static x86-64 ELF, lifts it with the
# local x64lang and links wasm/x64_runtime.c with -DX64_ENABLE_NET=1, then
# runs the guest through tools/wasm-host/run-x64agent-net.mjs against a
# loopback echo server.  The guest itself exits 0 only when the four echoed
# bytes are exactly "ping"; this script additionally requires the server to
# have logged ECHOED "ping".
#
# This is an opt-in leg, not part of the default tests/run.sh gate.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CC=${CC:-cc}
WORK=${TMPDIR:-/tmp}/x64lang-net-echo.$$
mkdir -p "$WORK"
SRV_PID=
cleanup() {
    if [ -n "$SRV_PID" ]; then
        kill "$SRV_PID" 2>/dev/null || true
        wait "$SRV_PID" 2>/dev/null || true
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT HUP INT TERM

echo "net_echo: compiling tests/fixtures/net_echo.c"
"$CC" -O2 -static -no-pie "$ROOT/tests/fixtures/net_echo.c" -o "$WORK/net_echo"
file "$WORK/net_echo" | grep -q 'ELF 64-bit' || {
    echo "net_echo: FAIL: cc did not produce a 64-bit ELF" >&2
    exit 1
}

echo "net_echo: lifting + linking with X64_ENABLE_NET=1"
"$ROOT/scripts/build-wasm.sh" "$WORK/net_echo" "$WORK/net_echo.wasm" \
    -DX64_ENABLE_NET=1 >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    echo "net_echo: FAIL: build" >&2
    exit 1
}

node "$ROOT/tests/net_echo_server.mjs" >"$WORK/server.log" 2>&1 &
SRV_PID=$!

i=0
while ! grep -q '^PORT ' "$WORK/server.log" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
        cat "$WORK/server.log" >&2
        echo "net_echo: FAIL: echo server did not start" >&2
        exit 1
    fi
    if ! kill -0 "$SRV_PID" 2>/dev/null; then
        cat "$WORK/server.log" >&2
        echo "net_echo: FAIL: echo server exited before listening" >&2
        exit 1
    fi
    sleep 0.1
done
PORT=$(awk '/^PORT /{print $2; exit}' "$WORK/server.log")
echo "net_echo: server on 127.0.0.1:$PORT"

set +e
timeout 20 node "$ROOT/tools/wasm-host/run-x64agent-net.mjs" \
    --wasm "$WORK/net_echo.wasm" -- "$PORT" >"$WORK/guest.out" 2>"$WORK/guest.err"
GUEST_RC=$?
set -e

i=0
while kill -0 "$SRV_PID" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 150 ]; then
        echo "net_echo: FAIL: echo server did not finish" >&2
        exit 1
    fi
    sleep 0.1
done
if wait "$SRV_PID" 2>/dev/null; then
    SRV_RC=0
else
    SRV_RC=$?
fi
SRV_PID=

cat "$WORK/guest.out"
if [ -s "$WORK/guest.err" ]; then
    cat "$WORK/guest.err" >&2
fi
cat "$WORK/server.log"

if [ "$GUEST_RC" -ne 0 ]; then
    echo "net_echo: FAIL: guest exit $GUEST_RC" >&2
    exit 1
fi
if [ "$SRV_RC" -ne 0 ]; then
    echo "net_echo: FAIL: server exit $SRV_RC" >&2
    exit 1
fi
if ! grep -q '^ECHOED ' "$WORK/server.log"; then
    echo "net_echo: FAIL: server did not log the echoed bytes" >&2
    exit 1
fi
if ! grep -q '^net_echo: ok$' "$WORK/guest.out"; then
    echo "net_echo: FAIL: guest did not report ok" >&2
    exit 1
fi
echo "PASS: net_echo"
