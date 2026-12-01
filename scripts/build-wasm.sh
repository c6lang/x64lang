#!/bin/sh
# SPDX-License-Identifier: MIT
# scripts/build-wasm.sh — lift an ELF and link it with the shared M1 runtime.
#
# usage:
#   scripts/build-wasm.sh <input.elf> <output.wasm> [extra cc flags...]
#   scripts/build-wasm.sh --native <input.elf> <output> [extra cc flags...]
#
# The first form lifts the ELF with build/x64lang, then links the emitted IR
# with wasm/x64_runtime.c for wasm32 and records the SHA-256 of the artifact in
# <output.wasm>.sha256. The --native form links the same IR and runtime with
# the host backend; tests use it as the differential reference. An input whose
# name ends in .ll is assumed to be pre-lifted IR and skips the lift step (the
# self-check feeds the runtime a mock module that way).
#
# This script never rebuilds the compiler: run ./build.sh first. Override the
# toolchain with CLANG=/path/to/clang.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
NATIVE=0

usage() {
    cat >&2 <<'USAGE'
usage: scripts/build-wasm.sh <input.elf> <output.wasm> [extra cc flags...]
       scripts/build-wasm.sh --native <input.elf> <output> [extra cc flags...]

  <input.elf>   static ET_EXEC to lift, or a pre-lifted .ll file
  <output>      wasm32 module (default) or native executable (--native)
  CLANG=...     clang to use (default: clang in PATH)
USAGE
}

if [ $# -gt 0 ]; then
    case "$1" in
    --native)
        NATIVE=1
        shift
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    esac
fi

if [ $# -lt 2 ]; then
    usage
    exit 2
fi

INPUT=$1
OUTPUT=$2
shift 2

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
    "$ROOT/build/x64lang" "$INPUT" -o "$TMP_LL"
    LL=$TMP_LL
    ;;
esac

rm -f "$OUTPUT"

if [ "$NATIVE" -eq 1 ]; then
    # Same IR + same runtime, host codegen: the differential reference.
    "$CLANG" -O2 -Wno-override-module -fno-builtin -nostdlib -static \
        -Wl,-e,_start "$@" "$LL" "$ROOT/wasm/x64_runtime.c" -o "$OUTPUT"
    echo "build-wasm.sh: built native executable $OUTPUT"
    exit 0
fi

# Deterministic wasm32 link. No timestamp or absolute output path enters the
# artifact, so building the same input twice yields the same bytes.
"$CLANG" --target=wasm32 -O2 -Wno-override-module -nostdlib \
    -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory -Wl,--allow-undefined \
    "$@" "$LL" "$ROOT/wasm/x64_runtime.c" -o "$OUTPUT"

if ! command -v sha256sum >/dev/null 2>&1; then
    echo "build-wasm.sh: sha256sum not found" >&2
    exit 1
fi
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
cat "$OUTPUT.sha256"
