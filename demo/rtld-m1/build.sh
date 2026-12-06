#!/bin/sh
# SPDX-License-Identifier: MIT
# demo/rtld-m1/build.sh -- build the two real lifted modules of the runtime
# loader E2E demo.
#
#   build/main.wasm   mainstub.c as an ET_DYN, lifted with
#                     `x64lang --module --table-base 1` and linked by
#                     scripts/build-wasm.sh --module (imported memory + table,
#                     -DX64_RTLD, wasm/x64_rtld.c).  Its constructor is what the
#                     host runs; its dlopen()/dlsym() calls are real lifted
#                     code, not a hand-written shim.
#   build/libfoo.wasm libfoo.c as an ET_DYN, lifted the same way at table base
#                     4096, plus demo/rtld-m1/desc.c: the hand-written module
#                     descriptor (see the comment there) linked into the real
#                     lifted module.
#
# Nothing here reimplements the lift: both modules are `--module` output of
# build/x64lang and both links are scripts/build-wasm.sh.  The only extra
# inputs are the descriptor shim and the export list the demo host reads.
set -eu

HERE=$(CDPATH= cd "$(dirname "$0")" && pwd)
ROOT=$(CDPATH= cd "$HERE/../.." && pwd)          # the x64lang tree
BUILD=${BUILD:-$HERE/build}
X64LANG=${X64LANG:-$ROOT/build/x64lang}
GCC=${GCC:-gcc}
NM=${NM:-nm}
# 128 MiB: the host's one Memory must satisfy every module, and the host places
# each module's process windows (image/stack/heap/mmap/rt) in it at load time.
MEM=${MEM:-134217728}

command -v "$GCC" >/dev/null 2>&1 || { echo "build.sh: missing $GCC" >&2; exit 1; }
command -v "$NM" >/dev/null 2>&1 || { echo "build.sh: missing $NM" >&2; exit 1; }
[ -x "$X64LANG" ] || { echo "build.sh: missing $X64LANG (run ./build.sh first)" >&2; exit 1; }

mkdir -p "$BUILD"

# The registry lock the rest of the suites use: this build shares build/ with
# tests/run.sh when it is run from there.
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
lock() { flock "$LOCK" "$@"; }

# One defined-symbol offset out of the DSO's dynamic symbol table.
sym_off() {
    "$NM" -D --defined-only "$1" | awk -v s="$2" '$3 == s { print $1; exit }'
}

for f in libfoo mainstub; do
    lock "$GCC" -shared -fPIC -nostdlib -O1 -Wl,-z,nopack-relative-relocs \
        -Wl,-soname,"$f.so" "$HERE/$f.c" -o "$BUILD/$f.so"
done

FOO_OFF=$(sym_off "$BUILD/libfoo.so" foo)
BAR_OFF=$(sym_off "$BUILD/libfoo.so" bar)
[ -n "$FOO_OFF" ] && [ -n "$BAR_OFF" ] || {
    echo "build.sh: libfoo.so does not export foo/bar" >&2
    exit 1
}

# The lifted module the loader dlopen()s, with its hand-written descriptor.
lock "$ROOT/scripts/build-wasm.sh" --module --table-base 4096 \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$BUILD/libfoo.so" "$BUILD/libfoo.wasm" \
    "$HERE/desc.c" \
    -DDEMO_SONAME='"libfoo.so"' \
    -DDEMO_FOO_OFF=0x$FOO_OFF \
    -DDEMO_BAR_OFF=0x$BAR_OFF \
    -Wl,--export=x64_rtld_desc \
    -Wl,--export=x64_win_base \
    -Wl,--export=x64_win_size \
    -Wl,--export=x64_win_ptr \
    -Wl,--export=x64_win_count

# The main program module: no entry, one constructor; the host calls
# x64_init_module(0) on it.
lock "$ROOT/scripts/build-wasm.sh" --module --table-base 1 --global-base 1024 \
    --initial-memory "$MEM" --max-memory "$MEM" \
    "$BUILD/mainstub.so" "$BUILD/main.wasm" \
    -Wl,--export-if-defined=x64_init_module \
    -Wl,--export-if-defined=x64_fini_module \
    -Wl,--export=x64_win_base \
    -Wl,--export=x64_win_size \
    -Wl,--export=x64_win_ptr \
    -Wl,--export=x64_win_count \
    -Wl,--export=x64_win_add

printf 'build.sh: main.wasm %s bytes, libfoo.wasm %s bytes\n' \
    "$(wc -c <"$BUILD/main.wasm")" "$(wc -c <"$BUILD/libfoo.wasm")"
printf 'build.sh: libfoo foo=0x%s bar=0x%s (image offsets), table base 4096\n' \
    "$FOO_OFF" "$BAR_OFF"
