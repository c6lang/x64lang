/* SPDX-License-Identifier: MIT */
/* wasm/x64_runtime.c — syscall runtime shared by wasm32 and native x86-64. */
#if defined(__wasm32__)
/* The delivered wasm artifact has an 8 KiB hello budget (docs/m3-design.md
 * §7.8); minsize keeps the M3 initial-stack code from duplicating helpers at
 * -O2. Native keeps the -O2 differential reference. */
#pragma clang attribute push(__attribute__((minsize)), apply_to = function)
#endif

/*
 * One source, two builds:
 *
 *   wasm32      real execution; the ten host services below are imports from
 *               wasm module "env" and are supplied by host-node.mjs or
 *               host-worker.mjs.
 *   native      differential reference; the same ten host services are
 *               implemented here with raw syscall instructions, no libc.
 *
 * The lifted module owns the guest address model and the layout constants:
 *
 *   void *x64_addr(long long addr, long long width);
 *   void  x64_check_range(long long addr, long long len);
 *   unsigned long long x64_image_base / x64_image_size / ... (eight globals)
 *
 * This file only consumes them. It never repeats the numeric layout, so a
 * change in docs/m1-design.md §2 is a one-place change in the lifter.
 *
 * Syscall convention is Linux x86-64: rax holds the result and failures are
 * -errno. __x64_syscall takes the lifted context's %x64.state pointer first
 * (arch_prctl is defined on its per-context FS/GS base), then nr and the six
 * arguments. Implemented: read, write, writev, close, brk, mmap, munmap,
 * mprotect (software page permissions: see sys_mprotect), clock_gettime,
 * getpid, arch_prctl (FS/GS bases only), exit, exit_group.
 * Every other number returns -ENOSYS, which is the Linux answer for "this
 * kernel does not implement it".
 *
 * Guest buffers are validated with x64_check_range() and translated with
 * x64_addr() before any host service sees them. A zero-length transfer touches
 * neither: Linux permits any pointer for count 0.
 *
 * M2 adds the services lifted code can call directly: __x64_dlopen,
 * __x64_dlsym, __x64_dlclose and __x64_dlerror behind the closed-world dlopen
 * model of docs/m2-design.md §8, plus the __x64_smc self-modifying-code
 * diagnostic of §9. The module metadata and export table they read are
 * emitted by the multi-module lifter and declared weak here, so M1 modules
 * (which define neither) still link against this file.
 *
 * The SSE/rdtsc addition adds __x64_rdtsc: the monotonic nanosecond counter
 * behind RDTSC (docs/semantics.md 2.14). Like the other runtime services it is
 * per instance; it never reads the host's TSC.
 *
 * M3 ABI 3 adds the process interface of docs/m3-design.md §2: four host
 * imports that expose argc/envc and the argv/env strings, and
 * x64_init_stack(), which @_start calls instead of storing the M2 rsp
 * constant. When the host has no process interface (__x64_host_argc() == -1)
 * x64_init_stack returns that same constant and writes nothing, so M1/M2
 * guests stay byte-identical.
 *
 * ABI 3 also adds the error-panel half of docs/m3-design.md §6: a frozen
 * 144-byte trap record behind x64_last_trap(), filled by __x64_trap,
 * __x64_bad_addr and __x64_smc before they report on fd 2; the diagnostic
 * function table the M3 lifter emits as @x64_diag_fn_* (weak here, so M1/M2
 * IR still links); and the two version probes x64_runtime_abi() /
 * @x64_program_abi. The stderr bytes of M1/M2 are unchanged.
 *
 * M4 makes the native reference portable without touching the guest: the ten
 * host services are still the same ten functions, but the raw host syscalls
 * below use the build architecture's own instruction and numbering. x86-64,
 * aarch64 and riscv64 are supported; any other native architecture is a
 * compile-time #error, never x86 asm on a machine that cannot execute it.
 * wasm32 is unaffected: there the services remain imports.
 *
 * The host contract is selected by exactly one build-time provider
 * (wasm/x64_abi_provider.h, docs/abi-providers.md; legacy -DX64_LINUX_ABI
 * still derives it): legacy_env keeps the ten env services above, while the
 * two linux providers (c6os_wasm via scripts/build-wasm.sh --linux-abi, and
 * native_linux for every native C99 product built by scripts/c99.sh) change
 * the host contract to exactly one entry,
 *
 *   linux.syscall(nr: i64, a1..a6: i64) -> i64
 *
 * carrying x86-64 Linux numbers and -errno results. On wasm32 it is an import
 * and pointer arguments are wasm linear-memory offsets; on the native product
 * it is a raw six-argument syscall and the offsets are host pointers, because
 * x64_addr() already resolved the guest address. The guest's address model is
 * unchanged either way, so x64_check_range()/x64_addr() still run before any
 * pointer crosses the bridge. The number set that this runtime forwards is an
 * explicit allowlist (no catch-all): read/write/close/getpid/clock_gettime and
 * exit are re-pointed, the pointer-bearing file/terminal calls get per-number
 * cases, and unknown numbers keep returning -ENOSYS. brk, mmap, mprotect,
 * munmap, arch_prctl and the writev loop stay local because the sandbox owns
 * the address layout; mprotect is the local software page-permission state
 * machine. The legacy_env provider leaves the default build untouched: it
 * still imports its ten services from module "env" (wasm32), and the native
 * reference keeps its few raw host syscalls.
 */

#include "x64_abi_provider.h"

typedef unsigned long long u64;
typedef long long i64;
typedef unsigned char u8;
typedef unsigned int u32;

/* Size type for the libcall-shaped memcpy/memset.  `unsigned long` is 64-bit
 * on x86-64 and 32-bit on wasm32, which is exactly the size_t LLVM uses when
 * it lowers an i64 memcpy intrinsic into a libcall on each target. */
typedef unsigned long x64_size;

/* The native reference is linked with `-Wl,-e,_start`, i.e. a C function is
 * the ELF entry.  On x86-64 the kernel enters with a 16-byte aligned rsp,
 * while the C ABI expects the call-shaped 8 mod 16; without realignment an
 * aligned SSE spill in this file could fault for reasons that have nothing to
 * do with the guest.  Re-align at every boundary the lifted code can call.
 * wasm32 has no such constraint, and aarch64/riscv64 keep sp 16-byte aligned
 * at every call boundary, so the attribute is x86-64-only (clang warns about
 * it elsewhere and it has nothing to do there). */
#if defined(__wasm__)
#define X64_ENTRY_API
#elif defined(__x86_64__)
#define X64_ENTRY_API __attribute__((force_align_arg_pointer))
#else
#define X64_ENTRY_API
#endif

/* docs/m3-design.md §1.1/§1.2: the runtime half of the ABI probe. The lifter
 * emits the matching @x64_program_abi; the host compares the two before
 * @_start (M3-2 only exports the probe, the host check lands with M3-3). */
#define X64_ABI_VERSION 3

/* docs/m3-design.md §6.2/§6.3: forward declarations. The record and the
 * diagnostic-table lookup live after the M2 services they read, but the trap
 * functions above them must fill the record first. */
static void trap_record_reset(void);
static void trap_record_fill(u64 kind, u64 where, u64 addr, u64 value);
/* Software page permissions (defined next to the mmap state below): the
 * syscall buffer checks use the same predicate as guest accesses. */
static inline int x64_perm_allows(u64 addr, u64 width, int write);

/* The frozen kind values of docs/m3-design.md §6.2. */
#define X64_TRAP_KIND_TRAP     1ULL
#define X64_TRAP_KIND_BAD_ADDR 2ULL
#define X64_TRAP_KIND_SMC      3ULL

/* Supplied by the lifted module: guest address -> host pointer, or a
 * diagnosed trap. `width` is the access width in bytes. */
extern void *x64_addr(i64 addr, i64 width);
extern void x64_check_range(i64 addr, i64 len);
/* Non-trapping window test (@x64_probe in src/x64/lift.c6): 1 when the whole
 * [addr, addr+width) lies in one guest window, 0 otherwise. arch_prctl's
 * ARCH_GET_FS/ARCH_GET_GS need it because an unmapped user pointer is
 * -EFAULT there, not the trap a real guest access raises. */
extern i64 x64_probe(i64 addr, i64 width);
#ifdef X64_SOFT_MMU
/* X2d opt-in: the emitted @x64_addr/@x64_store_addr family calls these
 * helpers, and the local mmap/munmap/mprotect/read paths below use the API. */
extern void *x64_mmu_read(u64 vaddr, u64 width);
extern void *x64_mmu_write(u64 vaddr, u64 width);
extern i64 x64_mmu_probe(u64 vaddr, u64 width);
extern void x64_mmu_check_read(u64 vaddr, u64 len);
extern void x64_mmu_check_write(u64 vaddr, u64 len);
extern i64 x64_mmu_map(u32 pid, u64 vaddr, u64 size, u32 prot);
extern i64 x64_mmu_unmap(u32 pid, u64 vaddr, u64 size);
extern i64 x64_mmu_protect(u32 pid, u64 vaddr, u64 size, u32 prot);
extern i64 x64_mmu_current_pid(void);
/* Item 3: usable bytes of the emitted mmap window (MMAP_SIZE minus the guard
 * page the window keeps inside itself), or 0 when the module has no window
 * table.  sys_mmap's bump allocator is capped with it. */
extern i64 x64_mmu_mmap_limit(void);
/* Emitted by the lifter only in --soft-mmu mode. */
extern void x64_check_range_write(i64 addr, i64 len);
/* The page tables answer the two questions a syscall buffer check asks: is the
 * range mapped, and does it allow this access?  Non-trapping on purpose -- a
 * bad syscall buffer is -EFAULT, exactly like Linux, not the deterministic
 * fault a guest load or store raises. */
extern i64 x64_mmu_probe_range(u64 vaddr, u64 len, i64 write);
/* The runtime's own range checks become no-ops: with page tables the predicate
 * below is the whole test, and trapping here would turn a bad syscall buffer
 * into a fatal fault.  The lifted module keeps its trapping definitions; this
 * only affects the calls in this file. */
#define x64_check_range(a, l) ((void)(a), (void)(l))
#define x64_check_range_write(a, l) ((void)(a), (void)(l))
#endif

/* Pointer for a syscall *out* parameter, i.e. a buffer the host stores into.
 * In the software-MMU build it is resolved through the write path, so a COW
 * page is copied before the host writes it and a read-only page faults the
 * caller instead of the page's other owner.  The window build has one pointer
 * per address, so this is x64_addr there. */
static inline void *x64_out_ptr(i64 addr, i64 len)
{
#ifdef X64_SOFT_MMU
    return x64_mmu_write((u64)addr, (u64)len);
#else
    return x64_addr(addr, len);
#endif
}

/* 1 when the guest may write [addr, addr+len).  The window build validates
 * syscall buffers with x64_check_range()/x64_perm_allows() at each call site,
 * so this is a constant there and the test folds away; the software-MMU build
 * asks the page tables and answers -EFAULT through the caller. */
static inline int x64_out_ok(u64 addr, u64 len)
{
#ifdef X64_SOFT_MMU
    return (int)x64_mmu_probe_range(addr, len, 1);
#else
    (void)addr;
    (void)len;
    return 1;
#endif
}
/* The per-context FS/GS base of the %x64.state the lifted code passed in.
 * `which` is 1 for FS and 2 for GS -- the same numbering the 0x64/0x65 segment
 * prefixes decode to. The lifter owns the state layout; these two accessors are
 * the only place it becomes visible outside the lifted module. */
extern i64 x64_state_seg_base(void *st, i64 which);
extern void x64_state_set_seg_base(void *st, i64 which, i64 base);

/* Layout constants emitted by the lifter (docs/m1-design.md §2). */
extern u64 x64_image_base;
extern u64 x64_image_size;
extern u64 x64_stack_base;
extern u64 x64_stack_size;
extern u64 x64_heap_base;
extern u64 x64_heap_size;
extern u64 x64_mmap_base;
extern u64 x64_mmap_size;

/* Main-image metadata emitted by the lifter for AT_PHDR/AT_PHENT/AT_PHNUM/
 * AT_ENTRY. The weak zero definitions keep hand-written M1/M2 test modules
 * (which have no process interface and never call x64_init_stack's process
 * path) linkable; every real lift provides the strong globals. */
__attribute__((weak)) u64 x64_image_phoff;
__attribute__((weak)) u64 x64_image_phnum;
__attribute__((weak)) u64 x64_image_phentsize;
__attribute__((weak)) u64 x64_image_entry;

/* errno values used by the syscalls below (Linux generic numbers). */
#define X64_EPERM   (-1)
#define X64_E2BIG   (-7)
#define X64_EBADF   (-9)
#define X64_ENOMEM  (-12)
#define X64_EFAULT  (-14)
#define X64_ENODEV  (-19)
#define X64_EINVAL  (-22)
#define X64_ENAMETOOLONG (-36)
#define X64_EINTR       (-4)
#define X64_ENOSYS  (-38)

/* Linux syscall numbers. */
#define X64_NR_READ           0
#define X64_NR_WRITE          1
#define X64_NR_OPEN           2
#define X64_NR_CLOSE          3
#define X64_NR_STAT           4
#define X64_NR_FSTAT          5
#define X64_NR_LSTAT          6
#define X64_NR_ACCESS         21
#define X64_NR_POLL           7
#define X64_NR_PPOLL        271
#define X64_NR_MKDIR         83
#define X64_NR_MKDIRAT      258
#define X64_NR_GETRANDOM    318
#define X64_NR_UTIMENSAT    280
#define X64_NR_LSEEK          8
#define X64_NR_MMAP           9
#define X64_NR_MPROTECT      10
#define X64_NR_MUNMAP        11
#define X64_NR_BRK           12
#define X64_NR_IOCTL         16
#define X64_NR_SYSINFO       99
#define X64_SYSINFO_SIZE    112
#define X64_NR_PREAD64       17
#define X64_NR_WRITEV        20
#define X64_NR_PIPE          22
#define X64_NR_DUP           32
#define X64_NR_DUP2          33
#define X64_NR_NANOSLEEP     35
#define X64_NR_GETPID        39
/* Single-user identity block.  The lifted uClibc/glibc wrappers of
 * getuid()/geteuid()/getgid()/getegid()/getppid()/getgroups()/
 * getresuid()/getresgid() used to fall into the default -ENOSYS arm below:
 * the call never crossed the linux.syscall import, so the guest saw -38 as
 * an unsigned uid (busybox `id -u` printed 4294967258).  Forward them to
 * the canonical entry, which owns the answer (uid/gid 0). */
#define X64_NR_GETUID       102
#define X64_NR_GETGID       104
#define X64_NR_GETEUID      107
#define X64_NR_GETEGID      108
#define X64_NR_GETPPID      110
#define X64_NR_GETGROUPS    115
#define X64_NR_GETRESUID    118
#define X64_NR_GETRESGID    120
#define X64_NR_CLONE         56
#define X64_NR_FORK          57
#define X64_NR_VFORK         58
#define X64_NR_EXECVE        59
#define X64_NR_WAIT4         61
#define X64_NR_CLONE3       435
#define X64_NR_SOCKET        41
#define X64_NR_CONNECT       42
#define X64_NR_SENDTO        44
#define X64_NR_RECVFROM      45
#define X64_NR_SETSOCKOPT    54
#define X64_NR_GETSOCKOPT    55
#define X64_NR_FCNTL         72
#define X64_NR_GETCWD        79
#define X64_NR_CHDIR         80
#define X64_NR_FCHDIR        81
#define X64_NR_RENAME        82
#define X64_NR_UNLINK        87
#define X64_NR_SYMLINK       88
#define X64_NR_CHMOD         90
#define X64_NR_FCHMOD        91
#define X64_NR_UMASK         95
#define X64_NR_GETTIMEOFDAY  96
#define X64_NR_STATFS       137
#define X64_NR_FSTATFS      138
/* X4g metadata / link / priority numbers: the c6os adapter owns every one of
 * them, so the runtime forwards the number instead of answering -ENOSYS from
 * its own default arm (which is what made chown/fsync/link/readlink/mknod/
 * nice/personality/rmdir/utimes look like "missing syscalls" to BusyBox). */
#define X64_NR_UNAME         63
#define X64_NR_FSYNC         74
#define X64_NR_FDATASYNC     75
#define X64_NR_RMDIR         84
#define X64_NR_LINK          86
#define X64_NR_READLINK      89
#define X64_NR_CHOWN         92
#define X64_NR_FCHOWN        93
#define X64_NR_LCHOWN        94
#define X64_NR_MKNOD        133
#define X64_NR_PERSONALITY  135
#define X64_NR_GETPRIORITY  140
#define X64_NR_SETPRIORITY  141
#define X64_NR_UTIMES       235
#define X64_NR_MKNODAT      259
#define X64_NR_FCHOWNAT     260
#define X64_NR_FUTIMESAT    261
#define X64_NR_LINKAT       265
#define X64_NR_EXIT          60
#define X64_NR_ARCH_PRCTL   158
#define X64_NR_GETDENTS64   217
#define X64_NR_GETTID       186
#define X64_NR_CLOCK_GETTIME 228
#define X64_NR_EXIT_GROUP    231
#define X64_NR_MODULE_RUN 0x434F5301ll
#define X64_NR_OPENAT       257
#define X64_NR_NEWFSTATAT   262
#define X64_NR_UNLINKAT     263
#define X64_NR_RENAMEAT     264
#define X64_NR_SYMLINKAT    266
#define X64_NR_READLINKAT   267
#define X64_NR_FCHMODAT     268
#define X64_NR_DUP3         292
#define X64_NR_PIPE2        293
/* epoll(7). The three numbers rtloop's event loop is built on; the native
 * reference of uya-agent issues these and nothing else from the family
 * (timerfd, memfd, sched_getaffinity and prctl are all 0 in the strace),
 * so the epoll surface a lifted agent needs is exactly this triple.  The
 * reactor's waker is an eventfd2(290) though (sub-014 audit of the
 * generated agent's TUI: stdin/epoll forward fine, but the waker fd came
 * back -ENOSYS and typed keys never woke the UI task), so 290 forwards
 * with the family, and futex(202) beside it: the same guest runtime's
 * lock-free queues park on it. */
#define X64_NR_EPOLL_WAIT   232
#define X64_NR_EPOLL_CTL    233
#define X64_NR_EPOLL_CREATE1 291
#define X64_NR_EVENTFD      290 /* eventfd2(2); 289 (eventfd) is unused by glibc */
#define X64_NR_FUTEX        202
/* struct epoll_event is __attribute__((packed)): u32 events + u64 data, 12
 * bytes, which is what the kernel copies in and out. */
#define X64_EPOLL_EVENT_SIZE 12
/* <sys/epoll.h> operation codes for epoll_ctl. */
#define X64_EPOLL_CTL_ADD   1
#define X64_EPOLL_CTL_DEL   2
#define X64_EPOLL_CTL_MOD   3
#define X64_NR_RENAMEAT2    316
#define X64_NR_STATX        332
#define X64_NR_FACCESSAT2   439
#define X64_NR_SETRLIMIT    160
#define X64_NR_PRLIMIT64    302
#define X64_NR_RT_SIGACTION  13
#define X64_NR_RT_SIGPROCMASK 14
#define X64_NR_RT_SIGRETURN  15
/* Guest signal delivery exists only on the native_linux x86-64 provider
 * (see the rt_sigaction block): wasm32 keeps the honest -ENOSYS. */
#if defined(X64_LINUX_ABI) && X64_PROVIDER_IS_NATIVE_LINUX \
    && defined(__x86_64__)
#define X64_SIG_DELIVER 1
#else
#define X64_SIG_DELIVER 0
#endif

/* arch_prctl(2) codes, <asm/prctl.h> on x86-64. */
#define X64_ARCH_SET_GS 0x1001
#define X64_ARCH_SET_FS 0x1002
#define X64_ARCH_GET_FS 0x1003
#define X64_ARCH_GET_GS 0x1004

/* Largest address Linux accepts as a segment base: TASK_SIZE_MAX, the
 * 47-bit user limit on x86-64. A base at or above it is -EPERM, exactly what
 * the host kernel answers, so the lifted guest cannot install a base the real
 * machine would refuse. */
#define X64_TASK_SIZE_MAX 0x0000800000000000ULL

/* Guest timespec: { i64 tv_sec, i64 tv_nsec }, 16 bytes. */
#define X64_TIMESPEC_SIZE 16

/* The clock rdtsc is derived from. CLOCK_MONOTONIC is the one clock every
 * host supports and that never steps; docs/semantics.md 2.14. */
#define X64_CLOCK_MONOTONIC 1

/* Guest iovec: { u64 base, u64 len }, 16 bytes, as in <sys/uio.h>. */
#define X64_IOVEC_SIZE 16

/* Guests are x86-64: little-endian, unaligned-tolerant scalar loads. The
 * helpers below build values from bytes so the runtime itself has no
 * alignment requirement on guest buffers. */
static u64 load_u64_le(const unsigned char *p)
{
    u64 v = (u64)p[0];
    v |= (u64)p[1] << 8;
    v |= (u64)p[2] << 16;
    v |= (u64)p[3] << 24;
    v |= (u64)p[4] << 32;
    v |= (u64)p[5] << 40;
    v |= (u64)p[6] << 48;
    v |= (u64)p[7] << 56;
    return v;
}

/* 32-bit companion for socklen_t fields (the net syscalls below). */
static u64 load_u32_le(const unsigned char *p)
{
    u64 v = (u64)p[0];
    v |= (u64)p[1] << 8;
    v |= (u64)p[2] << 16;
    v |= (u64)p[3] << 24;
    return v;
}

/* Store one guest-width little-endian scalar byte by byte, for the same reason
 * load_u64_le builds from bytes: no alignment requirement on guest memory. */
static void store_u64_le(unsigned char *p, u64 v)
{
    p[0] = (unsigned char)(v & 0xff);
    p[1] = (unsigned char)((v >> 8) & 0xff);
    p[2] = (unsigned char)((v >> 16) & 0xff);
    p[3] = (unsigned char)((v >> 24) & 0xff);
    p[4] = (unsigned char)((v >> 32) & 0xff);
    p[5] = (unsigned char)((v >> 40) & 0xff);
    p[6] = (unsigned char)((v >> 48) & 0xff);
    p[7] = (unsigned char)((v >> 56) & 0xff);
}

/* Only the optional-net sys_recvfrom() below stores a socklen_t back, and
 * that whole family is compiled out when X64_LINUX_ABI is set (the native
 * C99 product: the kernel writes the length itself). Guarding the helper
 * with the same condition as its sole caller keeps -Wunused-function quiet
 * in the configurations that compile it out. */
#if defined(X64_ENABLE_NET) && !defined(X64_LINUX_ABI)
static void store_u32_le(unsigned char *p, u64 v)
{
    p[0] = (unsigned char)(v & 0xff);
    p[1] = (unsigned char)((v >> 8) & 0xff);
    p[2] = (unsigned char)((v >> 16) & 0xff);
    p[3] = (unsigned char)((v >> 24) & 0xff);
}
#endif /* X64_ENABLE_NET && !X64_LINUX_ABI */

/* ------------------------------------------------------------------------ *
 * Host interface: ten services, no libc.
 * wasm32 imports them from "env"; native implements them with `syscall`.
 * ------------------------------------------------------------------------ */

#if X64_PROVIDER_IS_LEGACY_ENV && defined(__wasm__)

#define X64_HOST_IMPORT(name) \
    __attribute__((import_module("env"), import_name(#name)))

X64_HOST_IMPORT(__x64_host_fd_write)
extern int __x64_host_fd_write(int fd, void *ptr, int len);
X64_HOST_IMPORT(__x64_host_fd_read)
extern int __x64_host_fd_read(int fd, void *ptr, int len);
X64_HOST_IMPORT(__x64_host_fd_close)
extern int __x64_host_fd_close(int fd);
X64_HOST_IMPORT(__x64_host_clock_gettime)
extern int __x64_host_clock_gettime(int clk, void *sec, void *nsec);
X64_HOST_IMPORT(__x64_host_getpid)
extern int __x64_host_getpid(void);
X64_HOST_IMPORT(__x64_host_exit)
extern void __x64_host_exit(int code);

/* M3 ABI 3 process interface (docs/m3-design.md §2.5).  -1 from argc/envc
 * means "this host has no process interface"; cap == 0 is a size query. */
X64_HOST_IMPORT(__x64_host_argc)
extern int __x64_host_argc(void);
X64_HOST_IMPORT(__x64_host_envc)
extern int __x64_host_envc(void);
X64_HOST_IMPORT(__x64_host_arg)
extern int __x64_host_arg(int index, void *dst, int cap);
X64_HOST_IMPORT(__x64_host_env)
extern int __x64_host_env(int index, void *dst, int cap);

/* Optional network interface (X64_ENABLE_NET).  These eight imports are a
 * thin, pointer-preserving door into the same synchronous host syscall table
 * the guest would otherwise reach through a generic wasm syscall bridge: the
 * host wrapper calls its SYS.SOCKET/CONNECT/SEND/RECV/SENDTO/RECVFROM/CLOSE/
 * GETSOCKOPT with the guest offsets below, so no socket is implemented here.
 * They are absent from the default build: the declarations exist only when
 * the runtime is linked with -DX64_ENABLE_NET=1.  The canonical linux-abi
 * variant never emits them: its socket path is linux.syscall(41/42/44/45/54/55)
 * instead, so the variant keeps exactly one import. */
#if defined(X64_ENABLE_NET) && !defined(X64_LINUX_ABI)
X64_HOST_IMPORT(__x64_host_net_socket)
extern int __x64_host_net_socket(int domain, int type, int protocol);
X64_HOST_IMPORT(__x64_host_net_connect)
extern int __x64_host_net_connect(int fd, void *addr, int addrlen);
X64_HOST_IMPORT(__x64_host_net_send)
extern int __x64_host_net_send(int fd, void *buf, int len, int flags);
X64_HOST_IMPORT(__x64_host_net_recv)
extern int __x64_host_net_recv(int fd, void *buf, int len, int flags);
X64_HOST_IMPORT(__x64_host_net_sendto)
extern int __x64_host_net_sendto(int fd, void *buf, int len, int flags,
                                void *addr, int addrlen);
X64_HOST_IMPORT(__x64_host_net_recvfrom)
extern int __x64_host_net_recvfrom(int fd, void *buf, int len, int flags,
                                  void *addr, void *addrlen);
X64_HOST_IMPORT(__x64_host_net_close)
extern int __x64_host_net_close(int fd);
X64_HOST_IMPORT(__x64_host_net_getsockopt)
extern int __x64_host_net_getsockopt(int fd, int level, int optname,
                                     void *optval, void *optlen);
#endif /* X64_ENABLE_NET */

/* The diagnostic exit and the process-string fetch are written as calls so the
 * linux-abi variant can define them itself. Here they are literally the host
 * services, which is what keeps this build's artifact byte-for-byte what it
 * was before the variant existed. */
#define diag_exit(code) __x64_host_exit(code)
#define proc_fetch_string(index, is_env, dst, cap) \
    ((is_env) ? __x64_host_env((index), (dst), (cap)) \
              : __x64_host_arg((index), (dst), (cap)))

#elif X64_PROVIDER_IS_C6OS_WASM /* the whole host interface is one import */

/* A host that speaks the x86-64 Linux syscall convention natively: the number
 * in the first argument, the six registers after it, the result in the return
 * value and -errno on failure. Nothing is translated in the middle, so this
 * variant has no host-callable services of its own; every call site below
 * either forwards a number or keeps its local implementation. Pointer
 * arguments are wasm linear-memory offsets: the guest and the host share this
 * module's one memory, so the offset is the pointer the host needs, and
 * x64_addr()/x64_check_range() keep validating the guest's own address space
 * before it is handed over. */

#define X64_LINUX_IMPORT(name) \
    __attribute__((import_module("linux"), import_name(#name)))

X64_LINUX_IMPORT(syscall)
extern i64 __x64_linux_syscall(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5,
                               i64 a6);

/* wasm32 pointers are 32-bit linear-memory offsets already, so widening one is
 * the whole translation. */
static i64 linux_offset(const void *p)
{
    return (i64)(unsigned long)p;
}

/* X4d process extension (opt-in with -DX64_ENABLE_FORK).  The canonical
 * linux.syscall import cannot return twice from one call site, so fork/vfork
 * and a blocking wait4 cross a dedicated `env` import that the host drives
 * with Asyncify: the import starts an unwind, `_start` returns to the host,
 * and the host later rewinds the same wasm stack with the result.  execve is
 * a normal import because the old image's stack is discarded, never resumed.
 * The argv/env imports let one lifted module run as different BusyBox applets
 * after execve. */
#if defined(X64_ENABLE_FORK)
#define X64_FORK_IMPORT(name) \
    __attribute__((import_module("env"), import_name(#name)))

X64_FORK_IMPORT(__x64_host_fork)
extern i64 __x64_host_fork(void);
X64_FORK_IMPORT(__x64_host_wait4)
extern i64 __x64_host_wait4(i64 pid, i64 status, i64 options, i64 rusage);
X64_FORK_IMPORT(__x64_host_execve)
extern i64 __x64_host_execve(i64 path_off, i64 argv_off, i64 argc,
                             i64 envp_off, i64 envc);
X64_FORK_IMPORT(__x64_host_argc)
extern int __x64_host_argc(void);
X64_FORK_IMPORT(__x64_host_envc)
extern int __x64_host_envc(void);
X64_FORK_IMPORT(__x64_host_arg)
extern int __x64_host_arg(int index, void *dst, int cap);
X64_FORK_IMPORT(__x64_host_env)
extern int __x64_host_env(int index, void *dst, int cap);
#endif /* X64_ENABLE_FORK */

/* Host termination for the diagnostic paths (bad address, guest trap, SMC and
 * the process-interface failures): exit_group through the one import. The
 * caller's own __builtin_trap() stays as the guard, because this host is
 * required to unwind the guest by throwing and a returning bridge is a broken
 * host. */
static void diag_exit(int code)
{
    (void)__x64_linux_syscall(X64_NR_EXIT_GROUP, (i64)code, 0, 0, 0, 0, 0);
}

/* Compiler-rt __lshrti3 ABI on wasm32: sret pointer + low/high words + shift.
 * The O1 diagnostic object leaves this 128-bit shift helper unresolved; O2
 * codegen inlines it away. 64-bit halves are enough for the probe build. */
void __lshrti3(unsigned char *dst, unsigned long long lo,
               unsigned long long hi, int shift)
{
    unsigned long long out_lo;
    unsigned long long out_hi;
    int i;

    if (shift <= 0) {
        out_lo = lo;
        out_hi = hi;
    } else if (shift < 64) {
        out_lo = (lo >> shift) | (hi << (64 - shift));
        out_hi = hi >> shift;
    } else if (shift < 128) {
        out_lo = hi >> (shift - 64);
        out_hi = 0;
    } else {
        out_lo = 0;
        out_hi = 0;
    }
    for (i = 0; i < 8; i++)
        dst[i] = (unsigned char)(out_lo >> (8 * i));
    for (i = 0; i < 8; i++)
        dst[8 + i] = (unsigned char)(out_hi >> (8 * i));
}

/* One host string into `dst` (cap bytes), returning its length; cap == 0 is
 * the size query. There is no process interface here, so the only strings
 * that can be asked for are the compile-time argv vector (when
 * X64_LINUX_ABI_ARGV is defined) or the fixed argv[0] "x64lang":
 * x64_init_stack() pins envc to 0, the same shape the native reference builds
 * (docs/m3-design.md §2.7). */
#ifdef X64_LINUX_ABI_ARGV
static const char *const x64_linux_argv[] = X64_LINUX_ABI_ARGV;
#define X64_LINUX_ARGC \
    ((int)(sizeof(x64_linux_argv) / sizeof(x64_linux_argv[0])))
#endif

static int proc_fetch_string(int index, int is_env, void *dst, int cap)
{
#if defined(X64_ENABLE_FORK)
    /* Execve replaces the image but keeps one lifted module: every new
     * process instance gets its own argv/envp from the host process record. */
    return is_env ? __x64_host_env(index, dst, cap)
                  : __x64_host_arg(index, dst, cap);
#else
    unsigned char *out = (unsigned char *)dst;
    int i;

#if defined(X64_LINUX_ABI_ARGV)
    const char *name;
    int len;

    if (is_env || index < 0 || index >= X64_LINUX_ARGC)
        return -1;
    name = x64_linux_argv[index];
    len = 0;
    while (name[len] != '\0')
        len++;
    if (cap == 0)
        return len;
    if (cap < len + 1)
        return -2; /* the caller always asks for exactly len + 1 */
    for (i = 0; i < len; i++)
        out[i] = (unsigned char)name[i];
    return len;
#else
    static const char name[] = "x64lang";

    (void)index;
    (void)is_env; /* envc is 0, so this is never an environment string */
    if (cap == 0)
        return 7;
    if (cap < 7)
        return -2; /* the caller always asks for exactly len + 1 */
    for (i = 0; i < 7; i++)
        out[i] = (unsigned char)name[i];
    return 7;
#endif
#endif /* X64_ENABLE_FORK */
}

#else /* native reference: raw host syscalls for the build architecture */

/* Linux syscall numbers of the *host*, which is whatever machine this
 * reference was compiled for. They are not the X64_NR_* values above: those
 * are the guest's x86-64 numbers that __x64_syscall() dispatches on. x86-64
 * happens to share the values, which is why M1 could use one set. The generic
 * (asm-generic) numbering is identical on aarch64 and riscv64:
 *
 *   read 63, write 64, close 57, getpid 172, exit_group 94, clock_gettime 113.
 */
#if defined(__x86_64__)
#define X64_HOST_NR_READ           0
#define X64_HOST_NR_WRITE          1
#define X64_HOST_NR_CLOSE          3
#define X64_HOST_NR_GETPID        39
#define X64_HOST_NR_CLOCK_GETTIME 228
#define X64_HOST_NR_EXIT_GROUP   231
#elif defined(__aarch64__) || (defined(__riscv) && __riscv_xlen == 64)
#define X64_HOST_NR_READ          63
#define X64_HOST_NR_WRITE         64
#define X64_HOST_NR_CLOSE         57
#define X64_HOST_NR_GETPID       172
#define X64_HOST_NR_CLOCK_GETTIME 113
#define X64_HOST_NR_EXIT_GROUP    94
#else
#error "x64lang native reference supports x86-64, aarch64 and riscv64 only"
#endif

/* nr in the platform's number register, up to three arguments, result in the
 * return register, failures as -errno. No libc anywhere. */
#if defined(__x86_64__)
static long raw_syscall(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}
#elif defined(__aarch64__)
static long raw_syscall(long nr, long a1, long a2, long a3)
{
    register long x8 __asm__("x8") = nr;
    register long x0 __asm__("x0") = a1;
    register long x1 __asm__("x1") = a2;
    register long x2 __asm__("x2") = a3;

    __asm__ volatile ("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2)
                      : "memory");
    return x0;
}
#else /* riscv64 */
static long raw_syscall(long nr, long a1, long a2, long a3)
{
    register long a7 __asm__("a7") = nr;
    register long a0 __asm__("a0") = a1;
    register long arg1 __asm__("a1") = a2;
    register long arg2 __asm__("a2") = a3;

    __asm__ volatile ("ecall" : "+r"(a0)
                      : "r"(a7), "r"(arg1), "r"(arg2)
                      : "memory");
    return a0;
}
#endif

#if X64_PROVIDER_IS_NATIVE_LINUX
/* native_linux (the C99 product): the same one-entry host bridge the wasm32
 * c6os_wasm variant imports, except that here the "host" is the kernel this
 * product runs on, so the syscall instruction is the whole translation.
 * Nothing is emulated in the middle, so every number __x64_syscall() forwards
 * reaches the real kernel and an unimplemented one comes back as the kernel's
 * own -ENOSYS instead of a locally fabricated answer.  The x86-64-only target
 * requirement (the guest numbers forwarded here are x86-64 host numbers) is
 * enforced once in wasm/x64_abi_provider.h. */

/* x64_addr() already returned a host pointer for a guest address (the C99
 * product shares one address space with the lifted code), so the wasm
 * linear-memory offset is the pointer itself.  The runtime's own buffers take
 * the same identity path: diag_write() passes them straight in. */
static i64 linux_offset(const void *p)
{
    return (i64)(long)p;
}

/* Six arguments: Linux x86-64 takes the fourth in %r10 and the fifth/sixth in
 * %r8/%r9, not on the stack.  Same convention as the three-argument helper
 * above, only wider. */
static long raw_syscall6(long nr, long a1, long a2, long a3, long a4, long a5,
                         long a6)
{
    long ret;
    register long r10 __asm__("r10") = a4;
    register long r8 __asm__("r8") = a5;
    register long r9 __asm__("r9") = a6;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3), "r"(r10),
                        "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}

/* The one host entry the Linux-ABI forward cases call.  On wasm32 this is the
 * `linux.syscall` import; natively it is raw_syscall6, so the arm bodies (and
 * therefore the guest-visible behaviour of every forwarded number) are the
 * same code in both builds. */
i64 __x64_linux_syscall(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    return (i64)raw_syscall6((long)nr, (long)a1, (long)a2, (long)a3, (long)a4,
                             (long)a5, (long)a6);
}
#endif /* X64_LINUX_ABI */

int __x64_host_fd_write(int fd, void *ptr, int len)
{
    return (int)raw_syscall(X64_HOST_NR_WRITE, fd, (long)ptr, len);
}

int __x64_host_fd_read(int fd, void *ptr, int len)
{
    return (int)raw_syscall(X64_HOST_NR_READ, fd, (long)ptr, len);
}

int __x64_host_fd_close(int fd)
{
    return (int)raw_syscall(X64_HOST_NR_CLOSE, fd, 0, 0);
}

/* CLOCK_REALTIME and CLOCK_MONOTONIC are the two the sandbox exposes; a wasm
 * host can answer both without process CPU accounting. On every supported
 * 64-bit host the generic timespec is two 64-bit fields, the same layout the
 * guest expects, so one call shape serves all three backends. */
int __x64_host_clock_gettime(int clk, void *sec, void *nsec)
{
    long ts[2];
    long ret;
    if (clk != 0 && clk != 1)
        return X64_EINVAL;
    ret = raw_syscall(X64_HOST_NR_CLOCK_GETTIME, clk, (long)&ts[0], 0);
    if (ret < 0)
        return (int)ret;
    *(i64 *)sec = (i64)ts[0];
    *(i64 *)nsec = (i64)ts[1];
    return 0;
}

int __x64_host_getpid(void)
{
    return (int)raw_syscall(X64_HOST_NR_GETPID, 0, 0, 0);
}

void __x64_host_exit(int code)
{
    raw_syscall(X64_HOST_NR_EXIT_GROUP, code, 0, 0);
    /* exit_group does not return; the trap guards a broken host. */
    __builtin_trap();
}

/* M3 native process interface.  The default is the frozen reference
 * argv = ["x64lang"] and an empty environment (docs/m3-design.md §2.7): the
 * M3 differential fixtures are invoked with no arguments, so they keep that
 * exact output.  When the native executable is invoked with real arguments,
 * `x64_native_entry` below captures the Linux initial stack and this interface
 * exposes them; argv[0] remains the documented "x64lang" so `--help`-style
 * verification does not depend on the host path.  The environment stays empty:
 * native remains the hermetic reference, matching the fixtures. */
static int host_copy_literal(const char *src, int len, void *dst, int cap)
{
    int i;

    if (cap == 0)
        return len;
    if (cap < len)
        return -2;
    for (i = 0; i < len; i++)
        ((unsigned char *)dst)[i] = (unsigned char)src[i];
    return len;
}

static int host_copy_cstr(const char *src, void *dst, int cap)
{
    int len = 0;

    while (src[len] != '\0')
        len++;
    return host_copy_literal(src, len, dst, cap);
}

#if defined(__x86_64__)
/* The lifted @_start is a C function: the kernel's initial %rsp is 16-byte
 * aligned, but a call-shaped entry expects 8 mod 16.  This small entry wrapper
 * runs before @_start, hands the untouched Linux initial stack to the process
 * interface, then calls @_start; a return is turned into exit_group. */
static const u64 *x64_native_initial_sp;

X64_ENTRY_API void x64_native_capture_stack(void *sp)
{
    x64_native_initial_sp = (const u64 *)sp;
}

__attribute__((naked, noreturn)) void x64_native_entry(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n\t"
        "call x64_native_capture_stack\n\t"
        "call _start\n\t"
        "mov %eax, %edi\n\t"
        "mov $60, %eax\n\t"
        "syscall\n\t");
}
#endif

int __x64_host_argc(void)
{
#if defined(__x86_64__)
    if (x64_native_initial_sp != 0 && x64_native_initial_sp[0] > 1)
        return (int)x64_native_initial_sp[0];
#endif
    return 1;
}

int __x64_host_envc(void)
{
    return 0;
}

int __x64_host_arg(int index, void *dst, int cap)
{
    static const char name[] = "x64lang";

#if defined(__x86_64__)
    if (x64_native_initial_sp != 0 && x64_native_initial_sp[0] > 1) {
        if (index < 0 || (u64)index >= x64_native_initial_sp[0])
            return -1;
        if (index == 0)
            return host_copy_literal(name, 7, dst, cap);
        return host_copy_cstr((const char *)x64_native_initial_sp[1 + index],
                              dst, cap);
    }
#endif
    if (index != 0)
        return -1;
    return host_copy_literal(name, 7, dst, cap);
}

int __x64_host_env(int index, void *dst, int cap)
{
    (void)index;
    (void)dst;
    (void)cap;
    return -1;
}

#if defined(X64_ENABLE_NET) && !defined(X64_LINUX_ABI)
/* The native reference is linked for differential fixtures that do not use
 * the network; -DX64_ENABLE_NET is a wasm-host option.  Defining the symbols
 * here keeps a native build with the flag linkable and honest: every call is
 * -ENOSYS instead of an accidental host socket. */
int __x64_host_net_socket(int domain, int type, int protocol)
{
    (void)domain; (void)type; (void)protocol;
    return X64_ENOSYS;
}
int __x64_host_net_connect(int fd, void *addr, int addrlen)
{
    (void)fd; (void)addr; (void)addrlen;
    return X64_ENOSYS;
}
int __x64_host_net_send(int fd, void *buf, int len, int flags)
{
    (void)fd; (void)buf; (void)len; (void)flags;
    return X64_ENOSYS;
}
int __x64_host_net_recv(int fd, void *buf, int len, int flags)
{
    (void)fd; (void)buf; (void)len; (void)flags;
    return X64_ENOSYS;
}
int __x64_host_net_sendto(int fd, void *buf, int len, int flags, void *addr,
                          int addrlen)
{
    (void)fd; (void)buf; (void)len; (void)flags; (void)addr; (void)addrlen;
    return X64_ENOSYS;
}
int __x64_host_net_recvfrom(int fd, void *buf, int len, int flags, void *addr,
                            void *addrlen)
{
    (void)fd; (void)buf; (void)len; (void)flags; (void)addr; (void)addrlen;
    return X64_ENOSYS;
}
int __x64_host_net_close(int fd)
{
    (void)fd;
    return X64_ENOSYS;
}
int __x64_host_net_getsockopt(int fd, int level, int optname, void *optval,
                              void *optlen)
{
    (void)fd; (void)level; (void)optname; (void)optval; (void)optlen;
    return X64_ENOSYS;
}
#endif /* X64_ENABLE_NET */

/* Same two spellings as the wasm32 default build above: the native reference
 * has real host services, so the diagnostic exit and the process-string fetch
 * are exactly those functions. */
#define diag_exit(code) __x64_host_exit(code)
#define proc_fetch_string(index, is_env, dst, cap) \
    ((is_env) ? __x64_host_env((index), (dst), (cap)) \
              : __x64_host_arg((index), (dst), (cap)))

#endif /* __wasm__ */

/* The lifted IR may reference memcpy/memset (image loading, block copies).
 * LLVM lowers the i64 intrinsic on wasm32 through a 32-bit size_t libcall, so
 * the size type is the platform's, not a hard-coded 64-bit one.
 *
 * The stores go through volatile pointers on purpose. -O2 recognizes a plain
 * byte-copy/byte-fill loop as the very libcall it is written to implement and
 * replaces the body with `call memset` -- a self-call that recurses until the
 * stack is gone. Volatile stores cannot be merged into a libcall, so the loop
 * stays the loop. (Found the hard way: sys_mmap zeroes a reused mmap-window
 * range through memset, which was the first caller this file ever had.) */
X64_ENTRY_API void *memcpy(void *dst, const void *src, x64_size n)
{
    volatile unsigned char *d = (volatile unsigned char *)dst;
    const volatile unsigned char *s = (const volatile unsigned char *)src;
    for (x64_size i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

X64_ENTRY_API void *memset(void *dst, int c, x64_size n)
{
    volatile unsigned char *d = (volatile unsigned char *)dst;
    for (x64_size i = 0; i < n; i++)
        d[i] = (unsigned char)c;
    return dst;
}

/* ------------------------------------------------------------------------ *
 * 128-bit integer libcalls (the compiler-rt builtins LLVM asks for).
 *
 * x86-64 has a 64x64->128 multiply (`mulq`), and the lifter models it -- like
 * any guest 128-bit arithmetic -- as LLVM i128 operations. wasm32 has no
 * 128-bit integer instruction, so clang lowers a general i128 multiply into a
 * call to the compiler-rt helper __multi3. This runtime is deliberately linked
 * with -nostdlib, and the clang on this host ships only the x86-64/i386
 * libclang_rt.builtins archives: there is no libclang_rt.builtins-wasm32.a for
 * `-rtlib=compiler-rt` to find. With -Wl,--allow-undefined the unresolved
 * helper becomes an "env" import and instantiation fails with
 *
 *   Import #0 "env" "__multi3": function import requires a callable
 *
 * before the guest executes a single instruction. A JavaScript stub is not a
 * fix either: the result is 128 bits wide, so faking it or truncating it to
 * 64 bits would silently corrupt guest arithmetic.
 *
 * __multi3 below is the real compiler-rt algorithm (LLVM compiler-rt
 * lib/builtins/multi3.c) re-expressed in this file's no-libc style: unsigned
 * 64-bit arithmetic only, and no __int128 *operator* in the body, because a
 * 128-bit operation here would call the very helper being defined. __int128
 * appears only in the exported ABI, which is the exact type clang expects at
 * a call site.
 *
 * __multi3 is the whole set: the lift model produces `mul i128` only. Guest
 * 128-bit division is lowered by src/x64/lower/m1.c6 as an i64 restoring loop
 * (it deliberately never emits `udiv i128`), and shld/shrd are composed from
 * i64 shifts, so lifted code never asks for __divti3/__udivti3/... or the
 * __ashlti3 family. The real uya-agent build confirms it: at -O0 the only
 * unresolved compiler-rt helper is __multi3. All supported backends (x86-64,
 * aarch64, riscv64, wasm32) are little-endian, which is what the union below
 * relies on.
 * ------------------------------------------------------------------------ */

/* One 128-bit value as an ABI value and as its two 64-bit halves. The union is
 * the same type-pun compiler-rt uses (int_lib.h's twords): assigning .all from
 * an argument is a plain copy, never arithmetic. */
typedef union X64Tword {
    __int128 all;
    struct {
        u64 lo;
        u64 hi;
    } w;
} X64Tword;

_Static_assert(sizeof(X64Tword) == 16,
               "a 128-bit builtin operates on 16 bytes");
_Static_assert(sizeof(__int128) == 16,
               "the builtin ABI needs a real 128-bit integer type");

/* Full unsigned 64x64->128 product, built from four 32x32->64 products so no
 * 128-bit operator is formed (compiler-rt multi3.c's __mulddi3). */
static X64Tword tw_mul64(u64 a, u64 b)
{
    const u64 mask = 0xffffffffULL;
    u64 al = a & mask;
    u64 ah = a >> 32;
    u64 bl = b & mask;
    u64 bh = b >> 32;
    u64 ll = al * bl;
    u64 lh = al * bh;
    u64 hl = ah * bl;
    u64 mid = (ll >> 32) + (lh & mask) + (hl & mask);
    X64Tword r;

    /* (mid << 32) keeps only mid's low 32 bits in the low word; its high
     * bits are added to the high word, so unsigned wraparound is intended. */
    r.w.lo = (mid << 32) | (ll & mask);
    r.w.hi = ah * bh + (lh >> 32) + (hl >> 32) + (mid >> 32);
    return r;
}

__int128 __multi3(__int128 a, __int128 b)
{
    X64Tword x;
    X64Tword y;
    X64Tword r;

    x.all = a;
    y.all = b;
    r = tw_mul64(x.w.lo, y.w.lo);
    /* The high half of the low product plus the two cross products; only the
     * low 64 bits of each term survive, exactly as in compiler-rt. */
    r.w.hi += x.w.hi * y.w.lo + x.w.lo * y.w.hi;
    return r.all;
}

/* ------------------------------------------------------------------------ *
 * Diagnostics: x64lang: ... on fd 2, then a distinct exit status.
 * ------------------------------------------------------------------------ */

static int put_str(char *buf, int off, const char *s)
{
    while (*s != '\0')
        buf[off++] = *s++;
    return off;
}

static int put_hex64(char *buf, int off, u64 v)
{
    int shift;
    buf[off++] = '0';
    buf[off++] = 'x';
    for (shift = 60; shift >= 0; shift -= 4) {
        unsigned digit = (unsigned)((v >> shift) & 0xf);
        buf[off++] = (char)(digit < 10 ? '0' + digit : 'a' + digit - 10);
    }
    return off;
}

static int put_dec(char *buf, int off, i64 v)
{
    char digits[20];
    int count = 0;
    u64 mag = (u64)v;
    if (v < 0) {
        buf[off++] = '-';
        mag = (u64)(-(v + 1)) + 1; /* safe for INT64_MIN */
    }
    if (mag == 0)
        digits[count++] = '0';
    while (mag > 0) {
        digits[count++] = (char)('0' + (int)(mag % 10));
        mag = mag / 10;
    }
    while (count > 0)
        buf[off++] = digits[--count];
    return off;
}

/* Best-effort diagnostic: if fd 2 is gone there is nothing better to do than
 * still exit with the trap status. */
static void diag_write(const char *buf, int len)
{
#ifdef X64_LINUX_ABI
    /* fd 2 through the same one import. Buffer and length are the runtime's
     * own, so the pointer is already a linear-memory offset and no guest
     * address has to be translated. */
    (void)__x64_linux_syscall(X64_NR_WRITE, 2, linux_offset(buf), (i64)len,
                              0, 0, 0);
#else
    (void)__x64_host_fd_write(2, (void *)buf, len);
#endif
}

X64_ENTRY_API void __x64_bad_addr(i64 addr, i64 width)
{
    char msg[80];
    int off = 0;
    /* docs/m3-design.md §6.2 kind 2: where and addr are the fault address,
     * value is the width, and the bytes stay empty because the address may be
     * invalid. Filled before the M1/M2 stderr line and exit, which keep their
     * exact bytes and status. */
    trap_record_fill(X64_TRAP_KIND_BAD_ADDR, (u64)addr, (u64)addr, (u64)width);
    off = put_str(msg, off, "x64lang: bad guest address ");
    off = put_hex64(msg, off, (u64)addr);
    off = put_str(msg, off, " width ");
    off = put_dec(msg, off, width);
    msg[off++] = '\n';
    diag_write(msg, off);
    diag_exit(134);
    __builtin_trap();
}

/* Software page-protection fault: the access fits a guest window, but the
 * page-permission table denies it. It is kept separate from __x64_bad_addr
 * because the address is valid: the message names a protection fault, not a
 * bad address. The trap record uses the frozen BAD_ADDR kind (2): kind 1
 * would make trap_record_fill read the instruction bytes at `addr` through
 * x64_addr, which is exactly the protected path that faulted. */
X64_ENTRY_API void __x64_prot_fault(i64 addr, i64 width, i64 write)
{
    char msg[128];
    int off = 0;
    (void)write; /* the diagnostic names the address; read vs write is not needed */
    trap_record_fill(X64_TRAP_KIND_BAD_ADDR, (u64)addr, (u64)addr, (u64)width);
    off = put_str(msg, off, "x64lang: guest protection fault at ");
    off = put_hex64(msg, off, (u64)addr);
    off = put_str(msg, off, " width ");
    off = put_dec(msg, off, width);
    msg[off++] = '\n';
    diag_write(msg, off);
    diag_exit(134);
}

static const char *trap_reason_text(i64 reason)
{
    switch (reason) {
    case 1:
        return "fell off the end of a lifted function";
    case 2:
        return "divide error";
    case 3:
        return "undefined instruction";
    case 4:
        return "unknown control-flow target";
    case 5:
        return "privileged instruction";
    case 6:
        return "misaligned SSE memory operand";
    case 7:
        return "misaligned guest call stack";
    case 8:
        return "guest return address mismatch";
    case 9:
        return "host refused a service";
    default:
        return "unknown reason";
    }
}

X64_ENTRY_API void __x64_trap(i64 where, i64 reason)
{
    char msg[160];
    int off = 0;
    /* docs/m3-design.md §6.2 kind 1: where is the trap address, reason is the
     * value, and the bytes are read back from the instruction when it falls in
     * a module window. */
    trap_record_fill(X64_TRAP_KIND_TRAP, (u64)where, 0, (u64)reason);
    off = put_str(msg, off, "x64lang: guest trap at ");
    off = put_hex64(msg, off, (u64)where);
    off = put_str(msg, off, " reason ");
    off = put_dec(msg, off, reason);
    off = put_str(msg, off, " (");
    off = put_str(msg, off, trap_reason_text(reason));
    off = put_str(msg, off, ")\n");
    diag_write(msg, off);
    diag_exit(132);
    __builtin_trap();
}

/* ------------------------------------------------------------------------ *
 * M3 ABI 3 process interface: the Linux-shaped initial stack.
 *
 * docs/m3-design.md §2.3: strings from the top of the stack window downwards,
 * then the argc/argv/NULL/envp/NULL pointer block and the ten auxv value pairs
 * plus AT_NULL, with rsp 16-byte aligned. The host only ever hands back string
 * lengths and bytes; the runtime owns the guest addresses and writes them
 * through x64_addr().
 * ------------------------------------------------------------------------ */

/* Hard limits from docs/m3-design.md §2.6. Nothing here is truncated: a
 * violation is two diagnostic lines and exit(1) before the guest entry. */
enum ProcLimits {
    X64_ARGV_MAX       = 256,
    X64_ENVC_MAX       = 256,
    X64_ARG_ONE_MAX    = 8192,  /* bytes including the NUL */
    X64_ARG_BYTES_MAX  = 49152, /* all strings, including NULs */
    X64_PROC_BLOCK_MAX = 4296   /* (1+256+1+256+1+22) * 8 */
};

/* The auxv value pairs §2.3 requires; AT_NULL terminates the vector. AT_RANDOM
 * is the x86-64 number (25): its value is a guest pointer to 16 readable bytes
 * that live for the whole process (docs/m3-design.md §2.6). The image entries
 * come from the lifter's main-image metadata: AT_PHDR is image_base+e_phoff,
 * AT_PHENT/AT_PHNUM are the ELF header sizes, AT_ENTRY is e_entry and AT_BASE
 * is zero for this static, interpreter-less model. */
#define X64_AT_PHDR        3
#define X64_AT_PHENT       4
#define X64_AT_PHNUM       5
#define X64_AT_PAGESZ      6
#define X64_AT_BASE        7
#define X64_AT_ENTRY       9
#define X64_AT_CLKTCK      17
#define X64_AT_SECURE      23
#define X64_AT_RANDOM      25
#define X64_AT_EXECFN      31
#define X64_AT_NULL        0
#define X64_AT_RANDOM_LEN  16
#define X64_AT_PAIRS       10
#define X64_AT_WORDS       (2 * (X64_AT_PAIRS + 1)) /* value pairs + AT_NULL */
/* This user-mode model has no entropy source. The 16 AT_RANDOM bytes below
 * are one documented constant -- the x86-64 `AT_RANDOM` glibc reads through
 * `_dl_random` to seed its stack canary and pointer guard -- and are NOT
 * cryptographic randomness. Two little-endian copies make the full 16 bytes
 * non-zero, so a zero-initialised window cannot masquerade as a seeded one. */
#define X64_AT_RANDOM_SEED 0x9e3779b97f4a7c15ULL

/* docs/m2-design.md 附录 B: the frozen rt window layout. The lifter emits
 * @x64_rt_base; the constants keep the dlerror buffer and the AT_RANDOM bytes
 * addressable in a build that was linked without metadata. */
#define X64_RT_BASE        0x06000000ULL
#define X64_RT_RANDOM_OFF  0x2100ULL /* 16 bytes; after the 256-byte dlerror buf */
#define X64_RT_DLERROR_OFF 0x2000
#define X64_DLERROR_MAX    256
#define X64_MODULE_MAX     16
#define X64_NAME_MAX       256

typedef struct ProcState {
    int argc;
    int envc;
    u64 bytes; /* all strings so far, including NULs */
    u64 p;     /* next free byte below the stack top */
} ProcState;

static void proc_fail_budget(int argc, int envc, i64 bytes)
{
    char msg[128];
    int off = 0;

    off = put_str(msg, off, "x64lang: argv/env exceed the M3 stack budget\n");
    off = put_str(msg, off, "x64lang: argc=");
    off = put_dec(msg, off, argc);
    off = put_str(msg, off, " envc=");
    off = put_dec(msg, off, envc);
    off = put_str(msg, off, " bytes=");
    off = put_dec(msg, off, bytes);
    off = put_str(msg, off, " limit=");
    off = put_dec(msg, off, (i64)X64_ARG_BYTES_MAX);
    msg[off++] = '\n';
    diag_write(msg, off);
    diag_exit(1);
    __builtin_trap();
}

/* A host that answers a size query and a copy differently, or hides a NUL in
 * the bytes it returns, is a host bug (docs/m3-design.md §2.5/§2.6). `got` is
 * the value the host returned, or -3 when the copied bytes contained a NUL. */
static void proc_fail_host(int index, int is_env, i64 want, i64 got)
{
    char msg[128];
    int off = 0;

    off = put_str(msg, off, "x64lang: host argv/env violates the process interface\n");
    off = put_str(msg, off, "x64lang: ");
    off = put_str(msg, off, is_env ? "env" : "arg");
    off = put_str(msg, off, " index=");
    off = put_dec(msg, off, index);
    off = put_str(msg, off, " want=");
    off = put_dec(msg, off, want);
    off = put_str(msg, off, " got=");
    off = put_dec(msg, off, got);
    msg[off++] = '\n';
    diag_write(msg, off);
    diag_exit(1);
    __builtin_trap();
}

/* Little-endian u64 store into an already translated guest buffer. The
 * builtin compiles to one unaligned store on every supported backend (x86-64
 * and wasm32 are both little-endian), and keeps the byte-wise definition
 * without a hand-written shift loop. */
static void proc_store_le(unsigned char *dst, u64 value)
{
    __builtin_memcpy(dst, &value, sizeof(value));
}

static int proc_has_nul(const unsigned char *bytes, int len)
{
    int i;

    for (i = 0; i < len; i++) {
        if (bytes[i] == 0)
            return 1;
    }
    return 0;
}

/* Fetch one host string, place it (NUL-terminated) just below s->p, and hand
 * its guest address back. Both the size query and the copy are re-checked so a
 * lying host cannot overrun the stack or smuggle a terminator inside a
 * string. */
static void proc_push_string(ProcState *s, int is_env, int index, u64 *addr)
{
    int n = proc_fetch_string(index, is_env, (void *)0, 0);
    unsigned char *dst;
    int got;

    if (n < 0)
        proc_fail_host(index, is_env, 0, n);
    if ((u64)n + 1 > (u64)X64_ARG_ONE_MAX)
        proc_fail_budget(s->argc, s->envc, (i64)(s->bytes + (u64)n + 1));
    s->bytes += (u64)n + 1;
    if (s->bytes > (u64)X64_ARG_BYTES_MAX)
        proc_fail_budget(s->argc, s->envc, (i64)s->bytes);
    s->p = s->p - ((u64)n + 1);
    dst = (unsigned char *)x64_addr((i64)s->p, (i64)n + 1);
    got = proc_fetch_string(index, is_env, dst, n + 1);
    if (got != n)
        proc_fail_host(index, is_env, n, got);
    if (proc_has_nul(dst, n))
        proc_fail_host(index, is_env, n, -3);
    dst[n] = 0; /* the host never writes the terminator (docs §2.5) */
    *addr = s->p;
}

/* Asyncify spill area for the fork/exec build.  It lives in the wasm module's
 * linear memory like every other C object, but outside the guest address
 * windows (the guest never sees a pointer to it), so a fork snapshot copies it
 * together with the guest pages.  4 MiB is several times the deepest shell
 * evalcommand call chain; wasm-opt's Asyncify pass rewinds from the saved
 * spill stack. */
#if defined(X64_ENABLE_FORK)
static unsigned char g_x64_async_buf[4u * 1024u * 1024u];
X64_ENTRY_API unsigned long long x64_async_buf(void)
{
    return (unsigned long long)(unsigned long)g_x64_async_buf;
}
#endif

/* docs/m3-design.md §2.2: called by @_start between @x64_apply_relocs() and
 * the rflags store, before @x64_init_program(). Returns the new guest rsp. */
#ifdef X64_RTLD
/* The runtime module loader (wasm/x64_rtld.c) publishes AT_BASE, and @_start
 * stores it before any dlopen can happen. The rest of that file's interface is
 * declared with the module tables below, where it is used. */
extern u64 x64_rtld_at_base(void);
#endif

X64_ENTRY_API unsigned long long x64_init_stack(void)
{
    u64 arg_addr[X64_ARGV_MAX];
    u64 env_addr[X64_ENVC_MAX];
    ProcState s;
    u64 rsp;
    u64 block;
    u64 words;
    u64 phdr;
    u64 execfn;
    unsigned char *pb;
    unsigned char *av;
    unsigned char *rnd;
    int argc;
    int envc;
    int i;

    /* docs/m3-design.md §6.2: every run starts with an empty record, so a
     * previous trap on the same instance cannot leak into this one. This has
     * to precede the argc == -1 legacy return below. */
    trap_record_reset();
#if defined(X64_ENABLE_FORK)
    /* The exec-capable build asks the host for the process image's argv and
     * environment: the same lifted module runs as `busybox sh` and, after
     * execve, as any BusyBox applet with the caller's arguments. */
    argc = __x64_host_argc();
    envc = __x64_host_envc();
    if (argc < 0 || envc < 0 || argc > X64_ARGV_MAX || envc > X64_ENVC_MAX)
        proc_fail_budget(argc, envc, 0);
#elif defined(X64_LINUX_ABI_ARGV)
    /* Diagnostic build extension: compile-time argv, so a host without a
     * process interface can still exercise argument-selected code paths. */
    argc = X64_LINUX_ARGC;
    envc = 0;
#elif X64_PROVIDER_IS_C6OS_WASM
    /* No process interface to ask in this variant: the stack is always
     * argc = 1, argv = ["x64lang"], envp empty — the native reference's shape
     * (docs/m3-design.md §2.7), so the guest cannot tell the two apart.
     * The native C99 product keeps the #else arm below: it has a real process
     * image (argv and environment), and the support layer's entry shim
     * captured it, so its guest must see the real command line. */
    argc = 1;
    envc = 0;
#else
    argc = __x64_host_argc();
    /* docs/m3-design.md §2.8: -1 means this host has no process interface.
     * Return the M2 constant and touch no stack byte, so createRuntime({wasm})
     * keeps M1/M2 output byte-identical. */
    if (argc < 0)
        return x64_stack_base + x64_stack_size;

    envc = __x64_host_envc();
    if (envc < 0 || argc > X64_ARGV_MAX || envc > X64_ENVC_MAX)
        proc_fail_budget(argc, envc, 0);
#endif

    s.argc = argc;
    s.envc = envc;
    s.bytes = 0;
    s.p = x64_stack_base + x64_stack_size;

    /* Last argv first: docs/m3-design.md §2.3's exact algorithm. */
    i = argc - 1;
    while (i >= 0) {
        proc_push_string(&s, 0, i, &arg_addr[i]);
        i--;
    }
    i = envc - 1;
    while (i >= 0) {
        proc_push_string(&s, 1, i, &env_addr[i]);
        i--;
    }

    words = (u64)(1 + argc + 1 + envc + 1) + (u64)X64_AT_WORDS;
    block = words * 8;
    if (block > (u64)X64_PROC_BLOCK_MAX || s.p < x64_stack_base + block)
        proc_fail_budget(argc, envc, (i64)s.bytes);
    rsp = (s.p - block) & ~(u64)15;
    if (rsp < x64_stack_base + 4096)
        proc_fail_budget(argc, envc, (i64)s.bytes);

    /* The 0..15-byte hole between the aligned rsp and the strings stays zero:
     * the stack window starts zeroed and nothing else has written it. */
    pb = (unsigned char *)x64_addr((i64)rsp, (i64)block);
    proc_store_le(pb, (u64)argc);
    for (i = 0; i < argc; i++)
        proc_store_le(pb + 8 + (u64)i * 8, arg_addr[i]);
    proc_store_le(pb + 8 + (u64)argc * 8, 0);

    for (i = 0; i < envc; i++)
        proc_store_le(pb + 16 + (u64)argc * 8 + (u64)i * 8, env_addr[i]);
    proc_store_le(pb + 16 + (u64)argc * 8 + (u64)envc * 8, 0);

    /* docs/m3-design.md §2.3/§2.6: AT_RANDOM's 16 bytes live in the frozen rt
     * window, not in the initial stack, so argc/argv/envp/auxv keep the exact
     * §2.4 layout and the bytes stay readable for the whole process. The whole
     * eleven-pair vector (ten value pairs plus AT_NULL) is inside the checked
     * pointer block; the seed pair is written before the auxv pair that points
     * at it. Deterministic on purpose: see X64_AT_RANDOM_SEED above. @x64_addr
     * traps on an out-of-window address, so a bad layout is a diagnosed trap,
     * never a host pointer. */
    av = pb + 16 + (u64)argc * 8 + (u64)envc * 8 + 8;
    rnd = (unsigned char *)x64_addr((i64)(X64_RT_BASE + X64_RT_RANDOM_OFF),
                                    X64_AT_RANDOM_LEN);
    proc_store_le(rnd, X64_AT_RANDOM_SEED);
    proc_store_le(rnd + 8, X64_AT_RANDOM_SEED);

    /* The main image was loaded before this call, so the lifter's metadata
     * describes the exact program header table the guest can read. AT_PHDR is
     * image_base + e_phoff; AT_PHENT/AT_PHNUM come from the same ELF header.
     * AT_BASE is zero: this model has no interpreter and no dynamic loader.
     * AT_EXECFN is the documented argv[0] pointer. */
    phdr = x64_image_base + x64_image_phoff;
    execfn = (argc > 0) ? arg_addr[0] : 0;
    proc_store_le(av, X64_AT_PHDR);
    proc_store_le(av + 8, phdr);
    proc_store_le(av + 16, X64_AT_PHENT);
    proc_store_le(av + 24, x64_image_phentsize);
    proc_store_le(av + 32, X64_AT_PHNUM);
    proc_store_le(av + 40, x64_image_phnum);
    proc_store_le(av + 48, X64_AT_PAGESZ);
    proc_store_le(av + 56, 4096);
    proc_store_le(av + 64, X64_AT_BASE);
#ifdef X64_RTLD
    /* docs/x64lang-runtime-loader.md item 5: AT_BASE is the dynamic loader's
     * base. The whole-program model has no interpreter and has always written
     * 0 here; the —module build reports the base of the first module the host
     * loader mapped, and keeps reporting 0 until a dlopen() really loads one
     * (so a program that never calls dlopen() sees exactly the old value). */
    proc_store_le(av + 72, x64_rtld_at_base());
#else
    proc_store_le(av + 72, 0);
#endif
    proc_store_le(av + 80, X64_AT_ENTRY);
    proc_store_le(av + 88, x64_image_entry);
    proc_store_le(av + 96, X64_AT_CLKTCK);
    proc_store_le(av + 104, 100);
    proc_store_le(av + 112, X64_AT_SECURE);
    proc_store_le(av + 120, 0);
    proc_store_le(av + 128, X64_AT_RANDOM);
    proc_store_le(av + 136, X64_RT_BASE + X64_RT_RANDOM_OFF);
    proc_store_le(av + 144, X64_AT_EXECFN);
    proc_store_le(av + 152, execfn);
    proc_store_le(av + 160, X64_AT_NULL);
    proc_store_le(av + 168, 0);
    return rsp;
}

/* ------------------------------------------------------------------------ *
 * M2 runtime services: dlopen / dlsym / dlclose / dlerror and the SMC
 * diagnostic.
 *
 * Every module these functions can name was lifted before _start ran, so
 * dlopen only switches a module from "mapped but inactive" to "active"; it
 * cannot open a library the lifter never saw. dlclose is NODELETE: it
 * decrements a reference count and nothing else. Both are the explicit M2
 * boundaries of docs/m2-design.md §8.
 * ------------------------------------------------------------------------ */

/* docs/m2-design.md §3.1 / 附录 B: X64_RT_BASE, X64_RT_RANDOM_OFF and
 * X64_RT_DLERROR_OFF live next to the initial-stack constants above, because
 * x64_init_stack() seeds AT_RANDOM there and this section only reads the same
 * frozen layout. */
#define X64_DLERROR_MAX    256
#define X64_MODULE_MAX     16
#define X64_NAME_MAX       256

/* docs/m2-design.md §8.3: the only dlopen flags M2 understands. RTLD_LAZY
 * and RTLD_NOW are equivalent because every reference was bound at lift
 * time; RTLD_LOCAL is the zero flag. */
#define X64_RTLD_LAZY   0x1ULL
#define X64_RTLD_NOW    0x2ULL
#define X64_RTLD_GLOBAL 0x100ULL
#define X64_RTLD_MASK   (X64_RTLD_LAZY | X64_RTLD_NOW | X64_RTLD_GLOBAL)

/* Handle 0 is RTLD_DEFAULT; (void *)-1 is RTLD_NEXT, which M2 refuses. */
#define X64_HANDLE_NEXT (~0ULL)

/* Module metadata (docs/m2-design.md §3.6) and the dlsym export table (§4.5)
 * are emitted by the M2 multi-module driver. M1 modules define none of them
 * and tests/wasm_runtime.sh links such a module, so every symbol is weak: an
 * unresolved weak symbol is address zero at run time, which the code below
 * reports as "no metadata" instead of dereferencing it. */
extern u64 x64_mod_count __attribute__((weak));
extern const char *x64_mod_names[] __attribute__((weak));
extern const char *x64_mod_soname[] __attribute__((weak));
extern u64 x64_mod_base[] __attribute__((weak));
extern u64 x64_mod_size[] __attribute__((weak));
extern u64 x64_mod_preload[] __attribute__((weak));
extern u64 x64_rt_base __attribute__((weak));
extern u64 x64_rt_size __attribute__((weak));

extern u64 x64_sym_count __attribute__((weak));
extern const char *x64_sym_names[] __attribute__((weak));
extern u64 x64_sym_addr[] __attribute__((weak));
extern u64 x64_sym_mod[] __attribute__((weak));
extern u64 x64_sym_kind[] __attribute__((weak));

/* ---- runtime module loader: the append path (docs/x64lang-runtime-loader.md
 * item 5, wasm/x64_rtld.c) ------------------------------------------------
 *
 * The M2 model above is a closed world: every module this file can name was
 * lifted before _start ran, and the tables are fixed arrays. A --module build
 * is the opposite -- the DSO's own wasm module is instantiated by the *host*
 * at dlopen() time -- so the same two tables have to grow at run time.
 *
 * -DX64_RTLD (scripts/build-wasm.sh --rtld) links wasm/x64_rtld.c, which owns
 * the appended rows, the addr -> shared-table-slot map the item-2 dispatcher
 * consults, and the host round-trip. The macros below splice those rows onto
 * the built-in ones, so every use site in this file keeps one body:
 *
 *   module ids   [0, x64_mod_count)            built in at lift time
 *                [x64_mod_count, ...)          appended by the loader
 *   symbol rows  [0, x64_sym_count)            built in at lift time
 *                [x64_sym_count, ...)          appended by the loader
 *
 * Without -DX64_RTLD the macros expand to exactly the expressions the M2 code
 * always used, so the whole-program artifacts stay byte-identical (tests/
 * expected/default-artifacts.sha256) and the closed-world path is unchanged. */
#ifdef X64_RTLD
extern i64 x64_rtld_dlopen(const char *path, u64 flags);
extern i64 x64_rtld_close(u64 id);
extern int x64_rtld_module_global(u64 id);
extern int x64_rtld_newly_loaded(u64 id);
extern u64 x64_rtld_sym_count(void);
extern const char *x64_rtld_sym_name(u64 i);
extern u64 x64_rtld_sym_addr(u64 i);
extern u64 x64_rtld_sym_mod(u64 i);
extern u64 x64_rtld_sym_kind(u64 i);
extern u64 x64_rtld_at_base(void);
extern void x64_rtld_set_error(const char *msg, int len);
extern i64 x64_rtld_error_take(void);
extern u64 x64_rtld_mod_count(void);

/* Every module id a handle can name: the built-in rows plus the ones the
 * loader appended. Handles stay `id + 1`, so a dynamic module's handle is
 * > x64_mod_count, which is exactly the test the dlclose/dlopen hooks use. */
#define MOD_COUNT() (x64_mod_count + x64_rtld_mod_count())
#define SYM_COUNT() ((int)x64_sym_count + (int)x64_rtld_sym_count())
#define SYM_NAME(i)                                              \
    ((i) < (int)x64_sym_count                                    \
         ? x64_sym_names[i]                                      \
         : x64_rtld_sym_name((u64)((i) - (int)x64_sym_count)))
#define SYM_ADDR(i)                                              \
    ((i) < (int)x64_sym_count                                    \
         ? x64_sym_addr[i]                                       \
         : x64_rtld_sym_addr((u64)((i) - (int)x64_sym_count)))
#define SYM_MOD(i)                                               \
    ((i) < (int)x64_sym_count                                    \
         ? x64_sym_mod[i]                                        \
         : x64_rtld_sym_mod((u64)((i) - (int)x64_sym_count)))
#define SYM_KIND(i)                                              \
    ((i) < (int)x64_sym_count                                    \
         ? x64_sym_kind[i]                                       \
         : x64_rtld_sym_kind((u64)((i) - (int)x64_sym_count)))
#else
#define MOD_COUNT() (x64_mod_count)
#define SYM_COUNT() ((int)x64_sym_count)
#define SYM_NAME(i) (x64_sym_names[i])
#define SYM_ADDR(i) (x64_sym_addr[i])
#define SYM_MOD(i) (x64_sym_mod[i])
#define SYM_KIND(i) (x64_sym_kind[i])
#endif

/* The M3 diagnostic function table (docs/m3-design.md §6.3): one entry per
 * lifted function, ordered by module id then entry address. M1/M2 IR defines
 * none of these, so every symbol is weak and the lookup below reports "no
 * table" instead of dereferencing address zero. */
extern u64 x64_diag_fn_count __attribute__((weak));
extern const u64 x64_diag_fn_addr[] __attribute__((weak));
extern const u64 x64_diag_fn_size[] __attribute__((weak));
extern const char *x64_diag_fn_name[] __attribute__((weak));

/* The multi-module driver emits one constructor dispatcher when a module has
 * init code; a runtime linked without one simply has nothing to call. */
extern void x64_init_module(u64 mod) __attribute__((weak));

/* Static TLS (docs/m2-design.md §13). The driver lays the blocks out at lift
 * time and publishes the whole layout as @x64_mod_tls_* (base, offset from TP,
 * .tdata image, size, 1-based DTV id); the window itself and the copy of the
 * init images are @x64_tls and @x64_load_tls, which need the guest address
 * translation this file must not duplicate. The one thing the runtime owns is
 * the thread pointer: x86-64 TLS variant II puts TP *after* the blocks, so every
 * offset from it is negative and the TCB starts at TP itself, i.e. %fs:0 is the
 * TCB self-pointer and %fs:0x28 the stack canary. A program with no PT_TLS
 * emits neither @x64_tls_tp nor a call to the function below. */
extern u64 x64_tls_tp __attribute__((weak));

/* Put the program's thread pointer in one context's FS base.
 *
 * @_start calls this once for the main context before the first guest
 * instruction, and every scratch context a constructor, destructor or IFUNC
 * resolver runs on calls it too -- %fs-relative TLS does not resolve without
 * it. The thread pointer is a program constant, so this is a plain store.
 * Fork and threads are not modelled, so "the thread pointer" is one value for
 * the whole process (docs/m2-design.md §13).
 *
 * Nothing here touches the TLS window: the driver zero-fills it, @x64_load_tls
 * copies the .tdata images in, and this only aims %fs at the TCB at TP, which is
 * what makes %fs:0 (self pointer) and %fs:0x28 (stack canary) land in the
 * reserved TCB bytes instead of in a block. */
X64_ENTRY_API void x64_tls_setup(void *st)
{
    if (&x64_tls_tp == 0 || x64_tls_tp == 0)
        return;
    x64_state_set_seg_base(st, 1, (i64)x64_tls_tp);
}

/* Runtime-side state: reference counts (initial 1 for modules loaded at
 * startup, 0 for --lib preloads), the RTLD_GLOBAL set, and whether the
 * dlerror buffer currently holds a message. */
static u64 g_mod_ref[X64_MODULE_MAX];
static u64 g_mod_global[X64_MODULE_MAX];
static int g_mod_ref_ready;
#ifndef X64_RTLD
static int g_err_set;
#endif

static int put_u64_dec(char *buf, int off, u64 v)
{
    char digits[20];
    int count = 0;

    if (v == 0)
        digits[count++] = '0';
    while (v > 0) {
        digits[count++] = (char)('0' + (int)(v % 10));
        v = v / 10;
    }
    while (count > 0)
        buf[off++] = digits[--count];
    return off;
}

static int str_eq(const char *a, const char *b)
{
    int i = 0;

    while (a[i] != '\0' && a[i] == b[i])
        i++;
    return a[i] == b[i];
}

/* The last '/' component of a guest-supplied path, without normalisation:
 * docs/m2-design.md §8.3 deliberately does not resolve './', '../' or
 * symlinks. */
static const char *base_name(const char *path)
{
    const char *base = path;
    int i;

    for (i = 0; path[i] != '\0'; i++) {
        if (path[i] == '/')
            base = path + i + 1;
    }
    return base;
}

/* Read a guest NUL-terminated string byte by byte so a missing terminator
 * cannot run beyond the cap or past the end of a window. Returns the length,
 * or -1 when no NUL appears within cap-1 bytes. */
static int read_guest_str(i64 addr, char *out, int cap)
{
    int i;

    if (addr == 0)
        return -1;
    for (i = 0; i < cap - 1; i++) {
        const char *p = (const char *)x64_addr(addr + i, 1);
        out[i] = *p;
        if (*p == '\0')
            return i;
    }
    out[cap - 1] = '\0';
    return -1;
}

/* True when the lifter emitted the M2 metadata this runtime consumes. The M1
 * shape has no @x64_mod_* and no @x64_sym_*; weak declarations make every
 * address zero there. */
static int metadata_available(void)
{
    if (&x64_mod_count == 0 || x64_mod_count == 0)
        return 0;
    if (x64_mod_count > X64_MODULE_MAX)
        return 0;
    if (&x64_mod_names == 0 || &x64_mod_soname == 0)
        return 0;
    if (&x64_mod_base == 0 || &x64_mod_size == 0 || &x64_mod_preload == 0)
        return 0;
    if (&x64_sym_count == 0 || &x64_sym_names == 0 || &x64_sym_addr == 0)
        return 0;
    if (&x64_sym_mod == 0 || &x64_sym_kind == 0)
        return 0;
    return 1;
}

static void mod_ref_init(void)
{
    int i;

    if (g_mod_ref_ready)
        return;
    for (i = 0; i < (int)x64_mod_count; i++)
        g_mod_ref[i] = x64_mod_preload[i] == 0 ? 1 : 0;
    g_mod_ref_ready = 1;
}

#ifndef X64_RTLD
/* The guest address of the dlerror string buffer. The constant fallback is
 * only taken when the lifter did not emit @x64_rt_base; the M2 driver always
 * does. With -DX64_RTLD the buffer is x64_rtld.c's (see set_error below), so
 * this helper and g_err_set are only used by the closed-world build. */
static i64 dlerror_guest_addr(void)
{
    if (&x64_rt_base != 0 && x64_rt_base != 0)
        return (i64)x64_rt_base + X64_RT_DLERROR_OFF;
    return (i64)X64_RT_BASE + X64_RT_DLERROR_OFF;
}
#endif

/* Copy a message plus its NUL into the guest-visible dlerror buffer, capped
 * at 255 bytes so a long path cannot overflow the 256-byte contract.
 *
 * With -DX64_RTLD the buffer's owner is wasm/x64_rtld.c instead: the loader
 * reports a host-side instantiation failure through the same dlerror() and the
 * same "is a message pending" flag, which only works if there is exactly one
 * writer. Both sides therefore share the frozen offset (X64_RT_DLERROR_OFF)
 * and this function forwards. */
static void set_error(const char *msg, int len)
{
#ifdef X64_RTLD
    x64_rtld_set_error(msg, len);
#else
    unsigned char *dst;
    int i;

    if (len < 0)
        len = 0;
    if (len > X64_DLERROR_MAX - 1)
        len = X64_DLERROR_MAX - 1;
    dst = (unsigned char *)x64_addr(dlerror_guest_addr(), len + 1);
    for (i = 0; i < len; i++)
        dst[i] = (unsigned char)msg[i];
    dst[len] = 0;
    g_err_set = 1;
#endif
}

static void set_error_lit(const char *msg)
{
    int len = 0;

    while (msg[len] != '\0')
        len++;
    set_error(msg, len);
}

static int find_module(const char *path)
{
    const char *base;
    int count = (int)x64_mod_count;
    int i;

    /* DT_SONAME first, then the requested path's basename against the module
     * name. Both comparisons are exact and case-sensitive. */
    for (i = 0; i < count; i++) {
        const char *soname = x64_mod_soname[i];
        if (soname != 0 && str_eq(soname, path))
            return i;
    }
    base = base_name(path);
    for (i = 0; i < count; i++) {
        const char *name = x64_mod_names[i];
        if (name != 0 && str_eq(name, base))
            return i;
    }
    return -1;
}

/* Module id i is in dlsym(0)'s scope when it was loaded at startup (module 0
 * and every DT_NEEDED dependency, all with preload == 0) or was explicitly
 * promoted with RTLD_GLOBAL. */
static int module_global(int id)
{
    if (id == 0)
        return 1;
#ifdef X64_RTLD
    /* A dynamically loaded module is never "preloaded": it enters
     * dlsym(RTLD_DEFAULT)'s scope only through RTLD_GLOBAL, and its reference
     * count is not a scope (a RTLD_LOCAL module stays out of it, exactly like
     * glibc's). */
    if (id >= (int)x64_mod_count)
        return x64_rtld_module_global((u64)id) != 0;
#endif
    if (x64_mod_preload[id] == 0)
        return 1;
    return g_mod_global[id] != 0;
}

#ifndef X64_RTLD
/* The closed-world "not lifted" message. With -DX64_RTLD the same failure is
 * x64_rtld.c's, because a path that no built-in module matched is now a host
 * load attempt instead of an early return. */
static i64 dlopen_undefined(const char *path)
{
    char msg[512];
    int off = 0;

    off = put_str(msg, off, "cannot dlopen '");
    off = put_str(msg, off, path);
    off = put_str(msg, off, "': not lifted (M2 lifts only --lib/DT_NEEDED inputs)");
    set_error(msg, off);
    return 0;
}
#endif

static i64 dlsym_undefined(const char *name, u64 handle)
{
    char msg[512];
    int off = 0;

    off = put_str(msg, off, "undefined symbol '");
    off = put_str(msg, off, name);
    off = put_str(msg, off, "' (handle ");
    off = put_u64_dec(msg, off, handle);
    off = put_str(msg, off, ")");
    set_error(msg, off);
    return 0;
}

static i64 bad_handle_error(const char *what, u64 handle)
{
    char msg[96];
    int off = 0;

    off = put_str(msg, off, "invalid ");
    off = put_str(msg, off, what);
    off = put_str(msg, off, " handle ");
    off = put_hex64(msg, off, handle);
    set_error(msg, off);
    return 0;
}

X64_ENTRY_API i64 __x64_dlopen(i64 path_guest_addr, i64 flags)
{
    char path[X64_NAME_MAX];
    u64 f = (u64)flags;
    u64 old;
    int id;
    int len;

    /* docs/m2-design.md §8.3: flags outside the known mask are a hard
     * failure, even for dlopen(NULL). */
    if ((f & ~X64_RTLD_MASK) != 0) {
        char msg[96];
        int off = 0;
        off = put_str(msg, off, "unsupported dlopen flags ");
        off = put_hex64(msg, off, f);
        set_error(msg, off);
        return 0;
    }
    if (!metadata_available()) {
        set_error_lit("cannot dlopen: no M2 module metadata in this build");
        return 0;
    }
    mod_ref_init();

    if (path_guest_addr == 0) {
        id = 0; /* dlopen(NULL) is the main program handle */
    } else {
        len = read_guest_str(path_guest_addr, path, (int)sizeof(path));
        if (len < 0) {
            set_error_lit("dlopen path is longer than 255 bytes or not NUL-terminated");
            return 0;
        }
        id = find_module(path);
        if (id < 0) {
#ifdef X64_RTLD
            /* Not a built-in module: this is the dynamic half of
             * docs/x64lang-runtime-loader.md item 5. x64_rtld_dlopen() asks
             * the host to instantiate the pre-lifted wasm module the path
             * names, registers what came back through the append path above,
             * and answers an ordinary handle. A failure is an ordinary NULL
             * with dlerror() set -- `dlopen("libmissing.so")` must not trap.
             *
             * The process-wide init hook then runs once per new load. The
             * module's *own* init ran host-side, while the host held the
             * instance (it is a different wasm instance, and this runtime
             * cannot synthesise a cross-instance call); the emitter's
             * @x64_init_module switch answers `done` for an id it does not
             * know, so this call is the extension point, not a second run of
             * the DSO's constructors. */
            i64 h = x64_rtld_dlopen(path, f);

            if (h != 0 && x64_init_module != 0 &&
                x64_rtld_newly_loaded((u64)h - 1))
                x64_init_module((u64)h - 1);
            return h;
#else
            return dlopen_undefined(path);
#endif
        }
    }

    old = g_mod_ref[id];
    g_mod_ref[id] = old + 1;
    if (old == 0 && x64_init_module != 0)
        x64_init_module((u64)id);
    if ((f & X64_RTLD_GLOBAL) != 0)
        g_mod_global[id] = 1;
    return (i64)((u64)id + 1);
}

X64_ENTRY_API i64 __x64_dlsym(i64 handle, i64 name_guest_addr)
{
    char name[X64_NAME_MAX];
    u64 h = (u64)handle;
    int count;
    int len;
    int i;
    int id;

    if (!metadata_available()) {
        set_error_lit("cannot dlsym: no M2 module metadata in this build");
        return 0;
    }
    if (h == X64_HANDLE_NEXT) {
        set_error_lit("RTLD_NEXT is not supported in M2");
        return 0;
    }
    /* Only MOD_COUNT() matters here: with -DX64_RTLD that is the built-in
     * modules plus every dynamically loaded one, which is exactly the set of
     * handles dlopen() can hand out. */
    count = (int)MOD_COUNT();
    if (h > (u64)count)
        return bad_handle_error("dlsym", h);
    if (name_guest_addr == 0) {
        set_error_lit("dlsym: symbol name is NULL");
        return 0;
    }
    len = read_guest_str(name_guest_addr, name, (int)sizeof(name));
    if (len < 0) {
        set_error_lit("dlsym name is longer than 255 bytes or not NUL-terminated");
        return 0;
    }

    if (h == 0) {
        /* RTLD_DEFAULT: the global scope. The export table is sorted by
         * (name, module id), so the first visible match is also the one that
         * module 0 / the earliest dependency wins. The SYM_* accessors append
         * the rows a dynamically loaded module registered at load time, after
         * the built-in ones, which keeps that ordering. */
        for (i = 0; i < SYM_COUNT(); i++) {
            if (!str_eq(SYM_NAME(i), name))
                continue;
            id = (int)SYM_MOD(i);
            if (id < 0 || id >= count)
                continue;
            if (!module_global(id))
                continue;
            return (i64)SYM_ADDR(i);
        }
    } else {
        int want = (int)(h - 1);
        for (i = 0; i < SYM_COUNT(); i++) {
            if ((int)SYM_MOD(i) != want)
                continue;
            if (str_eq(SYM_NAME(i), name))
                return (i64)SYM_ADDR(i);
        }
    }
    return dlsym_undefined(name, h);
}

X64_ENTRY_API i64 __x64_dlclose(i64 handle)
{
    u64 h = (u64)handle;
    int id;

    if (!metadata_available()) {
        set_error_lit("cannot dlclose: no M2 module metadata in this build");
        return -1;
    }
    mod_ref_init();
    if (h == 0 || h == X64_HANDLE_NEXT || h > MOD_COUNT()) {
        (void)bad_handle_error("dlclose", h);
        return -1;
    }
#ifdef X64_RTLD
    /* A dynamically loaded module has its own reference count and its own fini
     * (the host runs it while it still holds the instance), so it is answered
     * by the loader rather than by the two fixed arrays above. */
    if (h > x64_mod_count)
        return x64_rtld_close(h - 1);
#endif
    id = (int)(h - 1);
    if (g_mod_ref[id] > 0)
        g_mod_ref[id] = g_mod_ref[id] - 1;
    /* NODELETE: no munmap, no fini, no data reset. RTLD_GLOBAL membership
     * also stays: the module is still mapped and still in the process. */
    return 0;
}

X64_ENTRY_API i64 __x64_dlerror(void)
{
#ifdef X64_RTLD
    /* The buffer has one owner in the rtld build: the loader, which is the
     * side that can also describe a host-side instantiation failure. */
    return x64_rtld_error_take();
#else
    i64 addr;

    if (!g_err_set)
        return 0;
    g_err_set = 0;
    addr = dlerror_guest_addr();
    return addr;
#endif
}

/* docs/m2-design.md §9.2: a store into an executable segment cannot take
 * effect in an AOT design, so report where/addr/width and stop. */
X64_ENTRY_API void __x64_smc(i64 where, i64 addr, i64 width)
{
    char msg[160];
    int off = 0;

    /* docs/m3-design.md §6.2 kind 3: where is the writing instruction, addr
     * is the written address, value is the width; the bytes come from where,
     * never from the address being written (which may be read-only text). */
    trap_record_fill(X64_TRAP_KIND_SMC, (u64)where, (u64)addr, (u64)width);
    off = put_str(msg, off, "x64lang: self-modifying code at ");
    off = put_hex64(msg, off, (u64)where);
    off = put_str(msg, off, ": write to ");
    off = put_hex64(msg, off, (u64)addr);
    off = put_str(msg, off, " width ");
    off = put_u64_dec(msg, off, (u64)width);
    msg[off++] = '\n';
    diag_write(msg, off);
    diag_exit(132);
    __builtin_trap();
}

/* ------------------------------------------------------------------------ *
 * M3 ABI 3 structured trap record and diagnostic function table.
 *
 * docs/m3-design.md §6.2 freezes a 144-byte record behind x64_last_trap(); the
 * host pointer (linear-memory offset) is what JS reads with a DataView. The
 * layout is frozen, so the field offsets are asserted here instead of being
 * described in prose twice:
 *
 *   0 magic, 8 version, 16 kind, 24 where, 32 addr, 40 value, 48 nbytes,
 *   56 name_len, 64 bytes[16], 80 name[64]; total 144.
 *
 * The three trap paths fill the record before their existing stderr line and
 * exit, so the M1/M2 bytes and statuses never change (docs §6.6).
 * ------------------------------------------------------------------------ */

#define X64_TRAP_MAGIC   0x3350415254583436ULL /* "X64TRAP3" little-endian */
#define X64_TRAP_VERSION 1ULL
#define X64_TRAP_BYTES   16
#define X64_TRAP_NAME    64
/* Pair of x64.lift's LF_MAX_FUNCS_TOTAL (docs/m3-design.md §6.3): the lifter
 * now emits one entry per lifted function up to that bound, so the runtime
 * must accept the same count. A smaller value here would silently hide the
 * names of later functions (the lookup would clamp), which is exactly the
 * kind of quiet degradation the lifter's hard limits exist to avoid. */
#define X64_DIAG_FN_MAX  65536

struct X64TrapRecord {
    u64 magic;
    u64 version;
    u64 kind;
    u64 where;
    u64 addr;
    u64 value;
    u64 nbytes;
    u64 name_len;
    unsigned char bytes[X64_TRAP_BYTES];
    char name[X64_TRAP_NAME];
};

_Static_assert(sizeof(struct X64TrapRecord) == 144,
               "docs/m3-design.md 6.2: the trap record is frozen at 144 bytes");
_Static_assert(__builtin_offsetof(struct X64TrapRecord, magic) == 0,
               "docs/m3-design.md 6.2: magic must start at offset 0");
_Static_assert(__builtin_offsetof(struct X64TrapRecord, bytes) == 64,
               "docs/m3-design.md 6.2: bytes must start at offset 64");
_Static_assert(__builtin_offsetof(struct X64TrapRecord, name) == 80,
               "docs/m3-design.md 6.2: name must start at offset 80");

/* The record is static, zero-initialized and only meaningful after a trap;
 * the two scalars are the additive M3-2 fields the frozen layout has no room
 * for (the module id and the offset from the function entry). */
static struct X64TrapRecord g_trap;
static i64 g_trap_mod;
static u64 g_trap_off;

/* Minimal lowercase hex for the "<module>+0x<offset>" fallback name. */
static int put_hex_short(char *buf, int off, u64 v)
{
    int shift = 60;
    int started = 0;

    buf[off++] = '0';
    buf[off++] = 'x';
    while (shift >= 0) {
        unsigned digit = (unsigned)((v >> shift) & 0xf);
        if (digit != 0 || started || shift == 0) {
            buf[off++] = (char)(digit < 10 ? '0' + digit : 'a' + digit - 10);
            started = 1;
        }
        shift -= 4;
    }
    return off;
}

/* Copy a name into the record, truncating to 63 bytes on a UTF-8 boundary so
 * a module path that happens to be non-ASCII cannot leave half a codepoint in
 * the frozen field. name_len is the byte count actually stored. */
static void trap_set_name(const char *src)
{
    u64 len = 0;
    u64 i;

    while (len < X64_TRAP_NAME && src[len] != 0)
        len++;
    if (len > X64_TRAP_NAME - 1) {
        len = X64_TRAP_NAME - 1;
        while (len > 0 && (((unsigned char)src[len]) & 0xc0) == 0x80)
            len--;
    }
    for (i = 0; i < len; i++)
        g_trap.name[i] = src[i];
    g_trap.name[len] = 0;
    g_trap.name_len = len;
}

/* The module whose window contains `where`, or -1. Only the fields needed to
 * name a location are checked, so an M1/M2 module with no diagnostic table
 * still gets the `<module>+0x...` form. */
static int trap_module_of(u64 where)
{
    u64 count;
    u64 i;

    if (&x64_mod_count == 0 || &x64_mod_base == 0 || &x64_mod_size == 0)
        return -1;
    count = x64_mod_count;
    if (count > (u64)X64_MODULE_MAX)
        count = (u64)X64_MODULE_MAX;
    for (i = 0; i < count; i++) {
        u64 base = x64_mod_base[i];
        if (where >= base && where - base < x64_mod_size[i])
            return (int)i;
    }
    return -1;
}

/* Index of the diagnostic entry with the largest addr <= where, when where
 * also falls inside that entry (docs/m3-design.md §6.3). The table is emitted
 * in order, but the "largest" rule is kept explicit so a hand-written IR
 * cannot make the lookup depend on ordering. */
static i64 trap_diag_index(u64 where)
{
    u64 count;
    u64 i;
    i64 best = -1;
    u64 best_addr = 0;

    if (&x64_diag_fn_count == 0 || &x64_diag_fn_addr == 0
        || &x64_diag_fn_size == 0 || &x64_diag_fn_name == 0)
        return -1;
    count = x64_diag_fn_count;
    if (count > (u64)X64_DIAG_FN_MAX)
        count = (u64)X64_DIAG_FN_MAX;
    for (i = 0; i < count; i++) {
        u64 a = x64_diag_fn_addr[i];
        if (a > where)
            continue;
        if (best < 0 || a >= best_addr) {
            best = (i64)i;
            best_addr = a;
        }
    }
    if (best < 0)
        return -1;
    /* where - addr <= size is exactly "where < addr + size" plus the
     * "where == addr + size" end-of-function case, without an overflow. */
    if (where - best_addr <= x64_diag_fn_size[best])
        return best;
    return -1;
}

/* Symbol first (docs §6.3); otherwise the module name and in-module offset;
 * otherwise empty. Mutates g_trap.name/g_trap.name_len/g_trap_off. */
static void trap_set_symbol(u64 where, int mi)
{
    i64 fi = trap_diag_index(where);
    char tmp[160];
    int off = 0;
    int k = 0;

    if (fi >= 0) {
        const char *sym = x64_diag_fn_name[fi];
        g_trap_off = where - x64_diag_fn_addr[fi];
        trap_set_name(sym == 0 ? "" : sym);
        return;
    }
    if (mi < 0 || &x64_mod_names == 0)
        return;
    const char *mod = x64_mod_names[mi];
    if (mod == 0)
        return;
    /* Bound the module part so the fixed tmp cannot overflow even if a
     * hand-written IR points the weak table at a very long string. */
    while (mod[k] != 0 && off < 120)
        tmp[off++] = mod[k++];
    tmp[off++] = '+';
    off = put_hex_short(tmp, off, where - x64_mod_base[mi]);
    tmp[off] = 0;
    trap_set_name(tmp);
}

static void trap_record_reset(void)
{
    int i;

    g_trap.magic = 0;
    g_trap.version = 0;
    g_trap.kind = 0;
    g_trap.where = 0;
    g_trap.addr = 0;
    g_trap.value = 0;
    g_trap.nbytes = 0;
    g_trap.name_len = 0;
    for (i = 0; i < X64_TRAP_BYTES; i++)
        g_trap.bytes[i] = 0;
    for (i = 0; i < X64_TRAP_NAME; i++)
        g_trap.name[i] = 0;
    g_trap_mod = -1;
    g_trap_off = 0;
}

/* Fill the frozen record. Bytes are read only from `where` when it lies in a
 * module window, at most 16, and never across the window edge; bad_addr never
 * reads, because its address may be invalid (docs/m3-design.md §6.2). */
static void trap_record_fill(u64 kind, u64 where, u64 addr, u64 value)
{
    u64 n = 0;
    u64 i;
    int mi;

    trap_record_reset();
    g_trap.magic = X64_TRAP_MAGIC;
    g_trap.version = X64_TRAP_VERSION;
    g_trap.kind = kind;
    g_trap.where = where;
    g_trap.addr = addr;
    g_trap.value = value;

    mi = trap_module_of(where);
    g_trap_mod = (mi < 0) ? -1 : (i64)mi;
    if (mi >= 0 && kind != X64_TRAP_KIND_BAD_ADDR) {
        u64 off = where - x64_mod_base[mi];
        if (off < x64_mod_size[mi]) {
            n = x64_mod_size[mi] - off;
            if (n > (u64)X64_TRAP_BYTES)
                n = (u64)X64_TRAP_BYTES;
        }
    }
    if (n != 0) {
        const unsigned char *p = (const unsigned char *)x64_addr((i64)where,
                                                                 (i64)n);
        for (i = 0; i < n; i++)
            g_trap.bytes[i] = p[i];
        g_trap.nbytes = n;
    }
    trap_set_symbol(where, mi);
}

/* docs/m3-design.md §1.2: the runtime half of the ABI probe. */
X64_ENTRY_API long long x64_runtime_abi(void)
{
    return (long long)X64_ABI_VERSION;
}

/* docs/m3-design.md §6.2: host pointer to the frozen record, not a guest
 * address. JS reads it through the exported linear memory. */
X64_ENTRY_API unsigned long long x64_last_trap(void)
{
    return (unsigned long long)(unsigned long)(void *)&g_trap;
}

/* M3-2 as-built addition (docs/m3-design.md §6.2): the frozen record has no
 * module/offset fields, so these two scalars carry them beside it. Both are
 * meaningful only while the record's magic is set. */
X64_ENTRY_API long long x64_last_trap_module(void)
{
    return g_trap_mod;
}

X64_ENTRY_API unsigned long long x64_last_trap_offset(void)
{
    return g_trap_off;
}

/* ------------------------------------------------------------------------ *
 * Syscall implementations.
 * ------------------------------------------------------------------------ */

/* read(2) and write(2) share the same validation; fd is checked by the host
 * table (0/1/2 are the only open descriptors in M1). */
static i64 sys_read(i64 fd, i64 buf, i64 count)
{
    if (count < 0)
        return X64_EINVAL;
    if (count == 0)
        return 0;
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
#ifdef X64_SOFT_MMU
    /* read(2) stores into the guest buffer: a PROT_NONE or read-only page is
     * -EFAULT (the Linux answer for a user buffer the kernel cannot store),
     * not a fault, and the pointer below is resolved through the write path so
     * a COW page is copied before the host stores into it. */
    if (!x64_out_ok((u64)buf, (u64)count))
        return X64_EFAULT;
#else
    x64_check_range(buf, count);
    /* A read(2) writes the guest buffer: a PROT_NONE/PROT_READ page is
     * -EFAULT, the Linux answer for a user buffer the kernel cannot store. */
    if (!x64_perm_allows((u64)buf, (u64)count, 1))
        return X64_EFAULT;
#endif
#ifdef X64_LINUX_ABI
    /* The validated guest buffer becomes a linear-memory offset and the length
     * stays an i64, so the host sees exactly the guest's own count. */
    return __x64_linux_syscall(X64_NR_READ, fd,
                               linux_offset(x64_out_ptr(buf, count)), count,
                               0, 0, 0);
#else
    return __x64_host_fd_read((int)fd, x64_out_ptr(buf, count), (int)count);
#endif
}

static i64 sys_write(i64 fd, i64 buf, i64 count)
{
    if (count < 0)
        return X64_EINVAL;
    if (count == 0)
        return 0;
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    x64_check_range(buf, count);
    /* write(2) reads the guest buffer: a page without read permission is
     * -EFAULT rather than a host read of a protected page. */
    if (!x64_perm_allows((u64)buf, (u64)count, 0))
        return X64_EFAULT;
#ifdef X64_LINUX_ABI
    return __x64_linux_syscall(X64_NR_WRITE, fd,
                               linux_offset(x64_addr(buf, count)), count,
                               0, 0, 0);
#else
    return __x64_host_fd_write((int)fd, x64_addr(buf, count), (int)count);
#endif
}

/* writev(2): each iovec is 16 bytes { u64 base, u64 len } in guest memory.
 * A zero-length entry is skipped without translating its base, like Linux.
 * The count cap keeps `count * 16` from overflowing and matches IOV_MAX. */
#define X64_MAX_IOVECS 1024

static i64 sys_writev(i64 fd, i64 iov, i64 count)
{
    const unsigned char *entries;
    i64 total = 0;
    i64 i;

    if (count < 0 || count > X64_MAX_IOVECS)
        return X64_EINVAL;
    if (count == 0)
        return 0;
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    x64_check_range(iov, count * X64_IOVEC_SIZE);
    if (!x64_perm_allows((u64)iov, (u64)count * X64_IOVEC_SIZE, 0))
        return X64_EFAULT;
    entries = (const unsigned char *)x64_addr(iov, count * X64_IOVEC_SIZE);
    for (i = 0; i < count; i++) {
        u64 base = load_u64_le(entries + i * X64_IOVEC_SIZE);
        u64 len = load_u64_le(entries + i * X64_IOVEC_SIZE + 8);
        int written;
        if (len == 0)
            continue;
        x64_check_range((i64)base, (i64)len);
        if (!x64_perm_allows(base, len, 0))
            return total > 0 ? total : X64_EFAULT;
#ifdef X64_LINUX_ABI
        /* writev stays assembled here, one write per iovec, instead of
         * forwarding number 20: the iovec array is guest memory in the guest's
         * address space, so a host cannot re-walk it without the address
         * model. The guest still observes a single writev and its byte count. */
        written = (int)__x64_linux_syscall(
            X64_NR_WRITE, fd, linux_offset(x64_addr((i64)base, (i64)len)),
            (i64)len, 0, 0, 0);
#else
        written = __x64_host_fd_write((int)fd, x64_addr((i64)base, (i64)len),
                                      (int)len);
#endif
        if (written < 0)
            return total > 0 ? total : (i64)written;
        total += written;
        if ((u64)written < len)
            break; /* short write: report the bytes already accepted */
    }
    return total;
}

static i64 sys_close(i64 fd)
{
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
#ifdef X64_LINUX_ABI
    return __x64_linux_syscall(X64_NR_CLOSE, fd, 0, 0, 0, 0, 0);
#elif defined(X64_ENABLE_NET)
    /* Socket descriptors live in the same host descriptor table as files; the
     * net close entry point is the SYS.CLOSE wrapper, so one call covers both
     * kinds and the eight-import contract is actually exercised. */
    return __x64_host_net_close((int)fd);
#else
    return __x64_host_fd_close((int)fd);
#endif
}

/* brk(2): the break starts at x64_heap_base and may move anywhere inside
 * [heap_base, heap_base + heap_size]. Outside that range Linux does not
 * report an error: it returns the old break unchanged. */
#if defined(X64_SOFT_MMU) && defined(X64_ENABLE_FORK)
/* X4d: one instance hosts every process, so process-private runtime state is
 * indexed by the software-MMU pid. Slots are never reused; execve gives the
 * new image a fresh MMU pid, which resets its break and mapping table. */
#define X64_PROC_SLOTS 32
static u32 x64_proc_slot(void)
{
    return (u32)x64_mmu_current_pid() % (u32)X64_PROC_SLOTS;
}
static u64 g_break_by_slot[X64_PROC_SLOTS];
static int g_break_ready_by_slot[X64_PROC_SLOTS];
#define X64_BREAK g_break_by_slot[x64_proc_slot()]
#define X64_BREAK_READY g_break_ready_by_slot[x64_proc_slot()]
#else
static u64 g_break;
static int g_break_ready;
#define X64_BREAK g_break
#define X64_BREAK_READY g_break_ready
#endif

static i64 sys_brk(i64 new_break)
{
    u64 base = x64_heap_base;
    u64 size = x64_heap_size;

    if (!X64_BREAK_READY) {
        X64_BREAK = base;
        X64_BREAK_READY = 1;
    }
    if ((u64)new_break < base || (u64)new_break - base > size)
        return (i64)X64_BREAK;
    X64_BREAK = (u64)new_break;
    return (i64)X64_BREAK;
}

/* mmap(2): anonymous private mappings only, inside [mmap_base,
 * mmap_base + mmap_size). The hint is ignored: the sandbox owns the layout.
 * A fixed table records the live mappings so munmap can release them, and a
 * released range goes back into the free list the next mmap allocates from --
 * Linux hands address space out again after munmap, and a guest whose
 * allocator trims (uya's heap munmaps whole regions) is entitled to the same
 * answer. Without the reuse the window is a one-way counter: the guest burns
 * 16 MiB of address space it never held at once and then gets -ENOMEM from
 * malloc with a heap that is all but empty (docs/wasm.md). */
#define X64_PAGE_SIZE   4096ULL
#define X64_MAP_PRIVATE 0x02ULL
#define X64_MAP_ANON    0x20ULL
#define X64_PROT_MASK   0x7ULL
#define X64_MAX_MAPS    1024

#if defined(X64_SOFT_MMU) && defined(X64_ENABLE_FORK)
static u64 g_mmap_used_by_slot[X64_PROC_SLOTS];
static int g_mmap_ready_by_slot[X64_PROC_SLOTS];
static u64 g_map_addr_by_slot[X64_PROC_SLOTS][X64_MAX_MAPS];
static u64 g_map_len_by_slot[X64_PROC_SLOTS][X64_MAX_MAPS];
static u64 g_map_prot_by_slot[X64_PROC_SLOTS][X64_MAX_MAPS];
#define X64_MMAP_USED g_mmap_used_by_slot[x64_proc_slot()]
#define X64_MMAP_READY g_mmap_ready_by_slot[x64_proc_slot()]
#define X64_MAP_ADDR g_map_addr_by_slot[x64_proc_slot()]
#define X64_MAP_LEN g_map_len_by_slot[x64_proc_slot()]
#define X64_MAP_PROT g_map_prot_by_slot[x64_proc_slot()]
#else
static u64 g_mmap_used;
static int g_mmap_ready;
static u64 g_map_addr[X64_MAX_MAPS];
static u64 g_map_len[X64_MAX_MAPS];
static u64 g_map_prot[X64_MAX_MAPS];
#define X64_MMAP_USED g_mmap_used
#define X64_MMAP_READY g_mmap_ready
#define X64_MAP_ADDR g_map_addr
#define X64_MAP_LEN g_map_len
#define X64_MAP_PROT g_map_prot
#endif

#ifndef X64_SOFT_MMU
/* Released mmap-window ranges, kept address-ordered and coalesced so sys_mmap
 * can allocate from them again. This is the whole difference between "the
 * window is a high-water mark of everything ever mapped" and "the window is
 * the live address space", and it is what a trimming allocator depends on.
 *
 * Why not in the soft-MMU build: there the window is 128 MiB and the frames
 * behind a range come from x64_mmu_map's page table, so a reuse contract
 * would have to be argued against that allocator too. This list exists for
 * the native window (16 MiB), which is the one a real allocator exhausts. */
#define X64_MMAP_HOLES 64
typedef struct X64MmapHole {
    u64 addr;
    u64 len;
} X64MmapHole;

static X64MmapHole g_mmap_holes[X64_MMAP_HOLES];
static u32 g_mmap_hole_count;

/* Record [addr, addr+len) as free again. Neighbours are merged, so a
 * trim/remap loop keeps one hole instead of growing the list; when the table
 * is full the range is simply not recorded, which is the old bump behaviour
 * (the space stays burned) and never a new failure mode. */
static void x64_mmap_hole_add(u64 addr, u64 len)
{
    u32 i;

    if (len == 0)
        return;
    for (i = 0; i < g_mmap_hole_count; i++) {
        X64MmapHole *h = &g_mmap_holes[i];

        if (h->addr == addr + len) { /* free range right above this hole */
            h->addr = addr;
            h->len += len;
            if (i > 0
                && g_mmap_holes[i - 1].addr + g_mmap_holes[i - 1].len
                       == h->addr) {
                /* the merge closed the gap to the hole below: fold us in */
                g_mmap_holes[i - 1].len += h->len;
                g_mmap_hole_count--;
                for (; i < g_mmap_hole_count; i++)
                    g_mmap_holes[i] = g_mmap_holes[i + 1];
            }
            return;
        }
        if (addr == h->addr + h->len) { /* free range right below this hole */
            h->len += len;
            if (i + 1 < g_mmap_hole_count
                && h->addr + h->len == g_mmap_holes[i + 1].addr) {
                /* the merge closed the gap to the hole above: fold it in */
                h->len += g_mmap_holes[i + 1].len;
                g_mmap_hole_count--;
                for (i = i + 1; i < g_mmap_hole_count; i++)
                    g_mmap_holes[i] = g_mmap_holes[i + 1];
            }
            return;
        }
    }
    if (g_mmap_hole_count >= X64_MMAP_HOLES)
        return;
    i = g_mmap_hole_count;
    while (i > 0 && g_mmap_holes[i - 1].addr > addr) {
        g_mmap_holes[i] = g_mmap_holes[i - 1];
        i--;
    }
    g_mmap_holes[i].addr = addr;
    g_mmap_holes[i].len = len;
    g_mmap_hole_count++;
}

/* First hole that fits takes the request; 0 means "nothing free, bump". A
 * reused range is never handed out twice: the hole is advanced or dropped
 * before the address is returned. */
static u64 x64_mmap_hole_take(u64 len)
{
    u32 i;

    for (i = 0; i < g_mmap_hole_count; i++) {
        X64MmapHole *h = &g_mmap_holes[i];
        u64 base;

        if (h->len < len)
            continue;
        base = h->addr;
        h->addr += len;
        h->len -= len;
        if (h->len == 0) {
            g_mmap_hole_count--;
            for (; i < g_mmap_hole_count; i++)
                g_mmap_holes[i] = g_mmap_holes[i + 1];
        }
        return base;
    }
    return 0;
}
#endif /* !X64_SOFT_MMU */

/* ---- software page permissions ------------------------------------------
 *
 * This model has no MMU: the guest windows are host buffers, so mprotect has
 * to be a software state machine. Every guest load/store is lowered to a
 * call to @x64_addr/@x64_store_addr; the lowering emits a second call to
 * __x64_perm_read/__x64_perm_write right after it, and those two hooks
 * consult this table before the access reaches the host pointer. A page with
 * no entry takes its window default: read|write for image/modules/stack/heap/
 * rt, the mmap prot for a live anonymous mapping, and PROT_NONE for an
 * address inside the mmap window that no live mapping covers.
 *
 * The table is sparse and page-granular: mprotect inserts one entry per
 * changed page, and munmap deletes the entries of the range it releases.
 * Execute permission is accepted (the syscall ABI has it) but not enforced:
 * lifted code never fetches instructions from guest bytes, so there is no
 * instruction-fetch path to gate. An mprotect that would need more slots than
 * the fixed table has returns -ENOMEM instead of silently dropping pages.
 */
#define X64_PERM_READ   0x1
#define X64_PERM_WRITE  0x2
#define X64_PAGE_SHIFT  12
#define X64_PAGE_MASK   (X64_PAGE_SIZE - 1)
#define X64_PAGE_PERM_SLOTS 8192 /* power of two: 50% load for the 4096-page mmap window */

typedef struct X64PagePerm {
    u64 page;  /* page-aligned guest address */
    u8 prot;   /* X64_PERM_READ | X64_PERM_WRITE */
    u8 state;  /* 0 empty, 1 used, 2 tombstone */
} X64PagePerm;

static X64PagePerm g_page_perm[X64_PAGE_PERM_SLOTS];
static u32 g_page_perm_used;
/* Zero until an mmap/mprotect makes page state non-default; lets programs that
 * never touch either skip the table lookup with one predictable branch.
 * Exported (non-static) since sub-030: the --win-fast inline perm probe reads
 * it to skip the __x64_perm_read/__x64_perm_write call entirely while no
 * mmap/mprotect has made any page non-default -- exactly the runtime's own
 * first test in x64_perm_allows. Writers are sys_mmap/sys_munmap/
 * x64_page_set_range below; readers only test zero/non-zero. */
int g_prot_any;

static u8 x64_prot_to_perm(u64 prot)
{
    if ((prot & 0x2ULL) != 0) /* PROT_WRITE implies read on x86-64 */
        return X64_PERM_READ | X64_PERM_WRITE;
    if ((prot & 0x1ULL) != 0)
        return X64_PERM_READ;
    return 0;
}

static u32 x64_page_hash(u64 page)
{
    u64 h = page >> X64_PAGE_SHIFT;
    return (u32)((h * 2654435761ULL) & (X64_PAGE_PERM_SLOTS - 1));
}

static X64PagePerm *x64_page_find(u64 page)
{
    u32 h = x64_page_hash(page);
    u32 i;
    for (i = 0; i < X64_PAGE_PERM_SLOTS; i++) {
        X64PagePerm *e = &g_page_perm[(h + i) & (X64_PAGE_PERM_SLOTS - 1)];
        if (e->state == 0)
            return 0;
        if (e->state == 1 && e->page == page)
            return e;
    }
    return 0;
}

static X64PagePerm *x64_page_slot(u64 page)
{
    u32 h = x64_page_hash(page);
    X64PagePerm *tomb = 0;
    u32 i;
    for (i = 0; i < X64_PAGE_PERM_SLOTS; i++) {
        X64PagePerm *e = &g_page_perm[(h + i) & (X64_PAGE_PERM_SLOTS - 1)];
        if (e->state == 0)
            return tomb != 0 ? tomb : e;
        if (e->state == 2) {
            if (tomb == 0)
                tomb = e;
            continue;
        }
        if (e->page == page)
            return e;
    }
    return tomb;
}

/* Permission lookup cache (sub-021): a small direct-mapped TLB in front
 * of the sparse hash table below.
 *
 * The hash table (g_page_perm, open addressing) answers "which pages are
 * protected" exactly, but every guest load/store pays a hash probe even
 * when the answer is the window default RW -- and after the startup
 * RELRO mprotects set g_prot_any, that probe runs on all ~258k perm call
 * sites in a generated tree. A 65536-entry direct-mapped cache of recent
 * answers makes the common case two loads and a compare:
 *
 *   slot = ((page >> 12) ^ (page >> 22)) & 65535   (page-number low bits)
 *   hit  <=> slot.gen == g_tlb_gen && slot.page == page
 *
 * Soundness: the cache is exact, not approximate. A slot is only filled
 * with the slow path's answer for that page (hash entry prot, or the RW
 * window default on a hash miss), and the only writers that can change a
 * page's answer -- x64_page_put (mprotect insert) and x64_page_del
 * (mprotect undo / munmap / mmap reuse) -- rewrite the page's home slot
 * in the same call. A page can only ever occupy its home slot, so no
 * stale answer can survive a permission change. The generation number
 * keeps the zero-initialised cache cold (gen 0 never matches the live
 * generation 1), so a fresh process needs no TLB flush.
 *
 * sub-027: 4096 -> 65536 entries (16 B/entry = 1 MiB static). The /proc-scan
 * idle working set touches many megabytes of heap/stack/file buffers, so a
 * 4096-entry direct map thrashes (sub-026: x64_perm_allows ~31% of tick).
 * The two permanent windows span 4 MiB heap + 8 MiB stack + image/rt/TLS --
 * under 65536 pages in total -- so with this size distinct permanent pages
 * collide only through the xor fold, and the common scan reuses slots
 * instead of evicting them. Soundness is unchanged: the entry count only
 * widens the mask, every writer still rewrites the page's (new) home slot
 * in the same call, and a miss still refills from the exact hash answer. */
#define X64_TLB_ENTRIES 65536U
#define X64_TLB_MASK (X64_TLB_ENTRIES - 1U)

/* Frozen 16-byte layout, probed field-by-field by the --win-fast inline
 * perm check in the lifted slices (src/x64/machine.c6): page at byte 0,
 * gen at byte 8, prot at byte 12. Do not reorder, resize or repack without
 * changing the emitter's slot arithmetic in the same commit. */
typedef struct X64PermTlb {
    u64 page;   /* page-aligned guest address */
    u32 gen;    /* fill generation; 0 = cold */
    u8 prot;    /* X64_PERM_READ | X64_PERM_WRITE rows from the hash table */
    u8 pad[3];
} X64PermTlb;

/* sub-030 export: --win-fast slices probe this TLB inline, so the array and
 * its generation are extern symbols with the layout above, not TU-private.
 * The contract that makes an inline read exact:
 *   - the only writers of a slot are x64_page_put, x64_page_del and the
 *     refill tail of x64_page_perm_for, all in this file, and each rewrites
 *     the page's home slot (page, prot, gen) in the same call that changes
 *     the answer -- no stale slot can survive a permission change;
 *   - a slot is only ever filled with the slow path's answer for its page
 *     (hash-table prot, or the permanent-window RW default), and mmap-window
 *     pages are never filled (their bytes live in g_mmap_perm), so an inline
 *     probe that finds gen == g_tlb_gen && page == slot.page may trust prot,
 *     and every other outcome must fall back to __x64_perm_read/write;
 *   - the guest is single-threaded (CLONE_VM is -ENOSYS in sys_clone), so no
 *     writer can change a slot between an inline probe and the access it
 *     guards; no atomics are needed.
 * g_tlb_gen is part of the export for parity with the runtime check (cold
 * slots carry gen 0 and never match the live generation 1). */
X64PermTlb g_perm_tlb[X64_TLB_ENTRIES];
u32 g_tlb_gen = 1;

_Static_assert(sizeof(X64PermTlb) == 16,
               "the --win-fast perm TLB probe layout is frozen at 16 bytes");

static inline u32 x64_tlb_slot(u64 page)
{
    return (u32)(((page >> X64_PAGE_SHIFT) ^ (page >> 22)) & X64_TLB_MASK);
}

/* The class of one page for the entry counters. Only called from the entry
 * writers, where a page is already known to be inside some window. */
static inline int x64_page_in_mmap_window(u64 page)
{
    return page >= x64_mmap_base && page - x64_mmap_base < x64_mmap_size;
}

/* Direct-indexed permission bytes for the mmap window (sub-021 fast path).
 *
 * The sparse hash table (g_page_perm, open addressing over page>>12) is the
 * right shape for the permanent windows, whose address range is large and
 * sparsely protected. It is the wrong shape for the mmap window: 16 MiB =
 * 4096 pages, and every guest access to a heap/stack/image page that misses
 * the hash still pays the 1024-slot linear map scan to learn the window
 * default. The window is small enough to index directly, so its permission
 * state lives in one byte per page:
 *
 *   0xFF  no entry: the page takes its window default (the live mapping's
 *         prot, or PROT_NONE when no live mapping covers the page);
 *   0/1/3 an override from mprotect, in X64_PERM_READ|X64_PERM_WRITE bits.
 *
 * Invariants (the only writers are x64_page_put/x64_page_del below):
 *   - sys_mmap writes the mapping's prot into every byte of the fresh
 *     range (no 0xFF survives inside a live mapping, so a stale override
 *     can never leak into a reused slot);
 *   - sys_munmap restores 0xFF over the released range;
 *   - x64_page_set_range writes want!=def overrides and restores 0xFF when
 *     want==def, exactly as it puts/deleted hash entries before;
 *   - the byte is meaningful only together with its page's live/dead
 *     state, which the map-slot table owns.
 * x64_page_perm_for consults the byte only for pages inside the mmap
 * window, so permanent-window pages -- the idle hot path -- never touch
 * this array at all.
 *
 * The array is sized for the largest window a layout can name
 * (MMAP_SIZE_NATIVE, 256 MiB = 65536 pages): the native C99 host gets that
 * window, and a window it could not index directly would silently fall back
 * to the hash + linear slot scan on every access. A smaller window (the
 * wasm32 layouts keep 16 MiB) simply uses a prefix -- x64_mmap_page_index
 * bounds the index by both x64_mmap_size and this array. */
#define X64_PERM_NO_ENTRY 0xFFU
#define X64_MMAP_PERM_PAGES (256U * 1024U * 1024U / 4096U)
static unsigned char g_mmap_perm[X64_MMAP_PERM_PAGES];

/* One live mapping slot's page count, for the bump-allocator walk in
 * x64_mmap_perm_seed. Indexed by X64_MAP_* slot. */
static u32 g_mmap_pages_by_slot[X64_MAX_MAPS];

/* Page index of a guest page inside the mmap window, or -1 outside it.
 * The window is at most MMAP_SIZE_NATIVE (65536 pages) by construction in
 * every layout the lifter emits; x64_mmap_size and the array bound are still
 * consulted so a hand-written module with a smaller window keeps its tail out
 * of bounds. */
static inline int x64_mmap_page_index(u64 page)
{
    u64 off;

    if (page < x64_mmap_base)
        return -1;
    off = page - x64_mmap_base;
    if (off >= x64_mmap_size)
        return -1;
    off >>= X64_PAGE_SHIFT;
    if (off >= sizeof(g_mmap_perm))
        return -1;
    return (int)off;
}

static int x64_page_put(u64 page, u8 prot)
{
    X64PagePerm *e = x64_page_slot(page);
    int idx;

    if (e == 0)
        return -1;
    if (e->state != 1) {
        e->state = 1;
        e->page = page;
        g_page_perm_used++;
    }
    e->prot = prot;
    idx = x64_mmap_page_index(page);
    if (idx >= 0)
        g_mmap_perm[idx] = prot;
    else {
        /* Permanent-window page: keep its TLB home slot in step so the
         * next lookup hits the new answer, never a stale one. */
        X64PermTlb *t = &g_perm_tlb[x64_tlb_slot(page)];

        t->page = page;
        t->prot = prot;
        t->gen = g_tlb_gen;
    }
    return 0;
}

static void x64_page_del(u64 page)
{
    X64PagePerm *e = x64_page_find(page);
    int idx;

    if (e == 0)
        return;
    e->state = 2;
    g_page_perm_used--;
    idx = x64_mmap_page_index(page);
    if (idx >= 0)
        g_mmap_perm[idx] = X64_PERM_NO_ENTRY;
    else {
        /* The page falls back to its permanent-window default RW; keep
         * the home slot in step so the next lookup is a hit, not a miss. */
        X64PermTlb *t = &g_perm_tlb[x64_tlb_slot(page)];

        t->page = page;
        t->prot = X64_PERM_READ | X64_PERM_WRITE;
        t->gen = g_tlb_gen;
    }
}

/* Whole [addr, addr+len) inside one window. len == 0 never reaches here. */
static int x64_range_in_window(u64 addr, u64 len, u64 base, u64 size)
{
    if (size == 0 || addr < base || len > size)
        return 0;
    return addr - base <= size - len;
}

static inline int x64_map_slot_for(u64 addr, u64 len)
{
    int i;
    for (i = 0; i < X64_MAX_MAPS; i++) {
        if (X64_MAP_LEN[i] != 0
            && x64_range_in_window(addr, len, X64_MAP_ADDR[i], X64_MAP_LEN[i]))
            return i;
    }
    return -1;
}

/* Is [addr, addr+len) a range the model can actually protect? Module images,
 * stack, heap and rt are permanent windows; the mmap window is only
 * protectable where a live mapping covers the whole range (the same
 * whole-mapping rule munmap follows). */
static int x64_perm_range_known(u64 addr, u64 len)
{
    int i;
    if (x64_range_in_window(addr, len, x64_image_base, x64_image_size))
        return 1;
    if (&x64_mod_count != 0 && x64_mod_count <= X64_MODULE_MAX) {
        for (i = 0; i < (int)x64_mod_count; i++)
            if (x64_range_in_window(addr, len, x64_mod_base[i], x64_mod_size[i]))
                return 1;
    }
    if (x64_range_in_window(addr, len, x64_stack_base, x64_stack_size))
        return 1;
    if (x64_range_in_window(addr, len, x64_heap_base, x64_heap_size))
        return 1;
    if (&x64_rt_base != 0 && x64_rt_size != 0) {
        if (x64_range_in_window(addr, len, x64_rt_base, x64_rt_size))
            return 1;
    } else if (x64_range_in_window(addr, len, X64_RT_BASE, 65536ULL)) {
        return 1;
    }
    if (addr >= x64_mmap_base && addr - x64_mmap_base < x64_mmap_size)
        return x64_map_slot_for(addr, len) >= 0;
    return 0;
}

static u8 x64_page_perm_for(u64 page)
{
    X64PagePerm *e;
    int slot;

    if (x64_page_in_mmap_window(page)) {
        int idx = x64_mmap_page_index(page);

        /* The direct byte is authoritative for its page: sys_mmap seeds it
         * with the mapping prot, mprotect overrides it, munmap restores
         * X64_PERM_NO_ENTRY. 0xFF therefore means "fall through to the
         * map-slot default below", which is the pre-existing answer for a
         * page with no entry. */
        if (idx >= 0 && g_mmap_perm[idx] != X64_PERM_NO_ENTRY)
            return g_mmap_perm[idx];
        e = x64_page_find(page);
        if (e != 0)
            return e->prot;
        slot = x64_map_slot_for(page, 1);
        if (slot >= 0)
            return x64_prot_to_perm(X64_MAP_PROT[slot]);
        return 0; /* inside the mmap window but not a live mapping */
    }
    /* Permanent-window page: the TLB home slot answers in two loads.
     * A miss refills from the exact hash lookup below (entry prot, or the
     * RW window default), so the cache can only ever hold answers the
     * slow path already gave. */
    {
        X64PermTlb *t = &g_perm_tlb[x64_tlb_slot(page)];

        if (t->gen == g_tlb_gen && t->page == page)
            return t->prot;
        e = x64_page_find(page);
        if (e != 0) {
            t->page = page;
            t->prot = e->prot;
            t->gen = g_tlb_gen;
            return e->prot;
        }
        t->page = page;
        t->prot = X64_PERM_READ | X64_PERM_WRITE;
        t->gen = g_tlb_gen;
        return X64_PERM_READ | X64_PERM_WRITE;
    }
}

static inline int x64_perm_allows(u64 addr, u64 width, int write)
{
    u64 page;
    u64 last;
#ifdef X64_SOFT_MMU
    /* With page tables the MMU is the authority: the window permission table
     * below is never populated in this build.  A page the guest may not touch
     * is -EFAULT for a syscall buffer, which is what every caller wants. */
    return (int)x64_mmu_probe_range(addr, width, write != 0 ? 1 : 0);
#endif
    if (width == 0 || !g_prot_any)
        return 1;
    /* Wild addresses are x64_addr's diagnostic, not this one. */
    if (addr > ~0ULL - (width - 1))
        return 1;
    page = addr & ~(u64)X64_PAGE_MASK;
    /* Single-page fast path: a TLB hit answers without the per-page loop.
     * Only permanent-window pages are ever filled (x64_page_put/del and
     * the tail of x64_page_perm_for), and a hit requires the exact page
     * key, so an mmap-window page can never hit here -- it falls through
     * to the direct-byte branch in x64_page_perm_for below. */
    if (page == ((addr + width - 1) & ~(u64)X64_PAGE_MASK)) {
        X64PermTlb *t = &g_perm_tlb[x64_tlb_slot(page)];

        if (t->gen == g_tlb_gen && t->page == page) {
            if (write)
                return (t->prot & X64_PERM_WRITE) != 0;
            return (t->prot & X64_PERM_READ) != 0;
        }
    }
    last = (addr + width - 1) & ~(u64)X64_PAGE_MASK;
    for (;;) {
        u8 prot = x64_page_perm_for(page);
        if (write) {
            if ((prot & X64_PERM_WRITE) == 0)
                return 0;
        } else if ((prot & X64_PERM_READ) == 0) {
            return 0;
        }
        if (page == last)
            break;
        page += X64_PAGE_SIZE;
    }
    return 1;
}

/* Set one mprotect range. The default is recomputed per page, so PROT_READ on
 * a default-RW page inserts one entry and PROT_READ|WRITE removes it again.
 * Capacity is checked before anything changes: a failed mprotect leaves the
 * previous permissions intact. */
static i64 x64_page_set_range(u64 addr, u64 len, u64 prot)
{
    u64 first = addr & ~(u64)X64_PAGE_MASK;
    u64 last = (addr + len - 1) & ~(u64)X64_PAGE_MASK;
    u64 page;
    u8 want = x64_prot_to_perm(prot);
    u32 need = 0;
    int changed = 0;

    for (page = first;; page += X64_PAGE_SIZE) {
        u8 def = X64_PERM_READ | X64_PERM_WRITE;
        int slot = x64_map_slot_for(page, 1);
        if (slot >= 0)
            def = x64_prot_to_perm(X64_MAP_PROT[slot]);
        if (x64_page_find(page) == 0 && want != def)
            need++;
        if (page == last)
            break;
    }
    if (g_page_perm_used + need > (u32)(X64_PAGE_PERM_SLOTS / 2))
        return X64_ENOMEM;

    for (page = first;; page += X64_PAGE_SIZE) {
        u8 def = X64_PERM_READ | X64_PERM_WRITE;
        int slot = x64_map_slot_for(page, 1);
        if (slot >= 0)
            def = x64_prot_to_perm(X64_MAP_PROT[slot]);
        if (want == def) {
            if (x64_page_find(page) != 0)
                changed = 1;
            x64_page_del(page);
        } else {
            changed = 1;
            if (x64_page_put(page, want) != 0)
                return X64_ENOMEM;
        }
        if (page == last)
            break;
    }
    if (changed)
        g_prot_any = 1;
    return 0;
}

static void x64_page_clear_range(u64 addr, u64 len)
{
    u64 first;
    u64 last;
    u64 page;
    if (len == 0)
        return;
    first = addr & ~(u64)X64_PAGE_MASK;
    last = (addr + len - 1) & ~(u64)X64_PAGE_MASK;
    for (page = first;; page += X64_PAGE_SIZE) {
        x64_page_del(page);
        if (page == last)
            break;
    }
}

/* The two hooks the lifter calls after every guest pointer translation. They
 * are void: a denied access is a guest fault, never a host pointer. */
X64_ENTRY_API void __x64_perm_read(i64 addr, i64 width)
{
    if (!x64_perm_allows((u64)addr, (u64)width, 0))
        __x64_prot_fault(addr, width, 0);
}

X64_ENTRY_API void __x64_perm_write(i64 addr, i64 width)
{
    if (!x64_perm_allows((u64)addr, (u64)width, 1))
        __x64_prot_fault(addr, width, 1);
}

static i64 sys_mmap(i64 hint, i64 len, i64 prot, i64 flags, i64 fd, i64 off)
{
    u64 rounded;
    u64 size;
    u64 used;
    u64 base;
    int slot = -1;
    int i;

    (void)hint; /* ignored; the sandbox chooses the address */
    if (len <= 0)
        return X64_EINVAL;
    if ((u64)prot & ~X64_PROT_MASK)
        return X64_EINVAL;
    if (((u64)flags & X64_MAP_ANON) == 0)
        return X64_ENODEV; /* file-backed mapping: no device behind it */
    if (((u64)flags & X64_MAP_PRIVATE) == 0)
        return X64_EINVAL;
    if ((u64)flags & ~(X64_MAP_PRIVATE | X64_MAP_ANON))
        return X64_EINVAL; /* MAP_FIXED, MAP_SHARED, ... are not modelled */
    if (fd != -1)
        return X64_EINVAL; /* anonymous memory has no file descriptor */
    if (off != 0)
        return X64_EINVAL;
    if ((u64)len > ~0ULL - (X64_PAGE_SIZE - 1))
        return X64_ENOMEM;
    rounded = ((u64)len + (X64_PAGE_SIZE - 1)) & ~(X64_PAGE_SIZE - 1);

    if (!X64_MMAP_READY) {
        X64_MMAP_USED = 0;
        X64_MMAP_READY = 1;
    }
    size = x64_mmap_size;
#ifdef X64_SOFT_MMU
    /* Item 3: the kind-3 window keeps its top page as an unmapped guard, so
     * the bump allocator stops one page early.  A mapping may never reach the
     * guard: the soft-MMU window ends at the guard page the window table
     * reserves, so an accounting overflow here would alias the next window
     * instead of faulting.  (The native C99 layout has the same rule with a
     * different neighbour: its window ends exactly at TLS_BASE.)
     * x64_mmu_mmap_limit() returns 0 for a module without a window table, and
     * the old full-window limit stays in force then. */
    {
        u64 limit = (u64)x64_mmu_mmap_limit();
        if (limit != 0 && limit < size)
            size = limit;
    }
#endif
    for (i = 0; i < X64_MAX_MAPS; i++) {
        if (X64_MAP_LEN[i] == 0) {
            slot = i;
            break;
        }
    }
    if (slot < 0)
        return X64_ENOMEM; /* mapping table exhausted */

    /* Address space released by munmap comes back before the bump pointer
     * moves: the window then holds the *live* address space instead of the
     * total ever mapped. The mapping-table slot is already reserved, so no
     * failure below can leave a hole consumed and unrecorded. */
    base = 0;
#ifndef X64_SOFT_MMU
    base = x64_mmap_hole_take(rounded);
    if (base != 0) {
        /* A fresh anonymous mapping reads as zeros, so a reused range has to
         * as well -- the guest cannot tell the two apart. */
        memset(x64_addr((i64)base, (i64)rounded), 0, (x64_size)rounded);
    }
#endif
    if (base == 0) {
        used = X64_MMAP_USED;
        if (used > size || rounded > size - used)
            return X64_ENOMEM;
        base = x64_mmap_base + used;
#ifdef X64_SOFT_MMU
        /* X2d: a live anonymous mapping owns real page-table entries. */
        if (x64_mmu_map((u32)x64_mmu_current_pid(), (u64)base, rounded,
                        (u32)((u64)prot & X64_PROT_MASK)) != 0)
            return X64_ENOMEM;
#endif
        X64_MMAP_USED = used + rounded;
    }
    X64_MAP_ADDR[slot] = base;
    X64_MAP_LEN[slot] = rounded;
    X64_MAP_PROT[slot] = (u64)prot & X64_PROT_MASK;
    /* Seed the direct perm bytes with this mapping's prot so later
     * accesses in the window answer from the byte alone. Every page of the
     * range is written here, so a range reused from the free list cannot
     * carry a stale mprotect override into its new life; seeding also
     * replaces the clear_range below for these bytes (hash tombstones may
     * still be dropped there). */
    {
        u64 first = base & ~(u64)X64_PAGE_MASK;
        u64 npages = rounded >> X64_PAGE_SHIFT;
        u64 pi;
        u8 perm = x64_prot_to_perm((u64)prot & X64_PROT_MASK);

        g_mmap_pages_by_slot[slot] = (u32)npages;
        for (pi = 0; pi < npages; pi++) {
            int idx = x64_mmap_page_index(first + (pi << X64_PAGE_SHIFT));

            if (idx >= 0)
                g_mmap_perm[idx] = perm;
        }
    }
    g_prot_any = 1;
    /* The mmap window needs the table even for a plain RW mapping: an address
     * in that window with no live mapping is PROT_NONE, so the lookup cannot
     * be skipped once any anonymous mapping exists. */
    /* Dropping any stale software permission entries keeps the invariant even
     * when a caller reuses a table slot or the range came from the free list
     * after a failed run. */
    x64_page_clear_range(base, rounded);
    return (i64)base;
}

/* munmap(2): whole mappings only. Freeing half a mapping is not modelled and
 * is reported as -EINVAL instead of silently splitting it. Releasing a
 * mapping also drops its software permission entries; the address range
 * returns to the mmap window's default (PROT_NONE, not a live mapping). */
static i64 sys_munmap(i64 addr, i64 len)
{
    int i;

    if (((u64)addr & (X64_PAGE_SIZE - 1)) != 0)
        return X64_EINVAL;
    if (len <= 0)
        return X64_EINVAL;
    for (i = 0; i < X64_MAX_MAPS; i++) {
        if (X64_MAP_LEN[i] != 0 && X64_MAP_ADDR[i] == (u64)addr) {
            if (X64_MAP_LEN[i] != (u64)len)
                return X64_EINVAL;
#ifdef X64_SOFT_MMU
            if (x64_mmu_unmap((u32)x64_mmu_current_pid(), (u64)addr,
                              (u64)len) != 0)
                return X64_EINVAL;
#endif
            X64_MAP_LEN[i] = 0;
            X64_MAP_PROT[i] = 0;
            {
                u64 npages = g_mmap_pages_by_slot[i];
                u64 pi;

                /* g_mmap_pages_by_slot was recorded at sys_mmap; fall back
                 * to the length argument when a tombstoned slot reused an
                 * address the counter never saw (the length form is always
                 * safe). */
                if (npages == 0)
                    npages = (u64)len >> X64_PAGE_SHIFT;
                for (pi = 0; pi < npages; pi++) {
                    int idx = x64_mmap_page_index(
                        (u64)addr + (pi << X64_PAGE_SHIFT));

                    if (idx >= 0)
                        g_mmap_perm[idx] = X64_PERM_NO_ENTRY;
                }
                g_mmap_pages_by_slot[i] = 0;
            }
            g_prot_any = 1;
            x64_page_clear_range((u64)addr, (u64)len);
#ifndef X64_SOFT_MMU
            /* The range is free address space again: a later mmap may take
             * it, which is what Linux does after munmap. */
            x64_mmap_hole_add((u64)addr, (u64)len);
#endif
            return 0;
        }
    }
    return X64_EINVAL;
}

/* mprotect(2): the software page-permission state machine. There is no MMU
 * and no host mprotect() call: the pages of a guest window are host bytes,
 * so protection is a page table in this file that @x64_addr/@x64_store_addr
 * consult through __x64_perm_read/__x64_perm_write.
 *
 * The contract:
 *   - addr must be 4 KiB aligned;
 *   - len == 0 is accepted without touching anything;
 *   - a negative length or an addr+len that wraps 64 bits is -EINVAL (the
 *     model's documented answer; Linux 6.12 reports -ENOMEM for such a range,
 *     which is why the native fixture substitutes this documented result for
 *     that one record);
 *   - only PROT_NONE/PROT_READ/PROT_WRITE/PROT_EXEC and the two growth bits
 *     are accepted; any other bit, including every bit above 32, is -EINVAL.
 *     PROT_SEM is deliberately not accepted: this model has no semaphores;
 *   - the range must lie inside one modelled window: a module image, stack,
 *     heap, rt, or one live anonymous mapping. An unmapped range is -ENOMEM
 *     (a whole mapping at a time, like munmap; no page splitting across two
 *     mappings in this model);
 *   - pages are updated atomically: a table-capacity failure is -ENOMEM and
 *     leaves the previous permissions unchanged.
 *
 * PROT_EXEC is accepted so normal RELRO/text callers do not fail, but it is
 * not enforced: lifted code is Wasm code and never fetches from guest bytes.
 * A read/write access to a PROT_NONE page, or a write to a PROT_READ page,
 * traps through __x64_prot_fault with a deterministic diagnostic. */
#define X64_MPROTECT_ALLOWED 0x03000007ULL /* READ|WRITE|EXEC|GROWSDOWN|GROWSUP */

static i64 sys_mprotect(i64 addr, i64 len, i64 prot)
{
    if (((u64)addr & (X64_PAGE_SIZE - 1)) != 0)
        return X64_EINVAL;
    if (len == 0)
        return 0;
    if (len < 0)
        return X64_EINVAL;
    if ((u64)len > ~0ULL - (u64)addr)
        return X64_EINVAL;
    if ((u64)prot & ~X64_MPROTECT_ALLOWED)
        return X64_EINVAL;
#ifdef X64_SOFT_MMU
    /* X2d: the page table is authoritative; an unmapped range is -ENOMEM. */
    if (x64_mmu_protect((u32)x64_mmu_current_pid(), (u64)addr, (u64)len,
                        (u32)((u64)prot & X64_PROT_MASK)) != 0)
        return X64_ENOMEM;
    return 0;
#else
    if (!x64_perm_range_known((u64)addr, (u64)len))
        return X64_ENOMEM;
    return x64_page_set_range((u64)addr, (u64)len, (u64)prot);
#endif
}

/* clock_gettime(2): the guest timespec is { i64 sec, i64 nsec } (16 bytes).
 * Hosts expose CLOCK_REALTIME (0) and CLOCK_MONOTONIC (1). */
static i64 sys_clock_gettime(i64 clk, i64 ts)
{
#ifdef X64_LINUX_ABI
    /* One 16-byte guest timespec, handed over as a single linear-memory offset
     * (not the two host pointers the default build passes): the host writes the
     * x86-64 layout { i64 tv_sec, i64 tv_nsec } into the shared memory itself,
     * so the guest sees the bytes the kernel would have produced. */
    x64_check_range(ts, X64_TIMESPEC_SIZE);
    if (!x64_out_ok((u64)ts, X64_TIMESPEC_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_CLOCK_GETTIME, clk,
                               linux_offset(x64_out_ptr(ts, X64_TIMESPEC_SIZE)),
                               0, 0, 0, 0);
#else
    int ret;

    x64_check_range(ts, X64_TIMESPEC_SIZE);
    if (!x64_out_ok((u64)ts, X64_TIMESPEC_SIZE))
        return X64_EFAULT;
    ret = __x64_host_clock_gettime((int)clk, x64_out_ptr(ts, 8),
                                   x64_out_ptr(ts + 8, 8));
    return ret < 0 ? (i64)ret : 0;
#endif
}

/* rdtsc: the monotonic guest counter of docs/semantics.md 2.14.
 *
 * This is deliberately *not* the host's time-stamp counter. The value is
 * CLOCK_MONOTONIC converted to nanoseconds and clamped against the previous
 * answer, so it is non-decreasing across calls even if the host's clock
 * service has a coarse or stepping granularity. Consequences, all documented
 * for the guest rather than hidden:
 *
 *   - the rate is 1 GHz by construction, not the host TSC frequency;
 *   - it is not serializing (nothing here orders surrounding guest loads and
 *     stores beyond the host call itself), and it is not the RDTSCP form;
 *   - a host that cannot answer the clock is a broken host service, reported
 *     like the runtime's other host-interface violations instead of returning
 *     a fabricated constant.
 *
 * The static previous value is per runtime instance (per wasm instance), which
 * matches the single-threaded guest model; it is not shared between guests.
 */
X64_ENTRY_API i64 __x64_rdtsc(void)
{
    static u64 last;
    i64 sec = 0;
    i64 nsec = 0;
    u64 now;

#ifdef X64_LINUX_ABI
    {
        /* Same one-import clock path as sys_clock_gettime(): a local 16-byte
         * timespec, handed over as its linear-memory offset (which is the
         * same pointer on a native build). */
        i64 ts[2] = {0, 0};

        if (__x64_linux_syscall(X64_NR_CLOCK_GETTIME, X64_CLOCK_MONOTONIC,
                                linux_offset(&ts[0]), 0, 0, 0, 0) != 0) {
            static const char msg[] =
                "x64lang: rdtsc: host clock_gettime failed\n";
            diag_write(msg, (int)(sizeof msg - 1));
            diag_exit(1);
            __builtin_trap();
        }
        sec = ts[0];
        nsec = ts[1];
    }
#else
    if (__x64_host_clock_gettime(X64_CLOCK_MONOTONIC, &sec, &nsec) != 0) {
        static const char msg[] = "x64lang: rdtsc: host clock_gettime failed\n";
        diag_write(msg, (int)(sizeof msg - 1));
        diag_exit(1);
        __builtin_trap();
    }
#endif
    now = (u64)sec * 1000000000ULL + (u64)nsec;
    if (now < last)
        now = last;
    last = now;
    return (i64)now;
}

/* arch_prctl(2): the FS/GS segment bases.
 *
 * These are the two segment registers x86-64 keeps useful, and they are how a
 * static glibc/musl program finds its thread pointer and its stack canary
 * (`mov %fs:0x28,%rax`). The base lives in the per-context %x64.state that the
 * lifted code passed in, so a future thread or fork with its own state gets its
 * own FS/GS pair; the runtime never keeps a "current state" of its own.
 *
 *   ARCH_SET_FS/ARCH_SET_GS  write the base; -EPERM at or above TASK_SIZE_MAX
 *   ARCH_GET_FS/ARCH_GET_GS  write the 8-byte base through `addr`; -EFAULT when
 *                            that pointer is not a valid guest range
 *   anything else            -EINVAL
 *
 * The GET result goes through x64_probe first because Linux answers an
 * unmapped user pointer with -EFAULT, while @x64_addr on an invalid guest
 * address traps by design (that is what a real guest access must do). */
static i64 sys_arch_prctl(void *st, i64 code, i64 addr)
{
    i64 which;

    switch (code) {
    case X64_ARCH_SET_FS:
    case X64_ARCH_SET_GS:
        if ((u64)addr >= X64_TASK_SIZE_MAX)
            return X64_EPERM;
        which = (code == X64_ARCH_SET_FS) ? 1 : 2;
        x64_state_set_seg_base(st, which, addr);
        return 0;
    case X64_ARCH_GET_FS:
    case X64_ARCH_GET_GS:
        if (x64_probe(addr, 8) == 0)
            return X64_EFAULT;
        if (!x64_out_ok((u64)addr, 8))
            return X64_EFAULT;
        which = (code == X64_ARCH_GET_FS) ? 1 : 2;
        store_u64_le((unsigned char *)x64_out_ptr(addr, 8),
                     (u64)x64_state_seg_base(st, which));
        return 0;
    default:
        return X64_EINVAL;
    }
}

/* ------------------------------------------------------------------------ *
 * Optional network syscalls (X64_ENABLE_NET).
 *
 * x86-64 numbers: socket=41, connect=42, sendto=44, recvfrom=45,
 * getsockopt=55.  There are no separate send/recv numbers on this ABI:
 * libc's send() is sendto(fd, buf, len, flags, NULL, 0) and recv() is
 * recvfrom(fd, buf, len, flags, NULL, NULL), so the null-address form of each
 * dispatches to the host's SEND/RECV entry points.
 *
 * All host calls below receive guest linear-memory offsets, exactly as the
 * pointer arguments arrived from the lifted code.  The host side owns the
 * socket table and copies payload/sockaddr bytes through the same wasm
 * Memory object; this runtime never re-implements socket state.
 * ------------------------------------------------------------------------ */
#if defined(X64_ENABLE_NET) && !defined(X64_LINUX_ABI)

#define X64_SOCKADDR_MAX 128

/* Non-trapping pointer gate.  @x64_addr traps on an invalid guest address
 * (that is what a real guest load/store must do), but a syscall answers a bad
 * user pointer with -EFAULT.  x64_probe is the same window test arch_prctl
 * uses; the accepted pointer is still translated by x64_addr so the actual
 * host access goes through the one range helper. */
static i64 net_ptr(i64 addr, i64 len)
{
    if (len == 0)
        return 0;
    if (addr == 0)
        return X64_EFAULT;
    if (x64_probe(addr, len) == 0)
        return X64_EFAULT;
    x64_check_range(addr, len);
    return 0;
}

static i64 sys_socket(i64 domain, i64 type, i64 protocol)
{
    if (domain < 0 || type < 0 || protocol < 0)
        return X64_EINVAL;
    return __x64_host_net_socket((int)domain, (int)type, (int)protocol);
}

static i64 sys_connect(i64 fd, i64 addr, i64 addrlen)
{
    i64 ret;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (addrlen < 2 || addrlen > X64_SOCKADDR_MAX)
        return X64_EINVAL;
    ret = net_ptr(addr, addrlen);
    if (ret != 0)
        return ret;
    return __x64_host_net_connect((int)fd, x64_addr(addr, addrlen),
                                  (int)addrlen);
}

/* sendto(44): also the ABI behind libc send() when addr/addrlen are zero. */
static i64 sys_sendto(i64 fd, i64 buf, i64 len, i64 flags, i64 addr, i64 addrlen)
{
    i64 ret;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (len < 0)
        return X64_EINVAL;
    if (len == 0)
        return 0;
    ret = net_ptr(buf, len);
    if (ret != 0)
        return ret;
    if (addr == 0) {
        if (addrlen != 0)
            return X64_EFAULT;
        return __x64_host_net_send((int)fd, x64_addr(buf, len), (int)len,
                                   (int)flags);
    }
    if (addrlen < 2 || addrlen > X64_SOCKADDR_MAX)
        return X64_EINVAL;
    ret = net_ptr(addr, addrlen);
    if (ret != 0)
        return ret;
    return __x64_host_net_sendto((int)fd, x64_addr(buf, len), (int)len,
                                 (int)flags, x64_addr(addr, addrlen),
                                 (int)addrlen);
}

/* recvfrom(45): the null-source form is libc recv().  A non-null source
 * address uses a runtime scratch sockaddr so the host's fixed 16-byte IPv4
 * write cannot overrun a caller that followed the kernel's 16-byte
 * sockaddr_in contract; the requested prefix is copied out afterwards. */
static i64 sys_recvfrom(i64 fd, i64 buf, i64 len, i64 flags, i64 addr,
                        i64 addrlenp)
{
    unsigned char sa[X64_SOCKADDR_MAX];
    u64 want;
    i64 ret;
    int i;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (len < 0)
        return X64_EINVAL;
    if (len == 0)
        return 0;
    ret = net_ptr(buf, len);
    if (ret != 0)
        return ret;
    if (addr == 0)
        return __x64_host_net_recv((int)fd, x64_addr(buf, len), (int)len,
                                   (int)flags);
    if (addrlenp == 0)
        return X64_EFAULT;
    ret = net_ptr(addrlenp, 4);
    if (ret != 0)
        return ret;
    want = load_u32_le((const unsigned char *)x64_addr(addrlenp, 4));
    if (want < 2 || want > X64_SOCKADDR_MAX)
        return X64_EINVAL;
    for (i = 0; i < (int)sizeof(sa); i++)
        sa[i] = 0;
    {
        unsigned int got = (unsigned int)want;
        ret = __x64_host_net_recvfrom((int)fd, x64_addr(buf, len), (int)len,
                                      (int)flags, sa, &got);
        if (ret >= 0) {
            unsigned char *dst = (unsigned char *)x64_addr(addr, (i64)want);
            unsigned int n = got;
            if (n > (unsigned int)want)
                n = (unsigned int)want;
            for (i = 0; i < (int)n; i++)
                dst[i] = sa[i];
            store_u32_le((unsigned char *)x64_addr(addrlenp, 4), (u64)got);
        }
    }
    return ret;
}

/* getsockopt(55): the host shim implements SOL_SOCKET/SO_ERROR (1/4), which
 * is the option the agent and libc use to complete a non-blocking connect. */
static i64 sys_getsockopt(i64 fd, i64 level, i64 optname, i64 optval,
                          i64 optlenp)
{
    i64 ret;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (optval == 0 || optlenp == 0)
        return X64_EFAULT;
    ret = net_ptr(optval, 4);
    if (ret != 0)
        return ret;
    ret = net_ptr(optlenp, 4);
    if (ret != 0)
        return ret;
    return __x64_host_net_getsockopt((int)fd, (int)level, (int)optname,
                                     x64_addr(optval, 4), x64_addr(optlenp, 4));
}

#endif /* X64_ENABLE_NET */

/* ------------------------------------------------------------------------ *
 * Linux-ABI forward cases (X64_LINUX_ABI only).
 *
 * These numbers are implemented by the canonical c6os `linux.syscall` entry at
 * the pinned snapshot. Each pointer operand is checked against the guest's own
 * windows with x64_check_range() and translated with x64_addr() before it is
 * turned into a wasm linear-memory offset; a number that is not listed here or
 * in __x64_syscall() keeps the default -ENOSYS. There is deliberately no
 * generic catch-all: a raw x64 virtual address can fall inside the guest's
 * image window and would be misread as a linear offset by the host bridge.
 * ------------------------------------------------------------------------ */
#ifdef X64_LINUX_ABI

#define X64_PATH_MAX     4096
#define X64_STAT_SIZE    144
#define X64_STATFS_SIZE  120
#define X64_STATX_SIZE   256
#define X64_POLLFD_SIZE  8
#define X64_POLL_MAX     65536 /* the bridge scratch holds 512 KiB of pollfd */
#define X64_TERMIOS_SIZE 36
#define X64_WINSIZE_SIZE 8
#define X64_SOCKADDR_IN  16   /* sizeof(struct sockaddr_in) */
#define X64_SOCKADDR_MAX 128  /* kernel sockaddr_storage-ish ceiling */
#define X64_OPT_MAX      256  /* sockopt values are at most a timeval (16) */
#define X64_RLIMIT_SIZE  16   /* struct rlimit = two rlim_t */
#define X64_RUSAGE_SIZE  144  /* struct rusage, <sys/resource.h> on x86-64 */
#define X64_SIGACTION_SIZE 32 /* kernel_sigaction, x86-64 <asm/signal.h> */
#define X64_SIGSET_SIZE     8 /* one unsigned long of mask, _NSIG_WORDS==1 */
#define X64_AT_FDCWD     (-100) /* AT_FDCWD, <fcntl.h> */

/* Length of a NUL-terminated guest path. Each byte goes through x64_addr(),
 * so a string that runs off its guest window is the same diagnosed trap as a
 * guest load. */
static i64 sys_path_len(i64 addr)
{
    i64 n;

    if (addr == 0)
        return X64_EFAULT;
    for (n = 0; n < X64_PATH_MAX; n++) {
        const char *p = (const char *)x64_addr(addr + n, 1);
        if (p[0] == '\0')
            return n;
    }
    return X64_ENAMETOOLONG;
}

static i64 sys_open(i64 path, i64 flags, i64 mode)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return __x64_linux_syscall(X64_NR_OPEN,
                               linux_offset(x64_addr(path, n + 1)), flags,
                               mode, 0, 0, 0);
}

static i64 sys_openat(i64 dirfd, i64 path, i64 flags, i64 mode)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return __x64_linux_syscall(X64_NR_OPENAT, dirfd,
                               linux_offset(x64_addr(path, n + 1)), flags,
                               mode, 0, 0);
}

static i64 sys_fstat(i64 fd, i64 st)
{
    if (st == 0)
        return X64_EFAULT;
    x64_check_range(st, X64_STAT_SIZE);
    if (!x64_out_ok((u64)st, X64_STAT_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_FSTAT, fd,
                               linux_offset(x64_out_ptr(st, X64_STAT_SIZE)),
                               0, 0, 0, 0);
}

static i64 sys_stat_path(i64 nr, i64 path, i64 st)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    if (st == 0)
        return X64_EFAULT;
    x64_check_range(path, n + 1);
    x64_check_range(st, X64_STAT_SIZE);
    if (!x64_out_ok((u64)st, X64_STAT_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(nr, linux_offset(x64_addr(path, n + 1)),
                               linux_offset(x64_out_ptr(st, X64_STAT_SIZE)),
                               0, 0, 0, 0);
}

static i64 sys_newfstatat(i64 dirfd, i64 path, i64 st, i64 flags)
{
    i64 n;

    if (st == 0)
        return X64_EFAULT;
    x64_check_range(st, X64_STAT_SIZE);
    if (!x64_out_ok((u64)st, X64_STAT_SIZE))
        return X64_EFAULT;
    /* AT_EMPTY_PATH: newfstatat(fd, "", st, AT_EMPTY_PATH). */
    n = sys_path_len(path);
    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return __x64_linux_syscall(X64_NR_NEWFSTATAT, dirfd,
                               linux_offset(x64_addr(path, n + 1)),
                               linux_offset(x64_out_ptr(st, X64_STAT_SIZE)),
                               flags, 0, 0);
}

/* X4e path-mutation and metadata forwarding.  Every path operand is walked
 * byte by byte through x64_addr() by sys_path_len(), then the whole string
 * range is checked once; output structures go through x64_out_ptr()/
 * x64_out_ok() the same way stat/newfstatat does.  The host bridge therefore
 * only ever sees wasm linear-memory offsets. */
static i64 sys_path_offset(i64 path)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return linux_offset(x64_addr(path, n + 1));
}

static i64 sys_pread64(i64 fd, i64 buf, i64 count, i64 pos)
{
    if (count < 0)
        return X64_EINVAL;
    if (count == 0)
        return 0;
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    x64_check_range(buf, count);
    if (!x64_out_ok((u64)buf, (u64)count))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_PREAD64, fd,
                               linux_offset(x64_out_ptr(buf, count)), count,
                               pos, 0, 0);
}

static i64 sys_chdir(i64 path)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_CHDIR, p, 0, 0, 0, 0, 0);
}

static i64 sys_rename(i64 oldpath, i64 newpath)
{
    i64 from = sys_path_offset(oldpath);
    i64 to;

    if (from < 0)
        return from;
    to = sys_path_offset(newpath);
    if (to < 0)
        return to;
    return __x64_linux_syscall(X64_NR_RENAME, from, to, 0, 0, 0, 0);
}

static i64 sys_unlink(i64 path)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_UNLINK, p, 0, 0, 0, 0, 0);
}

static i64 sys_symlink(i64 target, i64 linkpath)
{
    i64 t = sys_path_offset(target);
    i64 l;

    if (t < 0)
        return t;
    l = sys_path_offset(linkpath);
    if (l < 0)
        return l;
    return __x64_linux_syscall(X64_NR_SYMLINK, t, l, 0, 0, 0, 0);
}

static i64 sys_chmod(i64 path, i64 mode)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_CHMOD, p, mode, 0, 0, 0, 0);
}

static i64 sys_statfs(i64 path, i64 buf)
{
    i64 p;
    i64 b;

    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, X64_STATFS_SIZE);
    if (!x64_out_ok((u64)buf, X64_STATFS_SIZE))
        return X64_EFAULT;
    p = sys_path_offset(path);
    if (p < 0)
        return p;
    b = linux_offset(x64_out_ptr(buf, X64_STATFS_SIZE));
    return __x64_linux_syscall(X64_NR_STATFS, p, b, 0, 0, 0, 0);
}

static i64 sys_fstatfs(i64 fd, i64 buf)
{
    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, X64_STATFS_SIZE);
    if (!x64_out_ok((u64)buf, X64_STATFS_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_FSTATFS, fd,
                               linux_offset(x64_out_ptr(buf, X64_STATFS_SIZE)),
                               0, 0, 0, 0);
}

static i64 sys_unlinkat(i64 dirfd, i64 path, i64 flags)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_UNLINKAT, dirfd, p, flags, 0, 0, 0);
}

static i64 sys_renameat(i64 olddirfd, i64 oldpath, i64 newdirfd, i64 newpath)
{
    i64 from = sys_path_offset(oldpath);
    i64 to;

    if (from < 0)
        return from;
    to = sys_path_offset(newpath);
    if (to < 0)
        return to;
    return __x64_linux_syscall(X64_NR_RENAMEAT, olddirfd, from, newdirfd, to,
                               0, 0);
}

static i64 sys_symlinkat(i64 target, i64 newdirfd, i64 linkpath)
{
    i64 t = sys_path_offset(target);
    i64 l;

    if (t < 0)
        return t;
    l = sys_path_offset(linkpath);
    if (l < 0)
        return l;
    return __x64_linux_syscall(X64_NR_SYMLINKAT, t, newdirfd, l, 0, 0, 0);
}

static i64 sys_fchmodat(i64 dirfd, i64 path, i64 mode, i64 flags)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_FCHMODAT, dirfd, p, mode, flags, 0, 0);
}

static i64 sys_renameat2(i64 olddirfd, i64 oldpath, i64 newdirfd, i64 newpath,
                         i64 flags)
{
    i64 from = sys_path_offset(oldpath);
    i64 to;

    if (from < 0)
        return from;
    to = sys_path_offset(newpath);
    if (to < 0)
        return to;
    return __x64_linux_syscall(X64_NR_RENAMEAT2, olddirfd, from, newdirfd, to,
                               flags, 0);
}

static i64 sys_statx(i64 dirfd, i64 path, i64 flags, i64 mask, i64 buf)
{
    i64 p;

    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, X64_STATX_SIZE);
    if (!x64_out_ok((u64)buf, X64_STATX_SIZE))
        return X64_EFAULT;
    p = sys_path_offset(path);
    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_STATX, dirfd, p, flags, mask,
                               linux_offset(x64_out_ptr(buf, X64_STATX_SIZE)),
                               0);
}

static i64 sys_access_path(i64 path, i64 mode)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return __x64_linux_syscall(X64_NR_ACCESS,
                               linux_offset(x64_addr(path, n + 1)), mode,
                               0, 0, 0, 0);
}

static i64 sys_getdents64(i64 fd, i64 dirp, i64 count)
{
    if (count < 0)
        return X64_EINVAL;
    if (dirp == 0)
        return X64_EFAULT;
    x64_check_range(dirp, count);
    if (!x64_out_ok((u64)dirp, (u64)count))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_GETDENTS64, fd,
                               linux_offset(x64_out_ptr(dirp, count)), count,
                               0, 0, 0);
}

static i64 sys_faccessat2(i64 dirfd, i64 path, i64 mode, i64 flags)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    x64_check_range(path, n + 1);
    return __x64_linux_syscall(X64_NR_FACCESSAT2, dirfd,
                               linux_offset(x64_addr(path, n + 1)), mode,
                               flags, 0, 0);
}

static i64 sys_poll(i64 fds, i64 nfds, i64 timeout)
{
    i64 bytes;

    if (nfds < 0 || nfds > X64_POLL_MAX)
        return X64_EINVAL;
    if (nfds == 0)
        return __x64_linux_syscall(X64_NR_POLL, 0, 0, timeout, 0, 0, 0);
    bytes = nfds * X64_POLLFD_SIZE;
    x64_check_range(fds, bytes);
    if (!x64_out_ok((u64)fds, (u64)bytes))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_POLL,
                               linux_offset(x64_out_ptr(fds, bytes)), nfds,
                               timeout, 0, 0, 0);
}

/* epoll_ctl(2): the 12-byte event is an *input* for ADD/MOD and is ignored by
 * DEL, exactly as the kernel treats it, so only the two writing-in opcodes
 * validate the buffer. The pointer crosses as a linear-memory offset the same
 * way poll's array does, which is what makes this row work in both pointer
 * backends (window and soft-MMU: x64_addr/x64_perm_allows branch on the same
 * macro the rest of the file does). */
static i64 sys_epoll_ctl(i64 epfd, i64 op, i64 fd, i64 event)
{
    if (op == X64_EPOLL_CTL_ADD || op == X64_EPOLL_CTL_MOD) {
        if (event == 0)
            return X64_EFAULT;
        x64_check_range(event, X64_EPOLL_EVENT_SIZE);
        if (!x64_perm_allows((u64)event, X64_EPOLL_EVENT_SIZE, 0))
            return X64_EFAULT;
        return __x64_linux_syscall(X64_NR_EPOLL_CTL, epfd, op, fd,
                                   linux_offset(x64_addr(event,
                                                         X64_EPOLL_EVENT_SIZE)),
                                   0, 0);
    }
    /* DEL (and an out-of-range op, which the host answers with -EINVAL): the
     * kernel never reads the event, so passing the raw argument would hand the
     * host a guest address it must not see. Zero it. */
    return __x64_linux_syscall(X64_NR_EPOLL_CTL, epfd, op, fd, 0, 0, 0);
}

/* epoll_wait(2): the array is an *out* buffer of maxevents packed events. A
 * non-positive count is -EINVAL before any range is computed, so the product
 * below can never be nonsense. The bound is the pollfd one: the bridge scratch
 * is the same buffer, and no agent asks for more than a handful. */
static i64 sys_epoll_wait(i64 epfd, i64 events, i64 maxevents, i64 timeout)
{
    i64 bytes;

    if (maxevents <= 0 || maxevents > X64_POLL_MAX)
        return X64_EINVAL;
    bytes = maxevents * X64_EPOLL_EVENT_SIZE;
    x64_check_range(events, bytes);
    if (!x64_out_ok((u64)events, (u64)bytes))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_EPOLL_WAIT, epfd,
                               linux_offset(x64_out_ptr(events, bytes)),
                               maxevents, timeout, 0, 0);
}

#define X64_FUTEX_CMD_MASK      (-388LL) /* ~(128|256): PRIVATE|CLOCK_REALTIME */
#define X64_FUTEX_BITSET_ANY    (-1LL)
#define X64_FUTEX_SIZE          4        /* the futex word is a 32-bit int */
#define X64_FUTEX_WAIT_BITSET   9
#define X64_FUTEX_WAKE_BITSET   10
#define X64_FUTEX_CLOCK_REALTIME 256

/* futex(2): uaddr (and uaddr2, for REQUEUE/CMP_REQUEUE/WAKE_OP) is a guest
 * pointer to a 32-bit word the KERNEL dereferences in place -- the word is
 * not copied in/out like a pollfd array, it is the synchronisation object
 * itself, so translating it to a scratch buffer would detach the guest's
 * word from the kernel's queue and every WAIT/WAKE pair would silently
 * miss.  The only faithful forwarding is to hand the kernel the very host
 * pointer x64_addr() resolves in the native_linux provider (a wasm linear
 * offset on c6os_wasm, same convention as every other arm), which is safe
 * there because the product shares one address space with the lifted code
 * and the guest window is identity-mapped host memory: the kernel reads
 * and writes the guest's own word, exactly as a native futex would.
 * Validation is copied from the nearest arms with a guest pointer the
 * guest itself owns: x64_probe() (window test, -> -EFAULT) +
 * x64_check_range() + x64_out_ok() write probe, then the same
 * linux_offset(x64_addr()) / linux_offset(x64_out_ptr()) translation --
 * uaddr through the write resolver because the kernel compares-and-sleeps
 * on it through the COW-safe path, uaddr2 the same way.  The timeout
 * timespec (4th argument, WAIT/WAIT_BITSET and the PI ops) is an input
 * buffer like epoll_ctl's event: probe + check + perm read; a bad
 * timespec the guest passes is -EINVAL from the kernel, and an
 * out-of-window one is -EFAULT here, not a trap.  The operand `op` is
 * forwarded raw (PRIVATE/CLOCK_REALTIME bits intact): the kernel answers
 * -EINVAL for a bad op with the kernel's own errno, never a local guess.
 * No CLONE_VM is involved: this product is single-threaded, and a WAIT
 * that matches simply sleeps until its timeout (-ETIMEDOUT), which is
 * what a single-threaded guest's lock-free queue observes natively. */
static i64 sys_futex(i64 uaddr, i64 op, i64 val, i64 timeout, i64 uaddr2,
                     i64 val3)
{
    i64 cmd = op & X64_FUTEX_CMD_MASK;
    i64 t = 0;
    i64 u2 = 0;
    i64 u;

    if (uaddr == 0)
        return X64_EFAULT;
    if (x64_probe(uaddr, X64_FUTEX_SIZE) == 0)
        return X64_EFAULT;
    x64_check_range(uaddr, X64_FUTEX_SIZE);
    if (!x64_out_ok((u64)uaddr, X64_FUTEX_SIZE))
        return X64_EFAULT;
    u = linux_offset(x64_out_ptr(uaddr, X64_FUTEX_SIZE));

    /* The timeout is read by the kernel for exactly the commands that
     * document it; for the others the 4th argument is a count/bitset and
     * is forwarded untouched (REQUEUE's nr_wake, PI ops' timeout slot is
     * the 4th argument too and reads a timespec -- a NULL there is the
     * kernel's own -EFAULT/-EINVAL answer either way). */
    if ((cmd == 0 /* FUTEX_WAIT */ || cmd == X64_FUTEX_WAIT_BITSET ||
         cmd == 6 /* FUTEX_LOCK_PI */ || cmd == 11 /* FUTEX_WAIT_REQUEUE_PI */ ||
         cmd == 13 /* FUTEX_LOCK_PI2 */) &&
        timeout != 0) {
        if (x64_probe(timeout, X64_TIMESPEC_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(timeout, X64_TIMESPEC_SIZE);
        if (!x64_perm_allows((u64)timeout, X64_TIMESPEC_SIZE, 0))
            return X64_EFAULT;
        t = linux_offset(x64_addr(timeout, X64_TIMESPEC_SIZE));
    } else {
        t = timeout;
    }

    /* uaddr2 is consulted only by REQUEUE-family commands; a NULL there
     * is passed through untouched so the kernel answers (REQUEUE accepts
     * NULL, CMP_REQUEUE does not).  A non-NULL one is translated like
     * uaddr: x64_out_ptr, because WAKE_OP stores through it. */
    if (uaddr2 != 0 &&
        (cmd == 3 /* FUTEX_REQUEUE */ || cmd == 4 /* FUTEX_CMP_REQUEUE */ ||
         cmd == 5 /* FUTEX_WAKE_OP */)) {
        if (x64_probe(uaddr2, X64_FUTEX_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(uaddr2, X64_FUTEX_SIZE);
        if (!x64_out_ok((u64)uaddr2, X64_FUTEX_SIZE))
            return X64_EFAULT;
        u2 = linux_offset(x64_out_ptr(uaddr2, X64_FUTEX_SIZE));
    } else {
        u2 = uaddr2;
    }

    /* WAIT_BITSET with an empty bitset is the kernel's -EINVAL; it reads
     * val3, so a zero val3 forwards as-is and the kernel refuses it.
     * FUTEX_WAIT ignores val3 entirely.  No local fabrication. */
    return __x64_linux_syscall(X64_NR_FUTEX, u, op, val, t, u2, val3);
}

/* ppoll(2): BusyBox's read_key()/safe_poll() use ppoll, not poll, so the
 * interactive top key path needs it.  The timespec is an input, the pollfd
 * array is an in/out structure (translated like poll); sigmask is ignored
 * because the c6os ABI treats signal masks as a no-op. */
static i64 sys_ppoll(i64 fds, i64 nfds, i64 tsp, i64 sigmask)
{
    i64 bytes;
    i64 timeout = -1;

    (void)sigmask;
    if (nfds < 0 || nfds > X64_POLL_MAX)
        return X64_EINVAL;
    if (tsp != 0) {
        const i64 *tv;
        x64_check_range(tsp, X64_TIMESPEC_SIZE);
        tv = (const i64 *)x64_addr(tsp, X64_TIMESPEC_SIZE);
        if (tv[0] < 0 || tv[1] < 0 || tv[1] >= 1000000000LL)
            return X64_EINVAL;
        timeout = tv[0] * 1000 + tv[1] / 1000000;
        if ((tv[1] % 1000000) != 0)
            timeout += 1;
        if (timeout > 0x7fffffffLL)
            timeout = 0x7fffffffLL;
    }
    if (nfds == 0)
        return __x64_linux_syscall(X64_NR_PPOLL, 0, 0, timeout, 0, 0, 0);
    bytes = nfds * X64_POLLFD_SIZE;
    x64_check_range(fds, bytes);
    if (!x64_out_ok((u64)fds, (u64)bytes))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_PPOLL,
                               linux_offset(x64_out_ptr(fds, bytes)), nfds,
                               timeout, 0, 0, 0);
}

/* mkdirat(2): glibc's mkdir(3) issues this number on x86-64 — the path is
 * relative to AT_FDCWD — and openat-style callers pass a real dirfd, so both
 * forms have to reach the kernel as mkdirat with the dirfd intact.  The path is
 * validated by sys_path_offset() before any byte of it crosses the bridge. */
static i64 sys_mkdirat(i64 dirfd, i64 path, i64 mode)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_MKDIRAT, dirfd, p, mode, 0, 0, 0);
}

/* mkdir(2) is mkdirat(AT_FDCWD, path, mode); one implementation keeps the two
 * forms from drifting apart. */
static i64 sys_mkdir_path(i64 path, i64 mode)
{
    return sys_mkdirat((i64)X64_AT_FDCWD, path, mode);
}

/* getrandom(2): glibc's getentropy()/arc4random() and a program's own seed
 * fetch all end here.  The buffer is an output buffer, so a COW page is copied
 * before the kernel stores the bytes into it; the flags word crosses untouched
 * because an unknown flag is the kernel's -EINVAL. */
static i64 sys_getrandom(i64 buf, i64 buflen, i64 flags)
{
    if (buflen < 0)
        return X64_EINVAL;
    if (buflen == 0)
        return 0;
    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, buflen);
    if (!x64_out_ok((u64)buf, (u64)buflen))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_GETRANDOM,
                               linux_offset(x64_out_ptr(buf, buflen)), buflen,
                               flags, 0, 0, 0);
}

/* setrlimit(2)/prlimit64(2): the resource limits of the process the product
 * really is.  struct rlimit is two 64-bit words on x86-64, the same layout the
 * guest uses, so the call shape is the kernel's.  prlimit64's old-limit buffer
 * is an output buffer (COW-copied before the kernel stores into it); either
 * limit pointer may be NULL, exactly as the kernel allows.  A resource number
 * the kernel rejects is the kernel's -EINVAL, never a local guess. */
static i64 sys_setrlimit(i64 resource, i64 rlim)
{
    if (rlim == 0)
        return X64_EFAULT;
    x64_check_range(rlim, X64_RLIMIT_SIZE);
    return __x64_linux_syscall(X64_NR_SETRLIMIT, resource,
                               linux_offset(x64_addr(rlim, X64_RLIMIT_SIZE)),
                               0, 0, 0, 0);
}

static i64 sys_prlimit64(i64 pid, i64 resource, i64 newlim, i64 oldlim)
{
    i64 n = 0;
    i64 o = 0;

    if (newlim != 0) {
        x64_check_range(newlim, X64_RLIMIT_SIZE);
        n = linux_offset(x64_addr(newlim, X64_RLIMIT_SIZE));
    }
    if (oldlim != 0) {
        x64_check_range(oldlim, X64_RLIMIT_SIZE);
        if (!x64_out_ok((u64)oldlim, X64_RLIMIT_SIZE))
            return X64_EFAULT;
        o = linux_offset(x64_out_ptr(oldlim, X64_RLIMIT_SIZE));
    }
    return __x64_linux_syscall(X64_NR_PRLIMIT64, pid, resource, n, o, 0, 0);
}

/* ---- rt_sigaction(13) / rt_sigprocmask(14) -------------------------------
 *
 * The C99 uya-agent installs its SIGTERM/SIGINT handlers through glibc,
 * which issues rt_sigaction(13).  This block is the guest-visible contract:
 *
 *   - A runtime shadow table records, per signo, the disposition the guest
 *     last installed (handler/flags/restorer/mask, the 32-byte
 *     kernel_sigaction word for word).  oldact answers and act==NULL
 *     queries are synthesised from the shadow, so a host trampoline address
 *     installed in the kernel never leaks into guest memory, and a
 *     DFL/IGN disposition reads back with the exact flags/restorer/mask the
 *     guest stored (the kernel keeps them verbatim for DFL/IGN too).
 *   - SIG_DFL(0)/SIG_IGN(1) installs still forward to the kernel verbatim
 *     (kernel mirror), and a kernel error (SIGKILL/SIGSTOP installs, bad
 *     signum) leaves the shadow untouched.
 *   - A real guest handler (handler not in {0,1}) is NEVER handed to the
 *     host kernel: a guest VA inside a lifted window is not host code the
 *     kernel could jump to.  On the native_linux x86-64 provider the
 *     runtime instead installs a host trampoline for that signo whose
 *     whole job is to bump a volatile pending counter, and delivers the
 *     guest handler later, at the __x64_syscall boundary (see
 *     x64_deliver_pending below).  The host act deliberately omits
 *     SA_RESTART, so a blocked host call returns -EINTR and the boundary
 *     gets its chance; SA_RESTART in the guest flags is then honoured by
 *     re-issuing the interrupted call inside __x64_syscall.
 *   - On every other provider (wasm32) a real guest handler still returns
 *     -ENOSYS and installs nothing, exactly as before.
 *
 * Validation is local and mirrors the kernel: size must be 8 and signum
 * must be 1..64 (-EINVAL); SIGKILL/SIGSTOP with a real handler is -EINVAL;
 * an out-of-window act/oldact is -EFAULT (probed first, never trapped).
 *
 * Delivery model and documented deviations (docs/semantics.md, signals):
 *   - Timed at syscall boundaries only: a signal that lands while the guest
 *     spins in pure user code waits for the next __x64_syscall.  A TUI
 *     parked in poll/read is woken at once (the host call returns -EINTR).
 *   - The guest handler runs through __x64_call(handler, st) on the
 *     interrupted guest stack with rdi=signo; SA_SIGINFO handlers receive
 *     rsi=0, rdx=0 (no siginfo/ucontext is synthesised) -- a deviation the
 *     sigx handlers do not depend on (they read only the signo).
 *   - The same signo never re-enters: its pending bit is cleared before
 *     delivery and held active across the call; further arrivals stay
 *     pending and are delivered when the handler returns.  The guest
 *     sa_mask is not applied to the host during delivery (the host
 *     trampoline masks nothing beyond the kernel default); rt_sigprocmask
 *     still forwards to the host kernel, so guest blocking is real.
 *   - rt_sigreturn(15) has no arm: handlers return through the -1 stack
 *     sentinel __x64_call frames on, never through a guest restorer.
 */
#if X64_SIG_DELIVER
/* The lifted dispatcher (src/x64/lift/dispatch.c6), generated into every
 * product as void __x64_call(uint64_t target, uint8_t *st).  Weak so the
 * hand-written linux_abi_native test driver, which links this file against
 * stub state and no dispatcher, still links; delivery there is skipped
 * because the weak symbol resolves to NULL. */
extern void __x64_call(u64 target, void *st) __attribute__((weak));

/* %x64.state byte offsets consumed below (src/x64/lift.c6 owns the type;
 * verified against generated C): [16 x i64] GPRs at 0 (register order is
 * the x86-64 encoding order rax=0 rcx=1 rdx=2 rbx=3 rsp=4 rbp=5 rsi=6
 * rdi=7 r8..r15=8..15, src/x64/types.c6 enum Reg), RIP member 1 at 128,
 * RFLAGS member 2 at 136, RET_EXPECTED member 11 at 2368, whole state
 * 2448 bytes. */
#define X64_ST_SIZE        2448
#define X64_ST_GPR_RDX     16   /* GPR index 2 (rdx) * 8 */
#define X64_ST_GPR_RSP     32   /* GPR index 4 (rsp) * 8 */
#define X64_ST_GPR_RSI     48   /* GPR index 6 (rsi) * 8 */
#define X64_ST_GPR_RDI     56   /* GPR index 7 (rdi) * 8 */
#define X64_ST_RETEXP_OFF  2368
#define X64_RETEXP_SENTINEL 0xffffffffffffffffULL /* longjmp sentinel: machine.c6 */

static i64 x64_st_load(void *st, int off)
{
    i64 v;
    memcpy(&v, (const unsigned char *)st + off, 8);
    return v;
}

static void x64_st_store(void *st, int off, i64 v)
{
    memcpy((unsigned char *)st + off, &v, 8);
}
#endif /* X64_SIG_DELIVER */

/* SA_* bits and signals named by the shadow/delivery code. */
#define X64_SA_RESTART   0x10000000ULL
#define X64_SA_RESTORER  0x04000000ULL
#define X64_SIGKILL_N    9
#define X64_SIGSTOP_N    19

/* One shadow row: the guest kernel_sigaction words verbatim. */
typedef struct X64GuestSig {
    u64 handler;
    u64 flags;
    u64 restorer;
    u64 mask;
} X64GuestSig;

static X64GuestSig x64_guest_sig[65];
#if X64_SIG_DELIVER
/* Async-signal-safe pending evidence: the host trampoline only increments.
 * active[] is non-signal state used to keep the signo being delivered from
 * re-entering while its handler runs. */
static volatile unsigned int x64_sig_pending[65];
static volatile unsigned char x64_sig_active[65];

/* rt_sigreturn(15) restorer stub for host trampolines: the kernel requires
 * SA_RESTORER to point at a rt_sigreturn trampoline or delivery faults. */
__attribute__((naked)) static void x64_sig_restorer(void)
{
    __asm__ volatile ("mov $15, %rax\n\t"
                      "syscall\n\t");
}

/* The entire host-side handler: async-signal-safe by construction (one
 * volatile increment, no calls, no locks). */
static void x64_sig_tramp(int signo)
{
    if (signo > 0 && signo < 65)
        x64_sig_pending[signo]++;
}

/* Install the host trampoline for signo.  No SA_RESTART on purpose: the
 * interrupted host call must surface -EINTR at the __x64_syscall boundary.
 * Returns the raw kernel result (0 ok). */
static i64 x64_sig_install_host(int signo)
{
    u64 hact[4];

    hact[0] = (u64)(unsigned long)x64_sig_tramp;
    hact[1] = X64_SA_RESTORER;
    hact[2] = (u64)(unsigned long)x64_sig_restorer;
    hact[3] = 0;
    return __x64_linux_syscall(X64_NR_RT_SIGACTION, signo,
                               (i64)(long)hact, 0, X64_SIGSET_SIZE, 0, 0);
}

/* Deliver every pending guest-handled signal on this context, oldest first.
 * For each: clear pending, snapshot the whole %x64.state, push the -1
 * sentinel a guest ret accepts (machine.c6 RET_EXPECTED_LONGJMP), set
 * rdi=signo (rsi=rdx=0), call __x64_call, then restore the snapshot so the
 * interrupted guest resumes with its registers intact.  Signals arriving
 * during a handler stay pending and are picked up by the loop (a signo
 * already active is skipped, never re-entered).  Sets *any_restart when a
 * delivered disposition carried SA_RESTART.  All state lives on the C
 * stack, so a handler that blocks in its own syscall nests safely. */
static void x64_deliver_pending(void *st, int *any_restart)
{
    *any_restart = 0;
    if (__x64_call == 0)
        return; /* test-driver stub state: no dispatcher, nothing to run */
    for (;;) {
        int signo = 0;
        int s;

        for (s = 1; s < 65; s++) {
            if (x64_sig_pending[s] == 0 || x64_sig_active[s] != 0)
                continue;
            if (x64_guest_sig[s].handler > 1) {
                signo = s;
                break;
            }
            x64_sig_pending[s] = 0; /* no longer guest-handled: drop */
        }
        if (signo == 0)
            return;
        {
            X64GuestSig disp = x64_guest_sig[signo];
            unsigned char saved[X64_ST_SIZE];
            i64 rsp;
            i64 nrsp;
            unsigned char *cell;

            x64_sig_pending[signo] = 0; /* clear before delivery: no re-entry */
            x64_sig_active[signo] = 1;
            if ((disp.flags & X64_SA_RESTART) != 0)
                *any_restart = 1;
            memcpy(saved, st, X64_ST_SIZE);
            rsp = x64_st_load(st, X64_ST_GPR_RSP);
            nrsp = (rsp & ~7LL) - 8;
            if (x64_probe(nrsp, 8) == 0) {
                /* Nowhere legal to build the call frame: put the state
                 * back and stop delivering (the signal stays dropped,
                 * like a faulting handler frame on a real kernel). */
                memcpy(st, saved, X64_ST_SIZE);
                x64_sig_active[signo] = 0;
                return;
            }
            x64_check_range(nrsp, 8);
            cell = (unsigned char *)x64_addr(nrsp, 8);
            store_u64_le(cell, X64_RETEXP_SENTINEL);
            x64_st_store(st, X64_ST_GPR_RSP, nrsp);
            x64_st_store(st, X64_ST_RETEXP_OFF, (i64)X64_RETEXP_SENTINEL);
            x64_st_store(st, X64_ST_GPR_RDI, signo);
            x64_st_store(st, X64_ST_GPR_RSI, 0);
            x64_st_store(st, X64_ST_GPR_RDX, 0);
            __x64_call(disp.handler, st);
            /* A terminating handler (sigx_on_term) exits inside the call
             * and never reaches here; a returning handler has popped the
             * sentinel.  Restore the interrupted context wholesale. */
            memcpy(st, saved, X64_ST_SIZE);
            x64_sig_active[signo] = 0;
        }
    }
}
#endif /* X64_SIG_DELIVER */

/* Write one shadow row to a guest oldact buffer (already validated). */
static void x64_sig_write_oldact(i64 oldact, const X64GuestSig *row)
{
    unsigned char *o =
        (unsigned char *)x64_out_ptr(oldact, X64_SIGACTION_SIZE);

    store_u64_le(o + 0, row->handler);
    store_u64_le(o + 8, row->flags);
    store_u64_le(o + 16, row->restorer);
    store_u64_le(o + 24, row->mask);
}

static i64 sys_rt_sigaction(i64 signum, i64 act, i64 oldact, i64 size)
{
    X64GuestSig prev;
    X64GuestSig next;
    int have_act = 0;

    if (size != X64_SIGSET_SIZE)
        return X64_EINVAL;
    if (signum < 1 || signum > 64)
        return X64_EINVAL;
    if (act != 0) {
        const unsigned char *ap;

        if (x64_probe(act, X64_SIGACTION_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(act, X64_SIGACTION_SIZE);
        ap = (const unsigned char *)x64_addr(act, X64_SIGACTION_SIZE);
        next.handler = load_u64_le(ap + 0);
        next.flags = load_u64_le(ap + 8);
        next.restorer = load_u64_le(ap + 16);
        next.mask = load_u64_le(ap + 24);
        have_act = 1;
        if (next.handler > 1) {
#if X64_SIG_DELIVER
            int signo = (int)signum;
            i64 r;

            if (signo == X64_SIGKILL_N || signo == X64_SIGSTOP_N)
                return X64_EINVAL; /* the kernel answer, locally */
            prev = x64_guest_sig[signo];
            if (oldact != 0) {
                if (x64_probe(oldact, X64_SIGACTION_SIZE) == 0)
                    return X64_EFAULT;
                x64_check_range(oldact, X64_SIGACTION_SIZE);
                if (!x64_out_ok((u64)oldact, X64_SIGACTION_SIZE))
                    return X64_EFAULT;
            }
            r = x64_sig_install_host(signo);
            if (r < 0)
                return r;
            x64_guest_sig[signo] = next;
            if (oldact != 0)
                x64_sig_write_oldact(oldact, &prev);
            return 0;
#else
            return X64_ENOSYS; /* real guest handler: undeliverable here */
#endif
        }
    }
    if (oldact != 0) {
        if (x64_probe(oldact, X64_SIGACTION_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(oldact, X64_SIGACTION_SIZE);
        if (!x64_out_ok((u64)oldact, X64_SIGACTION_SIZE))
            return X64_EFAULT;
    }
    prev = x64_guest_sig[signum];
    if (have_act) {
        /* DFL/IGN: mirror to the kernel verbatim (it stores all four
         * fields and never jumps through a DFL/IGN restorer).  A kernel
         * error leaves the shadow untouched. */
        i64 a = linux_offset(x64_addr(act, X64_SIGACTION_SIZE));
        i64 r = __x64_linux_syscall(X64_NR_RT_SIGACTION, signum, a, 0,
                                    X64_SIGSET_SIZE, 0, 0);
        if (r < 0)
            return r;
        x64_guest_sig[signum] = next;
    }
    if (oldact != 0)
        x64_sig_write_oldact(oldact, &prev);
    return 0;
}

static i64 sys_rt_sigprocmask(i64 how, i64 set, i64 oldset, i64 size)
{
    i64 s = 0;
    i64 o = 0;

    if (size != X64_SIGSET_SIZE)
        return X64_EINVAL;
    if (set != 0) {
        if (x64_probe(set, X64_SIGSET_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(set, X64_SIGSET_SIZE);
        s = linux_offset(x64_addr(set, X64_SIGSET_SIZE));
    }
    if (oldset != 0) {
        if (x64_probe(oldset, X64_SIGSET_SIZE) == 0)
            return X64_EFAULT;
        x64_check_range(oldset, X64_SIGSET_SIZE);
        if (!x64_out_ok((u64)oldset, X64_SIGSET_SIZE))
            return X64_EFAULT;
        o = linux_offset(x64_out_ptr(oldset, X64_SIGSET_SIZE));
    }
    return __x64_linux_syscall(X64_NR_RT_SIGPROCMASK, how, s, o,
                               X64_SIGSET_SIZE, 0, 0);
}

/* fork(2)/clone(2)/clone3(2)/vfork(2) and wait4(2): the native product *is*
 * the process the guest thinks it is, so these are forwarded to the kernel
 * rather than refused.  A lazy store through the lifted `syscall` instruction
 * reaches this switch with --enable-fork off: without these arms every fork
 * was -ENOSYS and a program that forks a child (bwrap/git probes, helpers)
 * spun forever waiting for a pid that would never exist.  Only the fork
 * shape is forwarded: CLONE_VM/threads, namespaces and pidfds keep the
 * honest -ENOSYS of sys_clone3() below, because this address space is the
 * process's own and a thread would need a second one.  wait4's rusage is
 * forwarded too now, checked like every other out buffer. */
static i64 sys_wait4_fwd(i64 pid, i64 status, i64 options, i64 rusage)
{
    i64 st = 0;
    i64 ru = 0;

    if (status != 0) {
        x64_check_range(status, 4);
        if (!x64_out_ok((u64)status, 4))
            return X64_EFAULT;
        st = linux_offset(x64_out_ptr(status, 4));
    }
    if (rusage != 0) {
        x64_check_range(rusage, X64_RUSAGE_SIZE);
        if (!x64_out_ok((u64)rusage, X64_RUSAGE_SIZE))
            return X64_EFAULT;
        ru = linux_offset(x64_out_ptr(rusage, X64_RUSAGE_SIZE));
    }
    return __x64_linux_syscall(X64_NR_WAIT4, pid, st, options, ru, 0, 0);
}

/* execve(2): the argv/envp vectors live in guest memory, whose addresses are
 * not host addresses even on a native build (the guest windows are mapped
 * elsewhere), so the vectors are walked and rebuilt exactly as the
 * X64_ENABLE_FORK marshalling above does: each string is copied into the
 * static buffer and a vector of host pointers to the copies is handed to the
 * kernel.  Forwarding the guest vector address itself made the kernel read
 * the vector as host memory and answer -EFAULT with garbage argv.  A
 * successful execve never returns; a bad path comes back as the kernel's own
 * errno, and an over-long argument list is -E2BIG, as on Linux. */
#define X64_EXEC_FWD_BUF 32768
#define X64_EXEC_FWD_VEC 512
static unsigned char g_exec_fwd_buf[X64_EXEC_FWD_BUF];
static char *g_exec_fwd_argv[X64_EXEC_FWD_VEC + 1];
static char *g_exec_fwd_envp[X64_EXEC_FWD_VEC + 1];

static i64 exec_fwd_vec(i64 vec, char **out, u32 *used, i64 *count_out)
{
    i64 count = 0;

    if (vec == 0) {
        out[0] = (char *)0;
        *count_out = 0;
        return 0;
    }
    while (count < X64_EXEC_FWD_VEC) {
        i64 p;
        i64 n;
        const unsigned char *src;
        u32 i;

        x64_check_range(vec + count * 8, 8);
        p = (i64)load_u64_le((const unsigned char *)x64_addr(vec + count * 8, 8));
        if (p == 0)
            break;
        n = sys_path_len(p);
        if (n < 0)
            return n;
        x64_check_range(p, n + 1);
        if (*used > (u32)X64_EXEC_FWD_BUF - (u32)n - 1u)
            return X64_E2BIG;
        src = (const unsigned char *)x64_addr(p, n + 1);
        for (i = 0; i <= (u32)n; i++)
            g_exec_fwd_buf[*used + i] = src[i];
        out[count] = (char *)g_exec_fwd_buf + *used;
        *used += (u32)n + 1u;
        count++;
    }
    if (count == X64_EXEC_FWD_VEC)
        return X64_E2BIG;
    out[count] = (char *)0;
    *count_out = count;
    return 0;
}

static i64 sys_execve_fwd(i64 path, i64 argv, i64 envp)
{
    i64 p = sys_path_offset(path);
    u32 used = 0;
    i64 argc = 0;
    i64 envc = 0;
    i64 rc;

    if (p < 0)
        return p;
    rc = exec_fwd_vec(argv, g_exec_fwd_argv, &used, &argc);
    if (rc != 0)
        return rc;
    rc = exec_fwd_vec(envp, g_exec_fwd_envp, &used, &envc);
    if (rc != 0)
        return rc;
    (void)argc;
    (void)envc;
    return __x64_linux_syscall(X64_NR_EXECVE, p,
                               linux_offset(g_exec_fwd_argv),
                               linux_offset(g_exec_fwd_envp), 0, 0, 0);
}

/* utimensat(2)/futimens(3): path is NULL for futimens(fd, times). */
static i64 sys_utimensat(i64 dirfd, i64 path, i64 times, i64 flags)
{
    i64 p = 0;
    i64 t = 0;

    if (path != 0) {
        p = sys_path_offset(path);
        if (p < 0)
            return p;
    }
    if (times != 0) {
        x64_check_range(times, 2 * X64_TIMESPEC_SIZE);
        t = linux_offset(x64_addr(times, 2 * X64_TIMESPEC_SIZE));
    }
    return __x64_linux_syscall(X64_NR_UTIMENSAT, dirfd, p, t, flags, 0, 0);
}

/* ---- X4g: link / metadata / priority forwarding -------------------------
 * Every call below keeps the X4e contract: a path operand is walked byte by
 * byte through x64_addr() (sys_path_len), its whole range is checked once, and
 * only the resulting linear-memory offset reaches the host.  Output buffers
 * (readlink's target, uname's utsname) go through x64_out_ptr()/x64_out_ok()
 * so a COW page is copied before the host stores into it.  A number the host
 * does not answer comes back as the host's own -ENOSYS: this block never
 * fabricates a success. */
#define X64_UTS_SIZE      390   /* six 65-byte fields, <sys/utsname.h> */
#define X64_TIMEVAL_SIZE   16   /* { i64 tv_sec, i64 tv_usec } */
#define X64_TIMEVAL2_SIZE  32   /* struct timeval[2] (utimes/futimesat) */

/* readlink(89): the pre-readlinkat form BusyBox's ls/realpath/readlink use.
 * Same shape as readlinkat with AT_FDCWD, but the buffer is the second
 * argument. */
static i64 sys_readlink_path(i64 path, i64 buf, i64 bufsiz)
{
    i64 n = sys_path_len(path);

    if (n < 0)
        return n;
    if (bufsiz <= 0)
        return X64_EINVAL;
    x64_check_range(path, n + 1);
    x64_check_range(buf, bufsiz);
    if (buf == 0 || !x64_out_ok((u64)buf, (u64)bufsiz))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_READLINK,
                               linux_offset(x64_addr(path, n + 1)),
                               linux_offset(x64_out_ptr(buf, bufsiz)), bufsiz,
                               0, 0, 0);
}

/* uname(63): a 390-byte out structure the host fills. */
static i64 sys_uname_out(i64 uts)
{
    if (uts == 0)
        return X64_EFAULT;
    x64_check_range(uts, X64_UTS_SIZE);
    if (!x64_out_ok((u64)uts, X64_UTS_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_UNAME,
                               linux_offset(x64_out_ptr(uts, X64_UTS_SIZE)),
                               0, 0, 0, 0, 0);
}

/* link(86)/linkat(265): two path operands in one call. */
static i64 sys_link_paths(i64 oldpath, i64 newpath)
{
    i64 po = sys_path_offset(oldpath);
    i64 pn;

    if (po < 0)
        return po;
    pn = sys_path_offset(newpath);
    if (pn < 0)
        return pn;
    return __x64_linux_syscall(X64_NR_LINK, po, pn, 0, 0, 0, 0);
}

static i64 sys_linkat_paths(i64 olddirfd, i64 oldpath, i64 newdirfd,
                            i64 newpath, i64 flags)
{
    i64 po = sys_path_offset(oldpath);
    i64 pn;

    if (po < 0)
        return po;
    pn = sys_path_offset(newpath);
    if (pn < 0)
        return pn;
    return __x64_linux_syscall(X64_NR_LINKAT, olddirfd, po, newdirfd, pn, flags,
                               0);
}

/* chown(92)/lchown(94) take a path, fchown(93) a descriptor, fchownat(260)
 * both a dirfd and a path.  The numeric ids cross untouched: the host owns the
 * identity model (and answers -EPERM where it has one). */
static i64 sys_chown_path(i64 nr, i64 path, i64 owner, i64 group)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(nr, p, owner, group, 0, 0, 0);
}

static i64 sys_fchownat_path(i64 dirfd, i64 path, i64 owner, i64 group,
                             i64 flags)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_FCHOWNAT, dirfd, p, owner, group, flags,
                               0);
}

/* mknod(133)/mknodat(259): mkfifo/mknod both land here. */
static i64 sys_mknod_path(i64 nr, i64 dirfd, i64 path, i64 mode, i64 dev)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    if (nr == X64_NR_MKNOD)
        return __x64_linux_syscall(X64_NR_MKNOD, p, mode, dev, 0, 0, 0);
    return __x64_linux_syscall(X64_NR_MKNODAT, dirfd, p, mode, dev, 0, 0);
}

/* getpriority(140)/setpriority(141): no pointer operands.  The value is real
 * per-process state in the host; the guest scheduler simply has nothing to
 * order, which is documented rather than faked. */
static i64 sys_priority(i64 nr, i64 which, i64 who, i64 prio)
{
    return __x64_linux_syscall(nr, which, who, prio, 0, 0, 0);
}

/* utimes(235)/futimesat(261): struct timeval[2] follows the timespec rule --
 * the pair is range-checked as one 32-byte out/in buffer. */
static i64 sys_utimes_path(i64 nr, i64 dirfd, i64 path, i64 times)
{
    i64 p = sys_path_offset(path);
    i64 t = 0;

    if (p < 0)
        return p;
    if (times != 0) {
        x64_check_range(times, X64_TIMEVAL2_SIZE);
        t = linux_offset(x64_addr(times, X64_TIMEVAL2_SIZE));
    }
    if (nr == X64_NR_UTIMES)
        return __x64_linux_syscall(X64_NR_UTIMES, p, t, 0, 0, 0, 0);
    return __x64_linux_syscall(X64_NR_FUTIMESAT, dirfd, p, t, 0, 0, 0);
}

/* rmdir(84): the directory-removing sibling of unlink(87). */
static i64 sys_rmdir_path(i64 path)
{
    i64 p = sys_path_offset(path);

    if (p < 0)
        return p;
    return __x64_linux_syscall(X64_NR_RMDIR, p, 0, 0, 0, 0, 0);
}

static i64 sys_ioctl(i64 fd, i64 req, i64 arg)
{
    i64 size;

    switch ((u64)req & 0xffffffffULL) {
    case 0x5401: /* TCGETS */
    case 0x5402: /* TCSETS */
        size = X64_TERMIOS_SIZE;
        break;
    case 0x5413: /* TIOCGWINSZ */
    case 0x5414: /* TIOCSWINSZ */
        size = X64_WINSIZE_SIZE;
        break;
    default:
        /* Interface ioctls (SIOCGIFCONF/SIOCGIFFLAGS/...) are answered by the
         * host adapter, so the argument must reach it.  Translate it as a
         * linear-memory offset; an absent pointer stays 0 (-EFAULT there). */
        return __x64_linux_syscall(X64_NR_IOCTL, fd, req,
                                   arg == 0 ? 0 : linux_offset(x64_addr(arg, 1)),
                                   0, 0, 0);
    }
    if (arg == 0)
        return X64_EFAULT;
    x64_check_range(arg, size);
    if (((u64)req & 0xffffffffULL) == 0x5401ULL
        || ((u64)req & 0xffffffffULL) == 0x5413ULL) {
        /* TCGETS/TIOCGWINSZ: the kernel fills the argument in. */
        if (!x64_out_ok((u64)arg, (u64)size))
            return X64_EFAULT;
        return __x64_linux_syscall(X64_NR_IOCTL, fd, req,
                                   linux_offset(x64_out_ptr(arg, size)),
                                   0, 0, 0);
    }
    return __x64_linux_syscall(X64_NR_IOCTL, fd, req,
                               linux_offset(x64_addr(arg, size)), 0, 0, 0);
}

static i64 sys_sysinfo(i64 info)
{
    if (info == 0)
        return X64_EFAULT;
    x64_check_range(info, X64_SYSINFO_SIZE);
    if (!x64_out_ok((u64)info, X64_SYSINFO_SIZE))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_SYSINFO,
                               linux_offset(x64_out_ptr(info, X64_SYSINFO_SIZE)),
                               0, 0, 0, 0, 0);
}

static i64 sys_nanosleep(i64 req, i64 rem)
{
    i64 rem_off = 0;

    if (req == 0)
        return X64_EFAULT;
    x64_check_range(req, X64_TIMESPEC_SIZE);
    if (rem != 0) {
        x64_check_range(rem, X64_TIMESPEC_SIZE);
        if (!x64_out_ok((u64)rem, X64_TIMESPEC_SIZE))
            return X64_EFAULT;
        rem_off = linux_offset(x64_out_ptr(rem, X64_TIMESPEC_SIZE));
    }
    return __x64_linux_syscall(X64_NR_NANOSLEEP,
                               linux_offset(x64_addr(req, X64_TIMESPEC_SIZE)),
                               rem_off, 0, 0, 0, 0);
}

static i64 sys_fcntl(i64 fd, i64 cmd, i64 arg)
{
    switch ((u64)cmd & 0xffffffffULL) {
    case 0:    /* F_DUPFD */
    case 1:    /* F_GETFD */
    case 2:    /* F_SETFD */
    case 3:    /* F_GETFL */
    case 4:    /* F_SETFL */
    case 1030: /* F_DUPFD_CLOEXEC */
        return __x64_linux_syscall(X64_NR_FCNTL, fd, cmd, arg, 0, 0, 0);
    default:
        /* Pointer-taking commands (F_GETLK/F_SETLK/LOCK_*) are not part of the
         * v0 contract; return -EINVAL instead of forwarding a raw address. */
        return X64_EINVAL;
    }
}

static i64 sys_getcwd(i64 buf, i64 size)
{
    if (size <= 0 || (u64)size > 0xffffffffULL)
        return X64_EINVAL;
    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, size);
    if (!x64_out_ok((u64)buf, (u64)size))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_GETCWD,
                               linux_offset(x64_out_ptr(buf, size)), size,
                               0, 0, 0, 0);
}

static i64 sys_gettimeofday(i64 tv, i64 tz)
{
    i64 tz_off = 0;

    if (tv == 0)
        return X64_EFAULT;
    x64_check_range(tv, 16);
    if (!x64_out_ok((u64)tv, 16))
        return X64_EFAULT;
    if (tz != 0) {
        x64_check_range(tz, 8);
        if (!x64_out_ok((u64)tz, 8))
            return X64_EFAULT;
        tz_off = linux_offset(x64_out_ptr(tz, 8));
    }
    return __x64_linux_syscall(X64_NR_GETTIMEOFDAY,
                               linux_offset(x64_out_ptr(tv, 16)), tz_off,
                               0, 0, 0, 0);
}

static i64 sys_readlinkat(i64 dirfd, i64 path, i64 buf, i64 bufsiz)
{
    i64 n = sys_path_len(path);
    i64 buf_off;

    if (n < 0)
        return n;
    if (bufsiz <= 0 || (u64)bufsiz > 0xffffffffULL)
        return X64_EINVAL;
    x64_check_range(path, n + 1);
    if (buf == 0)
        return X64_EFAULT;
    x64_check_range(buf, bufsiz);
    if (!x64_out_ok((u64)buf, (u64)bufsiz))
        return X64_EFAULT;
    buf_off = linux_offset(x64_out_ptr(buf, bufsiz));
    return __x64_linux_syscall(X64_NR_READLINKAT, dirfd,
                               linux_offset(x64_addr(path, n + 1)), buf_off,
                               bufsiz, 0, 0);
}

/* The socket family is the one place where the kernel dispatch has fixed-size
 * pointer records in addition to byte buffers. Every guest pointer below goes
 * through x64_check_range() *before* x64_addr(), exactly like the file-path
 * cases above; the host bridge must only ever see wasm linear-memory offsets.
 *
 * socket(41), connect(42), sendto(44), recvfrom(45), setsockopt(54) and
 * getsockopt(55) are all forwarded: the pinned c6os kernel's lx_socket_call()
 * implements 42/44/45/54 itself and passes 41/55 to the host's wasm_syscall.
 * The kernel rejects a connect/recvfrom address length below 16, so
 * sockaddr_in is never clamped below its full 16-byte size here.
 */

static i64 sys_socket(i64 domain, i64 type, i64 protocol)
{
    return __x64_linux_syscall(X64_NR_SOCKET, domain, type, protocol, 0, 0, 0);
}

static i64 sys_connect(i64 fd, i64 addr, i64 addrlen)
{
    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (addrlen < X64_SOCKADDR_IN || addrlen > X64_SOCKADDR_MAX)
        return X64_EINVAL;
    if (addr == 0)
        return X64_EFAULT;
    x64_check_range(addr, addrlen);
    return __x64_linux_syscall(X64_NR_CONNECT, fd,
                               linux_offset(x64_addr(addr, addrlen)), addrlen,
                               0, 0, 0);
}

static i64 sys_sendto(i64 fd, i64 buf, i64 len, i64 flags, i64 addr,
                      i64 addrlen)
{
    i64 addr_off = 0;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (len < 0)
        return X64_EINVAL;
    if (len > 0) {
        x64_check_range(buf, len);
        buf = linux_offset(x64_addr(buf, len));
    }
    if (addrlen != 0) {
        if (addrlen < X64_SOCKADDR_IN || addrlen > X64_SOCKADDR_MAX)
            return X64_EINVAL;
        if (addr == 0)
            return X64_EFAULT;
        x64_check_range(addr, addrlen);
        addr_off = linux_offset(x64_addr(addr, addrlen));
    }
    return __x64_linux_syscall(X64_NR_SENDTO, fd, buf, len, flags, addr_off,
                               addrlen);
}

static i64 sys_recvfrom(i64 fd, i64 buf, i64 len, i64 flags, i64 addr,
                        i64 addrlenp)
{
    i64 addr_off = 0;
    i64 addrlenp_off = 0;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (len < 0)
        return X64_EINVAL;
    if (len > 0) {
        x64_check_range(buf, len);
        if (!x64_out_ok((u64)buf, (u64)len))
            return X64_EFAULT;
        buf = linux_offset(x64_out_ptr(buf, len));
    }
    if (addrlenp != 0) {
        u64 want;

        if (addr == 0)
            return X64_EFAULT;
        x64_check_range(addrlenp, 4);
        want = load_u32_le((const unsigned char *)x64_addr(addrlenp, 4));
        if (want < X64_SOCKADDR_IN || want > X64_SOCKADDR_MAX)
            return X64_EINVAL;
        x64_check_range(addr, (i64)want);
        if (!x64_out_ok((u64)addr, want) || !x64_out_ok((u64)addrlenp, 4))
            return X64_EFAULT;
        addr_off = linux_offset(x64_out_ptr(addr, (i64)want));
        addrlenp_off = linux_offset(x64_out_ptr(addrlenp, 4));
    }
    return __x64_linux_syscall(X64_NR_RECVFROM, fd, buf, len, flags, addr_off,
                               addrlenp_off);
}

static i64 sys_setsockopt(i64 fd, i64 level, i64 optname, i64 optval,
                          i64 optlen)
{
    i64 val_off = 0;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (optlen < 0 || optlen > X64_OPT_MAX)
        return X64_EINVAL;
    if (optlen > 0) {
        if (optval == 0)
            return X64_EFAULT;
        x64_check_range(optval, optlen);
        val_off = linux_offset(x64_addr(optval, optlen));
    }
    return __x64_linux_syscall(X64_NR_SETSOCKOPT, fd, level, optname, val_off,
                               optlen, 0);
}

static i64 sys_getsockopt(i64 fd, i64 level, i64 optname, i64 optval,
                          i64 optlenp)
{
    u64 cap;

    if (fd < 0 || fd > 0xffff)
        return X64_EBADF;
    if (optval == 0 || optlenp == 0)
        return X64_EFAULT;
    x64_check_range(optlenp, 4);
    cap = load_u32_le((const unsigned char *)x64_addr(optlenp, 4));
    if (cap < 4 || cap > X64_OPT_MAX)
        return X64_EINVAL;
    x64_check_range(optval, (i64)cap);
    if (!x64_out_ok((u64)optval, cap) || !x64_out_ok((u64)optlenp, 4))
        return X64_EFAULT;
    return __x64_linux_syscall(X64_NR_GETSOCKOPT, fd, level, optname,
                               linux_offset(x64_out_ptr(optval, (i64)cap)),
                               linux_offset(x64_out_ptr(optlenp, 4)), 0);
}

#if defined(X64_ENABLE_FORK)
/* execve argument marshalling: the host has no guest address-space reader
 * beyond raw linear offsets, so argv/envp strings and vectors are copied into
 * one static BSS buffer the host can read. BusyBox applet argument lists are
 * far below these ceilings; a larger one is -E2BIG, as on Linux. */
#define X64_EXEC_BUF_SIZE 32768
#define X64_EXEC_MAX_VEC  512

static unsigned char g_exec_buf[X64_EXEC_BUF_SIZE];
static int g_exec_argv[X64_EXEC_MAX_VEC];
static int g_exec_envp[X64_EXEC_MAX_VEC];

static i64 exec_copy_string(i64 guest, u32 *used, int *off_out)
{
    i64 n = sys_path_len(guest);
    const unsigned char *src;
    u32 i;

    if (n < 0)
        return n;
    x64_check_range(guest, n + 1);
    if (n > (i64)X64_EXEC_BUF_SIZE ||
        *used > (u32)X64_EXEC_BUF_SIZE - (u32)n - 1u)
        return X64_E2BIG;
    *off_out = (int)*used;
    src = (const unsigned char *)x64_addr(guest, n + 1);
    for (i = 0; i <= (u32)n; i++)
        g_exec_buf[*used + i] = src[i];
    *used += (u32)n + 1u;
    return 0;
}

static i64 exec_copy_vec(i64 vec, int *offs, i64 *count_out, u32 *used)
{
    i64 count = 0;

    if (vec == 0) {
        *count_out = 0;
        return 0;
    }
    while (count < X64_EXEC_MAX_VEC) {
        i64 p;
        i64 rc;

        x64_check_range(vec + count * 8, 8);
        p = (i64)load_u64_le((const unsigned char *)x64_addr(vec + count * 8, 8));
        if (p == 0)
            break;
        {
            int off = 0;
            rc = exec_copy_string(p, used, &off);
            if (rc != 0)
                return rc;
            /* Store the absolute wasm linear-memory address of the copy, not
             * an offset into g_exec_buf: the host import reads plain guest
             * addresses with the same _readGuestString helper as the path. */
            offs[count] = (int)(unsigned long)(g_exec_buf + off);
        }
        count++;
    }
    if (count == X64_EXEC_MAX_VEC)
        return X64_E2BIG;
    *count_out = count;
    return 0;
}

static i64 sys_execve(i64 path, i64 argv, i64 envp)
{
    u32 used = 0;
    int path_off = 0;
    i64 argc = 0;
    i64 envc = 0;
    i64 rc;

    rc = exec_copy_string(path, &used, &path_off);
    if (rc != 0)
        return rc;
    rc = exec_copy_vec(argv, g_exec_argv, &argc, &used);
    if (rc != 0)
        return rc;
    rc = exec_copy_vec(envp, g_exec_envp, &envc, &used);
    if (rc != 0)
        return rc;
    return __x64_host_execve((i64)(unsigned long)(g_exec_buf + path_off),
                             (i64)(unsigned long)(void *)g_exec_argv, argc,
                             (i64)(unsigned long)(void *)g_exec_envp, envc);
}

static i64 sys_wait4(i64 pid, i64 status, i64 options, i64 rusage)
{
    i64 status_off = 0;

    if (rusage != 0)
        return X64_EINVAL; /* rusage is not part of the lifted process model */
    if (status != 0) {
        x64_check_range(status, 4);
        if (!x64_out_ok((u64)status, 4))
            return X64_EFAULT;
        status_off = linux_offset(x64_out_ptr(status, 4));
    }
    return __x64_host_wait4(pid, status_off, options, 0);
}

static i64 sys_clone(i64 flags, i64 child_stack, i64 ptid, i64 ctid, i64 tls)
{
    (void)ptid;
    (void)ctid;
    (void)tls;
    /* CLONE_VM asks for threads, which this address-space model does not
     * provide. A NULL child stack and no CLONE_VM is fork(2). */
    if ((flags & 0x00000100LL) != 0 || child_stack != 0)
        return X64_ENOSYS;
    return __x64_host_fork();
}

/* clone3(2)'s argument block: the x86-64 `struct clone_args`, eleven u64
 * fields (88 bytes).  This runtime only decodes the fork-like head; the
 * offset constants below are spelled out instead of using a C struct so the
 * guest layout is explicit and does not depend on the compiler's alignment. */
#define X64_CLONE_ARGS_SIZE         88
#define X64_CLONE_ARGS_FLAGS         0
#define X64_CLONE_ARGS_PIDFD         8
#define X64_CLONE_ARGS_CHILD_TID    16
#define X64_CLONE_ARGS_PARENT_TID   24
#define X64_CLONE_ARGS_EXIT_SIGNAL  32
#define X64_CLONE_ARGS_STACK        40
#define X64_CLONE_ARGS_STACK_SIZE   48
#define X64_CLONE_ARGS_TLS          56
#define X64_CLONE_ARGS_SET_TID      64
#define X64_CLONE_ARGS_SET_TID_SIZE 72
#define X64_CLONE_ARGS_CGROUP       80
#define X64_CLONE_VM                0x00000100ULL
#define X64_CLONE_SIGNAL_MASK       0x000000ffULL
#define X64_SIGCHLD                 0x00000011ULL

/* clone3(2) is fork-like here, never a thread creator.  Linux puts the
 * termination signal in the low byte of `flags` and repeats it in
 * `exit_signal`; the remaining flag bits and every optional clone_args pointer
 * ask for shared address spaces, namespaces, pidfds or thread bookkeeping that
 * the lifted one-address-space process model cannot honour.  Those requests
 * are refused with the same honest -ENOSYS that sys_clone() returns for
 * CLONE_VM -- a caller must not observe a fake success.  A NULL child stack
 * and a zero stack_size are the fork(2) shape, and only that shape reaches
 * __x64_host_fork(). */
static i64 sys_clone3(i64 args, i64 size)
{
    const unsigned char *p;
    u64 flags, exit_signal, stack, stack_size, unsupported;

    if (size != (i64)X64_CLONE_ARGS_SIZE)
        return X64_EINVAL;
    /* x64_probe() is the non-trapping window/page-table test: a syscall with a
     * bad user pointer answers -EFAULT, it does not raise the guest's fatal
     * bad-address trap. */
    if (args == 0 || x64_probe(args, (i64)X64_CLONE_ARGS_SIZE) == 0)
        return X64_EFAULT;
    x64_check_range(args, (i64)X64_CLONE_ARGS_SIZE);
    p = (const unsigned char *)x64_addr(args, (i64)X64_CLONE_ARGS_SIZE);

    flags = load_u64_le(p + X64_CLONE_ARGS_FLAGS);
    exit_signal = load_u64_le(p + X64_CLONE_ARGS_EXIT_SIGNAL);
    stack = load_u64_le(p + X64_CLONE_ARGS_STACK);
    stack_size = load_u64_le(p + X64_CLONE_ARGS_STACK_SIZE);
    unsupported = load_u64_le(p + X64_CLONE_ARGS_PIDFD)
                | load_u64_le(p + X64_CLONE_ARGS_CHILD_TID)
                | load_u64_le(p + X64_CLONE_ARGS_PARENT_TID)
                | load_u64_le(p + X64_CLONE_ARGS_TLS)
                | load_u64_le(p + X64_CLONE_ARGS_SET_TID)
                | load_u64_le(p + X64_CLONE_ARGS_SET_TID_SIZE)
                | load_u64_le(p + X64_CLONE_ARGS_CGROUP);

    /* CLONE_VM (0x100) is the thread switch; every other bit above the
     * signal byte is also outside the fork-like contract. */
    if ((flags & X64_CLONE_VM) != 0
        || (flags & ~X64_CLONE_SIGNAL_MASK) != 0
        || ((flags & X64_CLONE_SIGNAL_MASK) != 0
            && (flags & X64_CLONE_SIGNAL_MASK) != X64_SIGCHLD))
        return X64_ENOSYS;
    if (exit_signal != 0 && exit_signal != X64_SIGCHLD)
        return X64_EINVAL;
    if (stack != 0 || stack_size != 0)
        return X64_ENOSYS;
    if (unsupported != 0)
        return X64_ENOSYS;
    return __x64_host_fork();
}
#endif /* X64_ENABLE_FORK */

#endif /* X64_LINUX_ABI */

static i64 x64_syscall_inner(void *st, i64 nr, i64 a1, i64 a2, i64 a3, i64 a4,
                             i64 a5, i64 a6)
{
    switch (nr) {
    case X64_NR_READ:
        return sys_read(a1, a2, a3);
    case X64_NR_WRITE:
        return sys_write(a1, a2, a3);
    case X64_NR_CLOSE:
        return sys_close(a1);
    case X64_NR_MMAP:
        return sys_mmap(a1, a2, a3, a4, a5, a6);
    case X64_NR_MPROTECT:
        return sys_mprotect(a1, a2, a3);
    case X64_NR_MUNMAP:
        return sys_munmap(a1, a2);
    case X64_NR_BRK:
        return sys_brk(a1);
    case X64_NR_WRITEV:
        return sys_writev(a1, a2, a3);
    case X64_NR_GETPID:
#ifdef X64_LINUX_ABI
        return __x64_linux_syscall(X64_NR_GETPID, 0, 0, 0, 0, 0, 0);
#else
        return __x64_host_getpid();
#endif
#if defined(X64_ENABLE_NET) && !defined(X64_LINUX_ABI)
    case X64_NR_SOCKET:
        return sys_socket(a1, a2, a3);
    case X64_NR_CONNECT:
        return sys_connect(a1, a2, a3);
    case X64_NR_SENDTO:
        return sys_sendto(a1, a2, a3, a4, a5, a6);
    case X64_NR_RECVFROM:
        return sys_recvfrom(a1, a2, a3, a4, a5, a6);
    case X64_NR_GETSOCKOPT:
        return sys_getsockopt(a1, a2, a3, a4, a5);
#endif
#ifdef X64_LINUX_ABI
    case X64_NR_SOCKET:
        return sys_socket(a1, a2, a3);
    case X64_NR_CONNECT:
        return sys_connect(a1, a2, a3);
    case X64_NR_SENDTO:
        return sys_sendto(a1, a2, a3, a4, a5, a6);
    case X64_NR_RECVFROM:
        return sys_recvfrom(a1, a2, a3, a4, a5, a6);
    case X64_NR_SETSOCKOPT:
        return sys_setsockopt(a1, a2, a3, a4, a5);
    case X64_NR_GETSOCKOPT:
        return sys_getsockopt(a1, a2, a3, a4, a5);
    case X64_NR_OPEN:
        return sys_open(a1, a2, a3);
    case X64_NR_STAT:
    case X64_NR_LSTAT:
        return sys_stat_path(nr, a1, a2);
    case X64_NR_FSTAT:
        return sys_fstat(a1, a2);
    case X64_NR_NEWFSTATAT:
        return sys_newfstatat(a1, a2, a3, a4);
    /* X4e: path-mutation and metadata syscalls.  The pointer operands are
     * already translated by the sys_* helpers above; a number the pinned
     * kernel does not implement yet simply comes back as -ENOSYS from that
     * one import instead of being rejected here before validation. */
    case X64_NR_PREAD64:
        return sys_pread64(a1, a2, a3, a4);
    case X64_NR_CHDIR:
        return sys_chdir(a1);
    case X64_NR_FCHDIR:
        return __x64_linux_syscall(X64_NR_FCHDIR, a1, 0, 0, 0, 0, 0);
    case X64_NR_RENAME:
        return sys_rename(a1, a2);
    case X64_NR_UNLINK:
        return sys_unlink(a1);
    case X64_NR_SYMLINK:
        return sys_symlink(a1, a2);
    case X64_NR_CHMOD:
        return sys_chmod(a1, a2);
    case X64_NR_FCHMOD:
        return __x64_linux_syscall(X64_NR_FCHMOD, a1, a2, 0, 0, 0, 0);
    case X64_NR_UMASK:
        return __x64_linux_syscall(X64_NR_UMASK, a1, 0, 0, 0, 0, 0);
    case X64_NR_STATFS:
        return sys_statfs(a1, a2);
    case X64_NR_FSTATFS:
        return sys_fstatfs(a1, a2);
    case X64_NR_UNLINKAT:
        return sys_unlinkat(a1, a2, a3);
    case X64_NR_RENAMEAT:
        return sys_renameat(a1, a2, a3, a4);
    case X64_NR_SYMLINKAT:
        return sys_symlinkat(a1, a2, a3);
    case X64_NR_FCHMODAT:
        return sys_fchmodat(a1, a2, a3, a4);
    case X64_NR_RENAMEAT2:
        return sys_renameat2(a1, a2, a3, a4, a5);
    case X64_NR_STATX:
        return sys_statx(a1, a2, a3, a4, a5);
    case X64_NR_GETDENTS64:
        return sys_getdents64(a1, a2, a3);
    case X64_NR_ACCESS:
        return sys_access_path(a1, a2);
    case X64_NR_FACCESSAT2:
        return sys_faccessat2(a1, a2, a3, a4);
    case X64_NR_POLL:
        return sys_poll(a1, a2, a3);
    case X64_NR_PPOLL:
        return sys_ppoll(a1, a2, a3, a4);
    case X64_NR_MKDIR:
        return sys_mkdir_path(a1, a2);
    /* mkdirat(258) is what glibc's mkdir(3) actually issues on x86-64, and
     * what an openat-style caller uses for a real dirfd.  Missing it made a
     * guest's session directory fail with -ENOSYS on a product whose only
     * "kernel" is this table. */
    case X64_NR_MKDIRAT:
        return sys_mkdirat(a1, a2, a3);
    /* getrandom(318): the kernel service behind getentropy()/arc4random() and
     * a program's own seed fetch. */
    case X64_NR_GETRANDOM:
        return sys_getrandom(a1, a2, a3);
    /* The two resource-limit numbers a Rust/Go program's startup issues: the
     * native product's own process is the one whose limits are meant. */
    case X64_NR_SETRLIMIT:
        return sys_setrlimit(a1, a2);
    case X64_NR_PRLIMIT64:
        return sys_prlimit64(a1, a2, a3, a4);
    case X64_NR_RT_SIGACTION:
        return sys_rt_sigaction(a1, a2, a3, a4);
    case X64_NR_RT_SIGPROCMASK:
        return sys_rt_sigprocmask(a1, a2, a3, a4);
    case X64_NR_UTIMENSAT:
        return sys_utimensat(a1, a2, a3, a4);
    /* X4g: the link/metadata/priority numbers BusyBox applets 89/92/93/94/84/
     * 86/265/133/259/74/75/140/141/135/235/261/63 reach.  Each one forwards
     * to the canonical entry (adapter host functions) instead of the default
     * -ENOSYS arm. */
    case X64_NR_RMDIR:
        return sys_rmdir_path(a1);
    case X64_NR_LINK:
        return sys_link_paths(a1, a2);
    case X64_NR_LINKAT:
        return sys_linkat_paths(a1, a2, a3, a4, a5);
    case X64_NR_READLINK:
        return sys_readlink_path(a1, a2, a3);
    case X64_NR_CHOWN:
    case X64_NR_LCHOWN:
        return sys_chown_path(nr, a1, a2, a3);
    case X64_NR_FCHOWN:
        return __x64_linux_syscall(nr, a1, a2, a3, 0, 0, 0);
    case X64_NR_FCHOWNAT:
        return sys_fchownat_path(a1, a2, a3, a4, a5);
    case X64_NR_FSYNC:
    case X64_NR_FDATASYNC:
    case X64_NR_PERSONALITY:
        return __x64_linux_syscall(nr, a1, 0, 0, 0, 0, 0);
    case X64_NR_MKNOD:
        return sys_mknod_path(nr, (i64)X64_AT_FDCWD, a1, a2, a3);
    case X64_NR_MKNODAT:
        return sys_mknod_path(nr, a1, a2, a3, a4);
    case X64_NR_GETPRIORITY:
    case X64_NR_SETPRIORITY:
        return sys_priority(nr, a1, a2, a3);
    case X64_NR_UTIMES:
        return sys_utimes_path(nr, (i64)X64_AT_FDCWD, a1, a2);
    case X64_NR_FUTIMESAT:
        return sys_utimes_path(nr, a1, a2, a3);
    case X64_NR_UNAME:
        return sys_uname_out(a1);
    case X64_NR_LSEEK:
        return __x64_linux_syscall(X64_NR_LSEEK, a1, a2, a3, 0, 0, 0);
    case X64_NR_SYSINFO:
        return sys_sysinfo(a1);
    case X64_NR_IOCTL:
        return sys_ioctl(a1, a2, a3);
    case X64_NR_DUP:
        return __x64_linux_syscall(X64_NR_DUP, a1, 0, 0, 0, 0, 0);
    case X64_NR_DUP2:
        return __x64_linux_syscall(X64_NR_DUP2, a1, a2, 0, 0, 0, 0);
    /* pipe(22)/pipe2(293): both numbers end at the canonical pipe2(293)
     * entry, which writes two little-endian i32 fds through one 8-byte out
     * pointer.  pipe(2) is pipe2(fds, 0).  The pair is range-checked and
     * resolved through x64_out_ptr() like every other syscall output buffer,
     * so the host only ever sees a wasm linear-memory offset.  flags crosses
     * untouched: an unsupported flag is the kernel's -EINVAL, never a locally
     * faked success. */
    case X64_NR_PIPE:
        if (a1 == 0)
            return X64_EFAULT;
        x64_check_range(a1, 8);
        if (!x64_out_ok((u64)a1, 8))
            return X64_EFAULT;
        return __x64_linux_syscall(X64_NR_PIPE2,
                                   linux_offset(x64_out_ptr(a1, 8)), 0,
                                   0, 0, 0, 0);
    case X64_NR_PIPE2:
        if (a1 == 0)
            return X64_EFAULT;
        x64_check_range(a1, 8);
        if (!x64_out_ok((u64)a1, 8))
            return X64_EFAULT;
        return __x64_linux_syscall(X64_NR_PIPE2,
                                   linux_offset(x64_out_ptr(a1, 8)), a2,
                                   0, 0, 0, 0);
    /* epoll(7): create1 is a pure flag pass-through (the host answers a bad
     * flag with -EINVAL); ctl and wait validate and translate their guest
     * buffers first -- see sys_epoll_ctl/sys_epoll_wait. */
    case X64_NR_EPOLL_CREATE1:
        return __x64_linux_syscall(X64_NR_EPOLL_CREATE1, a1, 0, 0, 0, 0, 0);
    case X64_NR_EPOLL_CTL:
        return sys_epoll_ctl(a1, a2, a3, a4);
    case X64_NR_EPOLL_WAIT:
        return sys_epoll_wait(a1, a2, a3, a4);
    /* eventfd2(290): a pure scalar pair (initval, flags), the epoll_create1
     * shape.  The kernel owns the flags answer (-EINVAL for a bad flag) and
     * the fd; a dead waker here is exactly the sub-014 TUI failure, where
     * the reactor's eventfd came back -ENOSYS and keys never woke the UI. */
    case X64_NR_EVENTFD:
        return __x64_linux_syscall(X64_NR_EVENTFD, a1, a2, 0, 0, 0, 0);
    case X64_NR_FUTEX:
        return sys_futex(a1, a2, a3, a4, a5, a6);
    case X64_NR_NANOSLEEP:
        return sys_nanosleep(a1, a2);
    case X64_NR_FCNTL:
        return sys_fcntl(a1, a2, a3);
    case X64_NR_GETCWD:
        return sys_getcwd(a1, a2);
    case X64_NR_GETTIMEOFDAY:
        return sys_gettimeofday(a1, a2);
    case X64_NR_GETTID:
        return __x64_linux_syscall(X64_NR_GETTID, 0, 0, 0, 0, 0, 0);
    case X64_NR_OPENAT:
        return sys_openat(a1, a2, a3, a4);
    case X64_NR_READLINKAT:
        return sys_readlinkat(a1, a2, a3, a4);
    case X64_NR_DUP3:
        return __x64_linux_syscall(X64_NR_DUP3, a1, a2, a3, 0, 0, 0);
#if defined(X64_ENABLE_FORK)
    case X64_NR_CLONE:
        return sys_clone(a1, a2, a3, a4, a5);
    case X64_NR_CLONE3:
        return sys_clone3(a1, a2);
    case X64_NR_FORK:
    case X64_NR_VFORK:
        return __x64_host_fork();
    case X64_NR_EXECVE:
        return sys_execve(a1, a2, a3);
    case X64_NR_WAIT4:
        return sys_wait4(a1, a2, a3, a4);
#else
    /* Native C99 product (see sys_wait4_fwd): the product is a real process,
     * so fork/clone/wait4/execve are forwarded to its kernel.  The fork
     * shapes are filtered exactly as sys_clone3() filters them under
     * X64_ENABLE_FORK; CLONE_VM/namespace/pidfd requests stay -ENOSYS. */
    case X64_NR_CLONE:
        if ((a1 & 0xffLL) != 0 && (a1 & 0xffLL) != 0x11LL)
            return X64_ENOSYS; /* exit signal is not SIGCHLD */
        if ((a1 & ~0xffLL) != 0 || a2 != 0)
            return X64_ENOSYS; /* threads/namespaces need a child stack */
        return __x64_linux_syscall(X64_NR_FORK, 0, 0, 0, 0, 0, 0);
    case X64_NR_FORK:
    case X64_NR_VFORK:
#if defined(__x86_64__)
        return __x64_linux_syscall(X64_NR_FORK, 0, 0, 0, 0, 0, 0);
#else
        return X64_ENOSYS; /* the native bridge forwards x86-64 numbers only */
#endif
    case X64_NR_EXECVE:
        return sys_execve_fwd(a1, a2, a3);
    case X64_NR_WAIT4:
        return sys_wait4_fwd(a1, a2, a3, a4);
#endif /* X64_ENABLE_FORK */
#endif
#ifdef X64_LINUX_ABI
    /* Identity: the canonical entry owns the answer (this guest is the
     * container's default user, uid/gid 0), so no number here fabricates a
     * value.  getpid already has its own case above. */
    case X64_NR_GETUID:
    case X64_NR_GETGID:
    case X64_NR_GETEUID:
    case X64_NR_GETEGID:
    case X64_NR_GETPPID:
        return __x64_linux_syscall(nr, 0, 0, 0, 0, 0, 0);
    case X64_NR_GETGROUPS: { /* getgroups(size, list) */
        i64 off = 0;
        if (a1 > 0) {
            if (a1 > 65536ll)
                return X64_EINVAL;
            x64_check_range(a2, a1 * 4);
            if (a2 == 0 || !x64_out_ok((u64)a2, (u64)(a1 * 4)))
                return X64_EFAULT;
            off = linux_offset(x64_out_ptr(a2, a1 * 4));
        }
        return __x64_linux_syscall(nr, a1, off, 0, 0, 0, 0);
    }
    case X64_NR_GETRESUID:
    case X64_NR_GETRESGID: { /* three u32 out pointers, NULL allowed */
        i64 p0 = a1;
        i64 p1 = a2;
        i64 p2 = a3;
        i64 o0 = 0;
        i64 o1 = 0;
        i64 o2 = 0;
        if (p0 != 0) {
            x64_check_range(p0, 4);
            if (!x64_out_ok((u64)p0, 4))
                return X64_EFAULT;
            o0 = linux_offset(x64_out_ptr(p0, 4));
        }
        if (p1 != 0) {
            x64_check_range(p1, 4);
            if (!x64_out_ok((u64)p1, 4))
                return X64_EFAULT;
            o1 = linux_offset(x64_out_ptr(p1, 4));
        }
        if (p2 != 0) {
            x64_check_range(p2, 4);
            if (!x64_out_ok((u64)p2, 4))
                return X64_EFAULT;
            o2 = linux_offset(x64_out_ptr(p2, 4));
        }
        return __x64_linux_syscall(nr, o0, o1, o2, 0, 0, 0);
    }
    /* X4d: the BusyBox `uya-agent` builtin issues a host-private syscall;
     * route it through the single linux.syscall import so the host can run
     * the prebuilt agent module. */
    case X64_NR_MODULE_RUN:
        return __x64_linux_syscall(nr, a1, a2, a3, a4, a5, 0);
#endif
    case X64_NR_ARCH_PRCTL:
        return sys_arch_prctl(st, a1, a2);
    case X64_NR_CLOCK_GETTIME:
        return sys_clock_gettime(a1, a2);
    case X64_NR_EXIT:
    case X64_NR_EXIT_GROUP:
        /* POSIX keeps the low 8 bits of the status; do it here so every host
         * (and the native reference) observes the same value. */
#ifdef X64_LINUX_ABI
        /* The guest's own number (60 or 231) crosses the one import, and the
         * host unwinds by throwing: a returning bridge means the sentinel was
         * not raised, which the trap below reports. */
        (void)__x64_linux_syscall(nr, a1 & 0xff, 0, 0, 0, 0, 0);
#else
        __x64_host_exit((int)(a1 & 0xff));
#endif
        break;
    default:
        return X64_ENOSYS;
    }
    /* exit must never return; a host that lets it return lands here. */
    __builtin_trap();
    return X64_ENOSYS;
}

/* The public dispatch door.  On the delivery provider the inner dispatch
 * runs, pending signals are delivered on this context, and an interrupted
 * call whose handler asked for SA_RESTART is re-issued -- except the
 * never-restart interfaces below.  Linux never restarts poll/ppoll,
 * select/pselect6, epoll_wait/epoll_pwait and nanosleep/clock_nanosleep
 * even under SA_RESTART (signal(7): the call returns -EINTR and the caller
 * re-issues it itself if it wants to wait again); re-issuing them here
 * would swallow the EINTR a guest main loop uses to notice its handler ran
 * (the sigx SIGWINCH flag check lives exactly there).  futex(202) is NOT in
 * the list: the kernel restarts futex waits via the restart block, so
 * re-issuing here is its faithful mirror (the relative-timeout recompute
 * is the only approximation, shared with every re-issued relative timeout;
 * the value registers are untouched because the interrupted %x64.state is
 * restored wholesale).  No lock or global "delivering" flag: a handler's
 * own syscalls re-enter here and nest on their own stack. */
static int x64_nr_never_restart(i64 nr)
{
    switch (nr) {
    case X64_NR_POLL:       /* 7 */
    case X64_NR_PPOLL:      /* 271 */
    case 23:                /* select */
    case 270:               /* pselect6 */
    case X64_NR_EPOLL_WAIT: /* 232 epoll_wait */
    case 281:               /* epoll_pwait */
    case X64_NR_NANOSLEEP:  /* 35 */
    case 230:               /* clock_nanosleep */
        return 1;
    default:
        return 0;
    }
}

X64_ENTRY_API i64 __x64_syscall(void *st, i64 nr, i64 a1, i64 a2, i64 a3, i64 a4,
                                i64 a5, i64 a6)
{
#if X64_SIG_DELIVER
    i64 r = x64_syscall_inner(st, nr, a1, a2, a3, a4, a5, a6);

    if (st == 0)
        return r; /* no lifted context to deliver on; pending stays pending */
    for (;;) {
        int any_restart = 0;

        x64_deliver_pending(st, &any_restart);
        if (r == X64_EINTR && any_restart && !x64_nr_never_restart(nr)) {
            r = x64_syscall_inner(st, nr, a1, a2, a3, a4, a5, a6);
            continue;
        }
        return r;
    }
#else
    return x64_syscall_inner(st, nr, a1, a2, a3, a4, a5, a6);
#endif
}

#if defined(__wasm32__)
#pragma clang attribute pop
#endif
