#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/c99/symbols.sh -- static namespace hygiene for the C99 backend.
#
# `./build.sh` compiles every .c6 file in one c6c invocation. In that mode the
# three namespaces below are shared by the whole program (docs/c99-design.md
# §6.6), and a violation shows up either as a cryptic "结构体没有成员 ..."
# error far away from the cause or as an undefined symbol at link time. This
# script turns the three conventions into assertions so the next violation is
# caught by name, file and line before someone has to bisect a red build:
#
#   1. struct tags: a tag is global, so no tag may be defined twice anywhere
#      under src/. The C99 AST types therefore carry the `Ir` prefix
#      (IrModule, IrInsn, ...).
#   2. static function names: two modules may not use the same static helper
#      name; each C99 module prefixes its helpers with ast_/parse_/emit_/
#      cf_/int_/mem_/fp_/atomic_.
#   3. module-qualified calls: a public function from emit.c6/ast.c6/parse.c6
#      is called from another module as `module.name(...)`; a bare `name(...)`
#      in another module is a link-time undefined symbol.
#
# Check 1 scans every .c6 under src/ because the tag namespace is per c6c
# invocation, not per directory; checks 2 and 3 are limited to
# src/x64/c99/*.c6 (the modules this convention covers). Only the three items
# above are checked -- whitespace, tabs and general style are out of scope.
#
#   tests/c99/symbols.sh              # gate: PASS line + exit 0, or FAIL + exit 1
#   tests/c99/symbols.sh --fix-plan   # advisory sed commands, nothing is modified
#   tests/c99/symbols.sh --root DIR   # diagnose another tree (self-test)
#
# The tree is expected to be red today: the collisions are real, and the FAIL
# listing is the work list. --fix-plan is for integrating the renames; it
# prints one `sed -i` command per file and rename, exits 0 and changes nothing.
#
# A missing src/x64/c99 directory is a FAIL, never a skip (docs/coding-style.md
# §11). Exit codes: 0 clean (or --fix-plan), 1 violations / missing tree,
# 2 usage.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
FIXPLAN=0
TAB=$(printf '\t')

usage() {
    cat <<'USAGE'
usage: tests/c99/symbols.sh [--fix-plan] [--root DIR]

  --fix-plan   do not modify anything; print the per-file sed commands that
               would rename the colliding symbols (advisory, exit 0)
  --root DIR   diagnose the tree rooted at DIR instead of this checkout
               (used by the self-test with a mktemp -d fixture)
USAGE
}

while [ $# -gt 0 ]; do
    case $1 in
    --fix-plan)
        FIXPLAN=1
        shift
        ;;
    --root)
        if [ $# -lt 2 ]; then
            printf 'symbols.sh: --root needs a directory\n' >&2
            exit 2
        fi
        ROOT=$2
        shift 2
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'symbols.sh: unknown argument: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
done

C99=$ROOT/src/x64/c99
SRC=$ROOT/src

if [ ! -d "$C99" ]; then
    printf 'FAIL: %s does not exist; run this from an x64lang tree or pass --root\n' "$C99" >&2
    exit 1
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/x64c-symbols.XXXXXX") || {
    printf 'symbols.sh: cannot create a temporary directory\n' >&2
    exit 1
}
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

# Deterministic file lists. Globs are sorted by the shell; find output is
# sorted so the report and the fix plan are stable across runs.
: >"$TMP/c99.txt"
for f in "$C99"/*.c6; do
    if [ -f "$f" ]; then
        printf '%s\n' "$f" >>"$TMP/c99.txt"
    fi
done
if [ ! -s "$TMP/c99.txt" ]; then
    printf 'FAIL: no .c6 files in %s\n' "$C99" >&2
    exit 1
fi
find "$SRC" -type f -name '*.c6' | LC_ALL=C sort >"$TMP/src.txt"
if [ ! -s "$TMP/src.txt" ]; then
    printf 'FAIL: no .c6 files under %s\n' "$SRC" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 1. struct tags: `^struct NAME {` must be unique across the whole src tree.
# ---------------------------------------------------------------------------
: >"$TMP/structs.txt"
while IFS= read -r f; do
    awk '
    /^struct[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*\{/ {
        line = $0
        sub(/^struct[ \t]+/, "", line)
        name = line
        sub(/[^A-Za-z0-9_].*$/, "", name)
        print name "\t" FILENAME ":" FNR
    }' "$f" >>"$TMP/structs.txt"
done <"$TMP/src.txt"

# Count distinct defining files: a prototype plus its definition in the same
# file is not a collision, two files defining the same tag is.
awk -v TAB="$TAB" -F"$TAB" '
{
    split($2, at, ":")
    key = $1 TAB at[1]
    if (!(key in seen)) {
        seen[key] = 1
        n[$1]++
        where[$1] = where[$1] (where[$1] == "" ? "" : " ") $2
    }
}
END {
    for (name in n)
        if (n[name] > 1)
            print name TAB where[name]
}' "$TMP/structs.txt" | sort >"$TMP/struct_dup.txt"

# ---------------------------------------------------------------------------
# 2. static function names: `static ... name(` in two different C99 modules.
# ---------------------------------------------------------------------------
: >"$TMP/statics.txt"
while IFS= read -r f; do
    awk '
    /^static[ \t]/ {
        if ($0 ~ /;[ \t]*$/)    # prototype, not a definition
            next
        p = index($0, "(")
        if (p == 0)
            next
        head = substr($0, 1, p - 1)
        if (head ~ /=/)          # an initializer, not a declarator
            next
        if (!match(head, /[A-Za-z_][A-Za-z0-9_]*[ \t]*$/))
            next
        nm = substr(head, RSTART, RLENGTH)
        gsub(/[ \t]/, "", nm)
        print nm "\t" FILENAME ":" FNR
    }' "$f" >>"$TMP/statics.txt"
done <"$TMP/c99.txt"

# sort -u folds a forward declaration and its definition in one file into one
# (name, file) pair; only a name in two different files is a collision.
sort -u "$TMP/statics.txt" >"$TMP/statics_u.txt"
awk -v TAB="$TAB" -F"$TAB" '
{
    split($2, at, ":")
    key = $1 TAB at[1]
    if (!(key in seen)) {
        seen[key] = 1
        n[$1]++
        where[$1] = where[$1] (where[$1] == "" ? "" : " ") $2
    }
}
END {
    for (name in n)
        if (n[name] > 1)
            print name TAB where[name]
}' "$TMP/statics_u.txt" | sort >"$TMP/static_dup.txt"

# ---------------------------------------------------------------------------
# 3. cross-module calls without the module prefix.
#
# Public function = a top-level, non-static function definition in ast.c6,
# emit.c6 or parse.c6 (prototypes end in ';' and are skipped). A caller in
# another *module* must write `module.name(...)`; the parser on the c6c side
# only gives the definition its module-prefixed symbol, so a bare call across a
# module boundary is an undefined symbol at link time (docs/c99-design.md 6.6).
# The parts of the C99 backend all declare `module x64.c99;`, so a call from one
# part to another is an ordinary same-module call and a bare name is correct;
# only a part that declares a different module has to qualify.
# ---------------------------------------------------------------------------
: >"$TMP/exports.txt"
for base in ast emit parse; do
    f=$C99/$base.c6
    if [ ! -f "$f" ]; then
        continue
    fi
    # The module the file declares; the file name is only a fallback for a
    # part that names no module at all.
    mod=$(sed -n 's/^module[ \t][ \t]*\([A-Za-z0-9_.]*\);.*/\1/p' "$f" | head -n 1)
    [ -n "$mod" ] || mod=$base
    awk -v mod="$mod" '
    /^[A-Za-z_]/ && !/^static[ \t]/ && /\(/ {
        if ($0 ~ /;[ \t]*$/)     # prototype, not a definition
            next
        p = index($0, "(")
        if (p == 0)
            next
        head = substr($0, 1, p - 1)
        if (head ~ /=/)          # a global initializer, not a function
            next
        if (!match(head, /[A-Za-z_][A-Za-z0-9_]*[ \t]*$/))
            next
        nm = substr(head, RSTART, RLENGTH)
        gsub(/[ \t]/, "", nm)
        print nm "\t" mod
    }' "$f" >>"$TMP/exports.txt"
done
sort -u "$TMP/exports.txt" >"$TMP/exports_u.txt"

# Generate one awk program: BEGIN{ exported[name]=module ... } + a call scanner
# that strips // and /* */ comments and string/char literals first, so text in
# a diagnostic string can never look like a call.
{
    printf 'BEGIN {\n'
    awk -F"$TAB" '
    {
        if (!($1 in m))
            m[$1] = $2
    }
    END {
        for (nm in m)
            printf "    exported[\"%s\"] = \"%s\"\n", nm, m[nm]
    }' "$TMP/exports_u.txt"
    printf '}\n'
    cat <<'AWK'
function clean(s,   out, i, c, n, d, q) {
    out = ""
    n = length(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (inc) {
            if (c == "*" && substr(s, i + 1, 1) == "/") {
                inc = 0
                i++
            }
            continue
        }
        if (c == "/" && substr(s, i + 1, 1) == "*") {
            inc = 1
            i++
            continue
        }
        if (c == "/" && substr(s, i + 1, 1) == "/")
            break
        if (c == "\"" || c == "'") {
            q = c
            i++
            while (i <= n) {
                d = substr(s, i, 1)
                if (d == "\\") {
                    i += 2
                    continue
                }
                if (d == q)
                    break
                i++
            }
            out = out " "
            continue
        }
        out = out c
    }
    return out
}
BEGIN {
    n = split(localnames, la, " ")
    for (i = 1; i <= n; i++)
        if (la[i] != "")
            localdef[la[i]] = 1
}
FNR == 1 { inc = 0 }
{
    line = clean($0)
    # Only indented lines are statement/call sites; a column-0 line is a
    # top-level declaration or definition, not a call.
    if (line !~ /^[ \t]/)
        next
    rest = line
    while (match(rest, /[A-Za-z_][A-Za-z0-9_]*[ \t]*\(/)) {
        tok = substr(rest, RSTART, RLENGTH)
        pre = substr(rest, 1, RSTART - 1)
        nm = tok
        sub(/[ \t]*\($/, "", nm)
        if ((nm in exported) && exported[nm] != this && !(nm in localdef)) {
            # A name reached through `module.` is already qualified.
            if (pre !~ /\.[ \t]*$/)
                print FILENAME TAB FNR TAB nm TAB exported[nm]
        }
        rest = substr(rest, RSTART + RLENGTH)
    }
}
AWK
} >"$TMP/calls.awk"

: >"$TMP/calls.txt"
while IFS= read -r f; do
    base=$(basename "$f" .c6)
    # Names defined in this very file shadow an export of the same name, so a
    # bare call to one of them is local, not a missing module prefix.
    localnames=$(
        awk '
        /^static[ \t]/ && /\(/ {
            p = index($0, "(")
            if (p == 0)
                next
            head = substr($0, 1, p - 1)
            if (head ~ /=/)
                next
            if (match(head, /[A-Za-z_][A-Za-z0-9_]*[ \t]*$/)) {
                nm = substr(head, RSTART, RLENGTH)
                gsub(/[ \t]/, "", nm)
                printf "%s ", nm
            }
        }' "$f"
    )
    thismod=$(sed -n 's/^module[ \t][ \t]*\([A-Za-z0-9_.]*\);.*/\1/p' "$f" | head -n 1)
    [ -n "$thismod" ] || thismod=$base
    awk -v this="$thismod" -v localnames="$localnames" -v TAB="$TAB" \
        -f "$TMP/calls.awk" "$f" \
        >>"$TMP/calls.txt"
done <"$TMP/c99.txt"
sort -u "$TMP/calls.txt" >"$TMP/calls_u.txt"

# ---------------------------------------------------------------------------
# Report / fix plan.
# ---------------------------------------------------------------------------
nstruct=$(wc -l <"$TMP/struct_dup.txt" | tr -d ' ')
nstatic=$(wc -l <"$TMP/static_dup.txt" | tr -d ' ')
ncall=$(wc -l <"$TMP/calls_u.txt" | tr -d ' ')

rel() {
    case $1 in
    "$ROOT"/*) printf '%s' "${1#"$ROOT"/}" ;;
    *) printf '%s' "$1" ;;
    esac
}

# `path:line path:line ...` (raw find paths) -> "path:line path:line ..."
show_locs() {
    sep=
    for loc in $1; do
        printf '%s%s:%s' "$sep" "$(rel "${loc%:*}")" "${loc##*:}"
        sep=' '
    done
}

# `name<TAB>path:line path:line ...` -> one sed per (name, file).
plan_struct() {
    while IFS=$TAB read -r name where; do
        [ -n "$name" ] || continue
        for loc in $where; do
            file=${loc%:*}
            case $file in
            "$C99"/*)
                printf "# struct tag %s -> Ir%s (C99 AST type)\n" "$name" "$name"
                printf "sed -i -E 's/\\\\b%s\\\\b/Ir%s/g' %s\n" \
                    "$name" "$name" "$(rel "$file")"
                ;;
            esac
        done
    done <"$TMP/struct_dup.txt"
}

static_prefix() {
    case $(basename "$1") in
    ast.c6) printf 'ast' ;;
    parse.c6) printf 'parse' ;;
    emit.c6) printf 'emit' ;;
    emit_cf.c6) printf 'cf' ;;
    emit_int.c6) printf 'int' ;;
    emit_mem.c6) printf 'mem' ;;
    emit_fp.c6) printf 'fp' ;;
    emit_atomic.c6) printf 'atomic' ;;
    *) printf 'c99' ;;
    esac
}

plan_static() {
    while IFS=$TAB read -r name where; do
        [ -n "$name" ] || continue
        for loc in $where; do
            file=${loc%:*}
            prefix=$(static_prefix "$file")
            printf "# static %s -> %s_%s (module prefix)\n" "$name" "$prefix" "$name"
            printf "sed -i -E 's/\\\\b%s\\\\b/%s_%s/g' %s\n" \
                "$name" "$prefix" "$name" "$(rel "$file")"
        done
    done <"$TMP/static_dup.txt"
}

plan_calls() {
    awk -v TAB="$TAB" -F"$TAB" '
    {
        key = $1 SUBSEP $3 SUBSEP $4
        if (!(key in seen)) {
            seen[key] = 1
            print $1 TAB $3 TAB $4
        }
    }' "$TMP/calls_u.txt" | while IFS=$TAB read -r file name mod; do
        [ -n "$name" ] || continue
        printf '# call %s() in %s -> %s.%s\n' "$name" "$(rel "$file")" "$mod" "$name"
        # Drop the bare local prototype, then qualify the call sites. The
        # second sed leaves an already-qualified `module.name(` alone.
        printf "sed -i -E '/^[A-Za-z_].*[ *]%s[ \\t]*\\\\(.*\\\\);[ \\t]*$/d' %s\n" \
            "$name" "$(rel "$file")"
        printf "sed -i -E 's/(^|[^.A-Za-z0-9_])%s\\\\(/\\\\1%s.%s(/g' %s\n" \
            "$name" "$mod" "$name" "$(rel "$file")"
    done
}

if [ "$FIXPLAN" -eq 1 ]; then
    printf '# tests/c99/symbols.sh --fix-plan: advisory only, nothing is modified.\n'
    printf '# Generated from the current tree; review each command before running.\n'
    if [ "$nstruct$nstatic$ncall" = "000" ]; then
        printf '# nothing to fix: no collisions found.\n'
        exit 0
    fi
    plan_struct
    plan_static
    plan_calls
    exit 0
fi

if [ "$nstruct" -eq 0 ] && [ "$nstatic" -eq 0 ] && [ "$ncall" -eq 0 ]; then
    printf 'PASS: c99 symbol hygiene\n'
    exit 0
fi

printf 'FAIL: c99 symbol hygiene: %s struct tag collision(s), %s static name collision(s), %s unqualified call(s)\n' \
    "$nstruct" "$nstatic" "$ncall"

if [ "$nstruct" -gt 0 ]; then
    printf '\n== struct tag defined in two modules (c6c has one tag namespace)\n'
    while IFS=$TAB read -r name where; do
        [ -n "$name" ] || continue
        printf 'FAIL: struct %s: ' "$name"
        show_locs "$where"
        printf '\n' 
    done <"$TMP/struct_dup.txt"
fi

if [ "$nstatic" -gt 0 ]; then
    printf '\n== static function with the same name in two C99 modules\n'
    while IFS=$TAB read -r name where; do
        [ -n "$name" ] || continue
        printf 'FAIL: static %s: ' "$name"
        show_locs "$where"
        printf '\n' 
    done <"$TMP/static_dup.txt"
fi

if [ "$ncall" -gt 0 ]; then
    printf '\n== public function called without its module prefix\n'
    while IFS=$TAB read -r file line name mod; do
        [ -n "$name" ] || continue
        printf 'FAIL: %s:%s: call %s() here; write %s.%s()\n' \
            "$(rel "$file")" "$line" "$name" "$mod" "$name"
    done <"$TMP/calls_u.txt"
fi

printf '\nFAIL: c99 symbol hygiene (%s + %s + %s)\n' "$nstruct" "$nstatic" "$ncall"
exit 1
