#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/c99/run.sh -- acceptance for --backend=c99 (docs/c99-design.md §7).
#
# For every selected fixture it does real runs on real files:
#
#   1. gcc builds the fixture with tests/run.sh's FIXTURE_FLAGS into a native
#      reference, which is run and whose stdout bytes and exit status are
#      recorded;
#   2. scripts/c99.sh lifts that same ELF into the default sliced C99 tree,
#      compiles it with the host cc and the shared runtime, and the executable
#      is run. Its stdout is compared byte-for-byte with cmp and its exit
#      status with -eq;
#   3. the same source is built a second time with --max-ops 1 (one IR
#      instruction per code slice) and the three runs are compared: native
#      reference, default slicing and minimal slicing must agree on stdout and
#      exit status. The ok line reports both slice counts (design §7.4).
#
# Every generated tree is also checked against the header-sharding contract of
# docs/c99-design.md §6.2/§7.4: each x64c_code_*.c must include only the
# x64c_proto_*.h headers it needs, never a single all-prototypes header; the
# x64c_proto_*.h files must have non-zero total size; and no code slice may
# include more than C99_MAX_INCLUDES (default 64) prototype headers. The
# report line for each tree carries the real code/data slice counts, the
# prototype header count and the total C bytes on disk.
#
# Fixtures are derived from the `build_fixture` lines in tests/run.sh, so this
# harness picks up new fixtures without a second list to maintain. The default
# is a 15-fixture core set running both legs; --core is the core differential
# leg and --slice-invariance is the three-way slice leg (the L40/L42 gate).
# --all runs every derived fixture (slow) and then the ELF coverage leg.
#
# --elf is a third, separate mode: it walks one case per *ELF feature area*
# (TLS/PT_TLS, init_array/fini_array, IFUNC, multi-DSO, setjmp/longjmp, i128,
# x87, SSE vectors, atomics, floating point, string/memory, function pointers)
# and reports, per case, whether the C99 product reproduces the reference
# stdout bytes and exit status or why it did not. Its table is in this file
# (see elf_table), it is never part of the default or --core run, and it ends
# with "elf coverage: N passed, M failed (of K)" plus a per-category failure
# summary so a red run can be worked through one category at a time. A red
# --elf is expected until the translator/integration lands: the report names
# the failure kind (pipeline unavailable / translate+compile / usage / no
# executable / runtime mismatch / reference build) instead of just failing.
#
# The process image leg (--proc, and part of every differential run) is the one
# check that a product really is a process: tests/fixtures/procimage.c reports
# the argc, argv and environment it was started with, and both the native
# reference and the C99 product are run under `env -i` with the same two
# arguments and the same two variables.  Every other fixture ignores argv, so a
# guest that never saw the real command line would still pass them; this leg
# compares stdout byte-for-byte and cannot.
#
# There is no skip path: a missing C99 backend, a failed fixture build or a
# failed differential is FAIL. While the translator is not implemented,
# scripts/c99.sh exits 3 and the last line is "FAIL: c99 backend", which is the
# intended behaviour of this gate (docs/c99-design.md §6).
#
#   ./build.sh
#   ./tests/c99/run.sh                    # core set, both legs, last line PASS/FAIL
#   ./tests/c99/run.sh --core             # core set, differential leg only (L40)
#   ./tests/c99/run.sh --slice-invariance # core set, slice-invariance leg only (L42)
#   ./tests/c99/run.sh --all              # every build_fixture fixture, both legs, then --elf
#   ./tests/c99/run.sh --elf              # ELF feature coverage leg only
#   ./tests/c99/run.sh --elf --only sse   # one ELF case, for a local repro
#   ./tests/c99/run.sh --only hello       # one fixture, for a local repro
#
# Tools can be overridden: GCC=... C99_CC=... C99_LOCK=... C99_MAX_INCLUDES=...
set -eu
cd "$(dirname "$0")/../.." || exit 1

ROOT=$PWD
GCC=${GCC:-gcc}
C99_CC=${C99_CC:-clang}
# A separate lock file from tests/run.sh's /tmp/x64lang-verify.lock: that
# script exports LOCK, and a child that flocked the inherited file would
# deadlock. C99_LOCK is this harness's own name.
C99_LOCK=${C99_LOCK:-/tmp/x64lang-c99.lock}
# docs/c99-design.md §6.2 rule 9: one code file may depend on at most this many
# prototype headers. The translator's --c99-max-includes defaults to 64; the
# harness asserts the generated trees respect the same budget.
C99_MAX_INCLUDES=${C99_MAX_INCLUDES:-64}
WORK=$ROOT/build/c99
REFDIR=$WORK/fixtures
ARTDIR=$WORK/artifacts
LOGDIR=$WORK/logs
TAB=$(printf '\t')

# The exact fixture build contract of tests/run.sh (lines 161-162). The
# differential is only meaningful if the native reference is built the same
# way the M1/M2 legs build theirs.
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# Default core set: one fixture per semantic area the C99 emitter must get
# right, chosen only from outputs that appear in tests/run.sh's build_fixture
# lines. The comment after each name is why it is here.
CORE="hello sumloop aluops wide16 cdqo divunits multi fsgs callstack \
jumptable i128 fences x87arith x87int x87cmp"
# hello      write+exit, the smallest end-to-end path
# sumloop    call + loop + flags + an exit code (55)
# aluops     wide 8/32/64-bit ALU forms at -O0 (exit 45)
# wide16     0x66 16-bit register forms at -O0 (stdout + exit)
# cdqo       0x98/0x99 write widths at -O0 (stdout + exit)
# divunits   div/idiv every width, divisor 1/-1, negative inexact
# multi      write/writev and three syscalls (exit 26)
# fsgs       FS/GS bases, arch_prctl, mmap'd TLS
# callstack  hand-written call/ret stack ABI, indirect and tail calls
# jumptable  relative-32 jump table (exit 95)
# i128       128-bit integer operations
# fences     mfence/lfence/sfence (exit 42)
# x87arith   x87 arithmetic
# x87int     x87 <-> integer conversion
# x87cmp     x87 compare / fnstsw

ALL=0
ONLY=
KEEPARG=
CORE_ONLY=0
SLICE_ONLY=0
RUN_ELF=0
ELF_ONLY=0
PROC_ONLY=0
RUN_DIFF=1
RUN_SLICE=1
OKS=0
NFAIL=0
DONE=0

say() { printf '\n== %s\n' "$*"; }
ok() {
    printf 'ok: %s\n' "$*"
    OKS=$((OKS + 1))
}
bad() {
    printf 'FAIL: %s\n' "$*"
    NFAIL=$((NFAIL + 1))
}
bytes() { wc -c < "$1" | tr -d ' '; }

# The report line for one generated tree: the real slice, prototype-header and
# byte counts on disk, not what the translator claimed.
tree_census() {
    dir=$1
    if [ ! -d "$dir" ]; then
        printf 'no tree'
        return 0
    fi
    code=0
    for f in "$dir"/x64c_code_*.c; do
        if [ -f "$f" ]; then code=$((code + 1)); fi
    done
    data=0
    for f in "$dir"/x64c_data_*.c; do
        if [ -f "$f" ]; then data=$((data + 1)); fi
    done
    proto=0
    for f in "$dir"/x64c_proto_*.h; do
        if [ -f "$f" ]; then proto=$((proto + 1)); fi
    done
    cbytes=0
    for f in "$dir"/*.c; do
        if [ -f "$f" ]; then
            cbytes=$((cbytes + $(wc -c <"$f" | tr -d ' ')))
        fi
    done
    printf '%s code slice(s), %s data slice(s), %s proto header(s), %s C byte(s)' \
        "$code" "$data" "$proto" "$cbytes"
}

# True when at least one prototype declared in $1 occurs in the code file $2.
# An empty prototype header is not evidence of an unnecessary include.
proto_is_needed() {
    p=$1
    f=$2
    names=$(sed -n 's/^.*[ *]\([A-Za-z_][A-Za-z0-9_]*\)(.*);$/\1/p' "$p")
    if [ -z "$names" ]; then
        return 0
    fi
    for name in $names; do
        if grep -q "$name" "$f"; then
            return 0
        fi
    done
    return 1
}

# Assert the header-sharding contract on one artifact tree and report its
# census. Every violation names the offending file.
shard_check() {
    dir=$1
    label=$2
    nfail_before=$NFAIL
    if [ ! -d "$dir" ]; then
        bad "$label: no artifact tree at $dir"
        return 0
    fi
    ncodes=0
    for f in "$dir"/x64c_code_*.c; do
        if [ -f "$f" ]; then ncodes=$((ncodes + 1)); fi
    done
    if [ "$ncodes" -eq 0 ]; then
        bad "$label: no x64c_code_*.c in $dir"
        return 0
    fi
    nproto=0
    protobytes=0
    for p in "$dir"/x64c_proto_*.h; do
        if [ -f "$p" ]; then
            nproto=$((nproto + 1))
            protobytes=$((protobytes + $(wc -c <"$p" | tr -d ' ')))
        fi
    done
    if [ "$nproto" -eq 0 ]; then
        bad "$label: no x64c_proto_*.h in $dir (a single full prototype header is forbidden)"
    elif [ "$protobytes" -eq 0 ]; then
        bad "$label: x64c_proto_*.h total 0 bytes in $dir"
    fi

    # No generated translation unit may fall back to a full-prototype header.
    # Quoted project includes may only be the sharded types/globals headers,
    # the per-slice prototype headers, or the support layer header.
    for f in "$dir"/*.c; do
        if [ ! -f "$f" ]; then continue; fi
        fb=${f##*/}
        incs=$(sed -n 's/^[[:space:]]*#[[:space:]]*include[[:space:]]*"\([^"]*\)".*/\1/p' "$f")
        for inc in $incs; do
            ib=${inc##*/}
            case $ib in
            x64c_types.h|x64c_globals.h|x64c_globals_*.h|x64c_c99.h)
                ;;
            x64c_prefix.h|x64c_proto.h|x64c_proto_all.h|x64c_prototypes.h|x64c_all.h)
                bad "$label: $fb includes the full prototype header $inc"
                ;;
            x64c_proto_*.h)
                if [ ! -f "$dir/$ib" ]; then
                    bad "$label: $fb includes missing $ib"
                fi
                ;;
            *)
                bad "$label: $fb includes the full/non-sharded header $inc"
                ;;
            esac
        done
    done

    # Per code slice: the prototype headers must be the ones it needs, and the
    # include budget must hold.
    for f in "$dir"/x64c_code_*.c; do
        if [ ! -f "$f" ]; then continue; fi
        fb=${f##*/}
        incs=$(sed -n 's/^[[:space:]]*#[[:space:]]*include[[:space:]]*"\([^"]*\)".*/\1/p' "$f")
        ninc=0
        for inc in $incs; do
            ib=${inc##*/}
            case $ib in
            x64c_proto_*.h)
                ninc=$((ninc + 1))
                if [ -f "$dir/$ib" ] && ! proto_is_needed "$dir/$ib" "$f"; then
                    bad "$label: $fb includes $ib but calls none of its prototypes"
                fi
                ;;
            esac
        done
        if [ "$ninc" -gt "$C99_MAX_INCLUDES" ]; then
            bad "$label: $fb includes $ninc proto header(s) (max $C99_MAX_INCLUDES)"
        fi
    done

    if [ "$NFAIL" -eq "$nfail_before" ] && [ "$nproto" -gt 0 ] && [ "$protobytes" -gt 0 ]; then
        ok "$label: header shards ok ($(tree_census "$dir"))"
    fi
}

finish() {
    DONE=1
    if [ "$NFAIL" -ne 0 ]; then
        printf '\n%d failure(s) in the c99 differential\n' "$NFAIL"
        printf 'FAIL: c99 backend\n'
        exit 1
    fi
    printf 'PASS: c99 backend (%d ok lines)\n' "$OKS"
    exit 0
}

# Any unexpected exit (set -e) still ends with a verdict line, never with a
# half-written transcript and a zero status.
on_exit() {
    status=$?
    trap - EXIT HUP INT TERM
    if [ "$DONE" -eq 0 ]; then
        [ "$status" -eq 0 ] && status=1
        printf '\nFAIL: c99 backend\n' >&2
    fi
    exit "$status"
}
trap on_exit EXIT HUP INT TERM

usage() {
    cat >&2 <<'USAGE'
usage: tests/c99/run.sh [--all | --core | --elf | --proc] [--slice-invariance]
                        [--only <fixture>] [--cc <cc>] [--keep]

  --core              run the default 15-fixture core set, differential leg only
                      plus the process-image leg (the L40 gate; the default
                      fixture set is already core)
  --slice-invariance  run only the three-way slice-invariance leg (default vs
                      --max-ops 1 vs the native reference; the L42 gate)
  --elf               run only the ELF feature-coverage leg (TLS, init/fini,
                      IFUNC, multi-DSO, setjmp, i128, x87, SSE, atomics, FP,
                      string/memory, function pointers); it is never part of the
                      default or --core run and ends with
                      "elf coverage: N passed, M failed (of K)"
  --proc              run only the process-image leg: tests/fixtures/procimage.c
                      reports the argc/argv/environment it was started with, and
                      the native reference and the C99 product must agree
                      byte-for-byte under `env -i` (it also runs with the default
                      set, --core and --all)
  --all               run every fixture derived from tests/run.sh build_fixture
                      lines (both legs), then the ELF coverage leg
  --only NAME         run the one fixture whose build_fixture output is NAME
                      (with --elf: the one ELF coverage case NAME)
  --cc CC             host compiler handed to scripts/c99.sh (default: $C99_CC/clang)
  --keep              keep the generated .o files for every fixture

  GCC=... C99_CC=... C99_LOCK=... C99_MAX_INCLUDES=...
                      tool / include-budget overrides (C99_MAX_INCLUDES default 64)
USAGE
}

while [ $# -gt 0 ]; do
    case $1 in
    --all)
        ALL=1
        CORE_ONLY=0
        ELF_ONLY=0
        RUN_ELF=1
        shift
        ;;
    --core)
        ALL=0
        CORE_ONLY=1
        ELF_ONLY=0
        RUN_ELF=0
        shift
        ;;
    --elf)
        # The ELF coverage leg only: the core/--all sets and their legs stay
        # untouched, so the default and --core reports are byte-identical.
        ELF_ONLY=1
        RUN_ELF=1
        ALL=0
        CORE_ONLY=0
        shift
        ;;
    --proc)
        # The process image leg only: no fixture set and no slice work, so the
        # default/--core/--all reports are untouched by this flag.
        PROC_ONLY=1
        ELF_ONLY=0
        RUN_ELF=0
        ALL=0
        CORE_ONLY=0
        shift
        ;;
    --slice-invariance)
        SLICE_ONLY=1
        shift
        ;;
    --only)
        [ $# -ge 2 ] || { DONE=1; usage; exit 2; }
        ONLY=$2
        ALL=0
        CORE_ONLY=0
        shift 2
        ;;
    --cc)
        [ $# -ge 2 ] || { DONE=1; usage; exit 2; }
        C99_CC=$2
        shift 2
        ;;
    --keep)
        KEEPARG=--keep
        shift
        ;;
    -h|--help)
        DONE=1
        usage
        exit 0
        ;;
    *)
        printf 'tests/c99/run.sh: unknown argument: %s\n' "$1" >&2
        DONE=1
        usage
        exit 2
        ;;
    esac
done

# Leg selection: --slice-invariance wins over --core (they combine as "core set,
# slice leg"); --core alone is the differential leg; no leg flag runs both.
if [ "$SLICE_ONLY" -eq 1 ]; then
    RUN_DIFF=0
    RUN_SLICE=1
elif [ "$CORE_ONLY" -eq 1 ]; then
    RUN_DIFF=1
    RUN_SLICE=0
fi

case $C99_MAX_INCLUDES in
''|*[!0-9]*)
    printf 'tests/c99/run.sh: C99_MAX_INCLUDES must be a positive decimal, got %s\n' \
        "$C99_MAX_INCLUDES" >&2
    DONE=1
    exit 2
    ;;
esac
if [ "$C99_MAX_INCLUDES" -lt 1 ]; then
    printf 'tests/c99/run.sh: C99_MAX_INCLUDES must be at least 1\n' >&2
    DONE=1
    exit 2
fi

# A missing tool is a failure, never a skip (docs/coding-style.md §11).
for tool in "$GCC" "$C99_CC" flock cmp diff tail sed awk tr readlink find wc grep; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        bad "missing required tool: $tool"
        finish
    fi
done

if [ ! -x "$ROOT/build/x64lang" ]; then
    bad "build/x64lang is missing; run ./build.sh first"
    finish
fi
if [ ! -f "$ROOT/scripts/c99.sh" ]; then
    bad "scripts/c99.sh is missing"
    finish
fi

# Serialise the fixture compiles, the lift+cc and the runs with the rest of the
# repository's verification work. If the caller already holds this exact lock
# (documented invocation `flock $C99_LOCK ./tests/c99/run.sh`), a child flock
# would deadlock, so detect the inherited fd and run directly.
C99_LOCK_ABS=$(readlink -f "$C99_LOCK" 2>/dev/null || printf '%s' "$C99_LOCK")
under_lock=0
for fd in /proc/self/fd/*; do
    if [ "$(readlink -f "$fd" 2>/dev/null)" = "$C99_LOCK_ABS" ]; then
        under_lock=1
        break
    fi
done
if [ "$under_lock" -eq 1 ]; then
    lock() { "$@"; }
else
    lock() { flock "$C99_LOCK" "$@"; }
fi

# The fixture list is derived, not copied: tests/run.sh's build_fixture lines
# are joined across backslash continuations and emitted as
#   <source> \t <output> \t <extra flags...>
# The function definition (`build_fixture() {`) is not an invocation.
derive_fixtures() {
    awk '
        function emit(line,   n, w, i, rest) {
            sub(/^[ \t]*build_fixture[ \t]+/, "", line)
            n = split(line, w, /[ \t]+/)
            if (n < 2)
                return
            rest = ""
            for (i = 3; i <= n; i++)
                rest = rest (i > 3 ? " " : "") w[i]
            printf "%s\t%s\t%s\n", w[1], w[2], rest
        }
        {
            line = $0
            while (line ~ /\\$/) {
                sub(/\\$/, "", line)
                if ((getline nxt) <= 0)
                    break
                line = line " " nxt
            }
            if (line ~ /^[ \t]*build_fixture\(\)/)
                next
            if (line ~ /^[ \t]*build_fixture[ \t]+/)
                emit(line)
        }' "$ROOT/tests/run.sh"
}

# ===========================================================================
# ELF feature coverage (--elf). One case per ELF area, compared exactly like
# the core set: the reference's stdout bytes and exit status against the
# executable scripts/c99.sh produced from the same ELF. The table below is the
# whole contract (category|name|recipe|source|flags|ref|dso):
#
#   category  the ELF area; the closing summary counts failures by it
#   name      the case name in the report; for recipe=derived it is also the
#             build_fixture output of tests/run.sh the case inherits
#   recipe    derived  a build_fixture output of tests/run.sh
#             plain    tests/fixtures/<source> with FIXTURE_FLAGS + <flags>
#             m2main   tests/fixtures/m2/<source> as a PIE whose DT_NEEDED is
#                      <dso> (the M2 recipe of docs/m2-design.md 11.2)
#   source    the fixture source for plain/m2main; "-" for derived
#   flags     extra compiler/linker flags; "-" for none
#   ref       -             run the same binary natively
#             <name>        run that other fixture natively (an *_oracle build:
#                           the IFUNC slots are only filled by the crt1.o step
#                           those builds do in C)
#             expected:<p>  tests/expected/<p> is the oracle exit status; stdout
#                           is tests/expected/<p>.out when it exists, else
#                           tests/expected/empty.out
#   dso       the shared object an m2main case needs beside it ("-" for none)
elf_table() {
    cat <<'ELF_CASES'
tls|fsgs|derived|-|-|-|-
tls|tls|plain|tls.c|-|-|-
initfini|init_array|derived|-|-|-|-
initfini|fini_zero|derived|-|-|-|-
ifunc|ifunc|derived|-|-|ifunc_oracle|-
ifunc|ifunc_ptr|derived|-|-|ifunc_ptr_oracle|-
dso|main_add|m2main|main_add.c|-Wl,--emit-relocs -ladd|expected:m2/main_add.exit|libadd.so
dso|dlopen|m2main|dlopen.c|-Wl,-E -Wl,--emit-relocs|expected:m2/dlopen.exit|libadd.so
setjmp|setjmp|derived|-|-|-|-
setjmp|ljmp|derived|-|-|-|-
i128|i128|derived|-|-|-|-
x87|x87arith|derived|-|-|-|-
x87|x87cmp|derived|-|-|-|-
sse|sse|plain|sse.c|-|-|-
sse|ssepack|plain|ssepack.c|-|-|-
atomics|atomics|plain|atomics.c|-|-|-
atomics|cmpxchg|plain|cmpxchg.c|-|-|-
fp|ssefp2|plain|ssefp2.c|-|-|-
fp|cvtround|plain|cvtround.c|-|-|-
strmem|strcov|plain|strcov.c|-|-|-
funcptr|callstack|derived|-|-|-|-
funcptr|fnpsave|derived|-|-|-|-
funcptr|jmpind|derived|-|-|-|-
ELF_CASES
}

# elf_log_line <log>: one printable line naming why a build failed. The first
# real diagnostic wins (compiler and translator errors are printed before the
# script's own verdict), then the last c99.sh/c99 verdict line, then the last
# non-empty line; never empty, never multi-line.
elf_log_line() {
    elf_lfile=$1
    elf_lline=
    if [ -s "$elf_lfile" ]; then
        elf_lline=$(grep -iE 'error|错误|undefined|未定义|unsupported|not supported|不支持' \
            "$elf_lfile" 2>/dev/null | head -1)
        if [ -z "$elf_lline" ]; then
            elf_lline=$(grep -E '^c99(\.sh)?:' "$elf_lfile" 2>/dev/null | tail -1)
        fi
        if [ -z "$elf_lline" ]; then
            elf_lline=$(grep -v '^[[:space:]]*$' "$elf_lfile" 2>/dev/null | tail -1)
        fi
    fi
    if [ -z "$elf_lline" ]; then
        elf_lline="no diagnostic in $elf_lfile"
    fi
    printf '%s' "$elf_lline" | tr '\n' ' ' \
        | sed -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' \
        | cut -c1-200
}

# Build scripts/c99.sh's product for one case. Same contract as build_c99 below
# (its own copy so this leg can run before that definition exists) plus the
# per-case extra arguments: the multi-DSO cases pass --lib when, and only when,
# scripts/c99.sh has a --lib passthrough. Without it the translator must refuse
# the DT_NEEDED input, which is what the case then reports.
elf_c99_build() {
    elf_in=$1
    elf_out=$2
    elf_log=$3
    shift 3
    # shellcheck disable=SC2086
    if lock sh "$ROOT/scripts/c99.sh" "$elf_in" "$elf_out" --cc "$C99_CC" \
            $KEEPARG "$@" >"$elf_log" 2>&1; then
        return 0
    else
        elf_rc=$?
        return "$elf_rc"
    fi
}

# Build one natively built fixture from tests/run.sh's derivation into the ELF
# leg's own directory (the oracle of a `ref=<name>` case, e.g. ifunc_oracle).
elf_build_derived() {
    elf_dname=$1
    if [ -x "$ELFREF/$elf_dname" ]; then
        return 0
    fi
    elf_drow=$(awk -F "$TAB" -v want="$elf_dname" '$2 == want' "$WORK/all.tsv" | head -1)
    if [ -z "$elf_drow" ]; then
        return 1
    fi
    elf_dsrc=$(printf '%s' "$elf_drow" | cut -f1)
    elf_dflags=$(printf '%s' "$elf_drow" | cut -f3)
    # shellcheck disable=SC2086
    lock "$GCC" $FIXTURE_FLAGS $elf_dflags "tests/fixtures/$elf_dsrc" \
        -o "$ELFREF/$elf_dname" >"$ELFLOG/$elf_dname.gcc.log" 2>&1
}

# Build the shared object an m2main case declares. The tests/run.sh M2 DSO
# recipe (docs/m2-design.md 11.2) is repeated here on purpose: this harness
# never runs that script. lib<NAME>.so is always built from lib<NAME>.c.
elf_build_dso() {
    elf_so=$1
    if [ "$elf_so" = "-" ]; then
        return 0
    fi
    if [ -f "$ELFREF/$elf_so" ]; then
        return 0
    fi
    elf_sosrc=lib${elf_so#lib}
    elf_sosrc=$(printf '%s' "$elf_sosrc" | sed -e 's/\.so$/.c/')
    if [ ! -f "tests/fixtures/m2/$elf_sosrc" ]; then
        return 1
    fi
    # shellcheck disable=SC2086
    lock "$GCC" $ELF_M2_DSO_FLAGS "tests/fixtures/m2/$elf_sosrc" \
        -Wl,-soname,"$elf_so" -o "$ELFREF/$elf_so" >"$ELFLOG/$elf_so.gcc.log" 2>&1
}

# ===========================================================================
# The process image leg (--proc, and part of every differential run).
#
# A product is a real process, so its guest has to start with the caller's argc,
# argv and environment (docs/c99-design.md §5, docs/m3-design.md §2.3).  Nothing
# else in this harness says anything about that: the other fixtures ignore argv
# and the environment is whatever the caller had, so a product that started its
# guest with the hermetic reference image (argc = 1, argv = ["x64lang"], no
# environment) would look perfect.  This leg is the one that cannot pass that
# way:
#
#   1. build tests/fixtures/procimage.c natively and run it under `env -i` with
#      two arguments and two variables (`env -i` so that the environment count
#      does not depend on the caller);
#   2. build the same ELF with scripts/c99.sh and run it exactly the same way;
#   3. require byte-identical stdout and the same exit status.
#
# The fixture prints argc, argv[1], argv[2], the environment count and the first
# environment string, so a lost argument, a wrong argc, or an invented,
# reordered or missing environment all fail on the cmp.
proc_leg() {
    say "process image: argc/argv/environment of the native reference vs scripts/c99.sh"
    pw=$WORK/proc
    p_env="X64C_ARGV_PROBE=probe-value X64C_ARGV_PROBE2=two"
    p_args="alpha beta"
    rm -rf "$pw"
    mkdir -p "$pw/artifacts" "$pw/logs"
    p_ref=$pw/procimage
    p_gcc_log=$pw/logs/gcc.log
    # shellcheck disable=SC2086
    if ! lock "$GCC" $FIXTURE_FLAGS tests/fixtures/procimage.c -o "$p_ref" \
            >"$p_gcc_log" 2>&1; then
        bad "process image: cannot build the native reference: $(elf_log_line "$p_gcc_log")"
        return 0
    fi
    p_ref_rc=0
    # shellcheck disable=SC2086
    lock env -i $p_env "$p_ref" $p_args >"$pw/ref.out" 2>"$pw/ref.err" \
        || p_ref_rc=$?
    if [ "$p_ref_rc" -ne 0 ]; then
        bad "process image: the native reference exits $p_ref_rc: $(elf_log_line "$pw/ref.err")"
        return 0
    fi
    if [ ! -s "$pw/ref.out" ]; then
        bad "process image: the native reference printed nothing (the fixture report is the oracle)"
        return 0
    fi
    p_art=$pw/artifacts/procimage
    p_build_log=$pw/logs/c99.log
    p_build_rc=0
    elf_c99_build "$p_ref" "$p_art" "$p_build_log" || p_build_rc=$?
    if [ "$p_build_rc" -eq 3 ]; then
        bad "process image: the C99 pipeline is unavailable: $(elf_log_line "$p_build_log")"
        return 0
    elif [ "$p_build_rc" -ne 0 ]; then
        bad "process image: scripts/c99.sh failed (exit $p_build_rc): $(elf_log_line "$p_build_log")"
        return 0
    fi
    if [ ! -x "$p_art" ]; then
        bad "process image: scripts/c99.sh produced no executable at $p_art"
        return 0
    fi
    p_c99_rc=0
    # shellcheck disable=SC2086
    lock env -i $p_env "$p_art" $p_args >"$pw/c99.out" 2>"$pw/c99.err" \
        || p_c99_rc=$?
    if [ "$p_c99_rc" -ne "$p_ref_rc" ]; then
        bad "process image: exit status $p_c99_rc, native reference $p_ref_rc: $(elf_log_line "$pw/c99.err")"
        return 0
    fi
    if ! cmp -s "$pw/ref.out" "$pw/c99.out"; then
        bad "process image: stdout differs from the native reference"
        diff -u "$pw/ref.out" "$pw/c99.out" | sed -n '1,20p'
        return 0
    fi
    ok "process image: argc/argv/environment reach the guest ($(tr '\n' ' ' <"$pw/c99.out" | sed -e 's/ $//'))"
}

# The ELF coverage leg. Every case prints exactly one `ok: <name> (<category>)`
# or `FAIL: <name> (<category>): <one line reason>`; the closing block is the
# coverage count and a per-category failure census. It never exits on its own,
# so --all keeps its single final verdict.
elf_leg() {
    ELFWORK=$WORK/elf
    ELFREF=$ELFWORK/fixtures
    ELFART=$ELFWORK/artifacts
    ELFLOG=$ELFWORK/logs
    ELF_RESULTS=$ELFWORK/results.tsv
    ELF_M2_DSO_FLAGS="-shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs"
    ELF_M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
-Wl,--unresolved-symbols=ignore-all -Wl,-rpath,\$ORIGIN -L$ELFREF"
    rm -rf "$ELFWORK"
    mkdir -p "$ELFREF" "$ELFART" "$ELFLOG"
    : >"$ELF_RESULTS"
    elf_table >"$ELFWORK/table.tsv"

    if [ -n "$ONLY" ]; then
        awk -F'|' -v want="$ONLY" '$2 == want' "$ELFWORK/table.tsv" >"$ELFWORK/selected.tsv"
        if [ ! -s "$ELFWORK/selected.tsv" ]; then
            bad "--only $ONLY is not an ELF coverage case (see elf_table in tests/c99/run.sh)"
            return 0
        fi
        printf 'elf fixtures: --only %s (%s of %s case(s))\n' "$ONLY" \
            "$(elf_rows "$ELFWORK/selected.tsv")" "$(elf_rows "$ELFWORK/table.tsv")"
    else
        cp "$ELFWORK/table.tsv" "$ELFWORK/selected.tsv"
        printf 'elf fixtures: %s case(s) in %s categories; --only <name> for one\n' \
            "$(elf_rows "$ELFWORK/selected.tsv")" \
            "$(awk -F'|' '!seen[$1]++ {n++} END {print n + 0}' "$ELFWORK/selected.tsv")"
    fi

    # Does scripts/c99.sh know the M2 --lib passthrough? The elf leg must not
    # guess: when it is absent, a multi-DSO input can only be refused, and the
    # reason line says so instead of blaming the input.
    ELF_HAS_LIB=0
    if grep -q -- '--lib' "$ROOT/scripts/c99.sh"; then
        ELF_HAS_LIB=1
    fi

    say "ELF feature coverage: one case per ELF area, native reference vs scripts/c99.sh"
    while IFS='|' read -r elf_cat elf_name elf_recipe elf_src elf_flags elf_ref elf_dso; do
        case $elf_cat in
        ''|'#'*) continue ;;
        esac
        # "-" is the table's empty marker; gcc would read "-" as "the source is
        # on standard input", so the flags column must become a real empty.
        if [ "$elf_flags" = "-" ]; then
            elf_flags=
        fi

        # ---- the ELF to lift, and the reference that judges it ----
        if [ "$elf_recipe" = derived ]; then
            elf_row=$(awk -F "$TAB" -v want="$elf_name" '$2 == want' "$WORK/all.tsv" | head -1)
            if [ -z "$elf_row" ]; then
                bad "$elf_name ($elf_cat): not a build_fixture output in tests/run.sh"
                printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
                continue
            fi
            elf_src=$(printf '%s' "$elf_row" | cut -f1)
            elf_flags=$(printf '%s' "$elf_row" | cut -f3)
        fi

        elf_reflog=$ELFLOG/$elf_name.gcc.log
        elf_ref_ok=0
        case $elf_recipe in
        derived|plain)
            # shellcheck disable=SC2086
            if lock "$GCC" $FIXTURE_FLAGS $elf_flags "tests/fixtures/$elf_src" \
                    -o "$ELFREF/$elf_name" >"$elf_reflog" 2>&1; then
                elf_ref_ok=1
            fi
            ;;
        m2main)
            if elf_build_dso "$elf_dso" && \
                    lock "$GCC" $ELF_M2_MAIN_FLAGS "tests/fixtures/m2/$elf_src" \
                        $elf_flags -o "$ELFREF/$elf_name" >"$elf_reflog" 2>&1; then
                elf_ref_ok=1
            fi
            ;;
        esac
        if [ "$elf_ref_ok" -eq 0 ]; then
            bad "$elf_name ($elf_cat): reference build failed: $(elf_log_line "$elf_reflog")"
            printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
            continue
        fi

        # ---- the oracle: this binary, an *_oracle binary, or a pinned file ----
        elf_ref_bin=$ELFREF/$elf_name
        elf_ref_out=$ELFWORK/$elf_name.ref.out
        elf_pinned=0
        elf_want_rc=0
        case $elf_ref in
        expected:*)
            elf_pinned=1
            elf_pfile=tests/expected/${elf_ref#expected:}
            if [ ! -f "$elf_pfile" ]; then
                bad "$elf_name ($elf_cat): reference missing: $elf_pfile does not exist"
                printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
                continue
            fi
            elf_want_rc=$(tr -d ' \n' <"$elf_pfile")
            case $elf_want_rc in
            ''|*[!0-9]*)
                bad "$elf_name ($elf_cat): reference unreadable: $elf_pfile holds no exit status"
                printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
                continue
                ;;
            esac
            elf_pout=${elf_pfile%.exit}.out
            if [ -f "$elf_pout" ]; then
                elf_ref_out=$elf_pout
            else
                elf_ref_out=tests/expected/empty.out
            fi
            ;;
        -)
            ;;
        *)
            if ! elf_build_derived "$elf_ref"; then
                bad "$elf_name ($elf_cat): reference build failed: $elf_ref is not a build_fixture output in tests/run.sh"
                printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
                continue
            fi
            elf_ref_bin=$ELFREF/$elf_ref
            ;;
        esac

        # The reference is always run: for a pinned case that is only a note
        # (the M2 fixtures are linked for the lifter, so the host loader may
        # refuse them), everywhere else it *is* the oracle.
        elf_native_rc=0
        if [ -x "$elf_ref_bin" ]; then
            if lock "$elf_ref_bin" >"$ELFWORK/$elf_name.ref.native.out" \
                    2>"$ELFWORK/$elf_name.ref.native.err"; then
                :
            else
                elf_native_rc=$?
            fi
        fi
        if [ "$elf_pinned" -eq 0 ]; then
            elf_want_rc=$elf_native_rc
            elf_ref_out=$ELFWORK/$elf_name.ref.native.out
            if [ ! -x "$elf_ref_bin" ]; then
                bad "$elf_name ($elf_cat): reference missing: no executable at $elf_ref_bin"
                printf '%s|%s|fail|reference\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
                continue
            fi
        elif [ "$elf_native_rc" -ne "$elf_want_rc" ]; then
            # Keep the note short: the host loader prefixes the binary path to
            # every message, so the text after the last "prefix: " is the
            # diagnostic itself ("undefined symbol: dlopen").
            elf_nerr=$(grep -v '^[[:space:]]*$' \
                "$ELFWORK/$elf_name.ref.native.err" 2>/dev/null | tail -1)
            elf_nerr=${elf_nerr##*: }
            elf_nerr=$(printf '%s' "$elf_nerr" | cut -c1-80)
            printf 'note: %s (%s): the native run exits %s (%s); the pinned oracle %s (%s) is used instead\n' \
                "$elf_name" "$elf_cat" "$elf_native_rc" "$elf_nerr" \
                "${elf_ref#expected:}" "$elf_want_rc"
        fi

        # ---- the case: scripts/c99.sh product vs that reference ----
        elf_log=$ELFLOG/$elf_name.c99.log
        elf_art=$ELFART/$elf_name
        elf_extra=
        if [ "$elf_recipe" = m2main ] && [ "$elf_dso" != "-" ]; then
            if [ "$ELF_HAS_LIB" -eq 1 ]; then
                elf_extra=--lib
            fi
        fi
        elf_c99rc=0
        if [ -n "$elf_extra" ]; then
            if elf_c99_build "$ELFREF/$elf_name" "$elf_art" "$elf_log" --lib "$ELFREF/$elf_dso"; then
                :
            else
                elf_c99rc=$?
            fi
        else
            if elf_c99_build "$ELFREF/$elf_name" "$elf_art" "$elf_log"; then
                :
            else
                elf_c99rc=$?
            fi
        fi

        if [ "$elf_c99rc" -eq 3 ]; then
            bad "$elf_name ($elf_cat): translate/compile failure (pipeline unavailable, scripts/c99.sh exit 3): $(elf_log_line "$elf_log")"
            printf '%s|%s|fail|pipeline\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
            continue
        fi
        if [ "$elf_c99rc" -eq 2 ]; then
            bad "$elf_name ($elf_cat): usage failure (scripts/c99.sh exit 2): $(elf_log_line "$elf_log")"
            printf '%s|%s|fail|usage\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
            continue
        fi
        if [ "$elf_c99rc" -ne 0 ]; then
            elf_why="scripts/c99.sh exit $elf_c99rc: $(elf_log_line "$elf_log")"
            if [ "$elf_recipe" = m2main ] && [ "$ELF_HAS_LIB" -eq 0 ]; then
                elf_why="$elf_why [needs the --lib $elf_dso passthrough, which scripts/c99.sh does not have]"
            fi
            bad "$elf_name ($elf_cat): translate/compile failure: $elf_why"
            printf '%s|%s|fail|translate\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
            continue
        fi
        if [ ! -x "$elf_art" ]; then
            bad "$elf_name ($elf_cat): compile failure: scripts/c99.sh reported success but wrote no executable at $elf_art"
            printf '%s|%s|fail|build\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
            continue
        fi

        elf_got_rc=0
        if lock "$elf_art" >"$ELFWORK/$elf_name.c99.out" 2>"$ELFWORK/$elf_name.c99.err"; then
            :
        else
            elf_got_rc=$?
        fi
        elf_got_out=$ELFWORK/$elf_name.c99.out
        if [ "$elf_got_rc" -eq "$elf_want_rc" ] && cmp -s "$elf_ref_out" "$elf_got_out"; then
            ok "$elf_name ($elf_cat)"
            printf '%s|%s|ok|-\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
        else
            elf_why="exit $elf_got_rc, want $elf_want_rc"
            if ! cmp -s "$elf_ref_out" "$elf_got_out"; then
                elf_dline=$(diff "$elf_ref_out" "$elf_got_out" 2>/dev/null | sed -n '2p' | cut -c1-120)
                elf_why="$elf_why; stdout differs: ${elf_dline:-$(printf '%s vs %s bytes' \
                    "$(bytes "$elf_ref_out")" "$(bytes "$elf_got_out")")}"
            fi
            bad "$elf_name ($elf_cat): runtime mismatch: $elf_why"
            printf '%s|%s|fail|runtime\n' "$elf_cat" "$elf_name" >>"$ELF_RESULTS"
        fi
    done <"$ELFWORK/selected.tsv"

    elf_report "$ELFWORK/selected.tsv" "$ELF_RESULTS"
}

# Number of case rows (the table header and comments are not cases).
elf_rows() {
    awk -F'|' 'NF > 1 && $1 !~ /^#/ && $1 != "" {n++} END {print n + 0}' "$1"
}

# The closing block: exact coverage count, then the failure census by category
# (in table order) and by failure kind, so a red run can be worked through one
# category at a time. awk does it in one pass so the order is the table's.
elf_report() {
    elf_stable=$1
    elf_sresults=$2
    awk -F'|' -v order="$(awk -F'|' 'NF > 1 && $1 !~ /^#/ && !seen[$1]++ {printf "%s ", $1}' "$elf_stable")" '
        BEGIN {
            ncat = split(order, cats, " ")
            kinds = "pipeline translate usage build runtime reference"
            nk = split(kinds, klist, " ")
        }
        $3 == "ok"   { passed++ }
        $3 == "fail" { failed++; bycat[$1]++; bykind[$1 "|" $4]++; totkind[$4]++ }
        END {
            total = passed + failed
            printf "\nelf coverage: %d passed, %d failed (of %d)\n", passed, failed, total
            if (failed > 0) {
                printf "elf failures by category:\n"
                for (i = 1; i <= ncat; i++) {
                    c = cats[i]
                    if (bycat[c] == 0)
                        continue
                    detail = ""
                    for (j = 1; j <= nk; j++) {
                        t = c "|" klist[j]
                        if (t in bykind)
                            detail = detail (detail == "" ? "" : ", ") \
                                klist[j] " " bykind[t]
                    }
                    printf "  %-10s: %d failed (%s)\n", c, bycat[c], detail
                }
                printf "elf failure types:"
                sep = ""
                for (j = 1; j <= nk; j++) {
                    if (klist[j] in totkind) {
                        printf "%s %s %d", sep, klist[j], totkind[klist[j]]
                        sep = ","
                    }
                }
                printf "\n"
            }
        }' "$elf_sresults"
}

# --elf has no share of the core verdict, so it ends with its own (and with
# exit 1 when anything failed, as the contract requires).
elf_finish() {
    DONE=1
    if [ "$NFAIL" -ne 0 ]; then
        printf '\n%d failure(s) in the ELF coverage leg\n' "$NFAIL"
        printf 'FAIL: c99 elf coverage\n'
        exit 1
    fi
    printf 'PASS: c99 elf coverage (%d ok lines)\n' "$OKS"
    exit 0
}

rm -rf "$WORK"
mkdir -p "$REFDIR" "$ARTDIR" "$LOGDIR"
derive_fixtures >"$WORK/all.tsv"
if [ ! -s "$WORK/all.tsv" ]; then
    bad "no build_fixture lines found in tests/run.sh"
    finish
fi
NTOTAL=$(wc -l <"$WORK/all.tsv" | tr -d ' ')

# --elf is a mode of its own: it selects nothing from the core/--all sets and
# never prints or changes their report. It only needs $WORK/all.tsv above, so
# that derived cases can inherit their tests/run.sh build recipe.
if [ "$ELF_ONLY" -eq 1 ]; then
    elf_leg
    elf_finish
fi

# --proc is a mode of its own as well: the process image leg only.  It needs no
# derived fixture and no slice work, and it ends in the shared verdict.
if [ "$PROC_ONLY" -eq 1 ]; then
    proc_leg
    finish
fi

: >"$WORK/selected.tsv"
if [ "$ALL" -eq 1 ]; then
    cp "$WORK/all.tsv" "$WORK/selected.tsv"
    printf 'fixtures: all %s derived from tests/run.sh build_fixture lines\n' "$NTOTAL"
elif [ -n "$ONLY" ]; then
    awk -F "$TAB" -v want="$ONLY" '$2 == want' "$WORK/all.tsv" >"$WORK/selected.tsv"
    if [ ! -s "$WORK/selected.tsv" ]; then
        bad "--only $ONLY is not a build_fixture output in tests/run.sh"
        finish
    fi
    printf 'fixtures: --only %s (%s of %s derived)\n' "$ONLY" \
        "$(wc -l <"$WORK/selected.tsv" | tr -d ' ')" "$NTOTAL"
else
    for name in $CORE; do
        rows=$(awk -F "$TAB" -v want="$name" '$2 == want' "$WORK/all.tsv")
        if [ -z "$rows" ]; then
            bad "core fixture '$name' is not a build_fixture output in tests/run.sh (fix the CORE list or the derivation)"
            finish
        fi
        printf '%s\n' "$rows" >>"$WORK/selected.tsv"
    done
    printf 'fixtures: core set of %s (%s derived); use --all for every fixture\n' \
        "$(wc -l <"$WORK/selected.tsv" | tr -d ' ')" "$NTOTAL"
fi
NSEL=$(wc -l <"$WORK/selected.tsv" | tr -d ' ')

# --- 1. native references: build, run, record -------------------------------
say "building $NSEL native reference fixture(s) with $GCC"
while IFS=$TAB read -r src out flags; do
    [ -n "$src" ] || continue
    log=$LOGDIR/$out.gcc.log
    # shellcheck disable=SC2086
    if lock "$GCC" $FIXTURE_FLAGS $flags "tests/fixtures/$src" -o "$REFDIR/$out" \
            >"$log" 2>&1; then
        ok "built native reference $out from tests/fixtures/$src${flags:+ ($flags)}"
    else
        bad "cannot build the native reference $out from tests/fixtures/$src"
        tail -15 "$log"
    fi
done <"$WORK/selected.tsv"

say "running the native references (stdout and exit status are the oracle)"
while IFS=$TAB read -r src out flags; do
    [ -n "$src" ] || continue
    if [ ! -x "$REFDIR/$out" ]; then
        printf 'note: no native reference for %s, nothing to compare against\n' "$out"
        continue
    fi
    ref_rc=0
    if lock "$REFDIR/$out" >"$WORK/$out.ref.out" 2>"$WORK/$out.ref.err"; then
        :
    else
        ref_rc=$?
    fi
    printf '%s\n' "$ref_rc" >"$WORK/$out.ref.rc"
    ok "native reference $out: exit $ref_rc, $(bytes "$WORK/$out.ref.out") stdout byte(s)"
done <"$WORK/selected.tsv"

# Build once through scripts/c99.sh; the caller classifies the exit status.
# The parameters are not named in/out/log: POSIX sh functions share the
# caller's variables, and the fixture loop reads $out after this returns.
build_c99() {
    c99_in=$1
    c99_out=$2
    c99_log=$3
    shift 3
    # shellcheck disable=SC2086
    if lock sh "$ROOT/scripts/c99.sh" "$c99_in" "$c99_out" --cc "$C99_CC" \
            $KEEPARG "$@" >"$c99_log" 2>&1; then
        return 0
    else
        rc=$?
        return "$rc"
    fi
}

# --- 2. c99 differential + slice invariance ---------------------------------
if [ "$RUN_DIFF" -eq 1 ] && [ "$RUN_SLICE" -eq 1 ]; then
    say "lift -> sliced C99 -> host cc, then compare with the native reference (differential + slice invariance)"
elif [ "$RUN_DIFF" -eq 1 ]; then
    say "lift -> sliced C99 -> host cc, then compare with the native reference (differential)"
else
    say "lift -> sliced C99 -> host cc, then compare default slicing, --max-ops 1 and the native reference (slice invariance)"
fi
C99_OFF=0
ATTEMPTED=0
while IFS=$TAB read -r src out flags; do
    [ -n "$src" ] || continue
    ATTEMPTED=$((ATTEMPTED + 1))
    if [ ! -x "$REFDIR/$out" ]; then
        bad "cannot compare $out: its native reference was not built"
        continue
    fi
    want_rc=$(cat "$WORK/$out.ref.rc")
    ref_out=$WORK/$out.ref.out

    # ---- default slicing: the baseline the differential and the three-way
    #      slice comparison both use ----
    log=$LOGDIR/$out.c99.log
    art=$ARTDIR/$out
    c99rc=0
    if build_c99 "$REFDIR/$out" "$art" "$log"; then
        :
    else
        c99rc=$?
    fi
    if [ "$c99rc" -eq 3 ]; then
        bad "the C99 pipeline is not available: scripts/c99.sh exit 3 on $out"
        tail -20 "$log"
        C99_OFF=1
        break
    fi
    if [ "$c99rc" -ne 0 ]; then
        bad "scripts/c99.sh failed on $out (exit $c99rc)"
        tail -20 "$log"
        continue
    fi
    if [ ! -x "$art" ]; then
        bad "scripts/c99.sh reported success but produced no executable: $art"
        continue
    fi

    got_rc=0
    if lock "$art" >"$WORK/$out.c99.out" 2>"$WORK/$out.c99.err"; then
        :
    else
        got_rc=$?
    fi
    got_out=$WORK/$out.c99.out
    default_census=$(tree_census "$art.d")
    shard_check "$art.d" "$out default slicing"

    if [ "$RUN_DIFF" -eq 1 ]; then
        if [ "$got_rc" -eq "$want_rc" ] && cmp -s "$ref_out" "$got_out"; then
            ok "c99 differential $out (default slicing: $default_census): exit $got_rc and $(bytes "$got_out") stdout byte(s) match the native reference"
        else
            bad "c99 differential $out differs from the native reference"
            printf '  native reference: exit %s, %s stdout byte(s)\n' \
                "$want_rc" "$(bytes "$ref_out")"
            printf '  c99 executable:   exit %s, %s stdout byte(s)\n' \
                "$got_rc" "$(bytes "$got_out")"
            diff -u "$ref_out" "$got_out" | sed -n '1,40p'
        fi
    fi

    if [ "$RUN_SLICE" -eq 0 ]; then
        continue
    fi

    # ---- slice invariance: one IR instruction per code slice ----
    min_log=$LOGDIR/$out.c99-min.log
    min_art=$ARTDIR/$out.min
    min_rc=0
    if build_c99 "$REFDIR/$out" "$min_art" "$min_log" --max-ops 1; then
        :
    else
        min_rc=$?
    fi
    if [ "$min_rc" -eq 3 ]; then
        bad "the C99 pipeline is not available: scripts/c99.sh exit 3 on $out --max-ops 1"
        tail -20 "$min_log"
        C99_OFF=1
        break
    fi
    if [ "$min_rc" -ne 0 ]; then
        bad "scripts/c99.sh --max-ops 1 failed on $out (exit $min_rc)"
        tail -20 "$min_log"
        continue
    fi
    if [ ! -x "$min_art" ]; then
        bad "scripts/c99.sh --max-ops 1 produced no executable: $min_art"
        continue
    fi

    got_min_rc=0
    if lock "$min_art" >"$WORK/$out.min.out" 2>"$WORK/$out.min.err"; then
        :
    else
        got_min_rc=$?
    fi
    min_out=$WORK/$out.min.out
    min_census=$(tree_census "$min_art.d")
    shard_check "$min_art.d" "$out --max-ops 1 slicing"
    if [ "$got_min_rc" -eq "$want_rc" ] && [ "$got_min_rc" -eq "$got_rc" ] \
            && cmp -s "$ref_out" "$min_out" \
            && cmp -s "$got_out" "$min_out"; then
        ok "c99 slice invariance $out (default: $default_census; --max-ops 1: $min_census): exit $got_min_rc and stdout match both the native reference and the default build"
    else
        bad "c99 slice invariance $out differs (default: $default_census; --max-ops 1: $min_census)"
        printf '  native reference: exit %s, %s stdout byte(s)\n' \
            "$want_rc" "$(bytes "$ref_out")"
        printf '  default slicing:  exit %s, %s stdout byte(s)\n' \
            "$got_rc" "$(bytes "$got_out")"
        printf '  --max-ops 1:      exit %s, %s stdout byte(s)\n' \
            "$got_min_rc" "$(bytes "$min_out")"
        printf '  --- native reference vs --max-ops 1\n'
        diff -u "$ref_out" "$min_out" | sed -n '1,40p'
        printf '  --- default slicing vs --max-ops 1\n'
        diff -u "$got_out" "$min_out" | sed -n '1,40p'
    fi
done <"$WORK/selected.tsv"

if [ "$C99_OFF" -eq 1 ]; then
    printf 'note: %s of %s fixture(s) were not translated because the C99 pipeline is unavailable\n' \
        "$((NSEL - ATTEMPTED + 1))" "$NSEL"
fi

# The process image leg belongs to the differential run: it is the only check
# that a product starts its guest with the real process image (see proc_leg).  A
# single-fixture repro (--only) stays exactly that one fixture.
if [ "$RUN_DIFF" -eq 1 ] && [ -z "$ONLY" ]; then
    proc_leg
fi

# The differential and slice-invariance legs never pass --lib, so the
# program+DSO pair is lifted nowhere else in the default run (the --elf leg
# covers it with its two dso rows). This is the case that catches a guest
# window placed over the module area [0x10000000, 0x20000000): such a layout
# refuses every DSO program at link time ("module 'libx.so' at 0x11000000
# overlaps the mmap window") and no other leg in this file notices.
LEGS_DSO=
if [ "$RUN_DIFF" -eq 1 ] || [ "$RUN_SLICE" -eq 1 ]; then
    say "--lib multi-DSO under --backend=c99"
    dso_rc=0
    sh "$ROOT/tests/c99/dso_lib.sh" >"$WORK/dso_lib.log" 2>&1 || dso_rc=$?
    if [ "$dso_rc" -eq 0 ]; then
        ok "c99 --lib multi-DSO: $(sed -n 's/^DETAIL: //p' "$WORK/dso_lib.log" | tail -1)"
        LEGS_DSO=" + dso"
    elif [ "$dso_rc" -eq 3 ]; then
        printf 'note: c99 --lib multi-DSO: skipped (%s)\n' \
            "$(head -1 "$WORK/dso_lib.log")"
    else
        bad "c99 --lib multi-DSO: $(tail -3 "$WORK/dso_lib.log" | tr '\n' ' ')"
        LEGS_DSO=" + dso"
    fi
fi

# --all also covers the ELF areas (task: --all = core + slice-invariance + elf).
# Its failures land in the same NFAIL, so the verdict below still covers the
# whole run; --elf alone ends in elf_finish instead.
if [ "$RUN_ELF" -eq 1 ]; then
    elf_leg
fi

say "summary"
if [ "$RUN_DIFF" -eq 1 ] && [ "$RUN_SLICE" -eq 1 ]; then
    legs="differential + slice-invariance$LEGS_DSO"
elif [ "$RUN_DIFF" -eq 1 ]; then
    legs="differential$LEGS_DSO"
else
    legs="slice-invariance$LEGS_DSO"
fi
printf '%s fixture(s) selected, %s attempted, %s ok line(s), %s failure(s); legs: %s\n' \
    "$NSEL" "$ATTEMPTED" "$OKS" "$NFAIL" "$legs"
finish
