#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/c99/dso_lib.sh -- the --lib / multi-DSO case under --backend=c99.
#
# Why this file exists: the differential and slice-invariance legs never pass
# --lib, so nothing in the default run lifts a *program plus its DSO*. A layout
# change that put a guest window over the module area (MODULE_BASE ..
# MODULE_BASE + MODULE_SLOT * MODULE_MAX = 0x10000000 .. 0x20000000, x64.link)
# therefore passed every suite and still refused every DSO program at link time
# with "module 'libx.so' at 0x11000000 overlaps the mmap window". This case is
# the guard: it builds a DSO and a no-libc main that calls into it, lifts the
# pair with --lib, compiles the emitted tree, runs it, and requires the same
# stdout bytes and exit status as the native run of the same pair.
#
#   sh tests/c99/dso_lib.sh      # exit 0 and "PASS: c99 --lib multi-DSO"
#
# Exit: 0 pass, 1 fail, 3 the pipeline is not available in this checkout (no
# build/x64lang, no C compiler, or no make). 3 is the same "unavailable" code
# scripts/c99.sh uses, so a caller can tell a broken checkout from a bug.
set -u

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
X64LANG=$ROOT/build/x64lang
if [ ! -x "$X64LANG" ]; then
    printf 'SKIP: no %s (run ./build.sh first)\n' "$X64LANG"
    exit 3
fi
if ! command -v cc >/dev/null 2>&1; then
    printf 'SKIP: no C compiler on PATH\n'
    exit 3
fi
if ! command -v make >/dev/null 2>&1; then
    printf 'SKIP: no make on PATH\n'
    exit 3
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c99-dso.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT INT TERM HUP

fail() {
    printf 'FAIL: %s\n' "$*"
    if [ -f "$W/x64lang.log" ]; then
        printf '  x64lang: %s\n' "$(tail -2 "$W/x64lang.log" | tr '\n' ' ')"
    fi
    if [ -f "$W/make.log" ]; then
        printf '  make: %s\n' "$(grep -m1 -i error "$W/make.log" | cut -c1-160)"
    fi
    if [ -f "$W/c99.err" ]; then
        printf '  c99 stderr: %s\n' "$(tail -2 "$W/c99.err" | tr '\n' ' ')"
    fi
    exit 1
}

# ---- the guest pair: a DSO with one exported function, a main that calls it.
# No libc on either side: the main talks to the kernel through raw syscalls, so
# the case needs nothing from the host but cc, ld and the runtime x64lang
# emits. The call into the DSO is the point -- a single-ELF program cannot
# catch a window placed over the module area.
cat >"$W/libx.c" <<'EOF'
int add(int a, int b)
{
    return a + b;
}
EOF

cat >"$W/mainx.c" <<'EOF'
extern int add(int, int);

static long sys_write(int fd, const void *buf, unsigned long n)
{
    long r;
    __asm__ volatile("syscall" : "=a"(r)
                     : "a"(1), "D"(fd), "S"(buf), "d"(n)
                     : "rcx", "r11", "memory");
    return r;
}

static void sys_exit(int code)
{
    __asm__ volatile("syscall" :: "a"(60), "D"(code));
    for (;;) { }
}

void _start(void)
{
    int r = add(1, 2);
    char buf[2];
    buf[0] = (char)('0' + r);
    buf[1] = '\n';
    sys_write(1, buf, 2);
    sys_exit(0);
}
EOF

cd "$W" || exit 1
cc -shared -fPIC -nostdlib -o libx.so libx.c || fail "cc cannot build the DSO"
cc -nostdlib -no-pie -o mainx mainx.c -L. -lx -Wl,-rpath,'$ORIGIN' \
    || fail "cc cannot build the no-libc main"

# ---- the oracle: what the host itself does with the same pair.
LD_LIBRARY_PATH=. ./mainx >"$W/native.out" 2>"$W/native.err"
native_rc=$?
if [ ! -s "$W/native.out" ]; then
    fail "the native reference printed nothing (exit $native_rc)"
fi

# ---- lift the pair. Run from $ROOT: the emitter finds the C99 support layer by
# walking up from the output tree and from the working directory, and $W is
# neither, so the tree would be emitted without support/ and would not compile.
cd "$ROOT" || exit 1
"$X64LANG" "$W/mainx" --backend=c99 --lib "$W/libx.so" -o "$W/out.d/" \
    >"$W/x64lang.log" 2>&1 || fail "--backend=c99 --lib refused the DSO program"
if [ ! -d "$W/out.d" ]; then
    fail "the translator reported success but wrote no tree"
fi

# ---- the layout invariant, checked on the emitted constants as well as by
# running: no guest window may sit over the module area
# [0x10000000, 0x20000000) or over the TLS window (0x20000000, 1 MiB). Doing
# it here means the guard still bites when the overlap happens to be survivable
# at run time (an empty module area, a small enough window).
mmap_base=$(sed -n 's/.*uint64_t x64_mmap_base = \([0-9]*\)ull;.*/\1/p' \
    "$W"/out.d/x64c_data_*.c 2>/dev/null | head -1)
mmap_size=$(sed -n 's/.*uint64_t x64_mmap_size = \([0-9]*\)ull;.*/\1/p' \
    "$W"/out.d/x64c_data_*.c 2>/dev/null | head -1)
if [ -z "$mmap_base" ] || [ -z "$mmap_size" ]; then
    fail "the emitted tree carries no @x64_mmap_base/@x64_mmap_size"
fi
mmap_end=$((mmap_base + mmap_size))
# Forbidden: [0x10000000, 0x20100000) = the module area (MODULE_BASE ..
# MODULE_BASE + MODULE_SLOT*MODULE_MAX) plus the 1 MiB TLS window at
# 0x20000000.
if [ "$mmap_base" -lt 537001984 ] && [ "$mmap_end" -gt 268435456 ]; then
    fail "the mmap window [$(printf '0x%x' "$mmap_base"), $(printf '0x%x' "$mmap_end")) covers the module area [0x10000000, 0x20000000) and/or the TLS window at 0x20000000"
fi

# ---- compile the emitted tree and run it.
( cd "$W/out.d" && make -j"${C99_DSO_JOBS:-2}" >"$W/make.log" 2>&1 ) \
    || fail "the emitted tree does not compile"
if [ ! -x "$W/out.d/app" ]; then
    fail "make reported success but wrote no app"
fi
( cd "$W/out.d" && ./app >"$W/c99.out" 2>"$W/c99.err" )
c99_rc=$?

# ---- the assertion: same bytes, same status.
if ! cmp -s "$W/native.out" "$W/c99.out"; then
    fail "stdout differs: native '$(tr -d '\n' <"$W/native.out")' vs c99 '$(tr -d '\n' <"$W/c99.out")'"
fi
if [ "$native_rc" -ne "$c99_rc" ]; then
    fail "exit status differs: native $native_rc vs c99 $c99_rc"
fi

printf 'DETAIL: --lib mainx+libx.so, native exit %s, c99 exit %s, stdout %s byte(s)\n' \
    "$native_rc" "$c99_rc" "$(wc -c <"$W/c99.out" | tr -d ' ')"
printf 'PASS: c99 --lib multi-DSO\n'
exit 0
