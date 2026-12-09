#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/c99/big_guest.sh -- reproducible big-guest benchmark for --backend=c99.
#
# One command generates a synthetic guest with tests/c99/bench/gen_big_guest.py,
# builds it as a native static ELF (tests/run.sh's FIXTURE_FLAGS), lifts it to
# LLVM IR, translates it to the multi-file C99 tree through scripts/c99.sh,
# compiles/links it with the host cc, runs both binaries and compares stdout
# and exit status.  It also re-runs the translate step under `ulimit -v` to
# prove the peak virtual memory is bounded, and records the five --time stages
# plus the real slice counts and generated-C byte counts.
#
# The default size (1200 work functions) lifts to well over the whole-module
# translator's 32 MiB IR cap, so the script turns on docs/c99-design.md 6.4's
# streaming pass automatically (`--c99-stream`) and raises the per-TU include
# budget to the projected code-slice count.  Sizes that fit under the cap run
# both translators and `diff -r` the two trees, which is the byte-identity
# contract of 6.4.  The native reference is the oracle at every size and a
# checksum mismatch is a hard FAIL here, never a skip.
#
# The same Markdown report is printed to stdout and written to
# build/c99-bench/REPORT.md.  Build products stay under build/c99-bench/.
#
#   tests/c99/big_guest.sh --sizes 40
#   tests/c99/big_guest.sh --sizes 100,400,1200 --seed 1
#   tests/c99/big_guest.sh --functions 1200
#   tests/c99/big_guest.sh --functions 1200 --c99-stream --c99-max-includes 512
#
# Exit codes: 0 all requested sizes reached the differential; 3 the C99
# backend is not available in this checkout (generation/lift/slice-estimate
# still ran and are reported honestly); 1 a real tool/build/lift failure or a
# differential mismatch; 2 usage.
set -eu

cd "$(dirname "$0")/../.." || exit 1

ROOT=$PWD
GCC=${GCC:-gcc}
CC=${CC:-cc}
PYTHON=${PYTHON:-python3}
X64LANG=$ROOT/build/x64lang
GEN=$ROOT/tests/c99/bench/gen_big_guest.py
C99=$ROOT/scripts/c99.sh
WORK=$ROOT/build/c99-bench

# The whole-module translator refuses IR text above this many bytes
# (src/x64/c99/parse.c6 IR_FILE_MAX); above it only --c99-stream can run.
IR_CAP=33554432

# Verbatim from tests/run.sh (FIXTURE_FLAGS, lines 161-162): the native
# reference must be built exactly like the M1/M2 fixtures.
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

SIZES=1200
SEED=1
JOBS=
MEM_MB=4096
DO_MEM=1
KEEP=0
# auto: stream exactly when the lifted IR is above IR_CAP. 1/0 force it.
STREAM=auto
MAXINCL=
OPT=auto
TAB=$(printf '\t')
ROWS=
REPORT=
ULIMIT_OK=0

say() { printf '\n== %s\n' "$*" >&2; }
die() { printf 'big_guest.sh: %s\n' "$*" >&2; exit 1; }
note() { printf 'big_guest.sh: %s\n' "$*" >&2; }

usage() {
    cat >&2 <<'USAGE'
usage: tests/c99/big_guest.sh [--sizes N[,N...]] [--functions N] [--seed S]
                              [--jobs N] [--mem-limit MiB] [--no-mem-probe]
                              [--c99-stream|--no-c99-stream]
                              [--c99-max-includes N] [--opt auto|O0|O1|O2]
                              [--keep] [--work DIR]

  --sizes LIST      comma-separated work-function counts (default 1200);
                    each size is a full generate -> gcc -> lift -> c99 run
  --functions N     alias for --sizes N
  --seed S          generator seed (default 1; fixed seed is byte-identical)
  --jobs N          parallel cc jobs (default: nproc, else 1)
  --mem-limit MiB   ulimit -v cap for the extra translate run (default 4096)
  --no-mem-probe    skip the extra ulimit -v translate run
  --c99-stream      pass --c99-stream to scripts/c99.sh (default auto: on
                    exactly when the lifted IR is above the 32 MiB cap)
  --no-c99-stream   force the whole-module translator (fails above the cap)
  --c99-max-includes N
                    per-TU prototype-header budget passed to scripts/c99.sh
                    (default when streaming: projected code slices + 8, min 64)
  --opt LEVEL       optimization level passed to scripts/c99.sh (default auto;
                    O0 is the practical choice for the largest sizes)
  --keep            keep the per-size trees/objects and the mem-probe tree
  --work DIR        artifact root (default build/c99-bench)

Exit: 0 measured + differential ok; 3 --backend=c99 unavailable (partial
report still written); 1 real failure or checksum mismatch; 2 usage.
USAGE
}

case $(date +%N 2>/dev/null || printf N) in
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

while [ $# -gt 0 ]; do
    case $1 in
    --sizes)
        [ $# -ge 2 ] || { usage; exit 2; }
        SIZES=$2
        shift 2
        ;;
    --functions)
        [ $# -ge 2 ] || { usage; exit 2; }
        SIZES=$2
        shift 2
        ;;
    --seed)
        [ $# -ge 2 ] || { usage; exit 2; }
        SEED=$2
        shift 2
        ;;
    --jobs)
        [ $# -ge 2 ] || { usage; exit 2; }
        JOBS=$2
        shift 2
        ;;
    --mem-limit)
        [ $# -ge 2 ] || { usage; exit 2; }
        MEM_MB=$2
        shift 2
        ;;
    --no-mem-probe)
        DO_MEM=0
        shift
        ;;
    --c99-stream)
        STREAM=1
        shift
        ;;
    --no-c99-stream)
        STREAM=0
        shift
        ;;
    --c99-max-includes)
        [ $# -ge 2 ] || { usage; exit 2; }
        MAXINCL=$2
        shift 2
        ;;
    --opt)
        [ $# -ge 2 ] || { usage; exit 2; }
        OPT=$2
        shift 2
        ;;
    --keep)
        KEEP=1
        shift
        ;;
    --work)
        [ $# -ge 2 ] || { usage; exit 2; }
        WORK=$2
        shift 2
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        usage
        exit 2
        ;;
    esac
done

case $SEED in
''|*[!0-9-]*) die "--seed must be an integer, got '$SEED'" ;;
esac
case $MEM_MB in
''|*[!0-9]*) die "--mem-limit must be a positive decimal MiB count" ;;
esac
[ "$MEM_MB" -gt 0 ] || die "--mem-limit must be at least 1 MiB"
case $JOBS in
'') ;;
*[!0-9]*) die "--jobs must be a positive decimal number, got '$JOBS'" ;;
esac
if [ -n "$JOBS" ] && [ "$JOBS" -lt 1 ]; then
    die "--jobs must be at least 1"
fi
case $MAXINCL in
'') ;;
*[!0-9]*) die "--c99-max-includes must be a positive decimal number, got '$MAXINCL'" ;;
*) [ "$MAXINCL" -ge 1 ] || die "--c99-max-includes must be at least 1" ;;
esac
case $OPT in
auto|O0|O1|O2) ;;
*) die "--opt must be auto, O0, O1 or O2, got '$OPT'" ;;
esac

# Normalise and validate the size list, sort ascending, and drop duplicates.
SIZE_LIST=
OLDIFS=$IFS
IFS=,
for n in $SIZES; do
    case $n in
    ''|*[!0-9]*) die "--sizes entries must be positive integers, got '$n'" ;;
    esac
    [ "$n" -ge 1 ] || die "--sizes entries must be at least 1"
    SIZE_LIST="$SIZE_LIST $n"
done
IFS=$OLDIFS
SIZE_LIST=$(printf '%s\n' $SIZE_LIST | sort -n | awk '!seen[$0]++' | tr '\n' ' ')
[ -n "$SIZE_LIST" ] || die "--sizes is empty"

for tool in "$GCC" "$PYTHON" "$CC"; do
    command -v "$tool" >/dev/null 2>&1 \
        || die "missing tool: $tool (gcc, python3 and cc are required)"
done
command -v awk >/dev/null 2>&1 || die "missing tool: awk"
command -v sed >/dev/null 2>&1 || die "missing tool: sed"
command -v sort >/dev/null 2>&1 || die "missing tool: sort"
command -v cmp >/dev/null 2>&1 || die "missing tool: cmp"
command -v diff >/dev/null 2>&1 || die "missing tool: diff"
[ -x "$X64LANG" ] || die "missing $X64LANG; run ./build.sh first"
[ -f "$GEN" ] || die "missing generator: $GEN"
[ -r "$C99" ] || die "missing $C99"

if [ -z "$JOBS" ]; then
    if command -v nproc >/dev/null 2>&1; then
        JOBS=$(nproc 2>/dev/null || printf '1')
        case $JOBS in
        ''|*[!0-9]*) JOBS=1 ;;
        esac
        [ "$JOBS" -gt 0 ] || JOBS=1
    else
        JOBS=1
        note "nproc not found; --jobs defaults to 1"
    fi
fi

if ( ulimit -v "$((MEM_MB * 1024))" ) 2>/dev/null; then
    ULIMIT_OK=1
else
    ULIMIT_OK=0
fi

mkdir -p "$WORK"
ROWS=$WORK/.rows.$$
REPORT=$WORK/REPORT.md
: > "$ROWS"
cleanup() {
    status=$?
    trap - EXIT HUP INT TERM
    rm -f "$ROWS"
    exit "$status"
}
trap cleanup EXIT HUP INT TERM

# Slice census from an .ll file.  The translator packs functions in IR order
# under max_funcs_per_file=24 / max_ops_per_file=1500 and never splits one
# function (a function over budget gets its own over-budget slice), so the
# projected code-slice count is a greedy pack over the define bodies.  Prints:
#   functions<TAB>instructions<TAB>max_fn_ops<TAB>projected_slices
ir_stats() {
    awk '
    BEGIN { files = 1; curf = 0; curops = 0; have = 0; totalf = 0; totalops = 0; maxops = 0 }
    /^define / { if (have) emit(); have = 1; ops = 0; next }
    /^}/ { if (have) { emit(); have = 0 } ; next }
    { if (have && /^  /) ops++ }
    function emit(  n) {
        n = ops
        totalf++
        totalops += n
        if (n > maxops) maxops = n
        if (curf > 0 && (curf + 1 > 24 || curops + n > 1500)) {
            files++
            curf = 0
            curops = 0
        }
        curf++
        curops += n
    }
    END {
        if (have) emit()
        printf "%d\t%d\t%d\t%d\n", totalf, totalops, maxops, files
    }' "$1"
}

# Sum of every *.c byte in a generated tree (the generated C source total).
tree_c_bytes() {
    find "$1" -maxdepth 1 -name '*.c' -type f -exec cat {} + 2>/dev/null | wc -c | tr -d ' '
}

# Count of code/data slices in a generated tree.
tree_slices() {
    find "$1" -maxdepth 1 -name "x64c_code_*.c" -print 2>/dev/null | wc -l | tr -d ' '
}

tree_data_slices() {
    find "$1" -maxdepth 1 -name "x64c_data_*.c" -print 2>/dev/null | wc -l | tr -d ' '
}

# Run one size.  Every observable value is appended as one TSV row; failures
# do not abort the other sizes but are recorded with a status.
run_size() {
    N=$1
    DIR=$WORK/n$N
    rm -rf "$DIR"
    mkdir -p "$DIR"

    say "n=$N: generating big.c (seed $SEED)"
    BIG_C_BYTES=-
    if ! "$PYTHON" "$GEN" --functions "$N" --seed "$SEED" -o "$DIR/big.c" \
            >"$DIR/gen.stdout" 2>"$DIR/gen.log"; then
        note "n=$N: generator failed (see $DIR/gen.log)"
        printf '%s\t%s\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\tgenfail\n' \
            "$N" "$BIG_C_BYTES" >> "$ROWS"
        return 0
    fi
    BIG_C_BYTES=$(wc -c < "$DIR/big.c" | tr -d ' ')

    say "n=$N: gcc $FIXTURE_FLAGS"
    if ! "$GCC" $FIXTURE_FLAGS "$DIR/big.c" -o "$DIR/big.elf" \
            >"$DIR/gcc.log" 2>&1; then
        note "n=$N: gcc failed (see $DIR/gcc.log)"
        printf '%s\t%s\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\tgccfail\n' \
            "$N" "$BIG_C_BYTES" >> "$ROWS"
        return 0
    fi
    ELF_BYTES=$(wc -c < "$DIR/big.elf" | tr -d ' ')

    set +e
    "$DIR/big.elf" >"$DIR/native.out" 2>"$DIR/native.err"
    NATIVE_RC=$?
    set -e

    say "n=$N: x64lang --backend=ir"
    T0=$(now_ns)
    if ! "$X64LANG" --backend=ir "$DIR/big.elf" -o "$DIR/big.ll" \
            >"$DIR/lift.log" 2>&1; then
        note "n=$N: lift failed (see $DIR/lift.log)"
        printf '%s\t%s\t%s\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\tliftfail\n' \
            "$N" "$BIG_C_BYTES" "$ELF_BYTES" >> "$ROWS"
        return 0
    fi
    T1=$(now_ns)
    LIFT_S=$(fmt_time $((T1 - T0)))
    IR_BYTES=$(wc -c < "$DIR/big.ll" | tr -d ' ')

    STATS=$(ir_stats "$DIR/big.ll")
    IR_FUNCS=$(printf '%s\n' "$STATS" | cut -f1)
    IR_OPS=$(printf '%s\n' "$STATS" | cut -f2)
    MAX_FN_OPS=$(printf '%s\n' "$STATS" | cut -f3)
    EST_SLICES=$(printf '%s\n' "$STATS" | cut -f4)
    note "n=$N: IR $IR_BYTES bytes, $IR_FUNCS functions, $IR_OPS instructions," \
         "$EST_SLICES projected code slices (max function $MAX_FN_OPS ops)"

    # docs/c99-design.md 6.4: above the whole-module 32 MiB cap the streaming
    # pass is the only translator that can run, and its per-TU include budget
    # has to cover the slices x64c_main.c calls directly.  Both are decided
    # here, before the translator is invoked, from the measured IR size.
    USE_STREAM=0
    case $STREAM in
    1) USE_STREAM=1 ;;
    0) USE_STREAM=0 ;;
    auto) if [ "$IR_BYTES" -gt "$IR_CAP" ]; then USE_STREAM=1; fi ;;
    esac
    INC=
    if [ "$USE_STREAM" -eq 1 ]; then
        if [ -n "$MAXINCL" ]; then
            INC=$MAXINCL
        else
            INC=$((EST_SLICES + 8))
            [ "$INC" -ge 64 ] || INC=64
        fi
        note "n=$N: IR is $IR_BYTES bytes; using --c99-stream" \
             "--c99-max-includes $INC"
    fi

    # scripts/c99.sh --time lifts an ELF to .c99/timed.ll and then hands that
    # .ll to the translator.  The c99 backend currently accepts ELF input only
    # (it rejects .ll with "not an ELF file"), so an ELF-name .ll symlink makes
    # the script skip its own lift and lets c99 read the real ELF directly.
    # lift is measured independently above; translate/cc/link come from the
    # script's --time line.  This is a workaround for the script/backend
    # mismatch, not a change to the measured pipeline.
    ln -sf big.elf "$DIR/big.elf.ll"

    say "n=$N: scripts/c99.sh --time --jobs $JOBS --opt $OPT"
    C99_RC=0
    set +e
    set -- "$DIR/big.elf.ll" "$DIR/big" --time --jobs "$JOBS" --cc "$CC" \
        --opt "$OPT"
    if [ "$USE_STREAM" -eq 1 ]; then
        set -- "$@" --c99-stream --c99-max-includes "$INC"
    fi
    "$C99" "$@" >"$DIR/c99.log" 2>&1
    C99_RC=$?
    set -e

    CODE_SLICES=-
    DATA_SLICES=-
    GEN_C_BYTES=-
    LIFT2_S=-
    TRANSLATE_S=-
    CC_S=-
    LINK_S=-
    TOTAL_S=-
    PRODUCT_BYTES=-
    RUN=-
    MEM=NA
    STATUS=ok
    TREE_DIFF=

    if [ "$C99_RC" -eq 0 ]; then
        CODE_SLICES=$(tree_slices "$DIR/big.d")
        DATA_SLICES=$(tree_data_slices "$DIR/big.d")
        GEN_C_BYTES=$(tree_c_bytes "$DIR/big.d")
        TIME_LINE=$(grep '^c99: time lift=' "$DIR/c99.log" | tail -1)
        set -- $(printf '%s\n' "$TIME_LINE" | sed -n \
            's/^c99: time lift=\([0-9.]*\) translate=\([0-9.]*\) cc=\([0-9.]*\) link=\([0-9.]*\) total=\([0-9.]*\).*/\1 \2 \3 \4 \5/p')
        if [ $# -eq 5 ]; then
            # $1 is 0.000 because the symlink path skips scripts/c99.sh's own
            # lift; keep the independently measured LIFT_S instead.
            TRANSLATE_S=$2
            CC_S=$3
            LINK_S=$4
            TOTAL_S=$5
        fi
        PRODUCT_BYTES=$(wc -c < "$DIR/big" | tr -d ' ')
        set +e
        "$DIR/big" >"$DIR/product.out" 2>"$DIR/product.err"
        PRODUCT_RC=$?
        set -e
        # The differential is the point of this benchmark: the native reference
        # and the C99 product must agree byte for byte and on the exit status.
        # A mismatch is a hard FAIL (the script exits 1); it is never skipped.
        if [ "$NATIVE_RC" -eq "$PRODUCT_RC" ] && cmp -s "$DIR/native.out" "$DIR/product.out"; then
            RUN="OK (rc=$NATIVE_RC)"
        else
            RUN="MISMATCH (native rc=$NATIVE_RC, c99 rc=$PRODUCT_RC)"
            STATUS=mismatch
            note "n=$N: DIFFERENTIAL MISMATCH -- the C99 product disagrees with"
            note "  the native reference. This is a FAIL, not a skip."
            note "  native : $(head -c 400 "$DIR/native.out" 2>/dev/null || :)"
            note "  product: $(head -c 400 "$DIR/product.out" 2>/dev/null || :)"
        fi
        printf 'ok n=%s: c99 rc=0, %s code slices, %s data slices, %s C bytes\n' \
            "$N" "$CODE_SLICES" "$DATA_SLICES" "$GEN_C_BYTES" >&2

        # docs/c99-design.md 6.4 promises the streamed and whole-module trees
        # are byte identical.  When the IR also fits the whole-module cap, run
        # that translator on the same input and prove it with diff -r.  Above
        # the cap the whole-module oracle cannot run; the native reference is
        # then the only oracle (checked above).
        if [ "$USE_STREAM" -eq 1 ] && [ "$IR_BYTES" -le "$IR_CAP" ]; then
            say "n=$N: dual-path equivalence (whole-module vs --c99-stream)"
            set -- "$DIR/big.elf.ll" "$DIR/whole" --jobs "$JOBS" --cc "$CC" \
                --opt "$OPT" --c99-max-includes "$INC"
            set +e
            "$C99" "$@" >"$DIR/whole.log" 2>&1
            WHOLE_RC=$?
            set -e
            if [ "$WHOLE_RC" -eq 0 ] \
                    && diff -r "$DIR/whole.d" "$DIR/big.d" >"$DIR/whole.diff" 2>&1; then
                TREE_DIFF=identical
                note "n=$N: whole-module and streaming trees are byte identical"
            else
                TREE_DIFF=DIFFERS
                STATUS=mismatch
                note "n=$N: DIFFERENTIAL MISMATCH -- the whole-module and"
                note "  --c99-stream trees differ (see $DIR/whole.diff)."
                head -20 "$DIR/whole.diff" >&2 2>/dev/null || :
            fi
            RUN="$RUN; whole-tree $TREE_DIFF"
            if [ "$KEEP" -eq 0 ]; then
                rm -rf "$DIR/whole" "$DIR/whole.d"
            fi
        fi
    else
        if grep -q -e 'does not recognise --backend=c99' \
                -e 'C99 translator is not implemented' \
                -e 'C99 support layer is not implemented' \
                "$DIR/c99.log" 2>/dev/null; then
            STATUS=unavailable
            note "n=$N: --backend=c99 unavailable in this checkout" \
                 "(scripts/c99.sh exit $C99_RC); translate/cc/link honestly not measured"
        else
            STATUS=fail
            note "n=$N: scripts/c99.sh failed with exit $C99_RC (see $DIR/c99.log)"
            if [ "$IR_BYTES" -gt "$IR_CAP" ] && [ "$USE_STREAM" -eq 0 ]; then
                note "n=$N: the IR is above the 32 MiB whole-module cap;" \
                     "retry with --c99-stream"
            fi
        fi
    fi

    # --- peak-memory probe: rerun only the translate step under ulimit -v ----
    if [ "$DO_MEM" -eq 1 ] && [ "$STATUS" = ok ]; then
        if [ "$ULIMIT_OK" -eq 0 ]; then
            MEM="SKIP (ulimit -v unsupported by /bin/sh)"
        else
            say "n=$N: translate under ulimit -v $MEM_MB MiB"
            PROBE=$DIR/memprobe.d
            rm -rf "$PROBE"
            KB=$((MEM_MB * 1024))
            if [ ! -r "/proc/$$/status" ]; then
                # No /proc: run it in the foreground, the ulimit is still the
                # actual assertion.  Only the informational VmHWM is lost.
                set +e
                (
                    ulimit -v "$KB" 2>/dev/null || exit 125
                    if [ "$USE_STREAM" -eq 1 ]; then
                        exec "$X64LANG" "$DIR/big.elf.ll" --backend=c99 \
                            --c99-stream --c99-max-includes "$INC" -o "$PROBE/"
                    fi
                    exec "$X64LANG" "$DIR/big.elf.ll" --backend=c99 -o "$PROBE/"
                ) >"$DIR/memprobe.log" 2>&1
                PROBE_RC=$?
                PEAK_KB=0
                set -e
            else
                set +e
                (
                    ulimit -v "$KB" 2>/dev/null || exit 125
                    if [ "$USE_STREAM" -eq 1 ]; then
                        exec "$X64LANG" "$DIR/big.elf.ll" --backend=c99 \
                            --c99-stream --c99-max-includes "$INC" -o "$PROBE/"
                    fi
                    exec "$X64LANG" "$DIR/big.elf.ll" --backend=c99 -o "$PROBE/"
                ) >"$DIR/memprobe.log" 2>&1 &
                PROBE_PID=$!
                PEAK_KB=0
                # A finished child stays as a zombie until `wait`, so kill -0
                # would spin forever.  Break on State: Z (or a vanished proc
                # entry) instead.
                while :; do
                    STATE=$(sed -n 's/^State:[[:space:]]*\([A-Z]\).*/\1/p' \
                        "/proc/$PROBE_PID/status" 2>/dev/null || :)
                    [ "$STATE" = Z ] && break
                    [ -z "$STATE" ] && break
                    HWM=$(sed -n 's/^VmHWM:[[:space:]]*\([0-9][0-9]*\).*/\1/p' \
                        "/proc/$PROBE_PID/status" 2>/dev/null || :)
                    case $HWM in
                    ''|*[!0-9]*) ;;
                    *) [ "$HWM" -gt "$PEAK_KB" ] && PEAK_KB=$HWM ;;
                    esac
                    sleep 0.05 2>/dev/null || sleep 1
                done
                wait "$PROBE_PID"
                PROBE_RC=$?
                set -e
            fi
            if [ "$PROBE_RC" -eq 0 ]; then
                MEM="PASS (<= $MEM_MB MiB"
                if [ "$PEAK_KB" -gt 0 ]; then
                    MEM="$MEM, VmHWM $((PEAK_KB / 1024)) MiB)"
                else
                    MEM="$MEM)"
                fi
                if [ "$KEEP" -eq 0 ]; then rm -rf "$PROBE"; fi
            elif [ "$PROBE_RC" -eq 125 ]; then
                MEM="SKIP (ulimit -v unsupported by /bin/sh)"
            elif [ "$PROBE_RC" -gt 128 ]; then
                MEM="FAIL (killed signal $((PROBE_RC - 128)) under $MEM_MB MiB)"
                STATUS=mismatch
            else
                MEM="FAIL (rc=$PROBE_RC under $MEM_MB MiB)"
                STATUS=mismatch
            fi
        fi
    fi

    # The standalone lift we did above is a real measurement even when the
    # C99 translator is unavailable; prefer scripts/c99.sh's number when it has
    # one (it may include a different input path), otherwise show ours.
    if [ "$LIFT2_S" = "-" ]; then LIFT2_S=$LIFT_S; fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$N" "$BIG_C_BYTES" "$ELF_BYTES" "$IR_BYTES" "$IR_FUNCS" "$IR_OPS" \
        "$EST_SLICES" "$CODE_SLICES" "$DATA_SLICES" "$GEN_C_BYTES" \
        "$LIFT2_S" "$TRANSLATE_S" "$CC_S" "$LINK_S" "$TOTAL_S" \
        "$PRODUCT_BYTES" "$RUN" "$MEM" "$STATUS" >> "$ROWS"
    note "n=$N: status=$STATUS (native run rc=$NATIVE_RC: $(head -c 120 "$DIR/native.out" 2>/dev/null || :))"
}

for n in $SIZE_LIST; do
    run_size "$n"
done

# --- report -----------------------------------------------------------------
{
    printf '# C99 大 guest 基准报告\n\n'
    printf -- '- 生成时间（UTC）：%s\n' "$(date -u '+%Y-%m-%d %H:%M:%S')"
    printf -- '- 主机：%s，jobs=%s，seed=%s\n' "$(uname -sm)" "$JOBS" "$SEED"
    printf -- '- 生成器：`tests/c99/bench/gen_big_guest.py`（固定 seed 逐字节可复现）\n'
    printf -- '- 流程：gcc `FIXTURE_FLAGS` → `build/x64lang --backend=ir`（独立测 lift）→ `scripts/c99.sh --time --jobs %s --opt %s`（IR 超过 32 MiB 上限时自动加 `--c99-stream`）→ 运行差分 → `ulimit -v %s MiB` 重跑 translate\n' "$JOBS" "$OPT" "$MEM_MB"
    printf -- '- 说明：`scripts/c99.sh --time` 的 ELF 路径会先生成 `.c99/timed.ll`，而当前 c99 后端只接受 ELF 输入；本脚本把 `big.elf.ll`（指向 ELF 的软链接）交给它，脚本会跳过自己的 lift，translate/cc/link 仍走官方路径。IR 超过 32 MiB 时只有流式两遍翻译能跑，脚本按 `IR_FILE_MAX` 自动开启；`运行差分` 列的 `whole-tree identical` 是流式与整模块两棵树 `diff -r` 的结论。\n'
    printf -- '- 产物根目录：`build/c99-bench/n<函数数>/`\n\n'
    printf '## 实测表\n\n'
    printf '| 函数数 | big.c 字节 | 原生 ELF 字节 | IR MiB | IR 函数 | IR 条数 | 代码分片 | 数据分片 | 生成 C 字节 | lift s | translate s | cc s | link s | total s | 产物字节 | 运行差分 | 内存探针 |\n'
    printf '| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |\n'
    awk -F "$TAB" '{
        ir_mib = ($4 == "-" || $4 == "") ? "-" : sprintf("%.2f", $4 / 1048576.0)
        printf "| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", \
            $1, $2, $3, ir_mib, $5, $6, $8 == "-" ? $7 " (est.)" : $8, \
            $9, $10, $11, $12, $13, $14, $15, $16, $17, $18
    }' "$ROWS"
    printf '\n说明：`代码分片` 带 `(est.)` 时该档 `--backend=c99` 不可用，括号里是按 §6.4 的\n'
    printf '`max_ops_per_file=1500` / `max_funcs_per_file=24`（函数不切开，超预算的函数自成一\n'
    printf '片）从 IR 函数体统计出的预计片数，不是实测值。`IR 条数` 是缩进指令行的近似计数；\n'
    printf '`big.c 字节` 是生成器输出的合成 guest 源码大小，`生成 C 字节` 是译器产出的 `*.c`\n'
    printf '总字节（不含运行库）。`内存探针` 为 `NA` 表示 translate 没有成功（`--backend=c99`\n'
    printf '不可用，或内存探针未运行），不是 SKIP；若 `ulimit -v` 本身不可设置，该列会明确写 `SKIP`。\n\n'
    printf '## 900 MB 外推\n\n'
    awk -F "$TAB" '
    BEGIN { bestn = 0; rn = 0; sn = 0; ln = 0; tr = -1; cc = -1; lift = -1; real = 0 }
    $4 != "-" && $4 + 0 > 0 && $1 + 0 >= bestn {
        bestn = $1 + 0; ir = $4 + 0; est = $7 + 0; n0 = $1 + 0
    }
    $8 != "-" && $8 + 0 > 0 && $1 + 0 >= rn {
        rn = $1 + 0; real = $8 + 0
    }
    ($12 != "-" && $12 + 0 > 0) && $1 + 0 >= sn {
        sn = $1 + 0; tr = $12 + 0
        cc = ($13 != "-" && $13 + 0 > 0) ? $13 + 0 : -1
    }
    $11 != "-" && $11 + 0 >= 0 && $1 + 0 >= ln {
        ln = $1 + 0; lift = $11 + 0
    }
    END {
        if (bestn <= 0 || ir <= 0) {
            print "没有可用的 IR 测量值，无法外推。"
            exit
        }
        b = ir / n0
        target = 900.0 * 1024 * 1024
        n900 = int((target + b - 1) / b)
        slices = (rn > 0 && real > 0) ? real : est
        slice_n = (rn > 0 && real > 0) ? rn : n0
        s = slices / slice_n
        printf "锚点：IR 取最大可测档 N0=%d；阶段耗时取最大真实 translate 档 Ns=%d；切片取最大真实分片档 Nr=%d。\n\n", n0, sn, slice_n
        printf "- `IR(N) ≈ N × b`，b = IR0/N0 = %.1f 字节/函数；900 MiB（%d 字节）需要 `N_900 = ceil(900 MiB / b) = %d` 个同分布函数。\n", b, target, n900
        printf "- `code_slices(N) ≈ N × s`，s = %.3f 片/函数（本生成器每个函数超过 1500 IR 条预算，故约一函数一片；真实小函数会按 24 个/片打包）。900 MiB 时约 %d 片。\n", s, int(n900 * s + 0.5)
        if (sn > 0 && tr >= 0) {
            printf "- `T_translate(N) ≈ T_translate(Ns) × N/Ns`；Ns=%d 实测 %.3f s，900 MiB 约 %.1f s（%.1f 分钟）。\n", sn, tr, tr * n900 / sn, tr * n900 / sn / 60
        } else {
            printf "- `T_translate(N) ≈ T_translate(Ns) × N/Ns`；本 checkout 没有成功的 translate 样本，公式待 backend 就绪后代入；IR 大小外推仍然成立。\n"
        }
        if (sn > 0 && cc >= 0) {
            printf "- `T_cc(N) ≈ T_cc(Ns) × N/Ns`（`--jobs` 不变、片数线性增长）；Ns=%d 实测 %.3f s，900 MiB 约 %.1f s（%.1f 分钟）。\n", sn, cc, cc * n900 / sn, cc * n900 / sn / 60
        } else {
            printf "- `T_cc(N) ≈ T_cc(Ns) × N/Ns`（`--jobs` 不变、片数线性增长）；本 checkout 没有成功的 cc 样本，公式待就绪后代入。\n"
        }
        if (ln > 0 && lift >= 0) {
            printf "- `lift(N) ≈ lift(Nl) × N/Nl`；Nl=%d 实测 %.3f s，900 MiB 约 %.1f s。\n", ln, lift, lift * n900 / ln
        }
        printf "\n假设与边界：\n\n"
        printf "1. 合成函数的语句混合（整数 ALU、循环、少量 SSE、互调）按 `(seed, 函数下标)` 固定，\n"
        printf "   生成 N 个函数是生成 N+1 个的前缀；按函数数线性外推是本文的核心假设。\n"
        printf "2. IR 字节数是文本大小，不等于 translate 的峰值内存；内存上限由 §6.4 的流式两遍\n"
        printf "   保证（本报告的 `ulimit -v` 列是对该保证的直接探针）。\n"
        printf "3. `cc` 的墙钟按总工作量/jobs 估算；片数超过 500 时 `scripts/c99.sh` 走两级链接，\n"
        printf "   链接项按 §6.3 的实测仍是毫秒级。\n"
        printf "4. 900 MB 级默认优化级应为 `auto`→`-O0`（§6.4）；本表按 `--opt %s` 测。\n", "'"$OPT"'"
        printf "5. 真实 guest 的函数大小分布与本生成器不同：本生成器每函数约 40–80 条 C 语句，\n"
        printf "   提升后普遍超过 1500 IR 条，因此是“大函数”上界；真实 busybox 级 guest 的函数更小，\n"
        printf "   分片会更少、单片 cc 更便宜，但总 IR 与总 C 字节仍按总量线性增长。\n"
    }' "$ROWS"
    printf '\n## 复跑与状态\n\n'
    printf '```sh\n'
    printf 'sh -n tests/c99/big_guest.sh\n'
    printf 'python3 tests/c99/bench/gen_big_guest.py --functions 20 --seed 1 -o /tmp/big.c\n'
    printf 'tests/c99/big_guest.sh --sizes %s\n' "$(printf '%s' "$SIZE_LIST" | sed 's/ *$//' | tr ' ' ',')"
    printf '```\n\n'
    awk -F "$TAB" '{ printf "- n=%s: status=%s; %s\n", $1, $19, ($8 == "-" ? "code slices " $7 " (est.)" : "code slices " $8 ", data slices " $9) }' "$ROWS"
    printf '\n各档日志末尾（失败时用于诚实说明）：\n\n'
    for n in $SIZE_LIST; do
        d=$WORK/n$n
        printf -- '- n=%s: `%s`\n' "$n" "$d"
        if [ -f "$d/c99.log" ] && grep -qv '^$' "$d/c99.log" 2>/dev/null; then
            printf '```\n'
            tail -8 "$d/c99.log" 2>/dev/null || :
            printf '```\n'
        fi
    done
    printf '\n## 文件\n\n'
    printf -- '- `tests/c99/bench/gen_big_guest.py` — 合成 guest 生成器（本报告全部输入）\n'
    printf -- '- `tests/c99/big_guest.sh` — 本脚本；产物在 `build/c99-bench/`，不提交大文件\n'
} > "$REPORT"

# The report is the stdout contract: exactly the same bytes go to the file.
cat "$REPORT"

# Exit status: any hard failure wins; otherwise unavailable is exit 3.
FINAL=0
while IFS="$TAB" read -r n bigc elf ir irf irops est code data genc l1 tr cc link total prod run mem status; do
    case $status in
    ok) ;;
    unavailable) if [ "$FINAL" -eq 0 ]; then FINAL=3; fi ;;
    *) FINAL=1 ;;
    esac
done < "$ROWS"
if [ "$FINAL" -eq 1 ]; then
    printf 'big_guest.sh: FAIL: at least one size did not reach the differential' >&2
    printf ' (see the 运行差分 column and the per-size logs)\n' >&2
fi
exit "$FINAL"