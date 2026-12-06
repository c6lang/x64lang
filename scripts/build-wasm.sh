#!/bin/sh
# SPDX-License-Identifier: MIT
# scripts/build-wasm.sh — lift an ELF and link it with the shared M2 runtime.
#
# usage:
#   scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
#                         [--lib-path <dir>]... [extra cc flags...]
#   scripts/build-wasm.sh --native <input.elf> <output> [--target <triple>]
#                         [--lib <path>]... [--lib-path <dir>]...
#                         [extra cc flags...]
#   scripts/build-wasm.sh --linux-abi <input.elf> <output.wasm> [extra cc flags...]
#   scripts/build-wasm.sh --soft-mmu <input.elf> <output> [extra cc flags...]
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
# --target names the machine the native reference is linked for. It is only
# meaningful with --native and adds `--target=<triple> -fuse-ld=lld` to the
# clang link, which is how tests/m4_cross.sh builds and runs the aarch64 and
# riscv64 references. It is refused without --native, and never silently
# ignored or repeated. Without it the native link is exactly the host x86-64
# command it has always been.
#
# --soft-mmu is the X2d opt-in software-MMU build: it lifts with
# `x64lang --soft-mmu` and links wasm/x64_mmu.c with -DX64_SOFT_MMU=1, so
# guest loads/stores resolve through a per-process page table. The default
# build never sees either the flag or the extra source file.
#
# --linux-abi is the opt-in wasm32 variant of docs/x64lang-c6os-contract.md:
# it only appends -DX64_LINUX_ABI=1 to the wasm32 compile bucket, which turns
# the ten env.__x64_host_* imports into the single canonical `linux.syscall`
# import. The default build never sees the macro and keeps its ten imports
# byte-for-byte; the native reference is refused because it already uses the
# host OS.
#
# This script never rebuilds the compiler: run ./build.sh first. Override the
# toolchain with CLANG=/path/to/clang.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
# wasm32 link optimisation level. -Oz is the default because it keeps the same
# IR and runtime while shrinking the artifact by roughly two thirds (the
# uya-agent reference went from 108,906,218 to 35,496,086 bytes). The native
# path below always stays at -O2 as the differential reference;
# X64_WASM_OPT=-O2 restores the old wasm link.
X64_WASM_OPT=${X64_WASM_OPT:--Oz}
NATIVE=0
LINUX_ABI=0
SOFT_MMU=0
TARGET=
TARGET_SET=
INPUT=
OUTPUT=
NPOS=0
# Option buckets are newline-delimited: when they are expanded, IFS contains
# only a newline, so one argument per line keeps its spaces in one word.
LIFT_ARGS=
CC_ARGS=
EXTRA_C=

usage() {
    cat >&2 <<'USAGE'
usage: scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
                             [--lib-path <dir>]... [extra cc flags...]
       scripts/build-wasm.sh --native <input.elf> <output> [--target <triple>]
                             [--lib <path>]... [--lib-path <dir>]...
                             [extra cc flags...]
       scripts/build-wasm.sh --linux-abi <input.elf> <output.wasm>
                             [extra cc flags...]
       scripts/build-wasm.sh --soft-mmu <input.elf> <output> [extra cc flags...]

  <input.elf>   static ET_EXEC/ET_DYN to lift, or a pre-lifted .ll file
  <output>      wasm32 module (default) or native executable (--native)
  --linux-abi   wasm32-only variant with one import: linux.syscall
                (replaces the ten env.__x64_host_* services; needs no host)
  --soft-mmu    opt-in software-MMU build (page tables, mprotect, COW)
  --target <triple>
                cross-link the native reference (needs --native), e.g.
                aarch64-linux-gnu or riscv64-linux-gnu
  --lib <path>  add a DSO to the program model (repeatable, ELF input only)
  --lib-path <dir>
                add a DT_NEEDED search directory (repeatable, in order)
  CLANG=...     clang to use (default: clang in PATH)
  X64_WASM_OPT=...
                wasm32 optimisation level (default: -Oz; -O2 restores the
                old link). The native reference always uses -O2.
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
    "$CLANG" "$@" $CC_ARGS "$LL" "$ROOT/wasm/x64_runtime.c" $EXTRA_C -o "$OUTPUT"
    join_bucket
}

while [ $# -gt 0 ]; do
    case $1 in
    --native)
        NATIVE=1
        shift
        ;;
    --linux-abi)
        LINUX_ABI=1
        shift
        ;;
    --soft-mmu)
        SOFT_MMU=1
        shift
        ;;
    --target)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: --target needs a triple" >&2
            exit 2
        fi
        case $2 in
        -*|'')
            echo "build-wasm.sh: --target needs a triple, got '$2'" >&2
            exit 2
            ;;
        esac
        if [ -n "$TARGET_SET" ]; then
            echo "build-wasm.sh: --target given more than once" >&2
            exit 2
        fi
        TARGET=$2
        TARGET_SET=1
        shift 2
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

# A target triple only makes sense for the native link; the wasm32 link has its
# own fixed target. Refuse instead of building something the caller did not ask
# for.
if [ -n "$TARGET_SET" ] && [ "$NATIVE" -ne 1 ]; then
    echo "build-wasm.sh: --target is only meaningful with --native" >&2
    exit 2
fi

# The canonical Linux-ABI variant is a wasm32 contract: it replaces the env
# host services with the `linux.syscall` import. A native link already talks to
# the host OS directly, so the combination would silently be a different
# program; refuse it instead.
if [ "$LINUX_ABI" -eq 1 ] && [ "$NATIVE" -eq 1 ]; then
    echo "build-wasm.sh: --linux-abi cannot be combined with --native" >&2
    exit 2
fi
if [ "$LINUX_ABI" -eq 1 ]; then
    add_cc -DX64_LINUX_ABI=1
fi
if [ "$SOFT_MMU" -eq 1 ]; then
    add_cc -DX64_SOFT_MMU=1
    EXTRA_C="$ROOT/wasm/x64_mmu.c
"
    LIFT_ARGS="$LIFT_ARGS--soft-mmu
"
fi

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
    # Same IR + same runtime, host codegen: the differential reference. A
    # target triple turns it into the M4 cross reference; lld is used because
    # it links a foreign triple without a cross gcc installation. The x86-64
    # command below stays byte-for-byte the one M1..M3 used.
    if [ -n "$TARGET" ]; then
        run_clang --target="$TARGET" -fuse-ld=lld -O2 -Wno-override-module \
            -fno-builtin -nostdlib -static -Wl,-e,_start
    else
        # Native x86-64 uses a tiny entry wrapper that captures the real Linux
        # initial stack before calling the lifted @_start. The M3 fixtures have
        # no command-line arguments, so their documented argv=[x64lang]
        # fallback is unchanged; a real invocation can pass --help through.
        run_clang -O2 -Wno-override-module -fno-builtin -nostdlib -static \
            -Wl,-e,x64_native_entry
    fi
    echo "build-wasm.sh: built native executable $OUTPUT"
    exit 0
fi

# Deterministic wasm32 link. No timestamp or absolute output path enters the
# artifact, so building the same input twice yields the same bytes. The M3
# probes are exported next to _start so the host can read the runtime ABI and
# the frozen trap record (docs/m3-design.md §1.3, §6.2); M1/M2 inputs simply
# do not reference them. X64_WASM_OPT carries the optimisation level exactly as
# one argument: the default is -Oz, and an explicit value is never re-split.
run_clang --target=wasm32 "$X64_WASM_OPT" -Wno-override-module -nostdlib \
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
