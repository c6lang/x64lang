#!/bin/sh
# SPDX-License-Identifier: MIT
# scripts/build-wasm.sh — lift an ELF and link it with the shared M2 runtime.
#
# usage:
#   scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
#                         [--lib-path <dir>]... [extra cc flags...]
#   scripts/build-wasm.sh --native <input.elf> <output> [--lib <path>]...
#                         [--lib-path <dir>]... [extra cc flags...]
#
# The first form lifts the ELF with build/x64lang, then links the emitted IR
# with wasm/x64_runtime.c for wasm32 and records the SHA-256 of the artifact in
# <output.wasm>.sha256. The --native form links the same IR and runtime with
# the host backend; tests use it as the differential reference. --lib and
# --lib-path are M2 program-model flags and are passed straight to x64lang;
# they need an ELF input. An input whose name ends in .ll is assumed to be
# pre-lifted IR and skips the lift step (the self-check feeds the runtime a mock
# module that way).
#
# This script never rebuilds the compiler: run ./build.sh first. Override the
# toolchain with CLANG=/path/to/clang.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
NATIVE=0
INPUT=
OUTPUT=
NPOS=0
# Option buckets are newline-delimited: when they are expanded, IFS contains
# only a newline, so one argument per line keeps its spaces in one word.
LIFT_ARGS=
CC_ARGS=

usage() {
    cat >&2 <<'USAGE'
usage: scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
                             [--lib-path <dir>]... [extra cc flags...]
       scripts/build-wasm.sh --native <input.elf> <output> [--lib <path>]...
                             [--lib-path <dir>]... [extra cc flags...]

  <input.elf>   static ET_EXEC/ET_DYN to lift, or a pre-lifted .ll file
  <output>      wasm32 module (default) or native executable (--native)
  --lib <path>  add a DSO to the program model (repeatable, ELF input only)
  --lib-path <dir>
                add a DT_NEEDED search directory (repeatable, in order)
  CLANG=...     clang to use (default: clang in PATH)
USAGE
}

# Append one lift flag and its argument (or one compiler flag) to a bucket.
add_lift() {
    LIFT_ARGS="$LIFT_ARGS$1
$2
"
}

add_cc() {
    CC_ARGS="$CC_ARGS$1
"
}

# Split a newline-delimited bucket into words by making newline the only IFS
# character; set -f stops a path containing a glob character from being
# expanded. Both settings are restored by the caller.
split_bucket() {
    old_ifs=$IFS
    IFS='
'
    set -f
}

join_bucket() {
    IFS=$old_ifs
    set +f
}

run_lift() {
    split_bucket
    # shellcheck disable=SC2086
    "$ROOT/build/x64lang" "$INPUT" -o "$TMP_LL" $LIFT_ARGS
    join_bucket
}

run_clang() {
    split_bucket
    # shellcheck disable=SC2086
    "$CLANG" "$@" $CC_ARGS "$LL" "$ROOT/wasm/x64_runtime.c" -o "$OUTPUT"
    join_bucket
}

while [ $# -gt 0 ]; do
    case $1 in
    --native)
        NATIVE=1
        shift
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    --lib|--lib-path)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: $1 needs a path" >&2
            exit 2
        fi
        add_lift "$1" "$2"
        shift 2
        ;;
    *)
        if [ "$NPOS" -lt 2 ]; then
            if [ "$NPOS" -eq 0 ]; then
                INPUT=$1
            else
                OUTPUT=$1
            fi
            NPOS=$((NPOS + 1))
        else
            add_cc "$1"
        fi
        shift
        ;;
    esac
done

if [ "$NPOS" -lt 2 ]; then
    usage
    exit 2
fi

if [ ! -f "$INPUT" ]; then
    echo "build-wasm.sh: input not found: $INPUT" >&2
    exit 1
fi
if ! command -v "$CLANG" >/dev/null 2>&1; then
    echo "build-wasm.sh: clang not found: $CLANG (set CLANG=...)" >&2
    exit 1
fi

OUT_DIR=$(dirname "$OUTPUT")
mkdir -p "$OUT_DIR"

TMP_LL=
cleanup() {
    if [ -n "$TMP_LL" ]; then
        rm -f "$TMP_LL"
    fi
}
trap cleanup EXIT HUP INT TERM

case "$INPUT" in
*.ll)
    if [ -n "$LIFT_ARGS" ]; then
        echo "build-wasm.sh: --lib/--lib-path need an ELF input, got pre-lifted $INPUT" >&2
        exit 2
    fi
    LL=$INPUT
    ;;
*)
    if [ ! -x "$ROOT/build/x64lang" ]; then
        echo "build-wasm.sh: $ROOT/build/x64lang is missing; run ./build.sh first" >&2
        exit 1
    fi
    # The temporary IR lives next to the output so the path the lifter prints
    # cannot escape the output directory, and never outlives this script.
    TMP_LL="$OUTPUT.tmp.ll"
    run_lift
    LL=$TMP_LL
    ;;
esac

rm -f "$OUTPUT"

if [ "$NATIVE" -eq 1 ]; then
    # Same IR + same runtime, host codegen: the differential reference.
    run_clang -O2 -Wno-override-module -fno-builtin -nostdlib -static \
        -Wl,-e,_start
    echo "build-wasm.sh: built native executable $OUTPUT"
    exit 0
fi

# Deterministic wasm32 link. No timestamp or absolute output path enters the
# artifact, so building the same input twice yields the same bytes. The M3
# probes are exported next to _start so the host can read the runtime ABI and
# the frozen trap record (docs/m3-design.md §1.3, §6.2); M1/M2 inputs simply
# do not reference them.
run_clang --target=wasm32 -O2 -Wno-override-module -nostdlib \
    -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
    -Wl,--export=x64_runtime_abi -Wl,--export=x64_last_trap \
    -Wl,--export=x64_last_trap_module -Wl,--export=x64_last_trap_offset \
    -Wl,--export-if-defined=x64_program_abi \
    -Wl,--export-if-defined=x64_mod_names \
    -Wl,--allow-undefined

if ! command -v sha256sum >/dev/null 2>&1; then
    echo "build-wasm.sh: sha256sum not found" >&2
    exit 1
fi
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
cat "$OUTPUT.sha256"
