#!/bin/bash
# SPDX-License-Identifier: MIT
# tests/run.sh -- the acceptance test for M4 (M1-M4, cross-backend evidence).
#
# It builds the M1 x86-64 fixtures and the M2 DSO/main fixtures, builds the
# front end, runs the c6 unit tests, lifts the fixtures, links the lifted IR
# with the real runtime (wasm/x64_runtime.c) on native x86-64 and wasm32, and
# compares the guest's observable results: stdout bytes, exit codes and
# diagnostics. The M1 single-module legs are unchanged; the M2 legs add DSOs,
# cross-module calls, indirect control flow, dlopen/dlsym/dlclose, the SMC
# diagnostics and the linker's negative cases; the M3 legs L20-L36 then wire
# in the package surface, the public/worker APIs, Chromium parity, the caches,
# the budgets and the legacy rsp contract (docs/m3-design.md §8.1-§8.6); the
# M4 legs L37-L38 finally require the cross-backend evidence: tests/m4_cross.sh
# compares hello/sumloop on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32,
# and tests/m4_atomics.sh does the same for LOCK/xchg/mfence. A missing cross
# toolchain fails M4, it never turns into a silent skip.
# Unsupported reachable input is refused with an address; unsupported dead
# code does not block a lift. Every step is a real command on real files:
# nothing here inspects expected text that the front end did not produce.
#
#   ./tests/run.sh          # exit 0 and last line "PASS: x64lang M4"
#
# tools can be overridden: C6C=... CLANG=... GCC=... NODE=... LOCK=...
#                            X64LANG_CHROMIUM=...
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
CLANG=${CLANG:-clang}
GCC=${GCC:-gcc}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
# L25 uses Chromium; every other M3 leg is browser-free (§8.5). A missing
# chromium is the one skip M3 allows, but the distro path is tried before
# declaring it missing. An explicit X64LANG_CHROMIUM is never overridden.
if [ -z "${X64LANG_CHROMIUM:-}" ]; then
    X64LANG_CHROMIUM=chromium
    if ! command -v "$X64LANG_CHROMIUM" >/dev/null 2>&1 \
            && [ -x /usr/bin/chromium ]; then
        X64LANG_CHROMIUM=/usr/bin/chromium
    fi
fi
export C6C CLANG GCC NODE LOCK X64LANG_CHROMIUM

BUILD=build
FIXTURES="$BUILD/fixtures"
EXPECTED=tests/expected
# docs/m3-design.md §8.1: every temporary file lives under build/tmp, never in
# a hardcoded /tmp, so a full host /tmp cannot turn c6c's writes into short
# copies. $PWD is the repository root after the cd above.
TMPDIR="$PWD/$BUILD/tmp"
export TMPDIR
FAILED=0
OKS=0

say() { printf '\n== %s\n' "$*"; }
ok()  { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
# skip: is for a leg the host toolchain genuinely cannot produce (no opt, no
# TLS relocation, no DT_RELR) or for a native reference the fixture design
# makes impossible (dlopen's intentionally undefined dl* symbols). It never
# hides a broken fixture or product path, and the count is printed at the end
# so a silent skip cannot grow unnoticed.
skips=0
skip() { printf 'skip: %s\n' "$*"; skips=$((skips + 1)); }

# The dispatcher is a table, not a switch (see src/x64/lift/dispatch.c6), so an
# address is a row of @x64_dispatch_addr: "    i64 <addr>" with an optional
# trailing comma. The rows are read out of the array's own bracket range, so a
# stray "    i64 0" elsewhere in the module cannot satisfy these helpers.
dispatch_rows() {
    awk -v want="$2" '
        /^@x64_dispatch_addr = private constant \[/ { tab = "addr"; next }
        /^@x64_dispatch_fn = private constant \[/   { tab = "fn"; next }
        /^@x64_dispatch_kind = private constant \[/ { tab = "kind"; next }
        tab != "" && /^\]/ { tab = ""; next }
        tab == "addr" && /^    i64 [0-9]+,?$/ {
            v = $2; sub(/,$/, "", v)
            if (na > 0 && v <= prev) unsorted = 1
            prev = v; na++; next
        }
        tab == "fn" && /^    ptr @x64_/   { nf++; next }
        tab == "kind" && /^    i8 [01],?$/ { nk++; next }
        END {
            if (na > 0 && na == want && nf == na && nk == na && !unsorted)
                print "ok"
            else
                printf "rows=%d fn=%d kind=%d unsorted=%d want=%d\n",
                       na, nf, nk, unsorted, want
        }' "$1"
}
# dispatch_has <ir> <decimal address>: the address is one of the table's rows.
dispatch_has() {
    awk -v want="$2" '
        /^@x64_dispatch_addr = private constant \[/ { tab = 1; next }
        tab && /^\]/ { exit }
        tab && /^    i64 [0-9]+,?$/ {
            v = $2; sub(/,$/, "", v); if (v == want) { found = 1; exit }
        }
        END { exit found ? 0 : 1 }' "$1"
}

# Every compiler, lifter, verifier, linker and test-execution is serialised
# with flock $LOCK: the other M1 workers build and test in this repository at
# the same time. The documented invocation is `flock $LOCK ./tests/run.sh`,
# and that outer flock keeps its fd open across exec. A child flock on the same
# file would block forever, so detect the inherited fd: when it is there the
# whole run already holds the lock and each call runs directly.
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

command -v "$CLANG" >/dev/null || { echo "missing clang"; exit 1; }
command -v "$GCC"   >/dev/null || { echo "missing gcc"; exit 1; }
command -v "$NODE"  >/dev/null || { echo "missing node"; exit 1; }
command -v sha256sum >/dev/null || { echo "missing sha256sum"; exit 1; }
# npm is an M3 requirement (L20/L21 pack and import the real tarball, L30
# measures it); the M1/M2 legs do not use it.
command -v npm >/dev/null || { echo "missing npm"; exit 1; }
[ -x "$C6C" ] || { echo "missing c6c at $C6C (set C6C=...)"; exit 1; }
[ -x scripts/build-wasm.sh ] || { echo "missing scripts/build-wasm.sh"; exit 1; }

mkdir -p "$BUILD" "$FIXTURES" "$TMPDIR"

# The verdict reports how many ok: lines the whole run printed, which includes
# the evidence lines of the child harnesses (tests/run_host.mjs prints two or
# three per M1 wasm leg: the M1/M2 baseline is 172 ok lines, not 159). Tee the
# transcript under build/ so the count is exact without touching a single M1 or
# M2 assertion; fd 3 keeps the caller's stdout for the final verdict.
#
# The tee is a FIFO plus a background tee, not bash process substitution: this
# file must still parse under `sh -n`, and a redirect that dash cannot parse is
# a gate failure even though the shebang is bash.
GATE_LOG="$BUILD/gate-transcript.log"
GATE_FIFO="$BUILD/gate-transcript.fifo"
exec 3>&1
rm -f "$GATE_FIFO"
if mkfifo "$GATE_FIFO"; then
    tee "$GATE_LOG" <"$GATE_FIFO" >&3 &
    exec >"$GATE_FIFO" 2>&1
else
    # No FIFO: fall back to the log alone; the verdict still reads it back.
    exec >"$GATE_LOG" 2>&1
fi

# --- 1. x86-64 fixtures ----------------------------------------------------
# The fixtures are ordinary C with inline syscalls: no libc, static, non-PIE,
# so the ELF is exactly the shape M1 supports and the ELF entry is _start.
say "building x86-64 fixtures"
FIXTURE_FLAGS="-nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
-fno-stack-protector -fcf-protection=none -fno-pic"

# build_fixture <source> <output> [extra gcc flags...]
build_fixture() {
    local src=$1
    local out=$2
    shift 2
    if lock "$GCC" $FIXTURE_FLAGS "$@" "tests/fixtures/$src" -o "$FIXTURES/$out"; then
        ok "built $FIXTURES/$out"
    else
        bad "cannot build the $out fixture"
    fi
}

build_fixture hello.c hello
# setjmp: a direct call to a sized __setjmp symbol plus a global label at the
# continuation. The lifter must mark only that return site as a dispatcher
# block entry, so a later longjmp can resume there (regression for the
# evalbltin reason-4 trap).
build_fixture setjmp.c setjmp
# ljmp/ljtab: longjmp targets that are *interior* blocks of a live caller (a
# direct setjmp/longjmp pair, a nested throw, sigsetjmp, and a table of label
# addresses read back at run time). The saved rip names no function entry, so
# the direct module has to unwind the abandoned wasm frames and re-enter the
# block in the frame that owns it (docs/le.md).
build_fixture ljmp.c ljmp
build_fixture ljtab.c ljtab
build_fixture ljmp_bad.c ljmp_bad
build_fixture sumloop.c sumloop
build_fixture badop.c badop
# aluops and multi are built at -O0 on purpose: aluops must keep its wide
# 8/32/64-bit ALU forms, which -O2 would fold into constants, and multi must
# keep every write as a distinct syscall instruction for the --stats check.
build_fixture aluops.c aluops -O0
# wide16 at -O0 keeps gcc's plain 0x66 register forms instead of folding the
# `unsigned short` arithmetic into constants.
build_fixture wide16.c wide16 -O0
# cdqo at -O0 keeps every probe call a separate function with its .byte
# encoding intact; the fixture is about the 0x98/0x99 write widths, not about
# what the optimiser folds.
build_fixture cdqo.c cdqo -O0
# divunits: the div/idiv value differential (every width, divisor 1/-1, high
# halves, inexact negatives). insns.sh builds it too; this line keeps the direct
# leg runnable on its own.
build_fixture divunits.c divunits
# xgetbv: the model XCR0 (advertised XSAVE|OSXSAVE, no AVX) and its #GP form for
# a selector other than 0. insns.sh builds them too.
build_fixture xgetbv.c xgetbv
build_fixture xgetbv_bad.c xgetbv_gp
build_fixture multi.c multi -O0
build_fixture fsgs.c fsgs
# segpfx: the legacy CS/DS/ES/SS prefixes and the FS/GS combinations. It is
# built like every other fixture (no special flags): the prefix bytes are in
# inline asm, so what gcc does around them does not matter.
build_fixture segpfx.c segpfx
# sseref: one reachable instruction (fld1) the direct backend has no lowering
# for. The default path must refuse it with address, opcode bytes and mnemonic,
# so this fixture is the default-mode error path's own input
# (README.md, "Default backend: direct wasm32").
build_fixture sseref.c sseref
# callstack: the guest call/ret stack ABI in hand-written call sites. Built
# like every other fixture; the probes are inline asm, so gcc's own prologues
# cannot paper over a missing push or pop.
build_fixture callstack.c callstack
build_fixture badaddr.c badaddr
build_fixture reachable.c reachable
# nullcall_dead / nullcall_live: the linker resolves the undefined weak
# null_target to 0 and drops the relocation, so both fixtures contain a bare
# `call 0` in .text (dead and live respectively). See section 8b.
build_fixture nullcall_dead.c nullcall_dead
build_fixture nullcall_live.c nullcall_live
# ifunc: a static non-PIE image with one R_X86_64_IRELATIVE in .rela.plt and
# no libc, so the slot is filled by nothing unless a startup step runs the
# resolver. The *_oracle builds add that step in C (the crt1.o job), which makes
# the native binaries the reference for the lifted ones. See section 8c.
build_fixture ifunc.c ifunc -DIFUNC_MODE=1
build_fixture ifunc.c ifunc2 -DIFUNC_MODE=2
build_fixture ifunc.c ifunc_oracle -DIFUNC_MODE=1 -DIFUNC_APPLY_SELF=1
build_fixture ifunc.c ifunc2_oracle -DIFUNC_MODE=2 -DIFUNC_APPLY_SELF=1
# ifunc_tail: the same IFUNC, but reached by a tail `jmp pick_add@plt` from a
# non-inlined bridge instead of a direct call. This is uya-agent's
# __memcpy_chk+0x9 shape (`jmp .plt` IFUNC stub), which used to be rejected by
# the tail-jump whitelist even though the lowering already handled the slot.
build_fixture ifunc.c ifunc_tail -DIFUNC_MODE=1 -DIFUNC_TAIL
build_fixture ifunc.c ifunc_tail_oracle -DIFUNC_MODE=1 -DIFUNC_TAIL -DIFUNC_APPLY_SELF=1
# ifunc_skip: the same IFUNC, but pick() also names a VEX implementation and
# mode 3 selects it. The reachable lift must discover it from the resolver's
# own code, record it skipped instead of aborting on the VEX bytes, and leave
# it out of the dispatcher: selecting it traps reason 4. See section 8c3.
build_fixture ifunc.c ifunc_skip -DIFUNC_MODE=3 -DIFUNC_HAVE_AVX=1
# ifunc_ptr: a static non-PIE program that uses one IFUNC two ways: a direct
# `call pick_add@plt` and a `call *fnptr` where fnptr holds the IFUNC's .plt
# stub address. The stub address is exactly what glibc's __add_to_environ puts
# in the comparator it passes to __tfind; the dispatcher must recognise it and
# follow the same IRELATIVE slot. The oracle build applies the table itself.
build_fixture ifunc_ptr.c ifunc_ptr -DIFUNC_MODE=2
build_fixture ifunc_ptr.c ifunc_ptr_oracle -DIFUNC_MODE=2 -DIFUNC_APPLY_SELF=1
# ifunc_ptr_skip: the pointer-only variant selects the VEX candidate. The
# unreachable force_plt call exists only so the linker emits the .plt stub the
# pointer names; the trap must land on impl_avx, not on the stub.
build_fixture ifunc_ptr.c ifunc_ptr_skip -DIFUNC_MODE=3 -DIFUNC_HAVE_AVX=1 \
    -DIFUNC_PTR_ONLY=1
# funcptr / funcptr_skip: one supported implementation (op_sse2, a plain `lea`)
# and one VEX-encoded one (op_avx, explicit .byte so the bytes are fixed),
# selected through a function pointer so neither is statically reachable. The
# default build calls op_sse2 and must run like the native binary; funcptr_skip
# calls op_avx and must trap reason 4 at it because --lift-all skipped it. See
# section 8c2.
build_fixture funcptr.c funcptr
build_fixture funcptr.c funcptr_skip -DFUNCPTR_CALL_AVX=1
# startref: _start loads a helper function address into a register and calls
# it indirectly -- the shape a static crt uses for `mov $main,%rdi` before
# __libc_start_main calls it. The helper has no direct reference, so only the
# entry-reference discovery pass can seed it. startref_data is the negative
# variant: the same `_start` loads a data address, which must not be seeded.
# See section 8c4.
build_fixture startref.c startref
build_fixture startref.c startref_data -DSTARTREF_DATA=1
# addrfunc: an ordinary reachable function takes a callback's address with a
# RIP-relative LEA and passes it to a pthread_once-like helper. The callback is
# never called directly, so only the general address-taken pass can seed it.
# addrfunc_data additionally names a data object placed in .text: an exact
# STT_OBJECT start inside an executable section must stay out of the lifted
# set. -fPIE makes gcc spell the address as `lea sym(%rip)`, not `mov $sym`.
# See section 8c5.
build_fixture addrfunc.c addrfunc -fPIE
build_fixture addrfunc.c addrfunc_data -DADDRFUNC_DATA=1 -fPIE
# addrfunc_avx: the same materialised callback, but the callback begins with a
# VEX encoding. The address-materialised seed is a candidate, so the reachable
# lift records it skipped; calling it must still trap reason 4 at its address.
build_fixture addrfunc.c addrfunc_avx -DADDRFUNC_AVX=1 -fPIE
# The same bytes with a direct call: a direct target must stay a hard error,
# so the candidate mark from the materialised address must not win.
build_fixture addrfunc.c addrfunc_avx_direct -DADDRFUNC_AVX=1 -DADDRFUNC_AVX_DIRECT=1 -fPIE
# vtable: the only reference to vtable_cb is an aligned pointer word in a
# .data.rel.ro table; no instruction names it. The same table also holds a
# pointer to a data object, which must not be seeded as a function. See 8c6.
build_fixture vtable.c vtable -fPIE
# fini_zero / fini_bad: the crt-shaped zero-sized .fini entry (_fini in its own
# executable section with st_size 0). fini_zero ends in a ret and must lift, its
# end decoded from the bytes; fini_bad has no terminator and must stay a hard
# error instead of a guessed size (docs/semantics.md 1 and 12.3).
build_fixture fini_zero.c fini_zero
build_fixture fini_bad.c fini_bad
# init_array: a static ET_EXEC whose .init_array/.fini_array entries name
# zero-sized `.text` stubs (the frame_dummy shape), with _start walking both
# arrays so native and lifted runs have the same observable output.
# init_bad / init_many / init_oob: malformed static tables that must be refused
# deterministically (size not a multiple of 8, over LF_INITFN_MAX, and a slot
# outside every module image).
build_fixture init_array.c init_array
# init_parity: a DSO whose .init_array constructor spills a 16-byte vector with
# movaps and records rbp & 15; init_parity_main links it as DT_NEEDED and exits
# 0 only if the constructor ran and its parity was SysV call parity (8 on
# entry, so rbp % 16 == 0 in the body). ifunc_parity is the static IRELATIVE
# analogue for the direct wrapper's resolver call. Both catch a host frame that
# enters with rsp 16-byte aligned (Chromium's first trap: reason 6 at
# movaps -0x10/-0x30(%rbp)).
build_fixture ifunc_parity.c ifunc_parity -fno-omit-frame-pointer
if lock "$GCC" -shared -fPIC -O1 -nostdlib -fno-omit-frame-pointer \
        -fcf-protection=none -fno-stack-protector \
        -Wl,-z,nopack-relative-relocs -Wl,-soname,libinitparity.so \
        tests/fixtures/init_parity.c \
        -o "$FIXTURES/libinitparity.so" >"$BUILD/initparity-dso.log" 2>&1; then
    ok "built $FIXTURES/libinitparity.so"
else
    cat "$BUILD/initparity-dso.log"
    bad "cannot build the libinitparity.so fixture"
fi
if lock "$GCC" -pie -O1 -nostdlib -fno-omit-frame-pointer \
        -fcf-protection=none -fno-stack-protector -Wl,-e,_start \
        -Wl,-z,nopack-relative-relocs -Wl,-rpath,'$ORIGIN' -L"$FIXTURES" \
        tests/fixtures/init_parity_main.c -linitparity \
        -o "$FIXTURES/init_parity_main" >"$BUILD/initparity-main.log" 2>&1; then
    ok "built $FIXTURES/init_parity_main"
else
    cat "$BUILD/initparity-main.log"
    bad "cannot build the init_parity_main fixture"
fi
build_fixture init_bad.c init_bad
build_fixture init_many.c init_many
build_fixture init_oob.c init_oob
# midjump / midjump_bad: hot/cold splitting points a direct jump at a block
# inside a sized function (uya-agent's `jmp uw_update_context_1.cold+0x5`).
# The target is not a symbol entry but is a real instruction boundary, so it
# must lift as its own entry bounded by the containing st_size; a target two
# bytes into an instruction is not a boundary and must stay a hard error.
build_fixture midjump.c midjump
build_fixture midjump_bad.c midjump_bad
# midjcc / midjcc_bad: the conditional form of the same rule (uya-agent's
# `je __libc_message.cold` at 0x8618b9). A jcc into another sized function's
# middle block must seed that boundary as its own entry while keeping both
# successors (fall-through and taken), in the rel8 and rel32 spellings; a jcc
# two bytes into an instruction is not a boundary and must stay a hard error.
build_fixture midjcc.c midjcc
build_fixture midjcc_bad.c midjcc_bad
# condpad: the glibc checked-wrapper shape with 0x37 bytes of alignment NOPs
# between the terminal `jb` and the next lifted entry (libc.so.6 0xa3ac0).
build_fixture condpad.c condpad
# vexskip: one decodable VEX.256 instruction (vmovdqu (%rdi),%ymm0) the direct
# 128-bit lowering refuses by name. It pins both the default hard refusal and
# the --skip-undecodable discovery skip that turns the body into a hole.
build_fixture vexskip.c vexskip
# libexportlimit.so: four exported functions, built shared so .dynsym has a
# small deterministic STT_FUNC/GLOBAL/DEFAULT count for --max-exports checks.
if lock "$GCC" -shared -fPIC -O1 -nostdlib tests/fixtures/exportlimit.c \
        -o "$FIXTURES/libexportlimit.so" >"$BUILD/exportlimit-build.log" 2>&1; then
    ok "built $FIXTURES/libexportlimit.so"
else
    cat "$BUILD/exportlimit-build.log"
    bad "cannot build the libexportlimit.so fixture"
fi
# libpltweak.so / libpltvex.so: two .plt tail-jump shapes the direct emitter
# must lower as reason-4 traps: a shared library's tail jump through its own
# weak undefined PLT slot (kind 3), and a shared library's tail jump through
# its own PLT to an exported VEX.256 target that --skip-undecodable skips
# (kind 0 into a skipped body). Neither may be a hard emitter error.
if lock "$GCC" -shared -fPIC -nostdlib tests/fixtures/pltweak.s \
        -o "$FIXTURES/libpltweak.so" >"$BUILD/pltweak-build.log" 2>&1; then
    ok "built $FIXTURES/libpltweak.so"
else
    cat "$BUILD/pltweak-build.log"
    bad "cannot build the libpltweak.so fixture"
fi
if lock "$GCC" -shared -fPIC -O1 -nostdlib tests/fixtures/pltvex.c \
        -o "$FIXTURES/libpltvex.so" >"$BUILD/pltvex-build.log" 2>&1; then
    ok "built $FIXTURES/libpltvex.so"
else
    cat "$BUILD/pltvex-build.log"
    bad "cannot build the libpltvex.so fixture"
fi
# --- 8x. glibc dynamic-PIE TLS: the direct backend must copy every module's
# PT_TLS .tdata init image into that module's block in the static-TLS window --
# the ld.so step the IR chain emits as @x64_load_tls, and the one the direct
# backend used to lack. Without it a `.tdata`-initialised __thread variable
# reads 0: glibc's locale pointer (in libc.so.6's .tdata) chained into a
# null-base dereference, Chrome's "bad guest address 0xa8". This leg lifts a
# -nostartfiles PIE that reads an initial-exec DSO __thread (tlsdso.c), an errno
# IE-TLS slot and strerror_r's locale string; it exits 107 only when the copy put
# all three initializers where the guest reads them. Native exit is 107 too, so
# the oracle and the assertion are the same number. See docs/chrome-second-wall.md
# section 8.
say "8x: the direct backend copies PT_TLS .tdata into the static-TLS window"
LIBCDIR=$(dirname "$("$GCC" -print-file-name=libc.so.6)")
if lock "$GCC" -shared -fPIC -O1 -ftls-model=initial-exec \
        -Wl,-soname,libtlsdso.so tests/fixtures/tlsdso.c \
        -o "$FIXTURES/libtlsdso.so" >"$BUILD/tlsdso-build.log" 2>&1; then
    ok "built $FIXTURES/libtlsdso.so"
else
    cat "$BUILD/tlsdso-build.log"
    bad "cannot build the libtlsdso.so fixture"
fi
if lock "$GCC" -O1 -fPIE -pie -nostartfiles tests/fixtures/tlsrepro.c \
        -L"$PWD/$FIXTURES" -ltlsdso -Wl,-rpath,"$PWD/$FIXTURES" \
        -o "$FIXTURES/tlsrepro" >"$BUILD/tlsrepro-build.log" 2>&1; then
    ok "built $FIXTURES/tlsrepro"
else
    cat "$BUILD/tlsrepro-build.log"
    bad "cannot build the tlsrepro fixture"
fi
if [ -x "$FIXTURES/tlsrepro" ]; then
    native_rc=0
    lock "$FIXTURES/tlsrepro" >"$BUILD/tlsrepro.native.out" 2>&1 || native_rc=$?
    if [ "$native_rc" -eq 107 ]; then
        ok "tlsrepro exits 107 natively (errno + locale + DSO __thread)"
    else
        bad "tlsrepro native exit $native_rc, want 107"
    fi
    if lock ./"$BUILD/x64lang" "$FIXTURES/tlsrepro" --backend=direct --soft-mmu \
            --skip-undecodable --recover-entries \
            --lib-path "$LIBCDIR" --lib-path "$PWD/$FIXTURES" \
            -o "$BUILD/tlsrepro.wasm" >"$BUILD/tlsrepro.lift.log" 2>&1; then
        ok "the direct backend lifted tlsrepro ($(wc -c <"$BUILD/tlsrepro.wasm") bytes)"
    else
        cat "$BUILD/tlsrepro.lift.log"
        bad "the direct backend failed to lift tlsrepro"
    fi
    if [ -s "$BUILD/tlsrepro.wasm" ]; then
        if lock "$NODE" tests/direct_host.mjs "$BUILD/tlsrepro.wasm" \
                --expect-exit 107 >"$BUILD/tlsrepro.run.log" 2>&1; then
            ok "the lifted tlsrepro exits 107 (DSO + libc .tdata copied)"
        else
            cat "$BUILD/tlsrepro.run.log"
            bad "the lifted tlsrepro did not exit 107"
        fi
    fi
fi
# skip0tail: a direct tail jump to a skipped function whose body could not be
# bounded (its first byte is an SSSE3/SSE4 0f 3a encoding), so its discovery
# skip row has size 0; --skip-undecodable --lift-all must still lower the jump
# to the reason-4 trap path instead of failing the emitter's address lookup.
if lock "$GCC" -nostdlib -static -no-pie -fno-pic \
        -o "$FIXTURES/skip0tail" tests/fixtures/skip0tail.s \
        >"$BUILD/skip0tail-build.log" 2>&1; then
    ok "built $FIXTURES/skip0tail"
else
    cat "$BUILD/skip0tail-build.log"
    bad "cannot build the skip0tail fixture"
fi
# prefixjcc: a jcc inside a function jumps over a 0x66 legacy prefix byte; the
# target is a prefix-skipped mid-function entry, so the block model must treat
# it as an external call edge instead of rejecting the function's boundary.
if lock "$GCC" -nostdlib -static -no-pie -fno-pic \
        -o "$FIXTURES/prefixjcc" tests/fixtures/prefixjcc.s \
        >"$BUILD/prefixjcc-build.log" 2>&1; then
    ok "built $FIXTURES/prefixjcc"
else
    cat "$BUILD/prefixjcc-build.log"
    bad "cannot build the prefixjcc fixture"
fi
# midind / midind_bad: an indirect jump/call whose target is a basic-block
# leader inside the containing function's own body (uya-agent's compiled switch
# at 0x85b54f dispatches through a table of local labels). The dispatcher must
# carry the block address, not only symbol entries, and the containing
# function's synthetic entry must switch on %st.rip; a target two bytes into an
# instruction is never a leader and must stay a reason-4 trap.
build_fixture midind.c midind
build_fixture midind_bad.c midind_bad
# jmpind / jmpind_bad: an indirect *jump* that leaves the function. The target is
# another lifted function's entry, reached through an absolute .data table, a
# `lea`-taken address and a slot written at run time, so the block plan, the
# funcref table and the dispatcher's unknown-target fallback all have to agree;
# a jump through a null pointer matches no entry and stays the reason-4 trap.
build_fixture jmpind.c jmpind
build_fixture jmpind_bad.c jmpind_bad
# lockskip / lockskip_bad: a jcc that lands just past a LOCK prefix (uya-agent's
# `74 01` at 0x8b6602, inside _dl_mcount). The target is not an instruction
# boundary of the containing symbol's own decode, but it is the first byte after
# a run of legacy prefixes, so it is a real instruction start: the taken edge
# gets its own entry while the fall-through keeps the locked RMW. A jcc into the
# locked instruction's displacement has no prefix run before it and must stay a
# hard error with the exact bytes.
build_fixture lockskip.c lockskip
build_fixture lockskip_bad.c lockskip_bad
# backedge: a lifted function whose first instruction is also a branch target.
# The whole function can be a loop (`backedge_entry`) and _dl_mcount's hot/cold
# fragments both start at a loop latch (`backedge_fragA`/`backedge_fragB`
# inside `backedge_container`). Emitting the guest `L<addr>` label as the LLVM
# entry block gives that block a predecessor, which every LLVM consumer
# rejects; the emitter must put a synthetic, predecessor-free block in front.
build_fixture backedge.c backedge
# callseed / callseed_stripped: a direct call target with no symbol at all
# (musl's __syscall_ret in a stripped libc, `call libc+0x4229a`). The fixture
# calls its static helper twice, so the seeded address must be lifted exactly
# once and serve both call sites. callseed_stripped is the same binary with
# that one symbol removed: the named spelling must lift unchanged (no
# synthesized entry, same function count as before), and the stripped spelling
# must synthesize the address it no longer names. See section 8q.
build_fixture callseed.c callseed
# callseed_cap: the same shape with a body no symbol and no terminator bounds
# (a long straight line of arithmetic), so the seed must stop at its cap with a
# clear error instead of decoding into the next function. See section 8q.
build_fixture callseed_cap.c callseed_cap
# jumptable / jumptable_bad: a relative-32 jump table, the PIE/DSO switch
# shape uya-agent's __strncmp_sse2 dispatches through at 0x88325a (table at
# 0xa12480): `lea table(%rip),%r10; movslq (%r10,%rdi,4),%rax; add %r10,%rax;
# jmp *%rax` with signed 32-bit offsets from the table base. No absolute word
# in .rodata and no branch names a case, so only the relative-32 scan can put
# the labels in the dispatcher. jumptable_bad's entries point two bytes into an
# instruction and must stay a reason-4 trap. See section 8r.
build_fixture jumptable.c jumptable
build_fixture jumptable_bad.c jumptable_bad
# jumptable_cold is the same relative-32 table in a module with no .symtab, where
# one case label sits *behind the terminator that ends the synthesised body*.
# With no symbol to state a size, lf_bound_linear stops at the first dominating
# ret, so the cold label is decoded by nobody: lf_seed_rel32_tables records it,
# lf_mark_leaders finds no instruction to promote, and the indirect jump traps
# reason 4 on the target. That is Alpine's /usr/bin/git (stripped with
# `strip --strip-all`) at wt_status_print 0x2bd450 / table 0x3673a8 / cold labels
# 0x2bd5a0, 0x2bd8c8 and 0x2bd900 -- the firmware's `git status --porcelain` exit
# 132. Keep both spellings: the unstripped binary only to read the label
# addresses (strip does not move code), the stripped one as the lift input. See
# section 8r2.
build_fixture jumptable_cold.c jumptable_cold
# jumptable_big: the same relative-32 table in a .rodata section at and above
# the old 16 MiB whole-section scan ceiling (LF_MAX_DATA_SCAN; Chromium's
# .rodata is 0x1094908 = 17,385,736 B). The three pad sizes give exact .rodata
# sizes 0xffffff (16 MiB - 1), 0x1000000 (16 MiB) and 0x1100000 (17 MiB).
# dataptr_big: an absolute 8-byte function pointer past the 16 MiB mark of a
# .data section, exercising the windowed absolute-word scan in both the
# sized-symbol and the stripped pass. See section 8r3.
build_fixture jumptable_big.c jumptable_big_16m1 -DJT_PAD_BYTES=16777199
build_fixture jumptable_big.c jumptable_big_16m -DJT_PAD_BYTES=16777200
build_fixture jumptable_big.c jumptable_big_17m -DJT_PAD_BYTES=17825776
build_fixture dataptr_big.c dataptr_big
if command -v objcopy >/dev/null; then
    lock cp "$FIXTURES/jumptable_cold" "$FIXTURES/jumptable_cold_stripped"
    if lock objcopy --strip-all "$FIXTURES/jumptable_cold_stripped"; then
        ok "built $FIXTURES/jumptable_cold_stripped (no .symtab, the git shape)"
    else
        bad "cannot strip the jumptable_cold fixture"
    fi
    lock cp "$FIXTURES/dataptr_big" "$FIXTURES/dataptr_big_stripped"
    if lock objcopy --strip-all "$FIXTURES/dataptr_big_stripped"; then
        ok "built $FIXTURES/dataptr_big_stripped (no .symtab, the stripped shape)"
    else
        bad "cannot strip the dataptr_big fixture"
    fi
else
    bad "objcopy is missing: cannot build the stripped jumptable_cold/dataptr_big fixtures"
fi
if command -v objcopy >/dev/null; then
    lock cp "$FIXTURES/callseed" "$FIXTURES/callseed_stripped"
    if lock objcopy --strip-symbol=callseed_inner "$FIXTURES/callseed_stripped"; then
        ok "built $FIXTURES/callseed_stripped (without callseed_inner)"
    else
        bad "cannot strip callseed_inner from the callseed fixture"
    fi
    lock cp "$FIXTURES/callseed_cap" "$FIXTURES/callseed_cap_stripped"
    if lock objcopy --strip-symbol=callseed_cap_blob \
            "$FIXTURES/callseed_cap_stripped"; then
        ok "built $FIXTURES/callseed_cap_stripped (without callseed_cap_blob)"
    else
        bad "cannot strip callseed_cap_blob from the callseed_cap fixture"
    fi
else
    bad "objcopy is missing: cannot build the stripped callseed fixtures"
fi
# cpuid: the fixed guest CPUID model (docs/semantics.md 2.10). The native run
# prints the host's leaves on purpose; only the lifted run is compared, and it
# is compared against the model in tests/expected/cpuid.out, never against
# native output.
build_fixture cpuid.c cpuid
# i128: the 64x64->128 product whose wasm32 lowering is the compiler-rt
# __multi3 helper. -O1 keeps gcc's mulq/imulq for the volatile-table cases;
# section 8m links the lifted IR at -O0 on purpose, which is where the helper
# is requested.
build_fixture i128.c i128
# fences: 0f ae /5, /6 and /7 (lfence, mfence, sfence) in a single inline-asm
# block with known registers, known flags, a store before the fence and a
# reload after it. Section 8m requires the native, lifted-native and wasm32
# runs to agree byte-for-byte and to keep the fixed exit status.
build_fixture fences.c fences
# movnti: 0f c3, the non-temporal GPR store. Raw .byte sequences keep the six
# encodings (32/64-bit, disp8, unaligned, REX.R source, REX.B base) independent
# of what gcc emits, and the fixture prints the bytes the store left behind plus
# the five flags it must not touch. Section 8m2 requires native, lifted-native
# and wasm32 to agree; before this opcode was decoded the lift failed with
# "unsupported two-byte opcode 0x0f c3" and a stripped static busybox (musl's
# memset streams its large-size path through movnti) could not be lifted at all.
build_fixture movnti.c movnti
# x87gap: a body the FPU model refuses (db e0 fneni, a raw byte so the encoding
# does not depend on gcc's choice of x87 form) plus one VEX2 encoding.
# Under --lift-all the function must be recorded skipped with the feature name
# "x87 FP (unmodelled)", left out of the lifted module, and a call into it must
# trap reason 4 at its address -- while a supported x87 form (or any other
# instruction) keeps its hard error. The entry variant puts the same bytes in
# _start, which may never be skipped: that lift must stay a hard failure.
# Section 8m3 pins all three.
build_fixture x87gap.c x87gap
build_fixture x87gap.c x87gap_call -DX87GAP_CALL=1
build_fixture x87gap.c x87gap_call_fp -DX87GAP_CALL_FP=1
build_fixture x87gap.c x87gap_entry -DX87GAP_ENTRY=1
build_fixture x87lock.c x87lock
build_fixture x87arith.c x87arith
# xsavedirect: the XSAVE family on the direct path (and, via the auto-corpus,
# in the IR roundtrip). xsavec/xsaves/xrstors are not executed there -- this
# host does not advertise them (SIGILL natively); the decode tests cover the
# bytes and the model lowers all six identically. xsavedirect_align is the
# 64-byte alignment trap (native 139, lifted reason 6).
build_fixture xsavedirect.c xsavedirect
build_fixture xsavedirect.c xsavedirect_align -DXS_ALIGN
# addr67: the 0x67 address-size prefix -- the 32-bit base forms (mov (%eax),%rax,
# its store, a disp8, a 16-bit immediate store) and the string family with
# ESI/EDI/ECX, every case carrying a poison value above bit 31 of the base so an
# ignored prefix addresses memory outside the image.
build_fixture addr67.c addr67
# x87int: the integer side of the same model (fild/fist/fistp/fisttp at m32int
# and m64int, all four control-word rounding modes, and the stack effect of
# each form). The real FPU is the oracle, so the records are also pinned as
# literals: p53 is 2^53+1 (exact in 80 bits, and 2 after the default rounding
# to i64), and i64min is the one value that only fits when the bound check
# looks at the magnitude rather than at the exponent.
# Section 8m5.
build_fixture x87int.c x87int
# x87cmp: the compare group on the direct path (the IR leg is the `x87cmp`
# differential in insns.sh). x87.c cannot cover it here: its first x87 form is
# fxsave, which the direct backend does not lift, so the compare regression
# needs its own fixture. The records are the five EFLAGS bits, the status word
# (TOP included, so the pop shows), fxam's C2 surviving a compare, fnstsw's
# 16-bit write, and a Jcc/fcmovcc reading the flags.
build_fixture x87cmp.c x87cmp
# x87fist: fist/fistp/fisttp where the magnitude is below one -- the range the
# direct model used to answer with the integer indefinite because the
# significand split shifts by 63 - e and wasm masks that shift once e is
# negative. Direct-only: the IR path refuses an out-of-range conversion by
# design (x87arith.c6's xa_ext_to_int traps on a negative exponent), so it has
# no record for these cases; x87int.c keeps the in-range ones both paths model.
build_fixture x87fist.c x87fist
# x87zero: the zero encodings and the digit loop that depends on them.
build_fixture x87zero.c x87zero
# jtabs: an absolute jump table (`.quad case` in .rodata, the non-PIE shape).
# Every entry is a word the data scan reads as a code pointer, so the case
# labels were seeded as candidate function entries; a `jmp *` pushes no return
# address, so the dispatcher's entry-ABI check then rejected the caller's own
# frame (reason 8) -- how busybox's bc/dc/awk/find/hush/sort/stat died.
# Section 8m6 pins the block rows and the runtime result: jtabs_mid only adds
# up when it runs inside jtabs_switch's frame.
build_fixture jtabs.c jtabs
# busybox is stripped, so the jump-table scan that seeds the case labels is the
# stripped-pointer one (lf_seed_stripped_pointers synthesises a *candidate*
# entry, Func.cand). Keep a stripped copy: against an unstripped image the data
# scan has no sized symbol to accept and no trap reproduces at all.
if lock cp "$FIXTURES/jtabs" "$FIXTURES/jtabs_stripped" \
        && lock objcopy --strip-all "$FIXTURES/jtabs_stripped"; then
    ok "built $FIXTURES/jtabs_stripped (no .symtab, the busybox shape)"
else
    bad "cannot build the stripped jtabs fixture"
fi
# fnpsave: the shaped function-pointer store (`movq $impl,cell(%rip)`,
# `movq $impl,0x40(%rdi)`), the only static edge to the target. Section 8m7.
build_fixture fnpsave.c fnpsave
# mprotect: x86-64 syscall 10. The runtime validates the arguments and keeps a
# software page-permission table; read/write access is checked at every guest
# load/store (docs/semantics.md §6/§7). This non-faulting fixture stores
# through an mmap'd page, switches it to PROT_READ and reloads it, restores
# PROT_READ|PROT_WRITE, and pins len==0, misaligned addr, an unknown prot bit
# and a 64-bit addr+len overflow. Section 8n compares the native, lifted-native
# and wasm32 bytes; mprotect_sw.c covers the faulting half. mprotect_oracle is
# the native reference: Linux 6.12 answers the overflowing range with -ENOMEM
# before the wrap check, while the model's documented contract is -EINVAL, so
# only that reference substitutes the documented value. The lifted fixture
# never sees the macro.
build_fixture mprotect.c mprotect
build_fixture mprotect.c mprotect_oracle -DMPROTECT_NATIVE_ORACLE=1

# --- 2. the front end itself ----------------------------------------------
say "building x64lang with c6c"
if lock ./build.sh >"$BUILD/build.log" 2>&1; then
    ok "build.sh produced $BUILD/x64lang"
else
    cat "$BUILD/build.log"
    bad "build.sh failed"
fi

say "c6 unit tests (c6c -test)"
# One c6c process per module, not one process over the whole import closure.
# c6c's test registry is a fixed 512-slot table (src/parse.c6: static u32
# TESTS[512]) and it silently drops every test block registered past the cap,
# so one -test over the whole import closure can evict a module's tests while
# still printing "0 failure(s)". Each per-module invocation stays far below
# 512. The passes == N check still catches truncation inside a single closure:
# the summary's N is clamped with the registry, so only the PASS lines a module
# actually printed prove how many registered tests ran.
# The c99 backend is ONE module, not eight: `c99` -> src/x64/c99.c6, which
# #includes src/x64/c99/{ast,parse,emit,emit_cf,emit_int,emit_mem,emit_fp,
# emit_atomic}.c6 in dependency order and where every part declares
# `module x64.c99;` (same pattern as src/x64/lift.c6). A part is only ever
# #included: `-test src/x64/c99/ast.c6` on its own is a hard compile error
# (`此处要 ';'`), and the per-group entry points are forward-declared in
# emit.c6 and defined in sibling parts. So there is exactly one -test run
# (`c99` -> src/x64/c99.c6), never a per-file one; a failure there is the same
# hard failure (no new skip) the other modules get when they cannot compile.
unit_modules="types diag elf link decode ir machine lower lift hash wasm/encode wasm/lower wasm/blocks wasm/flags wasm/alu c99"
unit_tests=0
unit_passes=0
unit_failed=0
unit_counts=""
unit_nmodules=0
for unit_mod in $unit_modules; do
    # Most modules live under src/x64; hash is the first top-level module.
    unit_src="src/x64/$unit_mod.c6"
    if [ "$unit_mod" = hash ]; then
        unit_src="src/hash.c6"
    fi
    unit_nmodules=$((unit_nmodules + 1))
    # A module name can carry a subdirectory (wasm/encode) and a log filename
    # cannot, so flatten it: an unopenable redirect would read as a failure.
    log="$BUILD/test-unit-$(printf '%s' "$unit_mod" | tr '/' '-').log"
    if lock "$C6C" -I src -test "$unit_src" >"$log" 2>&1; then
        summary=$(grep -E '^[0-9]+ test\(s\), [0-9]+ failure\(s\)$' "$log" | tail -1)
        passes=$(grep -c '^PASS:' "$log")
        if [ -n "$summary" ]; then
            ran=$(printf '%s\n' "$summary" | sed -n 's/^\([0-9]*\) test(s), .*/\1/p')
            fails=$(printf '%s\n' "$summary" \
                | sed -n 's/^[0-9]* test(s), \([0-9]*\) failure(s)$/\1/p')
        else
            # c6c prints no summary when a module registers no tests at all.
            ran=0
            fails=0
        fi
        if [ "$fails" -eq 0 ] && [ "$passes" -eq "$ran" ]; then
            unit_tests=$((unit_tests + ran))
            unit_passes=$((unit_passes + passes))
            unit_counts="$unit_counts $unit_mod=$ran"
        else
            unit_failed=1
            tail -30 "$log"
            bad "unit tests: $unit_mod failed (${summary:-no summary}, $passes PASS lines)"
        fi
    else
        unit_failed=1
        tail -30 "$log"
        bad "unit tests: $unit_mod: c6c -test failed"
    fi
done
if [ "$unit_failed" -eq 0 ]; then
    ok "unit tests: $unit_tests test(s) across $unit_nmodules modules, 0 failure(s) \
($unit_passes PASS lines; per-module counts:$unit_counts)"
fi

say "dispatcher: @__x64_call is a sorted table plus a binary search, never a switch"
# One switch case per indirect target made @__x64_call a 216k-block function on
# a whole-program lift, which clang could not compile in reasonable time, so it
# is three parallel tables and one binary search now (src/x64/lift/dispatch.c6).
# This leg pins the emitted shape on the smallest fixture. The behavior of a hit
# is pinned by the nullcall, ifunc, midind, callstack and lift-all legs, which
# compare the lifted run against the native one; the frozen reason-4 miss is
# pinned by nullcall_live, badcall and midind_bad.
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" -o "$BUILD/dispatch.ll" --stats \
        >"$BUILD/dispatch.out" 2>"$BUILD/dispatch.err"; then
    ok "lifted hello for the dispatcher shape check"
else
    bad "x64lang failed on hello while checking the dispatcher"
fi
if [ -f "$BUILD/dispatch.ll" ]; then
    dispatch_n=$(sed -n 's/.*dispatcher=\([0-9]*\).*/\1/p' "$BUILD/dispatch.err" | head -1)
    dispatch_shape=$(dispatch_rows "$BUILD/dispatch.ll" "${dispatch_n:-0}")
    if [ "$dispatch_shape" = ok ]; then
        ok "the dispatcher table is strictly ascending with one fn and kind row per \
address (${dispatch_n:-0} row(s))"
    else
        bad "the dispatcher table is malformed: $dispatch_shape"
    fi
    # The @__x64_call body alone: awk stops at the next column-0 closing brace,
    # so a switch inside a lifted function can never satisfy these greps.
    awk '/^define void @__x64_call\(i64 %target, ptr %st\) \{$/ { inf = 1 }
         inf && /^\}/ { exit } inf' "$BUILD/dispatch.ll" >"$BUILD/dispatch.call"
    if [ -s "$BUILD/dispatch.call" ] \
            && ! grep -q 'switch i64' "$BUILD/dispatch.call" \
            && ! grep -qE 'label %c[0-9]+' "$BUILD/dispatch.call"; then
        ok "@__x64_call has no switch i64 and no per-case label"
    else
        bad "@__x64_call still dispatches with a switch"
    fi
    if grep -q 'phi i64' "$BUILD/dispatch.call" \
            && grep -q '@x64_dispatch_addr' "$BUILD/dispatch.call" \
            && grep -q '@x64_dispatch_fn' "$BUILD/dispatch.call"; then
        ok "@__x64_call binary-searches @x64_dispatch_addr and calls through @x64_dispatch_fn"
    else
        bad "@__x64_call does not search the dispatch table"
    fi
    if grep -qE '^  store i64 %target, ptr %t[0-9]+$' "$BUILD/dispatch.call"; then
        ok "a hit stores the matched target in %st.rip, where a guest call leaves it"
    else
        bad "a hit does not publish the target in %st.rip"
    fi
    if [ "$(grep -A1 -F '  call void @__x64_trap(i64 %target, i64 4)' \
              "$BUILD/dispatch.call" | tail -1)" = "  unreachable" ]; then
        ok "a target outside the table is still the frozen reason-4 trap"
    else
        bad "the dispatcher's unknown arm is not the reason-4 trap"
    fi
fi

say "CLI surface"
if lock ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
    ok "--version prints the version"
else
    bad "--version is wrong"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" --dump-symbols | grep -q ' _start$'; then
    ok "--dump-symbols lists _start"
else
    bad "--dump-symbols does not list _start"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" --dump-ir >"$BUILD/dump-ir.ll" \
        2>"$BUILD/dump-ir.err"; then
    if grep -q 'define i64 @_start' "$BUILD/dump-ir.ll"; then
        ok "--dump-ir prints the lifted module to stdout and exits 0"
    else
        bad "--dump-ir printed no @_start"
    fi
else
    bad "--dump-ir failed on hello: $(cat "$BUILD/dump-ir.err")"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" -o "$BUILD/hello.ll" --stats \
        2>"$BUILD/stats.log"; then
    stats_pat='^x64lang: stats functions=[0-9]+ instructions=[0-9]+ syscalls=2 traps=0'
    stats_pat="$stats_pat( modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+ dispatcher=[0-9]+)?$"
    if grep -qE "$stats_pat" "$BUILD/stats.log"; then
        ok "--stats reports hello's counters: $(grep -E '^x64lang: stats ' "$BUILD/stats.log")"
    else
        bad "--stats line is wrong: $(cat "$BUILD/stats.log")"
    fi
else
    bad "--stats failed on hello: $(cat "$BUILD/stats.log")"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" --dump-ir -o "$BUILD/dump-both.ll" \
        >"$BUILD/dump-stdout.ll" 2>/dev/null \
        && cmp -s "$BUILD/dump-stdout.ll" "$BUILD/dump-both.ll"; then
    ok "--dump-ir and -o emitted the same module"
else
    bad "--dump-ir and -o disagree or the command failed"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" >/dev/null 2>&1; then
    bad "an input without -o or --dump-ir must be a usage error"
else
    ok "an input without -o or --dump-ir is a usage error"
fi
if [ -e "$BUILD/x64lift" ] \
        && lock ./"$BUILD/x64lift" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
    ok "the x64lift compatibility alias runs the same binary"
else
    bad "build/x64lift is missing or does not behave like build/x64lang"
fi
if lock ./"$BUILD/x64lang" >/dev/null 2>&1; then
    bad "no arguments must be a usage error (non-zero exit)"
else
    ok "no arguments is a usage error"
fi

# --- 3. hello: lift, link with the real runtime, run ----------------------
say "hello: lift -> the real runtime on native -> compare stdout"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/hello" -o "$BUILD/hello.ll"; then
    ok "lifted hello"
else
    bad "x64lang failed on hello"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/hello.ll" -o /dev/null \
            2>"$BUILD/hello-verify.log"; then
        ok "LLVM verifier accepts hello.ll"
    else
        cat "$BUILD/hello-verify.log"
        bad "hello.ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/hello.ll" "$BUILD/hello.native" \
        >"$BUILD/hello-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/hello.native"
else
    cat "$BUILD/hello-link.log"
    bad "build-wasm.sh --native failed on the lifted hello IR"
fi
if [ -x "$BUILD/hello.native" ]; then
    hello_rc=0
    lock "$BUILD/hello.native" >"$BUILD/hello.native.out" 2>"$BUILD/hello.native.err" \
        || hello_rc=$?
    if [ "$hello_rc" -eq 0 ] && cmp -s "$BUILD/hello.native.out" "$EXPECTED/hello.out"; then
        ok "lifted hello printed the expected bytes and exited 0"
    else
        bad "lifted hello exited $hello_rc or printed the wrong bytes: \
$(cat "$BUILD/hello.native.out")"
    fi
fi

# --- 4. sumloop: a call, a loop, flags, and an exit code -------------------
say "sumloop: lift -> native reference -> compare exit codes"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/sumloop" -o "$BUILD/sumloop.ll"; then
    ok "lifted sumloop"
else
    bad "x64lang failed on sumloop"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/sumloop.ll" "$BUILD/sumloop.native" \
        >"$BUILD/sumloop-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/sumloop.native"
else
    cat "$BUILD/sumloop-link.log"
    bad "build-wasm.sh --native failed on the lifted sumloop IR"
fi
if [ -x "$BUILD/sumloop.native" ] && [ -x "$FIXTURES/sumloop" ]; then
    native_rc=0
    lock "$FIXTURES/sumloop" >"$BUILD/sumloop.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/sumloop.native" >"$BUILD/sumloop.native.out" \
        2>"$BUILD/sumloop.native.err" || lifted_rc=$?
    want_rc=$(cat "$EXPECTED/sumloop.exit")
    if [ "$lifted_rc" -eq "$want_rc" ] && [ "$native_rc" -eq "$want_rc" ]; then
        ok "lifted exit code $lifted_rc matches the native binary ($native_rc)"
    else
        bad "exit codes differ: lifted=$lifted_rc native=$native_rc want=$want_rc"
    fi
    # Also cross-check against qemu when it is installed: a second execution
    # engine must agree on the guest's observable result.
    if command -v qemu-x86_64 >/dev/null; then
        qemu_rc=0
        lock qemu-x86_64 "$FIXTURES/sumloop" >/dev/null 2>/dev/null || qemu_rc=$?
        if [ "$qemu_rc" -eq "$want_rc" ]; then
            ok "qemu-x86_64 agrees on exit code $qemu_rc"
        else
            bad "qemu-x86_64 exit code $qemu_rc != $want_rc"
        fi
    fi
fi

# --- 4b. aluops: wide operands and flags ----------------------------------
say "aluops: 8/32/64-bit ALU, flags and cdqe, compared with native"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/aluops" -o "$BUILD/aluops.ll"; then
    ok "lifted aluops"
else
    bad "x64lang failed on aluops"
fi
# Guest memory must be volatile (coding-style 10): aluops spills through the
# guest stack, so a non-volatile emitter would show up here.
if grep -q 'load volatile i64' "$BUILD/aluops.ll" \
        && grep -q 'store volatile i64' "$BUILD/aluops.ll"; then
    ok "guest loads and stores are emitted volatile"
else
    bad "guest memory accesses are not volatile in $BUILD/aluops.ll"
fi
# Guest functions are named x64_<addr>_<name> (coding-style 10), so a name
# collision between two static functions of the same name cannot happen.
if grep -qE '^define internal void @x64_[0-9a-f]{16}_' "$BUILD/aluops.ll"; then
    ok "guest functions are named x64_<addr>_<name>"
else
    bad "guest function names do not carry the guest address"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/aluops.ll" "$BUILD/aluops.native" \
        >"$BUILD/aluops-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/aluops.native"
else
    cat "$BUILD/aluops-link.log"
    bad "build-wasm.sh --native failed on the lifted aluops IR"
fi
if [ -x "$BUILD/aluops.native" ] && [ -x "$FIXTURES/aluops" ]; then
    native_rc=0
    lock "$FIXTURES/aluops" >"$BUILD/aluops.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/aluops.native" >"$BUILD/aluops.native.out" \
        2>"$BUILD/aluops.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq 45 ] && [ "$native_rc" -eq 45 ]; then
        ok "lifted exit code $lifted_rc matches the native binary ($native_rc)"
    else
        bad "aluops exit codes differ: lifted=$lifted_rc native=$native_rc want=45"
    fi
fi

# --- 4bb. wide16: the 0x66 16-bit operand forms ----------------------------
# Every 16-bit form the decoder models is on this path: the partial register
# writes, the 16-bit ALU and shift flags, cbw/cwd, pushw/popw, movzx/movsx and
# the 0x67+0x66 pair. The fixture prints one record per check, so the diff is
# the contract: a wrong width, a dropped upper-48 merge or a flag taken from
# the wrong bit shows up as a byte difference, not as an expected string.
say "wide16: 0x66 16-bit operands, compared with native"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/wide16" -o "$BUILD/wide16.ll"; then
    ok "lifted wide16"
else
    bad "x64lang failed on wide16"
fi
if grep -q 'store volatile i16' "$BUILD/wide16.ll" \
        && grep -q 'load volatile i16' "$BUILD/wide16.ll" \
        && grep -q '= add i16' "$BUILD/wide16.ll" \
        && grep -q '= icmp eq i16' "$BUILD/wide16.ll"; then
    ok "the IR carries 16-bit loads, stores, arithmetic and flags"
else
    bad "the wide16 IR is missing its 16-bit accesses or flags"
fi
# The partial-write merge is the whole point: a 16-bit register write must only
# replace the low half, which shows up as the keep mask 0xffffffffffff0000.
if grep -q '18446744073709486080' "$BUILD/wide16.ll"; then
    ok "16-bit register writes merge instead of clobbering the upper 48 bits"
else
    bad "the wide16 IR has no 16-bit read-modify-write merge"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/wide16.ll" "$BUILD/wide16.native" \
        >"$BUILD/wide16-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/wide16.native"
else
    cat "$BUILD/wide16-link.log"
    bad "build-wasm.sh --native failed on the lifted wide16 IR"
fi
if [ -x "$BUILD/wide16.native" ] && [ -x "$FIXTURES/wide16" ]; then
    native_rc=0
    lock "$FIXTURES/wide16" >"$BUILD/wide16.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/wide16.native" >"$BUILD/wide16.native.out" \
        2>"$BUILD/wide16.native.err" || lifted_rc=$?
    records=$(wc -l <"$BUILD/wide16.gcc.out")
    if [ "$records" -gt 0 ] && cmp -s "$BUILD/wide16.gcc.out" "$BUILD/wide16.native.out"; then
        ok "stdout is byte-for-byte identical ($records records)"
    else
        bad "wide16 stdout differs from the native reference"
        diff -u "$BUILD/wide16.gcc.out" "$BUILD/wide16.native.out" | head -40
    fi
    if [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "exit codes agree: $lifted_rc"
    else
        bad "wide16 exit codes differ: lifted=$lifted_rc native=$native_rc"
    fi
fi

# --- 4bbc. cdqo: the 0x98/0x99 accumulator sign extensions ----------------
# The family's write width is its semantics: cwde/cdq write 32 bits and clear
# the upper half of the destination, cbw/cwd write 16 and merge into the upper
# 48, cdqe/cqo write all 64. Every encoding runs as .byte over the 8/16/32-bit
# boundary seeds with nonzero upper bits in rax and three different rdx seeds,
# and each record carries the *whole* rax and rdx after the instruction plus
# the CF/PF/ZF/SF/OF set on both sides (pushf/popf are outside the subset, so
# the fixture reads them with setcc). A wrong width, a wrong sign bit or a flag
# write is therefore a byte diff against the same ELF running natively, never a
# hand-written expectation; the native run also folds "no form changed a flag"
# into its own record (flagdiff:00).
say "cdqo: 0x98/0x99 sign extensions, compared with native"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/cdqo" -o "$BUILD/cdqo.ll"; then
    ok "lifted cdqo"
else
    bad "x64lang failed on cdqo"
fi
# Both write widths must be visible in the IR: the 32-bit clear mask for
# cwde/cdq and the 16-bit keep mask for the merging cbw/cwd forms. Their
# absence would mean one width was used for the whole family.
if grep -q '4294967295' "$BUILD/cdqo.ll" \
        && grep -q '18446744073709486080' "$BUILD/cdqo.ll" \
        && grep -q '= ashr i16' "$BUILD/cdqo.ll" \
        && grep -q '= ashr i32' "$BUILD/cdqo.ll" \
        && grep -q '= ashr i64' "$BUILD/cdqo.ll"; then
    ok "the IR carries the 32-bit clear, the 16-bit merge and all three sign widths"
else
    bad "the cdqo IR is missing a write width"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/cdqo.ll" "$BUILD/cdqo.native" \
        >"$BUILD/cdqo-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/cdqo.native"
else
    cat "$BUILD/cdqo-link.log"
    bad "build-wasm.sh --native failed on the lifted cdqo IR"
fi
if [ -x "$BUILD/cdqo.native" ] && [ -x "$FIXTURES/cdqo" ]; then
    native_rc=0
    lock "$FIXTURES/cdqo" >"$BUILD/cdqo.gcc.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/cdqo.native" >"$BUILD/cdqo.native.out" \
        2>"$BUILD/cdqo.native.err" || lifted_rc=$?
    records=$(wc -l <"$BUILD/cdqo.gcc.out")
    if [ "$records" -gt 0 ] && cmp -s "$BUILD/cdqo.gcc.out" "$BUILD/cdqo.native.out"; then
        ok "stdout is byte-for-byte identical ($records records)"
    else
        bad "cdqo stdout differs from the native reference"
        diff -u "$BUILD/cdqo.gcc.out" "$BUILD/cdqo.native.out" | head -40
    fi
    if grep -q '^flagdiff:00$' "$BUILD/cdqo.gcc.out"; then
        ok "no form changed a modelled flag on hardware (flagdiff 0)"
    else
        bad "the native cdqo reference reports a flag change"
    fi
    if [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "exit codes agree: $lifted_rc"
    else
        bad "cdqo exit codes differ: lifted=$lifted_rc native=$native_rc"
    fi
fi

# --- 4c. fsgs: the FS/GS segment bases and arch_prctl ----------------------
# Every TLS access a static glibc program makes is one of these:
# arch_prctl(ARCH_SET_FS, base) followed by `mov %fs:0x28,%rax` (the stack
# canary) or its store mirror. The fixture drives the whole contract -- both
# bases, the 64- and 32-bit canary reads, a base+disp read, the store, the
# ineffectual `lea %fs:` override, -EFAULT/-EINVAL/-EPERM, and the glibc
# mmap-then-set pattern -- and prints one line per check, so the lifted run is
# compared byte for byte with the same ELF executed natively.
say "fsgs: FS/GS segment bases, arch_prctl and the 0x64/0x65 overrides"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/fsgs" -o "$BUILD/fsgs.ll"; then
    ok "lifted fsgs"
else
    bad "x64lang failed on fsgs"
fi
# The bases live in %x64.state (members 3 and 4) and only the memory path adds
# them; the lea path must not, so the fixture's lea_fs_no_base line is the
# semantic check and this is the structural one.
if grep -q 'getelementptr %x64.state, ptr %st, i32 0, i32 3' "$BUILD/fsgs.ll" \
        && grep -q 'getelementptr %x64.state, ptr %st, i32 0, i32 4' "$BUILD/fsgs.ll"; then
    ok "fsgs.ll reads both segment bases out of %x64.state"
else
    bad "fsgs.ll does not read the FS/GS bases from %x64.state"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/fsgs.ll" "$BUILD/fsgs.native" \
        >"$BUILD/fsgs-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/fsgs.native"
else
    cat "$BUILD/fsgs-link.log"
    bad "build-wasm.sh --native failed on the lifted fsgs IR"
fi
if [ -x "$BUILD/fsgs.native" ] && [ -x "$FIXTURES/fsgs" ]; then
    native_rc=0
    lock "$FIXTURES/fsgs" >"$BUILD/fsgs.gcc.out" 2>"$BUILD/fsgs.gcc.err" || native_rc=$?
    lifted_rc=0
    lock "$BUILD/fsgs.native" >"$BUILD/fsgs.native.out" \
        2>"$BUILD/fsgs.native.err" || lifted_rc=$?
    if [ "$native_rc" -eq 0 ] && [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "lifted fsgs exit code $lifted_rc matches the native binary"
    else
        bad "fsgs exit codes differ: lifted=$lifted_rc native=$native_rc want=0"
    fi
    if cmp -s "$BUILD/fsgs.gcc.out" "$BUILD/fsgs.native.out"; then
        ok "lifted fsgs printed the same bytes as the native binary"
    else
        diff "$BUILD/fsgs.gcc.out" "$BUILD/fsgs.native.out" | head -20
        bad "fsgs output differs between the native and lifted runs"
    fi
fi
# The same ELF on wasm32, where the runtime is the only thing that can carry
# the bases: it is where sys_arch_prctl actually runs.
if lock ./scripts/build-wasm.sh "$FIXTURES/fsgs" "$BUILD/fsgs.wasm" \
        >"$BUILD/fsgs-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/fsgs.wasm"
else
    cat "$BUILD/fsgs-wasm.log"
    bad "build-wasm.sh could not build fsgs.wasm"
fi
if [ -f "$BUILD/fsgs.wasm" ] && [ -f "$BUILD/fsgs.gcc.out" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/fsgs.wasm" --expect-exit 0 \
            --expect-out "$BUILD/fsgs.gcc.out" --save-out "$BUILD/fsgs.wasm.out"; then
        ok "fsgs.wasm exited 0 and printed the expected bytes on wasm32"
    else
        bad "the wasm32 fsgs leg failed"
    fi
fi

# --- 4d. segpfx: the legacy CS/DS/ES/SS prefixes and FS/GS combinations -----
# In 64-bit mode only FS and GS still carry a base; ES/CS/SS/DS are legal
# prefixes whose bases are 0, so they must be consumed and change nothing.
# The fixture checks both directions on real code: a prefixed load or store
# hits the same address as the unprefixed form, an FS/GS prefix still adds its
# base even with CS/DS/ES/SS bytes on either side of it, the last FS/GS wins
# when both appear (`64 65` is GS), the long-NOP padding between functions runs
# (including the exact 11-byte run a real static binary contains), and the CET
# NOTRACK spellings of an indirect call/jmp behave as the plain branches they
# are outside a CET-enforcing process. Every line prints got/want, so the
# native and lifted runs are compared byte for byte and the `want` column
# states the architecture's answer independently of either run.
say "segpfx: CS/DS/ES/SS consumed with no base, FS/GS bases and combinations"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/segpfx" -o "$BUILD/segpfx.ll"; then
    ok "lifted segpfx"
else
    bad "x64lang failed on segpfx"
fi
# Structural control: the FS/GS accesses in the fixture must still read their
# members 3 and 4, so the value checks above cannot pass by dropping every
# segment base. The CS/DS/ES/SS half is pinned by the decode/lower unit tests
# (byte-identical IR) and by the got/want columns.
if grep -q 'getelementptr %x64.state, ptr %st, i32 0, i32 3' "$BUILD/segpfx.ll" \
        && grep -q 'getelementptr %x64.state, ptr %st, i32 0, i32 4' "$BUILD/segpfx.ll"; then
    ok "segpfx.ll still reads both base members for the FS/GS accesses"
else
    bad "segpfx.ll lost the FS/GS state reads"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/segpfx.ll" "$BUILD/segpfx.native" \
        >"$BUILD/segpfx-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/segpfx.native"
else
    cat "$BUILD/segpfx-link.log"
    bad "build-wasm.sh --native failed on the lifted segpfx IR"
fi
if [ -x "$BUILD/segpfx.native" ] && [ -x "$FIXTURES/segpfx" ]; then
    native_rc=0
    lock "$FIXTURES/segpfx" >"$BUILD/segpfx.gcc.out" \
        2>"$BUILD/segpfx.gcc.err" || native_rc=$?
    lifted_rc=0
    lock "$BUILD/segpfx.native" >"$BUILD/segpfx.native.out" \
        2>"$BUILD/segpfx.native.err" || lifted_rc=$?
    if [ "$native_rc" -eq 0 ] && [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "lifted segpfx exit code $lifted_rc matches the native binary"
    else
        bad "segpfx exit codes differ: lifted=$lifted_rc native=$native_rc want=0"
    fi
    if cmp -s "$BUILD/segpfx.gcc.out" "$BUILD/segpfx.native.out"; then
        ok "lifted segpfx printed the same bytes as the native binary"
    else
        diff "$BUILD/segpfx.gcc.out" "$BUILD/segpfx.native.out" | head -20
        bad "segpfx output differs between the native and lifted runs"
    fi
fi
# The same ELF on wasm32, where @x64_addr is the only address model there is.
if lock ./scripts/build-wasm.sh "$FIXTURES/segpfx" "$BUILD/segpfx.wasm" \
        >"$BUILD/segpfx-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/segpfx.wasm"
else
    cat "$BUILD/segpfx-wasm.log"
    bad "build-wasm.sh could not build segpfx.wasm"
fi
if [ -f "$BUILD/segpfx.wasm" ] && [ -f "$BUILD/segpfx.gcc.out" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/segpfx.wasm" --expect-exit 0 \
            --expect-out "$BUILD/segpfx.gcc.out" \
            --save-out "$BUILD/segpfx.wasm.out"; then
        ok "segpfx.wasm exited 0 and printed the expected bytes on wasm32"
    else
        bad "the wasm32 segpfx leg failed"
    fi
fi

# --- 4e. callstack: the guest call/ret stack ABI ---------------------------
# docs/semantics.md 5: a guest `call` decrements %rsp by 8 and writes the
# address after the call at [%rsp]; `ret` pops it and checks it before
# resuming. The fixture's probes are hand-written call sites, so they pin the
# model independently of gcc's own prologues: each probe records %rsp % 16 and
# the qword at [%rsp], and the C driver compares the latter with the exact
# address after the call. It covers a direct call, a nested call, an indirect
# call through a function pointer, a tail call, a call to a function that
# returns with `ret imm16`, and an indirect jump into the middle of a function
# that must not be treated as a fresh symbol entry.
say "callstack: direct, nested, indirect, tail, ret-imm16 and mid-entry frames"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/callstack" -o "$BUILD/callstack.ll"; then
    ok "lifted callstack"
else
    bad "x64lang failed on callstack"
fi
# Structural control: the fixture cannot pass merely by ignoring the stack.
# The lifted module must still store the return address through @x64_store_addr,
# keep member 11 live, and emit both call-stack traps (7 and 8).
if grep -q 'call ptr @x64_store_addr' "$BUILD/callstack.ll" \
        && grep -q 'i32 0, i32 11' "$BUILD/callstack.ll" \
        && grep -q 'call void @__x64_trap(i64 .*, i64 7)' "$BUILD/callstack.ll" \
        && grep -q 'call void @__x64_trap(i64 .*, i64 8)' "$BUILD/callstack.ll"; then
    ok "callstack.ll still pushes the return address and emits traps 7/8"
else
    bad "callstack.ll lost the call-stack push, member 11, or traps 7/8"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/callstack.ll" \
        "$BUILD/callstack.native" >"$BUILD/callstack-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/callstack.native"
else
    cat "$BUILD/callstack-link.log"
    bad "build-wasm.sh --native failed on the lifted callstack IR"
fi
if [ -x "$BUILD/callstack.native" ] && [ -x "$FIXTURES/callstack" ]; then
    native_rc=0
    lock "$FIXTURES/callstack" >"$BUILD/callstack.gcc.out" \
        2>"$BUILD/callstack.gcc.err" || native_rc=$?
    lifted_rc=0
    lock "$BUILD/callstack.native" >"$BUILD/callstack.native.out" \
        2>"$BUILD/callstack.native.err" || lifted_rc=$?
    if [ "$native_rc" -eq 0 ] && [ "$lifted_rc" -eq "$native_rc" ]; then
        ok "lifted callstack exit code $lifted_rc matches the native binary"
    else
        bad "callstack exit codes differ: lifted=$lifted_rc native=$native_rc want=0"
    fi
    if cmp -s "$BUILD/callstack.gcc.out" "$BUILD/callstack.native.out"; then
        ok "lifted callstack printed the same bytes as the native binary"
    else
        diff "$BUILD/callstack.gcc.out" "$BUILD/callstack.native.out" | head -20
        bad "callstack output differs between the native and lifted runs"
    fi
    # The fixture's own verdict: all eight probes must observe the SysV entry
    # state and the exact return address, and the driver must report zero
    # failures.
    if [ "$(grep -c ' rsp=8 ret=ok$' "$BUILD/callstack.gcc.out")" -eq 8 ] \
            && grep -q '^failures=0000000000000000$' "$BUILD/callstack.gcc.out"; then
        ok "the native oracle observed 8 correct call frames and 0 failures"
    else
        bad "the native callstack oracle did not report 8 correct frames"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/callstack" "$BUILD/callstack.wasm" \
        >"$BUILD/callstack-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/callstack.wasm"
else
    cat "$BUILD/callstack-wasm.log"
    bad "build-wasm.sh could not build callstack.wasm"
fi
if [ -f "$BUILD/callstack.wasm" ] && [ -f "$BUILD/callstack.gcc.out" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/callstack.wasm" --expect-exit 0 \
            --expect-out "$BUILD/callstack.gcc.out" \
            --save-out "$BUILD/callstack.wasm.out"; then
        ok "callstack.wasm exited 0 and printed the expected bytes on wasm32"
    else
        bad "the wasm32 callstack leg failed"
    fi
fi

# --- 5. the same ELFs on wasm32 through the real Node host -----------------
say "hello: the same ELF on wasm32 through the real Node host"
if lock ./scripts/build-wasm.sh "$FIXTURES/hello" "$BUILD/hello.wasm" \
        >"$BUILD/hello-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/hello.wasm"
else
    cat "$BUILD/hello-wasm.log"
    bad "build-wasm.sh could not build hello.wasm"
fi
if [ -f "$BUILD/hello.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/hello.wasm" --expect-exit 0 \
            --expect-out "$EXPECTED/hello.out" --save-out "$BUILD/hello.wasm.out"; then
        ok "hello.wasm exited 0 and printed the expected bytes on wasm32"
    else
        bad "the wasm32 hello leg failed"
    fi
fi

say "sumloop and aluops: the same ELFs on wasm32 must reach the native exit code"
for w in sumloop aluops; do
    case "$w" in
    sumloop) want_exit=55 ;;
    aluops)  want_exit=45 ;;
    esac
    if lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$BUILD/$w.wasm" \
            >"$BUILD/$w-wasm.log" 2>&1; then
        ok "build-wasm.sh produced $BUILD/$w.wasm"
    else
        cat "$BUILD/$w-wasm.log"
        bad "build-wasm.sh could not build $w.wasm"
        continue
    fi
    if lock "$NODE" tests/run_host.mjs "$BUILD/$w.wasm" --expect-exit "$want_exit" \
            --expect-out "$EXPECTED/empty.out" --save-out "$BUILD/$w.wasm.out"; then
        ok "$w on wasm32 exited $want_exit with empty stdout"
    else
        bad "$w on wasm32 did not match the native result"
    fi
    if [ -f "$BUILD/$w.native.out" ] && cmp -s "$BUILD/$w.wasm.out" "$BUILD/$w.native.out"; then
        ok "$w: wasm32 stdout is byte-for-byte the lifted native stdout"
    else
        bad "$w: wasm32 and lifted native stdout differ"
    fi
done

# --- 6. multi: mutual calls and three non-exit syscalls -------------------
say "multi: statistics of the multi-function lift"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/multi" -o "$BUILD/multi.ll" --stats \
        2>"$BUILD/multi.stats.log"; then
    ok "lifted multi"
else
    bad "x64lang failed on multi: $(tail -3 "$BUILD/multi.stats.log")"
fi
stats_line=$(grep -E '^x64lang: stats ' "$BUILD/multi.stats.log" | tail -1)
syscalls=$(printf '%s\n' "$stats_line" | sed -n 's/.*syscalls=\([0-9]*\).*/\1/p')
traps=$(printf '%s\n' "$stats_line" | sed -n 's/.*traps=\([0-9]*\).*/\1/p')
if [ -n "$stats_line" ] && [ "${syscalls:-0}" -ge 4 ] && [ "${traps:-1}" -eq 0 ]; then
    ok "multi stats: $stats_line (at least 4 syscalls, no traps)"
else
    bad "multi stats are wrong: ${stats_line:-<missing>}"
fi

say "multi: gcc reference -> lifted native -> lifted wasm32"
want_rc=$(cat "$EXPECTED/multi.exit")
gcc_rc=0
lock "$FIXTURES/multi" >"$BUILD/multi.gcc.out" 2>"$BUILD/multi.gcc.err" || gcc_rc=$?
if [ "$gcc_rc" -eq "$want_rc" ] && cmp -s "$BUILD/multi.gcc.out" "$EXPECTED/multi.out"; then
    ok "gcc reference: exit $gcc_rc and the expected stdout"
else
    bad "gcc reference: exit $gcc_rc, want $want_rc, or stdout differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/multi.ll" "$BUILD/multi.native" \
        >"$BUILD/multi-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/multi.native"
else
    cat "$BUILD/multi-link.log"
    bad "build-wasm.sh --native failed on the lifted multi IR"
fi
if [ -x "$BUILD/multi.native" ]; then
    lifted_rc=0
    lock "$BUILD/multi.native" >"$BUILD/multi.native.out" \
        2>"$BUILD/multi.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq "$gcc_rc" ] \
            && cmp -s "$BUILD/multi.native.out" "$BUILD/multi.gcc.out"; then
        ok "lifted native multi: exit $lifted_rc and the gcc stdout"
    else
        bad "lifted native multi: exit $lifted_rc, want $gcc_rc, or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/multi" "$BUILD/multi.wasm" \
        >"$BUILD/multi-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/multi.wasm"
else
    cat "$BUILD/multi-wasm.log"
    bad "build-wasm.sh could not build multi.wasm"
fi
if [ -f "$BUILD/multi.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/multi.wasm" --expect-exit "$gcc_rc" \
            --expect-out "$EXPECTED/multi.out" --save-out "$BUILD/multi.wasm.out" \
            --save-err "$BUILD/multi.wasm.err"; then
        ok "lifted wasm32 multi: exit $gcc_rc and the gcc stdout"
    else
        bad "the wasm32 multi leg failed"
    fi
    if cmp -s "$BUILD/multi.wasm.out" "$BUILD/multi.gcc.out"; then
        ok "multi: wasm32 stdout is byte-for-byte the gcc reference"
    else
        bad "multi: wasm32 and gcc stdout differ"
    fi
fi

# --- 7. reachable: dead unsupported code must not block the lift ----------
say "reachable: a dead unsupported instruction must not block the lift"
text_idx=$(readelf -SW "$FIXTURES/reachable" \
    | sed -n 's/.*\[ *\([0-9]*\)\] \.text .*/\1/p')
sym_line=$(readelf -sW "$FIXTURES/reachable" | awk '$4=="FUNC" && $8=="dead_sse"')
sym_size=$(printf '%s\n' "${sym_line:-}" | awk '{print $3}')
sym_ndx=$(printf '%s\n' "${sym_line:-}" | awk '{print $7}')
if [ -n "$sym_line" ] && [ "${sym_size:-0}" -gt 0 ] && [ "${sym_ndx:-}" = "$text_idx" ]; then
    ok "readelf -sW: $sym_line"
else
    bad "dead_sse is not a sized STT_FUNC in .text: ${sym_line:-<missing>}"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/reachable" -o "$BUILD/reachable.ll"; then
    ok "lifted reachable despite the dead SSE function"
else
    bad "x64lang failed on reachable"
fi
if [ -f "$BUILD/reachable.ll" ]; then
    if grep -q 'dead_sse' "$BUILD/reachable.ll"; then
        bad "the lifted IR still mentions dead_sse"
    else
        ok "the lifted IR contains no dead_sse definition"
    fi
    if grep -qE '^define internal void @x64_[0-9a-f]{16}_live_path' "$BUILD/reachable.ll" \
            && grep -q '^define i64 @_start' "$BUILD/reachable.ll"; then
        ok "the lifted IR defines live_path and @_start"
    else
        bad "the lifted IR does not define the reachable functions"
    fi
fi

say "reachable: gcc reference -> lifted native -> lifted wasm32"
want_rc=$(cat "$EXPECTED/reachable.exit")
gcc_rc=0
lock "$FIXTURES/reachable" >"$BUILD/reachable.gcc.out" \
    2>"$BUILD/reachable.gcc.err" || gcc_rc=$?
if [ "$gcc_rc" -eq "$want_rc" ] && cmp -s "$BUILD/reachable.gcc.out" "$EXPECTED/reachable.out"; then
    ok "gcc reference: exit $gcc_rc and the expected stdout"
else
    bad "gcc reference: exit $gcc_rc, want $want_rc, or stdout differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/reachable.ll" "$BUILD/reachable.native" \
        >"$BUILD/reachable-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/reachable.native"
else
    cat "$BUILD/reachable-link.log"
    bad "build-wasm.sh --native failed on the lifted reachable IR"
fi
if [ -x "$BUILD/reachable.native" ]; then
    lifted_rc=0
    lock "$BUILD/reachable.native" >"$BUILD/reachable.native.out" \
        2>"$BUILD/reachable.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq "$gcc_rc" ] \
            && cmp -s "$BUILD/reachable.native.out" "$BUILD/reachable.gcc.out"; then
        ok "lifted native reachable: exit $lifted_rc and the gcc stdout"
    else
        bad "lifted native reachable: exit $lifted_rc, want $gcc_rc, or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/reachable" "$BUILD/reachable.wasm" \
        >"$BUILD/reachable-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/reachable.wasm"
else
    cat "$BUILD/reachable-wasm.log"
    bad "build-wasm.sh could not build reachable.wasm"
fi
if [ -f "$BUILD/reachable.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/reachable.wasm" --expect-exit "$gcc_rc" \
            --expect-out "$EXPECTED/reachable.out" --save-out "$BUILD/reachable.wasm.out"; then
        ok "lifted wasm32 reachable: exit $gcc_rc and the gcc stdout"
    else
        bad "the wasm32 reachable leg failed"
    fi
    if cmp -s "$BUILD/reachable.wasm.out" "$BUILD/reachable.gcc.out"; then
        ok "reachable: wasm32 stdout is byte-for-byte the gcc reference"
    else
        bad "reachable: wasm32 and gcc stdout differ"
    fi
fi

# --- 8. badaddr: outside every window traps identically on both engines ---
say "badaddr: a store outside every window must trap with address and width"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/badaddr" -o "$BUILD/badaddr.ll"; then
    ok "lifted badaddr"
else
    bad "x64lang failed on badaddr"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/badaddr.ll" "$BUILD/badaddr.native" \
        >"$BUILD/badaddr-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/badaddr.native"
else
    cat "$BUILD/badaddr-link.log"
    bad "build-wasm.sh --native failed on the lifted badaddr IR"
fi
if [ -x "$BUILD/badaddr.native" ]; then
    native_rc=0
    lock "$BUILD/badaddr.native" >"$BUILD/badaddr.native.out" \
        2>"$BUILD/badaddr.native.err" || native_rc=$?
    if [ "$native_rc" -eq 134 ]; then
        ok "native lifted badaddr exits 134"
    else
        bad "native lifted badaddr exits $native_rc, want 134"
    fi
    if [ ! -s "$BUILD/badaddr.native.out" ]; then
        ok "native lifted badaddr wrote nothing to stdout"
    else
        bad "native lifted badaddr printed $(wc -c <"$BUILD/badaddr.native.out") bytes"
    fi
    if cmp -s "$BUILD/badaddr.native.err" "$EXPECTED/badaddr.err"; then
        ok "native lifted badaddr reported: $(cat "$BUILD/badaddr.native.err")"
    else
        bad "native lifted badaddr reported: $(cat "$BUILD/badaddr.native.err")"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/badaddr" "$BUILD/badaddr.wasm" \
        >"$BUILD/badaddr-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/badaddr.wasm"
else
    cat "$BUILD/badaddr-wasm.log"
    bad "build-wasm.sh could not build badaddr.wasm"
fi
if [ -f "$BUILD/badaddr.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/badaddr.wasm" --expect-exit 134 \
            --expect-out "$EXPECTED/empty.out" \
            --expect-err-regex 'x64lang: bad guest address 0x0000000000001000 width 8' \
            --save-out "$BUILD/badaddr.wasm.out" --save-err "$BUILD/badaddr.wasm.err"; then
        ok "wasm32 lifted badaddr exits 134 with the expected diagnostic"
    else
        bad "the wasm32 badaddr leg failed"
    fi
    if [ ! -s "$BUILD/badaddr.wasm.out" ]; then
        ok "wasm32 lifted badaddr wrote nothing to stdout"
    else
        bad "wasm32 lifted badaddr printed $(wc -c <"$BUILD/badaddr.wasm.out") bytes"
    fi
    if cmp -s "$BUILD/badaddr.wasm.err" "$BUILD/badaddr.native.err"; then
        ok "native and wasm32 report the same bad-address diagnostic"
    else
        bad "native and wasm32 bad-address diagnostics differ"
    fi
fi

# --- 8b. nullcall: a reloc-free direct call to address 0 traps at run time --
# The linker resolves an undefined weak function to 0 and a static link drops
# the PLT32/PC32 relocation that named it, so both fixtures hold a bare
# `call 0` in .text. nullcall_dead is the regression that matters: the arm is
# real code gcc kept (the guard is a volatile load) but never taken, so the
# lift must succeed and the lifted run must match the native one byte for byte.
# nullcall_live executes the call: there is no lifted function at 0, so the
# dispatcher's reason-4 trap must fire (exit 132) -- never a lift-time error,
# and never a silent nop. See docs/semantics.md §12.3/§12.4.
say "nullcall: a reloc-free call 0 is the reason-4 trap, dead or live"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/nullcall_dead" -o "$BUILD/nullcall_dead.ll"; then
    ok "lifted nullcall_dead (a dead null call is not a lift error)"
else
    bad "x64lang failed on nullcall_dead"
fi
if [ -f "$BUILD/nullcall_dead.ll" ]; then
    if grep -q 'call void @__x64_call(i64 0, ptr %st)' "$BUILD/nullcall_dead.ll"; then
        ok "the dead null call dispatches the literal 0 to @__x64_call"
    else
        bad "the lifted IR does not dispatch address 0"
    fi
    if grep -qE '^  unreachable$' "$BUILD/nullcall_dead.ll"; then
        ok "the null call's trap path ends in unreachable"
    else
        bad "the lifted null call has no unreachable trap path"
    fi
    if dispatch_has "$BUILD/nullcall_dead.ll" 0; then
        bad "the dispatcher must not contain a case at address 0"
    else
        ok "the dispatcher has no case at address 0"
    fi
fi
if [ -f "$BUILD/nullcall_dead.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/nullcall_dead.ll" \
            2>"$BUILD/nullcall_dead.verify"; then
        ok "LLVM verifier accepts nullcall_dead.ll (the block after the trap takes a label)"
    else
        cat "$BUILD/nullcall_dead.verify"
        bad "nullcall_dead.ll does not verify"
    fi
fi
native_rc=0
lock "$FIXTURES/nullcall_dead" >"$BUILD/nullcall_dead.gcc.out" \
    2>"$BUILD/nullcall_dead.gcc.err" || native_rc=$?
if [ "$native_rc" -eq 0 ]; then
    ok "native nullcall_dead: exit 0 (the dead branch is not taken)"
else
    bad "native nullcall_dead: exit $native_rc, want 0"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/nullcall_dead.ll" \
        "$BUILD/nullcall_dead.native" >"$BUILD/nullcall_dead-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/nullcall_dead.native"
else
    cat "$BUILD/nullcall_dead-link.log"
    bad "build-wasm.sh --native failed on the lifted nullcall_dead IR"
fi
if [ -x "$BUILD/nullcall_dead.native" ]; then
    lifted_rc=0
    lock "$BUILD/nullcall_dead.native" >"$BUILD/nullcall_dead.native.out" \
        2>"$BUILD/nullcall_dead.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq "$native_rc" ] \
            && cmp -s "$BUILD/nullcall_dead.native.out" "$BUILD/nullcall_dead.gcc.out"; then
        ok "lifted nullcall_dead: exit $lifted_rc and the native stdout"
    else
        bad "lifted nullcall_dead: exit $lifted_rc (want $native_rc) or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/nullcall_dead" "$BUILD/nullcall_dead.wasm" \
        >"$BUILD/nullcall_dead-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/nullcall_dead.wasm"
else
    cat "$BUILD/nullcall_dead-wasm.log"
    bad "build-wasm.sh could not build nullcall_dead.wasm"
fi
if [ -f "$BUILD/nullcall_dead.wasm" ] && [ -f "$BUILD/nullcall_dead.gcc.out" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/nullcall_dead.wasm" \
            --expect-exit "$native_rc" --expect-out "$BUILD/nullcall_dead.gcc.out" \
            --save-out "$BUILD/nullcall_dead.wasm.out"; then
        ok "nullcall_dead.wasm: exit $native_rc and the native stdout"
    else
        bad "the wasm32 nullcall_dead leg failed"
    fi
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/nullcall_live" -o "$BUILD/nullcall_live.ll"; then
    ok "lifted nullcall_live"
else
    bad "x64lang failed on nullcall_live"
fi
live_native=0
lock "$FIXTURES/nullcall_live" >/dev/null 2>"$BUILD/nullcall_live.gcc.err" \
    || live_native=$?
ok "native nullcall_live status $live_native (SIGSEGV; not a lifted reference)"
if lock ./scripts/build-wasm.sh --native "$BUILD/nullcall_live.ll" \
        "$BUILD/nullcall_live.native" >"$BUILD/nullcall_live-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/nullcall_live.native"
else
    cat "$BUILD/nullcall_live-link.log"
    bad "build-wasm.sh --native failed on the lifted nullcall_live IR"
fi
if [ -x "$BUILD/nullcall_live.native" ]; then
    lifted_rc=0
    lock "$BUILD/nullcall_live.native" >"$BUILD/nullcall_live.native.out" \
        2>"$BUILD/nullcall_live.native.err" || lifted_rc=$?
    if [ "$lifted_rc" -eq 132 ] \
            && grep -qE 'guest trap at 0x0+ reason 4' "$BUILD/nullcall_live.native.err"; then
        ok "lifted-native nullcall_live: exit $lifted_rc and \
$(head -1 "$BUILD/nullcall_live.native.err")"
    else
        bad "lifted-native nullcall_live: exit $lifted_rc (want 132) or no reason 4: \
$(head -1 "$BUILD/nullcall_live.native.err" 2>/dev/null)"
    fi
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/nullcall_live" "$BUILD/nullcall_live.wasm" \
        >"$BUILD/nullcall_live-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/nullcall_live.wasm"
else
    cat "$BUILD/nullcall_live-wasm.log"
    bad "build-wasm.sh could not build nullcall_live.wasm"
fi
if [ -f "$BUILD/nullcall_live.wasm" ]; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/nullcall_live.wasm" --expect-exit 132 \
            --expect-out "$EXPECTED/empty.out" \
            --expect-err-regex 'guest trap at 0x0+ reason 4' \
            --save-out "$BUILD/nullcall_live.wasm.out" \
            --save-err "$BUILD/nullcall_live.wasm.err"; then
        ok "wasm32 nullcall_live: exit 132 with the reason-4 diagnostic"
    else
        bad "the wasm32 nullcall_live leg failed"
    fi
    if [ -s "$BUILD/nullcall_live.wasm.err" ]; then
        ok "wasm32 nullcall_live diagnostic: $(head -1 "$BUILD/nullcall_live.wasm.err")"
    fi
fi

# --- 8c. IFUNC: R_X86_64_IRELATIVE resolved by the guest resolver ----------
# A static non-PIE link keeps its IFUNC selection in .rela.plt: r_offset is the
# .got.plt slot and r_addend is the resolver, and nothing in the image writes
# the slot. The default build therefore prints the right byte only if the
# lifted program runs the resolver before _start (@x64_apply_ifuncs); the
# *_oracle builds walk the same table in C, which is the crt1.o step a static
# PIE gets from libc, so those native binaries are the reference. The two modes
# differ by one, so a slot that kept the .plt stub or the resolver's own
# address prints the wrong byte instead of passing by accident.
say "ifunc: R_X86_64_IRELATIVE resolved by the guest resolver"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc2" -o "$BUILD/ifunc2.ll" --lift-all; then
    ok "lifted ifunc2 (mode 2, --lift-all)"
else
    bad "x64lang failed on ifunc2"
fi
if grep -q '@x64_ifunc_slot = private constant \[1 x i64\]' "$BUILD/ifunc2.ll" \
        && grep -q '@x64_ifunc_resolver = private constant \[1 x i64\]' "$BUILD/ifunc2.ll" \
        && grep -q 'define void @x64_apply_ifuncs()' "$BUILD/ifunc2.ll"; then
    ok "the IFUNC slot and resolver are recorded and @x64_apply_ifuncs is emitted"
else
    bad "the lifted IFUNC metadata is missing from $BUILD/ifunc2.ll"
fi
# The call must go through the slot, never to the resolver: the lifted _start
# loads the GOT entry and dispatches its value.
if grep -q 'load volatile i64, ptr' "$BUILD/ifunc2.ll" \
        && grep -q 'call void @__x64_call(i64 ' "$BUILD/ifunc2.ll"; then
    ok "the IFUNC call is an indirect dispatch through the GOT slot"
else
    bad "the IFUNC call was not lowered to an indirect dispatch"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/ifunc2.ll" -o /dev/null \
            2>"$BUILD/ifunc2-verify.log"; then
        ok "LLVM verifier accepts ifunc2.ll"
    else
        cat "$BUILD/ifunc2-verify.log"
        bad "ifunc2.ll does not verify"
    fi
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc" -o "$BUILD/ifunc.ll" --lift-all; then
    ok "lifted ifunc (mode 1, --lift-all)"
else
    bad "x64lang failed on ifunc"
fi
# uya-agent's shape: a tail `jmp` to the IFUNC .plt stub. The bridge must lower
# to "load the GOT slot + dispatch the value + ret void", never to a direct
# call of the resolver or of an implementation; the native oracle comparison
# below then proves the slot really was resolved before the jump ran.
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc_tail" -o "$BUILD/ifunc_tail.ll" --lift-all; then
    ok "lifted ifunc_tail (mode 1, tail jmp through the IFUNC slot, --lift-all)"
else
    bad "x64lang failed on ifunc_tail"
fi
tail_body=$(sed -n '/define internal void @[^ ]*pick_via_tail(ptr %st) {/,/^}/p' \
    "$BUILD/ifunc_tail.ll" 2>/dev/null)
if printf '%s\n' "$tail_body" | grep -q 'load volatile i64, ptr' \
        && printf '%s\n' "$tail_body" | grep -q 'call void @__x64_call(i64 ' \
        && printf '%s\n' "$tail_body" | grep -q 'ret void' \
        && ! printf '%s\n' "$tail_body" | grep -q 'call void @x64_'; then
    ok "the IFUNC tail jump loads the GOT slot, dispatches it and returns"
else
    bad "the IFUNC tail jump was not lowered to a slot dispatch: $tail_body"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/ifunc_tail.ll" -o /dev/null \
            2>"$BUILD/ifunc_tail-verify.log"; then
        ok "LLVM verifier accepts ifunc_tail.ll"
    else
        cat "$BUILD/ifunc_tail-verify.log"
        bad "ifunc_tail.ll does not verify"
    fi
fi
for one in ifunc ifunc2 ifunc_tail; do
    if lock ./scripts/build-wasm.sh --native "$BUILD/$one.ll" "$BUILD/$one.native" \
            >"$BUILD/$one-link.log" 2>&1; then
        ok "build-wasm.sh --native linked build/$one.native"
    else
        cat "$BUILD/$one-link.log"
        bad "build-wasm.sh --native failed on the lifted $one IR"
    fi
done
for one in ifunc ifunc2 ifunc_tail; do
    if [ -x "$BUILD/$one.native" ] && [ -x "$FIXTURES/${one}_oracle" ]; then
        oracle_rc=0
        lock "$FIXTURES/${one}_oracle" >"$BUILD/${one}.native.out" 2>/dev/null \
            || oracle_rc=$?
        lifted_rc=0
        lock "$BUILD/$one.native" >"$BUILD/$one.lifted.out" \
            2>"$BUILD/$one.lifted.err" || lifted_rc=$?
        if [ "$oracle_rc" -eq 0 ] && [ "$lifted_rc" -eq 0 ] \
                && cmp -s "$BUILD/$one.lifted.out" "$EXPECTED/$one.out" \
                && cmp -s "$BUILD/$one.lifted.out" "$BUILD/$one.native.out"; then
            ok "lifted $one printed $(cat "$BUILD/$one.lifted.out") like the native oracle"
        else
            bad "lifted $one differs from the native oracle: \
oracle_rc=$oracle_rc lifted_rc=$lifted_rc \
oracle=$(cat "$BUILD/$one.native.out" 2>/dev/null) \
lifted=$(cat "$BUILD/$one.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/$one.lifted.err" 2>/dev/null)"
        fi
    fi
done
# The resolver's own code names every implementation it can return (the
# `mov $impl,%eax` spelling this non-PIE build produces), so the reachable lift
# discovers them as IFUNC candidates before the walk. Without --lift-all the
# selected implementation is now a dispatcher case and must run like the native
# binary; the reason-4 trap this leg used to require was the missed candidate.
impl_one=$(nm "$FIXTURES/ifunc2" | awk '$3=="impl_one"{print $1}')
impl_two=$(nm "$FIXTURES/ifunc2" | awk '$3=="impl_two"{print $1}')
impl_two_dec=$((16#${impl_two:-0}))
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc2" -o "$BUILD/ifunc2_noreach.ll" \
        --stats >"$BUILD/ifunc2_noreach.lift.out" \
        2>"$BUILD/ifunc2_noreach.lift.err"; then
    ok "lifted ifunc2 without --lift-all"
else
    bad "x64lang failed on ifunc2 without --lift-all: \
$(head -1 "$BUILD/ifunc2_noreach.lift.err")"
fi
if [ -n "$impl_two" ] && dispatch_has "$BUILD/ifunc2_noreach.ll" "$impl_two_dec"; then
    ok "the resolver-named implementation impl_two (0x$impl_two) is a dispatcher case"
else
    bad "the reachable lift missed the resolver-named implementation impl_two: \
$(grep -o 'dispatcher=[0-9]*' "$BUILD/ifunc2_noreach.lift.err" | head -1)"
fi
if ! grep -q 'skipped=' "$BUILD/ifunc2_noreach.lift.err"; then
    ok "ifunc2 has no CPU-feature candidate, so nothing is skipped"
else
    bad "ifunc2 unexpectedly skipped a candidate: \
$(grep -o 'skipped=[0-9]*' "$BUILD/ifunc2_noreach.lift.err" | head -1)"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/ifunc2_noreach.ll" \
        "$BUILD/ifunc2_noreach.native" >"$BUILD/ifunc2_noreach-link.log" 2>&1; then
    noreach_rc=0
    lock "$BUILD/ifunc2_noreach.native" >"$BUILD/ifunc2_noreach.out" \
        2>"$BUILD/ifunc2_noreach.err" || noreach_rc=$?
    if [ "$noreach_rc" -eq 0 ] \
            && cmp -s "$BUILD/ifunc2_noreach.out" "$EXPECTED/ifunc2.out"; then
        ok "without --lift-all the seeded implementation runs like the native binary: \
$(cat "$BUILD/ifunc2_noreach.out")"
    else
        bad "the seeded IFUNC implementation did not run: rc=$noreach_rc \
out=$(cat "$BUILD/ifunc2_noreach.out" 2>/dev/null) \
$(head -1 "$BUILD/ifunc2_noreach.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/ifunc2_noreach-link.log"
    bad "build-wasm.sh --native failed on ifunc2_noreach"
fi

# --- 8c2b. an IFUNC's .plt stub used as a function pointer ---------------
# Taking the address of an IFUNC in a static non-PIE link yields the .plt stub
# address, not the resolver or an implementation. glibc's __add_to_environ does
# exactly that (`lea strcmp@plt,%rbp` and passes it to __tfind), so an indirect
# call later enters the stub. The dispatcher must recognise the stub address
# and follow its IRELATIVE slot; before this fix the same lift reported reason
# 4 at the stub. The default fixture calls the IFUNC directly and through a
# volatile function pointer in one run, so both paths must match the oracle.
say "ifunc_ptr: an IFUNC .plt stub used as a function pointer follows its slot"
ifunc_ptr_plt=$(objdump -h "$FIXTURES/ifunc_ptr" | awk '$2==".plt"{print $4}')
if [ -n "$ifunc_ptr_plt" ]; then
    ok "ifunc_ptr names its IFUNC .plt stub at 0x$ifunc_ptr_plt"
else
    bad "cannot read the .plt address from the ifunc_ptr fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc_ptr" -o "$BUILD/ifunc_ptr.ll" \
        --stats >"$BUILD/ifunc_ptr.lift.out" 2>"$BUILD/ifunc_ptr.lift.err"; then
    ok "lifted ifunc_ptr: \
$(grep -o 'dispatcher=[0-9]*' "$BUILD/ifunc_ptr.lift.err" | head -1)"
else
    bad "x64lang failed on ifunc_ptr: $(head -1 "$BUILD/ifunc_ptr.lift.err")"
fi
if [ -n "$ifunc_ptr_plt" ] \
        && dispatch_has "$BUILD/ifunc_ptr.ll" "$((16#$ifunc_ptr_plt))" \
        && grep -q "define internal void @x64_plt_$ifunc_ptr_plt(ptr %st)" \
                "$BUILD/ifunc_ptr.ll"; then
    ok "the dispatcher recognises the IFUNC .plt stub and emits its slot thunk"
else
    bad "the IFUNC .plt stub 0x${ifunc_ptr_plt:-?} is not a dispatcher case"
fi
if grep -q 'load volatile i64, ptr' "$BUILD/ifunc_ptr.ll" \
        && [ "$(grep -c 'call void @__x64_call(i64 ' "$BUILD/ifunc_ptr.ll")" -ge 3 ]; then
    ok "the direct call and the function-pointer alias both dispatch through the slot"
else
    bad "the ifunc_ptr IR does not contain both dispatch shapes"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/ifunc_ptr.ll" -o /dev/null \
            2>"$BUILD/ifunc_ptr-verify.log"; then
        ok "LLVM verifier accepts ifunc_ptr.ll"
    else
        cat "$BUILD/ifunc_ptr-verify.log"
        bad "ifunc_ptr.ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/ifunc_ptr.ll" \
        "$BUILD/ifunc_ptr.native" >"$BUILD/ifunc_ptr-link.log" 2>&1; then
    ptr_oracle_rc=0
    lock "$FIXTURES/ifunc_ptr_oracle" >"$BUILD/ifunc_ptr.oracle.out" 2>/dev/null \
        || ptr_oracle_rc=$?
    ptr_lifted_rc=0
    lock "$BUILD/ifunc_ptr.native" >"$BUILD/ifunc_ptr.lifted.out" \
        2>"$BUILD/ifunc_ptr.lifted.err" || ptr_lifted_rc=$?
    if [ "$ptr_oracle_rc" -eq 0 ] && [ "$ptr_lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/ifunc_ptr.lifted.out" "$EXPECTED/ifunc_ptr.out" \
            && cmp -s "$BUILD/ifunc_ptr.lifted.out" "$BUILD/ifunc_ptr.oracle.out"; then
        ok "lifted ifunc_ptr printed $(cat "$BUILD/ifunc_ptr.lifted.out") like the native oracle"
    else
        bad "lifted ifunc_ptr differs from the native oracle: \
oracle_rc=$ptr_oracle_rc lifted_rc=$ptr_lifted_rc \
oracle=$(cat "$BUILD/ifunc_ptr.oracle.out" 2>/dev/null) \
lifted=$(cat "$BUILD/ifunc_ptr.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/ifunc_ptr.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/ifunc_ptr-link.log"
    bad "build-wasm.sh --native failed on ifunc_ptr"
fi
if lock ./scripts/build-wasm.sh "$BUILD/ifunc_ptr.ll" \
        "$BUILD/ifunc_ptr.wasm" >"$BUILD/ifunc_ptr-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/ifunc_ptr.wasm" \
            --expect-exit 0 --expect-out "$EXPECTED/ifunc_ptr.out" \
            --save-out "$BUILD/ifunc_ptr.wasm.out"; then
        ok "the lifted ifunc_ptr matches on wasm32"
    else
        bad "the wasm32 ifunc_ptr leg failed"
    fi
else
    cat "$BUILD/ifunc_ptr-wasm.log"
    bad "build-wasm.sh failed to build ifunc_ptr.wasm"
fi

# The negative shape: only a function pointer reaches the IFUNC, and the
# resolver selects the VEX implementation the reachable lift skipped. Following
# the stub must land on impl_avx's address (reason 4), never on the .plt stub;
# a trap at the stub would mean the alias row is missing and the slot was not
# followed at all.
say "ifunc_ptr_skip: the pointer-only IFUNC select traps at the candidate"
ptr_skip_avx=$(nm "$FIXTURES/ifunc_ptr_skip" | awk '$3=="impl_avx"{print $1}')
ptr_skip_plt=$(objdump -h "$FIXTURES/ifunc_ptr_skip" | awk '$2==".plt"{print $4}')
ptr_skip_avx_hex=$(printf '%016x' "$((16#${ptr_skip_avx:-0}))")
if [ -n "${ptr_skip_avx:-}" ] && [ -n "${ptr_skip_plt:-}" ]; then
    ok "ifunc_ptr_skip names impl_avx at 0x$ptr_skip_avx_hex and its stub at 0x$ptr_skip_plt"
else
    bad "cannot read impl_avx or the .plt address from ifunc_ptr_skip"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc_ptr_skip" -o "$BUILD/ifunc_ptr_skip.ll" \
        --stats >"$BUILD/ifunc_ptr_skip.lift.out" \
        2>"$BUILD/ifunc_ptr_skip.lift.err"; then
    ok "lifted ifunc_ptr_skip: \
$(grep -o 'skipped=[0-9]*' "$BUILD/ifunc_ptr_skip.lift.err" | head -1)"
else
    bad "x64lang failed on ifunc_ptr_skip: $(head -1 "$BUILD/ifunc_ptr_skip.lift.err")"
fi
if [ -n "${ptr_skip_plt:-}" ] \
        && dispatch_has "$BUILD/ifunc_ptr_skip.ll" "$((16#$ptr_skip_plt))" \
        && ! dispatch_has "$BUILD/ifunc_ptr_skip.ll" "$((16#$ptr_skip_avx_hex))"; then
    ok "the skipped candidate has no dispatcher row, but its .plt stub does"
else
    bad "the ifunc_ptr_skip dispatcher does not have the stub row or has the candidate"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/ifunc_ptr_skip.ll" \
        "$BUILD/ifunc_ptr_skip.native" >"$BUILD/ifunc_ptr_skip-link.log" 2>&1; then
    ptr_skip_rc=0
    lock "$BUILD/ifunc_ptr_skip.native" >/dev/null \
        2>"$BUILD/ifunc_ptr_skip.err" || ptr_skip_rc=$?
    if [ "$ptr_skip_rc" -eq 132 ] \
            && grep -qE "guest trap at 0x0*${ptr_skip_avx_hex} reason 4" \
                "$BUILD/ifunc_ptr_skip.err" \
            && ! grep -qE "guest trap at 0x0*${ptr_skip_plt} reason 4" \
                "$BUILD/ifunc_ptr_skip.err"; then
        ok "pointer-only IFUNC select traps at impl_avx, not the PLT stub: \
$(head -1 "$BUILD/ifunc_ptr_skip.err")"
    else
        bad "the pointer-only IFUNC select did not trap at the candidate: \
$(head -1 "$BUILD/ifunc_ptr_skip.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/ifunc_ptr_skip-link.log"
    bad "build-wasm.sh --native failed on ifunc_ptr_skip"
fi
if lock ./scripts/build-wasm.sh "$BUILD/ifunc_ptr_skip.ll" \
        "$BUILD/ifunc_ptr_skip.wasm" >"$BUILD/ifunc_ptr_skip-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/ifunc_ptr_skip.wasm" \
            --expect-exit 132 \
            --expect-err-regex "guest trap at 0x0*${ptr_skip_avx_hex} reason 4"; then
        ok "the wasm32 pointer-only IFUNC select also traps at the candidate"
    else
        bad "the wasm32 ifunc_ptr_skip leg failed"
    fi
else
    cat "$BUILD/ifunc_ptr_skip-wasm.log"
    bad "build-wasm.sh failed to build ifunc_ptr_skip.wasm"
fi

# --- 8c3. a CPU-feature candidate is skipped in reachable mode ------------
# ifunc_skip's resolver names impl_avx (VEX bytes) next to the supported
# implementations and mode 3 selects it. The reachable lift must discover the
# candidate from the resolver, record it as skipped -- with the deterministic
# feature/address/bytes diagnostic -- instead of aborting the whole lift, and
# leave the dispatcher without a case for it: selecting it is the honest
# reason-4 trap, never guessed code. The supported candidates in the same
# resolver stay lifted, so this is one skipped variant, not a surrender.
say "ifunc: a VEX candidate is skipped in reachable mode, never guessed"
skip_avx=$(nm "$FIXTURES/ifunc_skip" | awk '$3=="impl_avx"{print $1}')
skip_one=$(nm "$FIXTURES/ifunc_skip" | awk '$3=="impl_one"{print $1}')
skip_avx_hex=$(printf '%016x' "$((16#${skip_avx:-0}))")
if [ -n "${skip_avx:-}" ]; then
    ok "ifunc_skip names impl_avx at 0x$skip_avx_hex"
else
    bad "cannot read impl_avx from the ifunc_skip fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/ifunc_skip" -o "$BUILD/ifunc_skip.ll" \
        --stats >"$BUILD/ifunc_skip.lift.out" \
        2>"$BUILD/ifunc_skip.lift.err"; then
    ok "lifted ifunc_skip without --lift-all: \
$(grep -o 'skipped=[0-9]*' "$BUILD/ifunc_skip.lift.err" | head -1)"
else
    bad "x64lang failed on ifunc_skip (the VEX candidate must be skipped, not abort): \
$(head -1 "$BUILD/ifunc_skip.lift.err")"
fi
if grep -q "skipped=1" "$BUILD/ifunc_skip.lift.err" \
        && grep -qE "^x64lang: skipped impl_avx at 0x$skip_avx_hex .*VEX vpermilps .*at 0x$skip_avx_hex \[c4 e3 79 04" \
            "$BUILD/ifunc_skip.lift.err" \
        && [ "$(grep -c '^x64lang: skipped ' "$BUILD/ifunc_skip.lift.err")" -eq 1 ]; then
    ok "the VEX candidate is reported once, skipped, with its address and bytes: \
$(grep '^x64lang: skipped ' "$BUILD/ifunc_skip.lift.err" | head -1)"
else
    bad "the reachable skip report does not name impl_avx at 0x$skip_avx_hex: \
$(head -2 "$BUILD/ifunc_skip.lift.err")"
fi
if [ "$(grep -c '^; skipped ' "$BUILD/ifunc_skip.ll")" -eq 1 ] \
        && ! grep -q "define internal void @x64_[0-9a-f]*_impl_avx(ptr %st)" \
                "$BUILD/ifunc_skip.ll"; then
    ok "the IR records the skip and emits no impl_avx body"
else
    bad "the IR does not carry exactly one skip record and no impl_avx body"
fi
if ! dispatch_has "$BUILD/ifunc_skip.ll" "$((16#$skip_avx_hex))" \
        && [ -n "${skip_one:-}" ] \
        && dispatch_has "$BUILD/ifunc_skip.ll" "$((16#$skip_one))"; then
    ok "the dispatcher has no impl_avx case and still has the supported candidates"
else
    bad "the dispatcher does not match the skip (impl_avx 0x$skip_avx_hex, \
impl_one 0x${skip_one:-?})"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/ifunc_skip.ll" -o /dev/null \
            2>"$BUILD/ifunc_skip-verify.log"; then
        ok "LLVM verifier accepts ifunc_skip.ll"
    else
        cat "$BUILD/ifunc_skip-verify.log"
        bad "ifunc_skip.ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/ifunc_skip.ll" \
        "$BUILD/ifunc_skip.native" >"$BUILD/ifunc_skip-link.log" 2>&1; then
    skip_rc=0
    lock "$BUILD/ifunc_skip.native" >/dev/null 2>"$BUILD/ifunc_skip.err" \
        || skip_rc=$?
    if [ "$skip_rc" -eq 132 ] \
            && grep -qE "guest trap at 0x0*${skip_avx} reason 4" "$BUILD/ifunc_skip.err"; then
        ok "selecting the skipped candidate traps reason 4, not a guess: \
$(head -1 "$BUILD/ifunc_skip.err")"
    else
        bad "the skipped IFUNC candidate did not trap reason 4: \
$(head -1 "$BUILD/ifunc_skip.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/ifunc_skip-link.log"
    bad "build-wasm.sh --native failed on ifunc_skip"
fi

# --- 8c4. _start's absolute references seed functions ----------------------
# A static crt `_start` does not call main: it loads main's address into a
# register and hands it to __libc_start_main, which calls it later. The
# startup-reference pass reads exactly that absolute immediate from the entry
# function (and only from it). startref's _start loads a helper that has no
# direct reference anywhere and calls it indirectly, so only this pass can put
# it in the dispatcher; the lifted run must print "S" like the native binary.
# startref_data is the negative control: the same load names a data object,
# which must never become a lifted function.
say "startref: _start's absolute function reference seeds the callee"
sr_helper=$(nm "$FIXTURES/startref" | awk '$3=="startref_helper"{print $1}')
sr_helper_hex=$(printf '%016x' "$((16#${sr_helper:-0}))")
if [ -n "${sr_helper:-}" ] \
        && readelf -sW "$FIXTURES/startref" \
           | awk '$4=="FUNC" && $8=="startref_helper" && $3+0>0 {found=1} END{exit found?0:1}'; then
    ok "startref names startref_helper as a sized STT_FUNC at 0x$sr_helper_hex"
else
    bad "startref_helper is not a sized STT_FUNC in the startref fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/startref" -o "$BUILD/startref.ll" \
        --stats >"$BUILD/startref.out" 2>"$BUILD/startref.err"; then
    ok "lifted startref without --lift-all: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/startref.err" | head -1)"
else
    bad "x64lang failed on startref: $(head -1 "$BUILD/startref.err")"
fi
if [ -n "${sr_helper:-}" ] && dispatch_has "$BUILD/startref.ll" "$((16#$sr_helper))"; then
    ok "the dispatcher includes the startup-referenced helper at 0x$sr_helper_hex"
else
    bad "the dispatcher missing startref_helper at 0x$sr_helper_hex"
fi
if grep -qE 'define internal void @x64_[0-9a-f]{16}_startref_helper\(ptr %st\)' \
        "$BUILD/startref.ll"; then
    ok "startref_helper is emitted as a lifted function"
else
    bad "startref_helper was not seeded by the startup-reference pass"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/startref.ll" -o /dev/null \
            2>"$BUILD/startref-verify.log"; then
        ok "LLVM verifier accepts startref.ll"
    else
        cat "$BUILD/startref-verify.log"
        bad "startref.ll does not verify"
    fi
fi
startref_native_rc=0
lock "$FIXTURES/startref" >"$BUILD/startref.gcc.out" \
    2>"$BUILD/startref.gcc.err" || startref_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/startref.ll" \
        "$BUILD/startref.native" >"$BUILD/startref-link.log" 2>&1; then
    startref_lifted_rc=0
    lock "$BUILD/startref.native" >"$BUILD/startref.lifted.out" \
        2>"$BUILD/startref.lifted.err" || startref_lifted_rc=$?
    if [ "$startref_lifted_rc" -eq "$startref_native_rc" ] \
            && cmp -s "$BUILD/startref.lifted.out" "$BUILD/startref.gcc.out" \
            && [ "$(cat "$BUILD/startref.lifted.out")" = "S" ]; then
        ok "lifted startref printed S and exited $startref_lifted_rc like the native binary"
    else
        bad "lifted startref differs: native_rc=$startref_native_rc \
lifted_rc=$startref_lifted_rc native=$(cat "$BUILD/startref.gcc.out" 2>/dev/null) \
lifted=$(cat "$BUILD/startref.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/startref.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/startref-link.log"
    bad "build-wasm.sh --native failed on startref"
fi
if lock ./scripts/build-wasm.sh "$BUILD/startref.ll" \
        "$BUILD/startref.wasm" >"$BUILD/startref-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/startref.wasm" \
            --expect-exit "$startref_native_rc" \
            --expect-out "$BUILD/startref.gcc.out" \
            --save-out "$BUILD/startref.wasm.out"; then
        ok "the lifted startref matches on wasm32"
    else
        bad "the wasm32 startref leg failed"
    fi
else
    cat "$BUILD/startref-wasm.log"
    bad "build-wasm.sh failed to build startref.wasm"
fi

# The negative control: the same _start shape, but the immediate names a data
# object. The lift must succeed, keep the data object out of the dispatcher and
# run the same way as native (read the byte, exit 0).
say "startref_data: a data address in _start must not be seeded"
sr_data=$(nm "$FIXTURES/startref_data" | awk '$3=="startref_data"{print $1}')
sr_data_hex=$(printf '%016x' "$((16#${sr_data:-0}))")
if [ -n "${sr_data:-}" ]; then
    ok "startref_data names the data object at 0x$sr_data_hex"
else
    bad "cannot read startref_data from the startref_data fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/startref_data" -o "$BUILD/startref_data.ll" \
        --stats >"$BUILD/startref_data.out" 2>"$BUILD/startref_data.err"; then
    ok "lifted startref_data: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/startref_data.err" | head -1)"
else
    bad "x64lang failed on startref_data: $(head -1 "$BUILD/startref_data.err")"
fi
if [ -n "${sr_data:-}" ] && ! dispatch_has "$BUILD/startref_data.ll" "$((16#$sr_data))"; then
    ok "the dispatcher has no case for the data address 0x$sr_data_hex"
else
    bad "the data address 0x$sr_data_hex was seeded as a function"
fi
if grep -q 'functions=1 ' "$BUILD/startref_data.err"; then
    ok "only the entry function is lifted in startref_data"
else
    bad "startref_data lifted more than the entry: \
$(grep -o 'functions=[0-9]*' "$BUILD/startref_data.err" | head -1)"
fi
sr_data_native_rc=0
lock "$FIXTURES/startref_data" >"$BUILD/startref_data.gcc.out" \
    2>"$BUILD/startref_data.gcc.err" || sr_data_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/startref_data.ll" \
        "$BUILD/startref_data.native" >"$BUILD/startref_data-link.log" 2>&1; then
    sr_data_lifted_rc=0
    lock "$BUILD/startref_data.native" >"$BUILD/startref_data.lifted.out" \
        2>"$BUILD/startref_data.lifted.err" || sr_data_lifted_rc=$?
    if [ "$sr_data_lifted_rc" -eq "$sr_data_native_rc" ] \
            && cmp -s "$BUILD/startref_data.lifted.out" "$BUILD/startref_data.gcc.out"; then
        ok "lifted startref_data exits $sr_data_lifted_rc like the native binary"
    else
        bad "lifted startref_data differs: native_rc=$sr_data_native_rc \
lifted_rc=$sr_data_lifted_rc \
$(head -1 "$BUILD/startref_data.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/startref_data-link.log"
    bad "build-wasm.sh --native failed on startref_data"
fi
if lock ./scripts/build-wasm.sh "$BUILD/startref_data.ll" \
        "$BUILD/startref_data.wasm" >"$BUILD/startref_data-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/startref_data.wasm" \
            --expect-exit "$sr_data_native_rc" \
            --expect-out "$BUILD/startref_data.gcc.out" \
            --save-out "$BUILD/startref_data.wasm.out"; then
        ok "the lifted startref_data matches on wasm32"
    else
        bad "the wasm32 startref_data leg failed"
    fi
else
    cat "$BUILD/startref_data-wasm.log"
    bad "build-wasm.sh failed to build startref_data.wasm"
fi

# --- 8c5. address-taken callbacks in reachable functions -------------------
# The old startup pass decoded only _start. addrfunc puts the `lea` in an
# ordinary function reached by a direct call from _start; the callback is
# never called directly, so without the general address-taken pass the
# dispatcher has no case for it and the indirect call traps reason 4.
say "addrfunc: a reachable LEA of a callback seeds it"
af_cb=$(nm "$FIXTURES/addrfunc" | awk '$3=="addrfunc_cb"{print $1}')
af_cb_hex=$(printf '%016x' "$((16#${af_cb:-0}))")
if [ -n "${af_cb:-}" ] \
        && readelf -sW "$FIXTURES/addrfunc" \
           | awk '$4=="FUNC" && $8=="addrfunc_cb" && $3+0>0 {found=1} END{exit found?0:1}'; then
    ok "addrfunc names addrfunc_cb as a sized STT_FUNC at 0x$af_cb_hex"
else
    bad "addrfunc_cb is not a sized STT_FUNC in the addrfunc fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/addrfunc" -o "$BUILD/addrfunc.ll" \
        --stats >"$BUILD/addrfunc.out" 2>"$BUILD/addrfunc.err"; then
    ok "lifted addrfunc without --lift-all: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/addrfunc.err" | head -1)"
else
    bad "x64lang failed on addrfunc: $(head -1 "$BUILD/addrfunc.err")"
fi
if [ -n "${af_cb:-}" ] && dispatch_has "$BUILD/addrfunc.ll" "$((16#$af_cb))"; then
    ok "the dispatcher includes the LEA-referenced callback at 0x$af_cb_hex"
else
    bad "the dispatcher is missing addrfunc_cb at 0x$af_cb_hex"
fi
if grep -qE 'define internal void @x64_[0-9a-f]{16}_addrfunc_cb\(ptr %st\)' \
        "$BUILD/addrfunc.ll"; then
    ok "addrfunc_cb is emitted as a lifted function"
else
    bad "addrfunc_cb was not seeded by the address-taken pass"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/addrfunc.ll" -o /dev/null \
            2>"$BUILD/addrfunc-verify.log"; then
        ok "LLVM verifier accepts addrfunc.ll"
    else
        cat "$BUILD/addrfunc-verify.log"
        bad "addrfunc.ll does not verify"
    fi
fi
af_native_rc=0
lock "$FIXTURES/addrfunc" >"$BUILD/addrfunc.gcc.out" \
    2>"$BUILD/addrfunc.gcc.err" || af_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/addrfunc.ll" \
        "$BUILD/addrfunc.native" >"$BUILD/addrfunc-link.log" 2>&1; then
    af_lifted_rc=0
    lock "$BUILD/addrfunc.native" >"$BUILD/addrfunc.lifted.out" \
        2>"$BUILD/addrfunc.lifted.err" || af_lifted_rc=$?
    if [ "$af_lifted_rc" -eq "$af_native_rc" ] \
            && cmp -s "$BUILD/addrfunc.lifted.out" "$BUILD/addrfunc.gcc.out" \
            && [ "$(cat "$BUILD/addrfunc.lifted.out")" = "A" ]; then
        ok "lifted addrfunc printed A and exited $af_lifted_rc like the native binary"
    else
        bad "lifted addrfunc differs: native_rc=$af_native_rc \
lifted_rc=$af_lifted_rc native=$(cat "$BUILD/addrfunc.gcc.out" 2>/dev/null) \
lifted=$(cat "$BUILD/addrfunc.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/addrfunc.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/addrfunc-link.log"
    bad "build-wasm.sh --native failed on addrfunc"
fi
if lock ./scripts/build-wasm.sh "$BUILD/addrfunc.ll" \
        "$BUILD/addrfunc.wasm" >"$BUILD/addrfunc-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/addrfunc.wasm" \
            --expect-exit "$af_native_rc" \
            --expect-out "$BUILD/addrfunc.gcc.out" \
            --save-out "$BUILD/addrfunc.wasm.out"; then
        ok "the lifted addrfunc matches on wasm32"
    else
        bad "the wasm32 addrfunc leg failed"
    fi
else
    cat "$BUILD/addrfunc-wasm.log"
    bad "build-wasm.sh failed to build addrfunc.wasm"
fi

# The negative control: the same function also materialises the address of a
# data object in .text. The target is an exact STT_OBJECT start in an
# executable section, so the pass must reject it by symbol type and leave the
# dispatcher and the lifted bodies unchanged.
say "addrfunc_data: a data address in .text must not be seeded"
af_data=$(nm "$FIXTURES/addrfunc_data" | awk '$3=="addrfunc_data"{print $1}')
af_data_hex=$(printf '%016x' "$((16#${af_data:-0}))")
af_data_sec=$(readelf -sW "$FIXTURES/addrfunc_data" \
    | awk '$4=="OBJECT" && $8=="addrfunc_data"{print $7}')
af_data_flags=$(readelf -SW "$FIXTURES/addrfunc_data" \
    | awk -v n="$af_data_sec" '$1=="[" && $2==n"]" {print $9}')
if [ -n "${af_data:-}" ] && [ "$af_data_flags" = "AX" ]; then
    ok "addrfunc_data names a data object in executable .text at 0x$af_data_hex"
else
    bad "addrfunc_data is not an OBJECT in an executable section"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/addrfunc_data" -o "$BUILD/addrfunc_data.ll" \
        --stats >"$BUILD/addrfunc_data.out" 2>"$BUILD/addrfunc_data.err"; then
    ok "lifted addrfunc_data: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/addrfunc_data.err" | head -1)"
else
    bad "x64lang failed on addrfunc_data: $(head -1 "$BUILD/addrfunc_data.err")"
fi
if [ -n "${af_data:-}" ] && ! dispatch_has "$BUILD/addrfunc_data.ll" "$((16#$af_data))"; then
    ok "the dispatcher has no case for the data address 0x$af_data_hex"
else
    bad "the data address 0x$af_data_hex was seeded as a function"
fi
if ! grep -qE 'define internal void @x64_[0-9a-f]{16}_addrfunc_data\(ptr %st\)' \
        "$BUILD/addrfunc_data.ll"; then
    ok "addrfunc_data has no lifted body"
else
    bad "addrfunc_data was emitted as a lifted function"
fi
af_data_native_rc=0
lock "$FIXTURES/addrfunc_data" >"$BUILD/addrfunc_data.gcc.out" \
    2>"$BUILD/addrfunc_data.gcc.err" || af_data_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/addrfunc_data.ll" \
        "$BUILD/addrfunc_data.native" >"$BUILD/addrfunc_data-link.log" 2>&1; then
    af_data_lifted_rc=0
    lock "$BUILD/addrfunc_data.native" >"$BUILD/addrfunc_data.lifted.out" \
        2>"$BUILD/addrfunc_data.lifted.err" || af_data_lifted_rc=$?
    if [ "$af_data_lifted_rc" -eq "$af_data_native_rc" ] \
            && cmp -s "$BUILD/addrfunc_data.lifted.out" "$BUILD/addrfunc_data.gcc.out"; then
        ok "lifted addrfunc_data exits $af_data_lifted_rc like the native binary"
    else
        bad "lifted addrfunc_data differs: native_rc=$af_data_native_rc \
lifted_rc=$af_data_lifted_rc \
$(head -1 "$BUILD/addrfunc_data.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/addrfunc_data-link.log"
    bad "build-wasm.sh --native failed on addrfunc_data"
fi
if lock ./scripts/build-wasm.sh "$BUILD/addrfunc_data.ll" \
        "$BUILD/addrfunc_data.wasm" >"$BUILD/addrfunc_data-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/addrfunc_data.wasm" \
            --expect-exit "$af_data_native_rc" \
            --expect-out "$BUILD/addrfunc_data.gcc.out" \
            --save-out "$BUILD/addrfunc_data.wasm.out"; then
        ok "the lifted addrfunc_data matches on wasm32"
    else
        bad "the wasm32 addrfunc_data leg failed"
    fi
else
    cat "$BUILD/addrfunc_data-wasm.log"
    bad "build-wasm.sh failed to build addrfunc_data.wasm"
fi

# --- 8c5b. an address-materialised CPU-feature candidate ------------------
# The callback is reached only through the `lea` in app_main; that seed is a
# candidate, so its VEX body is skipped instead of aborting the reachable lift.
# The skipped function must not be emitted or dispatched: calling it traps
# reason 4 at its own address, exactly like any other non-lifted target.
say "addrfunc_avx: an address-taken AVX callback is skipped, not executed"
aa_cb=$(nm "$FIXTURES/addrfunc_avx" | awk '$3=="addrfunc_cb"{print $1}')
aa_cb_hex=$(printf '%016x' "$((16#${aa_cb:-0}))")
if [ -n "${aa_cb:-}" ]; then
    ok "addrfunc_avx names the address-taken callback at 0x$aa_cb_hex"
else
    bad "cannot read addrfunc_cb from the addrfunc_avx fixture"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/addrfunc_avx" -o "$BUILD/addrfunc_avx.ll" \
        --stats >"$BUILD/addrfunc_avx.out" 2>"$BUILD/addrfunc_avx.err"; then
    ok "lifted addrfunc_avx without --lift-all: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/addrfunc_avx.err" | head -1), \
$(grep -o 'skipped=[0-9]*' "$BUILD/addrfunc_avx.err" | head -1)"
else
    bad "x64lang refused the address-taken AVX candidate: \
$(head -1 "$BUILD/addrfunc_avx.err")"
fi
if grep -q "skipped=1" "$BUILD/addrfunc_avx.err" \
        && grep -qE "^x64lang: skipped addrfunc_cb at 0x$aa_cb_hex .*VEX vpermilps .*at 0x$aa_cb_hex \[c4 e3 79 04" \
        "$BUILD/addrfunc_avx.err"; then
    ok "the address-taken AVX callback is reported skipped with its bytes: \
$(grep '^x64lang: skipped ' "$BUILD/addrfunc_avx.err" | head -1)"
else
    bad "the address-taken AVX callback is not reported skipped: \
$(grep 'skipped' "$BUILD/addrfunc_avx.err" | head -2)"
fi
if ! dispatch_has "$BUILD/addrfunc_avx.ll" "$((16#$aa_cb))" \
        && ! grep -qE 'define internal void @x64_[0-9a-f]*_addrfunc_cb\(ptr %st\)' \
        "$BUILD/addrfunc_avx.ll"; then
    ok "the skipped callback has no dispatcher row and no lifted body"
else
    bad "the skipped address-taken callback was emitted or dispatched"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/addrfunc_avx.ll" \
        "$BUILD/addrfunc_avx.native" >"$BUILD/addrfunc_avx-link.log" 2>&1; then
    aa_rc=0
    lock "$BUILD/addrfunc_avx.native" >"$BUILD/addrfunc_avx.lifted.out" \
        2>"$BUILD/addrfunc_avx.lifted.err" || aa_rc=$?
    if [ "$aa_rc" -eq 132 ] \
            && grep -qE "guest trap at 0x0*$aa_cb_hex reason 4" \
                    "$BUILD/addrfunc_avx.lifted.err"; then
        ok "calling the skipped address-taken callback traps reason 4 at 0x$aa_cb_hex"
    else
        bad "the skipped address-taken callback did not trap reason 4: rc=$aa_rc \
$(head -1 "$BUILD/addrfunc_avx.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/addrfunc_avx-link.log"
    bad "build-wasm.sh --native failed on addrfunc_avx"
fi

# --- 8c5c. a direct call overrides the address-taken candidate -------------
# Same callback and bytes as 8c5b, but app_main also calls it directly. Direct
# call targets are hard edges: the candidate mark from the materialised address
# must be cleared, so the VEX bytes abort the lift instead of becoming a skip.
say "addrfunc_avx_direct: a direct call keeps the AVX callback a hard error"
ad_cb=$(nm "$FIXTURES/addrfunc_avx_direct" | awk '$3=="addrfunc_cb"{print $1}')
ad_cb_hex=$(printf '%016x' "$((16#${ad_cb:-0}))")
rm -f "$BUILD/addrfunc_avx_direct.ll"
ad_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/addrfunc_avx_direct" \
    -o "$BUILD/addrfunc_avx_direct.ll" --stats \
    >"$BUILD/addrfunc_avx_direct.out" 2>"$BUILD/addrfunc_avx_direct.err" || ad_rc=$?
if [ "$ad_rc" -ne 0 ] && [ "$ad_rc" -ne 132 ] \
        && grep -qE "VEX vpermilps: is not in the lifted VEX subset at 0x$ad_cb_hex \[c4 e3 79 04\] in addrfunc_cb" \
                "$BUILD/addrfunc_avx_direct.err" \
        && [ ! -e "$BUILD/addrfunc_avx_direct.ll" ]; then
    ok "direct call target addrfunc_cb stays a hard VEX error and writes no .ll"
elif [ "$ad_rc" -eq 0 ]; then
    bad "a direct call target was skipped as a candidate: \
$(grep 'skipped=' "$BUILD/addrfunc_avx_direct.err" | head -1)"
else
    bad "addrfunc_avx_direct failed for the wrong reason (rc=$ad_rc): \
$(head -1 "$BUILD/addrfunc_avx_direct.err")"
fi

# --- 8c6. data/vtable function pointers ------------------------------------
# A vtable's aligned pointer word is the only reference to its callback; no
# instruction names it. The data-section scan must seed the exact sized
# STT_FUNC start it holds, and must ignore the neighbouring word that points
# at a data object in the same .data.rel.ro section.
say "vtable: a .data.rel.ro function pointer seeds its callback"
vt_cb=$(nm "$FIXTURES/vtable" | awk '$3=="vtable_cb"{print $1}')
vt_data=$(nm "$FIXTURES/vtable" | awk '$3=="vtable_data"{print $1}')
vt_cb_hex=$(printf '%016x' "$((16#${vt_cb:-0}))")
vt_data_hex=$(printf '%016x' "$((16#${vt_data:-0}))")
vt_sec=$(readelf -sW "$FIXTURES/vtable" \
    | awk '$4=="OBJECT" && $8=="vtable_ops"{print $7}')
vt_secname=$(readelf -SW "$FIXTURES/vtable" \
    | awk -v n="$vt_sec" '$1=="[" && $2==n"]" {print $3}')
if [ -n "${vt_cb:-}" ] && [ -n "${vt_data:-}" ] \
        && [ "$vt_secname" = ".data.rel.ro" ]; then
    ok "vtable names vtable_cb at 0x$vt_cb_hex and a .data.rel.ro data object at 0x$vt_data_hex"
else
    bad "the vtable fixture lacks vtable_cb/vtable_data or the .data.rel.ro table"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/vtable" -o "$BUILD/vtable.ll" \
        --stats >"$BUILD/vtable.out" 2>"$BUILD/vtable.err"; then
    ok "lifted vtable without --lift-all: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/vtable.err" | head -1)"
else
    bad "x64lang failed on vtable: $(head -1 "$BUILD/vtable.err")"
fi
if [ -n "${vt_cb:-}" ] && dispatch_has "$BUILD/vtable.ll" "$((16#$vt_cb))"; then
    ok "the dispatcher includes the .data.rel.ro callback at 0x$vt_cb_hex"
else
    bad "the dispatcher is missing vtable_cb at 0x$vt_cb_hex"
fi
if [ -n "${vt_data:-}" ] && ! dispatch_has "$BUILD/vtable.ll" "$((16#$vt_data))"; then
    ok "the dispatcher has no case for the data address 0x$vt_data_hex"
else
    bad "the data address 0x$vt_data_hex was seeded as a function"
fi
if grep -qE 'define internal void @x64_[0-9a-f]{16}_vtable_cb\(ptr %st\)' \
        "$BUILD/vtable.ll" \
        && ! grep -qE 'define internal void @x64_[0-9a-f]{16}_vtable_data\(ptr %st\)' \
        "$BUILD/vtable.ll"; then
    ok "vtable_cb is emitted as a lifted function and vtable_data is not"
else
    bad "vtable_cb/vtable_data emission does not match the data-scan rule"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/vtable.ll" -o /dev/null \
            2>"$BUILD/vtable-verify.log"; then
        ok "LLVM verifier accepts vtable.ll"
    else
        cat "$BUILD/vtable-verify.log"
        bad "vtable.ll does not verify"
    fi
fi
vt_native_rc=0
lock "$FIXTURES/vtable" >"$BUILD/vtable.gcc.out" \
    2>"$BUILD/vtable.gcc.err" || vt_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/vtable.ll" \
        "$BUILD/vtable.native" >"$BUILD/vtable-link.log" 2>&1; then
    vt_lifted_rc=0
    lock "$BUILD/vtable.native" >"$BUILD/vtable.lifted.out" \
        2>"$BUILD/vtable.lifted.err" || vt_lifted_rc=$?
    if [ "$vt_lifted_rc" -eq "$vt_native_rc" ] \
            && cmp -s "$BUILD/vtable.lifted.out" "$BUILD/vtable.gcc.out" \
            && [ "$(cat "$BUILD/vtable.lifted.out")" = "V" ]; then
        ok "lifted vtable printed V and exited $vt_lifted_rc like the native binary"
    else
        bad "lifted vtable differs: native_rc=$vt_native_rc \
lifted_rc=$vt_lifted_rc native=$(cat "$BUILD/vtable.gcc.out" 2>/dev/null) \
lifted=$(cat "$BUILD/vtable.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/vtable.lifted.err" 2>/dev/null)"
    fi
else
    cat "$BUILD/vtable-link.log"
    bad "build-wasm.sh --native failed on vtable"
fi
if lock ./scripts/build-wasm.sh "$BUILD/vtable.ll" \
        "$BUILD/vtable.wasm" >"$BUILD/vtable-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/vtable.wasm" \
            --expect-exit "$vt_native_rc" \
            --expect-out "$BUILD/vtable.gcc.out" \
            --save-out "$BUILD/vtable.wasm.out"; then
        ok "the lifted vtable matches on wasm32"
    else
        bad "the wasm32 vtable leg failed"
    fi
else
    cat "$BUILD/vtable-wasm.log"
    bad "build-wasm.sh failed to build vtable.wasm"
fi

# --- 8c2. --lift-all: an AVX implementation is skipped, not guessed -------
# funcptr is one executable holding op_sse2 (a plain `lea`, fully implemented)
# and op_avx (four VEX instructions), selected through a function pointer. No
# seed reaches either implementation, so only the whole-program survey puts
# op_sse2 in the dispatcher -- and op_avx must be reported skipped instead of
# aborting the lift (it used to be "unsupported opcode at 0xc5"), never emitted
# and never invented: a call to it is the dispatcher's reason-4 trap.
say "lift-all: a VEX implementation is skipped and reported, the SSE2 one runs"
fp_sse2=$(nm "$FIXTURES/funcptr" | awk '$3=="op_sse2"{print $1}')
fp_avx=$(nm "$FIXTURES/funcptr" | awk '$3=="op_avx"{print $1}')
fp_sse2_hex=$(printf '%016x' "$((16#${fp_sse2:-0}))")
fp_avx_hex=$(printf '%016x' "$((16#${fp_avx:-0}))")
if [ -n "${fp_sse2:-}" ] && [ -n "${fp_avx:-}" ]; then
    ok "funcptr names op_sse2 at 0x$fp_sse2_hex and op_avx at 0x$fp_avx_hex"
else
    bad "cannot read op_sse2/op_avx from the funcptr fixture"
fi
for one in funcptr funcptr_skip; do
    if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/$one" --lift-all -o "$BUILD/$one.ll" \
            --stats >"$BUILD/$one.out" 2>"$BUILD/$one.err"; then
        ok "lifted $one with --lift-all: $(grep -o 'functions=[0-9]* instructions=[0-9]*' \
"$BUILD/$one.err" | head -1)"
    else
        bad "x64lang refused $one under --lift-all: $(head -1 "$BUILD/$one.err")"
    fi
done
if grep -q "skipped=1" "$BUILD/funcptr.err" \
        && grep -q "skipped=1" "$BUILD/funcptr_skip.err"; then
    ok "--stats reports the one skipped function in both builds"
else
    bad "--stats does not report skipped=1: \
$(grep -o 'skipped=[0-9]*' "$BUILD/funcptr.err" | head -1)"
fi
if grep -qE "^x64lang: skipped op_avx at 0x$fp_avx_hex .*VEX vpermilps .*at 0x$fp_avx_hex \[c4 e3 79 04" \
        "$BUILD/funcptr.err" \
        && [ "$(grep -c '^x64lang: skipped ' "$BUILD/funcptr.err")" -eq 1 ]; then
    ok "the AVX implementation is reported once, with its address and bytes: \
$(grep '^x64lang: skipped ' "$BUILD/funcptr.err" | head -1)"
else
    bad "the skip report does not name op_avx at 0x$fp_avx_hex: \
$(head -2 "$BUILD/funcptr.err")"
fi
if [ "$(grep -c '^; skipped ' "$BUILD/funcptr.ll")" -eq 1 ] \
        && grep -q '^; --lift-all skipped 1 function(s)' "$BUILD/funcptr.ll" \
        && ! grep -q 'define internal void @x64_[0-9a-f]*_op_avx(ptr %st)' \
                "$BUILD/funcptr.ll"; then
    ok "the IR records the skip in its header and emits no op_avx body"
else
    bad "the IR does not carry exactly one skip record and no op_avx body"
fi
if dispatch_has "$BUILD/funcptr.ll" "$((16#$fp_sse2_hex))" \
        && ! dispatch_has "$BUILD/funcptr.ll" "$((16#$fp_avx_hex))"; then
    ok "the dispatcher has op_sse2 at 0x$fp_sse2_hex and no case for op_avx"
else
    bad "the dispatcher does not match the skip (op_sse2 0x$fp_sse2_hex, \
op_avx 0x$fp_avx_hex)"
fi
# The skip must not hide a hard error: every other lift failure keeps aborting.
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/badop" --lift-all -o "$BUILD/badop_all.ll" \
        2>"$BUILD/badop_all.err"; then
    bad "under --lift-all x64lang accepted a non-CPU-feature bad opcode"
else
    if grep -q "unsupported opcode at 0x" "$BUILD/badop_all.err"; then
        ok "a non-CPU-feature bad opcode is still a hard --lift-all error: \
$(cat "$BUILD/badop_all.err")"
    else
        bad "the --lift-all badop error lost its address: $(cat "$BUILD/badop_all.err")"
    fi
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/funcptr.ll" -o /dev/null \
            2>"$BUILD/funcptr-verify.log"; then
        ok "LLVM verifier accepts funcptr.ll"
    else
        cat "$BUILD/funcptr-verify.log"
        bad "funcptr.ll does not verify"
    fi
fi
for one in funcptr funcptr_skip; do
    if lock ./scripts/build-wasm.sh --native "$BUILD/$one.ll" "$BUILD/$one.native" \
            >"$BUILD/$one-link.log" 2>&1; then
        ok "build-wasm.sh --native linked build/$one.native"
    else
        cat "$BUILD/$one-link.log"
        bad "build-wasm.sh --native failed on the lifted $one IR"
    fi
done
# The supported implementation runs and prints 5, exactly like the native
# binary: the skip did not cost the lifted program the code it does implement.
if [ -x "$BUILD/funcptr.native" ]; then
    native_rc=0
    lock "$FIXTURES/funcptr" >"$BUILD/funcptr.guest.out" 2>/dev/null || native_rc=$?
    lifted_rc=0
    lock "$BUILD/funcptr.native" >"$BUILD/funcptr.lifted.out" \
        2>"$BUILD/funcptr.lifted.err" || lifted_rc=$?
    if [ "$native_rc" -eq 0 ] && [ "$lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/funcptr.lifted.out" "$BUILD/funcptr.guest.out" \
            && [ "$(cat "$BUILD/funcptr.lifted.out")" = "5" ]; then
        ok "the lifted op_sse2 runs and prints 5 like the native binary"
    else
        bad "the lifted op_sse2 differs from the native binary: \
native_rc=$native_rc lifted_rc=$lifted_rc \
native=$(cat "$BUILD/funcptr.guest.out" 2>/dev/null) \
lifted=$(cat "$BUILD/funcptr.lifted.out" 2>/dev/null) \
$(head -1 "$BUILD/funcptr.lifted.err" 2>/dev/null)"
    fi
fi
# Calling the skipped implementation is the dispatcher's reason-4 trap at its
# own address: no guessed body, no silent no-op, no exit 0.
if [ -x "$BUILD/funcptr_skip.native" ]; then
    skip_rc=0
    lock "$BUILD/funcptr_skip.native" >/dev/null 2>"$BUILD/funcptr_skip.err" \
        || skip_rc=$?
    if [ "$skip_rc" -eq 132 ] \
            && grep -qE "guest trap at 0x0*${fp_avx} reason 4" \
                    "$BUILD/funcptr_skip.err"; then
        ok "a call to the skipped op_avx traps reason 4 at 0x$fp_avx_hex: \
$(head -1 "$BUILD/funcptr_skip.err")"
    else
        bad "the skipped op_avx did not trap reason 4 at 0x$fp_avx_hex: \
rc=$skip_rc $(head -1 "$BUILD/funcptr_skip.err" 2>/dev/null)"
    fi
fi

# --- 8d. fini_zero: a zero-sized crt .fini entry must lift and return ------
# glibc's crti emits `_fini` in `.fini` with st_size 0, and every static glibc
# binary tail-jumps to it from call_fini. The narrow rule decodes the entry to
# its ret and records the exact end (9 bytes here), so the lift must succeed and
# the lifted run must return from _fini and exit like the native binary.
say "fini_zero: a zero-sized .fini entry is bounded by decoding to its ret"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/fini_zero" -o "$BUILD/fini_zero.ll" \
        --stats >"$BUILD/fini_zero.out" 2>"$BUILD/fini_zero.err"; then
    ok "lifted the zero-sized _fini: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/fini_zero.err" | head -1)"
else
    bad "x64lang refused the zero-sized _fini: $(head -1 "$BUILD/fini_zero.err")"
fi
if [ -f "$BUILD/fini_zero.ll" ] && grep -q '_fini(ptr %st)' "$BUILD/fini_zero.ll"; then
    ok "_fini is its own lifted function"
else
    bad "_fini did not become a lifted function"
fi
if [ -f "$BUILD/fini_zero.ll" ] && grep -q 'i64 9\], align 8' "$BUILD/fini_zero.ll"; then
    ok "the recorded .fini size is the decoded 9-byte extent, not the symbol's 0"
else
    bad "the .fini size is not the decoded extent"
fi
fini_native_rc=0
"$FIXTURES/fini_zero" || fini_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/fini_zero.ll" \
        "$BUILD/fini_zero.native" >"$BUILD/fini_zero-link.log" 2>&1; then
    fini_lifted_rc=0
    lock "$BUILD/fini_zero.native" || fini_lifted_rc=$?
    if [ "$fini_native_rc" -eq "$fini_lifted_rc" ] && [ "$fini_lifted_rc" -eq 0 ]; then
        ok "_fini was called and returned: native and lifted both exit 0"
    else
        bad "fini_zero exit codes differ: native=$fini_native_rc lifted=$fini_lifted_rc"
    fi
else
    cat "$BUILD/fini_zero-link.log"
    bad "build-wasm.sh --native failed on fini_zero"
fi

# --- 8e. fini_bad: the same shape without a terminator stays a hard error --
# No ret/hlt inside `.fini` means the end cannot be verified. The lift must
# refuse it with a diagnostic naming the symbol, and must not leave a .ll.
say "fini_bad: a zero-sized .fini without ret/hlt must be refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/fini_bad" -o "$BUILD/fini_bad.ll" \
        2>"$BUILD/fini_bad.err"; then
    bad "x64lang accepted a .fini whose end cannot be verified"
else
    if grep -q 'zero-sized _fini' "$BUILD/fini_bad.err" \
            && grep -q 'no ret/hlt' "$BUILD/fini_bad.err"; then
        ok "refused without guessing a size: $(cat "$BUILD/fini_bad.err")"
    else
        bad "the refusal does not explain the unbounded .fini: \
$(head -1 "$BUILD/fini_bad.err")"
    fi
fi
if [ -f "$BUILD/fini_bad.ll" ]; then
    bad "a failed lift left $BUILD/fini_bad.ll behind"
else
    ok "a failed lift wrote no .ll"
fi

# --- 8d2. init_array: static ET_EXEC constructors and destructors ----------
# A static non-PIE image has no PT_DYNAMIC, so its .init_array/.fini_array must
# come from the section headers (cross-checked by __init_array_start/__end).
# Both entries name zero-sized `.text` stubs: init_stub calls note_init and
# tail-jumps to tm_stub, while fini_stub calls note_fini and returns. _start
# walks both arrays explicitly (the -nostdlib crt1.o job), so the native,
# lifted-native and wasm32 runs must all print "ISF" and exit 0.
say "init_array: static .init_array/.fini_array and zero-sized .text stubs"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/init_array" -o "$BUILD/init_array.ll" \
        --stats >"$BUILD/init_array.out" 2>"$BUILD/init_array.err"; then
    ok "lifted the static init/fini arrays: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/init_array.err" | head -1)"
else
    bad "x64lang refused the static init/fini arrays: \
$(head -1 "$BUILD/init_array.err")"
fi
if [ -f "$BUILD/init_array.ll" ] \
        && grep -qE 'define internal void @x64_[0-9a-f]{16}_init_stub\(ptr %st\)' \
                "$BUILD/init_array.ll" \
        && grep -qE 'define internal void @x64_[0-9a-f]{16}_tm_stub\(ptr %st\)' \
                "$BUILD/init_array.ll" \
        && grep -qE 'define internal void @x64_[0-9a-f]{16}_fini_stub\(ptr %st\)' \
                "$BUILD/init_array.ll"; then
    ok "the .init_array/.fini_array zero-sized stubs are lifted functions"
else
    bad "the static array entries were not seeded as lifted functions"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -S "$BUILD/init_array.ll" -o /dev/null \
            2>"$BUILD/init_array-verify.log"; then
        ok "LLVM verifier accepts init_array.ll"
    else
        cat "$BUILD/init_array-verify.log"
        bad "init_array.ll does not verify"
    fi
fi
init_native_rc=0
lock "$FIXTURES/init_array" >"$BUILD/init_array.gcc.out" \
    2>"$BUILD/init_array.gcc.err" || init_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/init_array.ll" \
        "$BUILD/init_array.native" >"$BUILD/init_array-link.log" 2>&1; then
    init_lifted_rc=0
    lock "$BUILD/init_array.native" >"$BUILD/init_array.lifted.out" \
        2>"$BUILD/init_array.lifted.err" || init_lifted_rc=$?
    if [ "$init_lifted_rc" -eq "$init_native_rc" ] \
            && cmp -s "$BUILD/init_array.lifted.out" "$BUILD/init_array.gcc.out"; then
        ok "lifted init_array matches the native run byte-for-byte and exits \
$init_lifted_rc: $(cat "$BUILD/init_array.lifted.out")"
    else
        bad "lifted init_array differs: native_rc=$init_native_rc \
lifted_rc=$init_lifted_rc native=$(cat "$BUILD/init_array.gcc.out" 2>/dev/null) \
lifted=$(cat "$BUILD/init_array.lifted.out" 2>/dev/null)"
    fi
else
    cat "$BUILD/init_array-link.log"
    bad "build-wasm.sh --native failed on init_array"
fi
if lock ./scripts/build-wasm.sh "$BUILD/init_array.ll" \
        "$BUILD/init_array.wasm" >"$BUILD/init_array-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/init_array.wasm" \
            --expect-exit "$init_native_rc" \
            --expect-out "$BUILD/init_array.gcc.out" \
            --save-out "$BUILD/init_array.wasm.out"; then
        ok "the lifted init_array matches on wasm32"
    else
        bad "the wasm32 init_array leg failed"
    fi
else
    cat "$BUILD/init_array-wasm.log"
    bad "build-wasm.sh failed to build init_array.wasm"
fi

# --- 8d3. malformed static arrays stay deterministic hard errors -----------
say "init_bad: a .init_array whose size is not a multiple of 8 is refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/init_bad" -o "$BUILD/init_bad.ll" \
        2>"$BUILD/init_bad.err"; then
    bad "x64lang accepted a .init_array with a partial entry"
else
    if grep -q '\.init_array size 0xc is not a multiple of 8' "$BUILD/init_bad.err"; then
        ok "refused the partial .init_array: $(cat "$BUILD/init_bad.err")"
    else
        bad "the .init_array size error is not deterministic: \
$(head -1 "$BUILD/init_bad.err")"
    fi
fi
if [ -f "$BUILD/init_bad.ll" ]; then
    bad "a failed init_bad lift left a .ll behind"
else
    ok "init_bad wrote no .ll"
fi
say "init_many: a .init_array over LF_INITFN_MAX is refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/init_many" -o "$BUILD/init_many.ll" \
        2>"$BUILD/init_many.err"; then
    bad "x64lang accepted a .init_array with more than 128 entries"
else
    if grep -q 'more than 128 \.init_array entries' "$BUILD/init_many.err"; then
        ok "refused the oversized .init_array: $(cat "$BUILD/init_many.err")"
    else
        bad "the .init_array bound error is not deterministic: \
$(head -1 "$BUILD/init_many.err")"
    fi
fi
say "init_oob: a .fini_array slot outside the image is refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/init_oob" -o "$BUILD/init_oob.ll" \
        2>"$BUILD/init_oob.err"; then
    bad "x64lang accepted a .fini_array entry outside every module"
else
    if grep -q 'fini_array entry 0x0000000000000010 is outside every module image' \
            "$BUILD/init_oob.err"; then
        ok "refused the out-of-image .fini_array slot: \
$(cat "$BUILD/init_oob.err")"
    else
        bad "the .fini_array entry error is not deterministic: \
$(head -1 "$BUILD/init_oob.err")"
    fi
fi

# --- 8f. midjump: a direct jump into a valid instruction boundary ----------
# Hot/cold splitting points a direct jump inside a sized function (uya-agent's
# `jmp uw_update_context_1.cold+0x5`). The target is not a symbol entry but is
# the first byte of the containing symbol's second instruction, so the lifter
# must seed it as its own entry from exactly that address, bounded by
# st_value + st_size. The 5-byte prologue before it must not run and the mid
# block's ret must return to the caller: the native and lifted runs both have
# to exit 42.
say "midjump: a mid-function direct-jump target is its own lifted entry"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midjump" -o "$BUILD/midjump.ll" \
        --stats >"$BUILD/midjump.out" 2>"$BUILD/midjump.err"; then
    ok "lifted the mid-function target: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/midjump.err" | head -1)"
else
    bad "x64lang refused a valid mid-function target: $(head -1 "$BUILD/midjump.err")"
fi
mid_sym=$(readelf -sW "$FIXTURES/midjump" \
    | awk '$4=="FUNC" && $8=="midjump_target" {print $2; exit}')
mid_addr=$(grep -oE 'x64_[0-9a-f]{16}_midjump_target\(ptr %st\)' \
    "$BUILD/midjump.ll" 2>/dev/null | head -1 \
    | sed -E 's/^x64_([0-9a-f]{16})_.*/\1/')
mid_sym_hex=""
[ -n "$mid_sym" ] && mid_sym_hex=$(printf '%016x' "$((16#$mid_sym))")
if [ -n "$mid_sym_hex" ] && [ -n "$mid_addr" ] && [ "$mid_addr" != "$mid_sym_hex" ]; then
    ok "midjump_target is lifted from 0x$mid_addr, not its symbol entry 0x$mid_sym"
else
    bad "the mid entry was not seeded from the target address \
(entry=0x$mid_sym, lifted=0x$mid_addr)"
fi
if [ -n "$mid_addr" ] && dispatch_has "$BUILD/midjump.ll" "$((16#$mid_addr))"; then
    ok "the dispatcher includes the mid entry 0x$mid_addr"
else
    bad "the dispatcher does not include the mid entry 0x$mid_addr"
fi
if [ -f "$BUILD/midjump.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/midjump.ll" \
            2>"$BUILD/midjump.verify"; then
        ok "LLVM verifier accepts midjump.ll"
    else
        cat "$BUILD/midjump.verify"
        bad "midjump.ll does not verify"
    fi
fi
mid_native_rc=0
"$FIXTURES/midjump" || mid_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/midjump.ll" \
        "$BUILD/midjump.native" >"$BUILD/midjump-link.log" 2>&1; then
    mid_lifted_rc=0
    lock "$BUILD/midjump.native" || mid_lifted_rc=$?
    if [ "$mid_native_rc" -eq "$mid_lifted_rc" ] && [ "$mid_lifted_rc" -eq 42 ]; then
        ok "midjump returned normally: native and lifted both exit 42"
    else
        bad "midjump exit codes differ or are wrong: \
native=$mid_native_rc lifted=$mid_lifted_rc"
    fi
else
    cat "$BUILD/midjump-link.log"
    bad "build-wasm.sh --native failed on midjump"
fi

# --- 8g. midjump_bad: a mid-instruction target is still a hard error -------
# The same shape, but the jump lands two bytes into the 5-byte `mov` immediate.
# That address is not an instruction boundary of the containing symbol, so the
# lifter must refuse it (naming the exact address and bytes) instead of lifting
# from a middle-of-instruction address, and it must leave no .ll behind.
say "midjump_bad: a mid-instruction direct-jump target must be refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midjump_bad" -o "$BUILD/midjump_bad.ll" \
        2>"$BUILD/midjump_bad.err"; then
    bad "x64lang accepted a target that is not an instruction boundary"
else
    mid_bad_sym=$(readelf -sW "$FIXTURES/midjump_bad" \
        | awk '$4=="FUNC" && $8=="midjump_bad_target" {print $2; exit}')
    mid_bad_hex=$(printf '0x%016x' "$((16#$mid_bad_sym + 2))")
    if grep -q "$mid_bad_hex is inside midjump_bad_target (+0x2) but is not an \
instruction boundary" "$BUILD/midjump_bad.err" \
            && grep -q '\[33 22 11' "$BUILD/midjump_bad.err"; then
        ok "refused with the exact address and bytes: $(cat "$BUILD/midjump_bad.err")"
    else
        bad "the refusal does not name the address and bytes: \
$(head -1 "$BUILD/midjump_bad.err")"
    fi
fi
if [ -f "$BUILD/midjump_bad.ll" ]; then
    bad "a failed mid-instruction lift left $BUILD/midjump_bad.ll behind"
else
    ok "a failed mid-instruction lift wrote no .ll"
fi

# --- 8h. midjcc: a cross-function conditional branch keeps both edges ------
# uya-agent's reachable path hits `je __libc_message.cold` at 0x8618b9. The
# fixture has that shape twice (rel8 and rel32): a jcc into the middle of
# another sized function. The taken edge must become a call to the seeded mid
# entry -- the skipped prologue must not run -- and the fall-through must stay
# a real edge. The native and lifted runs must both exit 42, which is only true
# if every taken and fall-through call reached the right block.
say "midjcc: a conditional branch into another function's middle keeps both successors"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midjcc" -o "$BUILD/midjcc.ll" \
        --stats >"$BUILD/midjcc.out" 2>"$BUILD/midjcc.err"; then
    ok "lifted the conditional mid-function targets: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/midjcc.err" | head -1)"
else
    bad "x64lang refused a valid conditional mid-function target: \
$(head -1 "$BUILD/midjcc.err")"
fi
midjcc_sym=$(readelf -sW "$FIXTURES/midjcc" \
    | awk '$4=="FUNC" && $8=="midjcc_target" {print $2; exit}')
midjcc_sym32=$(readelf -sW "$FIXTURES/midjcc" \
    | awk '$4=="FUNC" && $8=="midjcc_target32" {print $2; exit}')
midjcc_mid=""
midjcc_mid32=""
midjcc_entry=""
midjcc_entry32=""
[ -n "$midjcc_sym" ] && midjcc_mid=$(printf '%016x' "$((16#$midjcc_sym + 6))")
[ -n "$midjcc_sym32" ] && midjcc_mid32=$(printf '%016x' "$((16#$midjcc_sym32 + 205))")
[ -n "$midjcc_sym" ] && midjcc_entry=$(printf '%016x' "$((16#$midjcc_sym))")
[ -n "$midjcc_sym32" ] && midjcc_entry32=$(printf '%016x' "$((16#$midjcc_sym32))")
if [ -n "$midjcc_mid" ] && [ -n "$midjcc_mid32" ] \
        && grep -q "x64_${midjcc_mid}_midjcc_target(ptr %st)" "$BUILD/midjcc.ll" \
        && grep -q "x64_${midjcc_mid32}_midjcc_target32(ptr %st)" "$BUILD/midjcc.ll"; then
    ok "both jcc targets are lifted from 0x$midjcc_mid and 0x$midjcc_mid32, \
not their symbol entries"
else
    bad "the jcc targets were not seeded from their target addresses"
fi
if [ -n "$midjcc_entry" ] && [ -n "$midjcc_entry32" ] \
        && ! grep -q "define internal void @x64_${midjcc_entry}_midjcc_target(ptr %st)" \
                "$BUILD/midjcc.ll" \
        && ! grep -q "define internal void @x64_${midjcc_entry32}_midjcc_target32(ptr %st)" \
                "$BUILD/midjcc.ll"; then
    ok "neither jcc was rewritten to the containing symbol entry"
else
    bad "a cross-function jcc was rewritten to the symbol entry"
fi
if grep -qE '^  br i1 %t[0-9]+, label %x64x[0-9a-f]{16}, label %L[0-9]+$' \
        "$BUILD/midjcc.ll"; then
    ok "the cross-function jcc is still a two-target br i1 (taken and fall-through)"
else
    bad "the cross-function jcc lost one of its successors"
fi
if [ -f "$BUILD/midjcc.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/midjcc.ll" \
            2>"$BUILD/midjcc.verify"; then
        ok "LLVM verifier accepts midjcc.ll"
    else
        cat "$BUILD/midjcc.verify"
        bad "midjcc.ll does not verify"
    fi
fi
midjcc_native_rc=0
"$FIXTURES/midjcc" || midjcc_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/midjcc.ll" \
        "$BUILD/midjcc.native" >"$BUILD/midjcc-link.log" 2>&1; then
    midjcc_lifted_rc=0
    lock "$BUILD/midjcc.native" || midjcc_lifted_rc=$?
    if [ "$midjcc_native_rc" -eq "$midjcc_lifted_rc" ] && [ "$midjcc_lifted_rc" -eq 42 ]; then
        ok "midjcc took and skipped both branches: native and lifted both exit 42"
    else
        bad "midjcc exit codes differ or are wrong: \
native=$midjcc_native_rc lifted=$midjcc_lifted_rc"
    fi
else
    cat "$BUILD/midjcc-link.log"
    bad "build-wasm.sh --native failed on midjcc"
fi

# --- 8i. midjcc_bad: a mid-instruction jcc target is still a hard error -----
# The same conditional shape with the jump landing two bytes into the 5-byte
# `mov` immediate. That address is not an instruction boundary of the
# containing symbol, so the lifter must refuse it (naming the exact address and
# bytes) instead of lifting from a middle-of-instruction address, and it must
# leave no .ll behind.
say "midjcc_bad: a mid-instruction conditional-branch target must be refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midjcc_bad" -o "$BUILD/midjcc_bad.ll" \
        2>"$BUILD/midjcc_bad.err"; then
    bad "x64lang accepted a conditional target that is not an instruction boundary"
else
    midjcc_bad_sym=$(readelf -sW "$FIXTURES/midjcc_bad" \
        | awk '$4=="FUNC" && $8=="midjcc_bad_target" {print $2; exit}')
    midjcc_bad_hex=$(printf '0x%016x' "$((16#$midjcc_bad_sym + 2))")
    if grep -q "$midjcc_bad_hex is inside midjcc_bad_target (+0x2) but is not an \
instruction boundary" "$BUILD/midjcc_bad.err" \
            && grep -q '\[33 22 11' "$BUILD/midjcc_bad.err"; then
        ok "refused with the exact address and bytes: $(cat "$BUILD/midjcc_bad.err")"
    else
        bad "the refusal does not name the address and bytes: \
$(head -1 "$BUILD/midjcc_bad.err")"
    fi
fi
if [ -f "$BUILD/midjcc_bad.ll" ]; then
    bad "a failed mid-instruction lift left $BUILD/midjcc_bad.ll behind"
else
    ok "a failed mid-instruction conditional lift wrote no .ll"
fi

# --- 8j. lockskip: a jcc that lands just past a LOCK prefix ----------------
# uya-agent's reachable path hits `74 01` (je +1) at 0x8b6602 inside _dl_mcount:
# the taken edge enters the byte after the 0xf0 of
# `lock incl 0x40b9f5(%rip)`. That address is not an instruction boundary of
# the symbol's linear decode, but it is the first byte after a run of legacy
# prefixes, so it IS a real instruction start. It must become its own entry
# bounded by st_value + st_size while both successors survive: the fall-through
# keeps the locked RMW, the taken edge enters the unlocked suffix, and the
# branch is never rewritten. The counter makes both edges observable, so the
# native and lifted runs must both exit 42, and the module may contain exactly
# one atomic RMW -- the one on the fall-through.
say "lockskip: a jcc over a LOCK prefix seeds the prefix-skipped entry"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/lockskip" -o "$BUILD/lockskip.ll" \
        --stats >"$BUILD/lockskip.out" 2>"$BUILD/lockskip.err"; then
    ok "lifted the prefix-skipped target: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/lockskip.err" | head -1)"
else
    bad "x64lang refused a valid prefix-skipped target: \
$(head -1 "$BUILD/lockskip.err")"
fi
lockskip_sym=$(readelf -sW "$FIXTURES/lockskip" \
    | awk '$4=="FUNC" && $8=="lockskip_entry" {print $2; exit}')
lockskip_mid=""
lockskip_je=""
[ -n "$lockskip_sym" ] && lockskip_mid=$(printf '%016x' "$((16#$lockskip_sym + 5))")
[ -n "$lockskip_sym" ] && lockskip_je=$(printf '%016x' "$((16#$lockskip_sym + 2))")
if [ -n "$lockskip_mid" ] \
        && grep -q "define internal void @x64_${lockskip_mid}_lockskip_entry(ptr %st)" \
                "$BUILD/lockskip.ll"; then
    ok "the byte after the LOCK prefix is lifted as its own entry 0x$lockskip_mid"
else
    bad "the prefix-skipped entry was not seeded from 0x${lockskip_mid:-?}"
fi
if [ -n "$lockskip_mid" ] \
        && dispatch_has "$BUILD/lockskip.ll" "$((16#$lockskip_mid))"; then
    ok "the dispatcher includes the prefix-skipped entry 0x$lockskip_mid"
else
    bad "the dispatcher does not include the prefix-skipped entry 0x$lockskip_mid"
fi
if [ -n "$lockskip_je" ] \
        && grep -qE "^  br i1 %t[0-9]+, label %x64x${lockskip_je}, label %L[0-9]+$" \
                "$BUILD/lockskip.ll"; then
    ok "the jcc is still a two-target br i1, never rewritten"
else
    bad "the jcc over the LOCK prefix lost a successor or was rewritten"
fi
lockskip_atomic=0
[ -f "$BUILD/lockskip.ll" ] \
    && lockskip_atomic=$(grep -c 'atomicrmw' "$BUILD/lockskip.ll")
if [ "$lockskip_atomic" -eq 1 ]; then
    ok "only the fall-through keeps the locked RMW (1 atomicrmw in the module)"
else
    bad "the LOCK prefix must stay on the fall-through only: \
$lockskip_atomic atomicrmw line(s)"
fi
if [ -f "$BUILD/lockskip.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/lockskip.ll" \
            2>"$BUILD/lockskip.verify"; then
        ok "LLVM verifier accepts lockskip.ll"
    else
        cat "$BUILD/lockskip.verify"
        bad "lockskip.ll does not verify"
    fi
fi
lockskip_native_rc=0
"$FIXTURES/lockskip" || lockskip_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/lockskip.ll" \
        "$BUILD/lockskip.native" >"$BUILD/lockskip-link.log" 2>&1; then
    lockskip_lifted_rc=0
    lock "$BUILD/lockskip.native" || lockskip_lifted_rc=$?
    if [ "$lockskip_native_rc" -eq "$lockskip_lifted_rc" ] \
            && [ "$lockskip_lifted_rc" -eq 42 ]; then
        ok "lockskip took and skipped both branches: native and lifted both exit 42"
    else
        bad "lockskip exit codes differ or are wrong: \
native=$lockskip_native_rc lifted=$lockskip_lifted_rc"
    fi
else
    cat "$BUILD/lockskip-link.log"
    bad "build-wasm.sh --native failed on lockskip"
fi

# --- 8k. lockskip_bad: a target inside the LOCK instruction's disp32 -------
# The same `je`, but it lands on the first byte of the displacement of
# `lock incl 0(%rip)`. The skipped bytes are the LOCK, its opcode and its
# ModRM -- not a run of legacy prefixes -- so the target is not an instruction
# start. The prefix-skipped rule must reject it with the exact address and
# bytes, must leave no .ll behind, and must never seed a function from the
# middle of the displacement.
say "lockskip_bad: a jcc into a LOCK instruction's displacement must be refused"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/lockskip_bad" -o "$BUILD/lockskip_bad.ll" \
        2>"$BUILD/lockskip_bad.err"; then
    bad "x64lang accepted a target inside a LOCK instruction's displacement"
else
    lockskip_bad_sym=$(readelf -sW "$FIXTURES/lockskip_bad" \
        | awk '$4=="FUNC" && $8=="lockskip_bad_entry" {print $2; exit}')
    lockskip_bad_hex=$(printf '0x%016x' "$((16#$lockskip_bad_sym + 7))")
    if grep -q "$lockskip_bad_hex is inside lockskip_bad_entry (+0x7) but is not an \
instruction boundary" "$BUILD/lockskip_bad.err" \
            && grep -q '\[00 00 00 00 b8 01' "$BUILD/lockskip_bad.err"; then
        ok "refused with the exact address and bytes: \
$(cat "$BUILD/lockskip_bad.err")"
    else
        bad "the refusal does not name the address and bytes: \
$(head -1 "$BUILD/lockskip_bad.err")"
    fi
fi
if [ -f "$BUILD/lockskip_bad.ll" ]; then
    bad "a failed lock-displacement lift left $BUILD/lockskip_bad.ll behind"
else
    ok "a failed lock-displacement lift wrote no .ll"
fi

# --- 8k1. midind: an indirect jump/call to a mid-function block leader -----
# uya-agent's __libc_start_main dispatches a compiler switch through a table of
# local labels (jmp *%rdx at 0x85b54f; the default block is another local label
# 0xffa bytes in). Those targets are basic-block leaders, not symbol entries, so
# the dispatcher must know every leader: it stores the target in %st.rip, calls
# the containing function, and that function's synthetic entry switches on
# %st.rip. The two targets here are leaders only because the indirect branch
# (and the ud2 in front of the call target) ends a block -- no direct branch
# names them and no separate function may be created from their address. The
# mid block and the code after the indirect call both have to run, so native and
# lifted exit 42 only when the resume worked. midind_bad jumps two bytes into a
# mov immediate: that address is not a leader, so it gets no case and the lifted
# run stops at the exact reason-4 trap while the native binary really executes
# the middle of the instruction.
say "midind: an indirect jump/call to a mid-function local label"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midind" -o "$BUILD/midind.ll" \
        --stats >"$BUILD/midind.out" 2>"$BUILD/midind.err"; then
    ok "lifted the indirect mid-function targets: \
$(grep -o 'functions=[0-9]* instructions=[0-9]* dispatcher=[0-9]*' \
    "$BUILD/midind.err" | head -1)"
else
    bad "x64lang refused a valid indirect mid-function target: \
$(head -1 "$BUILD/midind.err")"
fi
midind_jump_entry=$(readelf -sW "$FIXTURES/midind" \
    | awk '$4=="FUNC" && $8=="midind_jump" {print $2; exit}')
midind_jump_mid=$(readelf -sW "$FIXTURES/midind" \
    | awk '$4=="NOTYPE" && $8=="midind_jump_target" {print $2; exit}')
midind_call_entry=$(readelf -sW "$FIXTURES/midind" \
    | awk '$4=="FUNC" && $8=="midind_call" {print $2; exit}')
midind_call_mid=$(readelf -sW "$FIXTURES/midind" \
    | awk '$4=="NOTYPE" && $8=="midind_call_target" {print $2; exit}')
if [ -n "$midind_jump_mid" ] && [ -n "$midind_call_mid" ] \
        && dispatch_has "$BUILD/midind.ll" "$((16#$midind_jump_mid))" \
        && dispatch_has "$BUILD/midind.ll" "$((16#$midind_call_mid))"; then
    ok "the dispatcher includes the block leaders \
0x$midind_jump_mid and 0x$midind_call_mid"
else
    bad "the dispatcher is missing a mid-function block leader"
fi
if [ -n "$midind_jump_mid" ] \
        && ! grep -q "define internal void @x64_${midind_jump_mid}_midind_jump(ptr %st)" \
                "$BUILD/midind.ll" \
        && ! grep -q "define internal void @x64_${midind_call_mid}_midind_call(ptr %st)" \
                "$BUILD/midind.ll"; then
    ok "an intra-function leader did not become a separate lifted function"
else
    bad "a mid-function leader was seeded as a function entry"
fi
if [ -n "$midind_jump_entry" ] && [ -n "$midind_jump_mid" ] \
        && awk -v f="define internal void @x64_${midind_jump_entry}_midind_jump(ptr %st) {" \
               -v c="i64 $((16#$midind_jump_mid)), label %L$((16#$midind_jump_mid))" \
            'index($0,f)==1 {inf=1} inf&&index($0,c) {found=1} inf&&/^}/ {exit}
             END{exit found?0:1}' "$BUILD/midind.ll" \
        && awk -v f="define internal void @x64_${midind_call_entry}_midind_call(ptr %st) {" \
               -v c="i64 $((16#$midind_call_mid)), label %L$((16#$midind_call_mid))" \
            'index($0,f)==1 {inf=1} inf&&index($0,c) {found=1} inf&&/^}/ {exit}
             END{exit found?0:1}' "$BUILD/midind.ll"; then
    ok "each containing function switches on %st.rip to its own mid-label"
else
    bad "a containing function has no resume case for its mid-label"
fi
if [ -n "$midind_jump_mid" ] \
        && [ "$(grep -cE '^  store i64 %target, ptr %t[0-9]+$' "$BUILD/midind.ll")" -eq 1 ]; then
    ok "the dispatcher writes the matched target into %st.rip before the call"
else
    bad "a dispatcher case does not resume at the block leader"
fi
if [ -f "$BUILD/midind.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/midind.ll" \
            2>"$BUILD/midind.verify"; then
        ok "LLVM verifier accepts midind.ll"
    else
        cat "$BUILD/midind.verify"
        bad "midind.ll does not verify"
    fi
fi
midind_native_rc=0
"$FIXTURES/midind" || midind_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/midind.ll" \
        "$BUILD/midind.native" >"$BUILD/midind-link.log" 2>&1; then
    midind_lifted_rc=0
    lock "$BUILD/midind.native" || midind_lifted_rc=$?
    if [ "$midind_native_rc" -eq "$midind_lifted_rc" ] \
            && [ "$midind_lifted_rc" -eq 42 ]; then
        ok "indirect jump and call resumed mid-function: native and lifted exit 42"
    else
        bad "midind exit codes differ or are wrong: \
native=$midind_native_rc lifted=$midind_lifted_rc"
    fi
else
    cat "$BUILD/midind-link.log"
    bad "build-wasm.sh --native failed on midind"
fi

say "midind_bad: a mid-instruction indirect target is still a reason-4 trap"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/midind_bad" -o "$BUILD/midind_bad.ll" \
        --stats >"$BUILD/midind_bad.out" 2>"$BUILD/midind_bad.err"; then
    ok "lifted the indirect shape without guessing the run-time target"
else
    bad "x64lang refused a valid indirect shape: $(head -1 "$BUILD/midind_bad.err")"
fi
midind_bad_sym=$(readelf -sW "$FIXTURES/midind_bad" \
    | awk '$4=="NOTYPE" && $8=="midind_bad_label" {print $2; exit}')
midind_bad_hex=""
[ -n "$midind_bad_sym" ] && midind_bad_hex=$(printf '%016x' "$((16#$midind_bad_sym + 2))")
if [ -n "$midind_bad_hex" ] \
        && ! grep -q "i64 $((16#$midind_bad_hex)), label %" "$BUILD/midind_bad.ll" \
        && ! grep -q "L$((16#$midind_bad_hex))" "$BUILD/midind_bad.ll"; then
    ok "no block case or label was invented for mid-instruction 0x$midind_bad_hex"
else
    bad "a mid-instruction target 0x${midind_bad_hex:-?} became a block leader"
fi
if [ -f "$BUILD/midind_bad.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/midind_bad.ll" \
            2>"$BUILD/midind_bad.verify"; then
        ok "LLVM verifier accepts midind_bad.ll"
    else
        cat "$BUILD/midind_bad.verify"
        bad "midind_bad.ll does not verify"
    fi
fi
midind_bad_native_rc=0
"$FIXTURES/midind_bad" || midind_bad_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/midind_bad.ll" \
        "$BUILD/midind_bad.native" >"$BUILD/midind_bad-link.log" 2>&1; then
    midind_bad_lifted_rc=0
    lock "$BUILD/midind_bad.native" 2>"$BUILD/midind_bad.run.err" \
        || midind_bad_lifted_rc=$?
    if [ "$midind_bad_native_rc" -ne 42 ] && [ "$midind_bad_lifted_rc" -eq 132 ] \
            && [ -n "$midind_bad_hex" ] \
            && grep -q "guest trap at 0x$midind_bad_hex reason 4" \
                    "$BUILD/midind_bad.run.err"; then
        ok "the lifted run reported the exact unknown target 0x$midind_bad_hex \
(reason 4) instead of executing from a guessed offset"
    else
        bad "midind_bad did not report reason 4 at 0x${midind_bad_hex:-?}: \
native=$midind_bad_native_rc lifted=$midind_bad_lifted_rc \
$(head -1 "$BUILD/midind_bad.run.err")"
    fi
else
    cat "$BUILD/midind_bad-link.log"
    bad "build-wasm.sh --native failed on midind_bad"
fi

# --- 8k2. backedge: a first instruction that is a branch target ----------
# LLVM requires the first block of a function -- the entry block -- to have no
# predecessors, but a lifted function's first instruction is a branch target
# whenever the symbol is a loop and, in the mid-function case, whenever the
# fragment's first byte is a loop latch. glibc's _dl_mcount is lifted as five
# such fragments, so the emitter must give every function a synthetic `entry`
# block that branches to the guest head: the guest labels and branch targets
# stay untouched, and `entry` is not a guest address so no guest edge can point
# at it. This fixture makes the shape visible three ways: the whole-function
# loop `backedge_entry`, and two fragments of one containing symbol
# (`backedge_container+6` and the byte after fragment A's ret, both with a back
# edge to their own first instruction). The old emitter wrote the guest label
# as the entry block and `opt -passes=verify` rejected all three. The exit
# status is the behavioral oracle: 15 + 10 + 12 only when every loop ran and
# no cold prologue ran.
say "backedge: a first instruction that is a branch target still lifts and verifies"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/backedge" -o "$BUILD/backedge.ll" \
        --stats >"$BUILD/backedge.out" 2>"$BUILD/backedge.err"; then
    ok "lifted the back-edge entries: \
$(grep -o 'functions=[0-9]* instructions=[0-9]*' "$BUILD/backedge.err" | head -1)"
else
    bad "x64lang refused a valid back-edge entry: $(head -1 "$BUILD/backedge.err")"
fi
backedge_entry_sym=$(readelf -sW "$FIXTURES/backedge" \
    | awk '$4=="FUNC" && $8=="backedge_entry" {print $2; exit}')
backedge_frag_a=$(readelf -sW "$FIXTURES/backedge" \
    | awk '$4=="NOTYPE" && $8=="backedge_fragA" {print $2; exit}')
backedge_frag_b=$(readelf -sW "$FIXTURES/backedge" \
    | awk '$4=="NOTYPE" && $8=="backedge_fragB" {print $2; exit}')
backedge_entry_hex=""
backedge_a_hex=""
backedge_b_hex=""
[ -n "$backedge_entry_sym" ] \
    && backedge_entry_hex=$(printf '%016x' "$((16#$backedge_entry_sym))")
[ -n "$backedge_frag_a" ] \
    && backedge_a_hex=$(printf '%016x' "$((16#$backedge_frag_a))")
[ -n "$backedge_frag_b" ] \
    && backedge_b_hex=$(printf '%016x' "$((16#$backedge_frag_b))")
# A lifted name carries the 16-digit guest address; a mid-function fragment
# keeps the name of the symbol that contains it. The entry block is the first
# block after the define, it branches to the guest head, and the guest head is
# still named by a real (guest) branch edge.
backedge_has_entry_block() {   # <16-hex address> <symbol>
    local body
    body=$(sed -n "/define internal void @x64_${1}_${2}(ptr %st) {/,/^}/p" \
        "$BUILD/backedge.ll" 2>/dev/null)
    [ -n "$body" ] \
        && [ "$(printf '%s\n' "$body" | sed -n '2p')" = "entry:" ] \
        && printf '%s\n' "$body" \
            | grep -q "^  switch i64 %t[0-9]*, label %L$((16#$1)) \[$"
}
if [ -n "$backedge_entry_hex" ] && [ -n "$backedge_a_hex" ] \
        && [ -n "$backedge_b_hex" ] \
        && backedge_has_entry_block "$backedge_entry_hex" backedge_entry \
        && backedge_has_entry_block "$backedge_a_hex" backedge_container \
        && backedge_has_entry_block "$backedge_b_hex" backedge_container; then
    ok "every back-edge head sits behind a predecessor-free entry block"
else
    bad "a back-edge head was emitted as the LLVM entry block; it would have \
predecessors"
fi
if [ -f "$BUILD/backedge.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/backedge.ll" \
            2>"$BUILD/backedge.verify"; then
        ok "LLVM verifier accepts backedge.ll"
    else
        cat "$BUILD/backedge.verify"
        bad "backedge.ll does not verify"
    fi
fi
backedge_native_rc=0
"$FIXTURES/backedge" || backedge_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/backedge.ll" \
        "$BUILD/backedge.native" >"$BUILD/backedge-link.log" 2>&1; then
    backedge_lifted_rc=0
    lock "$BUILD/backedge.native" || backedge_lifted_rc=$?
    if [ "$backedge_native_rc" -eq "$backedge_lifted_rc" ] \
            && [ "$backedge_lifted_rc" -eq 42 ]; then
        ok "backedge ran every loop: native and lifted both exit 42"
    else
        bad "backedge exit codes differ or are wrong: \
native=$backedge_native_rc lifted=$backedge_lifted_rc"
    fi
else
    cat "$BUILD/backedge-link.log"
    bad "build-wasm.sh --native failed on backedge"
fi

# --- 8l. cpuid: the fixed guest model, not the host's leaves ---------------
# The lifter is the virtual CPU: docs/semantics.md 2.10 fixes an SSE2-only
# baseline, so the lifted run must print the model on any host. The native run
# prints the host's leaves and is deliberately NOT the reference here; the
# reference is tests/expected/cpuid.out.
say "cpuid: the lifted run answers the documented model, not the host CPU"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/cpuid" -o "$BUILD/cpuid.ll" \
        --stats >"$BUILD/cpuid.out" 2>"$BUILD/cpuid.err"; then
    ok "lifted the cpuid fixture: \
$(grep -o 'instructions=[0-9]*' "$BUILD/cpuid.err" | head -1)"
else
    bad "x64lang refused cpuid: $(head -1 "$BUILD/cpuid.err")"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/cpuid.ll" "$BUILD/cpuid.native" \
        >"$BUILD/cpuid-link.log" 2>&1; then
    cpuid_rc=0
    lock "$BUILD/cpuid.native" >"$BUILD/cpuid.model.out" 2>"$BUILD/cpuid-run.err" \
        || cpuid_rc=$?
    if [ "$cpuid_rc" -eq 0 ] && cmp -s "$EXPECTED/cpuid.out" "$BUILD/cpuid.model.out"; then
        ok "the lifted leaves match docs/semantics.md 2.10 byte for byte"
    else
        diff -u "$EXPECTED/cpuid.out" "$BUILD/cpuid.model.out" | head -20
        bad "the lifted leaves do not match the documented model (rc=$cpuid_rc)"
    fi
else
    cat "$BUILD/cpuid-link.log"
    bad "build-wasm.sh --native failed on cpuid"
fi

# --- 8m. i128: the 64x64->128 product and the __multi3 libcall -------------
# The guest `mulq` becomes LLVM i128 multiplication in the lifted IR, and
# wasm32 has no 128-bit multiply: at -O0 clang asks for the compiler-rt helper
# __multi3. This link is -nostdlib and the host clang ships no wasm32
# compiler-rt archive, so without the runtime's own implementation
# (wasm/x64_runtime.c) the helper stays an "env" import and instantiation
# fails before the guest runs. This leg links at -O0 on purpose (at -O2 LLVM
# folds the sext/mul/trunc shape back into an i64 multiply), compares stdout
# and exit status with the gcc reference byte for byte, and requires every
# remaining import to be one of the ten host services.
say "i128: 64x64->128 multiply resolved by __multi3 on wasm32 (-O0)"
i128_ref_rc=0
lock "$FIXTURES/i128" >"$BUILD/i128.gcc.out" 2>"$BUILD/i128.gcc.err" \
    || i128_ref_rc=$?
if [ "$i128_ref_rc" -eq 0 ] && [ -s "$BUILD/i128.gcc.out" ] \
        && ! grep -q 'FAIL' "$BUILD/i128.gcc.out"; then
    ok "gcc reference: exit 0 and $(wc -l <"$BUILD/i128.gcc.out") full products, no FAIL"
else
    bad "gcc reference for i128: exit $i128_ref_rc or a FAIL line"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/i128" -o "$BUILD/i128.ll"; then
    ok "lifted i128"
else
    bad "x64lang failed on i128"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/i128.ll" "$BUILD/i128.native" \
        >"$BUILD/i128-link.log" 2>&1; then
    ok "build-wasm.sh --native linked build/i128.native"
else
    cat "$BUILD/i128-link.log"
    bad "build-wasm.sh --native failed on the lifted i128 IR"
fi
if [ -x "$BUILD/i128.native" ]; then
    i128_lifted_rc=0
    lock "$BUILD/i128.native" >"$BUILD/i128.native.out" \
        2>"$BUILD/i128.native.err" || i128_lifted_rc=$?
    if [ "$i128_lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/i128.native.out" "$BUILD/i128.gcc.out"; then
        ok "lifted native i128: exit 0 and the gcc stdout"
    else
        bad "lifted native i128: exit $i128_lifted_rc, want 0, or stdout differs"
    fi
fi
if lock ./scripts/build-wasm.sh "$BUILD/i128.ll" "$BUILD/i128.wasm" -O0 \
        >"$BUILD/i128-wasm.log" 2>&1; then
    ok "build-wasm.sh produced build/i128.wasm at -O0"
else
    cat "$BUILD/i128-wasm.log"
    bad "build-wasm.sh could not build i128.wasm"
fi
if [ -f "$BUILD/i128.wasm" ]; then
    i128_imports=$("$NODE" -e '
const fs = require("node:fs");
const module = new WebAssembly.Module(fs.readFileSync(process.argv[1]));
const all = WebAssembly.Module.imports(module);
const env = all.filter((item) => item.module === "env");
const onlyHostFns = all.every((item) =>
    item.module === "env" && item.kind === "function");
console.log(env.map((item) => item.name).sort().join(",") + " " + onlyHostFns);
' "$BUILD/i128.wasm" 2>"$BUILD/i128-imports.log")
    want_i128_imports="__x64_host_arg,__x64_host_argc,__x64_host_clock_gettime"
    want_i128_imports="$want_i128_imports,__x64_host_env,__x64_host_envc,__x64_host_exit"
    want_i128_imports="$want_i128_imports,__x64_host_fd_close,__x64_host_fd_read"
    want_i128_imports="$want_i128_imports,__x64_host_fd_write,__x64_host_getpid true"
    if [ "$i128_imports" = "$want_i128_imports" ]; then
        ok "wasm -O0 imports only the ten host services: no unresolved compiler-rt helper"
    else
        cat "$BUILD/i128-imports.log"
        bad "i128.wasm left a non-host import: $i128_imports"
    fi
    if lock "$NODE" tests/run_host.mjs "$BUILD/i128.wasm" --expect-exit 0 \
            --expect-out "$BUILD/i128.gcc.out" --save-out "$BUILD/i128.wasm.out" \
            --save-err "$BUILD/i128.wasm.err"; then
        ok "wasm -O0 i128: exit 0 and the gcc stdout (__multi3 supplies the high word)"
    else
        bad "the wasm32 i128 leg failed"
    fi
fi

# --- 8m. the 0f ae fences on all three backends ---------------------------
# lfence/mfence/sfence are `0f ae /5,/6,/7` with ModRM.mod = 3. The fixture
# executes the canonical bytes plus the r/m=1 and REX.B forms hardware also
# accepts, with known registers and flags, a store before each fence and a
# reload after it. The lift used to skip any function whose first
# undecodable instruction was in the 0f ae group, so this is the encoding that
# kept __memmove_sse2_unaligned_erms out of uya-agent's dispatcher.
say "fences: lfence/mfence/sfence agree on native, lifted native and wasm32"
fences_ref_rc=0
lock "$FIXTURES/fences" >"$BUILD/fences.gcc.out" 2>"$BUILD/fences.gcc.err" \
    || fences_ref_rc=$?
fences_records=$(grep -c '^[a-z].*:0000' "$BUILD/fences.gcc.out" 2>/dev/null)
if [ "$fences_ref_rc" -eq 42 ] && [ "${fences_records:-0}" -eq 9 ]; then
    ok "gcc reference: ${fences_records} fence records and exit 42"
else
    bad "gcc reference for fences: exit $fences_ref_rc, \
${fences_records:-0} record(s), want 9 and exit 42"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/fences" -o "$BUILD/fences.ll" --stats \
        2>"$BUILD/fences.stats.log"; then
    fences_ir=$(grep -c '^  fence seq_cst$' "$BUILD/fences.ll")
    if [ "${fences_ir:-0}" -eq 9 ]; then
        ok "the lifted IR has one fence seq_cst line per fence (9)"
    else
        bad "the lifted IR has ${fences_ir:-0} fence seq_cst line(s), want 9"
    fi
else
    bad "x64lang failed on fences: $(tail -1 "$BUILD/fences.stats.log")"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/fences.ll" "$BUILD/fences.native" \
        >"$BUILD/fences-link.log" 2>&1; then
    fences_lifted_rc=0
    lock "$BUILD/fences.native" >"$BUILD/fences.native.out" \
        2>"$BUILD/fences.native.err" || fences_lifted_rc=$?
    if [ "$fences_lifted_rc" -eq 42 ] \
            && cmp -s "$BUILD/fences.native.out" "$BUILD/fences.gcc.out"; then
        ok "lifted native fences: exit 42 and the gcc stdout"
    else
        bad "lifted native fences: exit $fences_lifted_rc, want 42, or stdout differs"
    fi
else
    cat "$BUILD/fences-link.log"
    bad "build-wasm.sh --native failed on the lifted fences IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/fences" "$BUILD/fences.wasm" \
        >"$BUILD/fences-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/fences.wasm" --expect-exit 42 \
            --expect-out "$BUILD/fences.gcc.out" \
            --save-out "$BUILD/fences.wasm.out"; then
        ok "wasm32 fences: exit 42 and the native bytes"
    else
        bad "the wasm32 fences leg failed"
    fi
    if [ -f "$BUILD/fences.native.out" ] \
            && cmp -s "$BUILD/fences.native.out" "$BUILD/fences.wasm.out"; then
        ok "wasm32 stdout is byte-for-byte the lifted native stdout"
    else
        bad "wasm32 and lifted native fences stdout differ"
    fi
else
    cat "$BUILD/fences-wasm.log"
    bad "build-wasm.sh could not build fences.wasm"
fi

# --- 8m2. movnti (0f c3): a non-temporal store is an ordinary store ---------
# The decoder used to refuse 0f c3 outright, so a real stripped static busybox
# could not be lifted: musl's memset streams its large-size path through movnti
# and every function that calls memset carries it. architecturally the "nt" is a
# cache hint only -- the instruction is a plain store at the encoded width (4, or
# 8 with REX.W), it writes no flag, it has no alignment requirement, and there
# is no register destination (ModRM.mod = 3 is #UD, pinned by the decoder unit
# tests along with the #UD 0x66 and LOCK spellings, which a fixture cannot
# execute). The fixture's six records cover exactly those properties.
say "movnti: a non-temporal store agrees on native, lifted native and wasm32"
# First prove the fixture really contains the instruction six times: without
# this, a lift that silently ignored the opcode would still look green.
if [ "$(objdump -d "$FIXTURES/movnti" 2>/dev/null | grep -cE '^ +[0-9a-f]+:.*\bmovnti\b')" -eq 6 ]; then
    ok "the movnti fixture carries 6 movnti instructions (32/64-bit, disp8, REX)"
else
    bad "the movnti fixture does not carry the 6 expected movnti encodings"
fi
movnti_ref_rc=0
lock "$FIXTURES/movnti" >"$BUILD/movnti.gcc.out" 2>"$BUILD/movnti.gcc.err" \
    || movnti_ref_rc=$?
movnti_records=$(grep -c '^store' "$BUILD/movnti.gcc.out" 2>/dev/null)
if [ "$movnti_ref_rc" -eq 42 ] && [ "${movnti_records:-0}" -eq 6 ] \
        && grep -qx 'store32:0000000000000010 a5a5a5a511223344 a5a5a5a5a5a5a5a5' \
            "$BUILD/movnti.gcc.out" \
        && grep -qx 'store64:0000000000000010 1122334455667788 a5a5a5a5a5a5a5a5' \
            "$BUILD/movnti.gcc.out" \
        && grep -qx 'store32_unaligned:0000000000000010 a5a5a511223344a5 a5a5a5a5a5a5a5a5' \
            "$BUILD/movnti.gcc.out"; then
    ok "gcc reference: 6 movnti records, exact 4/8-byte widths and untouched flags"
else
    bad "gcc reference for movnti: exit $movnti_ref_rc, ${movnti_records:-0} record(s), \
or a store landed at the wrong width, address or flag state"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/movnti" -o "$BUILD/movnti.ll" --stats \
        2>"$BUILD/movnti.stats.log"; then
    if grep -q 'traps=0' "$BUILD/movnti.stats.log"; then
        ok "the six movnti stores lift with no trap and no dropped instruction"
    else
        bad "the lifted movnti IR reports a trap: $(tail -1 "$BUILD/movnti.stats.log")"
    fi
else
    bad "x64lang failed on movnti: $(tail -1 "$BUILD/movnti.stats.log")"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/movnti.ll" \
            2>"$BUILD/movnti.verify"; then
        ok "opt -passes=verify accepts the lifted movnti IR"
    else
        cat "$BUILD/movnti.verify"
        bad "the movnti .ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/movnti.ll" "$BUILD/movnti.native" \
        >"$BUILD/movnti-link.log" 2>&1; then
    movnti_lifted_rc=0
    lock "$BUILD/movnti.native" >"$BUILD/movnti.native.out" \
        2>"$BUILD/movnti.native.err" || movnti_lifted_rc=$?
    if [ "$movnti_lifted_rc" -eq 42 ] \
            && cmp -s "$BUILD/movnti.native.out" "$BUILD/movnti.gcc.out"; then
        ok "lifted native movnti: exit 42 and the gcc stdout"
    else
        bad "lifted native movnti: exit $movnti_lifted_rc, want 42, or stdout differs"
    fi
else
    cat "$BUILD/movnti-link.log"
    bad "build-wasm.sh --native failed on the lifted movnti IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/movnti" "$BUILD/movnti.wasm" \
        >"$BUILD/movnti-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/movnti.wasm" --expect-exit 42 \
            --expect-out "$BUILD/movnti.gcc.out" \
            --save-out "$BUILD/movnti.wasm.out"; then
        ok "wasm32 movnti: exit 42 and the native bytes"
    else
        bad "the wasm32 movnti leg failed"
    fi
    if [ -f "$BUILD/movnti.native.out" ] \
            && cmp -s "$BUILD/movnti.native.out" "$BUILD/movnti.wasm.out"; then
        ok "wasm32 stdout is byte-for-byte the lifted native stdout"
    else
        bad "wasm32 and lifted native movnti stdout differ"
    fi
else
    cat "$BUILD/movnti-wasm.log"
    bad "build-wasm.sh could not build movnti.wasm"
fi

# --- 8m3. the encodings the model refuses are skipped by name --------------
# Two classes are classified for a whole-image survey: the x87 forms the FPU
# model refuses by name (the 287 control forms fneni/fndisi/fsetpm, the BCD and
# m16int groups), and the VEX/EVEX prefix families this front end does not
# model. Both refusals are exact, so --lift-all records each function
# skipped with its address and bytes, leaves it out of the lifted module, and a
# call into it is the dispatcher's reason-4 trap. The flip side is pinned too:
# the entry function is never skipped, so the same bytes in _start stay a hard
# error. Every non-x87 or non-classified decode error keeps its hard meaning --
# the badop legs above and below pin that, and the classifier only runs after a
# decode failure.
say "x87gap: refused x87 and SSE-FP bodies are skipped by name, not fatal to the image"
x87gap_addr=$(nm "$FIXTURES/x87gap" | awk '$3=="gap_unmodelled"{print $1}')
x87gap_hex=$(printf '%016x' "$((16#${x87gap_addr:-0}))")
# Every skip row must point at the refusing opcode, not at the function start:
# both fixtures open with instructions that decode, so a row naming the function
# address would mean the classifier guessed instead of decoding.
x87gap_op=$(objdump -d "$FIXTURES/x87gap" 2>/dev/null | awk '
    /^[0-9a-f]+ <.*>:$/ { infn = ($0 ~ /<gap_unmodelled>:/); next }
    infn && /fneni/ { print $1; exit }' | tr -d ':')
x87gap_op_hex=$(printf '%016x' "$((16#${x87gap_op:-0}))")
x87gap_fp=$(nm "$FIXTURES/x87gap" | awk '$3=="gap_fpmin"{print $1}')
x87gap_fp_hex=$(printf '%016x' "$((16#${x87gap_fp:-0}))")
x87gap_fp_op=$(objdump -d "$FIXTURES/x87gap" 2>/dev/null | awk '
    /^[0-9a-f]+ <.*>:$/ { infn = ($0 ~ /<gap_fpmin>:/); next }
    infn && /vpermilps/ { print $1; exit }' | tr -d ':')
# A VEX refusal is recorded at the 0xc4 byte, which is the instruction start:
# the classifier names the first opcode byte, not the map byte after a prefix.
x87gap_fp_op_hex=$(printf '%016x' "$(( 16#${x87gap_fp_op:-0} ))")
if [ -n "${x87gap_addr:-}" ] && [ -n "${x87gap_op:-}" ] \
        && [ -n "${x87gap_fp:-}" ] && [ -n "${x87gap_fp_op:-}" ]; then
    ok "x87gap names gap_unmodelled at 0x$x87gap_hex (fneni at 0x$x87gap_op_hex) and gap_fpmin at 0x$x87gap_fp_hex (the VEX3 c4 at 0x$x87gap_fp_op_hex)"
else
    bad "cannot read gap_unmodelled/gap_fpmin and their refusing opcodes from x87gap"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/x87gap" --lift-all -o "$BUILD/x87gap.ll" \
        --stats >"$BUILD/x87gap.lift.out" 2>"$BUILD/x87gap.lift.err"; then
    ok "lifted x87gap with --lift-all: \
$(grep -o 'skipped=[0-9]*' "$BUILD/x87gap.lift.err" | head -1)"
else
    bad "x64lang refused x87gap under --lift-all: $(head -1 "$BUILD/x87gap.lift.err")"
fi
if grep -q 'skipped=2' "$BUILD/x87gap.lift.err" \
        && [ "$(grep -c '^x64lang: skipped ' "$BUILD/x87gap.lift.err")" -eq 2 ] \
        && grep -qE "^x64lang: skipped gap_unmodelled at 0x$x87gap_hex .*x87 FP \(unmodelled\) at 0x$x87gap_op_hex \[db e0" \
                "$BUILD/x87gap.lift.err" \
        && grep -qE "^x64lang: skipped gap_fpmin at 0x$x87gap_fp_hex .*VEX vpermilps .*at 0x$x87gap_fp_op_hex \[c4 e3 79 04" \
                "$BUILD/x87gap.lift.err"; then
    ok "both classes are reported at the refusing opcode: \
$(grep '^x64lang: skipped ' "$BUILD/x87gap.lift.err" | tail -1)"
else
    bad "the skip report does not name both classes at their opcodes: \
$(head -3 "$BUILD/x87gap.lift.err")"
fi
if [ "$(grep -c '^; skipped ' "$BUILD/x87gap.ll")" -eq 2 ] \
        && grep -q 'x87 FP (unmodelled)' "$BUILD/x87gap.ll" \
        && grep -q 'VEX vpermilps' "$BUILD/x87gap.ll"; then
    ok "the lifted module records both skipped functions in its header"
else
    bad "the lifted module does not carry the two skipped rows"
fi
x87gap_ref_rc=0
lock "$FIXTURES/x87gap" >"$BUILD/x87gap.gcc.out" 2>"$BUILD/x87gap.gcc.err" \
    || x87gap_ref_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/x87gap.ll" "$BUILD/x87gap.native" \
        >"$BUILD/x87gap-native.log" 2>&1; then
    ok "linked the lifted x87gap"
else
    cat "$BUILD/x87gap-native.log"
    bad "build-wasm.sh --native could not link x87gap.ll"
fi
if [ -x "$BUILD/x87gap.native" ]; then
    x87gap_lift_rc=0
    lock "$BUILD/x87gap.native" >"$BUILD/x87gap.native.out" \
        2>"$BUILD/x87gap.native.err" || x87gap_lift_rc=$?
    if [ "$x87gap_lift_rc" -eq "$x87gap_ref_rc" ] \
            && cmp -s "$BUILD/x87gap.gcc.out" "$BUILD/x87gap.native.out"; then
        ok "the lifted x87gap exits $x87gap_lift_rc with byte-for-byte the native stdout"
    else
        bad "the lifted x87gap differs: lifted rc=$x87gap_lift_rc native rc=$x87gap_ref_rc"
    fi
fi
# A call into either skipped body is the dispatcher's reason-4 trap at that
# address: no guessed body, no silent no-op. The native builds print their
# total (41 for the plain build, 7 and 4 for the two call builds).
for pair in x87gap_call:gap_unmodelled x87gap_call_fp:gap_fpmin; do
    one=${pair%%:*}
    one_sym=${pair##*:}
    one_addr=$(nm "$FIXTURES/$one" | awk -v s="$one_sym" '$3==s{print $1}')
    one_hex=$(printf '%016x' "$((16#${one_addr:-0}))")
    if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/$one" --lift-all \
            -o "$BUILD/$one.ll" 2>"$BUILD/$one.lift.err" \
            && lock ./scripts/build-wasm.sh --native "$BUILD/$one.ll" \
                    "$BUILD/$one.native" >"$BUILD/$one-native.log" 2>&1; then
        one_rc=0
        lock "$BUILD/$one.native" >/dev/null 2>"$BUILD/$one.err" || one_rc=$?
        if [ "$one_rc" -eq 132 ] \
                && grep -qE "guest trap at 0x0*${one_addr} reason 4" "$BUILD/$one.err"; then
            ok "a call to the skipped body of $one traps reason 4 at 0x$one_hex: \
$(head -1 "$BUILD/$one.err")"
        else
            bad "the skipped body of $one did not trap reason 4 at 0x$one_hex: \
rc=$one_rc $(head -1 "$BUILD/$one.err" 2>/dev/null)"
        fi
    else
        bad "x64lang or the link failed for $one: \
$(head -1 "$BUILD/$one.lift.err" 2>/dev/null)"
    fi
done
# The entry function is never skippable: the identical bytes in _start must be a
# hard error that carries the decoder's own diagnostic and no skip row.
# The classifier must not swallow a form that is #UD for a different reason: a
# LOCK in front of one of these opcodes keeps its hard error and produces no
# skip row.
x87lock_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/x87lock" --lift-all -o "$BUILD/x87lock.ll" \
    --stats >"$BUILD/x87lock.lift.out" 2>"$BUILD/x87lock.lift.err" || x87lock_rc=$?
if [ "$x87lock_rc" -ne 0 ] && grep -q '\[f0 0f 5d c1\]' "$BUILD/x87lock.lift.err" \
        && ! grep -q '^x64lang: skipped ' "$BUILD/x87lock.lift.err"; then
    ok "a LOCKed minps stays a hard error, not a skip: \
$(head -1 "$BUILD/x87lock.lift.err")"
else
    bad "a LOCKed minps was classified as a skip: rc=$x87lock_rc \
$(head -1 "$BUILD/x87lock.lift.err" 2>/dev/null)"
fi
x87gap_entry_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/x87gap_entry" --lift-all \
    -o "$BUILD/x87gap_entry.ll" --stats >"$BUILD/x87gap_entry.lift.out" \
    2>"$BUILD/x87gap_entry.lift.err" || x87gap_entry_rc=$?
if [ "$x87gap_entry_rc" -ne 0 ] \
        && grep -q 'fneni' "$BUILD/x87gap_entry.lift.err" \
        && ! grep -q '^x64lang: skipped ' "$BUILD/x87gap_entry.lift.err"; then
    ok "the entry function is never skipped: $(head -1 "$BUILD/x87gap_entry.lift.err")"
else
    bad "the x87 refusal in _start was not a hard error: rc=$x87gap_entry_rc \
$(head -1 "$BUILD/x87gap_entry.lift.err" 2>/dev/null)"
fi

# --- 8m4. x87 arithmetic: the modelled conversions, multiply and integer add
# §8m3 pins what the FPU model refuses; this pins what it now implements
# (src/x64/lower/x87arith.c6): flds/fstps m32fp, fldl/fstpl m64fp, fmuls/fmull
# (the d8 and dc memory groups, m32fp and m64fp), `fmul %st(i),%st` and
# `fmul %st,%st(i)` (d8/dc c8+i) and fiaddl. The native run is the real FPU, so
# it is the oracle: the lifted native run and the wasm32 run must reproduce it
# byte for byte. The ten records are also pinned as literals, so a model that
# agreed with itself but not with the hardware still fails: among them are
# 0.1*0.1 as 3f847ae147ae147c -- one ulp away from what a 53-bit-intermediate
# multiply gives -- and 0.1f widened to a double as exactly 3fb99999a0000000,
# which is only possible if the load widened into 80 bits.
say "x87arith: the modelled x87 conversions and arithmetic agree with the FPU"
x87arith_lift_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/x87arith" -o "$BUILD/x87arith.ll" --stats \
    >"$BUILD/x87arith.lift.out" 2>"$BUILD/x87arith.lift.err" || x87arith_lift_rc=$?
if [ "$x87arith_lift_rc" -eq 0 ] \
        && ! grep -q '^x64lang: skipped ' "$BUILD/x87arith.lift.err" \
        && grep -q 'traps=0' "$BUILD/x87arith.lift.err"; then
    ok "lifted the x87 arithmetic fixture with no skip row and no trap: \
$(tail -1 "$BUILD/x87arith.lift.err")"
else
    bad "x64lang refused or trapped the modelled x87 fixture: rc=$x87arith_lift_rc \
$(head -1 "$BUILD/x87arith.lift.err" 2>/dev/null)"
fi
if [ -f "$BUILD/x87arith.ll" ] && grep -q 'mul i128' "$BUILD/x87arith.ll" \
        && grep -q 'icmp slt i128' "$BUILD/x87arith.ll"; then
    ok "the lifted module carries the 128-bit product and its normalisation"
else
    bad "the lifted x87 fixture does not contain the 128-bit multiply"
fi
x87arith_ref_rc=0
lock "$FIXTURES/x87arith" >"$BUILD/x87arith.gcc.out" 2>"$BUILD/x87arith.gcc.err" \
    || x87arith_ref_rc=$?
x87arith_records=$(grep -cE '^[a-z0-9]+:[0-9a-f]+$' "$BUILD/x87arith.gcc.out" 2>/dev/null)
if [ "$x87arith_ref_rc" -eq 0 ] && [ "${x87arith_records:-0}" -eq 10 ] \
        && grep -qx 'f32rt:3fc00000' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'f64rt:3fb999999999999a' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'widen:3fb99999a0000000' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'muls:41700000' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'muls3:3e99999a' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'mull:3f847ae147ae147c' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'mulcube:3f50624dd2f1a9fd' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'fiadd:41880000' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'mulst0:41c80000' "$BUILD/x87arith.gcc.out" \
        && grep -qx 'mulst1:40200000' "$BUILD/x87arith.gcc.out"; then
    ok "the native FPU reference: 10 records, every conversion and rounding pinned"
else
    bad "the native x87 reference: exit $x87arith_ref_rc, ${x87arith_records:-0} record(s), or a value differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/x87arith.ll" "$BUILD/x87arith.native" \
        >"$BUILD/x87arith-native.log" 2>&1; then
    x87arith_lifted_rc=0
    lock "$BUILD/x87arith.native" >"$BUILD/x87arith.native.out" \
        2>"$BUILD/x87arith.native.err" || x87arith_lifted_rc=$?
    if [ "$x87arith_lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/x87arith.native.out" "$BUILD/x87arith.gcc.out"; then
        ok "lifted native x87 arithmetic: exit 0 and the FPU's own bytes"
    else
        bad "lifted native x87 arithmetic: exit $x87arith_lifted_rc, want 0, or stdout differs"
    fi
else
    cat "$BUILD/x87arith-native.log"
    bad "build-wasm.sh --native failed on the lifted x87 arithmetic IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/x87arith" "$BUILD/x87arith.wasm" \
        >"$BUILD/x87arith-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/x87arith.wasm" --expect-exit 0 \
            --expect-out "$BUILD/x87arith.gcc.out" \
            --save-out "$BUILD/x87arith.wasm.out"; then
        ok "wasm32 x87 arithmetic: exit 0 and the FPU's own bytes"
    else
        bad "the wasm32 x87 arithmetic leg failed"
    fi
    if [ -f "$BUILD/x87arith.native.out" ] \
            && cmp -s "$BUILD/x87arith.native.out" "$BUILD/x87arith.wasm.out"; then
        ok "wasm32 x87 arithmetic stdout is byte-for-byte the lifted native stdout"
    else
        bad "wasm32 and lifted native x87 arithmetic stdout differ"
    fi
else
    cat "$BUILD/x87arith-wasm.log"
    bad "build-wasm.sh could not build x87arith.wasm"
fi

# --- 8m5. x87 integer conversions: fild/fist/fistp/fisttp -------------------
# §8m4 pins the m32fp/m64fp conversions and the multiply; this pins the
# *integer* half of src/x64/lower/x87arith.c6: db /0 (fild m32int), db
# /2,/3 (fist/fistp m32int), db /1 (fisttp m32int), df /5 (fild m64int),
# df /7 (fistp m64int) and dd /1 (fisttp m64int), plus the d8/dc/de register
# add/subtract/multiply members (the fsubp/fsubrp operand order is measured on
# the FPU, see the fixture). The store forms round per
# the control word's RC field (bits 10..11 of x64.state member 8: nearest,
# down, up, zero) while fild and fisttp are exact/truncating, and every form
# has to move TOP and the tag word exactly as the hardware does. The native
# run is the real FPU and is the oracle; the lifted native and wasm32 runs
# must reproduce it byte for byte.
say "x87int: the modelled fild/fist/fistp/fisttp agree with the FPU"
x87int_lift_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/x87int" -o "$BUILD/x87int.ll" --stats \
    >"$BUILD/x87int.lift.out" 2>"$BUILD/x87int.lift.err" || x87int_lift_rc=$?
if [ "$x87int_lift_rc" -eq 0 ] \
        && ! grep -q '^x64lang: skipped ' "$BUILD/x87int.lift.err" \
        && grep -q 'traps=0' "$BUILD/x87int.lift.err"; then
    ok "lifted the x87 integer fixture with no skip row and no trap: \
$(tail -1 "$BUILD/x87int.lift.err")"
else
    bad "x64lang refused or trapped the x87 integer fixture: rc=$x87int_lift_rc \
$(head -1 "$BUILD/x87int.lift.err" 2>/dev/null)"
fi
if [ -f "$BUILD/x87int.ll" ] && grep -q 'i32 0, i32 6' "$BUILD/x87int.ll" \
        && grep -q 'i32 0, i32 9' "$BUILD/x87int.ll" \
        && grep -q 'and i64 .*, 65535' "$BUILD/x87int.ll"; then
    ok "the lifted module writes the 80-bit data slot (member 6) and the tag word (member 9)"
else
    bad "the lifted x87 integer fixture does not update the tag word"
fi
x87int_ref_rc=0
lock "$FIXTURES/x87int" >"$BUILD/x87int.gcc.out" 2>"$BUILD/x87int.gcc.err" \
    || x87int_ref_rc=$?
x87int_records=$(grep -cE '^[a-z0-9_]+:[0-9a-f]+$' "$BUILD/x87int.gcc.out" 2>/dev/null)
if [ "$x87int_ref_rc" -eq 0 ] && [ "${x87int_records:-0}" -eq 38 ] \
        && grep -qx 'zero:0000000000000000' "$BUILD/x87int.gcc.out" \
        && grep -qx 'p53:0020000000000001' "$BUILD/x87int.gcc.out" \
        && grep -qx 'i64min:8000000000000000' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rne_p:0000000000000003' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rdn_p:0000000000000002' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rup_p:0000000000000003' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rzn_p:0000000000000002' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rne_n:fffffffffffffffd' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rdn_n:fffffffffffffffd' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rup_n:fffffffffffffffe' "$BUILD/x87int.gcc.out" \
        && grep -qx 'rzn_n:fffffffffffffffe' "$BUILD/x87int.gcc.out" \
        && grep -qx 'tie_odd:0000000000000002' "$BUILD/x87int.gcc.out" \
        && grep -qx 'tie_even:0000000000000004' "$BUILD/x87int.gcc.out" \
        && grep -qx 'tp_rc0:0000000000000002' "$BUILD/x87int.gcc.out" \
        && grep -qx 'm32rt:fffe1dc0' "$BUILD/x87int.gcc.out" \
        && grep -qx 'subp:fffffffffffffffd' "$BUILD/x87int.gcc.out" \
        && grep -qx 'subrp:0000000000000003' "$BUILD/x87int.gcc.out" \
        && grep -qx 'subst0:fffffffffffffffd' "$BUILD/x87int.gcc.out" \
        && grep -qx 'subrst0:0000000000000003' "$BUILD/x87int.gcc.out" \
        && grep -qx 'addp:0000000000000007' "$BUILD/x87int.gcc.out" \
        && grep -qx 'fistkeep:0000000a' "$BUILD/x87int.gcc.out" \
        && grep -qx 'fistpopped:000000000000000a' "$BUILD/x87int.gcc.out" \
        && grep -qx 'fistnext:0000000000000005' "$BUILD/x87int.gcc.out"; then
    ok "the native FPU reference: 38 records, every conversion, mode, subtract order and stack effect pinned"
else
    bad "the native x87 integer reference: exit $x87int_ref_rc, ${x87int_records:-0} record(s), or a value differs"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/x87int.ll" "$BUILD/x87int.native" \
        >"$BUILD/x87int-native.log" 2>&1; then
    x87int_lifted_rc=0
    lock "$BUILD/x87int.native" >"$BUILD/x87int.native.out" \
        2>"$BUILD/x87int.native.err" || x87int_lifted_rc=$?
    if [ "$x87int_lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/x87int.native.out" "$BUILD/x87int.gcc.out"; then
        ok "lifted native x87 integer conversions: exit 0 and the FPU's own bytes"
    else
        bad "lifted native x87 integer conversions: exit $x87int_lifted_rc, want 0, or stdout differs"
    fi
else
    cat "$BUILD/x87int-native.log"
    bad "build-wasm.sh --native failed on the lifted x87 integer IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/x87int" "$BUILD/x87int.wasm" \
        >"$BUILD/x87int-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/x87int.wasm" --expect-exit 0 \
            --expect-out "$BUILD/x87int.gcc.out" \
            --save-out "$BUILD/x87int.wasm.out"; then
        ok "wasm32 x87 integer conversions: exit 0 and the FPU's own bytes"
    else
        bad "the wasm32 x87 integer leg failed"
    fi
    if cmp -s "$BUILD/x87int.native.out" "$BUILD/x87int.wasm.out"; then
        ok "wasm32 x87 integer stdout is byte-for-byte the lifted native stdout"
    else
        bad "wasm32 and lifted native x87 integer stdout differ"
    fi
else
    cat "$BUILD/x87int-wasm.log"
    bad "build-wasm.sh could not build x87int.wasm"
fi

# --- 8m6. an absolute jump table: the case labels entered with the caller's
# frame -------------------------------------------------------------------
# tests/fixtures/jumptable.c covers the relative-32 table; this is the
# non-PIE `.quad case` table, and the difference is the trap. A stripped image
# gets the extra pointer scan (lf_seed_stripped_pointers, busybox's shape): it
# reads every aligned 8-byte word of .rodata as a code pointer, so all five
# case labels become *candidate* function entries (Func.cand) -- and
# lf_synth_seed merges them with the blocks the containing function records. A `jmp *%rax` pushes
# no return address, so the frame at a case label belongs to the enclosing
# function; when the label was also a dispatcher *function* entry, the ABI
# check in lf_emit_function compared [rsp] with the label's own address and
# trapped reason 8. busybox's bc, dc, awk, find, hush, sort and stat each died
# this way (0x40e3d7, 0x40c3df, 0x49b265, 0x4a6697, 0x460826, 0x492419,
# 0x49300e). The fix stands the check down for a Func lifted from a *guessed*
# entry (Func.cand), which keeps the real function sizes untouched.
#
# The fixture asserts three things: every case address is a dispatcher row
# (the table is still followed), the exit status equals the native run (106 --
# jtabs_mid only adds up inside jtabs_switch's frame, so an entry that starts
# a fresh frame or restarts the enclosing function changes the number), and
# wasm32 agrees with lifted native.
say "jtabs: an absolute jump table's labels run in the caller's frame"
jtabs_lift_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/jtabs_stripped" -o "$BUILD/jtabs.ll" --stats \
    >"$BUILD/jtabs.lift.out" 2>"$BUILD/jtabs.lift.err" || jtabs_lift_rc=$?
if [ "$jtabs_lift_rc" -eq 0 ] \
        && ! grep -q '^x64lang: skipped ' "$BUILD/jtabs.lift.err" \
        && grep -q 'traps=0' "$BUILD/jtabs.lift.err"; then
    ok "lifted the absolute jump table with no skip row and no trap: \
$(tail -1 "$BUILD/jtabs.lift.err")"
else
    bad "x64lang refused or trapped the absolute jump table: rc=$jtabs_lift_rc \
$(head -1 "$BUILD/jtabs.lift.err" 2>/dev/null)"
fi
# The five table entries are the five case addresses (.L labels, no symbols):
# read them back out of the unstripped fixture by virtual address, so the check
# does not depend on where the linker put jtabs_table inside .rodata.
jtabs_ro=$(readelf -SW "$FIXTURES/jtabs" \
    | awk '{for (i = 1; i <= NF; i++) if ($i == ".rodata") print $(i + 2), $(i + 3)}')
jtabs_ro_addr=${jtabs_ro%% *}
jtabs_ro_off=${jtabs_ro##* }
jtabs_tab_addr=$(nm "$FIXTURES/jtabs" | awk '$3=="jtabs_table"{print $1}')
jtabs_cases=
if [ -n "$jtabs_ro_addr" ] && [ -n "$jtabs_tab_addr" ]; then
    jtabs_cases=$(dd if="$FIXTURES/jtabs" bs=1 count=40 2>/dev/null \
        skip=$((16#$jtabs_ro_off + 16#$jtabs_tab_addr - 16#$jtabs_ro_addr)) \
        | od -An -tx8 | tr -s ' ' '\n' | grep -v '^$')
fi
jtabs_missing=
jtabs_seen=0
for jtabs_word in $jtabs_cases; do
    jtabs_seen=$((jtabs_seen + 1))
    dispatch_has "$BUILD/jtabs.ll" "$((16#${jtabs_word}))" \
        || jtabs_missing="$jtabs_missing $jtabs_word"
done
if [ "$jtabs_seen" -eq 5 ] && [ -z "$jtabs_missing" ]; then
    ok "all five table entries are dispatcher rows, including the interior label"
else
    bad "the absolute jump table is not fully dispatched:\
 rows=$jtabs_seen missing=${jtabs_missing:-none}"
fi
jtabs_ref_rc=0
lock "$FIXTURES/jtabs" || jtabs_ref_rc=$?
if [ "$jtabs_ref_rc" -eq 106 ]; then
    ok "native jtabs: exit 106 (11+12+30+13+40, jtabs_mid inside the caller's frame)"
else
    bad "native jtabs: exit $jtabs_ref_rc, want 106"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/jtabs.ll" "$BUILD/jtabs.native" \
        >"$BUILD/jtabs-native.log" 2>&1; then
    jtabs_lifted_rc=0
    lock "$BUILD/jtabs.native" || jtabs_lifted_rc=$?
    if [ "$jtabs_lifted_rc" -eq 106 ]; then
        ok "lifted native jtabs: exit 106, so every label ran in the right frame"
    else
        bad "lifted native jtabs: exit $jtabs_lifted_rc, want 106"
    fi
else
    cat "$BUILD/jtabs-native.log"
    bad "build-wasm.sh --native failed on the lifted absolute jump table"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/jtabs_stripped" "$BUILD/jtabs.wasm" \
        >"$BUILD/jtabs-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/jtabs.wasm" --expect-exit 106; then
        ok "wasm32 jtabs: exit 106"
    else
        bad "the wasm32 jtabs leg failed"
    fi
else
    cat "$BUILD/jtabs-wasm.log"
    bad "build-wasm.sh could not build jtabs.wasm"
fi

# --- 8m7. the shaped function-pointer store ---------------------------------
# `movq $impl,cell(%rip)` / `movq $impl,0x40(%rdi)` is how a C compiler fills a
# callback slot at run time. Nothing else in the image names the target: not a
# branch, not a linker-visible table word (the data holds zero at link time and
# is written at run time), not a GPR. Before lf_startup_addr learned the
# memory form (src/x64/lift/discover.c6) the target was simply not in the
# dispatcher and the first `call *slot` trapped reason 4 -- busybox's md5sum
# (0x4ac5bb), tar (0x4889a0) and od (0x48fb86). The check that keeps a stray
# immediate out is unchanged: the stored value is only a *candidate* entry
# until a call or an export proves it, and it must land on a real sized
# STT_FUNC.
#
# The fixture pins both encodings and asserts every target is a dispatcher row
# plus the arithmetic of the four returns (3+5+7+11 = 26).
say "fnpsave: a function pointer stored only as an immediate is still seeded"
fnpsave_lift_rc=0
lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/fnpsave" -o "$BUILD/fnpsave.ll" --stats \
    >"$BUILD/fnpsave.lift.out" 2>"$BUILD/fnpsave.lift.err" || fnpsave_lift_rc=$?
if [ "$fnpsave_lift_rc" -eq 0 ] \
        && ! grep -q '^x64lang: skipped ' "$BUILD/fnpsave.lift.err" \
        && grep -q 'traps=0' "$BUILD/fnpsave.lift.err"; then
    ok "lifted the function-pointer-store fixture with no skip row and no trap: \
$(tail -1 "$BUILD/fnpsave.lift.err")"
else
    bad "x64lang refused or trapped the function-pointer-store fixture: rc=$fnpsave_lift_rc \
$(head -1 "$BUILD/fnpsave.lift.err" 2>/dev/null)"
fi
fnpsave_missing=
for fnpsave_sym in fnps_a fnps_b fnps_c fnps_d; do
    fnpsave_addr=$(nm "$FIXTURES/fnpsave" | awk -v s="$fnpsave_sym" '$3==s{print $1}')
    if [ -z "$fnpsave_addr" ] \
            || ! dispatch_has "$BUILD/fnpsave.ll" "$((16#${fnpsave_addr}))"; then
        fnpsave_missing="$fnpsave_missing $fnpsave_sym"
    fi
done
if [ -z "$fnpsave_missing" ]; then
    ok "all four immediate-stored targets are dispatcher rows (rip-relative and base+disp)"
else
    bad "immediate-stored targets missing from the dispatcher:${fnpsave_missing}"
fi
fnpsave_ref_rc=0
lock "$FIXTURES/fnpsave" || fnpsave_ref_rc=$?
if [ "$fnpsave_ref_rc" -eq 26 ]; then
    ok "native fnpsave: exit 26 (3+5+7+11 through the stored slots)"
else
    bad "native fnpsave: exit $fnpsave_ref_rc, want 26"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/fnpsave.ll" "$BUILD/fnpsave.native" \
        >"$BUILD/fnpsave-native.log" 2>&1; then
    fnpsave_lifted_rc=0
    lock "$BUILD/fnpsave.native" || fnpsave_lifted_rc=$?
    if [ "$fnpsave_lifted_rc" -eq 26 ]; then
        ok "lifted native fnpsave: exit 26"
    else
        bad "lifted native fnpsave: exit $fnpsave_lifted_rc, want 26"
    fi
else
    cat "$BUILD/fnpsave-native.log"
    bad "build-wasm.sh --native failed on the lifted function-pointer-store IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/fnpsave" "$BUILD/fnpsave.wasm" \
        >"$BUILD/fnpsave-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/fnpsave.wasm" --expect-exit 26; then
        ok "wasm32 fnpsave: exit 26"
    else
        bad "the wasm32 fnpsave leg failed"
    fi
else
    cat "$BUILD/fnpsave-wasm.log"
    bad "build-wasm.sh could not build fnpsave.wasm"
fi


# --- 8n. mprotect: validation and the non-faulting transitions -------------
# x86-64 syscall 10. The model keeps a software page-permission table (no MMU);
# this fixture requires the two calls that a real kernel accepts (PROT_READ on
# a writable page, then PROT_READ|PROT_WRITE again) to succeed and the reloads
# to see the stored bytes. The four rejected cases are -EINVAL: nonzero prot
# bits (0x10 and a bit above 32), a misaligned addr, and addr+len wrapping
# 64 bits; len==0 is 0. The faulting half (PROT_NONE read/write, PROT_READ
# write, syscall -EFAULT, unmap fault) is covered by §8o.
#
# The native reference is mprotect_oracle because Linux 6.12 answers the
# overflowing range with -ENOMEM before it diagnoses the wrap, while this
# model's documented contract is -EINVAL. The oracle substitutes exactly that
# one documented value; the raw kernel run below is kept as its own check so
# the divergence is visible rather than papered over.
say "mprotect: validation and non-faulting transitions agree on native, lifted native and wasm32"
mprotect_raw_rc=0
lock "$FIXTURES/mprotect" >"$BUILD/mprotect.kernel.out" \
    2>"$BUILD/mprotect.kernel.err" || mprotect_raw_rc=$?
if [ "$mprotect_raw_rc" -eq 0 ] \
        && grep -qx 'overflow:fffffffffffffff4' "$BUILD/mprotect.kernel.out"; then
    ok "raw kernel reference: the overflowing range is the documented -ENOMEM divergence"
else
    bad "raw kernel mprotect reference: exit $mprotect_raw_rc or no -ENOMEM overflow record"
fi
mprotect_ref_rc=0
lock "$FIXTURES/mprotect_oracle" >"$BUILD/mprotect.gcc.out" \
    2>"$BUILD/mprotect.gcc.err" || mprotect_ref_rc=$?
mprotect_records=$(grep -cE '^[a-z][a-z0-9-]*:' "$BUILD/mprotect.gcc.out" 2>/dev/null)
if [ "$mprotect_ref_rc" -eq 0 ] && [ "${mprotect_records:-0}" -eq 12 ] \
        && grep -qx 'load:0000000000000042' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'load2:0000000000000043' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'len0:0000000000000000' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'misalign:ffffffffffffffea' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'badprot:ffffffffffffffea' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'highprot:ffffffffffffffea' "$BUILD/mprotect.gcc.out" \
        && grep -qx 'overflow:ffffffffffffffea' "$BUILD/mprotect.gcc.out"; then
    ok "gcc reference: 12 records, reloads after PROT_READ/PROT_READ|WRITE, four -EINVAL cases"
else
    bad "gcc reference for mprotect: exit $mprotect_ref_rc, ${mprotect_records:-0} record(s), or a value differs"
fi
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/mprotect" -o "$BUILD/mprotect.ll" --stats \
        2>"$BUILD/mprotect.stats.log"; then
    mprotect_stats=$(tail -1 "$BUILD/mprotect.stats.log")
    if printf '%s\n' "$mprotect_stats" | grep -q 'traps=0'; then
        ok "lifted the mprotect fixture: $mprotect_stats"
    else
        bad "the mprotect fixture lifted with traps: $mprotect_stats"
    fi
else
    bad "x64lang failed on mprotect: $(tail -1 "$BUILD/mprotect.stats.log")"
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/mprotect.ll" \
        "$BUILD/mprotect.native" >"$BUILD/mprotect-link.log" 2>&1; then
    mprotect_lifted_rc=0
    lock "$BUILD/mprotect.native" >"$BUILD/mprotect.native.out" \
        2>"$BUILD/mprotect.native.err" || mprotect_lifted_rc=$?
    if [ "$mprotect_lifted_rc" -eq 0 ] \
            && cmp -s "$BUILD/mprotect.native.out" "$BUILD/mprotect.gcc.out"; then
        ok "lifted native mprotect: exit 0 and the reference stdout"
    else
        bad "lifted native mprotect: exit $mprotect_lifted_rc, want 0, or stdout differs"
    fi
else
    cat "$BUILD/mprotect-link.log"
    bad "build-wasm.sh --native failed on the lifted mprotect IR"
fi
if lock ./scripts/build-wasm.sh "$FIXTURES/mprotect" "$BUILD/mprotect.wasm" \
        >"$BUILD/mprotect-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/mprotect.wasm" --expect-exit 0 \
            --expect-out "$BUILD/mprotect.gcc.out" \
            --save-out "$BUILD/mprotect.wasm.out"; then
        ok "wasm32 mprotect: exit 0 and the reference bytes"
    else
        bad "the wasm32 mprotect leg failed"
    fi
    if [ -f "$BUILD/mprotect.native.out" ] \
            && cmp -s "$BUILD/mprotect.native.out" "$BUILD/mprotect.wasm.out"; then
        ok "wasm32 stdout is byte-for-byte the lifted native stdout"
    else
        bad "wasm32 and lifted native mprotect stdout differ"
    fi
else
    cat "$BUILD/mprotect-wasm.log"
    bad "build-wasm.sh could not build mprotect.wasm"
fi

# --- 8o. mprotect: software page-permission faults -------------------------
# The faulting half of the software page table: PROT_NONE read/write,
# PROT_READ write, write(2) into a PROT_NONE buffer (-EFAULT), munmap ->
# PROT_NONE, and mprotect on image and stack pages. Native Linux dies with
# SIGSEGV; lifted native and wasm32 must exit 134 with the deterministic
# `x64lang: guest protection fault ...` diagnostic and identical pre-fault
# stdout. The unmapped/freed-range cases are model-only: Linux accepts a
# wholly unmapped mprotect range, while this model requires a live mapping
# and returns -ENOMEM (documented in docs/semantics.md §7).
say "mprotect_sw: software page permissions fault deterministically"
if lock ./tests/mprotect_sw.sh >"$BUILD/mprotect_sw.log" 2>&1; then
    ok "$(tail -1 "$BUILD/mprotect_sw.log")"
else
    cat "$BUILD/mprotect_sw.log"
    bad "tests/mprotect_sw.sh failed"
fi

# --- 8q. callseed: a symbol-less direct call target gets a bounded seed ----
# A stripped shared object keeps only .dynsym, so its internal helpers have no
# symbol at all: real musl libc has no row for __syscall_ret, yet every syscall
# wrapper calls it directly (`call libc+0x4229a`). Nothing says where that body
# ends, so the lift synthesizes a bounded entry from the target address and
# registers it as sub_<addr>. The fixture is that shape twice: callseed keeps
# callseed_inner's .symtab row (the symbol path must stay untouched: same
# function count, no synthesized entry), callseed_stripped is the same binary
# with that one symbol removed, so its two direct calls must reach exactly one
# synthesized entry.
say "callseed: a symbol-less direct call target is synthesized once per address"
callseed_ok=1
callseed_named_syms=$(readelf -sW "$FIXTURES/callseed" 2>/dev/null)
callseed_stripped_syms=$(readelf -sW "$FIXTURES/callseed_stripped" 2>/dev/null)
case "$callseed_named_syms" in
*callseed_inner*)
    ;;
*)
    bad "the callseed fixture lost its callseed_inner symbol"
    callseed_ok=0
    ;;
esac
case "$callseed_stripped_syms" in
*callseed_inner*)
    bad "callseed_stripped still carries the callseed_inner symbol"
    callseed_ok=0
    ;;
*)
    ;;
esac
callseed_addr=$(readelf -sW "$FIXTURES/callseed" 2>/dev/null \
    | awk '$4=="FUNC" && $8=="callseed_inner" {print $2; exit}')
if [ -z "${callseed_addr:-}" ]; then
    bad "cannot read callseed_inner's address from the callseed fixture"
    callseed_ok=0
fi
if [ "$callseed_ok" -eq 1 ]; then
    callseed_hex=$(printf '%016x' "0x$callseed_addr")
    callseed_def="define internal void @x64_${callseed_hex}_sub_${callseed_hex}(ptr %st)"
    callseed_call="call void @x64_${callseed_hex}_sub_${callseed_hex}(ptr %st)"
    callseed_named="define internal void @x64_${callseed_hex}_callseed_inner(ptr %st)"

    if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/callseed" -o "$BUILD/callseed.ll" --stats \
            2>"$BUILD/callseed.stats"; then
        if grep -qF "$callseed_named" "$BUILD/callseed.ll" \
                && ! grep -q "_sub_" "$BUILD/callseed.ll"; then
            ok "the named target keeps its symbol entry and nothing is synthesized"
        else
            bad "callseed (named) did not keep its symbol path"
        fi
    else
        bad "x64lang failed on the unstripped callseed: $(tail -1 "$BUILD/callseed.stats")"
    fi

    if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/callseed_stripped" -o "$BUILD/callseed_stripped.ll" \
            --stats 2>"$BUILD/callseed_stripped.stats"; then
        ok "the symbol-less direct call target lifted"
    else
        bad "the symbol-less direct call target did not lift: \
$(tail -1 "$BUILD/callseed_stripped.stats")"
    fi
    callseed_defs=$(grep -cF "$callseed_def" "$BUILD/callseed_stripped.ll" 2>/dev/null || true)
    callseed_calls=$(grep -cF "$callseed_call" "$BUILD/callseed_stripped.ll" 2>/dev/null || true)
    if [ "${callseed_defs:-0}" -eq 1 ]; then
        ok "one synthesized entry at 0x$callseed_hex serves both call sites"
    else
        bad "expected exactly one '$callseed_def', found ${callseed_defs:-0}"
    fi
    if [ "${callseed_calls:-0}" -eq 2 ]; then
        ok "both direct calls reach the synthesized entry"
    else
        bad "expected two calls to the synthesized entry, found ${callseed_calls:-0}"
    fi
    callseed_named_functions=$(sed -n 's/.* functions=\([0-9]*\).*/\1/p' \
        "$BUILD/callseed.stats" | tail -1)
    callseed_anon_functions=$(sed -n 's/.* functions=\([0-9]*\).*/\1/p' \
        "$BUILD/callseed_stripped.stats" | tail -1)
    if [ "${callseed_named_functions:-0}" -eq 2 ] \
            && [ "${callseed_anon_functions:-0}" -eq "${callseed_named_functions:-1}" ]; then
        ok "the seed replaces the missing symbol one-for-one (functions=\
$callseed_anon_functions)"
    else
        bad "callseed function counts differ or are not 2: named=\
${callseed_named_functions:-0} stripped=${callseed_anon_functions:-0}"
    fi
    if command -v opt >/dev/null; then
        if lock opt -passes=verify -disable-output "$BUILD/callseed_stripped.ll" \
                2>"$BUILD/callseed.verify"; then
            ok "opt -passes=verify accepts the synthesized entry"
        else
            cat "$BUILD/callseed.verify"
            bad "the callseed_stripped.ll does not verify"
        fi
    fi

    callseed_native_rc=0
    "$FIXTURES/callseed" || callseed_native_rc=$?
    if lock ./scripts/build-wasm.sh --native "$BUILD/callseed_stripped.ll" \
            "$BUILD/callseed.native" >"$BUILD/callseed-link.log" 2>&1; then
        callseed_lifted_rc=0
        lock "$BUILD/callseed.native" || callseed_lifted_rc=$?
        if [ "$callseed_native_rc" -eq "$callseed_lifted_rc" ] \
                && [ "$callseed_lifted_rc" -eq 46 ]; then
            ok "the lifted seed returns the same result: native and lifted both exit 46"
        else
            bad "callseed exit codes differ or are not 46: native=$callseed_native_rc \
lifted=$callseed_lifted_rc"
        fi
    else
        cat "$BUILD/callseed-link.log"
        bad "build-wasm.sh --native failed on callseed_stripped"
    fi
    if lock ./scripts/build-wasm.sh "$BUILD/callseed_stripped.ll" \
            "$BUILD/callseed.wasm" >"$BUILD/callseed-wasm.log" 2>&1; then
        if lock "$NODE" tests/run_host.mjs "$BUILD/callseed.wasm" \
                --expect-exit 46 --save-out "$BUILD/callseed.out" \
                --save-err "$BUILD/callseed.err" >"$BUILD/callseed.host.log" 2>&1; then
            ok "wasm32 reaches the synthesized entry and exits 46"
        else
            cat "$BUILD/callseed.host.log"
            bad "wasm32 callseed_stripped did not exit 46"
        fi
    else
        cat "$BUILD/callseed-wasm.log"
        bad "build-wasm.sh could not build callseed.wasm"
    fi

    # A symbol-less target whose body carries no terminator cannot be bounded
    # from the input at all: the seed must stop at its cap with a diagnostic
    # that names the seed and the cap, never guess a size and never decode on
    # into whatever follows.
    if [ -f "$FIXTURES/callseed_cap_stripped" ]; then
        if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/callseed_cap_stripped" \
                -o "$BUILD/callseed_cap.ll" 2>"$BUILD/callseed_cap.err"; then
            bad "a terminator-less synthesized seed must be a hard error"
        elif grep -q 'synthesized seed sub_' "$BUILD/callseed_cap.err" \
                && grep -q 'cap' "$BUILD/callseed_cap.err"; then
            ok "a terminator-less synthesized seed stops at its cap"
        else
            cat "$BUILD/callseed_cap.err"
            bad "the cap diagnostic does not name the synthesized seed and its cap"
        fi
    else
        bad "the callseed_cap_stripped fixture is missing"
    fi
fi

# --- 8r. jumptable: relative-32 table entries become dispatcher cases ------
# A PIE/DSO switch table holds signed 32-bit offsets from the table base, so no
# 8-byte word in .rodata names a case and no branch reaches one: uya-agent's
# __strncmp_sse2 at 0x88325a dispatches through 0xa12480 this way and trapped
# reason 4 at 0x8837c0. lf_seed_rel32_tables scans the LEA bases, follows the
# entries into the executable segment and promotes them as block labels.
say "jumptable: a relative-32 jump table seeds its case labels"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/jumptable" -o "$BUILD/jumptable.ll" \
        --stats >"$BUILD/jumptable.out" 2>"$BUILD/jumptable.err"; then
    ok "lifted the relative-32 table: \
$(grep -o 'functions=[0-9]* instructions=[0-9]* dispatcher=[0-9]*' \
    "$BUILD/jumptable.err" | head -1)"
else
    bad "x64lang refused a relative-32 jump table: $(head -1 "$BUILD/jumptable.err")"
fi
jt_low=$(readelf -sW "$FIXTURES/jumptable" \
    | awk '$4=="NOTYPE" && $8=="jt_low" {print $2; exit}')
jt_high=$(readelf -sW "$FIXTURES/jumptable" \
    | awk '$4=="NOTYPE" && $8=="jt_high" {print $2; exit}')
jt_switch=$(readelf -sW "$FIXTURES/jumptable" \
    | awk '$4=="FUNC" && $8=="jt_switch" {print $2; exit}')
jt_tail=$(readelf -sW "$FIXTURES/jumptable" \
    | awk '$4=="FUNC" && $8=="jt_tail" {print $2; exit}')
if [ -n "$jt_low" ] && [ -n "$jt_high" ] \
        && dispatch_has "$BUILD/jumptable.ll" "$((16#$jt_low))" \
        && dispatch_has "$BUILD/jumptable.ll" "$((16#$jt_high))"; then
    ok "the dispatcher includes both table targets 0x$jt_low and 0x$jt_high"
else
    bad "the dispatcher is missing a relative-32 table target"
fi
if ! grep -q "_sub_" "$BUILD/jumptable.ll"; then
    ok "a table target inside a sized function was not seeded as a new function"
else
    bad "a mid-function table target became a separate lifted function"
fi
jt_switch_case=0
if [ -n "$jt_switch" ] && [ -n "$jt_low" ] \
        && awk -v f="define internal void @x64_${jt_switch}_jt_switch(ptr %st) {" \
               -v c="i64 $((16#$jt_low)), label %L$((16#$jt_low))" \
            'index($0,f)==1 {inf=1} inf&&index($0,c) {found=1} inf&&/^}/ {exit}
             END{exit found?0:1}' "$BUILD/jumptable.ll"; then
    jt_switch_case=1
fi
jt_tail_case=0
if [ -n "$jt_tail" ] && [ -n "$jt_high" ] \
        && awk -v f="define internal void @x64_${jt_tail}_jt_tail(ptr %st) {" \
               -v c="i64 $((16#$jt_high)), label %L$((16#$jt_high))" \
            'index($0,f)==1 {inf=1} inf&&index($0,c) {found=1} inf&&/^}/ {exit}
             END{exit found?0:1}' "$BUILD/jumptable.ll"; then
    jt_tail_case=1
fi
if [ "$jt_switch_case" -eq 1 ] && [ "$jt_tail_case" -eq 1 ]; then
    ok "each containing function switches on %st.rip to its own table label"
else
    bad "a containing function has no resume case for its relative-32 label"
fi
if [ -f "$BUILD/jumptable.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/jumptable.ll" \
            2>"$BUILD/jumptable.verify"; then
        ok "LLVM verifier accepts jumptable.ll"
    else
        cat "$BUILD/jumptable.verify"
        bad "jumptable.ll does not verify"
    fi
fi
jt_native_rc=0
"$FIXTURES/jumptable" || jt_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/jumptable.ll" \
        "$BUILD/jumptable.native" >"$BUILD/jumptable-link.log" 2>&1; then
    jt_lifted_rc=0
    lock "$BUILD/jumptable.native" || jt_lifted_rc=$?
    if [ "$jt_native_rc" -eq "$jt_lifted_rc" ] && [ "$jt_lifted_rc" -eq 95 ]; then
        ok "the table transfers ran: native and lifted both exit 95"
    else
        bad "jumptable exit codes differ or are not 95: \
native=$jt_native_rc lifted=$jt_lifted_rc"
    fi
else
    cat "$BUILD/jumptable-link.log"
    bad "build-wasm.sh --native failed on jumptable"
fi
if lock ./scripts/build-wasm.sh "$BUILD/jumptable.ll" "$BUILD/jumptable.wasm" \
        >"$BUILD/jumptable-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/jumptable.wasm" \
            --expect-exit 95 --expect-out "$EXPECTED/empty.out" \
            --save-out "$BUILD/jumptable.wasm.out" \
            >"$BUILD/jumptable.host.log" 2>&1; then
        ok "wasm32 ran the table targets and exited 95"
    else
        cat "$BUILD/jumptable.host.log"
        bad "wasm32 jumptable did not exit 95"
    fi
else
    cat "$BUILD/jumptable-wasm.log"
    bad "build-wasm.sh could not build jumptable.wasm"
fi

# --- 8r1. jumptable_bad: an entry into an instruction is never a block -----
say "jumptable_bad: a table entry into an instruction is still a reason-4 trap"
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/jumptable_bad" \
        -o "$BUILD/jumptable_bad.ll" --stats >"$BUILD/jumptable_bad.out" \
        2>"$BUILD/jumptable_bad.err"; then
    ok "lifted the relative-32 table without guessing a run-time target"
else
    bad "x64lang refused a valid relative-32 table: \
$(head -1 "$BUILD/jumptable_bad.err")"
fi
jt_bad_label=$(readelf -sW "$FIXTURES/jumptable_bad" \
    | awk '$4=="NOTYPE" && $8=="jt_bad_label" {print $2; exit}')
jt_bad_hex=""
[ -n "$jt_bad_label" ] && jt_bad_hex=$(printf '%016x' "$((16#$jt_bad_label + 2))")
if [ -n "$jt_bad_hex" ] \
        && ! grep -q "i64 $((16#$jt_bad_hex)), label %" "$BUILD/jumptable_bad.ll" \
        && ! grep -q "L$((16#$jt_bad_hex))" "$BUILD/jumptable_bad.ll"; then
    ok "no block case or label was invented for mid-instruction 0x$jt_bad_hex"
else
    bad "a mid-instruction table entry 0x${jt_bad_hex:-?} became a block leader"
fi
if [ -f "$BUILD/jumptable_bad.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/jumptable_bad.ll" \
            2>"$BUILD/jumptable_bad.verify"; then
        ok "LLVM verifier accepts jumptable_bad.ll"
    else
        cat "$BUILD/jumptable_bad.verify"
        bad "jumptable_bad.ll does not verify"
    fi
fi
if lock ./scripts/build-wasm.sh --native "$BUILD/jumptable_bad.ll" \
        "$BUILD/jumptable_bad.native" >"$BUILD/jumptable_bad-link.log" 2>&1; then
    jt_bad_lifted_rc=0
    lock "$BUILD/jumptable_bad.native" 2>"$BUILD/jumptable_bad.run.err" \
        || jt_bad_lifted_rc=$?
    if [ "$jt_bad_lifted_rc" -eq 132 ] && [ -n "$jt_bad_hex" ] \
            && grep -q "guest trap at 0x$jt_bad_hex reason 4" \
                    "$BUILD/jumptable_bad.run.err"; then
        ok "the lifted run reported the exact unknown target 0x$jt_bad_hex (reason 4)"
    else
        bad "jumptable_bad did not report reason 4 at 0x${jt_bad_hex:-?}: \
lifted=$jt_bad_lifted_rc $(head -1 "$BUILD/jumptable_bad.run.err")"
    fi
else
    cat "$BUILD/jumptable_bad-link.log"
    bad "build-wasm.sh --native failed on jumptable_bad"
fi
if lock ./scripts/build-wasm.sh "$BUILD/jumptable_bad.ll" \
        "$BUILD/jumptable_bad.wasm" >"$BUILD/jumptable_bad-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/jumptable_bad.wasm" \
            --expect-exit 132 \
            --expect-err-regex "guest trap at 0x$jt_bad_hex reason 4" \
            >"$BUILD/jumptable_bad.host.log" 2>&1; then
        ok "wasm32 reported the same reason-4 trap at 0x$jt_bad_hex"
    else
        cat "$BUILD/jumptable_bad.host.log"
        bad "wasm32 jumptable_bad did not report reason 4"
    fi
else
    cat "$BUILD/jumptable_bad-wasm.log"
    bad "build-wasm.sh could not build jumptable_bad.wasm"
fi

# --- 8r2. jumptable_cold: a table label beyond a synthesised body ----------
# The stripped shape: no .symtab, so the function that owns the switch is a
# synthesised entry and its body ends at the first terminator that dominates
# every pending branch target -- here the `ret` after .Ldone, which the `ja`
# reaches. jt2_cold sits behind it and is named by nothing but the table, so
# the body walk has to learn about it from lf_note_table_target; without that
# the label is never decoded, the dispatcher has no row, and the indirect jump
# traps reason 4 on the target (the firmware git's exit 132). The label
# addresses come from the unstripped build; strip does not move code.
say "jumptable_cold: a stripped table label behind the body end is decoded"
jt2_cold=$(readelf -sW "$FIXTURES/jumptable_cold" \
    | awk '$4=="NOTYPE" && $8=="jt2_cold" {print $2; exit}')
jt2_cold_dec=""
[ -n "$jt2_cold" ] && jt2_cold_dec=$((16#$jt2_cold))
if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/jumptable_cold_stripped" \
        -o "$BUILD/jumptable_cold.ll" --stats >"$BUILD/jumptable_cold.out" \
        2>"$BUILD/jumptable_cold.err"; then
    ok "lifted the stripped relative-32 table: $(tail -1 "$BUILD/jumptable_cold.err")"
else
    bad "x64lang refused the stripped relative-32 table: \
$(head -1 "$BUILD/jumptable_cold.err")"
fi
if [ -n "$jt2_cold_dec" ] && dispatch_has "$BUILD/jumptable_cold.ll" \
        "$jt2_cold_dec" \
        && grep -q "^L$jt2_cold_dec:" "$BUILD/jumptable_cold.ll"; then
    ok "the cold label 0x$jt2_cold is a dispatcher row *and* decoded code"
else
    bad "the cold table label 0x${jt2_cold:-?} was never decoded"
fi
jt_cold_native_rc=0
"$FIXTURES/jumptable_cold_stripped" || jt_cold_native_rc=$?
if lock ./scripts/build-wasm.sh --native "$BUILD/jumptable_cold.ll" \
        "$BUILD/jumptable_cold.native" >"$BUILD/jumptable_cold-link.log" 2>&1; then
    jt_cold_lifted_rc=0
    lock "$BUILD/jumptable_cold.native" || jt_cold_lifted_rc=$?
    if [ "$jt_cold_native_rc" -eq "$jt_cold_lifted_rc" ] \
            && [ "$jt_cold_lifted_rc" -eq 48 ]; then
        ok "native and lifted both exit 48: the cold case ran in its own frame"
    else
        bad "jumptable_cold exit codes differ or are not 48: \
native=$jt_cold_native_rc lifted=$jt_cold_lifted_rc"
    fi
else
    cat "$BUILD/jumptable_cold-link.log"
    bad "build-wasm.sh --native failed on jumptable_cold"
fi
if lock ./scripts/build-wasm.sh "$BUILD/jumptable_cold.ll" \
        "$BUILD/jumptable_cold.wasm" >"$BUILD/jumptable_cold-wasm.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$BUILD/jumptable_cold.wasm" \
            --expect-exit 48 --expect-out "$EXPECTED/empty.out" \
            --save-out "$BUILD/jumptable_cold.wasm.out" \
            >"$BUILD/jumptable_cold.host.log" 2>&1; then
        ok "wasm32 ran the cold case and exited 48"
    else
        cat "$BUILD/jumptable_cold.host.log"
        bad "wasm32 jumptable_cold did not exit 48"
    fi
else
    cat "$BUILD/jumptable_cold-wasm.log"
    bad "build-wasm.sh could not build jumptable_cold.wasm"
fi
if [ -f "$BUILD/jumptable_cold.ll" ] && command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$BUILD/jumptable_cold.ll" \
            2>"$BUILD/jumptable_cold.verify"; then
        ok "LLVM verifier accepts jumptable_cold.ll"
    else
        cat "$BUILD/jumptable_cold.verify"
        bad "jumptable_cold.ll does not verify"
    fi
fi
jt_cold_direct="$BUILD/jumptable_cold.direct.wasm"
if lock ./"$BUILD/x64lang" "$FIXTURES/jumptable_cold_stripped" -o "$jt_cold_direct" \
        --backend=direct --stats >"$BUILD/jumptable_cold.d2.out" \
        2>"$BUILD/jumptable_cold.d2.err"; then
    ok "the direct backend emitted the stripped table: $(wc -c <"$jt_cold_direct") bytes"
    if lock "$NODE" tests/direct_host.mjs "$jt_cold_direct" --expect-exit 48 \
            >"$BUILD/jumptable_cold.direct.log" 2>&1; then
        ok "the direct module ran the cold case and exited 48"
    else
        cat "$BUILD/jumptable_cold.direct.log"
        bad "the direct module trapped on the cold table label (expected 48)"
    fi
else
    cat "$BUILD/jumptable_cold.d2.err"
    bad "the direct backend refused the stripped relative-32 table"
fi

# --- 8r3. oversized data sections: no whole-section scan ceiling ----------
# The old LF_MAX_DATA_SCAN = 16 MiB skipped every .rodata/.data section larger
# than that whole, which is why Chromium's 17.4 MB .rodata lost the rel32
# table at 0x20949e8 and trapped reason 4 at 0x892f845. The scanners now walk
# any section has_bytes() accepts in LF_DATA_SCAN_WINDOW windows. Pin the
# boundary (16 MiB - 1, 16 MiB, 17 MiB) and a pointer placed past 16 MiB.
say "big data sections: 16 MiB-1, 16 MiB and 17 MiB .rodata tables all seed"
for jt_big_spec in 16m1:ffffff 16m:1000000 17m:1100000; do
    jt_big_name=${jt_big_spec%%:*}
    jt_big_want=${jt_big_spec##*:}
    jt_big_elf="$FIXTURES/jumptable_big_$jt_big_name"
    jt_big_got=$(readelf -SW "$jt_big_elf" | awk '/ \.rodata / {
        for (i = 1; i <= NF; i++) if ($i == ".rodata") print $(i + 4) }')
    if [ "$jt_big_got" = "$jt_big_want" ]; then
        ok "jumptable_big_$jt_big_name .rodata is 0x$jt_big_got (boundary $jt_big_spec)"
    else
        bad "jumptable_big_$jt_big_name .rodata is 0x${jt_big_got:-?}, want 0x$jt_big_want"
    fi
    if lock ./"$BUILD/x64lang" "$jt_big_elf" \
            -o "$BUILD/jumptable_big_$jt_big_name.wasm" \
            --backend=direct --stats >"$BUILD/jumptable_big_$jt_big_name.out" \
            2>"$BUILD/jumptable_big_$jt_big_name.err"; then
        if lock "$NODE" tests/direct_host.mjs \
                "$BUILD/jumptable_big_$jt_big_name.wasm" --expect-exit 84 \
                >"$BUILD/jumptable_big_$jt_big_name.host.log" 2>&1; then
            ok "jumptable_big_$jt_big_name ran the table targets and exited 84"
        else
            cat "$BUILD/jumptable_big_$jt_big_name.host.log"
            bad "jumptable_big_$jt_big_name did not run the table (want exit 84)"
        fi
    else
        cat "$BUILD/jumptable_big_$jt_big_name.err"
        bad "the direct backend refused jumptable_big_$jt_big_name"
    fi
done
say "dataptr_big: an absolute pointer past 16 MiB of .data is still seeded"
for dp_big_name in dataptr_big dataptr_big_stripped; do
    dp_big_elf="$FIXTURES/$dp_big_name"
    dp_big_got=$(readelf -SW "$dp_big_elf" | awk '/ \.data / {
        for (i = 1; i <= NF; i++) if ($i == ".data") print $(i + 4) }')
    if [ -n "$dp_big_got" ] && [ "$((16#$dp_big_got))" -gt 16777216 ]; then
        ok "$dp_big_name .data is 0x$dp_big_got (> 16 MiB)"
    else
        bad "$dp_big_name .data is 0x${dp_big_got:-?}, want > 0x1000000"
    fi
    if lock ./"$BUILD/x64lang" "$dp_big_elf" \
            -o "$BUILD/$dp_big_name.wasm" --backend=direct --stats \
            >"$BUILD/$dp_big_name.out" 2>"$BUILD/$dp_big_name.err"; then
        if lock "$NODE" tests/direct_host.mjs "$BUILD/$dp_big_name.wasm" \
                --expect-exit 37 >"$BUILD/$dp_big_name.host.log" 2>&1; then
            ok "$dp_big_name seeded the pointer past 16 MiB and exited 37"
        else
            cat "$BUILD/$dp_big_name.host.log"
            bad "$dp_big_name did not seed the pointer past 16 MiB (want exit 37)"
        fi
    else
        cat "$BUILD/$dp_big_name.err"
        bad "the direct backend refused $dp_big_name"
    fi
done

# --- 9. unsupported input is refused, with an address ---------------------
say "badop: an opcode outside the subset must be a hard error"
start_addr=$(nm "$FIXTURES/badop" | awk '$3=="_start"{print $1}')
if [ -n "${start_addr:-}" ]; then
    padded=$(printf '%016x' "0x$start_addr")
    if lock ./"$BUILD/x64lang" --backend=ir "$FIXTURES/badop" -o "$BUILD/badop.ll" \
            2>"$BUILD/badop.err"; then
        bad "x64lang accepted an unsupported opcode"
    else
        if grep -q "unsupported opcode at 0x$padded" "$BUILD/badop.err"; then
            ok "refused with the guest address 0x$padded: $(cat "$BUILD/badop.err")"
        else
            bad "error message does not name 0x$padded: $(cat "$BUILD/badop.err")"
        fi
    fi
    if [ -f "$BUILD/badop.ll" ]; then
        bad "a failed lift left $BUILD/badop.ll behind"
    else
        ok "a failed lift wrote no .ll"
    fi
else
    bad "cannot read _start from the badop fixture"
fi

# --- 10. the M1 instruction differential ---------------------------------
say "insns: the instruction differential (tests/insns.sh)"
if lock ./tests/insns.sh >"$BUILD/insns.log" 2>&1; then
    if grep -q '^PASS: insns differential$' "$BUILD/insns.log"; then
        count=$(grep -c '^ok:' "$BUILD/insns.log")
        ok "tests/insns.sh: PASS: insns differential ($count ok lines)"
    else
        bad "tests/insns.sh exited 0 without its PASS line"
    fi
else
    tail -30 "$BUILD/insns.log"
    bad "tests/insns.sh failed"
fi

# --- 10b. the wasm ALU / lazy-flags differential --------------------------
say "wasm: the ALU and flag differential (tests/alu.sh)"
if lock ./tests/alu.sh >"$BUILD/alu.log" 2>&1; then
    if grep -q '^PASS: alu differential$' "$BUILD/alu.log"; then
        count=$(grep -c '^ok:' "$BUILD/alu.log")
        ok "tests/alu.sh: PASS: alu differential ($count ok lines)"
    else
        bad "tests/alu.sh exited 0 without its PASS line"
    fi
else
    tail -30 "$BUILD/alu.log"
    bad "tests/alu.sh failed"
fi

# --- 11. determinism: two builds must be byte-identical -------------------
say "determinism: the same input must produce byte-identical wasm"
mkdir -p "$BUILD/det"
for w in hello multi; do
    a="$BUILD/det/$w-a.wasm"
    b="$BUILD/det/$w-b.wasm"
    if lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$a" >"$BUILD/det/$w-a.log" 2>&1 \
            && lock ./scripts/build-wasm.sh "$FIXTURES/$w" "$b" >"$BUILD/det/$w-b.log" 2>&1; then
        if cmp -s "$a" "$b"; then
            ok "$w: two builds into different paths are byte-identical"
        else
            bad "$w: two builds into different paths differ"
        fi
        sha_a=$(sha256sum "$a" | awk '{print $1}')
        sha_b=$(sha256sum "$b" | awk '{print $1}')
        if [ "$sha_a" = "$sha_b" ]; then
            ok "$w: sha256 is $sha_a on both builds"
        else
            bad "$w: sha256 differs: $sha_a vs $sha_b"
        fi
        for f in "$a" "$b"; do
            recorded=$(awk 'NR==1 {print $1}' "$f.sha256" 2>/dev/null)
            actual=$(sha256sum "$f" | awk '{print $1}')
            if [ "$recorded" = "$actual" ]; then
                ok "$(basename "$f").sha256 records the artifact's sha256"
            else
                bad "$(basename "$f").sha256 records [$recorded], want [$actual]"
            fi
        done
    else
        bad "cannot build $w.wasm twice"
    fi
done

# --- 12. the old test-only runtime must not linger -----------------------
say "the M0 test-only runtime is gone"
for gone in tests/runtime tests/run_wasm.mjs; do
    if [ -e "$gone" ]; then
        bad "$gone still exists"
    else
        ok "$gone is deleted"
    fi
done
# Nothing in the code or test tree may reference the removed files. docs/,
# README.md and TODO.md are M1-8's remit and are reported, not failed; this
# script names the removed files in the checks above, so its own lines are not
# counted either.
stale=$(grep -RIn -e 'wasm_shim' -e 'tests/runtime/' -e 'run_wasm\.mjs' \
    --exclude-dir=.git --exclude-dir=build . 2>/dev/null \
    | grep -v '^\./tests/run\.sh:' \
    | grep -v '^\./docs/' | grep -v '^\./README\.md:' | grep -v '^\./TODO\.md:' \
    || true)
doc_refs=$(grep -RIn -e 'wasm_shim' -e 'tests/runtime/' -e 'run_wasm\.mjs' \
    docs README.md TODO.md 2>/dev/null | wc -l)
if [ -z "$stale" ]; then
    ok "no code or test file references the removed runtime"
    ok "$doc_refs documentation mention(s) remain for M1-8 to update"
else
    bad "stale references to the removed runtime:"
    printf '%s\n' "$stale"
fi

# ===========================================================================
# M2 legs (docs/m2-design.md §11.3/§11.4). The M1 legs above are unchanged;
# every new failure also sets FAILED=1, so M2 cannot pass while M1 is red.
#
#   L2   fixtures + readelf self-checks
#   L3   main_add --lib libadd.so lifted twice: cmp + --stats modules=2
#   L4   the cross-module call shape (call @x64_m1_*_add(ptr %st))
#   L5   main_add: native / lifted-native / wasm32 all exit 42
#   L6   indirect: --lift-all, @__x64_call with two cases, three-way 42
#   L7   dlopen: --lib libadd.so, dlsym, dlclose, three-way 42
#   L8   smc_ok: --lift-all, data-driven dispatch, three-way 42
#   L9   smc_trap: a text write traps with the SMC diagnostic (no native run)
#   L10  badcall: an unknown indirect target traps with reason 4 (no native run)
#   L11  main_add without --lib: DT_NEEDED 'libadd.so' and no .ll
#   L12  main_add --lib libundef.so: module, symbol, GLOB_DAT and offset
#   L12b libtls.so: TLS is not supported in M2 (skip if no TLS relocation)
#   L12c libpacked.so: DT_RELR decoded + reloc count (skip if no DT_RELR)
#   L12d two --lib inputs with one SONAME: two inputs claim SONAME
#   L13  two wasm builds of one M2 target: byte-identical sha256
#   L14  --version, --stats keys, --dump-symbols module prefixes
# ===========================================================================

# --- M2 L2: fixtures and their readelf self-checks -------------------------
say "M2 L2: build the M2 fixtures and self-check them with readelf"
M2FIX="$FIXTURES/m2"
M2OUT="$BUILD/m2"
lock rm -rf "$M2FIX" "$M2OUT"
lock mkdir -p "$M2FIX" "$M2OUT"
if ! command -v "$GCC" >/dev/null; then
    echo "missing gcc: the M2 fixtures need a host C compiler" >&2
    exit 1
fi

# The DSO and main-program command lines from docs/m2-design.md §11.2. The
# main flags keep dlopen/dlsym/dlclose undefined for the runtime trampolines
# and make $ORIGIN (expanded by the loader, not by this shell) find libadd.so.
M2_DSO_FLAGS="-shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs"
M2_MAIN_FLAGS="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,--unresolved-symbols=ignore-all"
M2_MAIN_FLAGS="$M2_MAIN_FLAGS -Wl,-rpath,\$ORIGIN -L$M2FIX"

# m2_gcc_try <output> <source> <flags before the source> <flags after it>.
# The after-source flags keep --as-needed from dropping libadd.so in main_add
# and keep the input code relocations alive under --emit-relocs.
m2_gcc_try() {
    lock "$GCC" $3 "tests/fixtures/m2/$2" $4 -o "$1"
}
m2_gcc() {
    if m2_gcc_try "$M2FIX/$1" "$2" "$3" "$4"; then
        ok "built $M2FIX/$1"
        return 0
    fi
    bad "cannot build the $2 fixture"
    return 1
}

m2_gcc libadd.so libadd.c "$M2_DSO_FLAGS" "-Wl,-soname,libadd.so" || true
m2_gcc main_add main_add.c "$M2_MAIN_FLAGS" "-Wl,--emit-relocs -ladd" || true
m2_gcc indirect indirect.c "$M2_MAIN_FLAGS" "-Wl,--emit-relocs" || true
m2_gcc dlopen dlopen.c "$M2_MAIN_FLAGS" "-Wl,-E -Wl,--emit-relocs" || true
m2_gcc smc_ok smc_ok.c "$M2_MAIN_FLAGS" "" || true
m2_gcc smc_trap smc_trap.c "$M2_MAIN_FLAGS" "" || true
m2_gcc badcall badcall.c "$M2_MAIN_FLAGS" "" || true
m2_gcc libundef.so libundef.c "$M2_DSO_FLAGS" "" || true
# The dynamic-IFUNC pair (M2 L12e): a DSO that *exports* an STT_GNU_IFUNC -- the
# shape glibc's libc.so.6 uses for memset/memcpy/strcmp -- reached from the
# executable both as `call ifunc_add@plt` (R_X86_64_JUMP_SLOT) and as a function
# pointer initialised from the same symbol (R_X86_64_GLOB_DAT in .data.rel.ro).
m2_gcc libif.so libif.c "$M2_DSO_FLAGS" "-Wl,-soname,libif.so" || true
m2_gcc main_if main_if.c "$M2_MAIN_FLAGS" "-Wl,--emit-relocs -lif" || true

# The optional negative fixtures: a build failure only skips that one leg.
m2_have_libtls=0
if m2_gcc_try "$M2FIX/libtls.so" libtls.c "$M2_DSO_FLAGS" \
        "-fPIC -ftls-model=initial-exec"; then
    ok "built $M2FIX/libtls.so"
    m2_have_libtls=1
    # The reader half of the pair: it needs libtls.so to link because -ltls is
    # searched in $M2FIX, so it is built after the library, and its absence only
    # skips L12b rather than failing the run.
    if m2_gcc_try "$M2FIX/main_tls" main_tls.c "$M2_MAIN_FLAGS" "-ltls"; then
        ok "built $M2FIX/main_tls"
    else
        skip "main_tls: this toolchain cannot link against the TLS fixture"
    fi
else
    skip "libtls.so: this toolchain cannot build the TLS fixture"
fi
m2_have_libpacked=0
if m2_gcc_try "$M2FIX/libpacked.so" libpacked.c "-shared -fPIC -O1" ""; then
    ok "built $M2FIX/libpacked.so"
    m2_have_libpacked=1
else
    skip "libpacked.so: this toolchain cannot build the packed-reloc fixture"
fi

# Every other leg assumes these eight files; fail once here instead of letting
# the later commands report an empty fixture in their own words.
m2_present=0
for m2_f in libadd.so main_add indirect dlopen smc_ok smc_trap badcall \
        libundef.so; do
    if [ -f "$M2FIX/$m2_f" ]; then
        m2_present=$((m2_present + 1))
    else
        bad "missing the M2 fixture $M2FIX/$m2_f"
    fi
done
if [ "$m2_present" -eq 8 ]; then
    ok "the 8 required M2 fixtures exist"
fi

# readelf_has <file> <readelf option> <extended regex>: consume readelf's whole
# output first so grep -q cannot SIGPIPE it under pipefail.
readelf_has() {
    local dump
    dump=$(readelf "$2" "$1" 2>/dev/null) || return 1
    printf '%s\n' "$dump" | grep -qE "$3"
}
m2_readelf_check() {
    if readelf_has "$M2FIX/$1" "$2" "$3"; then
        ok "readelf $2 $1: $4"
    else
        bad "readelf $2 $1 is missing $4"
    fi
}
m2_readelf_check main_add -d 'NEEDED.*libadd\.so' "DT_NEEDED libadd.so"
m2_readelf_check main_add -rW 'R_X86_64_PLT32.* add' "R_X86_64_PLT32 against add"
m2_readelf_check indirect -rW 'R_X86_64_(GLOB_DAT|64)' \
    "GLOB_DAT/64 for the function pointer"
m2_readelf_check libadd.so -d 'SONAME.*libadd\.so' "SONAME libadd.so"
m2_readelf_check libundef.so -rW 'GLOB_DAT.*undefined_here' \
    "GLOB_DAT for undefined_here"
m2_readelf_check dlopen -sW 'UND (dlopen|dlsym|dlclose)' \
    "undefined dlopen/dlsym/dlclose (the runtime trampolines bind them)"

# --- shared M2 helpers -----------------------------------------------------
m2_lift() { lock ./"$BUILD/x64lang" --backend=ir "$@"; }

# m2_run <executable> <tag>: save the native run's stdout and stderr and set
# m2_rc to the shell status (the exit code, or 128 + signal for a signal).
m2_rc=0
m2_run() {
    m2_rc=0
    lock "$1" >"$2.out" 2>"$2.err" || m2_rc=$?
}

# m2_wasm_run <wasm> <tag> <want-exit> <want-out> [extra run_host.mjs flags]
m2_wasm_run() {
    local wasm=$1 tag=$2 want=$3 want_out=$4
    shift 4
    if lock "$NODE" tests/run_host.mjs "$wasm" --expect-exit "$want" \
            --expect-out "$want_out" --save-out "$tag.out" --save-err "$tag.err" \
            "$@" >"$tag.host.log" 2>&1; then
        ok "wasm32 $(basename "$wasm"): exit $want and $(basename "$want_out") stdout"
        return 0
    fi
    cat "$tag.host.log"
    bad "wasm32 $(basename "$wasm"): expected exit $want / $(basename "$want_out")"
    return 1
}

# m2_build_target <native|wasm> <input> <output> [lift flags...]
m2_build_target() {
    local kind=$1 input=$2 output=$3
    shift 3
    local extra=""
    if [ "$kind" = native ]; then
        extra=--native
    fi
    if lock ./scripts/build-wasm.sh $extra "$input" "$output" "$@" \
            >"$output.log" 2>&1; then
        ok "build-wasm.sh $kind linked $(basename "$output")"
        return 0
    fi
    cat "$output.log"
    bad "build-wasm.sh $kind failed on $(basename "$input")"
    return 1
}

# --- M2 L3: a deterministic multi-module lift ------------------------------
say "M2 L3: two lifts of main_add are byte-identical and stats say modules=2"
m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    -o "$M2OUT/main_add-a.ll" --stats 2>"$M2OUT/main_add-a.stats"
m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    -o "$M2OUT/main_add-b.ll" --stats 2>"$M2OUT/main_add-b.stats"
if [ -s "$M2OUT/main_add-a.ll" ] && [ -s "$M2OUT/main_add-b.ll" ]; then
    ok "lifted main_add --lib libadd.so twice"
else
    bad "x64lang failed on main_add --lib libadd.so"
fi
if cmp -s "$M2OUT/main_add-a.ll" "$M2OUT/main_add-b.ll"; then
    ok "the two main_add .ll builds are byte-identical"
else
    bad "two main_add lifts into different paths differ"
fi
m2_stats=$(grep -E '^x64lang: stats ' "$M2OUT/main_add-a.stats" | tail -1)
m2_modules=$(printf '%s\n' "$m2_stats" | sed -n 's/.*modules=\([0-9]*\).*/\1/p')
m2_relocs=$(printf '%s\n' "$m2_stats" | sed -n 's/.*relocs=\([0-9]*\).*/\1/p')
m2_exports=$(printf '%s\n' "$m2_stats" | sed -n 's/.*exports=\([0-9]*\).*/\1/p')
m2_dispatcher=$(printf '%s\n' "$m2_stats" | sed -n 's/.*dispatcher=\([0-9]*\).*/\1/p')
if [ "${m2_modules:-0}" -eq 2 ] && [ "${m2_relocs:-0}" -gt 0 ] \
        && [ "${m2_exports:-0}" -gt 0 ] && [ "${m2_dispatcher:-0}" -gt 0 ]; then
    ok "main_add stats: $m2_stats"
else
    bad "main_add stats are not modules=2 with non-zero relocs/exports: \
${m2_stats:-<missing>}"
fi
if command -v opt >/dev/null; then
    if lock opt -passes=verify -disable-output "$M2OUT/main_add-a.ll" \
            2>"$M2OUT/main_add-verify.log"; then
        ok "opt -passes=verify accepts the multi-module main_add.ll"
    else
        cat "$M2OUT/main_add-verify.log"
        bad "the multi-module main_add.ll does not verify"
    fi
else
    skip "opt is not installed: cannot verify the multi-module .ll"
fi

# --- M2 L4: the cross-module call shape ------------------------------------
say "M2 L4: the multi-module IR calls libadd.so's add through the M2 shape"
m2_calls=$(grep -cE 'call void @x64_m1_.*_add\(ptr %st\)' \
    "$M2OUT/main_add-a.ll" 2>/dev/null || true)
if [ "${m2_calls:-0}" -ge 1 ]; then
    ok "the IR has $m2_calls cross-module call(s): \
call void @x64_m1_*_add(ptr %st)"
else
    bad "the IR has no 'call void @x64_m1_*_add(ptr %st)'"
fi

# --- M2 L5: main_add, three ways -------------------------------------------
say "M2 L5: main_add runs natively, lifted natively and on wasm32"
m2_want=$(cat "$EXPECTED/m2/main_add.exit")
m2_run "$M2FIX/main_add" "$M2OUT/main_add.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/main_add.gcc.out" "$EXPECTED/empty.out"; then
    ok "native main_add: exit $m2_rc and empty stdout"
else
    bad "native main_add: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2FIX/main_add" "$M2OUT/main_add.native" \
        --lib "$M2FIX/libadd.so" && [ -x "$M2OUT/main_add.native" ]; then
    m2_run "$M2OUT/main_add.native" "$M2OUT/main_add.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/main_add.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native main_add: exit $m2_rc and empty stdout"
    else
        bad "lifted-native main_add: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2FIX/main_add" "$M2OUT/main_add.wasm" \
        --lib "$M2FIX/libadd.so"; then
    m2_wasm_run "$M2OUT/main_add.wasm" "$M2OUT/main_add.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L6: indirect calls through @__x64_call -----------------------------
say "M2 L6: indirect calls dispatch to a lifted function"
if m2_lift "$M2FIX/indirect" --lift-all -o "$M2OUT/indirect.ll" --stats \
        2>"$M2OUT/indirect.stats" && [ -s "$M2OUT/indirect.ll" ]; then
    ok "lifted indirect with --lift-all"
else
    bad "x64lang failed on indirect --lift-all: $(tail -1 "$M2OUT/indirect.stats")"
fi
if grep -q '@__x64_call' "$M2OUT/indirect.ll" 2>/dev/null; then
    ok "the indirect IR defines @__x64_call"
else
    bad "the indirect IR has no @__x64_call"
fi
m2_cases=$(awk '
    /^@x64_dispatch_addr = private constant \[/ { tab = 1; next }
    tab && /^\]/ { exit }
    tab && /^    i64 [0-9]+,?$/ { n++ }
    END { print n + 0 }' "$M2OUT/indirect.ll" 2>/dev/null || true)
if [ "${m2_cases:-0}" -ge 2 ]; then
    ok "the dispatcher has $m2_cases indirect-call case(s)"
else
    bad "the dispatcher has ${m2_cases:-0} case(s), want at least 2"
fi
m2_want=$(cat "$EXPECTED/m2/indirect.exit")
m2_run "$M2FIX/indirect" "$M2OUT/indirect.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/indirect.gcc.out" "$EXPECTED/empty.out"; then
    ok "native indirect: exit $m2_rc and empty stdout"
else
    bad "native indirect: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2OUT/indirect.ll" "$M2OUT/indirect.native" \
        && [ -x "$M2OUT/indirect.native" ]; then
    m2_run "$M2OUT/indirect.native" "$M2OUT/indirect.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/indirect.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native indirect: exit $m2_rc and empty stdout"
    else
        bad "lifted-native indirect: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2OUT/indirect.ll" "$M2OUT/indirect.wasm"; then
    m2_wasm_run "$M2OUT/indirect.wasm" "$M2OUT/indirect.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L7: dlopen / dlsym / dlclose through the runtime -------------------
say "M2 L7: dlopen/dlsym/dlclose resolve the preloaded libadd.so"
m2_want=$(cat "$EXPECTED/m2/dlopen.exit")
m2_run "$M2FIX/dlopen" "$M2OUT/dlopen.gcc"
if [ "$m2_rc" -eq "$m2_want" ]; then
    ok "native dlopen: exit $m2_rc and empty stdout"
else
    # The fixture keeps dl* undefined (the runtime binds them); the host
    # loader cannot, so there is no honest native reference for this leg.
    skip "dlopen has no native reference on this host (status $m2_rc: \
$(head -1 "$M2OUT/dlopen.gcc.err"))"
fi
if m2_build_target native "$M2FIX/dlopen" "$M2OUT/dlopen.native" \
        --lib "$M2FIX/libadd.so" && [ -x "$M2OUT/dlopen.native" ]; then
    m2_run "$M2OUT/dlopen.native" "$M2OUT/dlopen.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/dlopen.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native dlopen: exit $m2_rc and empty stdout"
    else
        bad "lifted-native dlopen: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2FIX/dlopen" "$M2OUT/dlopen.wasm" \
        --lib "$M2FIX/libadd.so"; then
    m2_wasm_run "$M2OUT/dlopen.wasm" "$M2OUT/dlopen.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L8: data-driven dispatch (the supported half of SMC) --------------
say "M2 L8: smc_ok rewrites a function pointer table and dispatches"
if m2_lift "$M2FIX/smc_ok" --lift-all -o "$M2OUT/smc_ok.ll" --stats \
        2>"$M2OUT/smc_ok.stats" && [ -s "$M2OUT/smc_ok.ll" ]; then
    ok "lifted smc_ok with --lift-all"
else
    bad "x64lang failed on smc_ok --lift-all: $(tail -1 "$M2OUT/smc_ok.stats")"
fi
m2_want=$(cat "$EXPECTED/m2/smc_ok.exit")
m2_run "$M2FIX/smc_ok" "$M2OUT/smc_ok.gcc"
if [ "$m2_rc" -eq "$m2_want" ] \
        && cmp -s "$M2OUT/smc_ok.gcc.out" "$EXPECTED/empty.out"; then
    ok "native smc_ok: exit $m2_rc and empty stdout"
else
    bad "native smc_ok: exit $m2_rc (want $m2_want) or non-empty stdout"
fi
if m2_build_target native "$M2OUT/smc_ok.ll" "$M2OUT/smc_ok.native" \
        && [ -x "$M2OUT/smc_ok.native" ]; then
    m2_run "$M2OUT/smc_ok.native" "$M2OUT/smc_ok.native"
    if [ "$m2_rc" -eq "$m2_want" ] \
            && cmp -s "$M2OUT/smc_ok.native.out" "$EXPECTED/empty.out"; then
        ok "lifted-native smc_ok: exit $m2_rc and empty stdout"
    else
        bad "lifted-native smc_ok: exit $m2_rc (want $m2_want) or bad stdout"
    fi
fi
if m2_build_target wasm "$M2OUT/smc_ok.ll" "$M2OUT/smc_ok.wasm"; then
    m2_wasm_run "$M2OUT/smc_ok.wasm" "$M2OUT/smc_ok.wasm" \
        "$m2_want" "$EXPECTED/empty.out"
fi

# --- M2 L9: a text write is the SMC diagnostic, not a native signal -------
say "M2 L9: a self-modifying write traps with the SMC diagnostic"
if m2_lift "$M2FIX/smc_trap" -o "$M2OUT/smc_trap.ll" --stats \
        2>"$M2OUT/smc_trap.stats" && [ -s "$M2OUT/smc_trap.ll" ]; then
    ok "lifted smc_trap"
else
    bad "x64lang failed on smc_trap: $(tail -1 "$M2OUT/smc_trap.stats")"
fi
if m2_build_target native "$M2OUT/smc_trap.ll" "$M2OUT/smc_trap.native" \
        && [ -x "$M2OUT/smc_trap.native" ]; then
    m2_run "$M2OUT/smc_trap.native" "$M2OUT/smc_trap.native"
    if [ "$m2_rc" -eq 132 ] \
            && grep -q 'self-modifying code at 0x' "$M2OUT/smc_trap.native.err"; then
        ok "lifted-native smc_trap: exit $m2_rc and \
$(head -1 "$M2OUT/smc_trap.native.err")"
    else
        bad "lifted-native smc_trap: exit $m2_rc (want 132) or no SMC diagnostic: \
$(head -1 "$M2OUT/smc_trap.native.err")"
    fi
fi
if m2_build_target wasm "$M2OUT/smc_trap.ll" "$M2OUT/smc_trap.wasm"; then
    m2_wasm_run "$M2OUT/smc_trap.wasm" "$M2OUT/smc_trap.wasm" 132 \
        "$EXPECTED/empty.out" --expect-err-regex 'self-modifying code at 0x'
    if [ -s "$M2OUT/smc_trap.wasm.err" ]; then
        ok "wasm32 smc_trap diagnostic: $(head -1 "$M2OUT/smc_trap.wasm.err")"
    fi
fi

# --- M2 L10: an unknown indirect target is reason 4 ------------------------
say "M2 L10: an unknown indirect target traps with reason 4"
m2_run "$M2FIX/badcall" "$M2OUT/badcall.gcc"
ok "native badcall status $m2_rc (SIGSEGV; not a lifted reference)"
if m2_lift "$M2FIX/badcall" -o "$M2OUT/badcall.ll" --stats \
        2>"$M2OUT/badcall.stats" && [ -s "$M2OUT/badcall.ll" ]; then
    ok "lifted badcall"
else
    bad "x64lang failed on badcall: $(tail -1 "$M2OUT/badcall.stats")"
fi
if m2_build_target native "$M2OUT/badcall.ll" "$M2OUT/badcall.native" \
        && [ -x "$M2OUT/badcall.native" ]; then
    m2_run "$M2OUT/badcall.native" "$M2OUT/badcall.native"
    if [ "$m2_rc" -eq 132 ] \
            && grep -qE 'guest trap at 0x[0-9a-f]+ reason 4' \
                "$M2OUT/badcall.native.err"; then
        ok "lifted-native badcall: exit $m2_rc and \
$(head -1 "$M2OUT/badcall.native.err")"
    else
        bad "lifted-native badcall: exit $m2_rc (want 132) or no 'reason 4': \
$(head -1 "$M2OUT/badcall.native.err")"
    fi
fi
if m2_build_target wasm "$M2OUT/badcall.ll" "$M2OUT/badcall.wasm"; then
    m2_wasm_run "$M2OUT/badcall.wasm" "$M2OUT/badcall.wasm" 132 \
        "$EXPECTED/empty.out" --expect-err-regex 'guest trap at 0x[0-9a-f]+ reason 4'
    if [ -s "$M2OUT/badcall.wasm.err" ]; then
        ok "wasm32 badcall diagnostic: $(head -1 "$M2OUT/badcall.wasm.err")"
    fi
fi

# --- M2 L11: a missing DT_NEEDED is a lift-time error ----------------------
say "M2 L11: main_add without --lib reports its missing DT_NEEDED"
m2_iso="$M2OUT/isolated"
lock rm -rf "$m2_iso"
lock mkdir -p "$m2_iso"
cp "$M2FIX/main_add" "$m2_iso/main_add"
rm -f "$m2_iso/main_add.ll"
# The copy lives in a fresh empty directory: the §2.3 $ORIGIN/module-dir
# fallback would otherwise find the co-located libadd.so in build/fixtures/m2.
if m2_lift "$m2_iso/main_add" -o "$m2_iso/main_add.ll" 2>"$m2_iso/main_add.err"; then
    bad "x64lang accepted main_add without its DT_NEEDED libadd.so"
else
    if grep -q "DT_NEEDED 'libadd.so'" "$m2_iso/main_add.err"; then
        ok "refused: $(cat "$m2_iso/main_add.err")"
    else
        bad "the missing-DT_NEEDED error does not name libadd.so: \
$(cat "$m2_iso/main_add.err")"
    fi
    if [ -e "$m2_iso/main_add.ll" ]; then
        bad "a failed lift left $m2_iso/main_add.ll behind"
    else
        ok "the failed lift wrote no .ll"
    fi
fi

# --- M2 L12: an undefined symbol names module, symbol, type and offset ----
say "M2 L12: main_add --lib libundef.so reports the undefined GLOB_DAT"
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libundef.so" \
        --lib "$M2FIX/libadd.so" -o "$M2OUT/libundef.ll" 2>"$M2OUT/libundef.err"; then
    bad "x64lang accepted libundef.so's undefined_here reference"
else
    ok "refused: $(cat "$M2OUT/libundef.err")"
    for m2_need in 'libundef\.so' 'undefined_here' 'GLOB_DAT' '0x[0-9a-f]{16}'; do
        if grep -qE "$m2_need" "$M2OUT/libundef.err"; then
            ok "the libundef error contains /$m2_need/"
        else
            bad "the libundef error does not contain /$m2_need/"
        fi
    done
    if [ -e "$M2OUT/libundef.ll" ]; then
        bad "a failed libundef lift left $M2OUT/libundef.ll behind"
    else
        ok "the failed libundef lift wrote no .ll"
    fi
fi

# --- M2 L12b: static TLS is laid out at lift time -------------------------
# The DSO carries one R_X86_64_TPOFF64 against tls_var with the initial-exec
# model, which the linker resolves to `S_tls + A - TP` and the lifter points the
# main context's %fs at the thread pointer (docs/m2-design.md §13). The pair is
# the whole TLS contract: 7 is the .tdata byte @x64_load_tls copies into the
# block, 9 is a store that has to land in the same block.
say "M2 L12b: a TLS DSO's __thread variable reads and writes through %fs"
if [ "$m2_have_libtls" -eq 1 ] && [ -f "$M2FIX/main_tls" ] \
        && readelf_has "$M2FIX/libtls.so" -rW 'R_X86_64_TPOFF64'; then
    m2_run "$M2FIX/main_tls" "$M2OUT/main_tls.gcc"
    if [ "$m2_rc" -eq 0 ] \
            && cmp -s "$M2OUT/main_tls.gcc.out" "$EXPECTED/empty.out"; then
        ok "native main_tls: exit 0 after 7 -> 9 -> 7 and 9"
    else
        bad "native main_tls: exit $m2_rc (want 0) or non-empty stdout"
    fi
    if m2_lift "$M2FIX/main_tls" --lib "$M2FIX/libtls.so" \
            -o "$M2OUT/libtls.ll" 2>"$M2OUT/libtls.err"; then
        ok "lifted main_tls --lib libtls.so"
        if grep -qE '^@x64_mod_tls_count = global i64 1,' "$M2OUT/libtls.ll" \
                && grep -q 'call void @x64_load_tls()' "$M2OUT/libtls.ll" \
                && grep -q 'call void @x64_tls_setup(ptr %st)' "$M2OUT/libtls.ll"; then
            ok "the IR lays out one TLS block, copies it and sets %fs"
        else
            bad "the IR is missing the TLS layout, the copy or the %fs setup"
        fi
        # Variant II: the block sits below the thread pointer, so the offset the
        # GOT word holds is negative (all-ones prefix) rather than a small
        # positive number.
        if grep -qE '^@x64_reloc_value = private constant \[[0-9]+ x i64\] \[[^]]*18446744073709551[0-9]{3}' \
                "$M2OUT/libtls.ll"; then
            ok "the TPOFF64 slot holds a negative offset from TP"
        else
            bad "the TPOFF64 slot does not hold a negative offset from TP"
        fi
        if m2_build_target native "$M2FIX/main_tls" "$M2OUT/main_tls.native" \
                --lib "$M2FIX/libtls.so"; then
            m2_run "$M2OUT/main_tls.native" "$M2OUT/main_tls.native"
            if [ "$m2_rc" -eq 0 ]; then
                ok "lifted-native main_tls: exit 0"
            else
                bad "lifted-native main_tls: exit $m2_rc (want 0)"
            fi
        fi
        if m2_build_target wasm "$M2FIX/main_tls" "$M2OUT/main_tls.wasm" \
                --lib "$M2FIX/libtls.so"; then
            m2_wasm_run "$M2OUT/main_tls.wasm" "$M2OUT/main_tls.wasm" 0 \
                "$EXPECTED/empty.out"
        fi
    else
        bad "x64lang refused libtls.so: $(cat "$M2OUT/libtls.err")"
    fi
else
    skip "libtls.so: this toolchain emitted no TLS relocation"
fi

# --- M2 L12c: a DT_RELR table is decoded, if the toolchain can emit it ----
say "M2 L12c: a packed-relative table is decoded into RELATIVE relocations"

# readelf_words <file> <section>: readelf's "<n> entries" count for one
# relocation section, 0 when the section is absent. Section-content
# relocations (.rela.text, .rela.eh_frame) are not DT_RELA/DT_JMPREL inputs
# and are deliberately not counted.
readelf_words() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk -v want="$2" '
        $1 == "Relocation" && $2 == "section" {
            n = 0
            for (i = 1; i <= NF; i++)
                if ($i ~ /^entr(y|ies):$/) n = $(i - 1)
            if (index($3, want) > 0) total += n
        }
        END { printf "%d", total }'
}

# rela_words <file>: the relocations x64lang reads from a module's DT_RELA
# (.rela.dyn) and DT_JMPREL (.rela.plt) tables.
rela_words() {
    printf '%d' $(( $(readelf_words "$1" .rela.dyn) \
        + $(readelf_words "$1" .rela.plt) ))
}

# relr_words <file>: the slots a DT_RELR bitmap decodes to, which readelf
# prints as "  <n> offsets" right below the .relr.dyn table. Prints nothing
# when this binutils does not decode RELR at all.
relr_words() {
    LC_ALL=C readelf -rW "$1" 2>/dev/null | awk '
        /\.relr\.dyn/ { inrelr = 1; next }
        /^Relocation section/ { inrelr = 0; next }
        inrelr && $2 == "offsets" { printf "%d", $1; exit }'
}

# relr_patch <src> <dst> <word>: copy a packed module and overwrite its first
# DT_RELR table word with <word> (a shell arithmetic constant such as
# 0xffffffffffffffff), little-endian. The .relr.dyn file offset comes from
# readelf -SW, so the patch carries no hardcoded layout.
relr_patch() {
    lock cp "$1" "$2" || return 1
    m2_off=$(LC_ALL=C readelf -SW "$2" 2>/dev/null | awk '
        { for (i = 1; i <= NF; i++)
              if ($i == ".relr.dyn") { printf "0x%s", $(i + 3); exit } }')
    [ -n "$m2_off" ] || return 1
    m2_bytes=""
    m2_word=$3
    m2_i=0
    while [ "$m2_i" -lt 8 ]; do
        m2_bytes="$m2_bytes\\$(printf '%03o' $((m2_word & 255)))"
        m2_word=$((m2_word >> 8))
        m2_i=$((m2_i + 1))
    done
    printf '%b' "$m2_bytes" \
        | dd of="$2" bs=1 seek=$((m2_off)) conv=notrunc status=none
}

m2_packed=""
if [ "$m2_have_libpacked" -eq 1 ] \
        && readelf_has "$M2FIX/libpacked.so" -d 'RELR'; then
    m2_packed="$M2FIX/libpacked.so"
else
    # The §11.2 build deliberately omits -z pack-relative-relocs, and this
    # binutils keeps a plain .rela.dyn for it. Build the packing variant with
    # the explicit flag so the leg is live wherever the toolchain supports
    # DT_RELR; one that cannot emit it skips instead of failing. The SONAME is
    # pinned so main_packed's DT_NEEDED names the module under test.
    if m2_gcc_try "$M2OUT/libpacked-relr.so" libpacked.c \
            "-shared -fPIC -O1 -Wl,-z,pack-relative-relocs -Wl,-soname,libpacked-relr.so" "" \
            >"$M2OUT/libpacked-probe.log" 2>&1 \
            && readelf_has "$M2OUT/libpacked-relr.so" -d 'RELR'; then
        m2_packed="$M2OUT/libpacked-relr.so"
        ok "built libpacked.c with -z pack-relative-relocs: DT_RELR present"
    fi
fi
m2_packed_ok=0
if [ -n "$m2_packed" ]; then
    if m2_gcc_try "$M2OUT/main_packed" main_packed.c "$M2_MAIN_FLAGS" \
            "$m2_packed" >"$M2OUT/main_packed-gcc.log" 2>&1; then
        m2_packed_ok=1
        ok "built main_packed: a PIE whose DT_NEEDED needs $(basename "$m2_packed")"
    else
        bad "cannot build main_packed against $m2_packed"
        sed -n '1,5p' "$M2OUT/main_packed-gcc.log"
    fi
else
    skip "libpacked.so: this toolchain emitted no DT_RELR"
fi
if [ "$m2_packed_ok" -eq 1 ]; then
    if m2_lift "$M2OUT/main_packed" --lib "$m2_packed" \
            -o "$M2OUT/libpacked.ll" --stats 2>"$M2OUT/libpacked.err"; then
        ok "accepted the DT_RELR module: $(grep -E '^x64lang: stats ' "$M2OUT/libpacked.err" | tail -1)"
    else
        bad "x64lang refused $m2_packed: $(cat "$M2OUT/libpacked.err")"
    fi
    if [ -s "$M2OUT/libpacked.ll" ]; then
        ok "the lift wrote $(wc -c <"$M2OUT/libpacked.ll" | tr -d ' ') bytes of IR"
    else
        bad "the accepted DT_RELR lift produced no IR"
    fi
    # The decoded total must equal readelf's own view of the two DT_RELA /
    # DT_JMPREL tables plus the slots the DT_RELR bitmap packs. A tool that
    # still dropped DT_RELR would report only the RELA rows.
    m2_relr_n=$(relr_words "$m2_packed")
    m2_rela_main=$(rela_words "$M2OUT/main_packed")
    m2_rela_lib=$(rela_words "$m2_packed")
    m2_relocs=$(grep -E '^x64lang: stats ' "$M2OUT/libpacked.err" | tail -1 \
        | sed -n 's/.* relocs=\([0-9][0-9]*\).*/\1/p')
    m2_want=$((m2_rela_main + m2_rela_lib + ${m2_relr_n:-0}))
    if [ -z "$m2_relr_n" ]; then
        bad "readelf did not decode $m2_packed's DT_RELR table, so relocs= is unchecked"
    elif [ "${m2_relocs:-none}" = "$m2_want" ]; then
        ok "relocs=$m2_relocs matches readelf: $m2_rela_main + $m2_rela_lib RELA rows plus $m2_relr_n DT_RELR slots"
    else
        bad "relocs=${m2_relocs:-none}, readelf gives $m2_want ($((m2_rela_main + m2_rela_lib)) RELA rows plus $m2_relr_n DT_RELR slots)"
    fi
    # The elf.c6 shape validation is still exercised against a real DT_RELR
    # image: a bitmap word before any address word (no base address exists)
    # and an address word outside the loadable image (no slot to relocate).
    m2_bad=$M2OUT/libpacked-bad
    lock mkdir -p "$m2_bad"
    m2_bad_so=$m2_bad/$(basename "$m2_packed")
    m2_neg() {   # <label> <first-table-word> <extended regex>
        if ! relr_patch "$m2_packed" "$m2_bad_so" "$2"; then
            bad "$1: cannot patch a copy of $(basename "$m2_packed")"
        elif m2_lift "$M2OUT/main_packed" --lib "$m2_bad_so" \
                -o "$m2_bad/$1.ll" 2>"$m2_bad/$1.err"; then
            bad "$1: x64lang accepted a malformed DT_RELR table"
        elif grep -Eq "$3" "$m2_bad/$1.err"; then
            ok "$1: refused: $(cat "$m2_bad/$1.err")"
        else
            bad "$1: the malformed-DT_RELR error is wrong: $(cat "$m2_bad/$1.err")"
        fi
    }
    m2_neg bitmap-first 0xffffffffffffffff 'DT_RELR starts with a bitmap word'
    m2_neg out-of-image 0x100000000 'DT_RELR slot is outside the loadable image'
fi

# --- M2 L12d: two --lib inputs claiming one SONAME -------------------------
say "M2 L12d: two --lib inputs may not claim the same SONAME"
m2_dup="$M2OUT/dup"
lock rm -rf "$m2_dup"
lock mkdir -p "$m2_dup"
cp "$M2FIX/libadd.so" "$m2_dup/libadd.so"
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
        --lib "$m2_dup/libadd.so" -o "$M2OUT/dup.ll" 2>"$M2OUT/dup.err"; then
    bad "x64lang accepted two inputs with the SONAME libadd.so"
else
    if grep -q 'two inputs claim SONAME' "$M2OUT/dup.err" \
            && grep -q "libadd\.so" "$M2OUT/dup.err"; then
        ok "refused: $(cat "$M2OUT/dup.err")"
    else
        bad "the duplicate-SONAME error is wrong: $(cat "$M2OUT/dup.err")"
    fi
fi

# --- M2 L12e: a DSO's STT_GNU_IFUNC is resolved by running its resolver -----
# The dynamic half of IFUNC. libc.so.6 exports memset/memcpy as STT_GNU_IFUNC, so
# every glibc-linked input used to stop here with "IFUNC is not supported in M2".
# An IFUNC symbol's st_value is a *resolver*, and the slot must end up holding the
# address that resolver returns -- so the lift must (a) keep the call indirect
# through the slot, (b) seed the resolver and the implementations its body names,
# and (c) run the resolver at startup (@x64_apply_ifuncs) instead of treating the
# resolver as the callee. All three are checked below, and the slot/resolver
# numbers are derived from readelf/nm rather than hardcoded.
say "M2 L12e: main_if resolves libif.so's IFUNC through its resolver"
if [ -s "$M2FIX/libif.so" ] && [ -x "$M2FIX/main_if" ]; then
    if lock ./"$BUILD/x64lang" --backend=ir "$M2FIX/main_if" \
            --lib "$M2FIX/libif.so" --lift-all -o "$M2OUT/main_if.ll" --stats \
            >"$M2OUT/main_if.lift.out" 2>"$M2OUT/main_if.lift.err"; then
        ok "lifted main_if --lib libif.so (a dynamic STT_GNU_IFUNC)"
    else
        bad "x64lang failed on main_if: $(tail -1 "$M2OUT/main_if.lift.err")"
    fi
    # The relocation and the symbol, as the files state them: main's JUMP_SLOT
    # offset, and libif.so's IFUNC st_value (the resolver, not an implementation).
    if_jmp=$(readelf -rW "$M2FIX/main_if" | awk '
        $3 == "R_X86_64_JUMP_SLOT" && /ifunc_add/ { print $1; exit }')
    if_val=$(nm -D --defined-only "$M2FIX/libif.so" | awk '$3=="ifunc_add"{print $1}')
    if_base=$(nm "$M2FIX/libif.so" | awk '$3=="ifunc_base"{print $1}')
    if_alt=$(nm "$M2FIX/libif.so" | awk '$3=="ifunc_alt"{print $1}')
    if [ -n "$if_jmp" ] && [ -n "$if_val" ] && [ -n "$if_base" ] \
            && [ -n "$if_alt" ]; then
        ok "main_if has JUMP_SLOT 0x$if_jmp; libif.so's IFUNC st_value is 0x$if_val"
    else
        bad "cannot read the IFUNC relocation/symbol addresses from the fixtures"
    fi
    # The module layout x64.link gives the closure: module 0 at MODULE_BASE, the
    # --lib input one MODULE_SLOT later (both are written-down constants).
    want_slot=$((0x10000000 + 0x${if_jmp:-0}))
    want_res=$((0x11000000 + 0x${if_val:-0}))
    if grep -q "@x64_ifunc_slot = private constant \[1 x i64\] \[i64 $want_slot\]" \
            "$M2OUT/main_if.ll" 2>/dev/null; then
        ok "the IFUNC row's slot is main_if's GOT word 0x$if_jmp ($want_slot)"
    else
        bad "no IFUNC row for slot $want_slot: $(grep -m1 '@x64_ifunc_slot' \
            "$M2OUT/main_if.ll" 2>/dev/null)"
    fi
    # This is the "implementation, not resolver" evidence in the table itself: the
    # row names st_value (the resolver) -- which must never become a call target --
    # and the two candidate implementations the resolver can return are dispatcher
    # rows, so the slot's value lands inside .text on a lifted implementation.
    if grep -q "@x64_ifunc_resolver = private constant \[1 x i64\] \[i64 $want_res\]" \
            "$M2OUT/main_if.ll" 2>/dev/null; then
        ok "the row's resolver is libif.so's st_value 0x$if_val ($want_res)"
    else
        bad "no IFUNC resolver row for $want_res: $(grep -m1 '@x64_ifunc_resolver' \
            "$M2OUT/main_if.ll" 2>/dev/null)"
    fi
    if dispatch_has "$M2OUT/main_if.ll" "$((0x11000000 + 0x$if_base))" \
            && dispatch_has "$M2OUT/main_if.ll" "$((0x11000000 + 0x$if_alt))"; then
        ok "both implementations the resolver can return are dispatcher rows"
    else
        bad "an IFUNC implementation is not reachable: ifunc_base 0x$if_base, \
ifunc_alt 0x$if_alt"
    fi
    if grep -q 'load volatile i64, ptr' "$M2OUT/main_if.ll" 2>/dev/null \
            && grep -q 'call void @__x64_call(i64 ' "$M2OUT/main_if.ll" 2>/dev/null; then
        ok "the IFUNC call is an indirect dispatch through the slot"
    else
        bad "the IFUNC call was not lowered to a slot dispatch"
    fi
    if lock opt -passes=verify -S "$M2OUT/main_if.ll" -o /dev/null \
            2>"$M2OUT/main_if-verify.log"; then
        ok "LLVM verifier accepts main_if.ll"
    else
        cat "$M2OUT/main_if-verify.log"
        bad "main_if.ll does not verify"
    fi
    # The oracle is the same ELF run by the kernel's loader: stdout byte for byte.
    m2_run "$M2FIX/main_if" "$M2OUT/main_if.gcc"
    if m2_build_target native "$M2OUT/main_if.ll" "$M2OUT/main_if.native"; then
        m2_run "$M2OUT/main_if.native" "$M2OUT/main_if.native"
        if [ "$m2_rc" -eq 0 ] && cmp -s "$M2OUT/main_if.gcc.out" \
                "$M2OUT/main_if.native.out"; then
            ok "lifted main_if printed $(cat "$M2OUT/main_if.native.out") \
byte-identical to the native ELF ($(cat "$M2OUT/main_if.gcc.out"))"
        else
            bad "lifted main_if differs from the native ELF: rc=$m2_rc \
lifted=$(cat "$M2OUT/main_if.native.out" 2>/dev/null) \
native=$(cat "$M2OUT/main_if.gcc.out" 2>/dev/null) \
$(head -1 "$M2OUT/main_if.native.err" 2>/dev/null)"
        fi
    else
        bad "build-wasm.sh --native failed on main_if"
    fi
    if m2_build_target wasm "$M2OUT/main_if.ll" "$M2OUT/main_if.wasm"; then
        m2_wasm_run "$M2OUT/main_if.wasm" "$M2OUT/main_if.wasm" 0 \
            "$M2OUT/main_if.gcc.out"
    fi
else
    skip "main_if/libif.so: this toolchain cannot build the dynamic IFUNC fixture"
fi

# --- M2 L13: a deterministic wasm build ------------------------------------
say "M2 L13: two wasm builds of one M2 target are byte-identical"
lock mkdir -p "$M2OUT/det"
if m2_build_target wasm "$M2FIX/main_add" "$M2OUT/det/main_add-a.wasm" \
        --lib "$M2FIX/libadd.so" \
        && m2_build_target wasm "$M2FIX/main_add" "$M2OUT/det/main_add-b.wasm" \
            --lib "$M2FIX/libadd.so"; then
    if cmp -s "$M2OUT/det/main_add-a.wasm" "$M2OUT/det/main_add-b.wasm"; then
        ok "two main_add.wasm builds into different paths are byte-identical"
    else
        bad "two main_add.wasm builds into different paths differ"
    fi
    m2_sha_a=$(sha256sum "$M2OUT/det/main_add-a.wasm" | awk '{print $1}')
    m2_sha_b=$(sha256sum "$M2OUT/det/main_add-b.wasm" | awk '{print $1}')
    if [ "$m2_sha_a" = "$m2_sha_b" ]; then
        ok "the M2 wasm sha256 is $m2_sha_a on both builds"
    else
        bad "the M2 wasm sha256 differs: $m2_sha_a vs $m2_sha_b"
    fi
    for m2_f in "$M2OUT/det/main_add-a.wasm" "$M2OUT/det/main_add-b.wasm"; do
        m2_recorded=$(awk 'NR==1 {print $1}' "$m2_f.sha256" 2>/dev/null)
        m2_actual=$(sha256sum "$m2_f" | awk '{print $1}')
        if [ "$m2_recorded" = "$m2_actual" ]; then
            ok "$(basename "$m2_f").sha256 records the artifact's sha256"
        else
            bad "$(basename "$m2_f").sha256 records [$m2_recorded], \
want [$m2_actual]"
        fi
    done
fi

# --- M2 L14: the CLI surface ----------------------------------------------
say "M2 L14: the M2 CLI surface"
if lock ./"$BUILD/x64lang" --version | grep -q '^x64lang 0\.4\.0-m3$'; then
    ok "--version prints x64lang 0.4.0-m3"
else
    bad "--version is not x64lang 0.4.0-m3"
fi
if m2_lift "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
        -o "$M2OUT/cli.ll" --stats 2>"$M2OUT/cli.stats" \
        && grep -qE 'modules=[0-9]+ relocs=[0-9]+ exports=[0-9]+ dispatcher=[0-9]+' \
            "$M2OUT/cli.stats"; then
    ok "--stats has the M2 keys: \
$(grep -E '^x64lang: stats ' "$M2OUT/cli.stats" | tail -1)"
else
    bad "--stats is missing modules/relocs/exports/dispatcher"
fi
m2_dump=$(lock ./"$BUILD/x64lang" --backend=ir "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    --dump-symbols 2>/dev/null)
if printf '%s\n' "$m2_dump" | grep -q '^\[main_add\] ' \
        && printf '%s\n' "$m2_dump" | grep -q '^\[libadd\.so\] '; then
    ok "--dump-symbols prefixes both modules with [main_add] and [libadd.so]"
else
    bad "--dump-symbols does not carry the per-module prefixes"
fi

# --- D2: the direct wasm32 backend (--backend=direct) ----------------------
# The D2 emitter writes wasm32 straight from the decoded x86-64, with no LLVM
# IR and no clang in the path (src/x64/wasm/{encode,lower,blocks,module}.c6).
# These legs pin what D2 claims: the seven fixtures emit, pass
# WebAssembly.validate, and run under the shipped Node host with stdout,
# stderr and the exit code byte-for-byte equal to the IR chain's own module for
# the same ELF. The block model's buckets are asserted to add up rather than to
# equal a hard-coded count, and the default (no --backend) path still writes the
# bytes it always wrote. Unit tests live in the unit section above
# (wasm/encode, wasm/lower, wasm/blocks); wasm/module imports x64.decode, so its
# own tests are asserted by name here instead of through the shared counter,
# which a decoder-side failure would trip.
say "D2: the direct backend emits, validates and runs the seven fixtures"
D2OUT="$BUILD/d2"
mkdir -p "$D2OUT"
# Several legs below assert that a path was NOT written (the default path's .ll,
# the refused sseref.wasm, the usage-error auto.wasm). A stale artifact from an
# earlier run of this suite would therefore fail an otherwise-correct build, so
# clear those paths before the first leg that writes them.
rm -f "$D2OUT/default.wasm" "$D2OUT/default.ll" \
      "$D2OUT/sseref.wasm" "$D2OUT/auto.wasm"
d2_stats_re='^x64lang: stats backend=direct funcs=[0-9]+ blocks=[0-9]+ instructions=[0-9]+ syscalls=[0-9]+ bytes=[0-9]+ structured=[0-9]+ dispatcher=[0-9]+ reachable=[0-9]+ plan=[0-9]+ direct_functions=[0-9]+ direct_insns=[0-9]+ unsupported_insns=0$'
printf 'ping' >"$D2OUT/stdin-ping.txt"
: >"$D2OUT/stdin-empty.txt"

# d2_case <elf> <tag> <exit> <stdin>: emit one ELF through both backends and
# compare every observable result. The IR chain's module is the reference: same
# ELF, same syscalls, so a difference is the direct backend's bug. <tag> names
# the logs, because the args fixture lives outside build/fixtures.
d2_case() {
    local elf=$1 name=$2 want=$3 input=$4 ir_extra=${5:-}
    local direct="$D2OUT/$name.wasm" ir="$D2OUT/$name.ir.wasm"
    if lock ./"$BUILD/x64lang" "$elf" -o "$direct" --backend=direct \
            --stats >"$D2OUT/$name.emit.out" 2>"$D2OUT/$name.emit.err"; then
        ok "$name: the direct backend emitted $(wc -c <"$direct") bytes"
    else
        cat "$D2OUT/$name.emit.err"
        bad "$name: the direct backend failed"
        return 1
    fi
    if grep -qE "$d2_stats_re" "$D2OUT/$name.emit.err"; then
        ok "$name: $(grep -E '^x64lang: stats backend=' "$D2OUT/$name.emit.err" | tail -1)"
    else
        cat "$D2OUT/$name.emit.err"
        bad "$name: --stats did not print the direct stats line"
    fi
    if lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
            "$direct"; then
        ok "$name: the emitted module passes WebAssembly.validate"
    else
        bad "$name: WebAssembly.validate rejected the emitted module"
    fi
    if lock "$NODE" tests/direct_host.mjs "$direct" --expect-exit "$want" \
            --stdin "$input" --save-out "$D2OUT/$name.direct.out" \
            --save-err "$D2OUT/$name.direct.err"; then
        ok "$name: the direct module exited $want"
    else
        bad "$name: the direct module did not exit $want"
    fi
    if lock ./scripts/build-wasm.sh "$elf" "$ir" \
            >"$D2OUT/$name.ir.log" 2>&1; then
        # shellcheck disable=SC2086
        if lock "$NODE" tests/run_host.mjs "$ir" --expect-exit "$want" \
                --stdin "$input" --save-out "$D2OUT/$name.ir.out" \
                --save-err "$D2OUT/$name.ir.err" $ir_extra; then
            ok "$name: the IR chain's module exited $want"
        else
            bad "$name: the IR chain's module did not exit $want"
        fi
        if cmp -s "$D2OUT/$name.direct.out" "$D2OUT/$name.ir.out"; then
            ok "$name: direct stdout is byte-identical to the IR chain's"
        else
            bad "$name: direct and IR stdout differ"
        fi
        if cmp -s "$D2OUT/$name.direct.err" "$D2OUT/$name.ir.err"; then
            ok "$name: direct stderr is byte-identical to the IR chain's"
        else
            bad "$name: direct and IR stderr differ"
        fi
    else
        cat "$D2OUT/$name.ir.log"
        bad "$name: build-wasm.sh could not build the IR reference"
    fi
    return 0
}
# args is not one of build/fixtures: the M3 leg compiles it from
# tests/fixtures/m3/args.c with the same flags, so the D2 leg does the same and
# gets the identical ELF the M3 gate uses.
d2_args="$D2OUT/args"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/m3/args.c -o "$d2_args" \
        >"$D2OUT/args-build.log" 2>&1; then
    ok "gcc built the args fixture for the direct legs"
else
    cat "$D2OUT/args-build.log"
    bad "cannot build the args fixture for the direct legs"
fi
d2_case "$FIXTURES/hello" hello 0 "$D2OUT/stdin-empty.txt"
d2_case "$FIXTURES/sumloop" sumloop 55 "$D2OUT/stdin-empty.txt"
d2_case "$FIXTURES/aluops" aluops 45 "$D2OUT/stdin-empty.txt"
# The shift/rotate and extension fixtures are the two hardest self-checks the
# direct backend has: every record prints its result and its flags, and the
# extension fixture seeds every high half with live bits. They are built by
# tests/insns.sh, which runs earlier in this suite.
d2_case "$FIXTURES/shiftcov" shiftcov 0 "$D2OUT/stdin-empty.txt"
d2_case "$FIXTURES/widen" widen 0 "$D2OUT/stdin-empty.txt"
# The indirect-call fixture is the one leg that exercises the module's funcref
# table: every call in it goes through a runtime guest address.
d2_case "$FIXTURES/callind" callind 0 "$D2OUT/stdin-empty.txt"
# The SSE2 pack family and the word/dword lanes (tests/insns.sh builds the ELF,
# which runs earlier in this suite): these six produce data, so the direct
# backend's saturated narrow (i16x8.narrow_i32x4_s and friends) has to agree with
# the IR chain's clamp-and-trunc *and* with hardware, not just with itself.
d2_case "$FIXTURES/sse2pack" sse2pack 168 "$D2OUT/stdin-empty.txt"
# 0f 13 movlps m64, xmm -- the low-half store and the encoding Chromium stops on.
# The fixture poisons the destination with 0xee before every record, so the direct
# backend has to store the *low* qword and exactly 8 bytes: a 16-byte store, the
# 0f 17 high half, or an aligned-move fault all change the printed bytes.
d2_case "$FIXTURES/movlps" movlps 68 "$D2OUT/stdin-empty.txt"
# The eight saturating packed add/subtract forms (66 0f d8/d9/dc/dd + e8/e9/ec/ed,
# docs/semantics.md 2.35). The direct backend reaches each of them through one
# wasm SIMD instruction (i8x16/i16x8 add_sat/sub_sat, signed or unsigned), so this
# leg is the only place those eight lane opcodes are checked against hardware
# rather than against the IR chain's own clamp: the signed/unsigned choice, the
# byte/word lane width and the operand order are all visible in the 40 records.
d2_case "$FIXTURES/ssetsat" ssetsat 250 "$D2OUT/stdin-empty.txt"
d2_case "$FIXTURES/sse2mul" sse2mul 236 "$D2OUT/stdin-empty.txt"
# A terminal jcc whose taken and fall-through edges both leave its 9-byte
# symbol, with 0x37 bytes of NOP padding before the fall-through entry: the
# libc.so.6 0xa3ac0 checked-wrapper shape that stopped Chromium.
d2_case "$FIXTURES/condpad" condpad 42 "$D2OUT/stdin-empty.txt"
# --- D2 limits: direct lowering refusals and --max-exports ------------------
say "D2 limits: VEX.256 refusal/skip and --max-exports"
rm -f "$D2OUT/vexskip-refuse.wasm" "$D2OUT/vexskip-skip.wasm" \
      "$D2OUT/maxexp-fail.wasm" "$D2OUT/maxexp-ok.wasm"
if lock ./"$BUILD/x64lang" --backend=direct "$FIXTURES/vexskip" \
        -o "$D2OUT/vexskip-refuse.wasm" --stats \
        >"$D2OUT/vexskip-refuse.out" 2>"$D2OUT/vexskip-refuse.err"; then
    bad "vexskip: default direct lift lowered VEX.256 instead of refusing it"
else
    if grep -q '\[c5 fe 6f 07\] vex unsupported by the direct backend' \
            "$D2OUT/vexskip-refuse.err"; then
        ok "vexskip: default direct lift refuses VEX.256 by bytes and name"
    else
        tail -10 "$D2OUT/vexskip-refuse.err"
        bad "vexskip: default refusal does not name the VEX.256 instruction"
    fi
    if [ -e "$D2OUT/vexskip-refuse.wasm" ]; then
        bad "vexskip: a refused VEX.256 lift still wrote $D2OUT/vexskip-refuse.wasm"
    else
        ok "vexskip: default direct refusal writes no artifact"
    fi
fi
if lock ./"$BUILD/x64lang" --backend=direct --skip-undecodable \
        "$FIXTURES/vexskip" -o "$D2OUT/vexskip-skip.wasm" --stats \
        >"$D2OUT/vexskip-skip.out" 2>"$D2OUT/vexskip-skip.err"; then
    if grep -q '^x64lang: skipped vexskip_ymm_load .*: direct backend: VEX\.256 is unsupported' \
            "$D2OUT/vexskip-skip.err" \
            && grep -q '^x64lang: incomplete: --skip-undecodable left 1 seeded function' \
                "$D2OUT/vexskip-skip.err"; then
        ok "vexskip: --skip-undecodable records the VEX.256 body as a discovery skip"
    else
        tail -10 "$D2OUT/vexskip-skip.err"
        bad "vexskip: the discovery skip row is missing or unnamed"
    fi
    if [ -s "$D2OUT/vexskip-skip.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/vexskip-skip.wasm"; then
        ok "vexskip: --skip-undecodable still writes a validating artifact"
    else
        bad "vexskip: --skip-undecodable wrote no validating artifact"
    fi
else
    tail -10 "$D2OUT/vexskip-skip.err"
    bad "vexskip: --skip-undecodable direct lift failed"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --lib "$FIXTURES/libexportlimit.so" \
        --backend=direct --soft-mmu --max-exports 2 \
        -o "$D2OUT/maxexp-fail.wasm" --stats \
        >"$D2OUT/maxexp-fail.out" 2>"$D2OUT/maxexp-fail.err"; then
    bad "max-exports 2 accepted a program with 4 exported symbols"
else
    if grep -q 'more exported symbols than EXPORT_MAX (see --max-exports)' \
            "$D2OUT/maxexp-fail.err" && [ ! -e "$D2OUT/maxexp-fail.wasm" ]; then
        ok "max-exports 2 refuses 4 exports by name and writes no artifact"
    else
        tail -10 "$D2OUT/maxexp-fail.err"
        bad "max-exports 2 did not report EXPORT_MAX or wrote an artifact"
    fi
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --lib "$FIXTURES/libexportlimit.so" \
        --backend=direct --soft-mmu --max-exports 100 \
        -o "$D2OUT/maxexp-ok.wasm" --stats \
        >"$D2OUT/maxexp-ok.out" 2>"$D2OUT/maxexp-ok.err"; then
    if [ -s "$D2OUT/maxexp-ok.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/maxexp-ok.wasm" \
            && lock "$NODE" tests/direct_host.mjs "$D2OUT/maxexp-ok.wasm" \
                --expect-exit 0 --stdin "$D2OUT/stdin-empty.txt" \
                --save-out "$D2OUT/maxexp-ok.direct.out" \
                --save-err "$D2OUT/maxexp-ok.direct.err"; then
        ok "max-exports 100 lifts 4 exports to a validating, running artifact"
    else
        tail -10 "$D2OUT/maxexp-ok.err"
        bad "max-exports 100 artifact did not validate or run"
    fi
else
    tail -10 "$D2OUT/maxexp-ok.err"
    bad "max-exports 100 refused a program with 4 exports"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --lib "$FIXTURES/libexportlimit.so" \
        --backend=direct --soft-mmu --max-exports 0 \
        -o "$D2OUT/maxexp-zero.wasm" \
        >"$D2OUT/maxexp-zero.out" 2>"$D2OUT/maxexp-zero.err"; then
    bad "max-exports 0 was accepted"
else
    mc=$?
    if [ "$mc" -eq 2 ] \
            && grep -q -- "--max-exports needs a positive count up to 4294967295" \
                "$D2OUT/maxexp-zero.err"; then
        ok "max-exports 0 is rejected as a usage error (rc=2)"
    else
        tail -10 "$D2OUT/maxexp-zero.err"
        bad "max-exports 0 was not rejected with rc=2 and the usage message (rc=$mc)"
    fi
fi
say "D2 limits: PLT and skipped-target tail jumps trap"
rm -f "$D2OUT/pltweak.wasm" "$D2OUT/pltvex.wasm" "$D2OUT/skip0tail.wasm" \
      "$D2OUT/prefixjcc.wasm"
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --lib "$FIXTURES/libpltweak.so" \
        --backend=direct --soft-mmu --lift-all --stats \
        -o "$D2OUT/pltweak.wasm" \
        >"$D2OUT/pltweak.out" 2>"$D2OUT/pltweak.err"; then
    if [ -s "$D2OUT/pltweak.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/pltweak.wasm" \
            && lock "$NODE" tests/direct_host.mjs "$D2OUT/pltweak.wasm" \
                --expect-exit 0 --stdin "$D2OUT/stdin-empty.txt" \
                --save-out "$D2OUT/pltweak.direct.out" \
                --save-err "$D2OUT/pltweak.direct.err" \
            && grep -q 'hello from c6 x64 frontend' "$D2OUT/pltweak.direct.out"; then
        ok "pltweak: a weak undefined PLT tail jump traps instead of refusing the lift"
    else
        tail -10 "$D2OUT/pltweak.err"
        bad "pltweak: weak PLT tail-jump artifact did not validate or run"
    fi
else
    tail -10 "$D2OUT/pltweak.err"
    bad "pltweak: direct lift refused the weak undefined PLT tail jump"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --lib "$FIXTURES/libpltvex.so" \
        --backend=direct --soft-mmu --lift-all --skip-undecodable --stats \
        -o "$D2OUT/pltvex.wasm" \
        >"$D2OUT/pltvex.out" 2>"$D2OUT/pltvex.err"; then
    if grep -q '^x64lang: skipped pltvex_target .*: direct backend: VEX\.256 is unsupported' \
            "$D2OUT/pltvex.err" \
            && [ -s "$D2OUT/pltvex.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/pltvex.wasm" \
            && lock "$NODE" tests/direct_host.mjs "$D2OUT/pltvex.wasm" \
                --expect-exit 0 --stdin "$D2OUT/stdin-empty.txt" \
                --save-out "$D2OUT/pltvex.direct.out" \
                --save-err "$D2OUT/pltvex.direct.err" \
            && grep -q 'hello from c6 x64 frontend' "$D2OUT/pltvex.direct.out"; then
        ok "pltvex: a PLT tail jump to a skipped target traps and still writes a running artifact"
    else
        tail -10 "$D2OUT/pltvex.err"
        bad "pltvex: PLT tail jump to a skipped target did not lift/validate/run"
    fi
else
    tail -10 "$D2OUT/pltvex.err"
    bad "pltvex: direct lift refused a PLT tail jump to a skipped target"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/skip0tail" \
        --backend=direct --soft-mmu --lift-all --skip-undecodable --stats \
        -o "$D2OUT/skip0tail.wasm" \
        >"$D2OUT/skip0tail.out" 2>"$D2OUT/skip0tail.err"; then
    if grep -q '^x64lang: skipped sub_000000000040.*: SSSE3/SSE4 0f 3a map' \
            "$D2OUT/skip0tail.err" \
            && [ -s "$D2OUT/skip0tail.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/skip0tail.wasm" \
            && lock "$NODE" tests/direct_host.mjs "$D2OUT/skip0tail.wasm" \
                --expect-exit 0 --stdin "$D2OUT/stdin-empty.txt" \
                --save-out "$D2OUT/skip0tail.direct.out" \
                --save-err "$D2OUT/skip0tail.direct.err"; then
        ok "skip0tail: a tail jump to a size-0 skip row traps and still writes a running artifact"
    else
        tail -10 "$D2OUT/skip0tail.err"
        bad "skip0tail: skipped-target artifact did not validate or run"
    fi
else
    tail -10 "$D2OUT/skip0tail.err"
    bad "skip0tail: direct lift refused a tail jump to a size-0 skip row"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/prefixjcc" \
        --backend=direct --soft-mmu --stats \
        -o "$D2OUT/prefixjcc.wasm" \
        >"$D2OUT/prefixjcc.out" 2>"$D2OUT/prefixjcc.err"; then
    if [ -s "$D2OUT/prefixjcc.wasm" ] \
            && lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
                "$D2OUT/prefixjcc.wasm" \
            && lock "$NODE" tests/direct_host.mjs "$D2OUT/prefixjcc.wasm" \
                --expect-exit 0 --stdin "$D2OUT/stdin-empty.txt" \
                --save-out "$D2OUT/prefixjcc.direct.out" \
                --save-err "$D2OUT/prefixjcc.direct.err"; then
        ok "prefixjcc: a prefix-skipped mid-function branch target is an external edge"
    else
        tail -10 "$D2OUT/prefixjcc.err"
        bad "prefixjcc: artifact did not validate or run"
    fi
else
    tail -10 "$D2OUT/prefixjcc.err"
    bad "prefixjcc: direct lift refused a prefix-skipped branch target"
fi
# The direct module carries the process-mode initial stack inside its own data
# section; the IR module gets it from the loader, so the reference run needs the
# same argv and env spelled out or it would see argc=0.
d2_case "$d2_args" args 0 "$D2OUT/stdin-ping.txt" \
    "--argv prog,alpha,beta --env FOO=bar"

# --- D3: --lib on the direct backend ---------------------------------------
# The direct backend used to refuse --lib/--lib-path outright ("belong to the IR
# path's program model"): run_direct never loaded the DSOs, resolved DT_NEEDED,
# assigned the module bases or built the global scope, so a dynamic program died
# with `needs symbol '__libc_start_main', which no module defines` before a byte
# was emitted. run() now does the linker's whole program-model sequence before
# the backend is chosen, and the direct branch keeps the IR path's order
# (load_libs, link_resolve_needed, link_assign_bases, link_build_scope). These
# legs pin the capability on the smallest program that needs it: one PIE whose
# only undefined symbol lives in a --lib DSO, so the lifted module has to carry
# two images and resolve the cross-module PLT call at run time.
say "D3: the direct backend lifts a --lib program and runs it"
D3OUT="$BUILD/d3"
lock mkdir -p "$D3OUT"
d3_lib_case() {
    local elf=$1 lib=$2 name=$3 want=$4
    local wasm="$D3OUT/$name.wasm"
    if lock ./"$BUILD/x64lang" "$elf" --lib "$lib" --backend=direct \
            --soft-mmu -o "$wasm" --stats >"$D3OUT/$name.out" \
            2>"$D3OUT/$name.err"; then
        ok "d3 $name: the direct backend lifted the --lib program ($(wc -c <"$wasm") bytes)"
    else
        cat "$D3OUT/$name.err"
        bad "d3 $name: the direct backend refused a --lib program"
        return 1
    fi
    if grep -qE '^x64lang: stats backend=direct modules=2 relocs=[0-9]+ copies=[0-9]+ plts=[0-9]+$' \
            "$D3OUT/$name.err"; then
        ok "d3 $name: $(grep -E '^x64lang: stats backend=direct modules=' "$D3OUT/$name.err" | tail -1)"
    else
        cat "$D3OUT/$name.err"
        bad "d3 $name: --stats did not report the two-module program"
    fi
    if lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
            "$wasm"; then
        ok "d3 $name: the emitted module passes WebAssembly.validate"
    else
        bad "d3 $name: WebAssembly.validate rejected the emitted module"
    fi
    if lock "$NODE" tests/direct_host.mjs "$wasm" --expect-exit "$want"; then
        ok "d3 $name: the direct module made the cross-module call and exited $want"
    else
        bad "d3 $name: the direct module did not exit $want"
    fi
    return 0
}
d3_lib_case "$M2FIX/main_add" "$M2FIX/libadd.so" main_add 42
# --lib-path is the other half of the pair: it finds the DSO by the DT_NEEDED
# name instead of taking the file, and the two spellings have to agree byte for
# byte -- the path string is not part of the artifact.
if lock ./"$BUILD/x64lang" "$M2FIX/main_add" --lib-path "$M2FIX" \
        --backend=direct --soft-mmu -o "$D3OUT/main_add_path.wasm" \
        --stats >"$D3OUT/path.out" 2>"$D3OUT/path.err"; then
    ok "d3 --lib-path: the direct backend found libadd.so by name"
else
    cat "$D3OUT/path.err"
    bad "d3 --lib-path: the direct backend refused the search path"
fi
if cmp -s "$D3OUT/main_add.wasm" "$D3OUT/main_add_path.wasm"; then
    ok "d3: --lib and --lib-path produce byte-identical modules"
else
    bad "d3: --lib and --lib-path produced different modules"
fi
lock ./"$BUILD/x64lang" "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
    --backend=direct --soft-mmu -o "$D3OUT/main_add2.wasm" >/dev/null 2>&1
if cmp -s "$D3OUT/main_add.wasm" "$D3OUT/main_add2.wasm"; then
    ok "d3: two lifts of the --lib program are byte-identical"
else
    bad "d3: the --lib program lifted to two different modules"
fi
# The one-module shape is still the one that needs no flag: a second module
# outside the 1:1 window is refused by name, which is the same refusal the IR
# path makes and the reason the D3 legs above pass --soft-mmu.
if lock ./"$BUILD/x64lang" "$M2FIX/main_add" --lib "$M2FIX/libadd.so" \
        --backend=direct -o "$D3OUT/main_add_11.wasm" \
        >"$D3OUT/onemod.out" 2>"$D3OUT/onemod.err"; then
    bad "d3: a two-module program was accepted without --soft-mmu"
else
    if grep -q 'needs --soft-mmu' "$D3OUT/onemod.err"; then
        ok "d3: a two-module program without --soft-mmu is refused by name"
    else
        cat "$D3OUT/onemod.err"
        bad "d3: the two-module refusal does not name --soft-mmu"
    fi
fi

say "D3: wrapper host frames keep SysV call parity for IFUNC resolvers and constructors"
# Both wrappers run ordinary SysV guest functions from a host frame (WG_EXPECT
# 0): an IFUNC resolver through wm_body_ifuncs and a constructor through
# wm_body_inits. Neither has a guest `call` to push the 8-byte return word, so
# their entry rsp must still satisfy rsp % 16 == 8. The fixtures' vector spills
# make a misaligned rbp trap reason 6 and their parity witnesses make a silent
# wrong alignment fail the 0 exit / PARITY 0 output.
initparity_native_rc=0
lock "$FIXTURES/init_parity_main" >"$D3OUT/init_parity.native.out" \
    2>"$D3OUT/init_parity.native.err" || initparity_native_rc=$?
if [ "$initparity_native_rc" -eq 0 ] \
        && grep -qx 'PARITY 0' "$D3OUT/init_parity.native.out"; then
    ok "init_parity: native constructor saw PARITY 0 and exited 0"
else
    bad "init_parity: native fixture failed (rc=$initparity_native_rc, $(cat "$D3OUT/init_parity.native.out" 2>/dev/null))"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/init_parity_main" \
        --lib "$FIXTURES/libinitparity.so" --backend=direct --soft-mmu \
        -o "$D3OUT/init_parity.wasm" --stats \
        >"$D3OUT/init_parity.emit.out" 2>"$D3OUT/init_parity.emit.err"; then
    ok "init_parity: the direct backend emitted the --lib constructor program"
else
    cat "$D3OUT/init_parity.emit.err"
    bad "init_parity: the direct backend refused the constructor program"
fi
if lock "$NODE" tests/direct_host.mjs "$D3OUT/init_parity.wasm" \
        --expect-exit 0 --save-out "$D3OUT/init_parity.direct.out" \
        --save-err "$D3OUT/init_parity.direct.err" \
        >"$D3OUT/init_parity.host.log" 2>&1 \
        && cmp -s "$D3OUT/init_parity.direct.out" "$D3OUT/init_parity.native.out" \
        && grep -qx 'PARITY 0' "$D3OUT/init_parity.direct.out"; then
    ok "init_parity: the direct DSO constructor ran with SysV parity and matched native"
else
    cat "$D3OUT/init_parity.host.log"
    cat "$D3OUT/init_parity.direct.err" 2>/dev/null
    bad "init_parity: the direct DSO constructor did not see PARITY 0 / exit 0"
fi
if lock ./"$BUILD/x64lang" "$FIXTURES/ifunc_parity" --backend=direct \
        --soft-mmu --lift-all -o "$D3OUT/ifunc_parity.wasm" --stats \
        >"$D3OUT/ifunc_parity.emit.out" 2>"$D3OUT/ifunc_parity.emit.err"; then
    ok "ifunc_parity: the direct backend emitted the IFUNC resolver program"
else
    cat "$D3OUT/ifunc_parity.emit.err"
    bad "ifunc_parity: the direct backend refused the IFUNC resolver program"
fi
if lock "$NODE" tests/direct_host.mjs "$D3OUT/ifunc_parity.wasm" \
        --expect-exit 0 --save-out "$D3OUT/ifunc_parity.direct.out" \
        --save-err "$D3OUT/ifunc_parity.direct.err" \
        >"$D3OUT/ifunc_parity.host.log" 2>&1; then
    ok "ifunc_parity: the direct IFUNC resolver ran with SysV parity and exited 0"
else
    cat "$D3OUT/ifunc_parity.host.log"
    cat "$D3OUT/ifunc_parity.direct.err" 2>/dev/null
    bad "ifunc_parity: the direct IFUNC resolver did not run with SysV parity"
fi

say "D2: hero fixture content and the guest's initial stack image"
if [ -f "$D2OUT/hello.direct.out" ] && cmp -s "$D2OUT/hello.direct.out" "$EXPECTED/hello.out"; then
    ok "hello: the direct module printed the expected bytes"
else
    bad "hello: the direct module's stdout is not the expected hello.out"
fi
if [ -f "$D2OUT/sumloop.direct.out" ] && [ -f "$D2OUT/aluops.direct.out" ] \
        && [ ! -s "$D2OUT/sumloop.direct.out" ] && [ ! -s "$D2OUT/aluops.direct.out" ]; then
    ok "sumloop and aluops: both wrote nothing and reached the native exit code"
else
    bad "sumloop or aluops wrote unexpected stdout"
fi
if [ -f "$D2OUT/args.direct.out" ] \
        && grep -qx 'argc=3' "$D2OUT/args.direct.out" \
        && grep -qx 'argv\[2\]=beta' "$D2OUT/args.direct.out" \
        && grep -qx 'env\[0\]=FOO=bar' "$D2OUT/args.direct.out" \
        && grep -qx 'stdin=ping' "$D2OUT/args.direct.out"; then
    ok "args: argv, env and stdin arrive exactly as on the IR path"
else
    cat "$D2OUT/args.direct.out" 2>/dev/null
    bad "args: the direct module did not see the expected initial stack"
fi

say "D2: the block model's buckets add up"
d2_stats=$(grep -E '^x64lang: stats backend=' "$D2OUT/args.emit.err" | tail -1)
d2_struct=$(printf '%s\n' "$d2_stats" | sed -n 's/.*structured=\([0-9]*\).*/\1/p')
d2_disp=$(printf '%s\n' "$d2_stats" | sed -n 's/.*dispatcher=\([0-9]*\).*/\1/p')
d2_reach=$(printf '%s\n' "$d2_stats" | sed -n 's/.*reachable=\([0-9]*\).*/\1/p')
d2_plan=$(printf '%s\n' "$d2_stats" | sed -n 's/.*plan=\([0-9]*\).*/\1/p')
if [ -n "$d2_struct" ] && [ "$((d2_struct + d2_disp))" -eq "$d2_reach" ]; then
    ok "args: structured=$d2_struct + dispatcher=$d2_disp == reachable=$d2_reach"
else
    bad "args: structured+dispatcher does not equal reachable ($d2_stats)"
fi
if [ -n "$d2_reach" ] && [ -n "$d2_plan" ] && [ "$d2_reach" -le "$d2_plan" ]; then
    ok "args: reachable=$d2_reach is inside the plan=$d2_plan the lifter produced"
else
    bad "args: reachable is larger than the lifter's plan ($d2_stats)"
fi
d2_noskip=$(grep -E '^x64lang: stats backend=' "$D2OUT/sumloop.emit.err" | tail -1)
d2_sd=$(printf '%s\n' "$d2_noskip" | sed -n 's/.*structured=\([0-9]*\).*/\1/p')
if [ -n "$d2_sd" ] && [ "$d2_sd" -gt 1 ]; then
    ok "sumloop: $d2_sd structured functions, so the loop did not fall back to the dispatcher"
else
    bad "sumloop: the block model did not emit the loop structured ($d2_noskip)"
fi

say "D2: --survey reports the plan against the emitter"
if lock ./"$BUILD/x64lang" "$d2_args" --backend=direct --survey \
        >"$D2OUT/survey.out" 2>"$D2OUT/survey.err"; then
    if grep -qE '^x64lang: survey backend=direct ' "$D2OUT/survey.err"; then
        ok "--survey printed: $(grep -E '^x64lang: survey ' "$D2OUT/survey.err" | tail -1)"
    else
        bad "--survey did not print its line"
    fi
    if [ ! -f "$D2OUT/survey.out" ] || [ ! -s "$D2OUT/survey.out" ]; then
        ok "--survey wrote no artifact"
    else
        bad "--survey wrote something to stdout"
    fi
else
    cat "$D2OUT/survey.err"
    bad "--survey failed on args"
fi

say "D2: no --backend is the direct backend"
# The default is the direct wasm32 emitter (README.md, "Default backend").
# --stats must say so, the artifact must be a wasm module, and the counters the
# new line carries must agree with each other.
rm -f "$D2OUT/default.wasm"
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$D2OUT/default.wasm" --stats \
        >"$D2OUT/default.out" 2>"$D2OUT/default.err"; then
    if grep -qE "$d2_stats_re" "$D2OUT/default.err"; then
        ok "no --backend reports the direct stats line: \
$(grep -E '^x64lang: stats backend=' "$D2OUT/default.err" | head -1)"
    else
        cat "$D2OUT/default.err"
        bad "no --backend did not report backend=direct with unsupported_insns=0"
    fi
    if grep -qE '^x64lang: stats coverage=[0-9]+ opcodes$' "$D2OUT/default.err"; then
        ok "no --backend reports the coverage table: \
$(grep -E '^x64lang: stats coverage=' "$D2OUT/default.err")"
    else
        cat "$D2OUT/default.err"
        bad "the coverage line is missing or malformed"
    fi
    if [ "$(od -An -tx1 -N4 "$D2OUT/default.wasm" | tr -d ' \n')" = 0061736d ]; then
        ok "the default artifact starts with the wasm magic"
    else
        bad "the default artifact is not a wasm module"
    fi
    if [ ! -e "$D2OUT/default.ll" ]; then
        ok "the default path wrote no .ll"
    else
        bad "the default path wrote an .ll"
    fi
else
    cat "$D2OUT/default.err"
    bad "no --backend could not emit hello.wasm"
fi

say "D2: --backend=ir is the explicit old pipeline and its bytes are unchanged"
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$D2OUT/explicit-ir.ll" --backend=ir 2>/dev/null \
        && lock env X64LANG_BACKEND=ir ./"$BUILD/x64lang" "$FIXTURES/hello" \
                -o "$D2OUT/env-ir.ll" 2>/dev/null; then
    if cmp -s "$D2OUT/explicit-ir.ll" "$D2OUT/env-ir.ll"; then
        ok "X64LANG_BACKEND=ir selects the same IR as --backend=ir"
    else
        bad "--backend=ir and X64LANG_BACKEND=ir produce different IR"
    fi
    if head -1 "$D2OUT/explicit-ir.ll" | grep -q '^; x64lang M2'; then
        ok "--backend=ir still writes LLVM IR, not wasm"
    else
        bad "--backend=ir wrote something that is not the lifted IR"
    fi
    if [ -f "$BUILD/dispatch.ll" ] && cmp -s "$D2OUT/explicit-ir.ll" "$BUILD/dispatch.ll"; then
        ok "--backend=ir's hello.ll is byte-identical to the dispatcher leg's IR"
    else
        bad "--backend=ir's hello.ll differs from the dispatcher leg's IR"
    fi
    # The flag outranks the environment: the variable only supplies a default.
    if lock env X64LANG_BACKEND=ir ./"$BUILD/x64lang" "$FIXTURES/hello" \
            -o "$D2OUT/flag-wins.wasm" --backend=direct 2>/dev/null \
            && [ "$(od -An -tx1 -N4 "$D2OUT/flag-wins.wasm" | tr -d ' \n')" = 0061736d ]; then
        ok "--backend=direct outranks X64LANG_BACKEND=ir"
    else
        bad "--backend=direct did not outrank X64LANG_BACKEND=ir"
    fi
else
    bad "x64lang could not write hello.ll with --backend=ir"
fi

say "D2: an instruction the direct backend cannot lower is a hard error"
# tests/fixtures/sseref.c is one reachable `fld1` (d9 e8): the decoder models it
# and the direct lowering has no row for it, so the default path must fail with
# the documented one-line diagnostic and write no artifact.
rm -f "$D2OUT/sseref.wasm"
d2_unsup_rc=0
lock ./"$BUILD/x64lang" "$FIXTURES/sseref" -o "$D2OUT/sseref.wasm" --stats \
    >"$D2OUT/sseref.out" 2>"$D2OUT/sseref.err" || d2_unsup_rc=$?
if grep -qE \
        "^$FIXTURES/sseref: 0x[0-9a-f]{16} \[([0-9a-f]{2} )*[0-9a-f]{2}\] [a-z0-9_]+ unsupported by the direct backend$" \
        "$D2OUT/sseref.err"; then
    ok "sseref: the diagnostic carries the address, the opcode bytes and the mnemonic"
else
    cat "$D2OUT/sseref.err"
    bad "sseref: unexpected unsupported-instruction diagnostic"
fi
if [ "$d2_unsup_rc" -ne 0 ]; then
    ok "sseref: the default path exits $d2_unsup_rc, not 0"
else
    bad "sseref: the default path accepted an unsupported instruction"
fi
if [ ! -e "$D2OUT/sseref.wasm" ]; then
    ok "sseref: no output file was written"
else
    bad "sseref: a partial output file survived the refusal"
fi
if [ "$(grep -c 'unsupported by the direct backend' "$D2OUT/sseref.err")" -eq 1 ]; then
    ok "sseref: the diagnostic is emitted exactly once"
else
    bad "sseref: the diagnostic is not emitted exactly once"
fi

say "D2: 'auto' is a usage error, never a silent fallback"
d2_auto_rc=0
lock env X64LANG_BACKEND=auto ./"$BUILD/x64lang" "$FIXTURES/hello" \
    -o "$D2OUT/auto.wasm" >"$D2OUT/auto.out" 2>"$D2OUT/auto.err" || d2_auto_rc=$?
if [ "$d2_auto_rc" -eq 2 ] && [ ! -e "$D2OUT/auto.wasm" ] \
        && grep -q 'X64LANG_BACKEND=auto was removed' "$D2OUT/auto.err"; then
    ok "X64LANG_BACKEND=auto exits 2: $(head -1 "$D2OUT/auto.err")"
else
    bad "X64LANG_BACKEND=auto: rc=$d2_auto_rc, $(head -1 "$D2OUT/auto.err" 2>/dev/null)"
fi
d2_auto_flag_rc=0
lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$D2OUT/auto.wasm" --backend=auto \
    >"$D2OUT/auto.out" 2>"$D2OUT/auto.err" || d2_auto_flag_rc=$?
if [ "$d2_auto_flag_rc" -eq 2 ] && [ ! -e "$D2OUT/auto.wasm" ] \
        && grep -q -- '--backend=auto was removed' "$D2OUT/auto.err"; then
    ok "--backend=auto exits 2: $(head -1 "$D2OUT/auto.err")"
else
    bad "--backend=auto: rc=$d2_auto_flag_rc, $(head -1 "$D2OUT/auto.err" 2>/dev/null)"
fi
# A stale exported auto must fail even when an explicit --backend overrides the
# default: the variable is a mode name, and "auto" is not one.
d2_auto_both_rc=0
lock env X64LANG_BACKEND=auto ./"$BUILD/x64lang" "$FIXTURES/hello" \
    -o "$D2OUT/auto.wasm" --backend=direct \
    >"$D2OUT/auto.out" 2>"$D2OUT/auto.err" || d2_auto_both_rc=$?
if [ "$d2_auto_both_rc" -eq 2 ] && [ ! -e "$D2OUT/auto.wasm" ] \
        && grep -q 'X64LANG_BACKEND=auto was removed' "$D2OUT/auto.err"; then
    ok "X64LANG_BACKEND=auto fails even with an explicit --backend"
else
    bad "X64LANG_BACKEND=auto with --backend: rc=$d2_auto_both_rc"
fi

say "D5: --soft-mmu gives the direct backend a windowed address model"
# The gap this closes: a guest names its stack near 0x7fffff..., its image at
# 0x400000 and its mmap/brk windows in between, ~100 TiB apart, which no 1:1
# wasm32 memory can hold. --soft-mmu translates every access through the emitted
# window table instead, so the same ELF runs with the same guest addresses the
# IR path and the runtime use. This leg pins the three claims that matter: the
# artifact validates and runs, its stdout is byte-identical to the IR chain's own
# module for the same ELF, and the 1:1 shape is untouched -- the same ELF without
# the flag still lifts, still runs, and still has no mmap window (the guest sees
# a host-offset stack and -ENOSYS from mmap), so the flag is what buys the model.
d5_elf="$D2OUT/softmmu"
d5_soft="$D2OUT/softmmu.soft.wasm"
d5_flat="$D2OUT/softmmu.1to1.wasm"
d5_ir="$D2OUT/softmmu.ir.wasm"
if lock "$GCC" $FIXTURE_FLAGS tests/fixtures/softmmu.c -o "$d5_elf" \
        >"$D2OUT/softmmu-build.log" 2>&1; then
    ok "gcc built the soft-MMU differential fixture"
else
    cat "$D2OUT/softmmu-build.log"
    bad "cannot build the soft-MMU differential fixture"
fi
if lock ./"$BUILD/x64lang" "$d5_elf" -o "$d5_soft" --backend=direct --soft-mmu \
        --stats >"$D2OUT/softmmu.emit.out" 2>"$D2OUT/softmmu.emit.err"; then
    ok "softmmu: --backend=direct --soft-mmu emitted $(wc -c <"$d5_soft") bytes"
else
    cat "$D2OUT/softmmu.emit.err"
    bad "softmmu: --backend=direct --soft-mmu failed"
fi
if grep -qE '^x64lang: stats soft_mmu=1 windows=[1-9][0-9]* mem_pages=[1-9][0-9]* mem_bytes=[0-9]+$' \
        "$D2OUT/softmmu.emit.err"; then
    ok "softmmu: $(grep -E '^x64lang: stats soft_mmu=' "$D2OUT/softmmu.emit.err" | tail -1)"
else
    bad "softmmu: --stats did not report the soft-MMU window table"
fi
# --soft-mmu adds a line; it does not change the shape of the default one.
if grep -qE "$d2_stats_re" "$D2OUT/softmmu.emit.err"; then
    ok "softmmu: the default direct stats line is unchanged under --soft-mmu"
else
    bad "softmmu: --soft-mmu changed the default direct stats line"
fi
if lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
        "$d5_soft"; then
    ok "softmmu: the windowed module passes WebAssembly.validate"
else
    bad "softmmu: WebAssembly.validate rejected the windowed module"
fi
if lock "$NODE" tests/direct_host.mjs "$d5_soft" --expect-exit 0 \
        --save-out "$D2OUT/softmmu.soft.out" >"$D2OUT/softmmu.soft.log" 2>&1; then
    ok "softmmu: the windowed module ran and exited 0"
else
    cat "$D2OUT/softmmu.soft.log"
    bad "softmmu: the windowed module did not exit 0"
fi
# The guest's own report: its 4 KiB stack array is at a guest address above
# 4 GiB (a host offset never is), and the mmap and brk windows round-trip.
d5_out="$D2OUT/softmmu.soft.out"
if grep -qx 'stack=ok high=yes sum=ok data=0123456789abcdef' "$d5_out" \
        && grep -qx 'mmap=ok zero=yes sum=ok data=0123456789abcdef' "$d5_out" \
        && grep -qx 'brk=ok grow=yes' "$d5_out"; then
    ok "softmmu: the stack, mmap and brk windows all round-tripped"
else
    cat "$d5_out" 2>/dev/null
    bad "softmmu: the guest did not see its windows"
fi
# The reference: the same ELF through the IR chain, byte for byte.
if lock ./scripts/build-wasm.sh "$d5_elf" "$d5_ir" >"$D2OUT/softmmu.ir.log" 2>&1; then
    if lock "$NODE" tests/run_host.mjs "$d5_ir" --expect-exit 0 \
            --save-out "$D2OUT/softmmu.ir.out" >"$D2OUT/softmmu.irrun.log" 2>&1; then
        ok "softmmu: the IR chain's module exited 0"
    else
        cat "$D2OUT/softmmu.irrun.log"
        bad "softmmu: the IR chain's module did not exit 0"
    fi
    if cmp -s "$d5_out" "$D2OUT/softmmu.ir.out"; then
        ok "softmmu: direct --soft-mmu stdout is byte-identical to the IR chain's"
    else
        bad "softmmu: direct --soft-mmu and IR stdout differ"
    fi
else
    cat "$D2OUT/softmmu.ir.log"
    bad "softmmu: build-wasm.sh could not build the IR reference"
fi
# The 1:1 shape, unchanged: no --soft-mmu means no window table, a host-offset
# stack and -ENOSYS for mmap/brk, which is exactly what the guest reports.
if lock ./"$BUILD/x64lang" "$d5_elf" -o "$d5_flat" --backend=direct --stats \
        >"$D2OUT/softmmu.flat.out" 2>"$D2OUT/softmmu.flat.err"; then
    ok "softmmu: the same ELF still lifts without --soft-mmu (1:1 shape)"
else
    cat "$D2OUT/softmmu.flat.err"
    bad "softmmu: the 1:1 shape failed to lift the fixture"
fi
if grep -q 'soft_mmu=' "$D2OUT/softmmu.flat.err"; then
    bad "softmmu: the 1:1 shape reported a window table"
else
    ok "softmmu: the 1:1 shape emits no window table and no extra stats line"
fi
if lock "$NODE" tests/direct_host.mjs "$d5_flat" --expect-exit 0 \
        --save-out "$D2OUT/softmmu.flat.out.txt" >"$D2OUT/softmmu.flat.log" 2>&1; then
    ok "softmmu: the 1:1 module still runs the fixture"
else
    cat "$D2OUT/softmmu.flat.log"
    bad "softmmu: the 1:1 module did not run the fixture"
fi
if grep -qx 'stack=ok high=no sum=ok data=0123456789abcdef' "$D2OUT/softmmu.flat.out.txt" \
        && grep -qx 'mmap=fail' "$D2OUT/softmmu.flat.out.txt" \
        && grep -qx 'brk=fail' "$D2OUT/softmmu.flat.out.txt"; then
    ok "softmmu: the 1:1 shape has no guest stack window and no mmap/brk window"
else
    cat "$D2OUT/softmmu.flat.out.txt" 2>/dev/null
    bad "softmmu: the 1:1 shape's guest report is not the expected one"
fi
if cmp -s "$d5_out" "$D2OUT/softmmu.flat.out.txt"; then
    bad "softmmu: --soft-mmu changed nothing"
else
    ok "softmmu: --soft-mmu is what gives the guest its own address space"
fi

say "D6: the string, xchg, movnti and SSE families run through the direct backend"
# The direct backend's own coverage of these families is what these legs pin.
# The reference is the native run of the same ELF: its stdout byte for byte and
# its exit status, which the fixtures derive from a checksum of every record
# they print, so a single wrong field moves both. The IR chain's leg for the
# same fixture is tests/insns.sh's `differential` (same native reference, same
# bytes), so direct == IR == native. The fixtures are built by tests/insns.sh,
# which runs earlier in this suite.
d6_case() {
    local tag=$1
    local elf=$2
    local native_rc=0
    local records=0
    local lifted_rc=0
    lock "$elf" >"$D2OUT/$tag.native.out" 2>"$D2OUT/$tag.native.err" \
        || native_rc=$?
    records=$(wc -l <"$D2OUT/$tag.native.out")
    if ! lock ./"$BUILD/x64lang" "$elf" -o "$D2OUT/$tag.wasm" \
            --backend=direct --soft-mmu --stats \
            >"$D2OUT/$tag.emit.out" 2>"$D2OUT/$tag.emit.err"; then
        cat "$D2OUT/$tag.emit.err"
        bad "$tag: --backend=direct --soft-mmu failed"
        return 1
    fi
    if grep -qE "$d2_stats_re" "$D2OUT/$tag.emit.err"; then
        ok "$tag: $(grep -E '^x64lang: stats backend=' "$D2OUT/$tag.emit.err" | tail -1)"
    else
        cat "$D2OUT/$tag.emit.err"
        bad "$tag: the direct stats line does not report unsupported_insns=0"
    fi
    if lock "$NODE" -e 'const b=require("node:fs").readFileSync(process.argv[1]);if(!WebAssembly.validate(b))process.exit(1)' \
            "$D2OUT/$tag.wasm"; then
        ok "$tag: the emitted module passes WebAssembly.validate"
    else
        bad "$tag: WebAssembly.validate rejected the emitted module"
    fi
    lock "$NODE" tests/direct_host.mjs "$D2OUT/$tag.wasm" \
        --expect-exit "$native_rc" --save-out "$D2OUT/$tag.direct.out" \
        --save-err "$D2OUT/$tag.direct.err" >"$D2OUT/$tag.host.log" 2>&1 \
        || lifted_rc=$?
    if [ "$lifted_rc" -eq 0 ]; then
        ok "$tag: the direct module exited $native_rc like the native run"
    else
        cat "$D2OUT/$tag.host.log"
        bad "$tag: the direct module did not exit $native_rc"
    fi
    if [ "$records" -gt 0 ] && cmp -s "$D2OUT/$tag.native.out" "$D2OUT/$tag.direct.out"; then
        ok "$tag: stdout is byte-for-byte the native run's ($records records)"
    else
        bad "$tag: stdout differs from the native run"
        diff -u "$D2OUT/$tag.native.out" "$D2OUT/$tag.direct.out" | head -20
    fi
    if cmp -s "$D2OUT/$tag.native.err" "$D2OUT/$tag.direct.err"; then
        ok "$tag: stderr is byte-for-byte the native run's"
    else
        bad "$tag: stderr differs from the native run"
    fi
    return 0
}
# strcov: cld/std and movs/stos/lods/scas/cmps at 1/2/4/8 bytes, with rep,
# repne, an overlapping forward and backward copy and DF=1 then DF=0.
d6_case strcov "$FIXTURES/strcov"
# xchg: 86/87 /r, register and memory forms at four widths, with and without
# the lock prefix, and the flags it must leave alone.
d6_case xchg "$FIXTURES/xchg"
# movnti: 0f c3 in all six encodings, with the bytes the store left behind and
# the five flags it must not touch.
d6_case movnti "$FIXTURES/movnti"
# addr67: the 0x67 address-size prefix, `mov (%eax),%rax` and friends plus the
# string family on ESI/EDI/ECX. The poison above bit 31 of every base register
# is what makes the truncation observable rather than merely arithmetic.
d6_case addr67 "$FIXTURES/addr67"
# wide16: the 0x66 operand-size family, and the one encoding in it that also
# carries 0x67 (67 66 c7 00: 32-bit addressing with a 16-bit immediate store).
d6_case wide16 "$FIXTURES/wide16"
# The x87 model on the direct path: the arithmetic/conversion fixture (flds/
# fstps/fldl/fstpl/fmuls/fiaddl and the 80-bit rounding they share), the integer
# fixture (fild/fist/ftstp m32/m64, fldcw/fnstcw), the constants and
# conditional moves, the compare group with the status-word bits around it, and
# the below-one conversions that are a direct-only superset of the IR model.
# x87.c itself stays IR-only: its fxsave/fxrstor 512-byte image is a named
# refusal here (see COVERAGE4.md), not a silent gap.
d6_case x87arith "$FIXTURES/x87arith"
d6_case x87int "$FIXTURES/x87int"
d6_case x87const "$FIXTURES/x87const"
d6_case x87cmp "$FIXTURES/x87cmp"
d6_case x87fist "$FIXTURES/x87fist"
# x87zero: the four ways an x87 result can be zero (0 * 1e9, x - trunc(x), a
# plain +0/-0 load, 0 + 0 and 0 / 1e9) plus the fmt_fp digit loop that reads
# them. Each record asserts the canonical encoding -- exponent field 0, sign
# kept -- and that fucomi equals +0 and fistp gives 0, which is what the
# unnormal zero (exponent 29 from 0 * 1e9) broke.
d6_case x87zero "$FIXTURES/x87zero"
# xsavedirect: xsave/xrstor/xsaveopt -- the legacy image, the XSTATE_BV merge
# at +512, and the per-component gating on EDX:EAX. Byte-compared against the
# native run by d6_case (see the fixture header).
d6_case xsavedirect "$FIXTURES/xsavedirect"
# The SSE/SSE2 families: integer packed ops and shuffles, packed and scalar FP,
# the packed conversions, the MXCSR rounding modes, and the sign masks.
d6_case sse "$FIXTURES/sse"
d6_case ssepack "$FIXTURES/ssepack"
d6_case ssefp2 "$FIXTURES/ssefp2"
d6_case ssecvt2 "$FIXTURES/ssecvt2"
d6_case cvtround "$FIXTURES/cvtround"
d6_case movmsk "$FIXTURES/movmsk"
# xorpd: xorps/xorpd on every lane-selection pattern the fixture prints, and the
# `not` forms its data setup runs through.
d6_case xorpd "$FIXTURES/xorpd"

say "D6: the multiply/divide, bit, scan, shift, cmpxchg and flag families"
# `wide16` used to belong to this note: it spells a 0x67 form, which the direct
# lowering refused by name until the address-size work landed, and it is now a
# d6_case above. `insns` is still not legible as a whole -- it spells a few forms
# the direct subset does not carry -- so its families stay covered by the IR leg
# in tests/insns.sh and by the i128/cdqo/bitops/bitscan/dblshift/alu_rev/cmpxchg
# set below, and the refusal it hits is reported, never skipped.
# i128: the 64x64 -> 128 products and the wide divides, which the direct backend
# computes from 32-bit halves instead of a 128-bit type.
d6_case i128 "$FIXTURES/i128"
# cdqo: cdq/cqo + idiv, the sign extension that feeds the signed divide.
d6_case cdqo "$FIXTURES/cdqo"
# divunits: div/idiv values at every width (8/16/32/64), unsigned and signed,
# divisor 1 and -1, a non-zero high half, inexact negative divisions and INT_MIN
# by a constant, with the five flags read after each divide.
d6_case divunits "$FIXTURES/divunits"
# bitops: bt/bts/btr/btc at every width, register and memory destinations, the
# register-offset bit string (including a negative offset), imm8 masking and the
# LOCK forms.
d6_case bitops "$FIXTURES/bitops"
# bitscan: bsf/bsr at every width, with the zero source whose destination must
# stay untouched and whose only defined flag is ZF.
d6_case bitscan "$FIXTURES/bitscan"
# dblshift: shld/shrd at every width, both count sources, a masked count of zero
# (no flag change) and counts past the operand width.
d6_case dblshift "$FIXTURES/dblshift"
# alu_rev: the `r, r/m` half of the group-1 direction bit with a memory source,
# including adc/sbb seeded from both carry states (clc/stc) and the 32-bit write
# that clears the upper half.
d6_case alu_rev "$FIXTURES/alu_rev"
# cmpxchg: the unlocked compare-and-exchange with a register and a memory
# destination at all four widths, both outcomes, all five flags.
d6_case cmpxchg "$FIXTURES/cmpxchg"
# nulljmp: a guarded direct `jmp 0` (an undefined weak function resolved to
# null), which must lift as the reason-4 trap, not refuse the function.
d6_case nulljmp "$FIXTURES/nulljmp"
# jmpind: `jmp *r/m64` whose target is another lifted function's entry -- an
# absolute .data table, a `lea`-taken address, a slot written at run time and the
# same address through `call *%rax`. The tail transfer pushes no return address,
# so the callee's `ret` has to land in the original caller: a doubled frame is a
# reason-8 mismatch, and a slot the module does not carry is a reason-4 trap.
d6_case jmpind "$FIXTURES/jmpind"
# ljmp/ljtab: the same interior-block re-entry from the setjmp/longjmp side.
# ljmp records a direct pair, a nested throw and sigsetjmp; ljtab jumps through
# a `static const void *const` table of label addresses, so the target is a
# block the image names only through a data word.
d6_case ljmp "$FIXTURES/ljmp"
d6_case ljtab "$FIXTURES/ljtab"

say "D6: cpuid answers the documented model through the direct backend"
# cpuid never matches the host (the guest is a fixed model, docs/semantics.md
# 2.10), so this leg compares the direct module's stdout with
# tests/expected/cpuid.out like the IR leg does, not with the native run.
if lock ./"$BUILD/x64lang" "$FIXTURES/cpuid" -o "$D2OUT/cpuid.wasm" \
        --backend=direct --soft-mmu --stats >"$D2OUT/cpuid.emit.out" \
        2>"$D2OUT/cpuid.emit.err"; then
    ok "cpuid: --backend=direct --soft-mmu emitted the module"
else
    cat "$D2OUT/cpuid.emit.err"
    bad "cpuid: the direct backend refused the cpuid fixture"
fi
if grep -qE "$d2_stats_re" "$D2OUT/cpuid.emit.err"; then
    ok "cpuid: $(grep -E '^x64lang: stats backend=' "$D2OUT/cpuid.emit.err" | tail -1)"
else
    bad "cpuid: the direct stats line does not report unsupported_insns=0"
fi
if lock "$NODE" tests/direct_host.mjs "$D2OUT/cpuid.wasm" --expect-exit 0 \
        --save-out "$D2OUT/cpuid.direct.out" >"$D2OUT/cpuid.host.log" 2>&1; then
    if cmp -s "$EXPECTED/cpuid.out" "$D2OUT/cpuid.direct.out"; then
        ok "cpuid: the direct module prints the documented leaves"
    else
        diff -u "$EXPECTED/cpuid.out" "$D2OUT/cpuid.direct.out" | head -20
        bad "cpuid: the direct module does not print the documented leaves"
    fi
else
    cat "$D2OUT/cpuid.host.log"
    bad "cpuid: the direct module did not exit 0"
fi
# xgetbv: the model advertises XSAVE|OSXSAVE (the cpuid leg above pins the word)
# and answers XCR0 = x87|SSE. The fixture prints only the fields a real host
# agrees on and asserts the AVX-state bit and the IFUNC-shaped gate inside
# itself, so native and direct stdout are comparable on any XSAVE-capable host.
d6_case xgetbv "$FIXTURES/xgetbv"

# d6_trap <tag> <fixture> <native status> <reason> <reason text>
# The direct backend's trap paths, mirroring tests/insns.sh's `trap_check`: the
# native run's status is recorded as evidence (a lifted run never reproduces a
# host signal) and the assertion is the module's exit 132, the reason number and
# the guest address in the diagnostic.
d6_trap() {
    local tag=$1
    local elf=$2
    local want=$3
    local reason=$4
    local text=$5
    local native_rc=0
    lock "$elf" >/dev/null 2>/dev/null || native_rc=$?
    if [ "$native_rc" -eq "$want" ]; then
        ok "$tag: the native run exits $native_rc (128 + signal)"
    else
        bad "$tag: the native run exits $native_rc, want $want"
    fi
    if ! lock ./"$BUILD/x64lang" "$elf" -o "$D2OUT/$tag.wasm" \
            --backend=direct --soft-mmu >"$D2OUT/$tag.emit.out" \
            2>"$D2OUT/$tag.emit.err"; then
        cat "$D2OUT/$tag.emit.err"
        bad "$tag: --backend=direct --soft-mmu failed"
        return 1
    fi
    if lock "$NODE" tests/direct_host.mjs "$D2OUT/$tag.wasm" --expect-exit 132 \
            --save-err "$D2OUT/$tag.direct.err" >"$D2OUT/$tag.host.log" 2>&1; then
        ok "$tag: the direct module exited 132 through @__x64_trap"
    else
        cat "$D2OUT/$tag.host.log"
        bad "$tag: the direct module did not exit 132"
    fi
    if grep -q "reason $reason ($text)" "$D2OUT/$tag.direct.err"; then
        ok "$tag: the diagnostic names reason $reason ($text)"
    else
        cat "$D2OUT/$tag.direct.err" 2>/dev/null
        bad "$tag: no 'reason $reason ($text)' in the trap report"
    fi
    return 0
}

say "D6: the divide error and the null branch trap through the direct backend"
# A zero divisor and a quotient that does not fit are both #DE: the native ELF
# dies with SIGFPE (136) and the direct module reports reason 2. The two widths
# take separate paths in the lowering (the 64-bit one is the shift/subtract
# loop), so both are run.
d6_trap divzero "$FIXTURES/divzero" 136 2 "divide error"
d6_trap idivovf "$FIXTURES/idivovf" 136 2 "divide error"
# The narrow forms of the same overflow: INT16_MIN / -1 and INT8_MIN / -1 take
# the 1/2-byte signed path, where the divisor has to be sign-extended out of its
# register before the quotient-fits test. Both fixtures are built by insns.sh's
# trap_check legs (the same $FIXTURES directory), like divzero and idivovf.
d6_trap idivovf16 "$FIXTURES/idivovf16" 136 2 "divide error"
d6_trap idivovf8 "$FIXTURES/idivovf8" 136 2 "divide error"
# xgetbv with a selector other than 0 is #GP(0): SIGSEGV (139) natively, reason 5
# through the direct module, and no state is read.
d6_trap xgetbv_gp "$FIXTURES/xgetbv_gp" 139 5 "privileged instruction"
# A 64-byte-misaligned XSAVE area is #GP(0): SIGSEGV (139) natively, reason 6
# (the packed-SSE alignment trap) through the direct module.
d6_trap xsavedirect_align "$FIXTURES/xsavedirect_align" 139 6 "misaligned SSE memory operand"
# A taken `jmp 0` has no callee: SIGSEGV natively (139), reason 4 here.
d6_trap nulljmp_live "$FIXTURES/nulljmp_live" 139 4 "unknown control-flow target"
# An indirect jump through a null pointer: the target names no lifted entry, so
# the dispatcher's lookup must miss and report the address (0) as `where`.
d6_trap jmpind_bad "$FIXTURES/jmpind_bad" 139 4 "unknown control-flow target"
# A longjmp whose saved rip is 0 names neither a lifted entry nor a named
# block: the pending-pc resolver must leave the address pending, unwind to the
# root frame and report it, never resume at a stale pc.
d6_trap ljmp_bad "$FIXTURES/ljmp_bad" 139 4 "unknown control-flow target"

# d6_model_trap <tag> <elf> <want status> [reason text]
# The direct backend's counterpart of tests/insns.sh's `model_trap_check`: for
# an encoding whose *native* behaviour depends on the host CPU there is nothing
# to compare, so the native run is recorded and the assertions are the module:
# it has to be emitted at all (unsupported_insns=0 in the stats line), run to
# the wanted status, and -- when a reason is given -- report that reason with
# the guest address. That is "it lifts, and the model's answer holds", never
# "the output equals the native one".
d6_model_trap() {
    local tag=$1
    local elf=$2
    local want=$3
    local text=${4:-}
    local native_rc=0
    lock "$elf" >/dev/null 2>/dev/null || native_rc=$?
    ok "$tag: the native run exits $native_rc (host CPU dependent, not asserted)"
    if ! lock ./"$BUILD/x64lang" "$elf" -o "$D2OUT/$tag.wasm" \
            --backend=direct --soft-mmu --stats >"$D2OUT/$tag.emit.out" \
            2>"$D2OUT/$tag.emit.err"; then
        cat "$D2OUT/$tag.emit.err"
        bad "$tag: --backend=direct --soft-mmu failed"
        return 1
    fi
    if grep -qE "$d2_stats_re" "$D2OUT/$tag.emit.err"; then
        ok "$tag: $(grep -E '^x64lang: stats backend=' "$D2OUT/$tag.emit.err" | tail -1)"
    else
        cat "$D2OUT/$tag.emit.err"
        bad "$tag: the direct stats line does not report unsupported_insns=0"
    fi
    if [ -n "$text" ]; then
        if ! lock "$NODE" tests/direct_host.mjs "$D2OUT/$tag.wasm" \
                --expect-exit "$want" --save-err "$D2OUT/$tag.direct.err" \
                >"$D2OUT/$tag.host.log" 2>&1; then
            cat "$D2OUT/$tag.host.log"
            bad "$tag: the direct module did not exit $want"
        fi
        if grep -q "reason 3 ($text)" "$D2OUT/$tag.direct.err"; then
            ok "$tag: the diagnostic names reason 3 ($text)"
        else
            cat "$D2OUT/$tag.direct.err" 2>/dev/null
            bad "$tag: no 'reason 3 ($text)' in the trap report"
        fi
    else
        if lock "$NODE" tests/direct_host.mjs "$D2OUT/$tag.wasm" \
                --expect-exit "$want" >"$D2OUT/$tag.host.log" 2>&1; then
            ok "$tag: the direct module exits $want (the model's arm ran, no trap)"
        else
            cat "$D2OUT/$tag.host.log"
            bad "$tag: the direct module did not exit $want"
        fi
    fi
    return 0
}

say "D6: rdpkru/wrpkru lift and trap through the direct backend (reason 3)"
# 0f 01 ee/ef are in chromium's pkey path. The model CPUID reports neither PKU
# nor OSPKE (tests/expected/cpuid.out's leaf 7 row is all zero), so both are
# #UD: they must decode and lower to the reason-3 trap, and the CPUID-gated
# fixture must never reach its rdpkru arm. Native behaviour is host dependent
# (SIGILL without PKU, a real rights read with it), hence d6_model_trap.
build_fixture pku.c rdpkru -DUSE_RDPKRU
build_fixture pku.c wrpkru -DUSE_WRPKRU
build_fixture pku_gate.c pku_gate
d6_model_trap rdpkru "$FIXTURES/rdpkru" 132 "undefined instruction"
d6_model_trap wrpkru "$FIXTURES/wrpkru" 132 "undefined instruction"
d6_model_trap pku_gate "$FIXTURES/pku_gate" 0

say "D6: a misaligned packed SSE operand traps through the direct backend"
# The native run dies with SIGSEGV (139); the lifted module must exit 132 with
# reason 6 and name the guest address, exactly like the IR chain's trap leg.
if lock ./"$BUILD/x64lang" "$FIXTURES/ssealign" -o "$D2OUT/ssealign.wasm" \
        --backend=direct --soft-mmu >"$D2OUT/ssealign.emit.out" \
        2>"$D2OUT/ssealign.emit.err"; then
    ok "ssealign: the direct backend emitted the misaligned-access fixture"
else
    cat "$D2OUT/ssealign.emit.err"
    bad "ssealign: the direct backend refused the misaligned-access fixture"
fi
if lock "$NODE" tests/direct_host.mjs "$D2OUT/ssealign.wasm" --expect-exit 132 \
        --save-err "$D2OUT/ssealign.direct.err" >"$D2OUT/ssealign.host.log" 2>&1; then
    ok "ssealign: the direct module exited 132 through @__x64_trap"
else
    cat "$D2OUT/ssealign.host.log"
    bad "ssealign: the direct module did not exit 132"
fi
if grep -q 'reason 6 (misaligned SSE memory operand)' "$D2OUT/ssealign.direct.err"; then
    ok "ssealign: the diagnostic names the misaligned-SSE reason"
else
    cat "$D2OUT/ssealign.direct.err" 2>/dev/null
    bad "ssealign: no 'misaligned SSE memory operand' text in the trap report"
fi

say "D2: --lift-all lifts the planned functions the reachable walk left out"
# The flag names what it does: the reachable walk no longer decides which
# functions are emitted, so a diagnostic in dead code is reported too. On a
# program whose functions are all reachable the artifact is byte-identical to
# the default one, which is the cheapest way to pin that the flag adds no bytes
# of its own.
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --backend=direct --lift-all \
        -o "$D2OUT/hello.liftall.wasm" --stats \
        >"$D2OUT/hello.liftall.out" 2>"$D2OUT/hello.liftall.err"; then
    ok "hello: --backend=direct --lift-all emitted the module"
else
    cat "$D2OUT/hello.liftall.err"
    bad "hello: --backend=direct --lift-all failed"
fi
if grep -qE "$d2_stats_re" "$D2OUT/hello.liftall.err"; then
    ok "hello: --lift-all keeps the direct stats line"
else
    bad "hello: --lift-all changed the direct stats line"
fi
if cmp -s "$D2OUT/hello.liftall.wasm" "$D2OUT/hello.wasm"; then
    ok "hello: --lift-all is byte-identical when every function is reachable"
else
    bad "hello: --lift-all changed the artifact of a fully reachable program"
fi

say "D2: the direct backend refuses what it does not implement"
for d2_bad in "--backend=bogus" "--backend" "--backend=direct --module"; do
    # shellcheck disable=SC2086
    if lock ./"$BUILD/x64lang" "$FIXTURES/hello" -o "$D2OUT/refused.wasm" $d2_bad \
            >"$D2OUT/refused.out" 2>"$D2OUT/refused.err"; then
        bad "['$d2_bad'] was accepted"
    elif grep -q '^x64lang: ' "$D2OUT/refused.err"; then
        ok "['$d2_bad'] is refused: $(head -1 "$D2OUT/refused.err")"
    else
        bad "['$d2_bad'] failed without an x64lang: diagnostic"
    fi
done
if lock ./"$BUILD/x64lang" "$FIXTURES/hello" --backend=direct \
        >"$D2OUT/noout.out" 2>"$D2OUT/noout.err"; then
    bad "--backend=direct without -o was accepted"
else
    ok "--backend=direct without -o: $(head -1 "$D2OUT/noout.err")"
fi

# wasm/module imports x64.decode (it walks the decoder's blocks) and c6c
# re-registers the test blocks of every imported module, so its -test run
# replays the decoder's table too. Assert this module's own tests by name and
# require that nothing else failed: a decoder-side failure stays the decoder's,
# and anything new in the direct backend is still caught here.
lock "$C6C" -I src -test src/x64/wasm/module.c6 >"$D2OUT/test-module.log" 2>&1
d2_missing=""
for d2_t in "整程序发射：合成的 syscall 函数成为一个完整模块" \
        "整程序发射：子集外指令是按地址、字节和名字报的编译错误" \
        "覆盖表来自下发的分派表：sse 在覆盖内，不是全部助记符" \
        "助记符名字表覆盖下发的每一个助记符" \
        "软 MMU 窗口表：guest 基址排序、紧凑宿主偏移、栈行定位" \
        "软 MMU 窗口表：重叠的窗口拒绝发射" \
        "软 MMU 模块：一个窗口查找函数、一张表和一件可运行的工件"; do
    grep -q "^PASS: $d2_t" "$D2OUT/test-module.log" || d2_missing="$d2_missing [$d2_t]"
done
if [ -z "$d2_missing" ]; then
    ok "wasm/module's own tests all pass ($(sed -n \
        's/^PASS: \(.*\)$/\1/p' "$D2OUT/test-module.log" | tail -1) etc.)"
else
    tail -30 "$D2OUT/test-module.log"
    bad "wasm/module unit tests missing or failing:$d2_missing"
fi
d2_other=$(grep '^FAIL: ' "$D2OUT/test-module.log" \
    | grep -v '^FAIL: x87 中未建模的形式按名字拒绝' || true)
if [ -z "$d2_other" ]; then
    ok "wasm/module's -test run has no failure besides the decoder's own"
else
    tail -30 "$D2OUT/test-module.log"
    bad "wasm/module's -test run has an unexpected failure: $d2_other"
fi
# ===========================================================================
# M3 legs (docs/m3-design.md §8.1-§8.6, §10 M3-A). The M1 legs above are
# unchanged and the M2 legs above are unchanged: every new failure also sets
# FAILED=1, so M3 cannot pass while M1 or M2 is red.
#
#   L20  npm pack twice: byte-identical tarball with no src/tests/docs
#   L21  unpack into node_modules: import 'x64lang/api' and 'x64lang'
#   L22  m3_api.sh: the main-thread API surface
#   L23  m3_args.sh: the native / process / legacy initial stack
#   L24  m3_worker.sh: the Node Worker protocol
#   L25  m3_chromium.sh: Chromium Worker parity (missing browser is a skip)
#   L26  m3_panel.sh: structured badcall / smc trap records
#   L27  m3_panel.sh: the lift-time badop adds only " in <symbol>"
#   L28  m3_notice.sh: --notice / --help / --version and NOTICE sync
#   L29  m3_cache.sh + m3_wasm_cache.sh: the lift and wasm caches
#   L30  budget.mjs: the §7.8 size and cold-start budgets
#   L31  ABI mismatch is readable and an M2-era IR still runs
#   L32  determinism: identical bytes, status and truncation across runs
#   L33  negative argv and sink inputs fail closed
#   L34  dispose / AbortSignal / timeoutMs leave no pending work
#   L35  package fields + LICENSE / NOTICE
#   L36  legacy rsp == 140737480032256 and native argc == 1
# ===========================================================================
M12_SKIPS=$skips
M3LOG="$BUILD/m3-gate"
lock rm -rf "$M3LOG"
lock mkdir -p "$M3LOG"

# m3_narrow <leg> <script> <pass-line>: run one narrow M3 acceptance script
# under the inherited flock, assert its exact PASS line, and count the ok/skip
# lines it printed. The log stays under build/m3-gate; a failure dumps its
# tail. A script that exits 0 without its PASS line is a failure, never a pass.
m3_narrow() {
    local leg=$1 script=$2 pass=$3
    local log="$M3LOG/L$leg-$(basename "$script" .sh).log"
    local nskips
    if lock ./"$script" >"$log" 2>&1; then
        if ! grep -qx "$pass" "$log"; then
            bad "L$leg $script exited 0 without '$pass' (log: $log)"
            return 1
        fi
        ok "L$leg $script: $pass ($(grep -c '^ok:' "$log") ok lines)"
        # The narrow scripts own their optional skip rules; surface and count
        # them so the final "N ok, M skip" cannot hide one (§8.6).
        nskips=$(grep -c '^skip:' "$log" || true)
        if [ "${nskips:-0}" -gt 0 ]; then
            grep '^skip:' "$log"
            skips=$((skips + nskips))
        fi
        return 0
    fi
    tail -40 "$log"
    bad "L$leg $script failed (log: $log)"
    return 1
}

# m3_evidence <leg> <description> <log> <exact line>: assert one line that the
# narrow harness printed. m3_api and m3_stream keep their per-check output in
# their WORK log rather than the script's stdout, so the gate reads the same
# evidence file the narrow test wrote; no assertion is synthesised here.
m3_evidence() {
    local leg=$1 what=$2 log=$3 line=$4
    if grep -Fqx -- "$line" "$log" 2>/dev/null; then
        ok "L$leg $what: ${line#ok: }"
    else
        bad "L$leg $what: missing '$line' in $log"
    fi
}

# --- L20: reproducible tarball with no sources -----------------------------
say "M3 L20: npm pack twice is byte-identical and ships no src/tests/docs"
M3_PACK_A="$M3LOG/pack-a"
M3_PACK_B="$M3LOG/pack-b"
mkdir -p "$M3_PACK_A" "$M3_PACK_B"

# m3_npm_pack <destination>: the same offline, script-free pack that
# tests/budget.mjs performs. The cache is pinned under $TMPDIR, so no
# user-home state is read and no network is available.
m3_npm_pack() {
    lock env npm_config_cache="$TMPDIR/npm-cache" \
        npm_config_offline=true npm_config_prefer_offline=true \
        npm_config_audit=false npm_config_fund=false \
        npm_config_update_notifier=false npm_config_loglevel=error \
        npm pack --json --pack-destination "$1" --ignore-scripts
}
m3_tgz_a=""
m3_tgz_b=""
if m3_npm_pack "$M3_PACK_A" >"$M3LOG/pack-a.json" 2>"$M3LOG/pack-a.err"; then
    m3_tgz_a=$(find "$M3_PACK_A" -maxdepth 1 -name '*.tgz' -print -quit)
    if [ -n "$m3_tgz_a" ]; then
        ok "L20 the first npm pack produced $(basename "$m3_tgz_a")"
    else
        bad "L20 the first npm pack produced no tarball"
    fi
else
    cat "$M3LOG/pack-a.err"
    bad "L20 the first npm pack failed"
fi
if m3_npm_pack "$M3_PACK_B" >"$M3LOG/pack-b.json" 2>"$M3LOG/pack-b.err"; then
    m3_tgz_b=$(find "$M3_PACK_B" -maxdepth 1 -name '*.tgz' -print -quit)
    if [ -n "$m3_tgz_b" ]; then
        ok "L20 the second npm pack produced $(basename "$m3_tgz_b")"
    else
        bad "L20 the second npm pack produced no tarball"
    fi
else
    cat "$M3LOG/pack-b.err"
    bad "L20 the second npm pack failed"
fi
if [ -n "$m3_tgz_a" ] && [ -n "$m3_tgz_b" ]; then
    if cmp -s "$m3_tgz_a" "$m3_tgz_b"; then
        ok "L20 two packs are byte-identical ($(stat -c %s "$m3_tgz_a") bytes)"
    else
        bad "L20 two packs into different directories differ"
    fi
    m3_sha_a=$(sha256sum "$m3_tgz_a" | awk '{print $1}')
    m3_sha_b=$(sha256sum "$m3_tgz_b" | awk '{print $1}')
    if [ "$m3_sha_a" = "$m3_sha_b" ]; then
        ok "L20 the tarball sha256 is $m3_sha_a on both packs"
    else
        bad "L20 the tarball sha256 differs: $m3_sha_a vs $m3_sha_b"
    fi
    if tar -tzf "$m3_tgz_a" >"$M3LOG/tar-list.txt" 2>"$M3LOG/tar.err"; then
        if grep -qE '^package/(src|tests|docs|scripts|build)/' \
                "$M3LOG/tar-list.txt"; then
            grep -nE '^package/(src|tests|docs|scripts|build)/' \
                "$M3LOG/tar-list.txt" | head -5
            bad "L20 the tarball ships a source/test/doc tree"
        else
            ok "L20 the tarball ships no src/, tests/, docs/, scripts/ or build/"
        fi
        if grep -q 'node_modules' "$M3LOG/tar-list.txt"; then
            bad "L20 the tarball leaks node_modules"
        else
            ok "L20 the tarball has no node_modules member"
        fi
        m3_missing=""
        for m3_member in package/package.json package/js/api.mjs package/LICENSE \
                package/NOTICE wasm/x64_runtime.c; do
            case "$m3_member" in
            wasm/*) m3_member="package/$m3_member" ;;
            esac
            grep -Fqx "$m3_member" "$M3LOG/tar-list.txt" \
                || m3_missing="$m3_missing $m3_member"
        done
        if [ -z "$m3_missing" ]; then
            ok "L20 the tarball carries package.json, js/api.mjs, LICENSE, NOTICE and the runtime"
        else
            bad "L20 the tarball is missing:$m3_missing"
        fi
    else
        cat "$M3LOG/tar.err"
        bad "L20 tar -tzf cannot list the tarball"
    fi
else
    bad "L20 cannot compare the tarballs: a pack is missing"
fi

# --- L21: the packed package imports with zero dependencies -----------------
say "M3 L21: the tarball imports as a zero-dependency package"
M3_PKG="$M3LOG/pkg"
if [ -n "$m3_tgz_a" ]; then
    rm -rf "$M3_PKG"
    mkdir -p "$M3_PKG/node_modules"
    if tar -xzf "$m3_tgz_a" -C "$M3_PKG/node_modules" \
            && mv "$M3_PKG/node_modules/package" "$M3_PKG/node_modules/x64lang"; then
        ok "L21 extracted the tarball into a temporary node_modules/x64lang"
    else
        bad "L21 cannot extract the tarball into node_modules/x64lang"
    fi
    cat >"$M3_PKG/check_imports.mjs" <<'PACKAGE_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L21: import the packed package the way a user
 * does (docs/m3-design.md §3.1-§3.3, §8.4 L21). */
import { readFileSync, readdirSync } from 'node:fs';

import * as api from 'x64lang/api';
import * as root from 'x64lang';

const WANTED = {
    createRuntime: 'function',
    createWorkerRuntime: 'function',
    createNodeWorkerFactory: 'function',
    createBrowserWorkerFactory: 'function',
    workerUrl: 'object',
    X64Exit: 'function',
    X64TrapError: 'function',
    X64HostError: 'function',
};
let failed = 0;

function check(condition, text) {
    if (condition) {
        console.log(`check: ${text}`);
    } else {
        console.error(`FAIL: ${text}`);
        failed += 1;
    }
}

for (const [label, exports] of [['x64lang/api', api], ['x64lang', root]]) {
    for (const [name, kind] of Object.entries(WANTED))
        check(typeof exports[name] === kind, `${label} exports ${name} (${kind})`);
}
check(root.createRuntime === api.createRuntime,
    'the root and /api entries share one createRuntime');
const pkg = JSON.parse(readFileSync(
    new URL('./node_modules/x64lang/package.json', import.meta.url), 'utf8'));
check(pkg.dependencies !== undefined && Object.keys(pkg.dependencies).length === 0,
    'the packed package declares zero runtime dependencies');
check(pkg.devDependencies !== undefined
    && Object.keys(pkg.devDependencies).length === 0,
    'the packed package declares zero dev dependencies');
let nested = [];
try {
    nested = readdirSync(new URL('./node_modules/x64lang/node_modules',
        import.meta.url));
} catch {
    nested = [];
}
check(nested.length === 0, 'the packed package carries no nested node_modules');
if (failed !== 0)
    process.exit(1);
console.log('PASS: package imports');
PACKAGE_MJS_EOF
    if lock "$NODE" "$M3_PKG/check_imports.mjs" >"$M3LOG/L21-imports.log" 2>&1 \
            && grep -qx 'PASS: package imports' "$M3LOG/L21-imports.log"; then
        ok "L21 import('x64lang/api') and import('x64lang') expose the documented surface"
    else
        cat "$M3LOG/L21-imports.log"
        bad "L21 the packed package does not import"
    fi
else
    bad "L21 no tarball from L20 to import"
fi

# --- L22: the main-thread API and streaming --------------------------------
# m3_stream.sh is the M3-4 half of the same API card; its harness log is the
# evidence L32/L33/L34 assert below.
say "M3 L22: the main-thread API and streaming"
m3_narrow 22 tests/m3_api.sh 'PASS: m3 api'
m3_narrow 22 tests/m3_stream.sh 'PASS: m3 stream'

# --- L23: the native / process / legacy initial stack ----------------------
say "M3 L23: the initial stack (native / process / legacy)"
m3_narrow 23 tests/m3_args.sh 'PASS: m3 args'

# --- L24: the Node Worker protocol -----------------------------------------
say "M3 L24: the Node Worker protocol"
m3_narrow 24 tests/m3_worker.sh 'PASS: m3 worker'

# --- L25: Chromium Worker parity (the one allowed M3 skip) -----------------
say "M3 L25: Chromium Worker parity"
M3_CHROMIUM_LOG="$M3LOG/L25-m3_chromium.log"
if command -v "$X64LANG_CHROMIUM" >/dev/null 2>&1; then
    m3_have_chromium=1
else
    m3_have_chromium=0
fi
# Chromium keeps its process-singleton socket in $TMPDIR, and Linux caps
# sun_path at 107 bytes. In a deep worktree the gate's $TMPDIR plus Chromium's
# ~45-byte ".org.chromium.Chromium.XXXXXX/SingletonSocket" suffix exceeds that,
# and every launch dies with SIGTRAP before DevToolsActivePort. $TMPDIR exists
# for c6c's file writes (§8.1), not for the browser, so only when the path is
# too long unset it for this leg and let Chromium use the host default. The
# shared checkout's shorter path keeps $TMPDIR.
m3_chromium_cmd="./tests/m3_chromium.sh"
if [ $(( ${#TMPDIR} + 45 )) -gt 107 ]; then
    m3_chromium_cmd="env -u TMPDIR ./tests/m3_chromium.sh"
fi
if lock $m3_chromium_cmd >"$M3_CHROMIUM_LOG" 2>&1; then
    if ! grep -qx 'PASS: m3 chromium' "$M3_CHROMIUM_LOG"; then
        bad "L25 tests/m3_chromium.sh exited 0 without 'PASS: m3 chromium'"
    elif [ "$m3_have_chromium" -eq 0 ]; then
        # §8.5: a genuinely missing browser is a counted skip, not a pass.
        skip "L25 Chromium is not installed ($X64LANG_CHROMIUM); \
the offline server checks passed"
    elif grep -q '^skip: chromium not found' "$M3_CHROMIUM_LOG"; then
        bad "L25 Chromium is on PATH but the parity leg skipped it"
    else
        ok "L25 tests/m3_chromium.sh: PASS: m3 chromium \
($(grep -c '^ok:' "$M3_CHROMIUM_LOG") ok lines)"
        m3_evidence 25 "Chromium parity" "$M3_CHROMIUM_LOG" \
            'ok: the Chromium Worker result is byte-identical to Node'
    fi
else
    tail -40 "$M3_CHROMIUM_LOG"
    bad "L25 tests/m3_chromium.sh failed (present but broken is a failure)"
fi

# --- L26: structured trap records ------------------------------------------
say "M3 L26: structured badcall / smc trap records"
m3_narrow 26 tests/m3_panel.sh 'PASS: m3 panel'
m3_evidence 26 "badcall reason" "$M3LOG/L26-m3_panel.log" \
    'ok: where is 0xdeadbeef'
m3_evidence 26 "record kind" "$M3LOG/L26-m3_panel.log" \
    'ok: the record kind is trap'
m3_evidence 26 "smc panel" "$M3LOG/L26-m3_panel.log" \
    'ok: the panel has the write line and exit 132'

# --- L27: lift-time badop appends the symbol -------------------------------
say "M3 L27: lift-time badop appends ' in <symbol>'"
m3_evidence 27 "badop symbol" "$M3LOG/L26-m3_panel.log" \
    'ok: the appended symbol is _start'
m3_evidence 27 "badop bytes" "$M3LOG/L26-m3_panel.log" \
    'ok: the unsupported byte list is still [06]'
m3_evidence 27 "badop text" "$M3LOG/L26-m3_panel.log" \
    "ok: the error is byte-identical to the M1 line plus ' in _start'"

# --- L28: the notice / help / version surface ------------------------------
say "M3 L28: --notice / --help / --version"
m3_narrow 28 tests/m3_notice.sh 'PASS: m3 notice'

# --- L29: the lift cache and the Node wasm cache ---------------------------
say "M3 L29: the lift cache and the Node wasm cache"
m3_narrow 29 tests/m3_cache.sh 'PASS: m3 cache'
m3_narrow 29 tests/m3_wasm_cache.sh 'PASS: m3 wasm cache'

# --- L30: the §7.8 budgets -------------------------------------------------
say "M3 L30: the §7.8 size and cold-start budgets"
if lock "$NODE" tests/budget.mjs "$PWD" "$PWD/$BUILD" \
        >"$M3LOG/L30-budget.log" 2>&1 \
        && grep -qx 'PASS: m3 budget' "$M3LOG/L30-budget.log"; then
    ok "L30 tests/budget.mjs: PASS: m3 budget \
($(grep -c '^ok:' "$M3LOG/L30-budget.log") budget checks)"
else
    tail -40 "$M3LOG/L30-budget.log"
    bad "L30 tests/budget.mjs failed or lost its PASS line"
fi

# --- L31: An ABI mismatch is readable and an M2-era IR still runs ----------
say "M3 L31: an ABI mismatch is readable and an M2-era IR still runs"
m3_evidence 31 "M2-era IR" "$M3LOG/L26-m3_panel.log" \
    'ok: the M2-era wasm still runs and exits 0'
m3_evidence 31 "M2-era stdout" "$M3LOG/L26-m3_panel.log" \
    'ok: the M2-era wasm stdout is unchanged'
m3_evidence 31 "runtime ABI" "$M3LOG/L26-m3_panel.log" \
    'ok: the M3 runtime still reports ABI 3'
cat >"$M3LOG/abi3.c" <<'ABI3_C_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L31: program ABI 3 against runtime ABI 2. */
int x64_program_abi(void) { return 3; }
int x64_runtime_abi(void) { return 2; }
int _start(void) { return 0; }
ABI3_C_EOF
m3_abi_ready=0
if lock "$CLANG" --target=wasm32 -O1 -nostdlib -Wl,--no-entry \
        -Wl,--export=_start -Wl,--export=x64_program_abi \
        -Wl,--export=x64_runtime_abi -Wl,--export-memory \
        "$M3LOG/abi3.c" -o "$M3LOG/abi3.wasm" \
        >"$M3LOG/abi3-build.log" 2>&1; then
    ok "L31 built the program-ABI-3 / runtime-ABI-2 wasm"
    m3_abi_ready=1
else
    cat "$M3LOG/abi3-build.log"
    bad "L31 cannot build the ABI-mismatch wasm"
fi
cat >"$M3LOG/L31-abi.mjs" <<'ABI_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L31: drive the ABI gate in js/core.mjs. */
import { readFileSync } from 'node:fs';

import { createRuntime, X64HostError } from '../../js/api.mjs';

const [wasmPath] = process.argv.slice(2);
const err = [];
const runtime = await createRuntime({
    wasm: readFileSync(wasmPath),
    stdout: { write() {} },
    stderr: { write(bytes) { err.push(Buffer.from(bytes)); } },
});
const result = await runtime.run();
const text = Buffer.concat(err).toString('utf8');
let failed = 0;

function check(condition, label) {
    if (condition) {
        console.log(`check: ${label}`);
    } else {
        console.error(`FAIL: ${label}`);
        failed += 1;
    }
}

check(result.exitCode === 1, 'the ABI mismatch exits 1');
check(result.error instanceof X64HostError && result.error.code === 'abi',
    'the error is X64HostError code=abi');
check(text.includes('this wasm was built for runtime ABI 3'),
    'stderr names program ABI 3 against runtime ABI 2');
check(text.includes('rebuild it with scripts/build-wasm.sh'),
    'stderr carries the rebuild hint');
if (failed !== 0)
    process.exit(1);
console.log('PASS: abi mismatch');
ABI_MJS_EOF
if [ "$m3_abi_ready" -eq 1 ]; then
    if lock "$NODE" "$M3LOG/L31-abi.mjs" "$M3LOG/abi3.wasm" \
            >"$M3LOG/L31-abi.log" 2>&1 \
            && grep -qx 'PASS: abi mismatch' "$M3LOG/L31-abi.log"; then
        ok "L31 the ABI mismatch is X64HostError code=abi with the rebuild hint"
    else
        cat "$M3LOG/L31-abi.log"
        bad "L31 the ABI mismatch is not the documented error"
    fi
fi

# --- L32: determinism ------------------------------------------------------
say "M3 L32: determinism across runs and lifts"
m3_evidence 32 "stream determinism" "$BUILD/m3-stream/stream_main.log" \
    'ok: two fresh runtimes produce identical stdout, stderr and exitCode'
m3_evidence 32 "stable truncation" "$BUILD/m3-stream/stream_main.log" \
    'ok: truncated flags are stable across runs'
m3_evidence 32 "deterministic lift" "$M3LOG/L26-m3_panel.log" \
    'ok: two lifts of the same ELF are byte-identical'
m3_evidence 32 "cross-engine argv" "$M3LOG/L23-m3_args.log" \
    'ok: native fallback output is byte-for-byte the gcc argv=[x64lang] output'
m3_evidence 23 "AT_RANDOM" "$M3LOG/L23-m3_args.log" \
    'ok: lifted wasm AT_RANDOM: present, 16 readable bytes, stable and disjoint'

# --- L33: negative argv and sink inputs fail closed ------------------------
say "M3 L33: negative argv and sink inputs fail closed"
m3_evidence 33 "argv validation" "$M3LOG/L23-m3_args.log" \
    'ok: 13 validation cases, 0 failures'
m3_evidence 33 "argv budget" "$M3LOG/L23-m3_args.log" \
    'ok: argc257: fail closed with exit 1'
m3_evidence 33 "NUL argv" "$M3LOG/L23-m3_args.log" \
    'ok: nulInside: fail closed with exit 1'
m3_evidence 33 "bad stdout" "$BUILD/m3-api/api_main.log" \
    'ok: a non-sink stdout is rejected (code=options)'
m3_evidence 33 "throwing sink" "$BUILD/m3-stream/stream_main.log" \
    'ok: the first sink throw is recorded as host/stdout/EIO'
m3_evidence 33 "sink -EIO" "$BUILD/m3-stream/stream_main.log" \
    'ok: the guest observes -EIO (251 after & 0xff)'

# --- L34: dispose / abort / timeout ----------------------------------------
say "M3 L34: dispose, abort and timeout leave no pending work"
m3_evidence 34 "dispose idempotent" "$M3LOG/L24-m3_worker.log" \
    'ok: dispose() is idempotent after the run'
m3_evidence 34 "worker abort" "$M3LOG/L24-m3_worker.log" \
    'ok: aborting a real spinning worker resolves aborted'
m3_evidence 34 "worker timeout" "$M3LOG/L24-m3_worker.log" \
    'ok: timeoutMs terminates a spinning worker and resolves timeout'
m3_evidence 34 "main abort" "$BUILD/m3-stream/stream_main.log" \
    'ok: an already-aborted signal resolves exit 1 / aborted'
m3_evidence 34 "main timeout" "$BUILD/m3-stream/stream_main.log" \
    'ok: timeoutMs=1 stops a guest at the clock_gettime boundary'
m3_evidence 34 "disposed runtime" "$BUILD/m3-api/api_main.log" \
    'ok: dispose is idempotent and a later run is disposed (code=disposed)'

# --- L35: package fields + LICENSE -----------------------------------------
say "M3 L35: the package fields and the license"
cat >"$M3LOG/L35-package.mjs" <<'L35_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L35: the §3.1 package fields and LICENSE. */
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2];
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
const license = readFileSync(join(root, 'LICENSE'), 'utf8');
let failed = 0;

function check(condition, label) {
    if (condition) {
        console.log(`check: ${label}`);
    } else {
        console.error(`FAIL: ${label}`);
        failed += 1;
    }
}

check(pkg.private === true, 'package.json is private');
check(pkg.type === 'module', 'package.json type=module');
check(pkg.version === '0.4.0-m3', 'version is 0.4.0-m3');
check(pkg.license === 'MIT', 'license is MIT');
check(pkg.dependencies !== undefined && Object.keys(pkg.dependencies).length === 0,
    'runtime dependencies are empty');
check(pkg.devDependencies !== undefined
    && Object.keys(pkg.devDependencies).length === 0,
    'dev dependencies are empty');
check(pkg.engines !== undefined && /^>=\s*20(?:\.|$)/.test(pkg.engines.node),
    'engines.node is >=20');
check(license.includes('MIT License')
    && license.includes('Permission is hereby granted'),
    'LICENSE carries the MIT text');
check(existsSync(join(root, 'NOTICE'))
    && readFileSync(join(root, 'NOTICE'), 'utf8').trim().length > 0,
    'NOTICE exists');
if (failed !== 0)
    process.exit(1);
console.log('PASS: package fields');
L35_MJS_EOF
if lock "$NODE" "$M3LOG/L35-package.mjs" "$PWD" >"$M3LOG/L35-package.log" 2>&1 \
        && grep -qx 'PASS: package fields' "$M3LOG/L35-package.log"; then
    ok "L35 private, type=module, version 0.4.0-m3, zero deps, MIT LICENSE, node>=20"
else
    cat "$M3LOG/L35-package.log"
    bad "L35 the package fields or LICENSE are wrong"
fi

# --- L36: native and legacy rsp compatibility ------------------------------
say "M3 L36: legacy rsp is 140737480032256 and native argc is 1"
M3_RSP="$M3LOG/args-rsp"
m3_rsp_ready=0
if lock "$GCC" $FIXTURE_FLAGS -DM3_DUMP_RSP tests/fixtures/m3/args.c \
        -o "$M3_RSP" >"$M3LOG/L36-gcc.log" 2>&1; then
    ok "L36 gcc built the -DM3_DUMP_RSP args fixture"
    if lock ./"$BUILD/x64lang" --backend=ir "$M3_RSP" -o "$M3_RSP.ll" \
            >"$M3LOG/L36-lift.log" 2>&1 \
            && lock ./scripts/build-wasm.sh "$M3_RSP.ll" "$M3_RSP.wasm" \
                >"$M3LOG/L36-wasm.log" 2>&1 \
            && lock ./scripts/build-wasm.sh --native "$M3_RSP.ll" "$M3_RSP.native" \
                >"$M3LOG/L36-native.log" 2>&1; then
        ok "L36 lifted and linked the dump-rsp fixture for wasm32 and native"
        m3_rsp_ready=1
    else
        cat "$M3LOG/L36-wasm.log" "$M3LOG/L36-native.log" 2>/dev/null
        bad "L36 cannot lift or link the dump-rsp fixture"
    fi
else
    cat "$M3LOG/L36-gcc.log"
    bad "L36 cannot build the -DM3_DUMP_RSP args fixture"
fi
cat >"$M3LOG/L36-run.mjs" <<'L36_MJS_EOF'
/* SPDX-License-Identifier: MIT */
/* Generated by tests/run.sh L36: run the dump-rsp fixture in legacy mode. */
import { readFileSync, writeFileSync } from 'node:fs';

import { createRuntime } from '../../js/api.mjs';

const [wasmPath, outPath, errPath] = process.argv.slice(2);
const out = [];
const err = [];
const runtime = await createRuntime({
    wasm: readFileSync(wasmPath),
    stdin: new Uint8Array(0),
    stdout: { write(bytes) { out.push(Buffer.from(bytes)); } },
    stderr: { write(bytes) { err.push(Buffer.from(bytes)); } },
});
const result = await runtime.run();
writeFileSync(outPath, Buffer.concat(out));
writeFileSync(errPath, Buffer.concat(err));
console.log(`exit=${result.exitCode}`);
L36_MJS_EOF
if [ "$m3_rsp_ready" -eq 1 ]; then
    if lock "$NODE" "$M3LOG/L36-run.mjs" "$M3_RSP.wasm" \
            "$M3LOG/L36-legacy.out" "$M3LOG/L36-legacy.err" \
            >"$M3LOG/L36-legacy.exit" 2>"$M3LOG/L36-legacy.log" \
            && [ "$(cat "$M3LOG/L36-legacy.exit")" = "exit=42" ] \
            && cmp -s "$M3LOG/L36-legacy.out" "$EXPECTED/m3/args-rsp-legacy.out" \
            && [ ! -s "$M3LOG/L36-legacy.err" ]; then
        m3_legacy_hex=$(sed -n 's/^rsp=//p' "$M3LOG/L36-legacy.out")
        if [ -n "$m3_legacy_hex" ] \
                && [ "$((0x$m3_legacy_hex))" -eq 140737480032256 ]; then
            ok "L36 legacy rsp is $m3_legacy_hex (140737480032256) and the fixture returns 42"
        else
            bad "L36 legacy rsp is '$m3_legacy_hex', want 140737480032256"
        fi
    else
        cat "$M3LOG/L36-legacy.log"
        bad "L36 legacy dump-rsp run: exit $(cat "$M3LOG/L36-legacy.exit" 2>/dev/null), \
output $(cat "$M3LOG/L36-legacy.out" 2>/dev/null)"
    fi
    m3_native_rc=0
    lock env -i "$M3_RSP.native" >"$M3LOG/L36-native.out" \
        2>"$M3LOG/L36-native.err" || m3_native_rc=$?
    if [ "$m3_native_rc" -eq 42 ] \
            && cmp -s "$M3LOG/L36-native.out" "$EXPECTED/m3/args-rsp-native.out" \
            && [ ! -s "$M3LOG/L36-native.err" ]; then
        ok "L36 lifted native rsp is 00007fffff80ff20 and the fixture returns 42"
    else
        bad "L36 lifted native run: exit $m3_native_rc, \
output $(cat "$M3LOG/L36-native.out" 2>/dev/null)"
    fi
    if [ -f "$BUILD/m3-args/args-native.out" ] \
            && [ "$(sed -n 1p "$BUILD/m3-args/args-native.out")" = "argc=1" ] \
            && [ "$(sed -n 2p "$BUILD/m3-args/args-native.out")" = "argv[0]=x64lang" ]; then
        ok "L36 native fallback argc is 1 with argv[0]=x64lang"
    else
        bad "L36 native fallback argv is not argc=1 / argv[0]=x64lang"
    fi
fi

# ===========================================================================
# M4 legs (M4-1/M4-2). The cross-backend evidence is required: unlike the M3
# legs, a skip here is a failure, because a PASS: x64lang M4 must mean that
# the aarch64 and riscv64 binaries really ran under qemu.
#
#   L37  tests/m4_cross.sh: hello/sumloop agree on x86-64 + aarch64 + riscv64
#        (qemu) + wasm32, with reproducible links and the documented exits
#   L38  tests/m4_atomics.sh: LOCK/xchg/mfence agree on the same four backends
#   L39  tests/program_module.sh: a whole static program lifts to ONE loadable
#        program module (--program-module, imported Memory+Table), runs `_start`
#        with the same stdout/exit as the monolithic path, and two program
#        modules plus one DSO coexist in one Memory and one Table
# ===========================================================================
M4_SKIPS=0

# m4_narrow <leg> <script> <pass-line>: the M4 evidence is mandatory. Run the
# narrow script under the inherited flock, require its exact PASS line, count
# its ok lines, and turn any skip into a failure: qemu/clang are requirements
# of this gate, not optional tools. A log stays under build/m3-gate and a
# failure dumps its tail.
m4_narrow() {
    local leg=$1 script=$2 pass=$3
    local log="$M3LOG/L$leg-$(basename "$script" .sh).log"
    local nskips
    if lock ./"$script" >"$log" 2>&1; then
        if ! grep -qx "$pass" "$log"; then
            bad "L$leg $script exited 0 without '$pass' (log: $log)"
            return 1
        fi
        nskips=$(grep -c '^skip:' "$log" || true)
        if [ "${nskips:-0}" -gt 0 ]; then
            grep '^skip:' "$log"
            skips=$((skips + nskips))
            M4_SKIPS=$((M4_SKIPS + nskips))
            bad "L$leg $script skipped $nskips required M4 leg(s) (log: $log)"
            return 1
        fi
        ok "L$leg $script: $pass ($(grep -c '^ok:' "$log") ok lines)"
        return 0
    fi
    tail -40 "$log"
    bad "L$leg $script failed; the M4 evidence is required (log: $log)"
    return 1
}

# --- M4 L37: the cross-backend differential --------------------------------
say "M4 L37: hello/sumloop agree on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32"
m4_narrow 37 tests/m4_cross.sh 'PASS: m4 cross'

# --- M4 L38: the atomic subset on every backend ----------------------------
say "M4 L38: LOCK/xchg/mfence agree on x86-64, aarch64 (qemu), riscv64 (qemu) and wasm32"
m4_narrow 38 tests/m4_atomics.sh 'PASS: m4 atomics'

# --- M4 L39: a whole program as one loadable module ------------------------
say "M4 L39: a static program lifts to one loadable program module (--program-module)"
m4_narrow 39 tests/program_module.sh 'PASS: program module'

# ===========================================================================
# M4 L40-L42: the C99 backend gate. docs/c99-design.md §7.2/§7.4 names the
# three legs: the core differential, the parser roundtrip (16 checked-in IR
# files), and the sliced build (--max-ops 1) agreeing with both the default
# slicing and the native reference. Like L37-L39 these are required: a missing
# --backend=c99 or llvm-as is a failure, never a skip. The translator is still
# under construction, so these legs are expected to be red today; the gate
# must say so instead of passing silently.
# ===========================================================================

# c99_narrow <leg> <label> <pass-regex> <log> <command...>: run one child
# harness under the inherited lock, require its PASS line, count its ok lines,
# and dump the last 40 lines on failure. No skip path exists here.
c99_narrow() {
    local leg=$1 label=$2 pass_re=$3 log=$4
    shift 4
    local line
    if lock "$@" >"$log" 2>&1; then
        line=$(grep -E "$pass_re" "$log" | tail -1)
        if [ -n "$line" ]; then
            ok "L$leg $label: $line ($(grep -c '^ok:' "$log") ok lines)"
            return 0
        fi
        tail -40 "$log"
        bad "L$leg $label exited 0 without a line matching /$pass_re/ (log: $log)"
        return 1
    fi
    tail -40 "$log"
    bad "L$leg $label failed; this leg is required (log: $log)"
    return 1
}

# --- M4 L40: the C99 core differential -------------------------------------
say "M4 L40: c99 backend core differential (tests/c99/run.sh --core)"
c99_narrow 40 "tests/c99/run.sh --core" \
    '^PASS: c99 backend \([0-9]+ ok lines\)$' \
    "$M3LOG/L40-c99-core.log" ./tests/c99/run.sh --core

# --- M4 L41: the parser roundtrip ------------------------------------------
# tests/ir/roundtrip.sh itself treats a missing llvm-as as "unchecked" and
# exits 0; this leg makes the tool mandatory, as docs/coding-style.md §11
# requires, and then requires every checked-in .ll to be a fixed point that
# llvm-as accepts.
say "M4 L41: parser roundtrip over tests/ir (16 files) with llvm-as"
llvm_as=${LLVM_AS:-}
if [ -z "$llvm_as" ]; then
    for cand in $(ls -d /usr/lib/llvm-*/bin/llvm-as 2>/dev/null | sort -rV); do
        if [ -x "$cand" ]; then llvm_as=$cand; break; fi
    done
fi
if [ -z "$llvm_as" ]; then
    llvm_as=$(command -v llvm-as 2>/dev/null || true)
fi
if [ -z "$llvm_as" ]; then
    bad "L41 llvm-as is missing; the parser roundtrip's IR acceptance is required (set LLVM_AS=...)"
else
    nir=0
    for f in tests/ir/*.ll; do
        if [ -e "$f" ]; then nir=$((nir + 1)); fi
    done
    log="$M3LOG/L41-roundtrip.log"
    if lock env LLVM_AS="$llvm_as" ./tests/ir/roundtrip.sh >"$log" 2>&1; then
        rpass=$(sed -n 's/^roundtrip: \([0-9][0-9]*\) passed, [0-9][0-9]* failed, [0-9][0-9]* unchecked$/\1/p' "$log" | tail -1)
        rfail=$(sed -n 's/^roundtrip: [0-9][0-9]* passed, \([0-9][0-9]*\) failed, [0-9][0-9]* unchecked$/\1/p' "$log" | tail -1)
        runchecked=$(sed -n 's/^roundtrip: [0-9][0-9]* passed, [0-9][0-9]* failed, \([0-9][0-9]*\) unchecked$/\1/p' "$log" | tail -1)
        if [ "${rpass:-0}" -eq "$nir" ] && [ "${rfail:-1}" -eq 0 ] \
                && [ "${runchecked:-1}" -eq 0 ] && [ "$nir" -ge 16 ]; then
            ok "L41 tests/ir/roundtrip.sh: $rpass/$nir .ll files are byte-exact fixed points; llvm-as accepted every printed module"
        else
            tail -40 "$log"
            bad "L41 roundtrip: ${rpass:-?} passed, ${rfail:-?} failed, ${runchecked:-?} unchecked, want $nir/0/0 (llvm-as: $llvm_as)"
        fi
    else
        tail -40 "$log"
        bad "L41 tests/ir/roundtrip.sh failed (log: $log)"
    fi
fi

# --- M4 L42: the slice-invariance leg --------------------------------------
say "M4 L42: c99 backend sliced build (--max-ops 1) agrees with default and native"
c99_narrow 42 "tests/c99/run.sh --slice-invariance" \
    '^PASS: c99 backend \([0-9]+ ok lines\)$' \
    "$M3LOG/L42-c99-slice.log" ./tests/c99/run.sh --slice-invariance

# --- verdict ---------------------------------------------------------------
# Close the transcript pipe first: after `wait` every ok: line above has been
# written both to the caller and to $GATE_LOG, so the counts below are exact.
exec 1>&3 2>&3 3>&-
wait
rm -f "$GATE_FIFO"
total_ok=$(grep -c '^ok:' "$GATE_LOG")
m12_ok=$(awk '/^== M3 L20:/{exit} /^ok:/{n++} END{print n+0}' "$GATE_LOG")
# M4 starts at its first say() marker, so its ok lines cannot be folded into
# M3 and a missing M4 section cannot pass as the M3 count.
m4_ok=$(awk '/^== M4 L37:/{m4=1} m4 && /^ok:/{n++} END{print n+0}' "$GATE_LOG")
m3_ok=$((total_ok - m12_ok - m4_ok))
# Every ok() call must leave exactly one ok: line in the transcript; the
# child harnesses may add more (that is the M1/M2 baseline), never fewer.
if [ "$total_ok" -lt "$OKS" ]; then
    bad "the transcript has $total_ok ok: line(s) but $OKS gate checks"
fi
printf '\n'
if [ "$skips" -ne 0 ]; then
    printf 'skip summary: %d leg(s) skipped (listed above)\n' "$skips"
else
    printf 'skip summary: none\n'
fi
echo
printf 'M1/M2: %d ok, %d skip\n' "$m12_ok" "$M12_SKIPS"
printf 'M3: %d ok, %d skip\n' "$m3_ok" "$((skips - M12_SKIPS - M4_SKIPS))"
printf 'M4: %d ok, %d skip\n' "$m4_ok" "$M4_SKIPS"
printf '%d ok, %d skip\n' "$total_ok" "$skips"
if [ "$FAILED" -ne 0 ]; then
    echo "FAIL: x64lang M4"
    exit 1
fi
echo "PASS: x64lang M4"
