/* SPDX-License-Identifier: MIT */
/* tls.c -- static TLS in one static non-PIE x86-64 executable.
 *
 * fsgs.c covers the *mechanism* (`arch_prctl(ARCH_SET_FS)` plus `%fs:`/`%gs:`
 * overrides) against a hand-built block. This fixture covers the *ELF* part:
 * the three `__thread` variables below put a PT_TLS segment in the image, so
 * the linker creates a variant-II TLS block, resolves the TPOFF64 of every
 * access to a link-time constant, and the runtime has to lay out a TLS window
 * for it. A program without PT_TLS (every other fixture) never exercises that.
 *
 * The fixture plays the loader's part for the block itself: it mmaps a page,
 * puts TP at its end, and calls ARCH_SET_FS. That is enough because the
 * *addressing* is what is being compared -- a wrong TPOFF, a block that is not
 * where TP says it is, or a 64-bit access split into the wrong width all move
 * the bytes below. The `.tdata` *initialiser* (7-style copy from the PT_TLS
 * file image) is the runtime's x64_load_tls job and is deliberately not
 * printed: a native `-nostdlib` run has no loader step that copies it, so
 * printing it would make the native reference the odd one out.
 *
 * Every printed number is a link-time constant or a value this fixture wrote
 * through the segment base, so the native run and the lifted run must agree
 * byte for byte:
 *   off_data/off_zero/off_bytes  TP - &var (the TPOFF64 magnitude)
 *   in_block                     1 when all three land inside [base, TP)
 *   data/zero/b0/b15             read back through %fs after the stores
 *   untouched                    1 when the untouched .tbss byte stayed 0
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 *         -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
#define SYS_exit 60
#define SYS_mmap 9
#define SYS_arch_prctl 158

#define ARCH_SET_FS 0x1002

#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20

#define PAGE 4096UL

typedef unsigned long long u64;

/* volatile keeps gcc from folding a copy of the stored constant into the print
 * and dropping the %fs-relative access this fixture exists to exercise. */
static volatile __thread u64 tls_data = 0x1122334455667788ULL;
static volatile __thread u64 tls_zero;
static volatile __thread unsigned char tls_bytes[16];

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static long syscall6(long nr, long a1, long a2, long a3, long a4, long a5,
                     long a6)
{
    long ret;
    register long r10 __asm__("r10") = a4;
    register long r8 __asm__("r8") = a5;
    register long r9 __asm__("r9") = a6;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3),
                        "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}

static void put(const void *p, unsigned long n)
{
    (void)syscall3(SYS_write, 1L, (long)p, (long)n);
}

static void put_str(const char *s)
{
    unsigned long n = 0;
    while (s[n] != '\0')
        n++;
    put(s, n);
}

static void put_hex(u64 v)
{
    static const char hex[] = "0123456789abcdef";
    char b[16];
    int i;
    for (i = 15; i >= 0; i--) {
        b[i] = hex[v & 15u];
        v >>= 4;
    }
    put(b, sizeof(b));
}

static __attribute__((noreturn)) void exit_now(unsigned long code)
{
    (void)syscall3(SYS_exit, (long)code, 0L, 0L);
    __builtin_unreachable();
}

void _start(void)
{
    long ret;
    unsigned long base;
    u64 tp;
    u64 in_block;

    /* Two pages: the second one holds the TCB head at TP, the first one the
     * link-time-allocated TLS block below TP (variant II). */
    ret = syscall6(SYS_mmap, 0L, (long)(2 * PAGE),
                   (long)(PROT_READ | PROT_WRITE),
                   (long)(MAP_PRIVATE | MAP_ANONYMOUS), -1L, 0L);
    if (ret < 0)
        exit_now(90);
    base = (unsigned long)ret;

    tp = (u64)base + PAGE;
    /* The TCB's first word is the self pointer: `&tls_var` is compiled as
     * `%fs:0 + TPOFF`, so this is what makes the address of a __thread
     * variable meaningful without a libc. */
    *(u64 *)tp = tp;

    ret = syscall3(SYS_arch_prctl, (long)ARCH_SET_FS, (long)tp, 0L);
    if (ret != 0)
        exit_now(91);

    tls_data = 0x0123456789abcdefULL;
    tls_zero = 0xffULL;
    tls_bytes[0] = 0x11;
    tls_bytes[15] = 0xff;

    in_block = ((u64)&tls_data >= (u64)base && (u64)&tls_data < tp
                && (u64)&tls_zero >= (u64)base && (u64)&tls_zero < tp
                && (u64)&tls_bytes >= (u64)base && (u64)&tls_bytes < tp) ? 1u : 0u;

    put_str("off_data=");
    put_hex(tp - (u64)&tls_data);
    put_str("\noff_zero=");
    put_hex(tp - (u64)&tls_zero);
    put_str("\noff_bytes=");
    put_hex(tp - (u64)&tls_bytes);
    put_str("\nin_block=");
    put_hex(in_block);
    put_str("\ndata=");
    put_hex(tls_data);
    put_str("\nzero=");
    put_hex(tls_zero);
    put_str("\nb0=");
    put_hex(tls_bytes[0]);
    put_str("\nb15=");
    put_hex(tls_bytes[15]);
    put_str("\nuntouched=");
    put_hex(tls_bytes[7] == 0 ? 1u : 0u);
    put_str("\n");

    exit_now(0);
}
