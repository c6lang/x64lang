#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/c99/support.sh -- build and run the C99 support layer self test.
#
# The support layer (src/x64/c99/support/x64c_c99.[ch]) is what the --backend=c99
# output calls for i128, SSE vectors, bit builtins, float conversions and
# atomics.  It is compiled here in every engine configuration, because each one
# is a different implementation that must produce identical results:
#
#   * gcc and clang;
#   * native __int128 vs the portable {lo,hi} engine (X64C_NO_INT128=1);
#   * __atomic_* builtins vs the volatile read-modify-write fallback
#     (X64C_NO_ATOMICS=1) -- the fallback is NOT atomic, see the header;
#   * compiler bit builtins vs the portable SWAR/loop versions
#     (X64C_NO_BUILTIN=1);
#   * the optional libm sqrt fallback (X64C_NO_ASM=1), which is the only
#     configuration that needs -lm.  On x86 with gcc/clang the default path is
#     inline `sqrtsd`/`sqrtss`, so the support layer never drags in libm --
#     scripts/c99.sh links with no -lm.
#
# Every configuration must compile with -pedantic -Wall -Wextra -Werror
# (zero warnings) and print the same number of ok lines.
#
#   sh tests/c99/support.sh        # exit 0 and last line "PASS: c99 support layer"
#
# tools can be overridden: CC=... CLANG=...
set -u
cd "$(dirname "$0")/../.." || exit 1

CC=${CC:-cc}
CLANG=${CLANG:-clang}

BUILD=build/c99-support
SRC="tests/c99/support_test.c src/x64/c99/support/x64c_c99.c"
# -DX64C_PROCESS=0: header section 17 is the product's ELF entry and its
# x64_init_stack().  It references the lifted module (x64_addr, the stack
# window), the runtime (x64c_runtime_init_stack, the stack capture) and @_start,
# none of which exist in a self test that links the support layer alone, so the
# self test compiles it out.  The product path is covered by tests/c99/run.sh.
CFLAGS="-std=c99 -pedantic -Wall -Wextra -Werror -O2 -DX64C_PROCESS=0"
EXPECTED_OK=

FAILED=0
CONFIGS=0

mkdir -p "$BUILD" || exit 1

# run_cfg <name> <compiler> <extra -D flags> <extra link flags>
run_cfg() {
    name=$1
    compiler=$2
    defs=$3
    libs=$4
    bin="$BUILD/$name"
    blog="$BUILD/$name.build"
    out="$BUILD/$name.out"

    printf '== %s: %s %s %s\n' "$name" "$compiler" "$defs" "$libs"
    # shellcheck disable=SC2086 # $defs/$libs are deliberately word split
    if ! $compiler $CFLAGS $defs $SRC -o "$bin" $libs 2>"$blog"; then
        printf 'FAIL: %s did not compile\n' "$name"
        sed -n '1,20p' "$blog"
        FAILED=1
        return
    fi
    if [ -s "$blog" ]; then
        printf 'FAIL: %s compiled with warnings\n' "$name"
        sed -n '1,20p' "$blog"
        FAILED=1
        return
    fi
    if ! "$bin" >"$out" 2>&1; then
        printf 'FAIL: %s self test failed\n' "$name"
        grep '^FAIL' "$out" | sed -n '1,20p'
        FAILED=1
        return
    fi
    last=$(tail -n 1 "$out")
    count=$(printf '%s\n' "$last" | sed -n 's/.*(\([0-9][0-9]*\) ok).*/\1/p')
    if [ -z "$count" ]; then
        printf 'FAIL: %s did not report an ok count: %s\n' "$name" "$last"
        FAILED=1
        return
    fi
    if [ -z "$EXPECTED_OK" ]; then
        EXPECTED_OK=$count
    elif [ "$count" != "$EXPECTED_OK" ]; then
        printf 'FAIL: %s ran %s checks, expected %s\n' "$name" "$count" \
            "$EXPECTED_OK"
        FAILED=1
        return
    fi
    printf 'ok   %s: %s\n' "$name" "$last"
    CONFIGS=$((CONFIGS + 1))
}

if ! command -v "$CC" >/dev/null 2>&1; then
    printf 'FAIL: no C compiler "%s"\n' "$CC"
    FAILED=1
fi
if ! command -v "$CLANG" >/dev/null 2>&1; then
    printf 'FAIL: no clang "%s" (the clang legs are required, not skipped)\n' \
        "$CLANG"
    FAILED=1
fi

run_cfg gcc-int128        "$CC"    ""                                                      ""
run_cfg gcc-no-int128     "$CC"    "-DX64C_NO_INT128=1"                                    ""
run_cfg gcc-portable      "$CC"    "-DX64C_NO_INT128=1 -DX64C_NO_ATOMICS=1 -DX64C_NO_BUILTIN=1" ""
run_cfg clang-int128      "$CLANG" ""                                                      ""
run_cfg clang-no-int128   "$CLANG" "-DX64C_NO_INT128=1"                                    ""
run_cfg clang-portable    "$CLANG" "-DX64C_NO_INT128=1 -DX64C_NO_ATOMICS=1 -DX64C_NO_BUILTIN=1" ""
run_cfg gcc-libm-sqrt     "$CC"    "-DX64C_NO_ASM=1"                                       "-lm"

if [ "$FAILED" -ne 0 ]; then
    printf 'FAIL: c99 support layer\n'
    exit 1
fi
printf 'PASS: c99 support layer (%d configurations, %s ok each)\n' "$CONFIGS" \
    "$EXPECTED_OK"
exit 0