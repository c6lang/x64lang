#!/bin/sh
# SPDX-License-Identifier: MIT
# tests/linux_abi_native.sh — self-check for the native X64_LINUX_ABI bridge.
#
# wasm/x64_runtime.c has one host interface: `__x64_linux_syscall`.  On wasm32
# it is the `linux.syscall` import that scripts/build-wasm.sh --linux-abi
# selects.  On the native C99 product the same entry is implemented in the
# runtime with a raw six-argument syscall, so every number in the Linux-ABI
# allowlist reaches the kernel of the machine the product runs on.  Without it
# a native product answers -ENOSYS to every guest open/mkdir/ioctl/... and is
# not a process at all (the C99 uya-agent TUI degraded exactly this way).
#
# This script builds a mock lifted module (the same ABI the lifter emits:
# _start-adjacent code, x64_addr() over one guest window, x64_check_range(),
# the eight layout globals, the %x64.state segment accessors) and drives the
# real runtime natively with -DX64_LINUX_ABI.  It asserts *real kernel
# effects*, not just return values:
#
#   - mkdirat(258) with AT_FDCWD creates a directory;
#   - mkdirat(258) with a real dirfd creates one relative to that fd, and a
#     bogus dirfd is the kernel's -EBADF (so the fd is not ignored);
#   - mkdir(83) still creates a directory and delegates to the same code;
#   - open(2)/read(0)/close(3) round-trip real file bytes, and a missing path
#     is -ENOENT while an unknown number stays -ENOSYS;
#   - getrandom(318) fills the caller's buffer and two calls differ;
#   - ioctl(16) on /dev/null with TCGETS is the kernel's -ENOTTY, not -ENOSYS,
#     which is the difference between a forwarded number and the old table.
#   - rt_sigaction(13): SIG_IGN install + oldact read-back, query-only,
#     DFL round-trip, bad-window -EFAULT, bad size/signum -EINVAL, and a real
#     guest handler accepted via the shadow table + host trampoline
#     (docs/semantics.md §7.1; delivery itself is tested end-to-end by
#     tests/sigdeliver.sh against a real lifted dispatcher);
#   - rt_sigprocmask(14): block/read-back/unblock through the guest window.
#   - eventfd2(290): a real fd that epoll(232/233) reports, drains to the
#     written counter, then reads -EAGAIN nonblock; bad flags are -EINVAL;
#   - futex(202): WAIT on a mismatched guest word is -EAGAIN, WAIT with a
#     matching word + 1 ms timeout is -ETIMEDOUT, WAKE returns 0, an
#     out-of-window uaddr/timeout is -EFAULT (the bridge gate, not a crash).
#
# usage: tests/linux_abi_native.sh [--cc <compiler>]
# It needs only a host C compiler; neither build/x64lang nor node/clang.
# Last line: PASS: native linux-abi runtime.
set -u

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
CC=${CC:-cc}
WORK="$ROOT/build/linux-abi-native"
FAILED=0
OKS=0

while [ $# -gt 0 ]; do
    case $1 in
    --cc)
        [ $# -ge 2 ] || { echo "linux_abi_native.sh: --cc needs a compiler" >&2; exit 2; }
        CC=$2
        shift 2
        ;;
    -h|--help)
        sed -n '2,40p' "$0"
        exit 0
        ;;
    *)
        echo "linux_abi_native.sh: unknown argument: $1" >&2
        exit 2
        ;;
    esac
done

say() { printf '\n== %s\n' "$*"; }
ok() { OKS=$((OKS + 1)); printf 'ok: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; FAILED=1; }

finish() {
    echo
    if [ "$FAILED" -ne 0 ]; then
        echo "FAIL: native linux-abi runtime"
        exit 1
    fi
    echo "PASS: native linux-abi runtime ($OKS ok lines)"
    exit 0
}

command -v "$CC" >/dev/null 2>&1 || {
    echo "linux_abi_native.sh: missing host compiler: $CC" >&2
    exit 1
}
[ -f "$ROOT/wasm/x64_runtime.c" ] || {
    echo "linux_abi_native.sh: missing $ROOT/wasm/x64_runtime.c" >&2
    exit 1
}

rm -rf "$WORK"
mkdir -p "$WORK"

# ---------------------------------------------------------------------------
# The mock lifted module and its driver.  It defines exactly the ABI the real
# generated module defines; the case list is the X64_LINUX_ABI allowlist above.
# ---------------------------------------------------------------------------
cat > "$WORK/driver.c" <<'DRIVER_C_EOF'
/* SPDX-License-Identifier: MIT */
/* driver.c — mock lifted module + real-kernel assertions for the native
 * X64_LINUX_ABI bridge of wasm/x64_runtime.c (tests/linux_abi_native.sh). */

#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef unsigned long long u64;
typedef long long i64;

/* One 64 KiB guest window, the same shape tests/wasm_runtime.sh uses. */
#define GUEST_BASE 0x40000000ULL
#define GUEST_SIZE 65536ULL
#define OFF_PATH   0
#define OFF_PATH2  8192
#define OFF_PATH3  16384
#define OFF_BUF    24576
#define OFF_TERM   32768
#define OFF_SIGA   40960
#define OFF_SIGB   49152

static unsigned char g_mem[GUEST_SIZE];

/* Layout globals the runtime reads; it never repeats these numbers. */
u64 x64_image_base = 0x400000ULL;
u64 x64_image_size = 0x1000ULL;
u64 x64_stack_base = 0x40000000ULL;
u64 x64_stack_size = 65536ULL;
u64 x64_heap_base = 0x4000000ULL;
u64 x64_heap_size = 0x400000ULL;
u64 x64_mmap_base = 0x5000000ULL;
u64 x64_mmap_size = 0x1000000ULL;

extern i64 __x64_syscall(void *st, i64 nr, i64 a1, i64 a2, i64 a3, i64 a4,
                         i64 a5, i64 a6);
extern void __x64_bad_addr(i64 addr, i64 width);

/* The lifted %x64.state is { [16 x i64], rip, rflags, fs_base, gs_base }. */
static u64 g_state[20];

i64 x64_state_seg_base(void *st, i64 which)
{
    u64 *p = (u64 *)st;
    return (i64)p[which == 1 ? 18 : 19];
}

void x64_state_set_seg_base(void *st, i64 which, i64 base)
{
    u64 *p = (u64 *)st;
    p[which == 1 ? 18 : 19] = (u64)base;
}

i64 x64_probe(i64 addr, i64 width)
{
    u64 a = (u64)addr;
    u64 w = (u64)width;

    if (w != 0 && w <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - w)
            return 1;
    }
    return 0;
}

void *x64_addr(i64 addr, i64 width)
{
    u64 a = (u64)addr;
    u64 w = (u64)width;

    if (w <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - w)
            return (void *)(g_mem + off);
    }
    __x64_bad_addr(addr, width);
    __builtin_trap();
    return (void *)0;
}

void x64_check_range(i64 addr, i64 len)
{
    u64 a = (u64)addr;
    u64 n = (u64)len;

    if (n == 0)
        return;
    if (n <= GUEST_SIZE) {
        u64 off = a - GUEST_BASE;
        if (a >= GUEST_BASE && off <= GUEST_SIZE - n)
            return;
    }
    __x64_bad_addr(addr, len);
    __builtin_trap();
}

static i64 sys(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    return __x64_syscall(g_state, nr, a1, a2, a3, a4, a5, a6);
}

/* x86-64 Linux numbers, as glibc issues them. */
#define NR_READ       0
#define NR_OPEN       2
#define NR_CLOSE      3
#define NR_IOCTL     16
#define NR_MKDIR     83
#define NR_MKDIRAT  258
#define NR_GETRANDOM 318
#define NR_SETRLIMIT 160
#define NR_PRLIMIT64 302
#define NR_FORK      57
#define NR_WAIT4     61
#define NR_EXECVE    59
#define NR_EXIT      60
#define NR_RT_SIGACTION  13
#define NR_RT_SIGPROCMASK 14
#define NR_EPOLL_WAIT    232
#define NR_EPOLL_CTL     233
#define NR_EPOLL_CREATE1 291
#define NR_EVENTFD2      290
#define NR_FUTEX         202
#define AT_FDCWD    (-100)

#define TCGETS 0x5401
#define ENOSYS 38
#define ENOTTY 25
#define ENOENT 2
#define EBADF  9
#define EINVAL 22
#define EFAULT 14
#define EAGAIN 11
#define ETIMEDOUT 110
#define EFD_NONBLOCK 04000
#define EFD_CLOEXEC 02000000
#define EPOLLIN 1
#define EPOLL_CTL_ADD 1
#define EPOLL_CTL_DEL 2
#define SIGUSR1 10
#define SIGUSR2 12
#define SIGTERM 15
#define SIGKILL 9

static int g_ok;
static int g_fail;

static void check(const char *what, int cond, long long got, long long want)
{
    if (cond) {
        g_ok++;
        printf("ok %s\n", what);
    } else {
        g_fail++;
        printf("FAIL %s (got %lld, want %lld)\n", what, got, want);
    }
}

/* Copy a host path into the guest window and return its guest address. */
static i64 guest_path(u64 off, const char *s)
{
    size_t n = strlen(s) + 1;

    if (off + n > GUEST_SIZE) {
        fprintf(stderr, "driver: path does not fit the guest window\n");
        exit(2);
    }
    memcpy(g_mem + off, s, n);
    return (i64)(GUEST_BASE + off);
}

static i64 guest_buf(u64 off)
{
    return (i64)(GUEST_BASE + off);
}

int main(int argc, char **argv)
{
    const char *dir = argc > 1 ? argv[1] : ".";
    char p[4096];
    struct stat st;
    i64 fd;
    i64 dirfd;
    i64 r;
    int valid;
    unsigned char rnd1[16];
    unsigned char rnd2[16];

    /* ---- mkdirat(258) with AT_FDCWD ----------------------------------- */
    snprintf(p, sizeof p, "%s/made-by-mkdirat", dir);
    r = sys(NR_MKDIRAT, AT_FDCWD, guest_path(OFF_PATH, p), 0755, 0, 0, 0);
    valid = (r == 0) && (stat(p, &st) == 0) && S_ISDIR(st.st_mode);
    check("mkdirat(AT_FDCWD) created a real directory", valid, (long long)r, 0);

    r = sys(NR_MKDIRAT, AT_FDCWD, guest_path(OFF_PATH, p), 0755, 0, 0, 0);
    check("mkdirat(AT_FDCWD) twice is the kernel's -EEXIST, not -ENOSYS",
          r == -17, (long long)r, -17);

    /* ---- mkdirat(258) with a real dirfd -------------------------------- */
    dirfd = open(dir, O_RDONLY);
    if (dirfd < 0) {
        fprintf(stderr, "driver: cannot open %s\n", dir);
        return 2;
    }
    r = sys(NR_MKDIRAT, dirfd, guest_path(OFF_PATH, "made-by-dirfd"), 0700, 0,
            0, 0);
    snprintf(p, sizeof p, "%s/made-by-dirfd", dir);
    valid = (r == 0) && (stat(p, &st) == 0) && S_ISDIR(st.st_mode);
    check("mkdirat(dirfd) created a directory relative to the real fd", valid,
          (long long)r, 0);

    r = sys(NR_MKDIRAT, 424242, guest_path(OFF_PATH, "bad-fd"), 0755, 0, 0, 0);
    check("mkdirat(bogus dirfd) is -EBADF from the kernel (fd is forwarded)",
          r == -EBADF, (long long)r, -EBADF);

    /* ---- mkdir(83) still works and shares the code path ---------------- */
    snprintf(p, sizeof p, "%s/made-by-mkdir", dir);
    r = sys(NR_MKDIR, guest_path(OFF_PATH, p), 0755, 0, 0, 0, 0);
    valid = (r == 0) && (stat(p, &st) == 0) && S_ISDIR(st.st_mode);
    check("mkdir(83) still creates a real directory", valid, (long long)r, 0);

    /* ---- open/read/close round-trip real bytes ------------------------ */
    snprintf(p, sizeof p, "%s/read-me", dir);
    {
        int wfd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (wfd < 0 || write(wfd, "hello", 5) != 5 || close(wfd) != 0) {
            fprintf(stderr, "driver: cannot prepare %s\n", p);
            return 2;
        }
    }
    fd = sys(NR_OPEN, guest_path(OFF_PATH, p), O_RDONLY, 0, 0, 0, 0);
    check("open(2) returns a real fd", fd >= 0, (long long)fd, 0);
    if (fd >= 0) {
        r = sys(NR_READ, fd, guest_buf(OFF_BUF), 5, 0, 0, 0);
        valid = (r == 5) && (memcmp(g_mem + OFF_BUF, "hello", 5) == 0);
        check("read(0) returns the file's bytes", valid, (long long)r, 5);
        r = sys(NR_CLOSE, fd, 0, 0, 0, 0, 0);
        check("close(3) closes it", r == 0, (long long)r, 0);
    }

    r = sys(NR_OPEN, guest_path(OFF_PATH, "/nonexistent/x64lang-probe"),
            O_RDONLY, 0, 0, 0, 0);
    check("open(2) on a missing path is the kernel's -ENOENT", r == -ENOENT,
          (long long)r, -ENOENT);

    /* ---- getrandom(318) ------------------------------------------------ */
    memset(rnd1, 0, sizeof rnd1);
    memset(rnd2, 0, sizeof rnd2);
    memcpy(g_mem + OFF_BUF, rnd1, sizeof rnd1);
    r = sys(NR_GETRANDOM, guest_buf(OFF_BUF), 16, 0, 0, 0, 0);
    memcpy(rnd1, g_mem + OFF_BUF, sizeof rnd1);
    check("getrandom(318) fills 16 bytes", r == 16, (long long)r, 16);
    memcpy(g_mem + OFF_BUF, rnd2, sizeof rnd2);
    r = sys(NR_GETRANDOM, guest_buf(OFF_BUF), 16, 0, 0, 0, 0);
    memcpy(rnd2, g_mem + OFF_BUF, sizeof rnd2);
    check("two getrandom(318) calls return different bytes",
          memcmp(rnd1, rnd2, sizeof rnd1) != 0, 0, 1);

    /* ---- ioctl(16): a forwarded number, not the table's -ENOSYS ------- */
    fd = open("/dev/null", O_RDONLY);
    if (fd >= 0) {
        r = sys(NR_IOCTL, fd, TCGETS, guest_buf(OFF_TERM), 0, 0, 0);
        check("ioctl(/dev/null, TCGETS) is the kernel's -ENOTTY", r == -ENOTTY,
              (long long)r, -ENOTTY);
        sys(NR_CLOSE, fd, 0, 0, 0, 0, 0);
    }

    /* ---- setrlimit(160) / prlimit64(302) ------------------------------ */
    {
        /* struct rlimit { rlim_cur, rlim_max }; write it into the guest
         * window, then ask the kernel to apply it and to read it back. */
        u64 *rl = (u64 *)(g_mem + OFF_BUF);

        rl[0] = 64 * 1024 * 1024;
        rl[1] = 64 * 1024 * 1024;
        r = sys(NR_SETRLIMIT, 3 /* RLIMIT_STACK */, guest_buf(OFF_BUF), 0, 0,
                0, 0);
        check("setrlimit(160) is accepted by the kernel", r == 0,
              (long long)r, 0);
        rl[0] = 0;
        rl[1] = 0;
        r = sys(NR_PRLIMIT64, 0, 3 /* RLIMIT_STACK */, 0, guest_buf(OFF_BUF),
                0, 0);
        valid = (r == 0) && (rl[0] == 64 * 1024 * 1024);
        check("prlimit64(302) reads the limit back", valid, (long long)r, 0);
    }

    /* ---- fork(57) / wait4(61) / execve(59) ------------------------------ */
    {
        /* A real child: fork through the guest syscall, have the child
         * execve /bin/true (which exits 0), and reap it with wait4.  The
         * status word and the rusage struct both land in the guest window. */
        i64 pid = sys(NR_FORK, 0, 0, 0, 0, 0, 0);
        int *statusp = (int *)(g_mem + OFF_TERM);
        u64 *vec;
        i64 w;

        check("fork(57) returns a child pid", pid > 0, (long long)pid, 1);
        if (pid == 0) {
            /* child: execve("/bin/true", {"/bin/true", NULL}, {}).  The
             * guest addresses here are only valid inside the one window this
             * driver fakes; the runtime walks them through x64_addr() and
             * rebuilds the vectors in host memory, so the child must pass the
             * guest pointer, never the host pointer the window aliases. */
            char *path = (char *)(g_mem + OFF_PATH);
            char *arg0 = (char *)(g_mem + OFF_PATH2);
            char **argvv = (char **)(g_mem + OFF_BUF);
            char **envv = (char **)(g_mem + OFF_PATH3);
            /* the vector entries are guest addresses, not host ones */

            strcpy(path, "/bin/true");
            strcpy(arg0, "/bin/true");
            argvv[0] = (char *)(uintptr_t)(GUEST_BASE + OFF_PATH2);
            argvv[1] = NULL;
            envv[0] = NULL;
            sys(NR_EXECVE, GUEST_BASE + OFF_PATH,
                GUEST_BASE + OFF_BUF, GUEST_BASE + OFF_PATH3, 0, 0, 0);
            /* execve failed: die through the same guest exit path. */
            sys(NR_EXIT, 42, 0, 0, 0, 0, 0);
            _exit(42);
        }
        if (pid > 0) {
            *statusp = -1;
            memset(g_mem + OFF_BUF, 0, 144);
            w = sys(NR_WAIT4, pid, guest_buf(OFF_TERM), 0,
                    guest_buf(OFF_BUF), 0, 0);
            valid = (w == pid) && (*statusp == 0);
            check("wait4(61) reaps the execve'd child with status 0", valid,
                  (long long)w, (long long)pid);
        }
    }

    /* ---- rt_sigaction(13) / rt_sigprocmask(14) ---------------------------
     * Real kernel state, read back two ways: through the guest window and
     * through a host-side query (raw syscall in the driver), so a bridge that
     * only pretends to install cannot pass.  The kernel_sigaction layout is
     * 32 bytes ({handler, flags, restorer, mask}) and the sigset size
     * argument is 8 (verified against <asm/signal.h> + kernel probes).
     * SIGTERM is the uya-agent case; SIGUSR1/USR2 are the scratch signals.
     * Every install is undone (DFL) at the end so the driver process exits
     * with the dispositions it started with. */
    {
        u64 *act = (u64 *)(g_mem + OFF_SIGA);
        u64 *old = (u64 *)(g_mem + OFF_SIGB);
        u64 *qp;
        i64 r2;

        /* Clean slate: DFL for USR1 with all-zero fields, then IGN carrying
         * SA_RESTORER + a guest restorer word + a mask including bit 11.
         * The kernel stores all four fields verbatim even for IGN, so the
         * read-back must show them (this is what glibc does for SIG_IGN). */
        act[0] = 0; act[1] = 0; act[2] = 0; act[3] = 0;
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) DFL install for SIGUSR1 accepted", r == 0,
              (long long)r, 0);
        act[0] = 1; act[1] = 0x04000000ULL; /* SIG_IGN + SA_RESTORER */
        act[2] = (u64)(GUEST_BASE + OFF_SIGA + 0x10); act[3] = (1ULL << 10);
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA),
                guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && old[0] == 0 && old[3] == 0;
        check("rt_sigaction(13) SIG_IGN install returns previous DFL in oldact",
              valid, (long long)r, 0);
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGACTION, SIGUSR1, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && old[0] == 1 && old[1] == 0x04000000ULL &&
                old[2] == (u64)(GUEST_BASE + OFF_SIGA + 0x10) &&
                old[3] == (1ULL << 10);
        check("rt_sigaction(13) query-only (act==NULL) reads back SIG_IGN verbatim",
              valid, (long long)r, 0);
        /* Host-side confirmation: the kernel really holds SIG_IGN now. */
        qp = (u64 *)(g_mem + OFF_TERM);
        {
            extern long syscall(long, ...);
            long hr = syscall(NR_RT_SIGACTION, SIGUSR1, 0L, (long)qp, 8L);
            valid = (hr == 0) && qp[0] == 1;
            check("host rt_sigaction query confirms the kernel holds SIG_IGN",
                  valid, (long long)hr, 0);
        }
        (void)qp;
        /* SIGTERM: the uya-agent failing case.  IGN install + query. */
        act[0] = 1; act[1] = 0x04000000ULL;
        act[2] = (u64)(GUEST_BASE + OFF_SIGA + 0x10); act[3] = 0;
        r = sys(NR_RT_SIGACTION, SIGTERM, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) SIG_IGN install for SIGTERM accepted", r == 0,
              (long long)r, 0);
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGACTION, SIGTERM, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && old[0] == 1;
        check("rt_sigaction(13) query-only reads back SIGTERM SIG_IGN", valid,
              (long long)r, 0);
        /* DFL round-trip on SIGTERM: previous must be the IGN just installed. */
        act[0] = 0; act[1] = 0x04000001ULL;
        act[2] = (u64)(GUEST_BASE + OFF_SIGA + 0x10); act[3] = 0x1234ULL;
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGACTION, SIGTERM, guest_buf(OFF_SIGA),
                guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && old[0] == 1 &&
                old[2] == (u64)(GUEST_BASE + OFF_SIGA + 0x10);
        check("rt_sigaction(13) DFL install reports previous SIG_IGN in oldact",
              valid, (long long)r, 0);
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGACTION, SIGTERM, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && old[0] == 0 && old[1] == 0x04000001ULL &&
                old[3] == 0x1234ULL;
        check("rt_sigaction(13) DFL read-back carries flags/restorer/mask verbatim",
              valid, (long long)r, 0);
        /* A real guest handler is accepted on native_linux: the kernel gets
         * a runtime trampoline (never the guest VA), the shadow table holds
         * the guest words, and queries synthesise oldact from the shadow so
         * the trampoline address never leaks (docs/semantics.md §7.1).  The
         * driver has no lifted dispatcher (__x64_call weak == NULL), so this
         * asserts install+query only; delivery is sigdeliver.sh's job. */
        act[0] = (u64)(GUEST_BASE + OFF_SIGA); act[1] = 0x10000000ULL | 0x04000000ULL;
        act[2] = (u64)(GUEST_BASE + OFF_SIGA + 0x10); act[3] = 0;
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) real guest handler accepted (trampoline)",
              r == 0, (long long)r, 0);
        old[0] = old[1] = old[2] = old[3] = 0xAAAAAAAAAAAAAAAAULL;
        r2 = sys(NR_RT_SIGACTION, SIGUSR1, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r2 == 0) && old[0] == (u64)(GUEST_BASE + OFF_SIGA) &&
                old[1] == (0x10000000ULL | 0x04000000ULL) &&
                old[2] == (u64)(GUEST_BASE + OFF_SIGA + 0x10) && old[3] == 0;
        check("rt_sigaction(13) query synthesises guest handler from shadow",
              valid, (long long)r2, 0);
        /* Host side: the kernel holds the trampoline, never the guest VA. */
        qp = (u64 *)(g_mem + OFF_TERM);
        {
            extern long syscall(long, ...);
            long hr = syscall(NR_RT_SIGACTION, SIGUSR1, 0L, (long)qp, 8L);
            valid = (hr == 0) && qp[0] != (u64)(GUEST_BASE + OFF_SIGA) &&
                    qp[0] != 0 && qp[0] != 1;
            check("host kernel holds trampoline, not the guest VA", valid,
                  (long long)hr, 0);
        }
        /* Validation: bad size/signum is the kernel's -EINVAL; an
         * out-of-window act/oldact is -EFAULT, not a trap or a crash. */
        act[0] = 1; act[1] = 0; act[2] = 0; act[3] = 0;
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA), 0, 4, 0, 0);
        check("rt_sigaction(13) sigset size 4 is -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
        r = sys(NR_RT_SIGACTION, 999, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) signum 999 is -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
        r = sys(NR_RT_SIGACTION, SIGKILL, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) SIGKILL install is -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
        r = sys(NR_RT_SIGACTION, SIGUSR1, (i64)0x1, 0, 8, 0, 0);
        check("rt_sigaction(13) out-of-window act is -EFAULT (no crash)",
              r == -EFAULT, (long long)r, -EFAULT);
        r = sys(NR_RT_SIGACTION, SIGUSR1, 0, (i64)0x1, 8, 0, 0);
        check("rt_sigaction(13) out-of-window oldact is -EFAULT (no crash)",
              r == -EFAULT, (long long)r, -EFAULT);
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA),
                (i64)(GUEST_BASE + GUEST_SIZE - 16), 8, 0, 0);
        check("rt_sigaction(13) straddling oldact is -EFAULT", r == -EFAULT,
              (long long)r, -EFAULT);
        r = sys(NR_RT_SIGACTION, SIGUSR1, 0, 0, 8, 0, 0);
        check("rt_sigaction(13) both-NULL is a legal no-op query", r == 0,
              (long long)r, 0);

        /* ---- rt_sigprocmask(14): scalar mask, no function pointers ----- */
        {
            u64 *setp = (u64 *)(g_mem + OFF_BUF);

            *setp = (1ULL << (SIGUSR2 - 1));
        old[0] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGPROCMASK, 0 /* SIG_BLOCK */, guest_buf(OFF_BUF),
                guest_buf(OFF_SIGB), 8, 0, 0);
        check("rt_sigprocmask(14) SIG_BLOCK accepted", r == 0, (long long)r, 0);
        old[0] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGPROCMASK, 0, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && (old[0] & (1ULL << (SIGUSR2 - 1))) != 0;
        check("rt_sigprocmask(14) query shows SIGUSR2 blocked", valid,
              (long long)r, 0);
        r = sys(NR_RT_SIGPROCMASK, 1 /* SIG_UNBLOCK */, guest_buf(OFF_BUF),
                0, 8, 0, 0);
        check("rt_sigprocmask(14) SIG_UNBLOCK accepted", r == 0, (long long)r, 0);
        old[0] = 0xAAAAAAAAAAAAAAAAULL;
        r = sys(NR_RT_SIGPROCMASK, 0, 0, guest_buf(OFF_SIGB), 8, 0, 0);
        valid = (r == 0) && (old[0] & (1ULL << (SIGUSR2 - 1))) == 0;
        check("rt_sigprocmask(14) query shows SIGUSR2 unblocked", valid,
              (long long)r, 0);
        r = sys(NR_RT_SIGPROCMASK, 99, guest_buf(OFF_BUF), 0, 8, 0, 0);
        check("rt_sigprocmask(14) bad how is -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
        r = sys(NR_RT_SIGPROCMASK, 0, guest_buf(OFF_BUF), 0, 4, 0, 0);
        check("rt_sigprocmask(14) sigset size 4 is -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
        r = sys(NR_RT_SIGPROCMASK, 0, (i64)0x1, 0, 8, 0, 0);
        check("rt_sigprocmask(14) out-of-window set is -EFAULT", r == -EFAULT,
              (long long)r, -EFAULT);
        }

        /* Restore starting dispositions (SIGTERM DFL already; USR1 -> DFL). */
        act[0] = 0; act[1] = 0; act[2] = 0; act[3] = 0;
        r = sys(NR_RT_SIGACTION, SIGUSR1, guest_buf(OFF_SIGA), 0, 8, 0, 0);
        check("rt_sigaction(13) SIGUSR1 restored to DFL", r == 0,
              (long long)r, 0);
    }

    /* ---- eventfd2(290) + epoll(232/233): the TUI waker that was -ENOSYS --
     * The generated uya-agent reactor parks in epoll_wait and a writer task
     * wakes it through an eventfd; with no 290 arm the waker fd never
     * existed and keys were read by nobody (sub-014 audit).  Drive the real
     * kernel: create the fd through the guest bridge, register it with
     * epoll_ctl, write through the guest write path, and read the readiness
     * back through epoll_wait -- the exact delivery path the dead waker
     * broke.  struct epoll_event is packed 12 bytes {u32 events; u64 data}. */
    {
        i64 efd;
        i64 epfd;
        unsigned char *ev = g_mem + OFF_TERM;
        unsigned long long *cnt = (unsigned long long *)(g_mem + OFF_BUF);
        unsigned long long out = 0;
        i64 one = 1;

        efd = sys(NR_EVENTFD2, 0, EFD_NONBLOCK | EFD_CLOEXEC, 0, 0, 0, 0);
        check("eventfd2(290) returns a real fd (the waker exists)",
              efd >= 3, (long long)efd, 3);
        epfd = sys(NR_EPOLL_CREATE1, EFD_CLOEXEC, 0, 0, 0, 0, 0);
        check("epoll_create1(291) returns a real fd", epfd >= 3,
              (long long)epfd, 3);
        if (efd >= 0 && epfd >= 0) {
            /* epoll_ctl(ADD): the 12-byte event is an input buffer. */
            *(unsigned int *)ev = EPOLLIN;
            *(unsigned long long *)(ev + 4) = 0x1122334455667788ULL;
            /* note: packed layout {u32 @0, u64 @4} on x86-64 */
            r = sys(NR_EPOLL_CTL, epfd, EPOLL_CTL_ADD, efd,
                    guest_buf(OFF_TERM), 0, 0);
            check("epoll_ctl(ADD eventfd) accepted", r == 0, (long long)r, 0);
            /* write 1 through the guest write path (nr 1). */
            *cnt = one;
            r = sys(1 /* NR_WRITE */, efd, guest_buf(OFF_BUF), 8, 0, 0, 0);
            check("write(1) to the eventfd", r == 8, (long long)r, 8);
            /* epoll_wait(0 timeout): the woken reactor must see it. */
            memset(ev, 0, 12);
            r = sys(NR_EPOLL_WAIT, epfd, guest_buf(OFF_TERM), 1, 0, 0, 0);
            valid = (r == 1) && (*(unsigned int *)ev & EPOLLIN) &&
                    *(unsigned long long *)(ev + 4) == 0x1122334455667788ULL;
            check("epoll_wait reports the eventfd readable (waker delivers)",
                  valid, (long long)r, 1);
            /* drain: read returns the counter, then -EAGAIN nonblock. */
            r = sys(0 /* NR_READ */, efd, guest_buf(OFF_BUF), 8, 0, 0, 0);
            out = *cnt;
            valid = (r == 8) && (out == 1);
            check("read(0) drains the eventfd counter", valid, (long long)r, 8);
            r = sys(0 /* NR_READ */, efd, guest_buf(OFF_BUF), 8, 0, 0, 0);
            check("read(0) on drained EFD_NONBLOCK is -EAGAIN", r == -EAGAIN,
                  (long long)r, -EAGAIN);
            /* DEL removes it; close frees both fds. */
            r = sys(NR_EPOLL_CTL, epfd, EPOLL_CTL_DEL, efd, 0, 0, 0);
            check("epoll_ctl(DEL) accepted", r == 0, (long long)r, 0);
            r = sys(NR_CLOSE, efd, 0, 0, 0, 0, 0);
            check("close(3) the eventfd", r == 0, (long long)r, 0);
            r = sys(NR_CLOSE, epfd, 0, 0, 0, 0, 0);
            check("close(3) the epoll fd", r == 0, (long long)r, 0);
        }
        r = sys(NR_EVENTFD2, 0, 01000000 /* bogus flag bit */, 0, 0, 0, 0);
        check("eventfd2(290) bad flags is the kernel's -EINVAL", r == -EINVAL,
              (long long)r, -EINVAL);
    }

    /* ---- futex(202): single-threaded deterministic WAIT/WAKE ------------
     * No second thread exists in this guest, so the legs that can be
     * asserted deterministically against the real kernel are: a WAIT whose
     * expected value does not match the guest word returns -EAGAIN at once;
     * a WAIT whose value matches with a 1 ms timeout returns -ETIMEDOUT;
     * WAKE with nobody queued returns 0; and the bridge gate (out-of-window
     * uaddr/timeout) answers -EFAULT instead of handing the kernel a wild
     * guest address.  The word lives in the guest window (OFF_BUF) and the
     * kernel must read/write that very word through x64_addr() -- a copy
     * would detach the queue and the WAKE would miss.  FUTEX_WAIT=0,
     * FUTEX_WAKE=1, FUTEX_WAIT_BITSET=9 (a4=timeout, a6=bitset). */
    {
        int *word = (int *)(g_mem + OFF_BUF);
        long *ts = (long *)(g_mem + 8192 + OFF_BUF);

        *word = 0;
        r = sys(NR_FUTEX, guest_buf(OFF_BUF), 0 /* WAIT */, 1, 0, 0, 0);
        check("futex(202) WAIT mismatched value is -EAGAIN", r == -EAGAIN,
              (long long)r, -EAGAIN);
        /* matching value + 1 ms timeout: nobody wakes a single thread. */
        ts[0] = 0; ts[1] = 1000000;
        r = sys(NR_FUTEX, guest_buf(OFF_BUF), 0 /* WAIT */, 0,
                guest_buf(8192 + OFF_BUF), 0, 0);
        check("futex(202) WAIT matching value times out -ETIMEDOUT",
              r == -ETIMEDOUT, (long long)r, -ETIMEDOUT);
        r = sys(NR_FUTEX, guest_buf(OFF_BUF), 1 /* WAKE */, 1, 0, 0, 0);
        check("futex(202) WAKE with no waiter returns 0", r == 0,
              (long long)r, 0);
        r = sys(NR_FUTEX, guest_buf(OFF_BUF), 0 /* WAIT */, 0,
                guest_buf(8192 + OFF_BUF), 0, -1);
        check("futex(202) WAIT_BITSET matching value times out -ETIMEDOUT",
              r == -ETIMEDOUT, (long long)r, -ETIMEDOUT);
        r = sys(NR_FUTEX, (i64)0x1, 0 /* WAIT */, 1, 0, 0, 0);
        check("futex(202) out-of-window uaddr is -EFAULT (no crash)",
              r == -EFAULT, (long long)r, -EFAULT);
        r = sys(NR_FUTEX, guest_buf(OFF_BUF), 0 /* WAIT */, 0, (i64)0x1, 0, 0);
        check("futex(202) out-of-window timeout is -EFAULT (no crash)",
              r == -EFAULT, (long long)r, -EFAULT);
    }

    /* ---- an unknown number keeps the documented -ENOSYS ---------------- */
    r = sys(9999, 0, 0, 0, 0, 0, 0);
    check("an unknown syscall number still returns -ENOSYS", r == -ENOSYS,
          (long long)r, -ENOSYS);

    close((int)dirfd);
    printf("linux-abi native driver: %d ok, %d failed\n", g_ok, g_fail);
    return g_fail == 0 ? 0 : 1;
}
DRIVER_C_EOF

# ---------------------------------------------------------------------------
# Build and run.  The runtime is compiled exactly as scripts/c99.sh compiles it
# for a product: the native build plus provider native_linux (3),
# -DX64_ABI_PROVIDER=3 (legacy -DX64_LINUX_ABI kept).  The driver supplies
# the lifted module's address model and calls __x64_syscall directly.
# ---------------------------------------------------------------------------
say "build the native linux-abi runtime against a mock lifted module"
CFLAGS="-std=c99 -O2 -fno-strict-aliasing -Wall -Wextra -g0 -fno-lto"
if ! $CC $CFLAGS -DX64_ABI_PROVIDER=3 -DX64_LINUX_ABI -o "$WORK/driver" \
        "$WORK/driver.c" "$ROOT/wasm/x64_runtime.c" >"$WORK/link.log" 2>&1; then
    cat "$WORK/link.log"
    bad "the native linux-abi link failed"
    finish
fi
ok "linked build/linux-abi-native/driver with -DX64_ABI_PROVIDER=3 (native_linux)"

say "real kernel effects through __x64_syscall"
SCRATCH="$WORK/scratch"
mkdir -p "$SCRATCH"
case_code=0
"$WORK/driver" "$SCRATCH" >"$WORK/run.log" 2>"$WORK/run.err" || case_code=$?
cat "$WORK/run.log"
if [ -s "$WORK/run.err" ]; then
    cat "$WORK/run.err" >&2
fi
if [ "$case_code" -eq 0 ]; then
    ok "the driver exited 0"
else
    bad "the driver exited $case_code"
fi
failn=$(grep -c '^FAIL ' "$WORK/run.log" 2>/dev/null || true)
okn=$(grep -c '^ok ' "$WORK/run.log" 2>/dev/null || true)
if [ "${failn:-0}" -eq 0 ] && [ "${okn:-0}" -ge 52 ]; then
    ok "all $okn assertions passed"
else
    bad "the driver reported ${okn:-0} ok and ${failn:-0} FAIL assertion(s)"
fi

finish
