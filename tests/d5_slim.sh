#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/d5_slim.sh -- the direct backend's data-side dead weight, and the two
# flags that bring the old bytes back.
#
# What the backend emits into its data section is the guest's *readable* bytes,
# not a copy of every PT_LOAD. Two things therefore no longer go in:
#
#   1. bytes the coverage bitmap already proved are instructions (the bitmap is
#      the lowering dispatcher's own table, docs/semantics.md 9.1) -- reported as
#      dropped_code_bytes;
#   2. the whole executable PT_LOAD -- reported as dropped_ptload_bytes, and the
#      flag that restores it is --keep-ptload.
#
# (2) is only worth bytes where the coverage carve cannot drop the same bytes:
# .text has holes no path reaches (alignment padding, dead functions), and those
# are what a --keep-ptload image still carries. On a small fixture every .text
# byte is covered, so the two counters trade the same number and the *artifact*
# is unchanged -- this test asserts that trade, not a size, for hello, and the
# size win on the real corpus is measured out of band (busybox: 36,463 B of
# executable residue that the drop path removes).
#
# The interior re-entry table (__w_resume: the longjmp/siglongjmp landing sites
# that are not function entries) is the second half. It used to be one
# i64.eq/select record per line, i.e. the helper's body grew with the program's
# block count; it is now two parallel arrays in linear memory walked by one
# loop, so the body is a constant ~99 B. --resume-chain is the negative control
# and has to reproduce the old body: same lookup answers, larger artifact.
#
# Every guest run is compared byte for byte with the same program's native run,
# in both MMU shapes, because the table's home is shape-dependent: past the last
# soft-MMU window, or at W_LOW_LIMIT in the frozen 1:1 shape (where it also
# raises the image's low limit).
#
# usage: tests/d5_slim.sh
# tools: C6C (build.sh), GCC, NODE, readelf. Last line: PASS: d5 data slim.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GCC=${GCC:-gcc}
NODE=${NODE:-node}
READELF=${READELF:-readelf}
BUILD=${BUILD:-build}
WORK=$BUILD/d5-slim
X64LANG=$BUILD/x64lang

# The fixtures are built exactly like tests/run.sh builds them: ordinary C with
# inline syscalls, static, non-PIE, entry _start.
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

fail=0
skips=0
ok()   { printf 'ok: %s\n' "$*"; }
bad()  { printf 'FAIL: %s\n' "$*"; fail=$((fail + 1)); }
skip() { printf 'skip: %s\n' "$*"; skips=$((skips + 1)); }

rm -rf "$WORK"
mkdir -p "$WORK"

if [ ! -x "$X64LANG" ]; then
    printf 'FAIL: %s is not built (run ./build.sh)\n' "$X64LANG"
    exit 1
fi

# stat_of <log> <field>: one numeric field out of the data stats line. The field
# is read out of the line that carries it, not by position, so adding another
# field cannot shift this test.
stat_of() {
    sed -n 's/^x64lang: stats //p' "$1" |
        tr ' ' '\n' | sed -n "s/^$2=//p" | tail -1
}

# lift <out> <elf> [flags...]: one lift; the stats go to <out>.log.
lift() {
    out=$1
    elf=$2
    shift 2
    "$X64LANG" "$elf" -o "$out" "$@" --stats >"$out.log" 2>&1
}

# exe_count <elf>: how many executable PT_LOAD segments the ELF has.
exe_count() {
    "$READELF" -lW "$1" | awk '$1 == "LOAD" && $8 == "E"' | grep -c . || true
}

# exe_filesz <elf>: the file size of the ELF's one executable PT_LOAD.
exe_filesz() {
    hex=$("$READELF" -lW "$1" | awk '$1 == "LOAD" && $8 == "E" { print $5; exit }')
    printf '%d' "$((hex))"
}

# guest_run <tag> <elf> <wasm> : run the lifted program and compare stdout and
# the exit code with the native run. Both have to agree byte for byte.
guest_run() {
    g_tag=$1
    g_elf=$2
    g_wasm=$3
    g_rc=0
    "$g_elf" >"$WORK/$g_tag.native.out" 2>"$WORK/$g_tag.native.err" || g_rc=$?
    if "$NODE" tests/direct_host.mjs "$g_wasm" --expect-exit "$g_rc" \
            --save-out "$WORK/$g_tag.out" --save-err "$WORK/$g_tag.err" \
            >"$WORK/$g_tag.host.log" 2>&1; then
        if cmp -s "$WORK/$g_tag.native.out" "$WORK/$g_tag.out"; then
            ok "$g_tag: the lifted run matches the native run (exit $g_rc)"
        else
            diff -u "$WORK/$g_tag.native.out" "$WORK/$g_tag.out" | head -10
            bad "$g_tag: stdout differs from the native run"
        fi
    else
        tail -5 "$WORK/$g_tag.host.log"
        bad "$g_tag: the lifted run did not reproduce the native exit $g_rc"
    fi
}

printf 'building fixtures\n'
for fx in hello ljmp; do
    if "$GCC" $FIXTURE_FLAGS "tests/fixtures/$fx.c" -o "$WORK/$fx"; then
        ok "built $WORK/$fx"
    else
        bad "cannot build the $fx fixture"
        printf 'FAIL: d5 data slim (cannot build fixtures)\n'
        exit 1
    fi
done

# --- the executable PT_LOAD and --keep-ptload ------------------------------
printf '\nexecutable PT_LOAD\n'
exe=$(exe_filesz "$WORK/hello")
for shape in "" "--soft-mmu"; do
    tag="ptload${shape:+-soft}"
    lift "$WORK/hello-$tag-drop.wasm" "$WORK/hello" $shape
    lift "$WORK/hello-$tag-keep.wasm" "$WORK/hello" $shape --keep-ptload
    d_drop=$(stat_of "$WORK/hello-$tag-drop.wasm.log" dropped_ptload_bytes)
    c_drop=$(stat_of "$WORK/hello-$tag-drop.wasm.log" dropped_code_bytes)
    d_keep=$(stat_of "$WORK/hello-$tag-keep.wasm.log" dropped_ptload_bytes)
    c_keep=$(stat_of "$WORK/hello-$tag-keep.wasm.log" dropped_code_bytes)
    b_drop=$(stat_of "$WORK/hello-$tag-drop.wasm.log" data_bytes)
    b_keep=$(stat_of "$WORK/hello-$tag-keep.wasm.log" data_bytes)
    if [ "$d_drop" = "$exe" ]; then
        ok "$tag: the default drops the whole executable PT_LOAD ($d_drop B)"
    else
        bad "$tag: dropped_ptload_bytes=$d_drop, want the PT_LOAD filesz $exe"
    fi
    if [ "$c_drop" = 0 ] && [ "$d_keep" = 0 ] && [ "$c_keep" = "$exe" ]; then
        ok "$tag: --keep-ptload moves the same bytes to the coverage counter"
    else
        bad "$tag: --keep-ptload counts wrong (code $c_drop -> $c_keep, ptload $d_drop -> $d_keep)"
    fi
    # hello is small enough that every .text byte is a reached instruction, so
    # the carve removes what the flag restores and the image must not move.
    if [ "$b_drop" = "$b_keep" ]; then
        ok "$tag: the image keeps the same ${b_drop} data bytes either way"
    else
        bad "$tag: data_bytes $b_drop -> $b_keep across --keep-ptload"
    fi
    guest_run "$tag-drop" "$WORK/hello" "$WORK/hello-$tag-drop.wasm"
    guest_run "$tag-keep" "$WORK/hello" "$WORK/hello-$tag-keep.wasm"
done

# --- .rodata inside the executable PT_LOAD ---------------------------------
printf '\nmerged .rodata\n'
# The rule above drops a segment because its file bytes are instructions. That
# is only true when the segment holds nothing but code: a link with
# -z noseparate-code (or binutils before 2.31) folds .rodata into the R E load,
# and then the segment is *also* the program's string literals. The backend has
# to keep such a segment; this is the leg that fails if it does not (the guest
# prints NULs instead of text).
if "$GCC" $FIXTURE_FLAGS "tests/fixtures/rodata.c" -o "$WORK/rodata" 2>/dev/null; then
    ok "built $WORK/rodata"
else
    bad "cannot build the rodata fixture"
fi
merged=0
if "$GCC" $FIXTURE_FLAGS -Wl,-z,noseparate-code "tests/fixtures/rodata.c" \
        -o "$WORK/rodata-merged" 2>/dev/null; then
    # The flag is only meaningful if the link really merged the sections: one
    # executable PT_LOAD whose range covers .rodata.
    n=$(exe_count "$WORK/rodata-merged")
    m=$(exe_filesz "$WORK/rodata-merged")
    if [ "$n" = 1 ] && [ "$m" -gt 0 ]; then
        merged=1
        ok "linked the merged-.rodata control (one R E load, $m B)"
    fi
fi
if [ "$merged" = 1 ]; then
    lift "$WORK/rodata-merged.wasm" "$WORK/rodata-merged" --soft-mmu
    d=$(stat_of "$WORK/rodata-merged.wasm.log" dropped_ptload_bytes)
    d=${d:-0}
    if [ "$d" = 0 ]; then
        ok "merged: the executable segment is kept (dropped_ptload_bytes=0)"
    else
        bad "merged: dropped $d B of a segment that carries .rodata"
    fi
    guest_run "merged" "$WORK/rodata-merged" "$WORK/rodata-merged.wasm"
    # ... and the same program with the default layout still gets the win.
    lift "$WORK/rodata-sep.wasm" "$WORK/rodata" --soft-mmu
    sep=$(stat_of "$WORK/rodata-sep.wasm.log" dropped_ptload_bytes)
    sep=${sep:-0}
    if [ "$sep" -gt 0 ]; then
        ok "separate: the same program's executable load is dropped ($sep B)"
    else
        bad "separate: the executable load of the separate-code link was not dropped"
    fi
    guest_run "separate" "$WORK/rodata" "$WORK/rodata-sep.wasm"
else
    skip "the host linker cannot produce a merged-.rodata link (-z noseparate-code)"
fi

# --- the interior re-entry table and --resume-chain ------------------------
printf '\ninterior re-entry table\n'
exe=$(exe_filesz "$WORK/ljmp")
for shape in "" "--soft-mmu"; do
    tag="resume${shape:+-soft}"
    lift "$WORK/ljmp-$tag-table.wasm" "$WORK/ljmp" $shape
    lift "$WORK/ljmp-$tag-chain.wasm" "$WORK/ljmp" $shape --resume-chain
    rows=$(stat_of "$WORK/ljmp-$tag-table.wasm.log" resume_rows)
    bytes=$(stat_of "$WORK/ljmp-$tag-table.wasm.log" resume_table_bytes)
    crows=$(stat_of "$WORK/ljmp-$tag-chain.wasm.log" resume_rows)
    cbytes=$(stat_of "$WORK/ljmp-$tag-chain.wasm.log" resume_table_bytes)
    rows=${rows:-0}
    bytes=${bytes:-0}
    crows=${crows:-0}
    cbytes=${cbytes:-0}
    if [ "$rows" -gt 0 ] && [ "$bytes" = "$((rows * 6))" ]; then
        ok "$tag: the default publishes $rows rows in $bytes B (6 per row)"
    else
        bad "$tag: resume_rows=$rows resume_table_bytes=$bytes (want rows>0 and bytes=6*rows)"
    fi
    if [ "$crows" = 0 ] && [ "$cbytes" = 0 ]; then
        ok "$tag: --resume-chain publishes no table"
    else
        bad "$tag: --resume-chain still reports rows=$crows bytes=$cbytes"
    fi
    # The size win is a function of the row count: the table costs 6 B per row
    # and a constant body, the chain costs ~24 B of code per row plus a body
    # that *is* the rows. Three rows therefore land within a few bytes of the
    # chain (the real win is on a 557-row corpus, measured out of band); what
    # this pins is the shape -- the table must not cost more than its own rows.
    s_table=$(wc -c <"$WORK/ljmp-$tag-table.wasm")
    s_chain=$(wc -c <"$WORK/ljmp-$tag-chain.wasm")
    if [ "$s_table" -le "$((s_chain + bytes + 16))" ]; then
        ok "$tag: the table stays within its own $bytes B of rows (delta $((s_table - s_chain)) B at $rows rows)"
    else
        bad "$tag: the table artifact ($s_table B) exceeds the chain ($s_chain B) by more than its $bytes B of rows"
    fi
    guest_run "$tag-table" "$WORK/ljmp" "$WORK/ljmp-$tag-table.wasm"
    guest_run "$tag-chain" "$WORK/ljmp" "$WORK/ljmp-$tag-chain.wasm"
    # Both old bytes at once: the negative control for the pair. It must be the
    # chain emitter again (the PT_LOAD leg above already pinned what the other
    # flag restores) and it still has to run the program.
    lift "$WORK/ljmp-$tag-both.wasm" "$WORK/ljmp" $shape --keep-ptload --resume-chain
    s_both=$(wc -c <"$WORK/ljmp-$tag-both.wasm")
    if [ "$s_both" -ge "$s_chain" ]; then
        ok "$tag: both flags reproduce the old emitter ($s_both B, chain $s_chain B)"
    else
        bad "$tag: both flags ($s_both B) are smaller than the chain alone ($s_chain B)"
    fi
    guest_run "$tag-both" "$WORK/ljmp" "$WORK/ljmp-$tag-both.wasm"
done

# --- the second counter is a carve of the same segment --------------------
printf '\ncoverage carve\n'
lift "$WORK/bb-note.wasm" "$WORK/hello"
c=$(stat_of "$WORK/bb-note.wasm.log" dropped_code_bytes)
c=${c:-0}
if [ "$c" = 0 ]; then
    ok "coverage: a fully covered .text leaves nothing for the executable-PT_LOAD rule"
else
    bad "coverage: hello reports dropped_code_bytes=$c with the default flags"
fi

if [ "$fail" -ne 0 ]; then
    printf '\nFAIL: %d leg(s) failed\n' "$fail"
    exit 1
fi
if [ "$skips" -ne 0 ]; then
    printf '%d leg(s) skipped\n' "$skips"
fi
printf '\nPASS: d5 data slim\n'
