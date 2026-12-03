#!/bin/sh
# tests/agent_probe.sh — run the real lifted uya-agent against a local mock
# OpenAI-compatible endpoint with the X64_ENABLE_NET host.
#
# usage: tests/agent_probe.sh [path/to/uya-agent-net.wasm]
#
# The acceptance is that the guest reaches the HTTP server (the server logs the
# POST request) and that the probe reports HTTP status 200.  A socket/ENOSYS
# failure is a hard failure, never a skip.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
WASM=${1:-/tmp/uya-agent-net.wasm}
WORK=${TMPDIR:-/tmp}/x64lang-agent-probe.$$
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

if [ ! -f "$WASM" ]; then
    echo "agent_probe: FAIL: missing $WASM" >&2
    exit 1
fi

node "$ROOT/tests/mock_openai_server.mjs" >"$WORK/server.log" 2>&1 &
SRV_PID=$!

i=0
while ! grep -q '^PORT ' "$WORK/server.log" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
        cat "$WORK/server.log" >&2
        echo "agent_probe: FAIL: mock server did not start" >&2
        exit 1
    fi
    if ! kill -0 "$SRV_PID" 2>/dev/null; then
        cat "$WORK/server.log" >&2
        echo "agent_probe: FAIL: mock server exited" >&2
        exit 1
    fi
    sleep 0.1
done
PORT=$(awk '/^PORT /{print $2; exit}' "$WORK/server.log")
echo "agent_probe: mock OpenAI server on 127.0.0.1:$PORT"

set +e
UYA_AGENT_API_KEY=dummy timeout 120 node "$ROOT/tools/wasm-host/run-x64agent-net.mjs" \
    --wasm "$WASM" -- --probe --base-url "http://127.0.0.1:$PORT/v1" \
    --api=openai-completions >"$WORK/guest.out" 2>"$WORK/guest.err"
GUEST_RC=$?
set -e

i=0
while kill -0 "$SRV_PID" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 300 ]; then
        echo "agent_probe: FAIL: mock server did not finish" >&2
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

echo "--- guest stdout ---"
cat "$WORK/guest.out"
echo "--- guest stderr ---"
cat "$WORK/guest.err"
echo "--- mock server log ---"
cat "$WORK/server.log"

if [ "$GUEST_RC" -ne 0 ]; then
    echo "agent_probe: FAIL: guest exit $GUEST_RC" >&2
    exit 1
fi
if [ "$SRV_RC" -ne 0 ]; then
    echo "agent_probe: FAIL: mock server exit $SRV_RC" >&2
    exit 1
fi
if ! grep -q '^REQ POST /v1/chat/completions$' "$WORK/server.log"; then
    echo "agent_probe: FAIL: no POST /v1/chat/completions observed" >&2
    exit 1
fi
if ! grep -q 'probe: HTTP status = 200' "$WORK/guest.out" "$WORK/guest.err"; then
    echo "agent_probe: FAIL: probe did not report HTTP 200" >&2
    exit 1
fi
if grep -qE 'ENOSYS|ENOTSUP|socket.*(fail|error)|connect.*(fail|error)' "$WORK/guest.err"; then
    echo "agent_probe: FAIL: guest reported a syscall/network failure" >&2
    exit 1
fi
echo "PASS: agent_probe"
