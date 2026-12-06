#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m4_cross.sh — M4-1: the native reference cross-builds and agrees.
#
# M1..M3 linked the differential reference with the host compiler, so only an
# x86-64 host could run it. M4-1 splits the raw host syscalls in
# wasm/x64_runtime.c by architecture (x86-64, aarch64, riscv64) and teaches
# scripts/build-wasm.sh --native a --target triple. This check keeps the M4
# surface narrow: two fixtures, four backends, one comparison each.
#
#   fixtures  tests/fixtures/hello.c (write + exit 0) and sumloop.c (a real
#             call/ret + exit 55) are built as static non-PIE x86-64 ELFs with
#             gcc and lifted once, so every backend links byte-identical IR;
#   backends  build-wasm.sh --native (default x86-64 flags, unchanged),
#             --native --target aarch64-linux-gnu, --native --target
#             riscv64-linux-gnu, and the wasm32 module;
#   shape     readelf (or file, when readelf is absent) reports x86-64,
#             AArch64 and RISC-V, so a silently ignored --target cannot pass;
#   stable    each native backend is built twice with -Wl,--build-id=none and
#             the two files must be byte-identical;
#   agreement the x86-64 run is direct, aarch64 and riscv64 run under qemu,
#             wasm32 runs through tests/run_host.mjs; stdout and exit status
#             must equal the direct x86-64 run, which must itself equal the
#             fixture's documented result.
#
# usage: tests/m4_cross.sh      offline. It needs gcc, clang with the aarch64
#                               and riscv64 backends, ld.lld, qemu-aarch64,
#                               qemu-riscv64, node and build/x64lang. A missing
#                               tool prints an explained skip and exits 2
#                               without a PASS line. Everything runs in
#                               build/m4-cross and every build/run is
#                               serialised with flock $LOCK. Last lines:
#                               "N ok" then "PASS: m4 cross".
set -u
cd "$(dirname "$0")/.." || exit 1

CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
WORK=build/m4-cross
FAILED=0
OKS=0
RUN_CODE=0
ELF_TOOL=readelf

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'bad: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m4 cross"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m4 cross"
    exit 0
}

# The documented invocation is `flock $LOCK ./tests/m4_cross.sh`: the outer
# flock keeps its fd open across exec, so a child flock on the same file would
# block forever. Detect the inherited fd and, when it is there, run directly;
# started without the outer flock every build and run takes the lock itself
# (same rule as tests/run.sh and tests/m3_api.sh).
LOCK_ABS=$(readlink -f "$LOCK" 2>/dev/null || printf '%s' "$LOCK")
under_lock=0
for fd in /proc/self/fd/*; do
    if [ "$(readlink -f "$fd" 2>/dev/null)" = "$LOCK_ABS" ]; then
        under_lock=1
        break
    fi
done
if [ "$under_lock" -eq 1 ]; then
    lock() { "$@"; }
else
    lock() { flock "$LOCK" "$@"; }
fi

# A cross build is only possible when the cross tools really exist, and a gap
# in the environment is a skip, never a PASS. Every missing tool is named.
missing=
for tool in "$CLANG" "$GCC" "$NODE" qemu-aarch64 qemu-riscv64 ld.lld; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "skip: $tool not found in PATH" >&2
        missing="$missing $tool"
    fi
done
if command -v readelf >/dev/null 2>&1; then
    ELF_TOOL=readelf
elif command -v file >/dev/null 2>&1; then
    ELF_TOOL=file
else
    echo "skip: neither readelf nor file can name an ELF machine" >&2
    missing="$missing readelf-or-file"
fi
if [ ! -x build/x64lang ]; then
    echo "skip: build/x64lang is missing; run ./build.sh first" >&2
    missing="$missing build/x64lang"
fi
if [ -n "$missing" ]; then
    echo "SKIP: m4 cross (missing:$missing)"
    exit 2
fi

# Only this test's own work directory is ever created or removed.
rm -rf "$WORK"
mkdir -p "$WORK"

# The ELF machine of one file, lowercased. readelf is preferred because its
# Machine line is a single field; file (the fallback) prints the same fact in
# prose. LC_ALL=C keeps a localised readelf parseable.
elf_machine() {
    if [ "$ELF_TOOL" = readelf ]; then
        LC_ALL=C readelf -h "$1" 2>/dev/null | sed -n 's/^  Machine: *//p'
    else
        file -b "$1" 2>/dev/null
    fi | tr 'A-Z' 'a-z'
}

# build_native <fixture> <tag> <output> <triple|empty>
# The extra -Wl,--build-id=none is a cc flag: it comes after the two
# positionals, so build-wasm.sh forwards it to the link untouched and its own
# defaults stay exactly as other callers see them.
build_native() {
    bn_fixture=$1
    bn_tag=$2
    bn_out=$3
    bn_triple=$4
    bn_log="$WORK/$bn_fixture.$bn_tag.log"
    bn_rc=0
    if [ -n "$bn_triple" ]; then
        lock ./scripts/build-wasm.sh --native --target "$bn_triple" \
            "$WORK/$bn_fixture.ll" "$bn_out" -Wl,--build-id=none \
            >"$bn_log" 2>&1 || bn_rc=$?
    else
        lock ./scripts/build-wasm.sh --native "$WORK/$bn_fixture.ll" \
            "$bn_out" -Wl,--build-id=none >"$bn_log" 2>&1 || bn_rc=$?
    fi
    if [ "$bn_rc" -eq 0 ]; then
        ok "build-wasm.sh --native built $bn_tag $bn_fixture"
    else
        cat "$bn_log"
        bad "build-wasm.sh --native could not build $bn_tag $bn_fixture"
    fi
}

# build_wasm <fixture>
build_wasm() {
    bw_rc=0
    lock ./scripts/build-wasm.sh "$WORK/$1.ll" "$WORK/$1.wasm" \
        >"$WORK/$1.wasm.log" 2>&1 || bw_rc=$?
    if [ "$bw_rc" -eq 0 ]; then
        ok "build-wasm.sh built the wasm32 $1 module"
    else
        cat "$WORK/$1.wasm.log"
        bad "build-wasm.sh could not build the wasm32 $1 module"
    fi
}

# run_exe <tag> <runner|empty> <binary>: stdout/stderr become $WORK/<tag>.out
# and $WORK/<tag>.err, the status becomes RUN_CODE.
run_exe() {
    RUN_CODE=0
    if [ -n "$2" ]; then
        lock "$2" "$3" >"$WORK/$1.out" 2>"$WORK/$1.err" || RUN_CODE=$?
    else
        lock "$3" >"$WORK/$1.out" 2>"$WORK/$1.err" || RUN_CODE=$?
    fi
}

# compare_stream <label> <got> <want>
compare_stream() {
    if cmp -s "$2" "$3"; then
        ok "$1 matches $3"
    else
        bad "$1 differs from $3"
        od -An -c "$3" | sed -n '1,3p' | sed 's/^/    want: /'
        od -An -c "$2" | sed -n '1,3p' | sed 's/^/    got:  /'
    fi
}

# The documented result of each fixture, from the comment at the top of the
# .c file. WANT_CODE is the direct x86-64 exit status; the stdout bytes land in
# $WORK/<fixture>.want.out.
fixture_expectations() {
    case "$1" in
    hello)
        WANT_CODE=0
        printf 'hello from c6 x64 frontend\n' >"$WORK/$1.want.out"
        ;;
    sumloop)
        WANT_CODE=55
        : >"$WORK/$1.want.out"
        ;;
    *)
        WANT_CODE=255
        : >"$WORK/$1.want.out"
        bad "no documented result for fixture $1"
        ;;
    esac
}

# ---------------------------------------------------------------------------
# One static x86-64 ELF and one lift per fixture: every backend then links the
# same IR, so a difference can only come from the backend, never from the lift.
# ---------------------------------------------------------------------------
say "build the x86-64 fixtures and lift them once"
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

for fixture in hello sumloop; do
    fixture_expectations "$fixture"
    gcc_rc=0
    lock "$GCC" $FIXTURE_FLAGS "tests/fixtures/$fixture.c" -o "$WORK/$fixture" \
        >"$WORK/$fixture.gcc.log" 2>&1 || gcc_rc=$?
    if [ "$gcc_rc" -eq 0 ]; then
        ok "gcc built the static x86-64 $fixture fixture"
    else
        cat "$WORK/$fixture.gcc.log"
        bad "gcc could not build the $fixture fixture"
    fi
    lift_rc=0
    lock ./build/x64lang --backend=ir "$WORK/$fixture" -o "$WORK/$fixture.ll" \
        >"$WORK/$fixture.lift.log" 2>&1 || lift_rc=$?
    if [ "$lift_rc" -eq 0 ]; then
        ok "build/x64lang lifted $fixture to one shared IR file"
    else
        cat "$WORK/$fixture.lift.log"
        bad "build/x64lang could not lift $fixture"
    fi
done
if [ "$FAILED" -ne 0 ]; then
    finish
fi

# ---------------------------------------------------------------------------
# --target is new surface, so its refusals are pinned here as well: a triple
# without --native, a missing triple and a repeated --target are all exit 2,
# and no refused invocation may leave an output behind.
# ---------------------------------------------------------------------------
say "scripts/build-wasm.sh refuses a misuse of --target"
refuse() { # $1 label, $2 log, rest: the command
    rf_label=$1
    rf_log=$2
    shift 2
    rf_rc=0
    "$@" >"$rf_log" 2>&1 || rf_rc=$?
    if [ "$rf_rc" -eq 2 ]; then
        ok "$rf_label is refused with exit 2"
    else
        cat "$rf_log"
        bad "$rf_label: exit $rf_rc, want 2"
    fi
}

rm -f "$WORK/refused.wasm"
refuse "--target without --native" "$WORK/target-no-native.log" \
    ./scripts/build-wasm.sh "$WORK/hello.ll" "$WORK/refused.wasm" \
    --target aarch64-linux-gnu
if grep -Fq -- '--native' "$WORK/target-no-native.log"; then
    ok "the --target without --native message names --native"
else
    bad "the --target without --native message does not name --native"
fi
refuse "--target without a triple" "$WORK/target-missing.log" \
    ./scripts/build-wasm.sh --native "$WORK/hello.ll" "$WORK/refused.wasm" \
    --target
refuse "a second --target" "$WORK/target-twice.log" \
    ./scripts/build-wasm.sh --native --target aarch64-linux-gnu \
    --target riscv64-linux-gnu "$WORK/hello.ll" "$WORK/refused.wasm"
if [ ! -e "$WORK/refused.wasm" ]; then
    ok "no refused invocation produced an output file"
else
    bad "a refused invocation still produced $WORK/refused.wasm"
fi

# ---------------------------------------------------------------------------
# Per fixture: four backends, two links each, one differential run each.
# ---------------------------------------------------------------------------
say "cross backends: shape, reproducible link, and the same program"
for fixture in hello sumloop; do
    fixture_expectations "$fixture"

    for spec in 'x86-64:' 'aarch64:aarch64-linux-gnu' \
            'riscv64:riscv64-linux-gnu'; do
        tag=${spec%%:*}
        triple=${spec#*:}
        first="$WORK/$fixture.$tag.1"
        second="$WORK/$fixture.$tag.2"
        build_native "$fixture" "$tag" "$first" "$triple"
        build_native "$fixture" "$tag" "$second" "$triple"

        # Two links of the same IR and runtime must be byte-identical;
        # --build-id=none above keeps a linker-chosen build id out of them.
        if cmp -s "$first" "$second"; then
            ok "$fixture $tag: two builds are byte identical"
        else
            bad "$fixture $tag: two builds differ"
        fi

        case "$tag" in
        x86-64) want_machine=x86-64 ;;
        aarch64) want_machine=aarch64 ;;
        *) want_machine=risc-v ;;
        esac
        got_machine=$(elf_machine "$first")
        case "$got_machine" in
        *"$want_machine"*)
            ok "$fixture $tag: ELF machine is $want_machine"
            ;;
        *)
            bad "$fixture $tag: ELF machine '${got_machine:-unknown}' is not $want_machine"
            ;;
        esac
    done

    build_wasm "$fixture"

    # The direct x86-64 run is the reference every other backend must match.
    run_exe "$fixture.x86-64" "" "$WORK/$fixture.x86-64.1"
    ref_code=$RUN_CODE
    cp "$WORK/$fixture.x86-64.out" "$WORK/$fixture.ref.out"
    cp "$WORK/$fixture.x86-64.err" "$WORK/$fixture.ref.err"
    if [ "$ref_code" -eq "$WANT_CODE" ]; then
        ok "$fixture: direct x86-64 run exited $WANT_CODE"
    else
        bad "$fixture: direct x86-64 run exited $ref_code, want $WANT_CODE"
    fi
    compare_stream "$fixture x86-64 stdout" "$WORK/$fixture.ref.out" \
        "$WORK/$fixture.want.out"

    # The same program, cross-compiled and executed under qemu.
    for spec in 'aarch64:aarch64-linux-gnu' 'riscv64:riscv64-linux-gnu'; do
        tag=${spec%%:*}
        case "$tag" in
        aarch64) runner=qemu-aarch64 ;;
        *) runner=qemu-riscv64 ;;
        esac
        run_exe "$fixture.$tag" "$runner" "$WORK/$fixture.$tag.1"
        if [ "$RUN_CODE" -eq "$ref_code" ]; then
            ok "$fixture $tag: $runner run exited $ref_code like x86-64"
        else
            bad "$fixture $tag: $runner run exited $RUN_CODE, want $ref_code"
        fi
        compare_stream "$fixture $tag stdout" "$WORK/$fixture.$tag.out" \
            "$WORK/$fixture.ref.out"
        compare_stream "$fixture $tag stderr" "$WORK/$fixture.$tag.err" \
            "$WORK/$fixture.ref.err"
    done

    # The wasm32 leg of M3 over the same IR, through the real Node host.
    wr_rc=0
    lock "$NODE" tests/run_host.mjs "$WORK/$fixture.wasm" \
        --expect-exit "$ref_code" --expect-out "$WORK/$fixture.ref.out" \
        >"$WORK/$fixture.wasm-run.log" 2>&1 || wr_rc=$?
    if [ "$wr_rc" -eq 0 ]; then
        ok "$fixture wasm32: tests/run_host.mjs agrees with the x86-64 reference"
    else
        cat "$WORK/$fixture.wasm-run.log"
        bad "$fixture wasm32: tests/run_host.mjs disagrees with the x86-64 reference"
    fi
done

finish
