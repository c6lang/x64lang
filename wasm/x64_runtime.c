/* SPDX-License-Identifier: MIT */
/* wasm/x64_runtime.c — syscall runtime shared by wasm32 and native x86-64. */

/*
 * One source, two builds:
 *
 *   wasm32      real execution; the six host services below are imports from
 *               wasm module "env" and are supplied by host-node.mjs or
 *               host-worker.mjs.
 *   native      differential reference; the same six host services are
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
 */

typedef unsigned long long u64;
typedef long long i64;

/* Size type for the libcall-shaped memcpy/memset.  `unsigned long` is 64-bit
 * on x86-64 and 32-bit on wasm32, which is exactly the size_t LLVM uses when
 * it lowers an i64 memcpy intrinsic into a libcall on each target. */
typedef unsigned long x64_size;

/* The native reference is linked with `-Wl,-e,_start`, i.e. a C function is
 * the ELF entry.  The kernel enters with a 16-byte aligned rsp, while the C
 * ABI expects the call-shaped 8 mod 16; without realignment an aligned SSE
 * spill in this file could fault for reasons that have nothing to do with the
 * guest.  Re-align at every boundary the lifted code can call.  wasm32 has no
 * such constraint, so the attribute is native-only. */
#if defined(__wasm__)
#define X64_ENTRY_API
#else
#define X64_ENTRY_API __attribute__((force_align_arg_pointer))
#endif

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
 * Host interface: six services, no libc.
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

#else /* native x86-64 reference */

static long raw_syscall(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

int __x64_host_fd_write(int fd, void *ptr, int len)
{
    return (int)raw_syscall(X64_NR_WRITE, fd, (long)ptr, len);
}

int __x64_host_fd_read(int fd, void *ptr, int len)
{
    return (int)raw_syscall(X64_NR_READ, fd, (long)ptr, len);
}

int __x64_host_fd_close(int fd)
{
    return (int)raw_syscall(X64_NR_CLOSE, fd, 0, 0);
}

/* aarch64/other hosts are out of scope for M1; the differential reference is
 * x86-64 Linux, the same architecture the guest was built for. */
int __x64_host_clock_gettime(int clk, void *sec, void *nsec)
{
    /* CLOCK_REALTIME and CLOCK_MONOTONIC are the two the sandbox exposes; a
     * wasm host can answer both without process CPU accounting. */
    long ts[2];
    long ret;
    if (clk != 0 && clk != 1)
        return X64_EINVAL;
    ret = raw_syscall(X64_NR_CLOCK_GETTIME, clk, (long)&ts[0], 0);
    if (ret < 0)
        return (int)ret;
    *(i64 *)sec = (i64)ts[0];
    *(i64 *)nsec = (i64)ts[1];
    return 0;
}

int __x64_host_getpid(void)
{
    return (int)raw_syscall(X64_NR_GETPID, 0, 0, 0);
}

void __x64_host_exit(int code)
{
    raw_syscall(X64_NR_EXIT_GROUP, code, 0, 0);
    /* exit_group does not return; the trap guards a broken host. */
    __builtin_trap();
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
