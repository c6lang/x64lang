/* SPDX-License-Identifier: MIT */
/* fsgs: the FS/GS segment bases and the 0x64/0x65 overrides, on real code.
 *
 * This is the TLS shape a static glibc/musl program uses: arch_prctl(2)
 * installs a base, and every thread-pointer/canary access is `mov %fs:0x28,%rax`
 * or its store mirror. The fixture drives the whole contract and prints one
 * line per check, so the lifted run is compared byte-for-byte against the same
 * ELF executed natively:
 *
 *   arch_prctl(ARCH_SET_FS) + %fs:0x28 read (64- and 32-bit), base+disp read,
 *   the %fs:0x30 store, ARCH_GET_FS, and `lea %fs:...` (which must NOT add the
 *   base: LEA does not access memory);
 *   the same for GS: %gs:0x10 read, %gs:0x18 store, ARCH_GET_GS;
 *   the error paths: -EFAULT for an unmapped GET pointer, -EINVAL for an
 *   unknown code, -EPERM for a base at TASK_SIZE_MAX;
 *   the glibc pattern end to end: mmap a block, install it as FS, use it.
 *
 * The entry FS/GS bases are read first and restored before exit, so running
 * this binary natively leaves the host process exactly as it was found (the
 * lifted run starts both bases at 0). Addresses differ between the native and
 * lifted worlds, so only base-relative results are printed, never a base.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 *         -fno-stack-protector -fno-pic
 */
#define SYS_write 1
#define SYS_mmap 9
#define SYS_exit 60
#define SYS_arch_prctl 158

#define ARCH_SET_GS 0x1001
#define ARCH_SET_FS 0x1002
#define ARCH_GET_FS 0x1003
#define ARCH_GET_GS 0x1004

#define EPERM (-1)
#define EFAULT (-14)
#define EINVAL (-22)

#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20

/* The thread-local stand-in: static storage, so both the natively executed
 * ELF and the lifted guest address the same bytes through the same offsets.
 * The FS offsets exercised below are 0x28/0x30 (tls[5]/tls[6]) and the GS
 * offsets are 0x10/0x18 relative to &tls[8] (tls[10]/tls[11]). */
static unsigned long long tls[16] __attribute__((aligned(64)));

static char out[4096];
static unsigned long out_len;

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

static long arch(int code, void *addr)
{
    return syscall3(SYS_arch_prctl, (long)code, (long)addr, 0);
}

static void put_str(const char *s)
{
    while (*s != '\0' && out_len < sizeof(out) - 1)
        out[out_len++] = *s++;
}

static void put_hex(unsigned long long v)
{
    static const char digits[] = "0123456789abcdef";
    char buf[20];
    int i = 0;
    int shift;
    buf[i++] = '0';
    buf[i++] = 'x';
    shift = 60;
    while (shift >= 0) {
        buf[i++] = digits[(v >> shift) & 0xf];
        shift -= 4;
    }
    buf[i] = '\0';
    put_str(buf);
}

static void flush(void)
{
    unsigned long done = 0;
    while (done < out_len) {
        long n = syscall3(SYS_write, 1, (long)(out + done),
                          (long)(out_len - done));
        if (n <= 0)
            break;
        done += (unsigned long)n;
    }
    out_len = 0;
}

/* One boolean check: "name=ok" on success, "name=FAIL" plus the observed value
 * otherwise. Deterministic values use check_val so the native/lifted stdout
 * comparison also pins the numbers. */
static long check_flag(const char *name, int ok)
{
    put_str(name);
    put_str(ok ? "=ok\n" : "=FAIL\n");
    return ok ? 0 : 1;
}

static long check_val(const char *name, int ok, unsigned long long v)
{
    put_str(name);
    put_str(ok ? "=ok " : "=FAIL ");
    put_hex(v);
    put_str("\n");
    return ok ? 0 : 1;
}

/* The instructions under test. Every one of these is a form gcc emits for
 * ordinary TLS code: a disp32 with no base/index (the canary), a base+disp32
 * load, and a segment-prefixed lea. */
static unsigned long long fs_load_28(void)
{
    unsigned long long v;
    __asm__ volatile ("movq %%fs:0x28, %0" : "=r"(v));
    return v;
}

static unsigned int fs_load_28_32(void)
{
    unsigned int v;
    __asm__ volatile ("movl %%fs:0x28, %0" : "=r"(v));
    return v;
}

static unsigned long long fs_load_based(unsigned long long base)
{
    unsigned long long v;
    __asm__ volatile ("movq %%fs:0x28(%1), %0" : "=r"(v) : "r"(base));
    return v;
}

static void fs_store_30(unsigned long long v)
{
    __asm__ volatile ("movq %0, %%fs:0x30" : : "r"(v) : "memory");
}

static unsigned long long lea_fs(unsigned long long v)
{
    unsigned long long r;
    __asm__ volatile ("leaq %%fs:0x10(%1), %0" : "=r"(r) : "r"(v));
    return r;
}

static unsigned long long gs_load_10(void)
{
    unsigned long long v;
    __asm__ volatile ("movq %%gs:0x10, %0" : "=r"(v));
    return v;
}

static void gs_store_18(unsigned long long v)
{
    __asm__ volatile ("movq %0, %%gs:0x18" : : "r"(v) : "memory");
}

long _start(void)
{
    long failures = 0;
    long r;
    unsigned long long fs_base = 0;
    unsigned long long gs_base = 0;
    unsigned long long got = 0;
    /* Restored before exit so the native reference does not perturb the host
     * process it runs in. */
    unsigned long long saved_fs = 0;
    unsigned long long saved_gs = 0;
    int have_fs = arch(ARCH_GET_FS, &saved_fs) == 0;
    int have_gs = arch(ARCH_GET_GS, &saved_gs) == 0;

    /* 1. install the TLS block as the FS base and read through it. */
    fs_base = (unsigned long long)(unsigned long)&tls[0];
    failures += check_flag("set_fs", arch(ARCH_SET_FS, (void *)fs_base) == 0);
    tls[5] = 0x1122334455667788ULL;      /* fs:0x28 */
    failures += check_val("fs_load_28", fs_load_28() == tls[5], fs_load_28());
    failures += check_val("fs_load_28_32", fs_load_28_32() == 0x55667788u,
                          (unsigned long long)fs_load_28_32());
    failures += check_val("fs_load_based", fs_load_based(0) == tls[5],
                          fs_load_based(0));
    /* lea computes an address; hardware ignores the FS override on it, so the
     * result is 0x10+v with no base added. GAS warns "segment override on
     * `lea' is ineffectual" while assembling this, which is the same fact. */
    failures += check_val("lea_fs_no_base", lea_fs(0x100) == 0x110, lea_fs(0x100));
    /* The store mirror writes through the same base. */
    fs_store_30(0xaabbccddeeff0011ULL);  /* fs:0x30 -> tls[6] */
    failures += check_val("fs_store_30", tls[6] == 0xaabbccddeeff0011ULL, tls[6]);
    r = arch(ARCH_GET_FS, &got);
    failures += check_flag("get_fs", r == 0 && got == fs_base);

    /* 2. the same contract for GS. */
    gs_base = (unsigned long long)(unsigned long)&tls[8];
    failures += check_flag("set_gs", arch(ARCH_SET_GS, (void *)gs_base) == 0);
    tls[10] = 0x0102030405060708ULL;     /* gs:0x10 */
    failures += check_val("gs_load_10", gs_load_10() == tls[10], gs_load_10());
    gs_store_18(0x0f0e0d0c0b0a0908ULL); /* gs:0x18 -> tls[11] */
    failures += check_val("gs_store_18", tls[11] == 0x0f0e0d0c0b0a0908ULL,
                          tls[11]);
    got = 0;
    r = arch(ARCH_GET_GS, &got);
    failures += check_flag("get_gs", r == 0 && got == gs_base);

    /* 3. the error paths, exactly as Linux answers them. */
    failures += check_flag("get_fs_bad_ptr",
                           arch(ARCH_GET_FS, (void *)0x28) == EFAULT);
    failures += check_flag("get_gs_bad_ptr",
                           arch(ARCH_GET_GS, (void *)0x28) == EFAULT);
    failures += check_flag("bad_code", arch(0x1234, (void *)&got) == EINVAL);
    failures += check_flag("set_fs_high",
                           arch(ARCH_SET_FS, (void *)0x0000800000000000ULL)
                               == EPERM);
    /* A failed SET must not have moved the base. */
    got = 0;
    r = arch(ARCH_GET_FS, &got);
    failures += check_flag("set_fs_high_kept", r == 0 && got == fs_base);

    /* 4. the glibc pattern: mmap a TLS block, install it, use it. This is what
     * a static glibc startup does (__libc_setup_tls -> mmap + ARCH_SET_FS), so
     * the base here lives in the mmap window, not in the image. */
    long blk = syscall6(SYS_mmap, 0, 4096, PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    failures += check_flag("mmap_ok", blk > 0 && blk != -1);
    if (blk > 0) {
        unsigned long long *words = (unsigned long long *)blk;
        failures += check_flag("set_fs_mmap",
                              arch(ARCH_SET_FS, (void *)blk) == 0);
        words[5] = 0xdeadbeefcafebabeULL;    /* fs:0x28 of the mapping */
        failures += check_val("fs_load_mmap", fs_load_28() == words[5],
                              fs_load_28());
        fs_store_30(0x0123456789abcdefULL);
        failures += check_val("fs_store_mmap", words[6] == 0x0123456789abcdefULL,
                              words[6]);
        got = 0;
        r = arch(ARCH_GET_FS, &got);
        failures += check_flag("get_fs_mmap", r == 0 && got != 0);
    }

    /* 5. put the entry bases back and report the failure count as the exit
     * status (0 on success, which is what tests/run.sh compares). */
    if (have_fs)
        arch(ARCH_SET_FS, (void *)saved_fs);
    if (have_gs)
        arch(ARCH_SET_GS, (void *)saved_gs);
    flush();
    syscall3(SYS_exit, failures, 0, 0);
    __builtin_unreachable();
    return failures;
}
