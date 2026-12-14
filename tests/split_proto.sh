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
#                                    each import to the slice whose --func-range
#                                    covers the address, and instantiate that
#                                    slice on the first such call. --slice
#                                    <path>,<lo>,<hi> names more than one further
#                                    slice; --expect-loaded / --expect-order pin
#                                    how many modules the run really brought up
#                                    and in which order.
#
# The runtime AND the skeleton are linked ONCE, into a core module: the slices are
# built with --no-runtime --no-skeleton --no-loader-meta, so each runtime *and*
# each skeleton symbol they name is an `env` import the host binds to the core's
# export. The core is the same skeleton IR with no lifted body, so it is the
# module that already had the runtime in it; --skeleton-import (the lifter half of
# --no-skeleton) decides which skeleton functions may move by what they touch --
# the window-table helpers and @__x64_call can, the image/reloc/constructor
# helpers that GEP module-local globals cannot.
#
# The core's export list is not hand-written: it is the union of the slices' env
# imports, measured off the linked slices (--core-export-list). Every export the
# core does not need roots runtime code nothing can reach, which is what made the
# core bigger than the monolithic link it replaces.
#
# --export-file publishes one slice's lifted bodies by name (they are otherwise
# anonymous: address-taken in the shared Table, but nothing exports them) and
# --no-loader-export drops @_start from the slices that never run it, which is
# what lets wasm-ld collect the second and third copies of the program's image.
#
# Every artifact is also linked with --strip-zero-data: wasm-ld emits .bss as an
# all-zero data segment, which is what made each slice ~31 MB (99.99% of those
# bytes were zeros -- see scripts/wasm-strip-zero-data.mjs). Applying it to the
# monolithic reference as well is what keeps the byte comparison honest.
#
# The three legs, all compared byte for byte with the same program's native run:
#   1. one module (--program-module, whole program): the differential reference
#   2. two slices, second loaded up front   (--eager)
#   3. two slices, second loaded on demand  (the point of the prototype)
#
# Section 8 adds the opt-in --slice-table-dispatch prototype: the same slices
# built with cross-slice direct calls as call_indirect through the shared table
# at stable global slots, with a loader stub in every not-yet-loaded slot,
# instead of a declared wasm import + host JS forwarder (docs/wasm.md §2.7).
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
# The core module (the one shared runtime) sits between the two slices: its data
# window has to be disjoint from both.
BASE_C=${BASE_C:-67108864}
BASE_B=${BASE_B:-134217728}
# Function windows in the shared table.
TABLE_A=${TABLE_A:-1}
# The core carries no lifted body, so its table window is empty; it only needs a
# slot range of its own in case a future core does.
TABLE_C=${TABLE_C:-8192}
TABLE_B=${TABLE_B:-4096}

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
FAILED=0
# Pinned by measurement: see the report in tests/split_proto.sh's history. The
# split may cost the core module's bookkeeping, but it must not cost a second
# copy of the runtime.
# Pinned by measurement, and the ceiling IS this step's target. 1.28x is what the
# split costs once the skeleton joins the runtime in the core (core 16,178 +
# partA 3,421 + partB 2,029 = 21,628, against a 16,919 byte monolithic link),
# down from 1.78x when every slice still defined its own skeleton. What the split
# still pays for is the per-slice module metadata and the loader slice's one copy
# of the image bytes: both name module-local globals, so neither can move to the
# core. A regression above 1.30x fails here.
RATIO_LIMIT=${RATIO_LIMIT:-1.30}
# Four slices pay the per-slice floor four times over (measured 1.53x), so the
# four-way leg is gated on its own number: what that leg proves is that four
# slices of one program run byte-identically and load on demand.
RATIO4_LIMIT=${RATIO4_LIMIT:-1.55}

# The lifted-function names x64.machine.func_ir_name spells for one module:
# `x64_<16 hex guest address>_<symbol>`. A slice exports exactly the ones whose
# body it carries, which is how the host enters a slice that shares the core's
# dispatcher instead of carrying its own (@__x64_call is --no-skeleton now).
# awk's strtonum() is a gawk extension; this portable hex-to-decimal works on
# mawk and BWK awk too. Guest addresses are far below 2^53, so a double is exact.
HEX2DEC='function h2d(s,  i, c, n) { n = 0; s = toupper(s);
    for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); n = n * 16 + index("0123456789ABCDEF", c) - 1 }
    return n }'
slice_names() {
    "$READELF" -sW "$1" | awk -v lo="$2" -v hi="$3" "$HEX2DEC"'
        $4 == "FUNC" { a = h2d($2); if (a >= lo && a < hi) printf "x64_%s_%s\n", $2, $8 }' \
        > "$4"
    [ -s "$4" ] || { echo "FAIL: no lifted function names for [$2, $3)"; exit 1; }
}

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
./scripts/build-wasm.sh --program-module --strip-zero-data --table-base "$TABLE_A" \
    --global-base "$BASE_A" --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/mono.wasm" >/dev/null \
    || { echo "FAIL: the monolithic program module failed"; exit 1; }
PM_IMAGE_BYTES=$MEM "$NODE" tests/program_module.mjs run "$WORK/mono.wasm" \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" >/dev/null \
    || { echo "FAIL: the monolithic module disagrees with the native run"; exit 1; }
ok "one module for the whole program prints the native bytes and exits $NATIVE_EXIT"

# --- 3. the two slices ----------------------------------------------------
say "split prototype: lift the same ELF twice, one slice each"
# --no-skeleton: the address translation and the dispatcher are declared here and
# defined once in the core (--runtime-core), like the runtime is with
# --no-runtime. --no-loader-export on the slice that never runs @_start drops the
# second copy of the program's image bytes, which only the loader needs.
slice_names "$WORK/split" "$SPLIT_DEC" 18446744073709551615 "$WORK/partA.exports"
slice_names "$WORK/split" 0 "$SPLIT_DEC" "$WORK/partB.exports"
./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton --no-loader-meta --strip-zero-data \
    --export-file "$WORK/partA.exports" \
    --func-range "$SPLIT_DEC,18446744073709551615" \
    --table-base "$TABLE_A" --global-base "$BASE_A" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partA.wasm" >/dev/null \
    || { echo "FAIL: slice 1 (the _start half) failed"; exit 1; }
ok "partA.wasm = functions [$SPLIT_DEC, max), table window $TABLE_A, data window $BASE_A"
./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton \
    --no-loader-export --no-loader-meta --strip-zero-data \
    --export-file "$WORK/partB.exports" \
    --func-range "0,$SPLIT_DEC" \
    --table-base "$TABLE_B" --global-base "$BASE_B" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partB.wasm" >/dev/null \
    || { echo "FAIL: slice 2 failed"; exit 1; }
ok "partB.wasm = functions [0, $SPLIT_DEC), table window $TABLE_B, data window $BASE_B"

# --- 4. the core module: the wasm runtime AND the skeleton, linked once ------
say "split prototype: the core module (one shared runtime for every slice)"
# The core exports exactly what its slices import -- measured off the slices
# themselves, not from a hand-written superset. An export nothing names only
# roots runtime code that nothing can reach, which is what made the core bigger
# than the monolithic link it replaces.
"$NODE" -e '
    const fs = require("fs");
    const names = new Set();
    const out = process.argv[1];
    for (const p of process.argv.slice(2)) {
        for (const i of WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(p)))) {
            if (i.module === "env") names.add(i.name);
        }
    }
    fs.writeFileSync(out, [...names].sort().join("\n") + "\n");' \
    "$WORK/core-exports.txt" "$WORK/partA.wasm" "$WORK/partB.wasm" \
    || { echo "FAIL: cannot list the slices' imports"; exit 1; }
[ -s "$WORK/core-exports.txt" ] || { echo "FAIL: no core export list"; exit 1; }
ok "the core exports the $(wc -l < "$WORK/core-exports.txt") symbol(s) the slices import: $(tr '\n' ' ' < "$WORK/core-exports.txt")"
./scripts/build-wasm.sh --program-module --runtime-core \
    --core-export-list "$WORK/core-exports.txt" --strip-zero-data \
    --table-base "$TABLE_C" --global-base "$BASE_C" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/core.wasm" >/dev/null \
    || { echo "FAIL: the runtime core failed"; exit 1; }
ok "core.wasm = wasm/x64_runtime.c + x64_rtld.c over a body-less skeleton IR"

# --- 4. the three legs, byte for byte -------------------------------------
say "split prototype: leg 1 -- both slices, second loaded up front"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA.wasm" \
    --second "$WORK/partB.wasm" --core "$WORK/core.wasm" --eager \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" \
    || { echo "FAIL: the eager two-slice leg disagrees"; exit 1; }
ok "two slices, both loaded before _start: native bytes and exit status"

say "split prototype: leg 2 -- only slice 1 loaded, slice 2 on first use"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA.wasm" \
    --second "$WORK/partB.wasm" --core "$WORK/core.wasm" \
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
SIZE_C=$(wc -c < "$WORK/core.wasm")
printf '    core.wasm  %9d bytes (the one shared wasm runtime)\n' "$SIZE_C"
TOTAL=$((SIZE_C + SIZE_A + SIZE_B))
printf '    core+A+B   %9d bytes (%.2fx the one-module link)\n' "$TOTAL" \
    "$(awk -v t="$TOTAL" -v m="$SIZE_MONO" 'BEGIN { printf "%.2f", t / m }')"
printf '    A+B alone  %9d bytes (%.2fx mono: the runtime is no longer per slice)\n' \
    "$((SIZE_A + SIZE_B))" \
    "$(awk -v a="$SIZE_A" -v b="$SIZE_B" -v m="$SIZE_MONO" 'BEGIN { printf "%.2f", (a + b) / m }')"

# --- 6. the ratio is a gate -----------------------------------------------
say "split prototype: the split has to pay for itself"
# Every artifact above is linked with --strip-zero-data, so the comparison is
# module bytes to module bytes: the monolithic link and the split links differ
# only in how many times the runtime and the lifted bodies appear.
RATIO=$(awk -v t="$TOTAL" -v m="$SIZE_MONO" 'BEGIN { printf "%.4f", t / m }')
if awk -v r="$RATIO" -v limit="$RATIO_LIMIT" 'BEGIN { exit !(r <= limit) }'; then
    ok "core+A+B is ${RATIO}x mono (<= ${RATIO_LIMIT}x): the runtime is linked once"
else
    bad "core+A+B is ${RATIO}x mono, over the ${RATIO_LIMIT}x limit"
fi
# The runtime has to be linked exactly once: the core is the only module that
# may carry it, so a slice that still defines it is a regression the ratio alone
# could hide.
for part in partA partB; do
    if "$NODE" -e '
        const m = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
        const names = new Set(WebAssembly.Module.imports(m).map((i) => i.name));
        process.exit(names.has("__x64_syscall") ? 0 : 1);' "$WORK/$part.wasm"; then
        ok "$part.wasm imports __x64_syscall from the core instead of defining it"
    else
        bad "$part.wasm still carries its own copy of the runtime"
    fi
done

# --- 7. four slices, and the load counts they cost -------------------------
say "split prototype: four slices of one program"
# tests/fixtures/pm/split4.c has four lifted functions and two *indirect* calls,
# so the shared @__x64_call in the core is on the path: its table row names a
# body the core does not carry, and the host resolves that to the right slice.
"$GCC" -O1 -nostdlib -static -no-pie -fcf-protection=none \
    tests/fixtures/pm/split4.c -o "$WORK/split4" >/dev/null \
    || { echo "FAIL: cannot build the four-slice fixture"; exit 1; }
"$WORK/split4" > "$WORK/native4.out" || { echo "FAIL: split4 exits nonzero natively"; exit 1; }
cmp -s "$WORK/native4.out" tests/expected/pm_split4.out \
    || { echo "FAIL: the split4 native run disagrees with tests/expected/pm_split4.out"; exit 1; }
ok "split4 runs natively: $(wc -c < "$WORK/native4.out") bytes, pinned expectation matches"
S4=$("$READELF" -sW "$WORK/split4" \
    | awk '$4 == "FUNC" && $8 == "_start" { print $2; exit }')
[ -n "$S4" ] || { echo "FAIL: _start is not in split4's .symtab"; exit 1; }
S4_DEC=$((0x$S4))
# The three highest function addresses below the entry point are the cut points;
# four ranges, one lifted function each.
BELOW="$("$READELF" -sW "$WORK/split4" | awk -v s="$S4_DEC" "$HEX2DEC"'
    $4 == "FUNC" { a = h2d($2); if (a < s) print a }' | sort -n | tail -3)"
set -- $BELOW
C1=${1:-}; C2=${2:-}; C3=${3:-}
[ -n "$C3" ] || { echo "FAIL: split4 has fewer than four lifted functions"; exit 1; }
ok "the four ranges are [$S4_DEC,max), [$C3,$S4_DEC), [$C2,$C3), [0,$C2)"
./scripts/build-wasm.sh --program-module --strip-zero-data --table-base "$TABLE_A" \
    --global-base "$BASE_A" --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split4" "$WORK/mono4.wasm" >/dev/null \
    || { echo "FAIL: the split4 monolithic reference failed"; exit 1; }
PM_IMAGE_BYTES=$MEM "$NODE" tests/program_module.mjs run "$WORK/mono4.wasm" \
    --expect-out "$WORK/native4.out" --expect-exit 0 >/dev/null \
    || { echo "FAIL: split4's one-module link disagrees with the native run"; exit 1; }
ok "split4: one module prints the native bytes"
i=1
for base in "$BASE_A" "$BASE_B" 167772160 201326592; do
    case "$i" in
        1) lo="$S4_DEC"; hi=18446744073709551615; tb="$TABLE_A"; loader=1 ;;
        2) lo="$C3"; hi="$S4_DEC";            tb=2048;  loader=0 ;;
        3) lo="$C2"; hi="$C3";                tb=6144;  loader=0 ;;
        4) lo=0;     hi="$C2";                tb=12288; loader=0 ;;
    esac
    rng="$lo,$hi"
    extra=""
    [ "$loader" -eq 1 ] || extra="--no-loader-export"
    slice_names "$WORK/split4" "$lo" "$hi" "$WORK/part4_$i.exports"
    ./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton --no-loader-meta $extra \
        --strip-zero-data --export-file "$WORK/part4_$i.exports" \
        --func-range "$rng" --table-base "$tb" --global-base "$base" \
        --initial-memory "$MEM" --max-memory "$MEM" \
        "$WORK/split4" "$WORK/part4_$i.wasm" >/dev/null \
        || { echo "FAIL: split4 slice $i (range $rng) failed"; exit 1; }
    i=$((i + 1))
done
"$NODE" -e '
    const fs = require("fs");
    const names = new Set();
    const out = process.argv[1];
    for (const p of process.argv.slice(2)) {
        for (const i of WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(p)))) {
            if (i.module === "env") names.add(i.name);
        }
    }
    fs.writeFileSync(out, [...names].sort().join("\n") + "\n");' \
    "$WORK/core4-exports.txt" "$WORK/part4_1.wasm" "$WORK/part4_2.wasm" \
    "$WORK/part4_3.wasm" "$WORK/part4_4.wasm" \
    || { echo "FAIL: cannot list the split4 slices' imports"; exit 1; }
./scripts/build-wasm.sh --program-module --runtime-core \
    --core-export-list "$WORK/core4-exports.txt" --strip-zero-data \
    --table-base "$TABLE_C" --global-base "$BASE_C" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split4" "$WORK/core4.wasm" >/dev/null \
    || { echo "FAIL: split4's core failed"; exit 1; }
ok "split4: core + four slices linked"
say "split prototype: split4 leg 1 -- all four slices loaded up front"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/part4_1.wasm" \
    --core "$WORK/core4.wasm" --eager --expect-loaded 4 \
    --slice "$WORK/part4_2.wasm,$C3,$S4_DEC" \
    --slice "$WORK/part4_3.wasm,$C2,$C3" \
    --slice "$WORK/part4_4.wasm,0,$C2" \
    --expect-out "$WORK/native4.out" --expect-exit 0 \
    || { echo "FAIL: the four-slice eager leg disagrees"; exit 1; }
ok "split4: four slices, all loaded before _start: native bytes and exit 0"
say "split prototype: split4 leg 2 -- only the entry slice loaded"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/part4_1.wasm" \
    --core "$WORK/core4.wasm" --expect-loaded 4 \
    --expect-order part4_1.wasm,part4_2.wasm,part4_4.wasm,part4_3.wasm \
    --slice "$WORK/part4_2.wasm,$C3,$S4_DEC" \
    --slice "$WORK/part4_3.wasm,$C2,$C3" \
    --slice "$WORK/part4_4.wasm,0,$C2" \
    --expect-out "$WORK/native4.out" --expect-exit 0 \
    || { echo "FAIL: the four-slice on-demand leg disagrees"; exit 1; }
ok "split4: slices 2-4 instantiated during the run: native bytes and exit 0"
SIZE_M4=$(wc -c < "$WORK/mono4.wasm")
SIZE_41=$(wc -c < "$WORK/part4_1.wasm")
SIZE_42=$(wc -c < "$WORK/part4_2.wasm")
SIZE_43=$(wc -c < "$WORK/part4_3.wasm")
SIZE_44=$(wc -c < "$WORK/part4_4.wasm")
SIZE_C4=$(wc -c < "$WORK/core4.wasm")
TOTAL4=$((SIZE_C4 + SIZE_41 + SIZE_42 + SIZE_43 + SIZE_44))
printf '    mono4.wasm  %9d bytes (one module, whole program)\n' "$SIZE_M4"
printf '    core4       %9d bytes (runtime + skeleton, shared)\n' "$SIZE_C4"
printf '    slices 1-4  %9d + %9d + %9d + %9d bytes\n' \
    "$SIZE_41" "$SIZE_42" "$SIZE_43" "$SIZE_44"
printf '    core4+4     %9d bytes (%.2fx the one-module link)\n' "$TOTAL4" \
    "$(awk -v t="$TOTAL4" -v m="$SIZE_M4" 'BEGIN { printf "%.2f", t / m }')"
RATIO4=$(awk -v t="$TOTAL4" -v m="$SIZE_M4" 'BEGIN { printf "%.4f", t / m }')
if awk -v r="$RATIO4" -v limit="$RATIO4_LIMIT" 'BEGIN { exit !(r <= limit) }'; then
    ok "four slices: core+4 is ${RATIO4}x mono (<= ${RATIO4_LIMIT}x)"
else
    bad "four slices: core+4 is ${RATIO4}x mono, over the ${RATIO4_LIMIT}x limit"
fi
for n in 1 2 3 4; do
    if "$NODE" -e '
        const m = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
        const names = new Set(WebAssembly.Module.imports(m).map((i) => i.name));
        process.exit(names.has("x64_addr") ? 0 : 1);' "$WORK/part4_$n.wasm"; then
        ok "split4 slice $n imports the skeleton from the core"
    else
        bad "split4 slice $n still defines its own @x64_addr"
    fi
done

# --- 8. --slice-table-dispatch (opt-in): cross-slice calls via the shared table
# The original 52 legs above stay with the import-forwarding prototype. These
# new legs prove the opt-in table dispatch: no slice imports the other slice's
# body; a cross-slice direct call is call_indirect over the shared table at a
# stable slot; an unloaded slot hits the loader stub, which brings the owning
# slice up once and fills the table, then later calls are direct call_indirect.
say "split prototype: --slice-table-dispatch (opt-in table dispatch, no body imports)"
./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton --no-loader-meta --strip-zero-data \
    --slice-table-dispatch --export-file "$WORK/partA.exports" \
    --func-range "$SPLIT_DEC,18446744073709551615" \
    --table-base "$TABLE_A" --global-base "$BASE_A" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partA_td.wasm" >/dev/null \
    || { echo "FAIL: table-dispatch slice 1 failed"; exit 1; }
./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton \
    --no-loader-export --no-loader-meta --strip-zero-data \
    --slice-table-dispatch --export-file "$WORK/partB.exports" \
    --func-range "0,$SPLIT_DEC" \
    --table-base "$TABLE_B" --global-base "$BASE_B" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/partB_td.wasm" >/dev/null \
    || { echo "FAIL: table-dispatch slice 2 failed"; exit 1; }
ok "table-dispatch slices built with --slice-table-dispatch"
"$NODE" -e '
    const fs = require("fs");
    const mod = new WebAssembly.Module(fs.readFileSync(process.argv[1]));
    const imports = WebAssembly.Module.imports(mod).map((i) => i.name);
    const exports = WebAssembly.Module.exports(mod).map((e) => e.name);
    const bodyImports = imports.filter((n) => /^x64_(?:m\d+_)?[0-9a-f]{16}_/.test(n));
    const ok = bodyImports.length === 0 && imports.includes("__x64_slice_missing")
        && exports.includes("x64_slice_slot_addr")
        && exports.includes("x64_slice_stub");
    if (!ok) {
        console.error("imports", imports.join(" "));
        console.error("exports", exports.join(" "));
        process.exit(1);
    }' "$WORK/partA_td.wasm" \
    || { echo "FAIL: table-dispatch slice still imports a body or lacks metadata"; exit 1; }
ok "table-dispatch slice imports no other slice body; publishes slot map + loader stub"
"$NODE" -e '
    const fs = require("fs");
    const names = new Set();
    for (const p of process.argv.slice(2)) {
        for (const i of WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(p)))) {
            if (i.module === "env") names.add(i.name);
        }
    }
    fs.writeFileSync(process.argv[1], [...names].sort().join("\n") + "\n");' \
    "$WORK/core-td-exports.txt" "$WORK/partA_td.wasm" "$WORK/partB_td.wasm" \
    || { echo "FAIL: cannot list the table-dispatch slices' imports"; exit 1; }
./scripts/build-wasm.sh --program-module --runtime-core --slice-table-dispatch \
    --core-export-list "$WORK/core-td-exports.txt" --strip-zero-data \
    --table-base "$TABLE_C" --global-base "$BASE_C" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split" "$WORK/core_td.wasm" >/dev/null \
    || { echo "FAIL: table-dispatch core failed"; exit 1; }
ok "table-dispatch core linked with the same slot map"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA_td.wasm" \
    --second "$WORK/partB_td.wasm" --core "$WORK/core_td.wasm" --eager \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" \
    > "$WORK/td2-eager.log" \
    || { echo "FAIL: table-dispatch eager leg disagrees"; exit 1; }
cat "$WORK/td2-eager.log"
grep -q 'forwarded calls into another slice: 0' "$WORK/td2-eager.log" \
    && ok "table-dispatch eager leg forwarded 0 calls through imports" \
    || bad "table-dispatch eager leg still used an import forwarder"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/partA_td.wasm" \
    --second "$WORK/partB_td.wasm" --core "$WORK/core_td.wasm" \
    --expect-out "$WORK/native.out" --expect-exit "$NATIVE_EXIT" \
    > "$WORK/td2-lazy.log" \
    || { echo "FAIL: table-dispatch on-demand leg disagrees"; exit 1; }
cat "$WORK/td2-lazy.log"
grep -q 'stub calls: 1' "$WORK/td2-lazy.log" \
    && ok "table-dispatch on-demand leg hit the loader stub exactly once" \
    || bad "table-dispatch on-demand leg did not hit the loader stub exactly once"
grep -q 'forwarded calls into another slice: 0' "$WORK/td2-lazy.log" \
    && ok "table-dispatch on-demand leg forwarded 0 calls through imports" \
    || bad "table-dispatch on-demand leg still used an import forwarder"

# The four-slice fixture also exercises cross-slice indirect calls through the
# shared @__x64_call (two volatile function pointers), now on table slots.
say "split prototype: --slice-table-dispatch on split4 (direct + indirect)"
i=1
for base in "$BASE_A" "$BASE_B" 167772160 201326592; do
    case "$i" in
        1) lo="$S4_DEC"; hi=18446744073709551615; tb="$TABLE_A"; loader=1 ;;
        2) lo="$C3"; hi="$S4_DEC";            tb=2048;  loader=0 ;;
        3) lo="$C2"; hi="$C3";                tb=6144;  loader=0 ;;
        4) lo=0;     hi="$C2";                tb=12288; loader=0 ;;
    esac
    rng="$lo,$hi"
    extra=""
    [ "$loader" -eq 1 ] || extra="--no-loader-export"
    ./scripts/build-wasm.sh --program-module --no-runtime --no-skeleton --no-loader-meta $extra \
        --strip-zero-data --slice-table-dispatch --export-file "$WORK/part4_$i.exports" \
        --func-range "$rng" --table-base "$tb" --global-base "$base" \
        --initial-memory "$MEM" --max-memory "$MEM" \
        "$WORK/split4" "$WORK/part4_td_$i.wasm" >/dev/null \
        || { echo "FAIL: table-dispatch split4 slice $i failed"; exit 1; }
    i=$((i + 1))
done
"$NODE" -e '
    const fs = require("fs");
    const names = new Set();
    for (const p of process.argv.slice(2)) {
        for (const i of WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(p)))) {
            if (i.module === "env") names.add(i.name);
        }
    }
    fs.writeFileSync(process.argv[1], [...names].sort().join("\n") + "\n");' \
    "$WORK/core4-td-exports.txt" "$WORK/part4_td_1.wasm" "$WORK/part4_td_2.wasm" \
    "$WORK/part4_td_3.wasm" "$WORK/part4_td_4.wasm" \
    || { echo "FAIL: cannot list the split4 table-dispatch slices' imports"; exit 1; }
./scripts/build-wasm.sh --program-module --runtime-core --slice-table-dispatch \
    --core-export-list "$WORK/core4-td-exports.txt" --strip-zero-data \
    --table-base "$TABLE_C" --global-base "$BASE_C" \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$WORK/split4" "$WORK/core4_td.wasm" >/dev/null \
    || { echo "FAIL: table-dispatch split4 core failed"; exit 1; }
ok "table-dispatch split4: core + four slices linked"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/part4_td_1.wasm" \
    --core "$WORK/core4_td.wasm" --eager --expect-loaded 4 \
    --slice "$WORK/part4_td_2.wasm,$C3,$S4_DEC" \
    --slice "$WORK/part4_td_3.wasm,$C2,$C3" \
    --slice "$WORK/part4_td_4.wasm,0,$C2" \
    --expect-out "$WORK/native4.out" --expect-exit 0 \
    > "$WORK/td4-eager.log" \
    || { echo "FAIL: table-dispatch split4 eager leg disagrees"; exit 1; }
cat "$WORK/td4-eager.log"
grep -q 'forwarded calls into another slice: 0' "$WORK/td4-eager.log" \
    && ok "table-dispatch split4 eager leg forwarded 0 calls through imports" \
    || bad "table-dispatch split4 eager leg still used an import forwarder"
PM_IMAGE_BYTES=$MEM "$NODE" tests/split_proto.mjs run "$WORK/part4_td_1.wasm" \
    --core "$WORK/core4_td.wasm" --expect-loaded 4 \
    --slice "$WORK/part4_td_2.wasm,$C3,$S4_DEC" \
    --slice "$WORK/part4_td_3.wasm,$C2,$C3" \
    --slice "$WORK/part4_td_4.wasm,0,$C2" \
    --expect-out "$WORK/native4.out" --expect-exit 0 \
    > "$WORK/td4-lazy.log" \
    || { echo "FAIL: table-dispatch split4 on-demand leg disagrees"; exit 1; }
cat "$WORK/td4-lazy.log"
grep -q 'forwarded calls into another slice: 0' "$WORK/td4-lazy.log" \
    && ok "table-dispatch split4 on-demand leg forwarded 0 calls through imports" \
    || bad "table-dispatch split4 on-demand leg still used an import forwarder"
# The slot metadata is 24 bytes in this fixture (base + count + one u64 per
# function); record the slice sizes so the overhead is visible in the log.
printf '    partA_td.wasm %9d bytes (partA %d), partB_td.wasm %9d bytes (partB %d)\n' \
    "$(wc -c < "$WORK/partA_td.wasm")" "$(wc -c < "$WORK/partA.wasm")" \
    "$(wc -c < "$WORK/partB_td.wasm")" "$(wc -c < "$WORK/partB.wasm")"

echo
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: split prototype"
    exit 1
fi
echo "PASS: split prototype"
