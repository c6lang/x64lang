#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/split_proto.sh -- PROTOTYPE: cut one x64 program into two wasm modules
# that share one Memory and one Table, and load the second one on first use.
#
# This is the minimum that proves the shape, not a feature. What it uses:
#
#   x64lang --program-module          one program per wasm module, imported
#                                    Memory + Table, own data window at
#                                    --global-base, own function window at
#                                    --table-base (tests/program_module.sh).
#   x64lang --program-module --func-range <lo>,<hi>
#                                    NEW, prototype: emit only the bodies of the
#                                    lifted functions whose guest address is in
#                                    [lo, hi) and *declare* the rest, so a call
#                                    that leaves the slice is a wasm import.
#   tests/split_proto.mjs             the host: instantiate slice 1, forward
#                                    each import into slice 2's own @__x64_call
#                                    dispatcher, and instantiate slice 2 on the
#                                    first such call.
#
# The three legs, all compared byte for byte with the same program's native run:
#   1. one module (--program-module, whole program): the differential reference
#   2. two slices, second loaded up front   (--eager)
#   3. two slices, second loaded on demand  (the point of the prototype)
#
# usage: tests/split_proto.sh
# tools: C6C (build.sh), GCC, NODE, readelf. Last line: PASS: split prototype.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GCC=${GCC:-gcc}
NODE=${NODE:-node}
READELF=${READELF:-readelf}
BUILD=${BUILD:-build}
WORK=$BUILD/split-proto
X64LANG=$BUILD/x64lang
# One shared image for every slice. Each slice links its own bookkeeping AND its
# own wasm shadow stack into its own data window (--global-base .. +~32 MiB with
# the current runtime), so the image has to hold one window per slice; 256 MiB
# leaves room for four.
MEM=${MEM:-268435456}
# Slice 1 at the historic 1 MiB window, slice 2 far enough above it that the two
# data windows cannot overlap.
BASE_A=${BASE_A:-1048576}
BASE_B=${BASE_B:-134217728}
# Function windows in the shared table.
TABLE_A=${TABLE_A:-1}
TABLE_B=${TABLE_B:-4096}

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
FAILED=0

for tool in "$GCC" "$NODE" "$READELF"; do
    command -v "$tool" >/dev/null 2>&1 || { echo "split_proto.sh: missing $tool" >&2; exit 1; }
done
[ -x "$X64LANG" ] || { echo "split_proto.sh: missing $X64LANG (run ./build.sh first)" >&2; exit 1; }
mkdir -p "$WORK"

# --- 1. the fixture and its native output (the ground truth) ----------------
say "split prototype: build the fixture and its native output"
"$GCC" -O1 -nostdlib -static -no-pie -fcf-protection=none \
    tests/fixtures/pm/split.c -o "$WORK/split" \
    || { echo "FAIL: cannot build the split fixture"; exit 1; }
"$WORK/split" > "$WORK/native.out"
NATIVE_EXIT=$?
[ "$NATIVE_EXIT" -eq 0 ] || { echo "FAIL: the fixture exited $NATIVE_EXIT natively"; exit 1; }
cmp -s "$WORK/native.out" tests/expected/pm_split.out \
    || { echo "FAIL: the native run disagrees with tests/expected/pm_split.out"; exit 1; }
ok "the fixture runs natively: exit $NATIVE_EXIT, $(wc -c < "$WORK/native.out") bytes, pinned expectation matches"

# The cut is the address of the *second* lifted function in address order, so
# slice 1 (which must carry @_start) is [_start, max) and slice 2 is [0, _start).
# Both numbers come out of the real ELF's .symtab.
SPLIT_ADDR=$("$READELF" -sW "$WORK/split" \
    | awk '$4 == "FUNC" && $8 == "_start" { print $2; exit }')
[ -n "$SPLIT_ADDR" ] || { echo "FAIL: _start is not in the fixture's .symtab"; exit 1; }
SPLIT_DEC=$((0x$SPLIT_ADDR))
ok "the cut is at _start's guest address 0x$SPLIT_ADDR ($SPLIT_DEC)"
"$READELF" -sW "$WORK/split" | awk '$4 == "FUNC" { printf "    %s  %s\n", $2, $8 }'
LOWEST=$("$READELF" -sW "$WORK/split" \
    | awk '$4 == "FUNC" { print $2 }' | sort | head -1)
[ "$((0x$LOWEST))" -lt "$SPLIT_DEC" ] \
    || { echo "FAIL: the fixture has no function below the cut"; exit 1; }

# --- 2. the monolithic reference: one module, whole program ----------------
say "split prototype: the monolithic program module (the reference)"
./scripts/build-wasm.sh --program-module --table-base "$TABLE_A" \
    --global-base "$BASE_A" --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/mono.wasm" >/dev/null \
    || { echo "FAIL: the monolithic program module failed"; exit 1; }
PM_IMAGE_BYTES=$MEM "$NODE" tests/program_module.mjs run "$WORK/mono.wasm" \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" >/dev/null \
    || { echo "FAIL: the monolithic module disagrees with the native run"; exit 1; }
ok "one module for the whole program prints the native bytes and exits $NATIVE_EXIT"

# --- 3. the two slices ----------------------------------------------------
say "split prototype: lift the same ELF twice, one slice each"
./scripts/build-wasm.sh --program-module --func-range "$SPLIT_DEC,18446744073709551615" \
    --table-base "$TABLE_A" --global-base "$BASE_A" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partA.wasm" >/dev/null \
    || { echo "FAIL: slice 1 (the _start half) failed"; exit 1; }
ok "partA.wasm = functions [$SPLIT_DEC, max), table window $TABLE_A, data window $BASE_A"
./scripts/build-wasm.sh --program-module --func-range "0,$SPLIT_DEC" \
    --table-base "$TABLE_B" --global-base "$BASE_B" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partB.wasm" >/dev/null \
    || { echo "FAIL: slice 2 failed"; exit 1; }
ok "partB.wasm = functions [0, $SPLIT_DEC), table window $TABLE_B, data window $BASE_B"

# --- 4. the three legs, byte for byte -------------------------------------
say "split prototype: leg 1 -- both slices, second loaded up front"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA.wasm" \
    --second "$WORK/partB.wasm" --eager \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" \
    || { echo "FAIL: the eager two-slice leg disagrees"; exit 1; }
ok "two slices, both loaded before _start: native bytes and exit status"

say "split prototype: leg 2 -- only slice 1 loaded, slice 2 on first use"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA.wasm" \
    --second "$WORK/partB.wasm" \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" \
    || { echo "FAIL: the on-demand two-slice leg disagrees"; exit 1; }
ok "two slices, slice 2 instantiated during the run: native bytes and exit status"

# --- 5. the byte accounting ------------------------------------------------
say "split prototype: bytes"
SIZE_MONO=$(wc -c < "$WORK/mono.wasm")
SIZE_A=$(wc -c < "$WORK/partA.wasm")
SIZE_B=$(wc -c < "$WORK/partB.wasm")
printf '    mono.wasm  %9d bytes (one module, whole program)\n' "$SIZE_MONO"
printf '    partA.wasm %9d bytes (slice 1: _start)\n' "$SIZE_A"
printf '    partB.wasm %9d bytes (slice 2: split_second)\n' "$SIZE_B"
printf '    A + B      %9d bytes (%.2fx the one-module link)\n' \
    "$((SIZE_A + SIZE_B))" \
    "$(awk -v a="$SIZE_A" -v b="$SIZE_B" -v m="$SIZE_MONO" 'BEGIN { printf "%.2f", (a + b) / m }')"
printf '    lifted bodies: A+B is %d bytes %s than the whole-program module\n' \
    "$(awk -v a="$SIZE_A" -v b="$SIZE_B" -v m="$SIZE_MONO" 'BEGIN { d = (a + b) - m; printf "%d", d < 0 ? -d : d }')" \
    "$(awk -v a="$SIZE_A" -v b="$SIZE_B" -v m="$SIZE_MONO" 'BEGIN { print ((a + b) < m) ? "smaller" : "larger" }')"
echo "    (both slices link the same ~31 MB wasm runtime, so the sum is ~2x:"
echo "     what a split actually removes is the other slice's lifted bodies)"

echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: split prototype"
    exit 1
fi
echo "PASS: split prototype"
