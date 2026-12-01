/* SPDX-License-Identifier: MIT */
/* wasm/x64_runtime.c — syscall runtime shared by wasm32 and native x86-64. */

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
 * -errno. Implemented: read, write, writev, close, brk, mmap, munmap,
 * clock_gettime, getpid, exit, exit_group. Every other number returns
 * -ENOSYS, which is the Linux answer for "this kernel does not implement it".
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
 */

typedef unsigned long long u64;
typedef long long i64;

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

/* The frozen kind values of docs/m3-design.md §6.2. */
#define X64_TRAP_KIND_TRAP     1ULL
#define X64_TRAP_KIND_BAD_ADDR 2ULL
#define X64_TRAP_KIND_SMC      3ULL

/* Supplied by the lifted module: guest address -> host pointer, or a
 * diagnosed trap. `width` is the access width in bytes. */
extern void *x64_addr(i64 addr, i64 width);
extern void x64_check_range(i64 addr, i64 len);

/* Layout constants emitted by the lifter (docs/m1-design.md §2). */
extern u64 x64_image_base;
extern u64 x64_image_size;
extern u64 x64_stack_base;
extern u64 x64_stack_size;
extern u64 x64_heap_base;
extern u64 x64_heap_size;
extern u64 x64_mmap_base;
extern u64 x64_mmap_size;

/* errno values used by the syscalls below (Linux generic numbers). */
#define X64_EBADF   (-9)
#define X64_ENOMEM  (-12)
#define X64_ENODEV  (-19)
#define X64_EINVAL  (-22)
#define X64_ENOSYS  (-38)

/* Linux syscall numbers. */
#define X64_NR_READ           0
#define X64_NR_WRITE          1
#define X64_NR_CLOSE          3
#define X64_NR_MMAP           9
#define X64_NR_MUNMAP        11
#define X64_NR_BRK           12
#define X64_NR_WRITEV        20
#define X64_NR_GETPID        39
#define X64_NR_EXIT          60
#define X64_NR_CLOCK_GETTIME 228
#define X64_NR_EXIT_GROUP    231

/* Guest timespec: { i64 tv_sec, i64 tv_nsec }, 16 bytes. */
#define X64_TIMESPEC_SIZE 16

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

/* ------------------------------------------------------------------------ *
 * Host interface: ten services, no libc.
 * wasm32 imports them from "env"; native implements them with `syscall`.
 * ------------------------------------------------------------------------ */

#if defined(__wasm__)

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

/* M3 native process interface: always process mode, with the reference
 * argv = ["x64lang"] and no environment (docs/m3-design.md §2.7). */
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

int __x64_host_argc(void)
{
    return 1;
}

int __x64_host_envc(void)
{
    return 0;
}

int __x64_host_arg(int index, void *dst, int cap)
{
    static const char name[] = "x64lang";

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

#endif /* __wasm__ */

/* The lifted IR may reference memcpy/memset (image loading, block copies).
 * LLVM lowers the i64 intrinsic on wasm32 through a 32-bit size_t libcall, so
 * the size type is the platform's, not a hard-coded 64-bit one. */
X64_ENTRY_API void *memcpy(void *dst, const void *src, x64_size n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    for (x64_size i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

X64_ENTRY_API void *memset(void *dst, int c, x64_size n)
{
    unsigned char *d = (unsigned char *)dst;
    for (x64_size i = 0; i < n; i++)
        d[i] = (unsigned char)c;
    return dst;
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
    (void)__x64_host_fd_write(2, (void *)buf, len);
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
    __x64_host_exit(134);
    __builtin_trap();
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
    __x64_host_exit(132);
    __builtin_trap();
}

/* ------------------------------------------------------------------------ *
 * M3 ABI 3 process interface: the Linux-shaped initial stack.
 *
 * docs/m3-design.md §2.3: strings from the top of the stack window downwards,
 * then the argc/argv/NULL/envp/NULL pointer block and four auxv pairs, with
 * rsp 16-byte aligned. The host only ever hands back string lengths and bytes;
 * the runtime owns the guest addresses and writes them through x64_addr().
 * ------------------------------------------------------------------------ */

/* Hard limits from docs/m3-design.md §2.6. Nothing here is truncated: a
 * violation is two diagnostic lines and exit(1) before the guest entry. */
enum ProcLimits {
    X64_ARGV_MAX       = 256,
    X64_ENVC_MAX       = 256,
    X64_ARG_ONE_MAX    = 8192,  /* bytes including the NUL */
    X64_ARG_BYTES_MAX  = 49152, /* all strings, including NULs */
    X64_PROC_BLOCK_MAX = 4184   /* (1+256+1+256+1+8) * 8 */
};

/* The four auxv pairs §2.3 requires; AT_NULL terminates the vector. */
#define X64_AT_PAGESZ 6
#define X64_AT_CLKTCK 17
#define X64_AT_SECURE 23
#define X64_AT_NULL   0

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
    __x64_host_exit(1);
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
    __x64_host_exit(1);
    __builtin_trap();
}

/* Little-endian u64 store into the guest stack, translated and bounds-checked
 * by the lifted module's @x64_addr. */
static void proc_store_u64(u64 guest_addr, u64 value)
{
    unsigned char *dst = (unsigned char *)x64_addr((i64)guest_addr, 8);
    int shift;

    for (shift = 0; shift < 64; shift += 8)
        dst[shift >> 3] = (unsigned char)(value >> shift);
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
    int n = is_env ? __x64_host_env(index, (void *)0, 0)
                   : __x64_host_arg(index, (void *)0, 0);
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
    got = is_env ? __x64_host_env(index, dst, n + 1)
                 : __x64_host_arg(index, dst, n + 1);
    if (got != n)
        proc_fail_host(index, is_env, n, got);
    if (proc_has_nul(dst, n))
        proc_fail_host(index, is_env, n, -3);
    dst[n] = 0; /* the host never writes the terminator (docs §2.5) */
    *addr = s->p;
}

/* docs/m3-design.md §2.2: called by @_start between @x64_apply_relocs() and
 * the rflags store, before @x64_init_program(). Returns the new guest rsp. */
X64_ENTRY_API unsigned long long x64_init_stack(void)
{
    u64 arg_addr[X64_ARGV_MAX];
    u64 env_addr[X64_ENVC_MAX];
    ProcState s;
    u64 rsp;
    u64 block;
    u64 words;
    u64 envp;
    u64 auxv;
    int argc;
    int envc;
    int i;

    /* docs/m3-design.md §6.2: every run starts with an empty record, so a
     * previous trap on the same instance cannot leak into this one. This has
     * to precede the argc == -1 legacy return below. */
    trap_record_reset();
    argc = __x64_host_argc();
    /* docs/m3-design.md §2.8: -1 means this host has no process interface.
     * Return the M2 constant and touch no stack byte, so createRuntime({wasm})
     * keeps M1/M2 output byte-identical. */
    if (argc < 0)
        return x64_stack_base + x64_stack_size;

    envc = __x64_host_envc();
    if (envc < 0 || argc > X64_ARGV_MAX || envc > X64_ENVC_MAX)
        proc_fail_budget(argc, envc, 0);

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

    words = (u64)(1 + argc + 1 + envc + 1 + 8);
    block = words * 8;
    if (block > (u64)X64_PROC_BLOCK_MAX || s.p < x64_stack_base + block)
        proc_fail_budget(argc, envc, (i64)s.bytes);
    rsp = (s.p - block) & ~(u64)15;
    if (rsp < x64_stack_base + 4096)
        proc_fail_budget(argc, envc, (i64)s.bytes);

    /* The 0..15-byte hole between the aligned rsp and the strings stays zero:
     * the stack window starts zeroed and nothing else has written it. */

    proc_store_u64(rsp, (u64)argc);
    for (i = 0; i < argc; i++)
        proc_store_u64(rsp + 8 + (u64)i * 8, arg_addr[i]);
    proc_store_u64(rsp + 8 + (u64)argc * 8, 0);

    envp = rsp + 16 + (u64)argc * 8;
    for (i = 0; i < envc; i++)
        proc_store_u64(envp + (u64)i * 8, env_addr[i]);
    proc_store_u64(envp + (u64)envc * 8, 0);

    auxv = envp + (u64)envc * 8 + 8;
    proc_store_u64(auxv, X64_AT_PAGESZ);
    proc_store_u64(auxv + 8, 4096);
    proc_store_u64(auxv + 16, X64_AT_CLKTCK);
    proc_store_u64(auxv + 24, 100);
    proc_store_u64(auxv + 32, X64_AT_SECURE);
    proc_store_u64(auxv + 40, 0);
    proc_store_u64(auxv + 48, X64_AT_NULL);
    proc_store_u64(auxv + 56, 0);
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

/* docs/m2-design.md §3.1 / 附录 B: the frozen rt window layout. The lifter
 * emits @x64_rt_base; the constants keep the dlerror buffer addressable in a
 * build that was linked without metadata. */
#define X64_RT_BASE        0x06000000ULL
#define X64_RT_DLERROR_OFF 0x2000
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

/* Runtime-side state: reference counts (initial 1 for modules loaded at
 * startup, 0 for --lib preloads), the RTLD_GLOBAL set, and whether the
 * dlerror buffer currently holds a message. */
static u64 g_mod_ref[X64_MODULE_MAX];
static u64 g_mod_global[X64_MODULE_MAX];
static int g_mod_ref_ready;
static int g_err_set;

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

/* The guest address of the dlerror string buffer. The constant fallback is
 * only taken when the lifter did not emit @x64_rt_base; the M2 driver always
 * does. */
static i64 dlerror_guest_addr(void)
{
    if (&x64_rt_base != 0 && x64_rt_base != 0)
        return (i64)x64_rt_base + X64_RT_DLERROR_OFF;
    return (i64)X64_RT_BASE + X64_RT_DLERROR_OFF;
}

/* Copy a message plus its NUL into the guest-visible dlerror buffer, capped
 * at 255 bytes so a long path cannot overflow the 256-byte contract. */
static void set_error(const char *msg, int len)
{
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
    if (x64_mod_preload[id] == 0)
        return 1;
    return g_mod_global[id] != 0;
}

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
        if (id < 0)
            return dlopen_undefined(path);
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
    u64 addr;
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
    count = (int)x64_mod_count;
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
         * module 0 / the earliest dependency wins. */
        for (i = 0; i < (int)x64_sym_count; i++) {
            if (!str_eq(x64_sym_names[i], name))
                continue;
            id = (int)x64_sym_mod[i];
            if (id < 0 || id >= count)
                continue;
            if (!module_global(id))
                continue;
            return (i64)x64_sym_addr[i];
        }
    } else {
        int want = (int)(h - 1);
        for (i = 0; i < (int)x64_sym_count; i++) {
            if ((int)x64_sym_mod[i] != want)
                continue;
            if (str_eq(x64_sym_names[i], name))
                return (i64)x64_sym_addr[i];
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
    if (h == 0 || h == X64_HANDLE_NEXT || h > x64_mod_count) {
        (void)bad_handle_error("dlclose", h);
        return -1;
    }
    id = (int)(h - 1);
    if (g_mod_ref[id] > 0)
        g_mod_ref[id] = g_mod_ref[id] - 1;
    /* NODELETE: no munmap, no fini, no data reset. RTLD_GLOBAL membership
     * also stays: the module is still mapped and still in the process. */
    return 0;
}

X64_ENTRY_API i64 __x64_dlerror(void)
{
    i64 addr;

    if (!g_err_set)
        return 0;
    g_err_set = 0;
    addr = dlerror_guest_addr();
    return addr;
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
    __x64_host_exit(132);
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
#define X64_DIAG_FN_MAX  512 /* docs/m3-design.md §6.3: MAX_FUNCS_TOTAL */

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
    x64_check_range(buf, count);
    return __x64_host_fd_read((int)fd, x64_addr(buf, count), (int)count);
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
    return __x64_host_fd_write((int)fd, x64_addr(buf, count), (int)count);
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
    entries = (const unsigned char *)x64_addr(iov, count * X64_IOVEC_SIZE);
    for (i = 0; i < count; i++) {
        u64 base = load_u64_le(entries + i * X64_IOVEC_SIZE);
        u64 len = load_u64_le(entries + i * X64_IOVEC_SIZE + 8);
        int written;
        if (len == 0)
            continue;
        x64_check_range((i64)base, (i64)len);
        written = __x64_host_fd_write((int)fd, x64_addr((i64)base, (i64)len),
                                      (int)len);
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
    return __x64_host_fd_close((int)fd);
}

/* brk(2): the break starts at x64_heap_base and may move anywhere inside
 * [heap_base, heap_base + heap_size]. Outside that range Linux does not
 * report an error: it returns the old break unchanged. */
static u64 g_break;
static int g_break_ready;

static i64 sys_brk(i64 new_break)
{
    u64 base = x64_heap_base;
    u64 size = x64_heap_size;

    if (!g_break_ready) {
        g_break = base;
        g_break_ready = 1;
    }
    if ((u64)new_break < base || (u64)new_break - base > size)
        return (i64)g_break;
    g_break = (u64)new_break;
    return (i64)g_break;
}

/* mmap(2): anonymous private mappings only, bump-allocated inside
 * [mmap_base, mmap_base + mmap_size). The hint is ignored: the sandbox owns
 * the layout. A fixed table records the live mappings so munmap can release
 * them; freed address space is never reused (docs/wasm.md). */
#define X64_PAGE_SIZE   4096ULL
#define X64_MAP_PRIVATE 0x02ULL
#define X64_MAP_ANON    0x20ULL
#define X64_PROT_MASK   0x7ULL
#define X64_MAX_MAPS    64

static u64 g_mmap_used;
static int g_mmap_ready;
static u64 g_map_addr[X64_MAX_MAPS];
static u64 g_map_len[X64_MAX_MAPS];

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

    if (!g_mmap_ready) {
        g_mmap_used = 0;
        g_mmap_ready = 1;
    }
    size = x64_mmap_size;
    used = g_mmap_used;
    if (used > size || rounded > size - used)
        return X64_ENOMEM;

    for (i = 0; i < X64_MAX_MAPS; i++) {
        if (g_map_len[i] == 0) {
            slot = i;
            break;
        }
    }
    if (slot < 0)
        return X64_ENOMEM; /* mapping table exhausted */

    base = x64_mmap_base + used;
    g_map_addr[slot] = base;
    g_map_len[slot] = rounded;
    g_mmap_used = used + rounded;
    /* The windows start zero-initialized and are never reused, so a fresh
     * mapping needs no explicit clearing. */
    return (i64)base;
}

/* munmap(2): whole mappings only. Freeing half a mapping is not modelled and
 * is reported as -EINVAL instead of silently splitting it. */
static i64 sys_munmap(i64 addr, i64 len)
{
    int i;

    if (((u64)addr & (X64_PAGE_SIZE - 1)) != 0)
        return X64_EINVAL;
    if (len <= 0)
        return X64_EINVAL;
    for (i = 0; i < X64_MAX_MAPS; i++) {
        if (g_map_len[i] != 0 && g_map_addr[i] == (u64)addr) {
            if (g_map_len[i] != (u64)len)
                return X64_EINVAL;
            g_map_len[i] = 0; /* the address range stays burned */
            return 0;
        }
    }
    return X64_EINVAL;
}

/* clock_gettime(2): the guest timespec is { i64 sec, i64 nsec } (16 bytes).
 * Hosts expose CLOCK_REALTIME (0) and CLOCK_MONOTONIC (1). */
static i64 sys_clock_gettime(i64 clk, i64 ts)
{
    int ret;

    x64_check_range(ts, X64_TIMESPEC_SIZE);
    ret = __x64_host_clock_gettime((int)clk, x64_addr(ts, 8),
                                   x64_addr(ts + 8, 8));
    return ret < 0 ? (i64)ret : 0;
}

X64_ENTRY_API i64 __x64_syscall(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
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
    case X64_NR_MUNMAP:
        return sys_munmap(a1, a2);
    case X64_NR_BRK:
        return sys_brk(a1);
    case X64_NR_WRITEV:
        return sys_writev(a1, a2, a3);
    case X64_NR_GETPID:
        return __x64_host_getpid();
    case X64_NR_CLOCK_GETTIME:
        return sys_clock_gettime(a1, a2);
    case X64_NR_EXIT:
    case X64_NR_EXIT_GROUP:
        /* POSIX keeps the low 8 bits of the status; do it here so every host
         * (and the native reference) observes the same value. */
        __x64_host_exit((int)(a1 & 0xff));
        break;
    default:
        return X64_ENOSYS;
    }
    /* exit must never return; a host that lets it return lands here. */
    __builtin_trap();
    return X64_ENOSYS;
}
