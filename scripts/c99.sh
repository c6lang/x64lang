#!/bin/sh
# SPDX-License-Identifier: MIT
# scripts/c99.sh -- lift an ELF to a C99 source tree and compile it natively.
#
# usage:
#   scripts/c99.sh <input.elf> <output> [--cc clang|gcc] [--opt auto|O0|O1|O2]
#                  [--jobs N] [--single-file] [--max-ops N] [--keep]
#                  [--link auto|lld|bfd|gold] [--time]
#                  [--lib <dso>]... [--lib-path <dir>]...
#                  [--c99-max-includes N] [--c99-stream] [--c99-progress]
#
# <input.elf>  static ET_EXEC/ET_DYN to lift, or a pre-lifted .ll. An .ll input
#              skips the lift itself and is handed straight to the translator
#              (the same convention as scripts/build-wasm.sh); -o still names
#              the tree.
# <output>     final native executable. The generated source tree is
#              <output>.d/ and is kept after the build (docs/c99-design.md
#              §6.2); only the .o files are removed by default.
# --lib <dso>  add a DSO to the lift's program model (repeatable). This is the
# --lib-path <dir>
#              M2 multi-DSO route (docs/c99-design.md: --backend=c99 shares the
#              lift and program model with --backend=ir): a DSO that is only a
#              dlopen candidate is mapped but inactive until the guest dlopen()s
#              it, and --lib-path adds a DT_NEEDED search directory (repeatable,
#              in order). Both are passed to the lift; a pre-lifted .ll already
#              carries its program model, so they are refused there instead of
#              being ignored.
# --single-file  ask the translator for one <output>.d/app.c (small guests and
#                C99-layer debugging) instead of the sliced tree
# --opt auto|O0|O1|O2  optimization level for every slice (default auto:
#              after translation the total size of the generated .c files is
#              measured, >= 512 MiB -> -O0, otherwise -O2; O0/O1/O2 force a
#              level and the -O0 form is accepted too)
# --jobs N     parallel compile jobs (default: nproc, or 1 without nproc)
# --max-ops N  pass --c99-max-ops N to the translator (--c99-max-ops N is
#              accepted as an alias); max_ops=1 is the slicing test
# --c99-max-includes N
#              pass --c99-max-includes N to the translator (per-slice include
#              budget); not passed by default, so the translator default wins
# --c99-stream pass --c99-stream to the translator (streaming two-pass);
#              not passed by default
# --c99-progress
#              pass --c99-progress to the translator (progress lines); not
#              passed by default
# An old translator that rejects one of these --c99-* options as unknown makes
# this script exit 2 with "当前 x64lang 还不支持该选项（翻译器版本较旧）".
# --link MODE  linker choice (default auto): auto uses -fuse-ld=lld when
#              ld.lld exists and silently falls back to the default ld
#              otherwise; lld/bfd/gold force -fuse-ld=NAME and fail loudly
#              when that linker is not installed. The linker actually used is
#              printed before linking.
# --time       print the five stage times (lift, translate, cc, link, total)
#              in seconds with three decimals, plus the slice counts and the
#              parallel job count. Without --time nothing extra is printed.
# --keep       keep the .o files (and the build log); by default they are
#              removed after a successful link, the source tree is kept
# --cc <cc>    host compiler (overrides $CC; default: cc)
#
# Link strategy (docs/c99-design.md §6.3): use lld when it is installed, keep
# libc/libgcc but skip the C start files (-nostartfiles because the generated
# module defines the lifted @_start itself), never enable LTO (-fno-lto),
# leave -g alone (no -g is added by this script, -g0 is the default), and when
# there are more than 500 code slices first merge every 64 of them with
# `cc -r -nostdlib` so the final link never has to merge a huge symbol table.
#
# Pipeline:
#   build/x64lang <input> --backend=c99 -o <output>.d/     (or .d/app.c)
#   # The tree is self-contained: support/x64c_c99.[ch], support/x64c_c6os.h
#   # and support/x64_runtime.c are copied into it by the translator, and its
#   # Makefile owns every object (runtime flags included). This script builds
#   # objects only through that Makefile, then links (two-level when needed):
#   make -C <output>.d> -jN CC=... CFLAGS=... objects
#     fallback when make is absent (same objects, same flags):
#   (cd <output>.d> && find . -maxdepth 1 -name '*.c' | sort | xargs -P N -n1 cc ... -c)
#   cc ... -Dx64_init_stack=x64c_runtime_init_stack -DX64_LINUX_ABI -c \
#      support/x64_runtime.c -o support/x64_runtime.o
#   cc ... -c support/x64c_c99.c -o support/x64c_c99_support.o
#   [cc -r ... x64c_group_NNN.o]   (only when code slices > 500)
#   cc <all .o> -nostartfiles -no-pie -fno-lto \
#      -Wl,-e,x64c_native_entry -o <output>
#
# The entry is the support layer's x64c_native_entry, not the lifted _start:
# only the first instruction of the process can see the kernel's initial stack
# (argc/argv/envp), and the lifted @_start is an ordinary C function whose
# prologue has already moved away from it (docs/c99-design.md §5).  The shim
# captures it, hands the same pointer to the runtime's own capture, and calls
# @_start, which builds the guest's own initial stack (runtime x64_init_stack)
# -- so a product sees its real command line and environment.
#
# The runtime's x64_init_stack() is the frozen M3 builder: it pins
# argv[0] = "x64lang" and an empty environment (the hermetic native *reference*
# shape of docs/m3-design.md §2.7 that the differential fixtures rely on).  A
# product must not inherit that shape, and the support layer therefore defines
# its own x64_init_stack() (src/x64/c99/support/x64c_c99.c §17) which calls the
# runtime's builder and rewrites the block it produced.  To keep the frozen
# builder callable the runtime is compiled with
#
#   -Dx64_init_stack=x64c_runtime_init_stack
#
# This is a plain cross-translation-unit rename, not symbol interposition: the
# generated module's call to x64_init_stack is an ordinary external reference,
# so the support layer's definition is the one it binds to on every compiler and
# at every optimisation level.  No link-order or duplicate-symbol trick is
# needed; x64c_c99_support.o is linked in alphabetical order with the rest.
#
# Every command is printed before it runs, so a transcript can be replayed.
# Exit codes: 0 built; 1 input/tool/lift/cc/link failure; 2 usage (including a
# --c99-* passthrough option that the installed translator does not know); 3
# the C99 pipeline is not available in this checkout (build/x64lang does not
# know --backend=c99, or the support layer is missing). Exit 3 is never a
# silent skip: tests/c99/run.sh turns it into FAIL.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
X64LANG="$ROOT/build/x64lang"
RUNTIME="$ROOT/wasm/x64_runtime.c"
SUPPORT="$ROOT/src/x64/c99/support/x64c_c99.c"

CC=${CC:-cc}
OPT=auto
JOBS=
KEEP=0
SINGLE=0
MAXOPS=
MAXINCL=
C99_STREAM=0
C99_PROGRESS=0
NEW_OPTS=0
LINK_MODE=auto
DO_TIME=0
INPUT=
OUTPUT=
NPOS=0
TREE=
LOGDIR=
ERRF=
BG_PIDS=
BG_LOGS=
TMP_LL=
USER_CFLAGS=${CFLAGS:-}
LINK_PROG=
LINK_FLAG=
# --lib/--lib-path are program-model flags for the lift (the same pair
# scripts/build-wasm.sh passes). They are kept newline-delimited, one argument
# per line, so a path with spaces stays one word when the bucket is expanded.
LIB_ARGS=
LIB_GIVEN=0
TWO_LEVEL=0
CODE_SLICES=0
DATA_SLICES=0
T_LIFT_NS=0
T_TRANSLATE_NS=0
T_CC_NS=0
T_LINK_NS=0
T_ALL_NS=0
T_ALL_START=0
T_CC_START=0
T_LINK_START=0
TMP_TIME=0

# GNU date gives nanoseconds; a date without %N prints the literal N. When
# that happens every timestamp is whole seconds and the report says so.
case $(date +%N 2>/dev/null || printf 'N') in
''|N|*[!0-9]*) HAVE_NS=0 ;;
*) HAVE_NS=1 ;;
esac
now_ns() {
    if [ "$HAVE_NS" -eq 1 ]; then
        date +%s%N
    else
        printf '%s000000000' "$(date +%s)"
    fi
}
fmt_time() {
    ns=$1
    [ "$ns" -ge 0 ] || ns=0
    ms=$((ns / 1000000))
    printf '%d.%03d' $((ms / 1000)) $((ms % 1000))
}

usage() {
    cat >&2 <<'USAGE'
usage: scripts/c99.sh <input.elf> <output> [--cc clang|gcc] [--opt auto|O0|O1|O2]
                      [--jobs N] [--single-file] [--max-ops N] [--keep]
                      [--link auto|lld|bfd|gold] [--time]
                      [--lib <dso>]... [--lib-path <dir>]...
                      [--c99-max-includes N] [--c99-stream] [--c99-progress]

  <input.elf>    ELF to lift, or a pre-lifted .ll (no lift step)
  <output>       native executable; the generated tree is <output>.d/
  --cc <cc>      host compiler (overrides $CC; default: cc)
  --opt auto|O0|O1|O2
                 optimization level for every slice (default auto: -O0 when
                 the generated C totals >= 512 MiB after translation, else -O2)
  --jobs N       parallel compile jobs (default: nproc, else 1)
  --single-file  translate to <output>.d/app.c instead of a sliced tree
  --max-ops N    translator --c99-max-ops N (1 = smallest slices)
  --c99-max-ops N
                 alias for --max-ops
  --lib <dso>    add a DSO to the lift's program model (repeatable, ELF input
                 only); a --lib-only DSO is mapped for dlopen()
  --lib-path <dir>
                 add a DT_NEEDED search directory (repeatable, in order)
  --c99-max-includes N
                 pass --c99-max-includes N to the translator (not passed
                 by default; the translator's own default applies)
  --c99-stream   pass --c99-stream to the translator (not passed by default)
  --c99-progress pass --c99-progress to the translator (not passed by default)
  --link auto|lld|bfd|gold
                 linker (default auto: lld when installed, else default ld);
                 lld/bfd/gold force -fuse-ld=NAME and fail if it is missing
  --time         print lift/translate/cc/link/total seconds plus slices/jobs
  --keep         keep the .o files and the build log after a successful link

  CC=...         host compiler, same as --cc; --cc wins
  CFLAGS=...     extra compile flags; a user -g is kept, -fno-lto is forced
  An older x64lang that rejects --c99-max-includes/--c99-stream/--c99-progress
  makes this script exit 2 (当前 x64lang 还不支持该选项（翻译器版本较旧）).
  Exit 3 means this checkout has no C99 pipeline yet (docs/c99-design.md §6).
USAGE
}

die() {
    printf 'c99.sh: %s\n' "$*" >&2
    exit 1
}

usage_error() {
    printf 'c99.sh: %s\n' "$*" >&2
    usage
    exit 2
}

show_cmd() {
    {
        printf '+'
        for arg in "$@"; do
            printf ' %s' "$arg"
        done
        printf '\n'
    } >&2
}

cleanup() {
    status=$?
    trap - EXIT HUP INT TERM
    if [ -n "$ERRF" ]; then
        rm -f "$ERRF"
    fi
    if [ "$status" -ne 0 ] && [ -n "$TREE" ] && [ -d "$TREE" ]; then
        if [ -n "$(find "$TREE" -name '*.c' -print 2>/dev/null)" ]; then
            printf 'c99.sh: kept %s (and its .o files) for diagnosis\n' "$TREE" >&2
        else
            rm -rf "$TREE"
        fi
    fi
    exit "$status"
}

while [ $# -gt 0 ]; do
    case $1 in
    --cc)
        [ $# -ge 2 ] || usage_error "--cc needs a compiler name"
        CC=$2
        shift 2
        ;;
    --opt)
        [ $# -ge 2 ] || usage_error "--opt needs auto, O0, O1 or O2"
        case $2 in
        auto) OPT=auto ;;
        O0|-O0) OPT=0 ;;
        O1|-O1) OPT=1 ;;
        O2|-O2) OPT=2 ;;
        *) usage_error "--opt needs auto, O0, O1 or O2, got '$2'" ;;
        esac
        shift 2
        ;;
    --jobs)
        [ $# -ge 2 ] || usage_error "--jobs needs a positive decimal number"
        case $2 in
        ''|*[!0-9]*) usage_error "--jobs needs a positive decimal number, got '$2'" ;;
        esac
        [ "$2" -gt 0 ] || usage_error "--jobs must be at least 1"
        JOBS=$2
        shift 2
        ;;
    --max-ops|--c99-max-ops)
        [ $# -ge 2 ] || usage_error "$1 needs a positive decimal number"
        case $2 in
        ''|*[!0-9]*) usage_error "$1 needs a positive decimal number, got '$2'" ;;
        esac
        [ "$2" -gt 0 ] || usage_error "$1 must be at least 1"
        MAXOPS=$2
        shift 2
        ;;
    --lib|--lib-path)
        [ $# -ge 2 ] || usage_error "$1 needs a path"
        [ -n "$2" ] || usage_error "$1 needs a non-empty path"
        LIB_ARGS="$LIB_ARGS$1
$2
"
        LIB_GIVEN=1
        shift 2
        ;;
    --c99-max-includes)
        [ $# -ge 2 ] || usage_error "--c99-max-includes needs a positive decimal number"
        case $2 in
        ''|*[!0-9]*) usage_error "--c99-max-includes needs a positive decimal number, got '$2'" ;;
        esac
        [ "$2" -gt 0 ] || usage_error "--c99-max-includes must be at least 1"
        MAXINCL=$2
        NEW_OPTS=1
        shift 2
        ;;
    --c99-stream)
        C99_STREAM=1
        NEW_OPTS=1
        shift
        ;;
    --c99-progress)
        C99_PROGRESS=1
        NEW_OPTS=1
        shift
        ;;
    --link)
        [ $# -ge 2 ] || usage_error "--link needs auto, lld, bfd or gold"
        case $2 in
        auto|lld|bfd|gold) LINK_MODE=$2 ;;
        *) usage_error "--link needs auto, lld, bfd or gold, got '$2'" ;;
        esac
        shift 2
        ;;
    --time)
        DO_TIME=1
        shift
        ;;
    --single-file)
        SINGLE=1
        shift
        ;;
    --keep)
        KEEP=1
        shift
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    --)
        shift
        break
        ;;
    -*)
        usage_error "unknown option: $1"
        ;;
    *)
        if [ "$NPOS" -eq 0 ]; then
            INPUT=$1
        elif [ "$NPOS" -eq 1 ]; then
            OUTPUT=$1
        else
            usage_error "unexpected argument: $1"
        fi
        NPOS=$((NPOS + 1))
        shift
        ;;
    esac
done

if [ "$NPOS" -lt 2 ]; then
    usage
    exit 2
fi
[ -f "$INPUT" ] || die "input not found: $INPUT"
[ -r "$INPUT" ] || die "input is not readable: $INPUT"
[ "$INPUT" != "$OUTPUT" ] || die "input and output are the same path: $INPUT"
[ ! -d "$OUTPUT" ] || die "output is a directory: $OUTPUT"
[ -x "$X64LANG" ] || die "missing $X64LANG; run ./build.sh first"
command -v "$CC" >/dev/null 2>&1 \
    || die "host compiler not found: $CC (set CC=... or pass --cc)"
command -v find >/dev/null 2>&1 || die "find not found; it is needed to collect slices"
command -v sed >/dev/null 2>&1 || die "sed not found; it is needed to report the linker"
if [ "$DO_TIME" -eq 1 ]; then
    command -v date >/dev/null 2>&1 || die "date not found; --time needs it"
fi

# --- linker selection (docs/c99-design.md §6.3 item 2) ----------------------
case $LINK_MODE in
auto)
    if command -v ld.lld >/dev/null 2>&1; then
        LINK_PROG=ld.lld
        LINK_FLAG=-fuse-ld=lld
    elif command -v ld >/dev/null 2>&1; then
        LINK_PROG=ld
        LINK_FLAG=
    else
        die "no linker found: neither ld.lld nor ld is in PATH"
    fi
    ;;
lld)
    command -v ld.lld >/dev/null 2>&1 \
        || die "--link lld needs ld.lld, which is not in PATH"
    LINK_PROG=ld.lld
    LINK_FLAG=-fuse-ld=lld
    ;;
bfd)
    command -v ld.bfd >/dev/null 2>&1 \
        || die "--link bfd needs ld.bfd, which is not in PATH"
    LINK_PROG=ld.bfd
    LINK_FLAG=-fuse-ld=bfd
    ;;
gold)
    command -v ld.gold >/dev/null 2>&1 \
        || die "--link gold needs ld.gold, which is not in PATH"
    LINK_PROG=ld.gold
    LINK_FLAG=-fuse-ld=gold
    ;;
esac

if [ -z "$JOBS" ]; then
    if command -v nproc >/dev/null 2>&1; then
        JOBS=$(nproc 2>/dev/null || printf '1')
        case $JOBS in
        ''|*[!0-9]*) JOBS=1 ;;
        esac
        [ "$JOBS" -gt 0 ] || JOBS=1
    else
        JOBS=1
        printf 'c99.sh: nproc not found; --jobs defaults to 1\n' >&2
    fi
fi

# The optimization level is resolved after translation: --opt auto (the
# default) needs the size of the generated C, so CFLAGS is built further down.

OUT_DIR=$(dirname "$OUTPUT")
TREE=$OUTPUT.d
mkdir -p "$OUT_DIR"

# A stale tree would mix the previous run's slices into this link, and a stale
# executable would survive a failed build. Start clean; the source tree of this
# run is kept afterwards.
rm -rf "$TREE"
rm -f "$OUTPUT"
ERRF=$OUTPUT.c99-lift.err
mkdir -p "$TREE"
trap cleanup EXIT HUP INT TERM
if [ "$DO_TIME" -eq 1 ]; then
    T_ALL_START=$(now_ns)
fi

PRELIFTED=0
case $INPUT in
*.ll) PRELIFTED=1 ;;
esac
if [ "$PRELIFTED" -eq 1 ]; then
    if [ "$LIB_GIVEN" -eq 1 ]; then
        # The lifted .ll already carries its program model; --lib/--lib-path
        # only feed the lift step, so accepting them here would silently
        # produce a program without the requested DSO.
        usage_error "--lib/--lib-path need an ELF input, got pre-lifted $INPUT"
    fi
    printf 'c99.sh: %s is pre-lifted IR; handing it to the translator directly\n' \
        "$INPUT" >&2
fi

# --- 1. translate -----------------------------------------------------------
if [ "$SINGLE" -eq 1 ]; then
    DEST=$TREE/app.c
else
    DEST=$TREE/
fi
LOGDIR=$TREE/.c99
mkdir -p "$LOGDIR"

# The --lib/--lib-path bucket is newline-delimited, one argument per line. When
# it is expanded, newline is the only IFS character, so a path with spaces stays
# one word; set -f keeps a glob character in a path literal. Both settings are
# restored by join_bucket, so every caller stays inside its own scope.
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

run_translate() {
    src=$1
    # A .ll source already carries its program model: --time lifts with --lib
    # first and then translates that .ll, so the second half must not repeat
    # them (the translator would have no ELF to apply them to).
    pass_lib=${2-1}
    set -- --backend=c99 "$src" -o "$DEST"
    if [ -n "$MAXOPS" ]; then
        set -- "$@" --c99-max-ops "$MAXOPS"
    fi
    if [ -n "$MAXINCL" ]; then
        set -- "$@" --c99-max-includes "$MAXINCL"
    fi
    if [ "$C99_STREAM" -eq 1 ]; then
        set -- "$@" --c99-stream
    fi
    if [ "$C99_PROGRESS" -eq 1 ]; then
        set -- "$@" --c99-progress
    fi
    if [ "$LIB_GIVEN" -eq 1 ] && [ "$pass_lib" -eq 1 ]; then
        split_bucket
        # shellcheck disable=SC2086
        set -- "$@" $LIB_ARGS
        join_bucket
    fi
    show_cmd "$X64LANG" "$@"
    "$X64LANG" "$@" 2>"$ERRF"
}
# The --time path lifts to .ll first; the same program-model bucket must reach
# that lift, otherwise a --lib DSO would be dropped and the translate step would
# run on an IR without it.
run_lift_ir() {
    ll=$1
    set -- --backend=ir "$INPUT" -o "$ll"
    if [ "$LIB_GIVEN" -eq 1 ]; then
        split_bucket
        # shellcheck disable=SC2086
        set -- "$@" $LIB_ARGS
        join_bucket
    fi
    show_cmd "$X64LANG" "$@"
    "$X64LANG" "$@" 2>"$ERRF"
}
translate_failed() {
    if [ -s "$ERRF" ]; then
        cat "$ERRF" >&2
    fi
    # An older translator may accept --backend=c99 but not the new passthrough
    # options. Say exactly that instead of blaming the input; this is a usage
    # error of the tool version, hence exit 2. The spec's signal is a non-zero
    # exit together with an unknown/unrecognised-option message.
    if [ "$NEW_OPTS" -eq 1 ] \
            && grep -Eqi 'unknown|unrecognis|unrecogniz' "$ERRF" 2>/dev/null; then
        printf '%s\n' \
            "c99.sh: 当前 x64lang 还不支持该选项（翻译器版本较旧）" >&2
        exit 2
    fi
    if grep -qi 'backend' "$ERRF" 2>/dev/null \
            && grep -qi 'c99' "$ERRF" 2>/dev/null; then
        printf '%s\n' \
            "c99.sh: build/x64lang does not recognise --backend=c99: the C99 translator is not implemented yet (docs/c99-design.md §6)." >&2
        exit 3
    fi
    printf 'c99.sh: build/x64lang failed on %s (message above)\n' "$INPUT" >&2
    exit 1
}

if [ "$DO_TIME" -eq 1 ] && [ "$PRELIFTED" -eq 0 ]; then
    # Two timed stages: the ELF is lifted to LLVM IR text, then the C99
    # translator runs on that .ll. This is the only way this script can report
    # "lift" and "translate" separately; without --time the single
    # `--backend=c99 <elf>` invocation below stays the one command.
    TMP_LL=$LOGDIR/timed.ll
    TMP_TIME=$(now_ns)
    if ! run_lift_ir "$TMP_LL"; then
        if [ -s "$ERRF" ]; then
            cat "$ERRF" >&2
        fi
        printf 'c99.sh: lifting %s to IR failed (message above)\n' "$INPUT" >&2
        exit 1
    fi
    T_LIFT_NS=$(( $(now_ns) - TMP_TIME ))
    TMP_TIME=$(now_ns)
    if ! run_translate "$TMP_LL" 0; then
        translate_failed
    fi
    T_TRANSLATE_NS=$(( $(now_ns) - TMP_TIME ))
else
    if [ "$DO_TIME" -eq 1 ]; then
        TMP_TIME=$(now_ns)
    fi
    if ! run_translate "$INPUT"; then
        translate_failed
    fi
    if [ "$DO_TIME" -eq 1 ]; then
        T_TRANSLATE_NS=$(( $(now_ns) - TMP_TIME ))
    fi
fi

if [ "$SINGLE" -eq 1 ]; then
    [ -s "$TREE/app.c" ] || die "translator wrote no $TREE/app.c"
else
    [ -d "$TREE" ] || die "translator wrote no source tree at $TREE"
    set -- "$TREE"/*.c
    [ -e "$1" ] || die "translator wrote no C slices under $TREE"
fi
CODE_SLICES=$(find "$TREE" -maxdepth 1 -name 'x64c_code_*.c' -print | wc -l | tr -d ' ')
DATA_SLICES=$(find "$TREE" -maxdepth 1 -name 'x64c_data_*.c' -print | wc -l | tr -d ' ')

# --- 1b. resolve --opt auto from the generated C size -----------------------
if [ "$OPT" = auto ]; then
    # Count only the generated .c files, not the headers. cat streams them, so
    # even a 900 MB tree is never held in memory at once.
    C_BYTES=$(find "$TREE" -maxdepth 1 -type f -name '*.c' -exec cat {} + | wc -c | tr -d ' ')
    case $C_BYTES in
    ''|*[!0-9]*) C_BYTES=0 ;;
    esac
    if [ "$C_BYTES" -ge 536870912 ]; then
        OPT=0
    else
        OPT=2
    fi
    printf 'c99: opt auto -> -O%s (generated C is %s MiB)\n' \
        "$OPT" "$((C_BYTES / 1048576))"
fi

# Keep the caller's extra flags (a user -g stays), then force -fno-lto last so
# an environment -flto cannot turn the slices into one whole-program LTO job.
# The script never adds -g; -g0 only states the default.
CFLAGS="-std=c99 -O$OPT -fno-strict-aliasing -Wall -Wextra -g0"
if [ -n "$USER_CFLAGS" ]; then
    CFLAGS="$CFLAGS $USER_CFLAGS"
fi
CFLAGS="$CFLAGS -fno-lto"

# The runtime's x64_init_stack() is the frozen M3 builder, and the support layer
# calls it and then adds the real process image (see the link strategy above),
# so it has to keep a name of its own in this product.  Nothing else is renamed,
# and the native x64lang binary and the wasm builds are untouched.
#
# Provider native_linux (X64_ABI_PROVIDER=3, wasm/x64_abi_provider.h) turns
# the runtime's host interface into the one-entry `__x64_linux_syscall`
# bridge.  On wasm32 provider 2 (c6os_wasm, scripts/build-wasm.sh --linux-abi)
# is the `linux.syscall` import; on this native build wasm/x64_runtime.c
# implements the same entry with a raw six-argument syscall, so every guest
# syscall in the Linux-ABI table reaches the kernel this product runs on
# instead of the runtime's default -ENOSYS.  Without it a C99 product would
# answer -ENOSYS to open/mkdir/ioctl/..., i.e. it would not be a process at all.
# The legacy -DX64_LINUX_ABI spelling is kept next to =3 for compatibility;
# the header derives provider 3 from it alone and rejects mismatched pairs.
RUNTIME_CFLAGS="$CFLAGS -Dx64_init_stack=x64c_runtime_init_stack -DX64_ABI_PROVIDER=3 -DX64_LINUX_ABI"

# --- 2. compile the runtime, the support layer and the slices ---------------
# The translator copies the support layer and wasm/x64_runtime.c into
# $TREE/support/, and the tree Makefile builds every object from those copies
# (runtime rename flags included in its rule). This script must therefore NOT
# compile its own copies from $ROOT: a second support object next to
# support/*.o is a duplicate-symbol link error. $RUNTIME/$SUPPORT in the
# checkout are still required source material for the translator to have
# copied from; the tree copies are what gets compiled.
[ -f "$RUNTIME" ] || die "missing $RUNTIME: broken checkout"
if [ ! -f "$SUPPORT" ]; then
    printf '%s\n' \
        "c99.sh: $SUPPORT is missing: the C99 support layer is not implemented yet (docs/c99-design.md §6)." >&2
    exit 3
fi

[ -f "$TREE/support/x64c_c99.c" ] || die "missing $TREE/support/x64c_c99.c: the translator did not copy the support layer into the tree (self-contained tree required)"
[ -f "$TREE/support/x64_runtime.c" ] || die "missing $TREE/support/x64_runtime.c: the translator did not copy the runtime into the tree (self-contained tree required)"

compile_bg() {
    src=$1
    obj=$2
    log=$3
    extra=${4:-}
    show_cmd "$CC" $CFLAGS $extra -c "$src" -o "$obj"
    "$CC" $CFLAGS $extra -c "$src" -o "$obj" >"$log" 2>&1 &
    BG_PIDS="$BG_PIDS $!"
    BG_LOGS="$BG_LOGS $log"
}
wait_bg() {
    failed=0
    for pid in $BG_PIDS; do
        if ! wait "$pid"; then
            failed=1
        fi
    done
    if [ "$failed" -ne 0 ]; then
        for log in $BG_LOGS; do
            cat "$log" >&2
        done
        BG_PIDS=
        BG_LOGS=
        return 1
    fi
    BG_PIDS=
    BG_LOGS=
    return 0
}

# Object building is owned by the tree Makefile (`objects` target): it compiles
# the slices, support/x64c_c99.c and support/x64_runtime.c (with the runtime
# rename flags) in parallel under -j$JOBS. This script then owns only the link
# (single-level, or the two-level merge below for >500 code slices), which is
# what --time reports as cc vs link. No object is compiled twice.
if [ "$DO_TIME" -eq 1 ]; then
    T_CC_START=$(now_ns)
fi

HAVE_MAKE=0
if command -v make >/dev/null 2>&1 && [ -f "$TREE/Makefile" ]; then
    HAVE_MAKE=1
fi
if [ "$HAVE_MAKE" -eq 1 ]; then
    show_cmd make -C "$TREE" -j"$JOBS" CC="$CC" CFLAGS="$CFLAGS" objects
    if ! make -C "$TREE" -j"$JOBS" CC="$CC" CFLAGS="$CFLAGS" objects \
            >"$LOGDIR/make.log" 2>&1; then
        cat "$LOGDIR/make.log" >&2
        die "make failed while compiling the objects under $TREE"
    fi
else
    if [ "$HAVE_MAKE" -eq 0 ] && ! command -v make >/dev/null 2>&1; then
        printf 'c99.sh: make not found; compiling the objects with xargs -P %s instead\n' \
            "$JOBS" >&2
    else
        printf 'c99.sh: no Makefile in %s; compiling the objects with xargs -P %s\n' \
            "$TREE" "$JOBS" >&2
    fi
    command -v xargs >/dev/null 2>&1 \
        || die "make is unavailable and xargs is missing: cannot compile the C slices"
    if [ "$SINGLE" -eq 1 ]; then
        compile_bg "$TREE/app.c" "$TREE/app_single.o" "$LOGDIR/app.log"
    else
        printf "+ (cd %s && find . -maxdepth 1 -name '*.c' -print | sort | xargs -P %s -n1 %s %s -c)\n" \
            "$TREE" "$JOBS" "$CC" "$CFLAGS" >&2
        if ! ( cd "$TREE" \
                && find . -maxdepth 1 -name '*.c' -print | sort \
                | xargs -P "$JOBS" -n1 "$CC" $CFLAGS -c ) >"$LOGDIR/slices.log" 2>&1; then
            cat "$LOGDIR/slices.log" >&2
            wait_bg >/dev/null 2>&1 || true
            die "compiling the C slices under $TREE failed"
        fi
    fi
    # Fallback support/runtime objects: the tree copies, the Makefile's flags.
    compile_bg "$TREE/support/x64c_c99.c" "$TREE/support/x64c_c99_support.o" \
        "$LOGDIR/x64c_c99_support.log"
    compile_bg "$TREE/support/x64_runtime.c" "$TREE/support/x64_runtime.o" \
        "$LOGDIR/x64_runtime.log" "$RUNTIME_CFLAGS"
    wait_bg || die "compiling the support layer or runtime failed"
fi
if [ "$DO_TIME" -eq 1 ]; then
    T_CC_NS=$(( $(now_ns) - T_CC_START ))
fi
if [ "$DO_TIME" -eq 1 ]; then
    T_CC_NS=$(( $(now_ns) - T_CC_START ))
fi

# --- 3. link ----------------------------------------------------------------
if [ "$DO_TIME" -eq 1 ]; then
    T_LINK_START=$(now_ns)
fi
LINK_VERSION=$("$LINK_PROG" --version 2>/dev/null | sed -n '1p')
[ -n "$LINK_VERSION" ] || LINK_VERSION='unknown version'
printf 'c99: linker %s %s\n' "$LINK_PROG" "$LINK_VERSION"

# > 500 code slices: `ld -r` every 64 objects first (4 ms per merge on the
# reference host), so the final link merges M groups instead of N slices.
# Fewer slices keep the single-level link unchanged.
if [ "$CODE_SLICES" -gt 500 ]; then
    CODE_OBJS=$(find "$TREE" -maxdepth 1 -name 'x64c_code_*.o' -print | sort)
    CODE_OBJ_N=$(printf '%s\n' "$CODE_OBJS" | sed '/^$/d' | wc -l | tr -d ' ')
    [ "$CODE_OBJ_N" -eq "$CODE_SLICES" ] \
        || die "expected $CODE_SLICES code objects, found $CODE_OBJ_N under $TREE"
    GROUPS=$(( (CODE_SLICES + 63) / 64 ))
    printf 'c99: two-level link: %s slices -> %s groups\n' "$CODE_SLICES" "$GROUPS"

    merge_group() {
        idx=$1
        objects=$2
        out=$TREE/$(printf 'x64c_group_%03d.o' "$idx")
        rm -f "$out"
        # shellcheck disable=SC2086
        show_cmd "$CC" -r -nostdlib -fno-lto $LINK_FLAG -o "$out" $objects
        # shellcheck disable=SC2086
        if ! "$CC" -r -nostdlib -fno-lto $LINK_FLAG -o "$out" $objects \
                >"$LOGDIR/group-$idx.log" 2>&1; then
            cat "$LOGDIR/group-$idx.log" >&2
            return 1
        fi
        return 0
    }
    pending=
    pending_n=0
    idx=0
    for obj in $CODE_OBJS; do
        pending="$pending $obj"
        pending_n=$((pending_n + 1))
        if [ "$pending_n" -eq 64 ]; then
            idx=$((idx + 1))
            merge_group "$idx" "$pending" || die "partial link of group $idx failed"
            pending=
            pending_n=0
        fi
    done
    if [ "$pending_n" -gt 0 ]; then
        idx=$((idx + 1))
        merge_group "$idx" "$pending" || die "partial link of group $idx failed"
    fi
    TWO_LEVEL=1
fi

if [ "$TWO_LEVEL" -eq 1 ]; then
    # Group objects replace the individual code objects in the final link;
    # data, main and runtime objects stay as they are.
    final_objs=$(find "$TREE" -name '*.o' ! -name 'x64c_code_*.o' -print | sort)
else
    final_objs=$(find "$TREE" -name '*.o' -print | sort)
fi
[ -n "$final_objs" ] || die "no object files under $TREE after compiling"
# The support object defines the product's ELF entry (x64c_native_entry) and the
# x64_init_stack() the generated module binds to; every other definition is
# unique, so the link is an ordinary one and the order does not matter.
[ -f "$TREE/support/x64c_c99_support.o" ] \
    || die "missing $TREE/support/x64c_c99_support.o: it carries the process entry"
# -nostartfiles: the generated module defines the lifted @_start; glibc's
# Scrt1.o defines its own entry and would both collide with it and demand a
# main(). -no-pie: the slices are position-dependent machine-code transplant
# objects, exactly like the -no-pie native reference in tests/run.sh.
# -fno-lto: never let an inherited -flto turn the final link into LTO.
# shellcheck disable=SC2086
set -- $final_objs
show_cmd "$CC" "$@" -nostartfiles -no-pie -fno-lto $LINK_FLAG \
    -Wl,-e,x64c_native_entry -o "$OUTPUT"
if ! "$CC" "$@" -nostartfiles -no-pie -fno-lto $LINK_FLAG \
        -Wl,-e,x64c_native_entry -o "$OUTPUT" \
        >"$LOGDIR/link.log" 2>&1; then
    cat "$LOGDIR/link.log" >&2
    die "link failed: $CC <objects> -nostartfiles -no-pie -fno-lto -Wl,-e,x64c_native_entry -o $OUTPUT"
fi
if [ "$DO_TIME" -eq 1 ]; then
    T_LINK_NS=$(( $(now_ns) - T_LINK_START ))
fi

# --- 4. report --------------------------------------------------------------
if [ "$SINGLE" -eq 1 ]; then
    printf 'c99: %s code slices, %s data slices (single-file app.c)\n' \
        "$CODE_SLICES" "$DATA_SLICES"
else
    printf 'c99: %s code slices, %s data slices\n' "$CODE_SLICES" "$DATA_SLICES"
fi
if [ "$DO_TIME" -eq 1 ]; then
    T_ALL_NS=$(( $(now_ns) - T_ALL_START ))
    printf 'c99: time lift=%s translate=%s cc=%s link=%s total=%s (jobs=%s; %s code slices, %s data slices)\n' \
        "$(fmt_time "$T_LIFT_NS")" "$(fmt_time "$T_TRANSLATE_NS")" \
        "$(fmt_time "$T_CC_NS")" "$(fmt_time "$T_LINK_NS")" \
        "$(fmt_time "$T_ALL_NS")" "$JOBS" "$CODE_SLICES" "$DATA_SLICES"
    if [ "$HAVE_NS" -eq 0 ]; then
        printf 'c99: time precision 1 s (date +%%N unavailable)\n'
    fi
fi

if [ "$KEEP" -eq 0 ]; then
    find "$TREE" -name '*.o' -exec rm -f {} +
    rm -rf "$LOGDIR"
fi
rm -f "$ERRF"
printf 'c99.sh: built native executable %s\n' "$OUTPUT"
exit 0