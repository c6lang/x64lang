#!/bin/sh
# SPDX-License-Identifier: MIT
# scripts/build-wasm.sh — lift an ELF and link it with the shared M2 runtime.
#
# usage:
#   scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
#                         [--lib-path <dir>]... [extra cc flags...]
#   scripts/build-wasm.sh --native <input.elf> <output> [--target <triple>]
#                         [--lib <path>]... [--lib-path <dir>]...
#                         [extra cc flags...]
#   scripts/build-wasm.sh --linux-abi <input.elf> <output.wasm> [extra cc flags...]
#   scripts/build-wasm.sh --soft-mmu <input.elf> <output> [extra cc flags...]
#   scripts/build-wasm.sh --soft-mmu-outline <input.elf> <output>
#                         [extra cc flags...]
#   scripts/build-wasm.sh --module <input.so> <output.wasm>
#                         [--table-base <n>] [--global-base <n>]
#                         [--initial-memory <n>] [--max-memory <n>]
#   scripts/build-wasm.sh --rtld <input.elf> <output.wasm>
#                         [--table-base <n>] [--global-base <n>]
#                         [--initial-memory <n>] [--max-memory <n>]
#   scripts/build-wasm.sh --program-module <input.elf> <output.wasm>
#                         [--table-base <n>] [--global-base <n>]
#                         [--initial-memory <n>] [--max-memory <n>]
#
# The first form lifts the ELF with build/x64lang, then links the emitted IR
# with wasm/x64_runtime.c for wasm32 and records the SHA-256 of the artifact in
# <output.wasm>.sha256. The --native form links the same IR and runtime with
# the host backend; tests use it as the differential reference. --lib and
# --lib-path are M2 program-model flags and are passed straight to x64lang;
# they need an ELF input. An input whose name ends in .ll is assumed to be
# pre-lifted IR and skips the lift step (the self-check feeds the runtime a mock
# module that way).
#
# --target names the machine the native reference is linked for. It is only
# meaningful with --native and adds `--target=<triple> -fuse-ld=lld` to the
# clang link, which is how tests/m4_cross.sh builds and runs the aarch64 and
# riscv64 references. It is refused without --native, and never silently
# ignored or repeated. Without it the native link is exactly the host x86-64
# command it has always been.
#
# --soft-mmu is the X2d opt-in software-MMU build: it lifts with
# `x64lang --soft-mmu` and links wasm/x64_mmu.c with -DX64_SOFT_MMU=1, so
# guest loads/stores resolve through a per-process page table. The default
# build never sees either the flag or the extra source file.
#
# --soft-mmu-outline is that build with the per-access inline TLB probe
# outlined: the lifter calls the runtime's x64_mmu_read/x64_mmu_write helper
# directly (no probe emitted anywhere, and the inline-TLB extern declarations
# are dropped too), for a smaller artifact on large guests at the cost of one
# call per access. It implies --soft-mmu, adds -DX64_MMU_OUTLINE=1 for the
# runtime, and leaves guest-visible semantics identical. The inline path stays
# the default.
#
# Provider selection (wasm/x64_abi_provider.h, docs/abi-providers.md): every
# leg names exactly one provider explicitly. --linux-abi selects
# X64_ABI_PROVIDER_C6OS_WASM (2) for wasm32, which turns the ten
# env.__x64_host_* imports into the single canonical `linux.syscall` import;
# -DX64_LINUX_ABI=1 is kept alongside it for compatibility (the header derives
# the provider from the legacy flag alone and rejects inconsistent pairs).
# The default wasm32 leg and --native select X64_ABI_PROVIDER_LEGACY_ENV (1)
# and never see X64_LINUX_ABI; --native is refused with --linux-abi because
# it already uses the host OS.
#
# This script never rebuilds the compiler: run ./build.sh first. Override the
# toolchain with CLANG=/path/to/clang.
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang}
# wasm32 link optimisation level. -Oz is the default because it keeps the same
# IR and runtime while shrinking the artifact by roughly two thirds (the
# uya-agent reference went from 108,906,218 to 35,496,086 bytes). The native
# path below always stays at -O2 as the differential reference;
# X64_WASM_OPT=-O2 restores the old wasm link.
X64_WASM_OPT=${X64_WASM_OPT:--Oz}
NATIVE=0
LINUX_ABI=0
SOFT_MMU=0
# --soft-mmu-outline: outline the soft-MMU probe. It implies SOFT_MMU=1 and only
# changes the emitted access path, never the memory model.
MMU_OUTLINE=0
# --module / --rtld / --program-module: the runtime-loader link (imported
# memory + table). PROG_MODULE is the program half of the same link: the lifter
# keeps the entry point and the module keeps its own process windows.
MODULE=0
RTLD=0
PROG_MODULE=0
# --runtime-core / --no-runtime (prototype, tests/split_proto.sh): the wasm
# runtime is linked ONCE, into a core module, instead of once per slice.
#   --runtime-core  link wasm/x64_runtime.c + wasm/x64_rtld.c against a
#                   *body-less* skeleton IR (--func-range with an empty slice),
#                   so the runtime's guest-side dependencies (@x64_addr,
#                   @x64_check_range, @x64_probe, @x64_image_base, ...) still
#                   resolve, and export everything the slices import.
#   --no-runtime    link the slice's IR alone: every runtime symbol it names
#                   becomes an `env` import (--allow-undefined) that the host
#                   binds to the core module's exports.
CORE=0
NO_RUNTIME=0
# --no-skeleton: the slice also *imports* the skeleton -- @x64_addr, @x64_probe,
# @x64_store_addr, @x64_smc_check, @x64_check_range(_write), the segment-base
# accessors, @x64_win_add and @__x64_call -- instead of carrying its own copy
# (x64lang --skeleton-import). Only the core defines them, so a slice's cost
# drops to its bodies, its tables and its module metadata.
SKEL=0
# --no-loader-export: a slice that is *not* the module the host starts. @_start
# is what pulls in @x64_load_image, the PT_LOAD image blobs and the relocation
# tables, and only the loader slice ever runs it -- the others are entered
# through a lifted body or @__x64_call. Dropping the export lets wasm-ld collect
# all of that instead of shipping a second copy of the program's bytes.
NO_LOADER=0
# --no-loader-meta: export only the window rows, not the runtime loader's module
# header. See $META_EXPORTS below.
NO_LOADER_META=0
# --core-export-list <file>: the ONE module's export list, one symbol per line.
# Without it --runtime-core exports a fixed superset of the runtime ABI, which
# roots runtime code no slice calls (a body-less core has nothing to call it);
# with it the core exports exactly what its slices import.
CORE_EXPORTS=
# --export-file <path>: export every symbol named in the file (one per line),
# if the link defines it. A slice's lifted bodies are otherwise anonymous to the
# host: they are address-taken (so they survive in the shared Table) but nothing
# exports their names, and with --no-skeleton the slice has no @__x64_call of its
# own to enter them through.
EXPORT_FILE=
# --strip-zero-data: run scripts/wasm-strip-zero-data.mjs on the artifact, so a
# module that reserves a big zero arena does not ship the zeros. Opt-in: the
# default link stays byte-identical for every existing caller.
STRIP_ZERO=0
# The runtime translation unit(s) of this link. --no-runtime empties it.
RUNTIME_C="$ROOT/wasm/x64_runtime.c
"
# Tuning for that link. The defaults are the documented values in
# docs/wasm.md §2.6: a 1 MiB data window, a table window starting at slot 4096,
# and a 64 MiB shared image (the --rtld map alone costs 256 KiB).
TABLE_BASE=4096
GLOBAL_BASE=1048576
INIT_MEM=67108864
MAX_MEM=67108864
# Whether any of the four was given on the command line: they only reach the
# runtime-loader link, so passing one without --module/--rtld is refused
# instead of silently doing nothing.
LOADER_TUNED=0
# --func-range: the "<lo>,<hi>" guest-address slice of a --program-module lift
# (empty = the whole program, which is every existing invocation).
FUNC_RANGE=
# --slice-table-dispatch: pass the lifter's opt-in table-dispatch mode to this
# --program-module slice (cross-slice direct calls become call_indirect over the
# shared table at stable global slots) and export the slot-map metadata and the
# loader stub the host reads. Opt-in: default artifacts are byte-identical.
SLICE_TABLE=0
# Whether a --lib/--lib-path was given: those are program-model flags and need a
# real ELF input, which is the only reason a pre-lifted .ll is refused.
LIB_ARGS=0
TARGET=
TARGET_SET=
INPUT=
OUTPUT=
NPOS=0
# Option buckets are newline-delimited: when they are expanded, IFS contains
# only a newline, so one argument per line keeps its spaces in one word.
LIFT_ARGS=
CC_ARGS=
EXTRA_C=

usage() {
    cat >&2 <<'USAGE'
usage: scripts/build-wasm.sh <input.elf> <output.wasm> [--lib <path>]...
                             [--lib-path <dir>]... [extra cc flags...]
       scripts/build-wasm.sh --native <input.elf> <output> [--target <triple>]
                             [--lib <path>]... [--lib-path <dir>]...
                             [extra cc flags...]
       scripts/build-wasm.sh --linux-abi <input.elf> <output.wasm>
                             [extra cc flags...]
       scripts/build-wasm.sh --soft-mmu <input.elf> <output> [extra cc flags...]
       scripts/build-wasm.sh --soft-mmu-outline <input.elf> <output>
                             [extra cc flags...]
       scripts/build-wasm.sh --module <input.so> <output.wasm>
                             [--table-base <n>] [--global-base <n>]
                             [--initial-memory <n>] [--max-memory <n>]
       scripts/build-wasm.sh --rtld <input.elf> <output.wasm>
                             [--table-base <n>] [--global-base <n>]
                             [--initial-memory <n>] [--max-memory <n>]
       scripts/build-wasm.sh --program-module <input.elf> <output.wasm>
                             [--table-base <n>] [--global-base <n>]
                             [--initial-memory <n>] [--max-memory <n>]
                             [--func-range <lo>,<hi>]
                             [--runtime-core | --no-runtime]
                             [--strip-zero-data]

  <input.elf>   static ET_EXEC/ET_DYN to lift, or a pre-lifted .ll file (the
                loader modes take a .ll too: the IR is linked with this script's
                own flags, which is how a cached --program-module IR gets its
                wasm link without a second lift)
  <output>      wasm32 module (default) or native executable (--native)
  --linux-abi   wasm32-only variant with one import: linux.syscall
                (replaces the ten env.__x64_host_* services; needs no host)
  --soft-mmu    opt-in software-MMU build (page tables, mprotect, COW)
  --soft-mmu-outline
                --soft-mmu with the per-access inline TLB probe outlined into
                the x64_mmu_read/x64_mmu_write helper call: smaller artifact,
                one call per access, identical guest-visible semantics
  --module      lift <input.so> as one runtime-loadable module: --module --rtld
                to the lifter, then a wasm32 link that imports the shared memory
                and the shared function table (--import-memory --import-table),
                reserves this module's table window with --table-base and
                publishes x64_dispatch_*/x64_rtld_slot_*/@x64_module_* for the
                loader (docs/wasm.md §2.6)
  --rtld        the same imported-table link for a whole program: --rtld to the
                lifter, so a guest target that lives in another module is
                dispatched through the shared table at runtime
  --table-base <n>
                this module's first slot in the shared table (decimal); passed
                to both the lifter (metadata) and `wasm-ld --table-base=`
                (default 4096). Windows must not overlap: a module's window is
                its own dispatch count wide
  --global-base <n>
                first byte of this module's data window (decimal, default
                1048576); `wasm-ld --global-base=`
  --initial-memory <n>, --max-memory <n>
                the shared image size every module declares (decimal bytes,
                default 67108864); all modules must declare the same pair
  --func-range <lo>,<hi>
                lift only the bodies of the functions whose guest address is in
                [lo, hi) and declare the rest, so a call that leaves the slice
                is an import the host can route (prototype, tests/split_proto.sh)
  --slice-table-dispatch
                with --program-module --func-range (or --runtime-core): emit
                cross-slice direct calls as call_indirect over the shared table
                at a stable global slot, publish @x64_slice_slot_* and the
                loader stub, and export them (prototype, opt-in)
  --lift-jobs <n>
                pass --lift-jobs <n> to the lifter (default 1: serial); the
                artifact is byte-identical for every n
  --runtime-core
                link wasm/x64_runtime.c + wasm/x64_rtld.c over a body-less
                skeleton IR and export the runtime ABI: the ONE module that
                carries the runtime for a set of --no-runtime slices
  --no-runtime  link this slice's IR alone; every runtime symbol it names
                becomes an `env` import to bind to the --runtime-core module
  --no-skeleton that slice also imports the skeleton (@x64_addr, @x64_probe,
                @x64_store_addr, the range/SMC/segment helpers, @x64_win_add and
                @__x64_call) from the core instead of defining its own copy;
                passes x64lang --skeleton-import
  --no-loader-export
                do not export @_start from a slice that never runs it: _start is
                what pulls in @x64_load_image, the PT_LOAD blobs and the reloc
                rows, so dropping it collects a full copy of the program's bytes
  --no-loader-meta
                export only the four @x64_win_* rows, not the runtime loader's
                module header (@x64_module_*, @x64_import_*, @x64_sym_*,
                @x64_dispatch_*, @x64_rtld_slot_*): each of those exports roots
                the table it names, which a slice of one program does not need
  --export-file <path>
                also export every symbol listed in the file, one per line (a
                slice's lifted bodies are anonymous otherwise: address-taken in
                the shared table, never named)
  --core-export-list <path>
                with --runtime-core, export exactly the symbols listed instead of
                the fixed runtime-ABI superset -- an export nothing imports only
                roots code nothing can reach
  --strip-zero-data
                drop the all-zero data segments wasm-ld emits for .bss (memory
                starts zeroed); a 31 MB artifact with a 29 MB zero arena
                becomes a few KiB. Opt-in, so the default link is unchanged
  --target <triple>
                cross-link the native reference (needs --native), e.g.
                aarch64-linux-gnu or riscv64-linux-gnu
  --lib <path>  add a DSO to the program model (repeatable, ELF input only)
  --lib-path <dir>
                add a DT_NEEDED search directory (repeatable, in order)
  CLANG=...     clang to use (default: clang in PATH)
  X64_WASM_OPT=...
                wasm32 optimisation level (default: -Oz; -O2 restores the
                old link). The native reference always uses -O2.
USAGE
}

# Append one lift flag and its argument (or one compiler flag) to a bucket.
add_lift() {
    LIFT_ARGS="$LIFT_ARGS$1
$2
"
}

add_cc() {
    CC_ARGS="$CC_ARGS$1
"
}

# Split a newline-delimited bucket into words by making newline the only IFS
# character; set -f stops a path containing a glob character from being
# expanded. Both settings are restored by the caller.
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

run_lift() {
    split_bucket
    # shellcheck disable=SC2086
    "$ROOT/build/x64lang" --backend=ir "$INPUT" -o "$TMP_LL" $LIFT_ARGS
    join_bucket
}

run_clang() {
    split_bucket
    # shellcheck disable=SC2086
    "$CLANG" "$@" $CC_ARGS "$LL" $RUNTIME_C $EXTRA_C -o "$OUTPUT"
    join_bucket
}

while [ $# -gt 0 ]; do
    case $1 in
    --native)
        NATIVE=1
        shift
        ;;
    --linux-abi)
        LINUX_ABI=1
        shift
        ;;
    --soft-mmu)
        SOFT_MMU=1
        shift
        ;;
    --soft-mmu-outline)
        SOFT_MMU=1
        MMU_OUTLINE=1
        shift
        ;;
    --module)
        MODULE=1
        shift
        ;;
    --rtld)
        RTLD=1
        shift
        ;;
    --program-module)
        PROG_MODULE=1
        shift
        ;;
    --runtime-core)
        CORE=1
        shift
        ;;
    --no-runtime)
        NO_RUNTIME=1
        shift
        ;;
    --no-skeleton)
        SKEL=1
        shift
        ;;
    --no-loader-export)
        NO_LOADER=1
        shift
        ;;
    --no-loader-meta)
        NO_LOADER_META=1
        shift
        ;;
    --core-export-list)
        CORE_EXPORTS=${2:-}
        [ -n "$CORE_EXPORTS" ] || { echo "build-wasm.sh: --core-export-list needs a file" >&2; exit 2; }
        shift 2
        ;;
    --export-file)
        EXPORT_FILE=${2:-}
        [ -n "$EXPORT_FILE" ] || { echo "build-wasm.sh: --export-file needs a file" >&2; exit 2; }
        shift 2
        ;;
    --strip-zero-data)
        STRIP_ZERO=1
        shift
        ;;
    --table-base|--global-base|--initial-memory|--max-memory)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: $1 needs a decimal number" >&2
            exit 2
        fi
        case $2 in
        ''|*[!0-9]*)
            echo "build-wasm.sh: $1 needs a decimal number, got '$2'" >&2
            exit 2
            ;;
        esac
        case $1 in
        --table-base) TABLE_BASE=$2 ;;
        --global-base) GLOBAL_BASE=$2 ;;
        --initial-memory) INIT_MEM=$2 ;;
        --max-memory) MAX_MEM=$2 ;;
        esac
        LOADER_TUNED=1
        shift 2
        ;;
    --target)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: --target needs a triple" >&2
            exit 2
        fi
        case $2 in
        -*|'')
            echo "build-wasm.sh: --target needs a triple, got '$2'" >&2
            exit 2
            ;;
        esac
        if [ -n "$TARGET_SET" ]; then
            echo "build-wasm.sh: --target given more than once" >&2
            exit 2
        fi
        TARGET=$2
        TARGET_SET=1
        shift 2
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    --lib|--lib-path)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: $1 needs a path" >&2
            exit 2
        fi
        add_lift "$1" "$2"
        LIB_ARGS=1
        shift 2
        ;;
    --func-range)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: --func-range needs <lo>,<hi>" >&2
            exit 2
        fi
        FUNC_RANGE=$2
        shift 2
        ;;
    --slice-table-dispatch)
        SLICE_TABLE=1
        shift
        ;;
    --lift-jobs)
        if [ $# -lt 2 ]; then
            echo "build-wasm.sh: --lift-jobs needs <n>" >&2
            exit 2
        fi
        add_lift --lift-jobs "$2"
        shift 2
        ;;
    *)
        if [ "$NPOS" -lt 2 ]; then
            if [ "$NPOS" -eq 0 ]; then
                INPUT=$1
            else
                OUTPUT=$1
            fi
            NPOS=$((NPOS + 1))
        else
            add_cc "$1"
        fi
        shift
        ;;
    esac
done

# A target triple only makes sense for the native link; the wasm32 link has its
# own fixed target. Refuse instead of building something the caller did not ask
# for.
if [ -n "$TARGET_SET" ] && [ "$NATIVE" -ne 1 ]; then
    echo "build-wasm.sh: --target is only meaningful with --native" >&2
    exit 2
fi

# The canonical Linux-ABI variant is a wasm32 contract: it replaces the env
# host services with the `linux.syscall` import. A native link already talks to
# the host OS directly, so the combination would silently be a different
# program; refuse it instead.
if [ "$LINUX_ABI" -eq 1 ] && [ "$NATIVE" -eq 1 ]; then
    echo "build-wasm.sh: --linux-abi cannot be combined with --native" >&2
    exit 2
fi
# Explicit provider per artifact (docs/abi-providers.md): c6os_wasm (2) for
# --linux-abi, legacy_env (1) otherwise (default wasm32 and --native). The
# legacy -DX64_LINUX_ABI=1 spelling is retained next to provider 2 so older
# tooling keeps working; the header rejects any mismatched pair.
if [ "$LINUX_ABI" -eq 1 ]; then
    add_cc -DX64_ABI_PROVIDER=2
    add_cc -DX64_LINUX_ABI=1
else
    add_cc -DX64_ABI_PROVIDER=1
fi
if [ "$SOFT_MMU" -eq 1 ]; then
    add_cc -DX64_SOFT_MMU=1
    # The runtime keeps one compile-time switch for the outlined access path so
    # a follow-up can trim the inline fill code; this task only changes the IR
    # side, and the default build never sees either macro.
    if [ "$MMU_OUTLINE" -eq 1 ]; then
        add_cc -DX64_MMU_OUTLINE=1
    fi
    EXTRA_C="$ROOT/wasm/x64_mmu.c
"
    LIFT_ARGS="$LIFT_ARGS--soft-mmu
"
    if [ "$MMU_OUTLINE" -eq 1 ]; then
        LIFT_ARGS="$LIFT_ARGS--soft-mmu-outline
"
    fi
fi

# The runtime-loader link is a wasm32 contract: the lifted dispatcher resolves a
# cross-instance target by loading a table index out of the shared image and
# calling the imported table, and it publishes this module's window into that
# same table. A native link has neither, so the combination is refused instead
# of producing something that is not the program the caller asked for.
if [ "$NATIVE" -eq 1 ] && { [ "$MODULE" -eq 1 ] || [ "$RTLD" -eq 1 ] \
        || [ "$PROG_MODULE" -eq 1 ]; }; then
    echo "build-wasm.sh: --module/--program-module/--rtld are wasm32-only and cannot be combined with --native" >&2
    exit 2
fi
if [ "$MODULE" -eq 1 ] && [ "$PROG_MODULE" -eq 1 ]; then
    echo "build-wasm.sh: --module is a DSO with no entry, --program-module is a program with @_start; they cannot be combined" >&2
    exit 2
fi
if [ "$LOADER_TUNED" -eq 1 ] && [ "$MODULE" -eq 0 ] && [ "$RTLD" -eq 0 ] \
        && [ "$PROG_MODULE" -eq 0 ]; then
    echo "build-wasm.sh: --table-base/--global-base/--initial-memory/--max-memory only apply to --module/--program-module/--rtld" >&2
    exit 2
fi
if [ "$MODULE" -eq 1 ]; then
    LIFT_ARGS="$LIFT_ARGS--module
"
fi
if [ "$PROG_MODULE" -eq 1 ]; then
    LIFT_ARGS="$LIFT_ARGS--program-module
"
fi
if [ "$RTLD" -eq 1 ]; then
    LIFT_ARGS="$LIFT_ARGS--rtld
"
fi
# --runtime-core / --no-runtime: the two halves of "the runtime is linked once".
# Both are --program-module partitions of one program, so both are refused
# without --program-module and refused together: a core is the module that
# *carries* the runtime, a slice is the module that *imports* it.
if [ "$CORE" -eq 1 ] && [ "$NO_RUNTIME" -eq 1 ]; then
    echo "build-wasm.sh: --runtime-core carries the runtime, --no-runtime imports it; they cannot be combined" >&2
    exit 2
fi
if { [ "$CORE" -eq 1 ] || [ "$NO_RUNTIME" -eq 1 ]; } && [ "$PROG_MODULE" -ne 1 ]; then
    echo "build-wasm.sh: --runtime-core/--no-runtime need --program-module" >&2
    exit 2
fi
if [ "$CORE" -eq 1 ] && [ -n "$FUNC_RANGE" ]; then
    echo "build-wasm.sh: --runtime-core emits no lifted bodies; drop --func-range" >&2
    exit 2
fi
# The skeleton moves to the module that *carries* the runtime: a core defines it
# (it has no --skeleton-import to pass on), a slice imports it.
if [ "$CORE" -eq 1 ] && [ "$SKEL" -eq 1 ]; then
    echo "build-wasm.sh: --runtime-core defines the skeleton, --no-skeleton imports it; they cannot be combined" >&2
    exit 2
fi
if [ "$SKEL" -eq 1 ] && [ "$NO_RUNTIME" -ne 1 ]; then
    echo "build-wasm.sh: --no-skeleton needs --no-runtime (the slice imports the skeleton from the core)" >&2
    exit 2
fi
if [ -n "$CORE_EXPORTS" ] && [ "$CORE" -ne 1 ]; then
    echo "build-wasm.sh: --core-export-list only names the exports of --runtime-core" >&2
    exit 2
fi
# --no-loader-export drops the one export that roots the whole image copy.
START_XFLAG="-Wl,--export-if-defined=_start"
if [ "$NO_LOADER" -eq 1 ]; then
    START_XFLAG=
fi
if { [ "$NO_LOADER" -eq 1 ] || [ "$NO_LOADER_META" -eq 1 ]; } && [ "$PROG_MODULE" -ne 1 ]; then
    echo "build-wasm.sh: --no-loader-export/--no-loader-meta need --program-module" >&2
    exit 2
fi

# --func-range (prototype, tests/split_proto.sh): lift only the functions of this
# module's slice and declare the rest. It is a --program-module partition -- the
# pieces share one Memory and one Table -- so anything else is refused by name.
if [ -n "$FUNC_RANGE" ]; then
    if [ "$PROG_MODULE" -ne 1 ]; then
        echo "build-wasm.sh: --func-range needs --program-module" >&2
        exit 2
    fi
    add_lift --func-range "$FUNC_RANGE"
fi
if [ "$SLICE_TABLE" -eq 1 ]; then
    if [ "$PROG_MODULE" -ne 1 ] \
        || { [ -z "$FUNC_RANGE" ] && [ "$CORE" -ne 1 ]; }; then
        echo "build-wasm.sh: --slice-table-dispatch needs --program-module with --func-range (or --runtime-core)" >&2
        exit 2
    fi
    LIFT_ARGS="$LIFT_ARGS--slice-table-dispatch
"
    if [ "$NATIVE" -eq 1 ]; then
        echo "build-wasm.sh: --slice-table-dispatch is wasm32-only" >&2
        exit 2
    fi
fi
if [ "$SKEL" -eq 1 ]; then
    LIFT_ARGS="$LIFT_ARGS--skeleton-import
"
fi
if [ -n "$EXPORT_FILE" ]; then
    [ -r "$EXPORT_FILE" ] \
        || { echo "build-wasm.sh: --export-file '$EXPORT_FILE' is not readable" >&2; exit 2; }
    while IFS= read -r sym; do
        [ -n "$sym" ] || continue
        add_cc "-Wl,--export-if-defined=$sym"
    done < "$EXPORT_FILE"
fi
if [ "$MODULE" -eq 1 ] || [ "$RTLD" -eq 1 ] || [ "$PROG_MODULE" -eq 1 ]; then
    # The lifter records the window in @x64_module_table_base; wasm-ld places
    # the elem segment with the same number. Two sources, one value.
    add_lift --table-base "$TABLE_BASE"
    # The guest half of the runtime loader (docs/x64lang-runtime-loader.md
    # items 5/6). Both flags need it and for different reasons: a --module lift
    # makes every @x64_import_stub_<n> call @__x64_rtld_import (item 3/4), and
    # --rtld lifts the dispatch path that asks the same map for a cross-module
    # target (item 2). --module implies --rtld in the lifter, so the shell flag
    # for the link is the same one: -DX64_RTLD=1 plus wasm/x64_rtld.c. A build
    # with neither flag links neither and stays byte-identical.
    add_cc -DX64_RTLD=1
    EXTRA_C="$EXTRA_C$ROOT/wasm/x64_rtld.c
"
    # The registration API is what the host calls from inside
    # env.__x64_host_load_module to hand the instantiated module back to the
    # guest's append path; the probes let a page test read the loader state
    # without a debug build. export-if-defined keeps a build that does not link
    # wasm/x64_rtld.c byte-identical, so these are only added here.
    add_cc "-Wl,--export-if-defined=x64_rtld_register_module"
    add_cc "-Wl,--export-if-defined=x64_rtld_register_export"
    add_cc "-Wl,--export-if-defined=x64_rtld_finish_module"
    add_cc "-Wl,--export-if-defined=x64_rtld_stat"
    add_cc "-Wl,--export-if-defined=x64_rtld_at_base"
    add_cc "-Wl,--export-if-defined=x64_slot_lookup"
    add_cc "-Wl,--export-if-defined=__x64_rtld_import"
fi

if [ "$CORE" -eq 1 ]; then
    # The core carries the runtime, not a body: the skeleton IR is lifted with
    # an empty --func-range ([0,1) is below every lifted function), which is
    # exactly the module the whole-program lift emits minus the bodies. Its
    # @x64_addr / @x64_check_range / @x64_probe / @x64_image_base ... are what
    # wasm/x64_runtime.c calls back into, so the runtime links here unchanged.
    add_lift --func-range 0,1
    # The core's export list is the runtime ABI the lifted IR names: exactly the
    # symbols in an `x64lang --backend=ir` module's `declare` block. Naming them
    # (rather than --export-all) keeps dead runtime code out of the core and the
    # export section small. --core-export-list replaces it with the symbols the
    # slices were actually measured to import, which is the smaller and the
    # honest set: an export no slice names only roots code nothing can reach.
    if [ -n "$CORE_EXPORTS" ]; then
        while IFS= read -r sym; do
            [ -n "$sym" ] || continue
            case "$sym" in
                memory|__indirect_function_table) continue ;;
            esac
            # --export-if-defined: a name the core does not define (a lifted
            # body, which the core *imports*) costs nothing.
            add_cc "-Wl,--export-if-defined=$sym"
        done < "$CORE_EXPORTS"
    else
    for sym in __x64_syscall __x64_bad_addr __x64_trap __x64_smc \
        __x64_rtld_import __x64_perm_read __x64_perm_write __x64_dlopen \
        __x64_dlsym __x64_dlclose __x64_dlerror __x64_rdtsc x64_init_stack \
        memcpy memset memmove memcmp \
        x64_mmu_read x64_mmu_write x64_mmu_probe x64_mmu_check_read \
        x64_mmu_check_write x64_mmu_map x64_mmu_unmap x64_mmu_protect \
        x64_mmu_current_pid x64_mmu_mmap_limit x64_mmu_probe_range \
        x64_check_range_write; do
        add_cc "-Wl,--export-if-defined=$sym"
    done
    fi
    # --no-skeleton: the slice's second import namespace is the skeleton. Naming
    # these is what roots them in the core -- the core has no lifted body that
    # calls them, so without an export wasm-ld would GC the very code the slices
    # import. @x64_win_find is `internal` and reaches the core through
    # @x64_addr, so it needs no entry of its own.
    for sym in x64_addr x64_probe x64_store_addr x64_smc_check \
        x64_check_range x64_win_add x64_state_seg_base \
        x64_state_set_seg_base __x64_call; do
        add_cc "-Wl,--export-if-defined=$sym"
    done
fi
if [ "$NO_RUNTIME" -eq 1 ]; then
    # The slice links its IR and nothing else. --allow-undefined (already on
    # every loader link) turns each runtime symbol the IR names into an
    # `env` import; the host binds those to the core module's exports. The
    # rtld translation unit goes with the runtime: @__x64_rtld_import is one of
    # the imports now.
    RUNTIME_C=
    EXTRA_C=
fi

if [ "$NPOS" -lt 2 ]; then
    usage
    exit 2
fi

if [ ! -f "$INPUT" ]; then
    echo "build-wasm.sh: input not found: $INPUT" >&2
    exit 1
fi
if ! command -v "$CLANG" >/dev/null 2>&1; then
    echo "build-wasm.sh: clang not found: $CLANG (set CLANG=...)" >&2
    exit 1
fi

OUT_DIR=$(dirname "$OUTPUT")
mkdir -p "$OUT_DIR"

TMP_LL=
cleanup() {
    if [ -n "$TMP_LL" ]; then
        rm -f "$TMP_LL"
    fi
}
trap cleanup EXIT HUP INT TERM

case "$INPUT" in
*.ll)
    if [ "$LIB_ARGS" -eq 1 ]; then
        echo "build-wasm.sh: --lib/--lib-path need an ELF input, got pre-lifted $INPUT" >&2
        exit 2
    fi
    LL=$INPUT
    ;;
*)
    if [ ! -x "$ROOT/build/x64lang" ]; then
        echo "build-wasm.sh: $ROOT/build/x64lang is missing; run ./build.sh first" >&2
        exit 1
    fi
    # The temporary IR lives next to the output so the path the lifter prints
    # cannot escape the output directory, and never outlives this script.
    TMP_LL="$OUTPUT.tmp.ll"
    run_lift
    LL=$TMP_LL
    ;;
esac

rm -f "$OUTPUT"

if [ "$NATIVE" -eq 1 ]; then
    # Same IR + same runtime, host codegen: the differential reference. A
    # target triple turns it into the M4 cross reference; lld is used because
    # it links a foreign triple without a cross gcc installation. The x86-64
    # command below stays byte-for-byte the one M1..M3 used.
    if [ -n "$TARGET" ]; then
        run_clang --target="$TARGET" -fuse-ld=lld -O2 -Wno-override-module \
            -fno-builtin -nostdlib -static -Wl,-e,_start
    else
        # Native x86-64 uses a tiny entry wrapper that captures the real Linux
        # initial stack before calling the lifted @_start. The M3 fixtures have
        # no command-line arguments, so their documented argv=[x64lang]
        # fallback is unchanged; a real invocation can pass --help through.
        run_clang -O2 -Wno-override-module -fno-builtin -nostdlib -static \
            -Wl,-e,x64_native_entry
    fi
    echo "build-wasm.sh: built native executable $OUTPUT"
    exit 0
fi

# Deterministic wasm32 link. No timestamp or absolute output path enters the
# artifact, so building the same input twice yields the same bytes. The M3
# probes are exported next to _start so the host can read the runtime ABI and
# the frozen trap record (docs/m3-design.md §1.3, §6.2); M1/M2 inputs simply
# do not reference them. X64_WASM_OPT carries the optimisation level exactly as
# one argument: the default is -Oz, and an explicit value is never re-split.
#
# $META_EXPORTS is the runtime loader's view of one module: the @x64_module_* /
# @x64_import_* / @x64_sym_* header, the published dispatch rows and the loader
# entry points. The list below is the one this script has always passed, in the
# same order, so every existing artifact is byte-identical. --no-loader-meta
# replaces it with the four window rows the split host actually reads: a slice of
# one program is not a module another loader inspects, and each of these exports
# roots the table it names -- the import rows, the dlsym table and a second copy
# of the dispatch address list the core already carries.
META_EXPORTS="-Wl,--export-if-defined=x64_module_soname
-Wl,--export-if-defined=x64_module_text_size
-Wl,--export-if-defined=x64_module_data_size
-Wl,--export-if-defined=x64_module_bss_size
-Wl,--export-if-defined=x64_module_needed_count
-Wl,--export-if-defined=x64_module_needed
-Wl,--export-if-defined=x64_module_needed_missing_count
-Wl,--export-if-defined=x64_module_needed_missing
-Wl,--export-if-defined=x64_module_init_count
-Wl,--export-if-defined=x64_module_init_array
-Wl,--export-if-defined=x64_module_fini_count
-Wl,--export-if-defined=x64_module_fini_array
-Wl,--export-if-defined=x64_import_count
-Wl,--export-if-defined=x64_import_names
-Wl,--export-if-defined=x64_import_sym
-Wl,--export-if-defined=x64_import_offset
-Wl,--export-if-defined=x64_import_addend
-Wl,--export-if-defined=x64_import_type
-Wl,--export-if-defined=x64_import_bind
-Wl,--export-if-defined=x64_sym_count
-Wl,--export-if-defined=x64_sym_names
-Wl,--export-if-defined=x64_sym_addr
-Wl,--export-if-defined=x64_sym_mod
-Wl,--export-if-defined=x64_sym_kind
-Wl,--export-if-defined=x64_win_base
-Wl,--export-if-defined=x64_win_size
-Wl,--export-if-defined=x64_win_ptr
-Wl,--export-if-defined=x64_win_count
-Wl,--export-if-defined=x64_win_add
-Wl,--export-if-defined=x64_probe
-Wl,--export-if-defined=x64_init_module
-Wl,--export-if-defined=x64_fini_module"
if [ "$NO_LOADER_META" -eq 1 ]; then
    META_EXPORTS="-Wl,--export-if-defined=x64_win_base
-Wl,--export-if-defined=x64_win_size
-Wl,--export-if-defined=x64_win_ptr
-Wl,--export-if-defined=x64_win_count"
fi
if [ "$SLICE_TABLE" -eq 1 ]; then
    add_cc "-Wl,--export-if-defined=x64_slice_slot_base"
    add_cc "-Wl,--export-if-defined=x64_slice_slot_count"
    add_cc "-Wl,--export-if-defined=x64_slice_slot_addr"
    add_cc "-Wl,--export-if-defined=x64_slice_stub"
fi
if [ "$MODULE" -eq 1 ] || [ "$RTLD" -eq 1 ] || [ "$PROG_MODULE" -eq 1 ]; then
    # The runtime-loader link (docs/wasm.md §2.6): the host owns the one Memory
    # and the one Table, so both are imported and neither is exported; this
    # module's data window is fixed by --global-base and its function window by
    # --table-base, so the elem segment lands where the loader expects it. Every
    # module of one process must declare the same --initial-memory/--max-memory,
    # otherwise a small host memory fails the import. The exports are what the
    # loader reads: the dispatcher entry, the module's published dispatch rows,
    # the runtime map, and the @x64_module_* header.
    run_clang --target=wasm32 "$X64_WASM_OPT" -Wno-override-module -nostdlib \
        -Wl,--no-entry -Wl,--import-memory -Wl,--import-table \
        -Wl,--initial-memory="$INIT_MEM" -Wl,--max-memory="$MAX_MEM" \
        -Wl,--global-base="$GLOBAL_BASE" -Wl,--table-base="$TABLE_BASE" \
        -Wl,--allow-undefined \
        $START_XFLAG \
        -Wl,--export-if-defined=__x64_call \
        -Wl,--export-if-defined=x64_runtime_abi \
        -Wl,--export-if-defined=x64_last_trap \
        -Wl,--export-if-defined=x64_last_trap_module \
        -Wl,--export-if-defined=x64_last_trap_offset \
        -Wl,--export-if-defined=x64_program_abi \
        -Wl,--export-if-defined=x64_mod_names \
        -Wl,--export-if-defined=x64_dispatch_addr \
        -Wl,--export-if-defined=x64_dispatch_fn \
        -Wl,--export-if-defined=x64_dispatch_kind \
        -Wl,--export-if-defined=x64_rtld_slot_addr \
        -Wl,--export-if-defined=x64_rtld_slot_slot \
        -Wl,--export-if-defined=x64_rtld_slot_count \
        -Wl,--export-if-defined=x64_module_base \
        -Wl,--export-if-defined=x64_module_size \
        -Wl,--export-if-defined=x64_module_table_base \
        -Wl,--export-if-defined=x64_module_table_count \
        -Wl,--export-if-defined=x64_module_table_addrs \
        -Wl,--export-if-defined=x64_module_table_slots \
        -Wl,--export-if-defined=x64_module_table_kinds \
        $META_EXPORTS
else
run_clang --target=wasm32 "$X64_WASM_OPT" -Wno-override-module -nostdlib \
    -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
    -Wl,--export=x64_runtime_abi -Wl,--export=x64_last_trap \
    -Wl,--export=x64_last_trap_module -Wl,--export=x64_last_trap_offset \
    -Wl,--export-if-defined=x64_program_abi \
    -Wl,--export-if-defined=x64_mod_names \
    -Wl,--allow-undefined
fi

if [ "$STRIP_ZERO" -eq 1 ]; then
    NODE=${NODE:-node}
    command -v "$NODE" >/dev/null 2>&1 \
        || { echo "build-wasm.sh: --strip-zero-data needs node (set NODE=...)" >&2; exit 1; }
    "$NODE" "$ROOT/scripts/wasm-strip-zero-data.mjs" "$OUTPUT" >&2
fi

if ! command -v sha256sum >/dev/null 2>&1; then
    echo "build-wasm.sh: sha256sum not found" >&2
    exit 1
fi
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
cat "$OUTPUT.sha256"
