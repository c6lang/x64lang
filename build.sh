#!/bin/sh
# SPDX-License-Identifier: MIT
# build.sh — build build/x64lang plus the x64lift compatibility alias.
#
# c6c is a C superset compiler; the .c6 suffix turns the language extensions on
# (module/import, !error + try, slices, tuples, f".."). Every module file is
# passed explicitly: c6c compiles translation units, and `import` only shares
# declarations, not object code. -I src makes `import x64.elf` find
# src/x64/elf.c6.
#
# Override the compiler with C6C=/path/to/c6c if yours lives elsewhere.
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}

if [ ! -x "$C6C" ]; then
    echo "build.sh: c6c not found at $C6C (set C6C=...)" >&2
    exit 1
fi

mkdir -p "$ROOT/build"

# shellcheck disable=SC2086
"$C6C" -I "$ROOT/src" -o "$ROOT/build/x64lang" \
    "$ROOT/src/main.c6" \
    "$ROOT/src/hash.c6" \
    "$ROOT"/src/x64/*.c6 \
    "$ROOT"/src/x64/wasm/*.c6

# x64lift was this binary's name before the project moved into this repository.
# Existing scripts keep working, but x64lang is what the docs and tests use.
ln -sf x64lang "$ROOT/build/x64lift"

echo "build.sh: built $ROOT/build/x64lang (alias: build/x64lift)"
