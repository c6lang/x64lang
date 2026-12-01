#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/m3_docs.sh -- M3-7: the user-facing documentation matches the M3 surface.
#
# One command, six groups of checks, all offline and deterministic:
#
#   files      every owned doc exists and keeps its header style (an H1 first
#              line, no new SPDX header); tests/m3_docs.sh itself keeps the
#              shebang + SPDX + path header used by the other tests;
#   links      every internal markdown link in README/docs/TODO resolves to an
#              existing file; a `#anchor` must match a heading slug;
#   version    package.json is 0.4.0-m3 / ESM / private / MIT / Node >= 20 /
#              zero dependencies, every export target and type file exists, the
#              version appears in every owned doc, and no doc claims 0.3.0-m2
#              as the current version; `--version`, `--help` and `--notice`
#              agree (the CLI is built only if build/x64lang is missing, and
#              only skipped when the C6 compiler is genuinely absent);
#   surface    the ten host imports are byte-identical in docs/wasm.md,
#              wasm/x64_runtime.c and js/core.mjs; ABI 3 symbols, Worker API
#              names, cache flags and the three stable diagnostic lines appear
#              in the docs and in the source that owns them;
#   truth      the docs state the honest limits (browser Cache API, Node-worker
#              budget, SMC, closed dlopen, no threads/signals), TODO records
#              the landed M3-A and M4 gate hashes, and no doc still calls the
#              M4 cross toolchains unavailable now that the gate is a PASS;
#   stale      forbidden old claims fail the test: "M3 not started", "M2 only",
#              "argv/env not implemented", "Cache API is implemented", a
#              current-version 0.3.0-m2 claim, and M3 presented as the current
#              final gate after the M4 marker landed.
#
# The 100-column rule is checked with Node (character count, not bytes) over
# the owned docs, skipping fenced code and URL lines. Node is also used for
# anchor slugs; without Node those two legs skip, they do not fail.
#
# usage: tests/m3_docs.sh        offline; ./build.sh is serialised with
#                                flock $LOCK. Last line: PASS: m3 docs
#
# tools can be overridden: C6C=... NODE=... LOCK=...
set -u
cd "$(dirname "$0")/.." || exit 1

ROOT=$(pwd)
C6C=${C6C:-/media/winger/_dde_data/superc/c6c/build/c6c}
NODE=${NODE:-node}
LOCK=${LOCK:-/tmp/x64lang-verify.lock}
VERSION=0.4.0-m3
BUILD=build
WORK=$BUILD/m3-docs
DOCS="README.md TODO.md docs/wasm.md docs/design.md docs/product.md docs/roadmap.md"
IMPORTS="__x64_host_arg __x64_host_argc __x64_host_clock_gettime __x64_host_env"
IMPORTS="$IMPORTS __x64_host_envc __x64_host_exit __x64_host_fd_close"
IMPORTS="$IMPORTS __x64_host_fd_read __x64_host_fd_write __x64_host_getpid"
ABI_SYMS="x64_program_abi x64_runtime_abi x64_init_stack x64_last_trap"
ABI_SYMS="$ABI_SYMS x64_last_trap_module x64_last_trap_offset"
ABI_SYMS="$ABI_SYMS x64_diag_fn_count x64_diag_fn_addr x64_diag_fn_size"
ABI_SYMS="$ABI_SYMS x64_diag_fn_name"
WORKER_NAMES="createWorkerRuntime createWorkerHost createNodeWorkerFactory"
WORKER_NAMES="$WORKER_NAMES createBrowserWorkerFactory workerUrl"
FAILED=0
OKS=0
SKIPS=0

say() { printf '\n== %s\n' "$*"; }
ok() { printf 'ok: %s\n' "$*"; OKS=$((OKS + 1)); }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
skip() { printf 'skip: %s\n' "$*"; SKIPS=$((SKIPS + 1)); }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: m3 docs"
        exit 1
    fi
    if [ "$SKIPS" -ne 0 ]; then
        printf '%d ok, %d skip\n' "$OKS" "$SKIPS"
    else
        printf '%d ok\n' "$OKS"
    fi
    echo "PASS: m3 docs"
    exit 0
}

# `flock $LOCK tests/m3_docs.sh` keeps its fd open across exec, so an inherited
# lock is detected and calls run directly instead of deadlocking on a second
# flock; the same pattern is used by the other M3 tests.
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

mkdir -p "$WORK" || { echo "cannot create $WORK"; exit 1; }

# check_names <file> <name>... -- every fixed name must occur in <file>.
check_names() {
    file=$1
    shift
    missing=""
    for name in "$@"; do
        grep -Fq -- "$name" "$file" || missing="$missing $name"
    done
    if [ -n "$missing" ]; then
        bad "$file misses:$missing"
    else
        ok "$file carries all $# expected name(s)"
    fi
}

# require_text <file> <fixed text> <description> -- one grep with a label.
require_text() {
    file=$1
    text=$2
    label=$3
    if grep -Fq -- "$text" "$file"; then
        ok "$label"
    else
        bad "$file does not contain: $text"
    fi
}

# forbid <file> <fixed text> <description> -- a stale claim fails the test.
forbid() {
    file=$1
    text=$2
    label=$3
    hit=$(grep -Fin -- "$text" "$file" | head -1)
    if [ -n "$hit" ]; then
        bad "$file: stale claim ($label): $hit"
    fi
}

# ---------------------------------------------------------------------------
say "documentation files and header style"
for doc in $DOCS; do
    if [ ! -f "$doc" ]; then
        bad "missing $doc"
        continue
    fi
    first=$(head -1 "$doc")
    case "$first" in
        '# '*) ok "$doc starts with an H1 title" ;;
        *) bad "$doc does not start with an H1 title: $first" ;;
    esac
    if head -5 "$doc" | grep -q 'SPDX-License-Identifier'; then
        bad "$doc grew an SPDX header; the docs use title-only headers"
    fi
done
if [ ! -f tests/m3_docs.sh ]; then
    bad "missing tests/m3_docs.sh"
else
    if [ "$(sed -n '1p' tests/m3_docs.sh)" = '#!/bin/sh' ]; then
        ok "tests/m3_docs.sh keeps the POSIX shebang"
    else
        bad "tests/m3_docs.sh does not start with #!/bin/sh"
    fi
    if [ "$(sed -n '2p' tests/m3_docs.sh)" = '# SPDX-License-Identifier: MIT' ]; then
        ok "tests/m3_docs.sh keeps the SPDX line"
    else
        bad "tests/m3_docs.sh is missing the SPDX line"
    fi
    if sed -n '3,4p' tests/m3_docs.sh | grep -Fq 'tests/m3_docs.sh'; then
        ok "tests/m3_docs.sh names its own path in the header"
    else
        bad "tests/m3_docs.sh header does not name tests/m3_docs.sh"
    fi
fi
for doc in docs/m3-design.md docs/m2-design.md docs/m1-design.md; do
    [ -f "$doc" ] || bad "missing frozen design contract $doc"
done
ok "the three frozen design contracts are present"

# ---------------------------------------------------------------------------
say "internal links and anchors"
if command -v "$NODE" >/dev/null 2>&1; then
    cat >"$WORK/doccheck.mjs" <<'JS'
/* generated by tests/m3_docs.sh: width + heading-anchor checks */
import { readFileSync } from 'node:fs';

const [mode, ...args] = process.argv.slice(2);

if (mode === 'width') {
    let bad = 0;
    for (const file of args) {
        const lines = readFileSync(file, 'utf8').split('\n');
        let fence = false;
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (/^\s*```/.test(line)) {
                fence = !fence;
                continue;
            }
            if (fence || line.includes('http://') || line.includes('https://'))
                continue;
            const columns = [...line].length;
            if (columns > 100) {
                console.log(`${file}:${i + 1}: ${columns} columns: ${line.slice(0, 50)}`);
                bad++;
            }
        }
    }
    process.exit(bad === 0 ? 0 : 1);
}

if (mode === 'anchor') {
    const [file, want] = args;
    const lines = readFileSync(file, 'utf8').split('\n');
    let fence = false;
    const slugs = new Set();
    for (const line of lines) {
        if (/^\s*```/.test(line)) {
            fence = !fence;
            continue;
        }
        if (fence)
            continue;
        const match = /^(#{1,6})\s+(.+?)\s*$/.exec(line);
        if (!match)
            continue;
        const text = match[2]
            .replace(/`([^`]*)`/g, '$1')
            .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
            .replace(/<[^>]*>/g, '');
        const slug = text.toLowerCase()
            .replace(/[^\p{L}\p{N}\s_-]/gu, '')
            .trim()
            .replace(/\s+/g, '-');
        slugs.add(slug);
    }
    process.exit(slugs.has(want) ? 0 : 1);
}

process.exit(2);
JS
    ok "generated the doc width/anchor helper"
else
    skip "node is absent; link anchors and the 100-column rule are not checked"
fi

check_links() {
    doc=$1
    [ -f "$doc" ] || { bad "cannot check links in missing $doc"; return; }
    total=0
    bad_links=0
    links=$(awk '/^[[:space:]]*```/{fence=!fence; next} !fence' "$doc" \
        | grep -oE '\]\([^)]*\)' | sed 's/^](//; s/)$//' | sort -u)
    for target in $links; do
        case "$target" in
            http://*|https://*|mailto:*|tel:*|'') continue ;;
        esac
        case "$target" in
            *'#'*)
                path=${target%%#*}
                anchor=${target#*#}
                ;;
            *)
                path=$target
                anchor=''
                ;;
        esac
        if [ -z "$path" ]; then
            file=$doc
        elif [ -e "$path" ]; then
            file=$path
        elif [ -e "$(dirname "$doc")/$path" ]; then
            file=$(dirname "$doc")/$path
        else
            bad "$doc: link target '$target' does not exist"
            bad_links=$((bad_links + 1))
            continue
        fi
        total=$((total + 1))
        if [ -n "$anchor" ]; then
            if command -v "$NODE" >/dev/null 2>&1 \
                    && "$NODE" "$WORK/doccheck.mjs" anchor "$file" "$anchor"; then
                :
            else
                bad "$doc: anchor '#$anchor' is not a heading in $file"
                bad_links=$((bad_links + 1))
            fi
        fi
    done
    if [ "$bad_links" -eq 0 ]; then
        ok "$doc: $total internal link(s) resolve"
    fi
}

for doc in $DOCS; do
    check_links "$doc"
done

if command -v "$NODE" >/dev/null 2>&1; then
    if "$NODE" "$WORK/doccheck.mjs" width $DOCS docs/m3-design.md \
            >"$WORK/width.out" 2>&1; then
        ok "no owned doc line exceeds 100 columns (fences and URLs excluded)"
    else
        bad "a doc line exceeds 100 columns (fence/URL exempt):"
        sed -n '1,12p' "$WORK/width.out"
    fi
fi

# ---------------------------------------------------------------------------
say "version, package surface and CLI"
require_text package.json "\"version\": \"$VERSION\"" \
    "package.json version is $VERSION"
require_text package.json '"type": "module"' "package.json is ESM only"
require_text package.json '"private": true' "package.json is private (npm pack only)"
require_text package.json '"license": "MIT"' "package.json license is MIT"
require_text package.json '"node": ">=20.0.0"' "package.json requires Node >= 20"
require_text package.json '"dependencies": {}' "package.json has zero dependencies"
for key in '"./api"' '"./worker"' '"./core"' '"./package.json"' '"./types/index.d.ts"'; do
    require_text package.json "$key" "package.json exports key $key"
done
for file in js/api.mjs js/core.mjs js/worker-api.mjs js/worker-host.mjs \
        js/cache.mjs js/errors.mjs js/node-api.mjs types/index.d.ts \
        types/api.d.ts types/worker.d.ts types/core.d.ts \
        wasm/host-node.mjs wasm/host-worker.mjs; do
    if [ -f "$file" ]; then
        ok "package file exists: $file"
    else
        bad "package file is missing: $file"
    fi
done
if grep -q '0\.3\.0-m2' types/*.d.ts 2>/dev/null; then
    bad "types/*.d.ts still mention 0.3.0-m2"
else
    ok "types/*.d.ts carry no stale 0.3.0-m2 version"
fi
for doc in $DOCS; do
    if grep -Fq -- "$VERSION" "$doc"; then
        ok "$doc names the current version $VERSION"
    else
        bad "$doc does not name the current version $VERSION"
    fi
done
if grep -Fq '0.3.0-m2' README.md; then
    bad "README.md still claims the current version is 0.3.0-m2"
else
    ok "README.md does not claim the M2 version as current"
fi

BIN=$BUILD/x64lang
if [ ! -x "$BIN" ]; then
    if [ ! -x "$C6C" ]; then
        skip "build/x64lang is absent and the C6 compiler ($C6C) is missing"
    else
        if lock ./build.sh >"$WORK/build.log" 2>&1; then
            ok "built build/x64lang for the CLI checks"
        else
            bad "./build.sh failed while preparing the CLI checks"
            tail -12 "$WORK/build.log"
        fi
    fi
fi
if [ -x "$BIN" ]; then
    version_out=$("$BIN" --version 2>/dev/null)
    if [ "$version_out" = "x64lang $VERSION" ]; then
        ok "--version prints x64lang $VERSION"
    else
        bad "--version prints '$version_out', want 'x64lang $VERSION'"
    fi
    if "$BIN" --help >"$WORK/help.out" 2>"$WORK/help.err"; then
        ok "--help exits 0"
    else
        bad "--help did not exit 0"
    fi
    if [ -s "$WORK/help.err" ]; then
        bad "--help wrote to stderr"
    fi
    if head -1 "$WORK/help.out" | grep -Fq -- "$VERSION"; then
        ok "--help carries the $VERSION version line"
    else
        bad "--help does not carry the $VERSION version line"
    fi
    for flag in --notice --cache-dir --no-cache; do
        if grep -Fq -- "$flag" "$WORK/help.out"; then
            ok "--help lists $flag"
        else
            bad "--help does not list $flag"
        fi
    done
    if "$BIN" --notice >"$WORK/notice.out" 2>"$WORK/notice.err"; then
        ok "--notice exits 0"
    else
        bad "--notice did not exit 0"
    fi
    if [ -s "$WORK/notice.err" ]; then
        bad "--notice wrote to stderr"
    fi
    for text in 'Limits (M3)' 'No authorization bypass'; do
        require_text "$WORK/notice.out" "$text" "--notice states: $text"
    done
else
    skip "CLI output checks skipped (no build/x64lang)"
fi

# ---------------------------------------------------------------------------
say "the ten host imports (docs and source agree exactly)"
want=$(printf '%s\n' $IMPORTS | sort | tr '\n' ' ')
for file in docs/wasm.md wasm/x64_runtime.c js/core.mjs; do
    got=$(grep -oE '__x64_host_[a-z_]+' "$file" | sort -u | tr '\n' ' ')
    if [ "$got" = "$want" ]; then
        ok "$file names exactly the ten env imports"
    else
        bad "$file import set differs: '$got'"
    fi
done

say "ABI 3, traps, Worker API and cache flags"
check_names docs/wasm.md $ABI_SYMS
check_names wasm/x64_runtime.c x64_runtime_abi x64_init_stack x64_last_trap \
    x64_last_trap_module x64_last_trap_offset x64_diag_fn_count \
    x64_diag_fn_addr x64_diag_fn_size x64_diag_fn_name X64_ABI_VERSION
check_names src/x64/lift.c6 x64_program_abi x64_init_stack x64_diag_fn_count \
    x64_diag_fn_addr x64_diag_fn_size x64_diag_fn_name
check_names js/core.mjs x64_program_abi x64_runtime_abi x64_last_trap \
    x64_last_trap_module x64_last_trap_offset
require_text docs/wasm.md 'X64_ABI_VERSION 3' \
    "docs/wasm.md documents ABI version 3"
require_text src/x64/lift.c6 'ret i64 3' \
    "the lifter probe returns ABI 3"
check_names docs/wasm.md $WORKER_NAMES
check_names README.md $WORKER_NAMES
check_names js/api.mjs createWorkerRuntime createNodeWorkerFactory \
    createBrowserWorkerFactory workerUrl
check_names js/worker-api.mjs createWorkerRuntime createNodeWorkerFactory \
    createBrowserWorkerFactory workerUrl
check_names js/worker-host.mjs createWorkerHost
for kind in run dispose stdout stderr exit error; do
    require_text docs/wasm.md "type: '$kind'" "docs/wasm.md documents the '$kind' message"
done
for file in README.md docs/wasm.md; do
    check_names "$file" --cache-dir --no-cache cacheDir
done
require_text README.md 'cache=hit' "README.md documents the lift cache hit marker"
require_text README.md 'result.cache' "README.md documents the RunResult cache field"
if [ -x "$BIN" ]; then
    for flag in --cache-dir --no-cache; do
        if grep -Fq -- "$flag" "$WORK/help.out"; then
            ok "the CLI help exposes $flag"
        else
            bad "the CLI help does not expose $flag"
        fi
    done
fi

check_names docs/wasm.md 'x64lang: guest trap at 0x' \
    'x64lang: bad guest address 0x' 'x64lang: self-modifying code at 0x'
check_names wasm/x64_runtime.c 'x64lang: guest trap at ' \
    'x64lang: bad guest address ' 'x64lang: self-modifying code at '
check_names README.md 'x64lang: self-modifying code at 0x'
for code in 132 134; do
    require_text docs/wasm.md "$code" "docs/wasm.md documents exit code $code"
done
require_text docs/wasm.md 'AbortSignal' "docs/wasm.md documents AbortSignal"
require_text docs/wasm.md 'timeoutMs' "docs/wasm.md documents timeoutMs"
require_text docs/wasm.md '协作' "docs/wasm.md says main-thread cancellation is cooperative"

# ---------------------------------------------------------------------------
say "honest limits and TODO status"
require_text README.md 'browser Cache API' \
    "README.md names the unimplemented browser Cache API"
require_text README.md 'Node-worker cold-start' \
    "README.md names the unasserted Node-worker budget"
require_text README.md 'SMC' "README.md documents the SMC trap"
require_text README.md 'closed-set' "README.md documents the closed dlopen set"
require_text README.md 'no interpreter' "README.md documents the no-interpreter limit"
require_text docs/wasm.md '浏览器 Cache API 未实现' \
    "docs/wasm.md says the browser Cache API is not implemented"
require_text docs/wasm.md 'Node-worker 冷启动预算未断言' \
    "docs/wasm.md says the Node-worker budget is not asserted"
require_text TODO.md '浏览器 Cache API' "TODO.md lists the browser Cache API"
require_text TODO.md 'Node-worker' "TODO.md lists the Node-worker budget"
require_text TODO.md 'S-1' "TODO.md lists the S-1 split"
require_text TODO.md 'M4' "TODO.md still lists the M4 work"
require_text TODO.md 'PASS: x64lang M4' "TODO.md records the M4 gate result"

# No false M4 toolchain claim: PASS: x64lang M4 means the aarch64/riscv64
# binaries really ran under qemu, so a doc that still calls those toolchains
# unavailable (or records M4 as environment-blocked) is a false claim.
for file in $DOCS; do
    forbid "$file" 'No aarch64/riscv64 cross toolchains' \
        'false M4 toolchain claim'
    forbid "$file" 'M4 stays gated on toolchain availability' \
        'false M4 toolchain claim'
    forbid "$file" 'recorded as an environment blocker' \
        'false M4 toolchain claim'
    forbid "$file" '交叉工具链不可用' 'false M4 toolchain claim'
    forbid "$file" '交叉工具链在本环境不可用' 'false M4 toolchain claim'
    forbid "$file" '没有 aarch64/riscv64 交叉工具链' 'false M4 toolchain claim'
    forbid "$file" '本环境没有 aarch64/' 'false M4 toolchain claim'
    forbid "$file" 'native 参考只支持 x86-64' 'false M4 toolchain claim'
    forbid "$file" 'M4 只能记录为环境阻塞' 'false M4 toolchain claim'
    forbid "$file" '无交叉工具链时记录为环境阻塞' 'false M4 toolchain claim'
done

CARD_HASHES="a80527e:a3586d7:97b692e:2fac0b8:c229025:2a52ad8:2184fcd"
CARD_HASHES="$CARD_HASHES:3334618:feee48d:68bf86f:f4454bd:0fc0105"
CARD_HASHES="$CARD_HASHES:1c0d21d:5f9af23"
for card in M3-0 M3-1 M3-2 M3-3 M3-4 M3-5a M3-5b M3-6a M3-6b M3-6c M3-7 \
        M3-A M4-1 M4-2; do
    if grep -Fq -- "- [x] **$card" TODO.md; then
        ok "TODO.md marks $card done"
    else
        bad "TODO.md does not mark $card done"
    fi
done
old_ifs=$IFS
IFS=:
if git rev-parse --git-dir >/dev/null 2>&1; then
    for hash in $CARD_HASHES; do
        if grep -Fq -- "$hash" TODO.md; then
            ok "TODO.md records card hash $hash"
        else
            bad "TODO.md is missing card hash $hash"
        fi
        if git cat-file -e "$hash^{commit}" 2>/dev/null; then
            ok "git history contains $hash"
        else
            bad "git history does not contain $hash"
        fi
    done
else
    skip "not a git checkout; card hashes are checked against TODO.md only"
    for hash in $CARD_HASHES; do
        if grep -Fq -- "$hash" TODO.md; then
            ok "TODO.md records card hash $hash"
        else
            bad "TODO.md is missing card hash $hash"
        fi
    done
fi
IFS=$old_ifs

# ---------------------------------------------------------------------------
say "forbidden stale claims"
for file in $DOCS; do
    forbid "$file" 'M3 not started' 'M3 not started'
    forbid "$file" 'M3 未开始' 'M3 未开始'
    forbid "$file" 'M3 尚未开始' 'M3 尚未开始'
    forbid "$file" 'M2 only' 'M2 only'
    forbid "$file" 'M2-only' 'M2-only'
    forbid "$file" 'does not support argv/env' 'argv/env unsupported'
    forbid "$file" 'no argv/env' 'no argv/env'
    forbid "$file" 'argv/env not implemented' 'argv/env not implemented'
    forbid "$file" 'argv/env 未实现' 'argv/env 未实现'
    forbid "$file" 'Cache API is implemented' 'browser cache implemented'
    forbid "$file" 'Cache API 已实现' 'browser cache implemented'
done
forbid README.md 'not implemented' 'README must state limits as limits'
forbid docs/wasm.md 'M3 不增加宿主 import' 'ten imports claim'

# The landed M4 gate must stay explicit in both the README and the roadmap;
# the M3-A history (0fc0105) and the frozen M3 design target stay checked too.
require_text README.md 'M4 cross-backend gate has landed' \
    "README.md states the M4 gate has landed"
require_text README.md 'PASS: x64lang M4' "README.md names the M4 gate result"
require_text README.md '1c0d21d' "README.md names the M4-1 commit"
require_text README.md '5f9af23' "README.md names the M4-2 commit"
require_text README.md '0fc0105' "README.md names the M3-A commit"
require_text docs/roadmap.md 'M4 门禁已落地' \
    "docs/roadmap.md states the M4 gate has landed"
require_text docs/roadmap.md 'PASS: x64lang M4' \
    "docs/roadmap.md names the M4 gate result"
require_text docs/roadmap.md '1c0d21d' "docs/roadmap.md names the M4-1 commit"
require_text docs/roadmap.md '5f9af23' "docs/roadmap.md names the M4-2 commit"
require_text docs/roadmap.md '0fc0105' "docs/roadmap.md names the M3-A commit"
require_text docs/design.md '0fc0105' "docs/design.md names the M3-A commit"
require_text docs/product.md '0fc0105' "docs/product.md names the M3-A commit"
require_text docs/wasm.md '0fc0105' "docs/wasm.md names the M3-A commit"
require_text docs/m3-design.md 'PASS: x64lang M3' \
    "docs/m3-design.md keeps the frozen M3 gate target"
# M3 stays history: `PASS: x64lang M3` may appear in the frozen design and in
# dated M3 notes, but no doc may present it as the current final gate now that
# tests/run.sh ends `PASS: x64lang M4`.
forbid README.md 'still ends `PASS: x64lang M3`' 'stale M3 final gate'
forbid README.md 'still ends PASS: x64lang M3' 'stale M3 final gate'
forbid README.md 'final gate is `PASS: x64lang M3`' 'stale M3 final gate'
forbid docs/roadmap.md '末行仍是 `PASS: x64lang M3`' 'stale M3 final gate'
forbid docs/roadmap.md '总门禁仍是 `PASS: x64lang M3`' 'stale M3 final gate'
forbid docs/roadmap.md '最终仍是 `PASS: x64lang M3`' 'stale M3 final gate'
forbid README.md 'M3 acceptance gate has not landed' 'stale pre-M3-A README'
forbid docs/roadmap.md '总门禁尚未落地' 'stale pre-M3-A roadmap'
forbid TODO.md '总门禁待 M3-A' 'stale pre-M3-A TODO'
forbid TODO.md 'M3-A 总门禁未落地' 'stale pre-M3-A TODO'
forbid docs/design.md '尚未落地' 'stale pre-M3-A design'
forbid docs/product.md '尚未落地' 'stale pre-M3-A product'
forbid docs/wasm.md '尚未落地' 'stale pre-M3-A wasm'

finish
