#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_cache.sh -- M3-6: the on-disk lift cache (docs/m3-design.md 7.2-7.7).
#
# The CLI half of the lift-cache card. Every leg is offline and deterministic:
#
#   miss      a fresh --cache-dir lifts normally, prints cache=miss and writes
#             <cacheDir>/lift/<key>.ll plus <key>.manifest with the exact
#             x64lang-lift-cache 1 field order;
#   hit       a second run reads the entry, prints cache=hit, does not lift and
#             writes byte-identical IR; --dump-ir streams the same bytes;
#   key       the key is sha256 of the canonical 7.4 text built from each
#             module's build-id (or its file sha256); a second main program, a
#             flipped --lift-all and --soft-mmu each address a distinct entry;
#   corrupt   truncated/modified IR, modified key/ir_sha256, a short or missing
#             manifest, a directory and a symlink are all cache=corrupt and are
#             re-lifted, never used as-is; the entry is rebuilt after repair;
#   off       --no-cache never reads, writes or deletes and adds no cache=
#             field; --stats without the cache keeps the byte-exact M2 shape;
#   warn      a cache write failure warns once and still exits 0 with valid IR.
#
# The documented invocation `flock $LOCK tests/m3_cache.sh` keeps its fd open
# across exec, so an inherited lock is detected and calls run directly.
#
#   ./tests/m3_cache.sh      # exit 0 and "PASS: m3 cache"
#
# tools can be overridden: C6C=... GCC=... LOCK=...
set -u
cd "$(dirname "$0")/.." || exit 1

ROOT=$(pwd)
C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
GCC=${GCC:-gcc}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
BUILD=build
WORK=$BUILD/m3-cache
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 cache"
        exit 1
    fi
    printf '%d ok\n' "$OKS"
    echo "PASS: m3 cache"
    exit 0
}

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

[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)" >&2; exit 1; }
command -v "$GCC" >/dev/null 2>&1 || { echo "missing gcc (set GCC=...)" >&2; exit 1; }
command -v sha256sum >/dev/null 2>&1 || { echo "missing sha256sum" >&2; exit 1; }
command -v readelf >/dev/null 2>&1 || { echo "missing readelf" >&2; exit 1; }
mkdir -p "$WORK" "$WORK/out"

say "building x64lang"
if lock ./build.sh >"$WORK/build.log" 2>&1; then
    ok "$(tail -1 "$WORK/build.log")"
else
    bad "build.sh failed"
    tail -20 "$WORK/build.log"
    finish
fi
X64LANG=./$BUILD/x64lang

# ---------------------------------------------------------------------------
# Fixtures: main_add + libadd, and a second main program whose _start calls
# sub(). The flags are docs/m2-design.md 11.2's.
# ---------------------------------------------------------------------------
say "building the M2 fixtures"
FIX=$WORK/fix
rm -rf "$FIX"
mkdir -p "$FIX"
DSO_FLAGS="-shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs"
MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs"
MAIN_FLAGS="$MAIN_FLAGS -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,\$ORIGIN"
MAIN_FLAGS="$MAIN_FLAGS -L$FIX"
lock "$GCC" $DSO_FLAGS "tests/fixtures/m2/libadd.c" \
    "-Wl,-soname,libadd.so" -o "$FIX/libadd.so" >"$WORK/gcc-dso.log" 2>&1
dso_rc=$?
lock "$GCC" $MAIN_FLAGS "tests/fixtures/m2/main_add.c" \
    "-Wl,--emit-relocs" "-ladd" -o "$FIX/main_add" >"$WORK/gcc-main.log" 2>&1
main_rc=$?
lock "$GCC" $MAIN_FLAGS "-Dadd=sub" "tests/fixtures/m2/main_add.c" \
    "-ladd" -o "$FIX/main_sub" >"$WORK/gcc-sub.log" 2>&1
sub_rc=$?
if [ "$dso_rc" -eq 0 ] && [ "$main_rc" -eq 0 ] && [ "$sub_rc" -eq 0 ]; then
    ok "gcc built libadd.so, main_add and main_sub"
else
    bad "cannot build the cache fixtures"
    tail -5 "$WORK/gcc-dso.log" "$WORK/gcc-main.log" "$WORK/gcc-sub.log"
    finish
fi
MAIN=$FIX/main_add
MAIN_SUB=$FIX/main_sub
LIB=$FIX/libadd.so

# The lift under test, with every invocation serialised like the other tests.
lift() { lock "$X64LANG" --backend=ir "$@"; }

# key_part <file>: the module digest as it appears in a key line
# ("build-id:<hex>" or "sha256:<hex>").
key_part() {
    module_id=$(readelf -n "$1" 2>/dev/null | awk '/Build ID:/ {print $3; exit}')
    if [ -n "$module_id" ]; then
        printf 'build-id:%s' "$module_id"
    else
        printf 'sha256:%s' "$(sha256sum "$1" | awk '{print $1}')"
    fi
}

# key_of <main> <lib-or-empty> <lift_all> <soft_mmu> <mmu_outline>: the expected
# sha256 of the canonical 7.4 text, computed independently of x64lang. The opt
# line carries every flag that changes the IR; src/main.c6 cache_prepare()
# writes "opt=lift_all=<0|1> soft_mmu=<0|1> mmu_outline=<0|1>", so the test
# spells out all three.
key_of() {
    canon="x64lang-cache-v1
tool=0.4.0-m3
abi=3
main=$(key_part "$1")"
    if [ -n "$2" ]; then
        canon="$canon
lib=$(key_part "$2")"
    fi
    canon="$canon
opt=lift_all=$3 soft_mmu=$4 mmu_outline=$5"
    printf '%s\n' "$canon" | sha256sum | awk '{print $1}'
}

# input_line <id> <file>: the expected manifest input line.
input_line() {
    printf 'input %s %s' "$1" "$(key_part "$2" | tr ':' ' ')"
}

# stats_line <errfile>: the one x64lang: stats line.
stats_line() {
    grep '^x64lang: stats ' "$1" | tail -1
}

# entry_count <cacheDir> <suffix>: number of regular entry files of a kind.
entry_count() {
    find "$1/lift" -maxdepth 1 -type f -name "*.$2" 2>/dev/null | wc -l | tr -d ' '
}


M2_SHAPE='^x64lang: stats functions=[0-9]+ instructions=[0-9]+ syscalls=[0-9]+'
M2_SHAPE="$M2_SHAPE traps=[0-9]+ modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+"
M2_SHAPE="$M2_SHAPE dispatcher=[0-9]+$"

# A cache-free reference: every corrupt-case output must match this.
if lift "$MAIN" --lib "$LIB" -o "$WORK/baseline.ll" 2>"$WORK/baseline.err"; then
    ok "lifted the cache-free baseline"
else
    bad "cannot lift the cache-free baseline"
    cat "$WORK/baseline.err"
    finish
fi

# ---------------------------------------------------------------------------
# 1. miss: a fresh directory, the entry on disk, and the manifest fields.
# ---------------------------------------------------------------------------
say "first run: cache=miss writes the .ll and the manifest"
CACHE=$WORK/cache
rm -rf "$CACHE" "$WORK/out/first.ll" "$WORK/out/first.err"
if lift "$MAIN" --lib "$LIB" -o "$WORK/out/first.ll" \
        --cache-dir "$CACHE" --stats 2>"$WORK/out/first.err"; then
    ok "the first cached run exits 0"
else
    bad "the first cached run failed: $(cat "$WORK/out/first.err")"
fi
FIRST_LINE=$(stats_line "$WORK/out/first.err")
if printf '%s\n' "$FIRST_LINE" | grep -Eq ' cache=miss( |$)'; then
    ok "the first cached run reports cache=miss"
else
    bad "the first cached run is not a miss: $FIRST_LINE"
fi
if printf '%s\n' "$FIRST_LINE" | grep -Eq ' cache=miss build_id=(sha256:)?[0-9a-f]+$'; then
    ok "cache=miss carries the main module's build_id"
else
    bad "the miss line has no build_id: $FIRST_LINE"
fi
if cmp -s "$WORK/out/first.ll" "$WORK/baseline.ll"; then
    ok "the first cached IR is byte-identical to the cache-free lift"
else
    bad "the first cached IR differs from the cache-free lift"
fi

KEY=$(basename "$(find "$CACHE/lift" -maxdepth 1 -type f -name '*.ll' | head -1)" .ll)
if printf '%s\n' "$KEY" | grep -Eq '^[0-9a-f]{64}$'; then
    ok "the entry is named by a 64-digit lowercase key: $KEY"
else
    bad "the entry name is not a 64-hex key: [$KEY]"
fi
if [ "$(entry_count "$CACHE" ll)" -eq 1 ] \
        && [ "$(entry_count "$CACHE" manifest)" -eq 1 ]; then
    ok "the first run leaves exactly one .ll and one manifest"
else
    bad "unexpected entry files: $(ls -A "$CACHE/lift" 2>/dev/null | tr '\n' ' ')"
fi
LL=$CACHE/lift/$KEY.ll
MAN=$CACHE/lift/$KEY.manifest
if [ "$(stat -c %a "$CACHE/lift" 2>/dev/null)" = "700" ]; then
    ok "$CACHE/lift was created with mode 0700"
else
    bad "$CACHE/lift mode is $(stat -c %a "$CACHE/lift" 2>/dev/null), want 700"
fi

WANT_KEY=$(key_of "$MAIN" "$LIB" 0 0 0)
if [ "$KEY" = "$WANT_KEY" ]; then
    ok "the key matches sha256 of the canonical 7.4 text"
else
    bad "key is $KEY, canonical text gives $WANT_KEY"
fi

MANIFEST_OK=1
check_manifest() {
    if ! grep -Fqx "$1" "$MAN"; then
        bad "manifest is missing: $1"
        MANIFEST_OK=0
    fi
}
check_manifest 'x64lang-lift-cache 1'
check_manifest "key $KEY"
check_manifest 'tool 0.4.0-m3'
check_manifest 'abi 3'
if grep -Eq '^ir_sha256 [0-9a-f]{64}$' "$MAN"; then
    ok "the manifest has a 64-hex ir_sha256"
else
    bad "the manifest ir_sha256 line is malformed"
fi
WANT_IR_SHA=$(sha256sum "$LL" | awk '{print $1}')
check_manifest "ir_sha256 $WANT_IR_SHA"
WANT_IR_SIZE=$(wc -c <"$LL" | tr -d ' ')
check_manifest "ir_size $WANT_IR_SIZE"
check_manifest 'lift_all 0'
check_manifest 'soft_mmu 0'
check_manifest 'mmu_outline 0'
check_manifest "$(input_line 0 "$MAIN")"
check_manifest "$(input_line 1 "$LIB")"
if [ "$MANIFEST_OK" -eq 1 ]; then
    ok "the manifest header, key, tool/abi, ir_sha256/ir_size, lift_all, soft_mmu and mmu_outline match"
fi
if [ "$(grep -c '^input ' "$MAN")" -eq 2 ]; then
    ok "the manifest has one input line per module (main + lib)"
else
    bad "the manifest has $(grep -c '^input ' "$MAN") input lines, want 2"
fi
STATS_TAIL=$(printf '%s\n' "$FIRST_LINE" | sed -E 's/^x64lang: stats //; s/ cache=.*$//')
STATS_A=$(printf '%s\n' "$STATS_TAIL" | awk '{print $1, $2, $3, $4}')
STATS_B=$(printf '%s\n' "$STATS_TAIL" | awk '{print $5, $6, $7, $8}')
check_manifest "stats $STATS_A"
check_manifest "stats $STATS_B"
if [ "$MANIFEST_OK" -eq 1 ]; then
    ok "the manifest stats lines match the miss run's eight counters"
fi

# ---------------------------------------------------------------------------
# 2. hit: same bytes, no lift, --dump-ir streams the cached IR.
# ---------------------------------------------------------------------------
say "second run: cache=hit reuses the entry"
rm -f "$WORK/out/second.ll" "$WORK/out/second.err"
if lift "$MAIN" --lib "$LIB" -o "$WORK/out/second.ll" \
        --cache-dir "$CACHE" --stats 2>"$WORK/out/second.err"; then
    ok "the second cached run exits 0"
else
    bad "the second cached run failed: $(cat "$WORK/out/second.err")"
fi
HIT_LINE=$(stats_line "$WORK/out/second.err")
if printf '%s\n' "$HIT_LINE" | grep -Eq ' cache=hit( |$)'; then
    ok "the second cached run reports cache=hit"
else
    bad "the second cached run is not a hit: $HIT_LINE"
fi
if cmp -s "$WORK/out/second.ll" "$WORK/baseline.ll"; then
    ok "the hit output is byte-identical to the cache-free lift"
else
    bad "the hit output differs from the cache-free lift"
fi
if [ "$(entry_count "$CACHE" ll)" -eq 1 ]; then
    ok "the hit did not add a second .ll entry"
else
    bad "the hit changed the entry count to $(entry_count "$CACHE" ll)"
fi
HIT_PREFIX=${HIT_LINE% cache=*}
MISS_PREFIX=${FIRST_LINE% cache=*}
if [ "$HIT_PREFIX" = "$MISS_PREFIX" ]; then
    ok "the hit replayed the manifest's eight counters byte-for-byte"
else
    bad "hit stats [$HIT_PREFIX] differ from miss stats [$MISS_PREFIX]"
fi
if printf '%s\n' "$HIT_LINE" | grep -Eq "$M2_SHAPE"; then
    bad "the cache hit did not append a cache= field to the M2 shape"
else
    if printf '%s\n' "$HIT_LINE" | grep -Eq \
        '^x64lang: stats functions=[0-9]+ instructions=[0-9]+ syscalls=[0-9]+'\
' traps=[0-9]+ modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+ dispatcher=[0-9]+'\
' cache=hit build_id='; then
        ok "the hit stats are the eight M2 keys plus cache=hit and build_id"
    else
        bad "the hit stats shape is wrong: $HIT_LINE"
    fi
fi

say "--dump-ir uses the cached entry too"
: >"$WORK/out/dump.ll"
if lift "$MAIN" --lib "$LIB" --dump-ir --cache-dir "$CACHE" --stats \
        >"$WORK/out/dump.ll" 2>"$WORK/out/dump.err"; then
    if grep -q ' cache=hit' "$WORK/out/dump.err"; then
        ok "--dump-ir with a warm cache reports cache=hit"
    else
        bad "--dump-ir did not hit: $(cat "$WORK/out/dump.err")"
    fi
    if cmp -s "$WORK/out/dump.ll" "$WORK/baseline.ll"; then
        ok "--dump-ir printed the cached IR byte-for-byte"
    else
        bad "--dump-ir printed different IR than the -o file"
    fi
else
    bad "--dump-ir with the cache failed: $(cat "$WORK/out/dump.err")"
fi

# ---------------------------------------------------------------------------
# 3. --stats off and key changes: two more inputs, two distinct entries.
# ---------------------------------------------------------------------------
say "--stats without the cache keeps the exact M2 shape"
rm -f "$WORK/out/off.ll" "$WORK/out/off.err"
if lift "$MAIN" --lib "$LIB" -o "$WORK/out/off.ll" --stats \
        2>"$WORK/out/off.err"; then
    OFF_LINE=$(stats_line "$WORK/out/off.err")
    if printf '%s\n' "$OFF_LINE" | grep -Eq "$M2_SHAPE"; then
        ok "the no-cache stats line ends at dispatcher=<n>"
    else
        bad "the no-cache stats shape changed: $OFF_LINE"
    fi
    if [ "$OFF_LINE" = "$MISS_PREFIX" ]; then
        ok "the no-cache stats line is byte-for-byte the miss prefix"
    else
        bad "no-cache [$OFF_LINE] != miss prefix [$MISS_PREFIX]"
    fi
else
    bad "the no-cache run failed: $(cat "$WORK/out/off.err")"
fi

say "a second main program and --lift-all each change the key"
SUB_KEY=$(key_of "$MAIN_SUB" "$LIB" 0 0 0)
rm -f "$WORK/out/sub.ll" "$WORK/out/sub.err"
if lift "$MAIN_SUB" --lib "$LIB" -o "$WORK/out/sub.ll" \
        --cache-dir "$CACHE" --stats 2>"$WORK/out/sub.err" \
        && grep -q ' cache=miss' "$WORK/out/sub.err"; then
    if [ -f "$CACHE/lift/$SUB_KEY.ll" ] && [ "$(entry_count "$CACHE" ll)" -eq 2 ]; then
        ok "the second main program creates its own cache=miss entry"
    else
        bad "the second main program did not create $SUB_KEY.ll"
    fi
else
    bad "the second main program's cached run failed: $(cat "$WORK/out/sub.err")"
fi

ALL_KEY=$(key_of "$MAIN" "$LIB" 1 0 0)
rm -f "$WORK/out/all.ll" "$WORK/out/all.err"
if lift "$MAIN" --lib "$LIB" --lift-all -o "$WORK/out/all.ll" \
        --cache-dir "$CACHE" --stats 2>"$WORK/out/all.err" \
        && grep -q ' cache=miss' "$WORK/out/all.err"; then
    if [ -f "$CACHE/lift/$ALL_KEY.ll" ] && [ "$(entry_count "$CACHE" ll)" -eq 3 ]; then
        ok "--lift-all creates a third distinct cache=miss entry"
    else
        bad "--lift-all did not create $ALL_KEY.ll"
    fi
else
    bad "the --lift-all cached run failed: $(cat "$WORK/out/all.err")"
fi
if lift "$MAIN" --lib "$LIB" --lift-all -o "$WORK/out/all2.ll" \
        --cache-dir "$CACHE" --stats 2>"$WORK/out/all2.err" \
        && grep -q ' cache=hit' "$WORK/out/all2.err"; then
    ok "the --lift-all entry hits on the next run"
else
    bad "--lift-all did not hit on the next run: $(cat "$WORK/out/all2.err")"
fi
DISTINCT=$(ls "$CACHE/lift"/*.ll | sed 's/.*\///; s/\.ll$//' | sort -u | wc -l | tr -d ' ')
if [ "$DISTINCT" -eq 3 ]; then
    ok "three distinct keys are stored for three distinct program shapes"
else
    bad "found $DISTINCT distinct keys, want 3"
fi

# --soft-mmu changes the IR, so the canonical text's opt line must carry it:
# a default lift and a --soft-mmu lift of the same inputs may never collide.
say "--soft-mmu keys a fourth, distinct entry"
CACHE_S=$WORK/cache-soft
SOFT_KEY=$(key_of "$MAIN" "$LIB" 0 1 0)
rm -rf "$CACHE_S" "$WORK/out/soft.ll" "$WORK/out/soft.err"
if lift "$MAIN" --lib "$LIB" --soft-mmu -o "$WORK/out/soft.ll" \
        --cache-dir "$CACHE_S" --stats 2>"$WORK/out/soft.err" \
        && grep -q ' cache=miss' "$WORK/out/soft.err"; then
    if [ -f "$CACHE_S/lift/$SOFT_KEY.ll" ]; then
        ok "--soft-mmu stores its entry under $SOFT_KEY"
    else
        bad "--soft-mmu did not create $SOFT_KEY.ll"
    fi
    if cmp -s "$WORK/out/soft.ll" "$WORK/baseline.ll"; then
        bad "--soft-mmu produced the default IR, so its separate key is pointless"
    else
        ok "--soft-mmu IR differs from the default lift"
    fi
else
    bad "the --soft-mmu cached run failed: $(cat "$WORK/out/soft.err")"
fi
if [ "$SOFT_KEY" != "$WANT_KEY" ] && [ "$SOFT_KEY" != "$ALL_KEY" ]; then
    ok "--soft-mmu's key differs from the default and from --lift-all"
else
    bad "--soft-mmu collides with another program shape"
fi
if lift "$MAIN" --lib "$LIB" --soft-mmu -o "$WORK/out/soft2.ll" \
        --cache-dir "$CACHE_S" --stats 2>"$WORK/out/soft2.err" \
        && grep -q ' cache=hit' "$WORK/out/soft2.err"; then
    if cmp -s "$WORK/out/soft2.ll" "$WORK/out/soft.ll"; then
        ok "--soft-mmu hits its own entry with byte-identical IR"
    else
        bad "--soft-mmu's hit returned different IR"
    fi
else
    bad "--soft-mmu did not hit on the next run: $(cat "$WORK/out/soft2.err")"
fi

# --soft-mmu-outline changes the emitted access path too, so the key must carry
# it: the same inputs lifted inline and outlined may never share an entry.
say "--soft-mmu-outline keys a fifth, distinct entry"
CACHE_O=$WORK/cache-outline
OUTLINE_KEY=$(key_of "$MAIN" "$LIB" 0 1 1)
rm -rf "$CACHE_O" "$WORK/out/outline.ll" "$WORK/out/outline.err"
if lift "$MAIN" --lib "$LIB" --soft-mmu --soft-mmu-outline -o "$WORK/out/outline.ll" \
        --cache-dir "$CACHE_O" --stats 2>"$WORK/out/outline.err" \
        && grep -q ' cache=miss' "$WORK/out/outline.err"; then
    if [ -f "$CACHE_O/lift/$OUTLINE_KEY.ll" ]; then
        ok "--soft-mmu-outline stores its entry under $OUTLINE_KEY"
    else
        bad "--soft-mmu-outline did not create $OUTLINE_KEY.ll"
    fi
    if grep -qx 'mmu_outline 1' "$CACHE_O/lift/$OUTLINE_KEY.manifest"; then
        ok "the outline manifest carries mmu_outline 1"
    else
        bad "the outline manifest does not carry mmu_outline 1"
    fi
    if cmp -s "$WORK/out/outline.ll" "$WORK/out/soft.ll"; then
        bad "--soft-mmu-outline produced the inline IR, so its separate key is pointless"
    else
        ok "--soft-mmu-outline IR differs from the inline lift"
    fi
else
    bad "the --soft-mmu-outline cached run failed: $(cat "$WORK/out/outline.err")"
fi
if [ "$OUTLINE_KEY" != "$WANT_KEY" ] && [ "$OUTLINE_KEY" != "$ALL_KEY" ] \
        && [ "$OUTLINE_KEY" != "$SOFT_KEY" ]; then
    ok "--soft-mmu-outline's key differs from the default, --lift-all and inline"
else
    bad "--soft-mmu-outline collides with another program shape"
fi
if lift "$MAIN" --lib "$LIB" --soft-mmu --soft-mmu-outline -o "$WORK/out/outline2.ll" \
        --cache-dir "$CACHE_O" --stats 2>"$WORK/out/outline2.err" \
        && grep -q ' cache=hit' "$WORK/out/outline2.err"; then
    if cmp -s "$WORK/out/outline2.ll" "$WORK/out/outline.ll"; then
        ok "--soft-mmu-outline hits its own entry with byte-identical IR"
    else
        bad "--soft-mmu-outline's hit returned different IR"
    fi
else
    bad "--soft-mmu-outline did not hit on the next run: $(cat "$WORK/out/outline2.err")"
fi

# ---------------------------------------------------------------------------
# 4. corrupt entries: never used, always re-lifted, then rebuilt.
# ---------------------------------------------------------------------------
say "corrupt entries are deleted, reported cache=corrupt and rebuilt"
CACHE_C=$WORK/cache-corrupt
ZERO64=0000000000000000000000000000000000000000000000000000000000000000
corrupt_case() {
    label=$1
    rm -rf "$CACHE_C" "$WORK/out/$label.ll" "$WORK/out/$label.err"
    lift "$MAIN" --lib "$LIB" -o "$WORK/out/prime-$label.ll" \
        --cache-dir "$CACHE_C" --stats 2>"$WORK/out/prime-$label.err"
    c_ll=$(find "$CACHE_C/lift" -maxdepth 1 -type f -name '*.ll' | head -1)
    c_man=$(find "$CACHE_C/lift" -maxdepth 1 -type f -name '*.manifest' | head -1)
    if [ -z "$c_ll" ] || [ -z "$c_man" ]; then
        bad "$label: could not prime the cache entry"
        return
    fi
    case $label in
    truncated) : >"$c_ll" ;;
    modified) printf 'not the cached IR\n' >>"$c_ll" ;;
    bad-ir-sha) sed -i "s/^ir_sha256 .*/ir_sha256 $ZERO64/" "$c_man" ;;
    bad-key) sed -i "s/^key .*/key $ZERO64/" "$c_man" ;;
    short-manifest) head -3 "$c_man" >"$c_man.short"; mv "$c_man.short" "$c_man" ;;
    no-manifest) rm -f "$c_man" ;;
    directory) rm -f "$c_ll"; mkdir "$c_ll" ;;
    symlink) rm -f "$c_ll"; ln -s "$WORK/baseline.ll" "$c_ll" ;;
    esac
    lift "$MAIN" --lib "$LIB" -o "$WORK/out/$label.ll" \
        --cache-dir "$CACHE_C" --stats 2>"$WORK/out/$label.err"
    c_rc=$?
    c_line=$(stats_line "$WORK/out/$label.err")
    if [ "$c_rc" -ne 0 ]; then
        bad "$label: the corrupt-cache run exited $c_rc"
    elif printf '%s\n' "$c_line" | grep -Eq ' cache=corrupt( |$)'; then
        ok "$label: reported cache=corrupt"
    else
        bad "$label: not reported corrupt: $c_line"
    fi
    if cmp -s "$WORK/out/$label.ll" "$WORK/baseline.ll"; then
        ok "$label: re-lifted IR is byte-identical to the cache-free lift"
    else
        bad "$label: a corrupt entry produced different IR"
    fi
    if [ "$label" != directory ]; then
        lift "$MAIN" --lib "$LIB" -o "$WORK/out/again-$label.ll" \
            --cache-dir "$CACHE_C" --stats 2>"$WORK/out/again-$label.err"
        if grep -q ' cache=hit' "$WORK/out/again-$label.err"; then
            ok "$label: the entry was rebuilt and hits again"
        else
            bad "$label: the rebuilt entry does not hit: $(cat "$WORK/out/again-$label.err")"
        fi
    fi
}
for corrupt in truncated modified bad-ir-sha bad-key short-manifest no-manifest \
        directory symlink; do
    corrupt_case "$corrupt"
done

# ---------------------------------------------------------------------------
# 5. --no-cache: no reads, writes or deletes, and no cache= field.
# ---------------------------------------------------------------------------
say "--no-cache is a complete no-op even with --cache-dir"
CACHE_N=$WORK/cache-none
rm -rf "$CACHE_N" "$WORK/out/no-cache.ll" "$WORK/out/no-cache.err"
if lift "$MAIN" --lib "$LIB" -o "$WORK/out/no-cache.ll" \
        --cache-dir "$CACHE_N" --no-cache --stats 2>"$WORK/out/no-cache.err"; then
    NC_LINE=$(stats_line "$WORK/out/no-cache.err")
    if printf '%s\n' "$NC_LINE" | grep -q 'cache='; then
        bad "--no-cache printed a cache= field: $NC_LINE"
    elif printf '%s\n' "$NC_LINE" | grep -Eq "$M2_SHAPE"; then
        ok "--no-cache printed the exact M2 stats shape"
    else
        bad "--no-cache stats shape is wrong: $NC_LINE"
    fi
else
    bad "the --no-cache run failed: $(cat "$WORK/out/no-cache.err")"
fi
if [ ! -e "$CACHE_N" ]; then
    ok "--no-cache created no cache directory"
else
    bad "--no-cache left $CACHE_N behind"
fi

# An existing entry must survive --no-cache untouched.
CACHE_P=$WORK/cache-preserve
rm -rf "$CACHE_P"
lift "$MAIN" --lib "$LIB" -o "$WORK/out/preserve-prime.ll" \
    --cache-dir "$CACHE_P" --stats 2>"$WORK/out/preserve-prime.err"
if [ "$(entry_count "$CACHE_P" manifest)" -eq 1 ]; then
    P_MAN=$(find "$CACHE_P/lift" -maxdepth 1 -type f -name '*.manifest' | head -1)
    P_SUM=$(sha256sum "$P_MAN" | awk '{print $1}')
    lift "$MAIN" --lib "$LIB" -o "$WORK/out/preserve.ll" \
        --no-cache --cache-dir "$CACHE_P" --stats 2>"$WORK/out/preserve.err"
    P_AFTER=$(sha256sum "$P_MAN" | awk '{print $1}')
    if [ "$P_SUM" = "$P_AFTER" ] && ! grep -q 'cache=' "$WORK/out/preserve.err"; then
        ok "--no-cache neither read nor rewrote the existing entry"
    else
        bad "--no-cache changed the existing entry or printed cache="
    fi
else
    bad "could not prime the preserve-cache entry"
fi

# ---------------------------------------------------------------------------
# 6. write failures warn once and never fail the build.
# ---------------------------------------------------------------------------
say "a cache write failure warns and still produces valid IR"
BAD_DIR=$WORK/cache-is-a-file
printf 'this is not a directory\n' >"$BAD_DIR"
rm -f "$WORK/out/warn.ll" "$WORK/out/warn.err"
if lift "$MAIN" --lib "$LIB" -o "$WORK/out/warn.ll" \
        --cache-dir "$BAD_DIR" --stats 2>"$WORK/out/warn.err"; then
    ok "a failed cache write still exits 0"
else
    bad "a failed cache write failed the build"
fi
if [ "$(grep -c '^x64lang: cache: cannot write an entry under' "$WORK/out/warn.err")" -eq 1 ]; then
    ok "the cache write failure printed exactly one warning"
else
    bad "the cache write warning is missing or repeated: $(cat "$WORK/out/warn.err")"
fi
if cmp -s "$WORK/out/warn.ll" "$WORK/baseline.ll"; then
    ok "the in-memory IR was still written intact after the warning"
else
    bad "the IR after a cache write failure differs from the baseline"
fi
if grep -q ' cache=miss' "$WORK/out/warn.err"; then
    ok "the unwritable cache is still reported as cache=miss"
else
    bad "the unwritable cache run lost its cache=miss field"
fi

# ---------------------------------------------------------------------------
# 7. usage errors.
# ---------------------------------------------------------------------------
say "--cache-dir rejects a missing argument and duplicates"
if lift "$MAIN" --cache-dir >"$WORK/out/missing.out" 2>"$WORK/out/missing.err"; then
    bad "--cache-dir with no argument exited 0"
else
    rc=$?
    if [ "$rc" -eq 2 ] \
            && grep -Fqx 'x64lang: --cache-dir needs a directory' "$WORK/out/missing.err"; then
        ok "--cache-dir with no argument exits 2 with the usage error"
    else
        bad "--cache-dir with no argument exited $rc: $(cat "$WORK/out/missing.err")"
    fi
fi
if lift "$MAIN" --cache-dir "$WORK/one" --cache-dir "$WORK/two" \
        >"$WORK/out/dup.out" 2>"$WORK/out/dup.err"; then
    bad "a duplicate --cache-dir exited 0"
else
    rc=$?
    if [ "$rc" -eq 2 ] && grep -q 'more than once' "$WORK/out/dup.err"; then
        ok "a duplicate --cache-dir exits 2 with the usage error"
    else
        bad "a duplicate --cache-dir exited $rc: $(cat "$WORK/out/dup.err")"
    fi
fi

finish
