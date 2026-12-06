/* SPDX-License-Identifier: MIT */
/* segpfx: the legacy CS/DS/ES/SS segment prefixes (0x26/0x2e/0x36/0x3e) and
 * the FS/GS prefix combinations, on real code.
 *
 * In 64-bit mode only FS and GS still carry a base; the other four segment
 * registers have base 0, so their prefixes are legal and consumed but never
 * change an effective address. This fixture pins exactly that, from both
 * sides:
 *
 *   - a CS/DS/ES/SS-prefixed load or store must produce the same address as
 *     the unprefixed form (their bases are 0, so a lifter that invented a base
 *     would diverge here);
 *   - an FS/GS prefix still adds its context base, in either prefix order and
 *     even when CS/DS/ES/SS bytes appear before or after it -- those bytes are
 *     ignored, never a cancellation (`2e 64` and `64 2e` are both FS);
 *   - when both FS and GS appear the LAST one wins, which is what the CPU
 *     does (`64 65` reads through GS, `65 64` through FS). Probed on real
 *     hardware, not inferred;
 *   - the NOP spellings gcc/glibc padding contains, including the 11-byte
 *     `66 66 2e 0f 1f 84 00 00 00 00 00` that is emitted between functions,
 *     run without changing any register;
 *   - the CET NOTRACK spellings `3e ff /2` and `3e ff /4` behave as the plain
 *     indirect call/jmp they are outside a CET-enforcing process.
 *
 * The fixture prints one line per check as "<name> got=<hex> want=<hex>", so
 * the native run and the lifted run are compared byte for byte and the `want`
 * column also states the architecture's answer on its own. Addresses differ
 * between the native and lifted worlds, so only values are printed, never a
 * base or an address.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 *         -fno-stack-protector -fno-pic
 */
#define SYS_write 1
#define SYS_exit 60
#define SYS_arch_prctl 158

#define ARCH_SET_GS 0x1001
#define ARCH_SET_FS 0x1002

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static char out[8192];
static unsigned long out_len;

static void flush(void)
{
    syscall3(SYS_write, 1, (long)out, (long)out_len);
    out_len = 0;
}

static void putc_(char c) { out[out_len++] = c; }

static void puts_(const char *s)
{
    unsigned long i = 0;
    while (s[i])
        putc_(s[i++]);
}

static void puthex(unsigned long long v)
{
    int i;
    for (i = 15; i >= 0; i--)
        putc_("0123456789abcdef"[(v >> (i * 4)) & 0xf]);
}

static unsigned long failures;

/* One check: the value the prefix actually produced, and the value it must
 * produce in 64-bit mode. Both are printed, so the native-vs-lifted diff
 * compares the same columns and a reader can see the rule. */
static void check(const char *name, unsigned long long got,
                  unsigned long long want)
{
    puts_(name);
    puts_(" got=");
    puthex(got);
    puts_(" want=");
    puthex(want);
    putc_('\n');
    flush();
    if (got != want)
        failures++;
}

static long arch(int code, void *addr)
{
    return syscall3(SYS_arch_prctl, code, (long)addr, 0);
}

/* Three 8-byte cells, each in its own segment when a base is installed. */
static unsigned long long fsbuf[8] __attribute__((aligned(64)));
static unsigned long long gsbuf[8] __attribute__((aligned(64)));
static unsigned long long plain[8] __attribute__((aligned(64)));

#define FSV 0x1111111111111111ULL
#define GSV 0x2222222222222222ULL
#define PLV 0x3333333333333333ULL

/* REX.W movq (%rax),%rax with the prefix run under test in front of it.  rax
 * is a read-write operand because the encoding hard-codes it as both the base
 * and the destination. */
#define LD(name, bytes)                                                       \
    static unsigned long long name(unsigned long long *p)                     \
    {                                                                         \
        unsigned long long v = (unsigned long long)p;                         \
        __asm__ volatile (bytes : "+a"(v) : : "memory");                      \
        return v;                                                             \
    }

LD(ld_plain,    ".byte 0x48, 0x8b, 0x00")
LD(ld_cs,       ".byte 0x2e, 0x48, 0x8b, 0x00")
LD(ld_ss,       ".byte 0x36, 0x48, 0x8b, 0x00")
LD(ld_ds,       ".byte 0x3e, 0x48, 0x8b, 0x00")
LD(ld_es,       ".byte 0x26, 0x48, 0x8b, 0x00")
LD(ld_cs_ds,    ".byte 0x2e, 0x3e, 0x48, 0x8b, 0x00")
LD(ld_cs_cs,    ".byte 0x2e, 0x2e, 0x48, 0x8b, 0x00")
/* The 32-bit forms, and a REX killed by a later legacy prefix: `48 2e` is
 * `2e` alone, so the load is 32 bits and the upper half is zero. */
LD(ld_cs_32,    ".byte 0x2e, 0x8b, 0x00")
LD(ld_rex_cs,   ".byte 0x48, 0x2e, 0x8b, 0x00")
LD(ld_rex_fs32, ".byte 0x48, 0x64, 0x8b, 0x00")

/* FS/GS with a CS/DS/ES/SS byte in front, behind, or on both sides. */
LD(ld_cs_fs,    ".byte 0x2e, 0x64, 0x48, 0x8b, 0x00")
LD(ld_fs_cs,    ".byte 0x64, 0x2e, 0x48, 0x8b, 0x00")
LD(ld_ds_gs,    ".byte 0x3e, 0x65, 0x48, 0x8b, 0x00")
LD(ld_gs_ds,    ".byte 0x65, 0x3e, 0x48, 0x8b, 0x00")
LD(ld_es_fs,    ".byte 0x26, 0x64, 0x48, 0x8b, 0x00")
LD(ld_ss_gs,    ".byte 0x36, 0x65, 0x48, 0x8b, 0x00")
/* Both base-carrying prefixes: the last one wins. */
LD(ld_fs_gs,    ".byte 0x64, 0x65, 0x48, 0x8b, 0x00")
LD(ld_gs_fs,    ".byte 0x65, 0x64, 0x48, 0x8b, 0x00")
LD(ld_fs_gs_cs, ".byte 0x64, 0x65, 0x2e, 0x48, 0x8b, 0x00")
LD(ld_cs_fs_gs, ".byte 0x2e, 0x64, 0x65, 0x48, 0x8b, 0x00")
LD(ld_ds_fs_gs_ds, ".byte 0x3e, 0x64, 0x65, 0x3e, 0x48, 0x8b, 0x00")

/* Stores: (%rax) <- rdx, with the prefix run under test. */
static void st_plain(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }
static void st_cs(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x2e, 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }
static void st_ds(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x3e, 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }
static void st_es(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x26, 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }
static void st_ss(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x36, 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }
static void st_cs_after_fs(unsigned long long *p, unsigned long long v)
{ __asm__ volatile (".byte 0x64, 0x2e, 0x48, 0x89, 0x10" : : "a"(p), "d"(v) : "memory"); }

/* NOP spellings. `nop_span` is the padding gcc and glibc actually lay down
 * between functions; the 11-byte long NOP with the CS prefix is the exact run
 * that a real static binary (uya-agent) contains. A wrong length here would
 * corrupt the following instructions, so the sentinel after them is printed. */
static unsigned long nop_span(void)
{
    __asm__ volatile (".byte 0x2e, 0x3e, 0x90");
    __asm__ volatile (".byte 0x66, 0x66, 0x2e, 0x0f, 0x1f, 0x84, 0x00,"
                      " 0x00, 0x00, 0x00, 0x00");
    __asm__ volatile (".byte 0x2e, 0x0f, 0x1f, 0x40, 0x00");
    __asm__ volatile (".byte 0x3e, 0x0f, 0x1f, 0x44, 0x00, 0x00");
    __asm__ volatile (".byte 0x2e, 0x2e, 0x90");
    return 0x5a5a5a5a5a5a5a5aULL;
}

/* The CET NOTRACK spellings. Outside a CET-enforcing process 0x3e is just the
 * segment prefix in front of a plain indirect branch, so both of these must run
 * the target. */
static unsigned long long target_value;
/* noinline keeps a real direct call edge in _start. An indirect target the
 * lifter cannot see is not lifted, and then the M2 dispatcher traps reason 4
 * for a reason that has nothing to do with the prefix under test. */
static __attribute__((noinline)) void notrack_target(void)
{ target_value = 0xfeedfacecafebeefULL; }
static void notrack_call(void)
{ __asm__ volatile (".byte 0x3e, 0xff, 0xd0" : : "a"(notrack_target) : "memory"); }
static void __attribute__((noinline)) notrack_jmp(void)
{ __asm__ volatile (".byte 0x3e, 0xff, 0xe0" : : "a"(notrack_target) : "memory"); }

void _start(void)
{
    if (arch(ARCH_SET_FS, fsbuf) != 0 || arch(ARCH_SET_GS, gsbuf) != 0) {
        puts_("arch_prctl failed\n");
        flush();
        syscall3(SYS_exit, 1, 0, 0);
    }
    fsbuf[0] = FSV;
    gsbuf[0] = GSV;
    plain[0] = PLV;

    /* 1. CS/DS/ES/SS alone: no base, so the value is the unprefixed one. */
    check("plain", ld_plain(plain), PLV);
    check("cs", ld_cs(plain), PLV);
    check("ss", ld_ss(plain), PLV);
    check("ds", ld_ds(plain), PLV);
    check("es", ld_es(plain), PLV);
    check("cs_ds", ld_cs_ds(plain), PLV);
    check("cs_cs", ld_cs_cs(plain), PLV);
    check("cs32", ld_cs_32(plain), PLV & 0xffffffffULL);
    /* A legacy prefix after the REX kills it, so these are 32-bit loads too
     * (the FS one still adds its base). */
    check("rex_cs32", ld_rex_cs(plain), PLV & 0xffffffffULL);
    check("rex_fs32", ld_rex_fs32(0), FSV & 0xffffffffULL);

    /* 2. FS/GS survive a CS/DS/ES/SS byte on either side. */
    check("cs_fs", ld_cs_fs(0), FSV);
    check("fs_cs", ld_fs_cs(0), FSV);
    check("ds_gs", ld_ds_gs(0), GSV);
    check("gs_ds", ld_gs_ds(0), GSV);
    check("es_fs", ld_es_fs(0), FSV);
    check("ss_gs", ld_ss_gs(0), GSV);

    /* 3. FS+GS on one instruction: the last one wins, and a CS/DS byte does
     * not change that. */
    check("fs_gs", ld_fs_gs(0), GSV);
    check("gs_fs", ld_gs_fs(0), FSV);
    check("fs_gs_cs", ld_fs_gs_cs(0), GSV);
    check("cs_fs_gs", ld_cs_fs_gs(0), GSV);
    check("ds_fs_gs_ds", ld_ds_fs_gs_ds(0), GSV);

    /* 4. Stores: the destination address follows the same rule. */
    plain[0] = 0;
    st_plain(plain, 0xaaaa000000000001ULL);
    check("store_plain", plain[0], 0xaaaa000000000001ULL);
    st_cs(plain, 0xaaaa000000000002ULL);
    check("store_cs", plain[0], 0xaaaa000000000002ULL);
    st_ds(plain, 0xaaaa000000000003ULL);
    check("store_ds", plain[0], 0xaaaa000000000003ULL);
    st_es(plain, 0xaaaa000000000004ULL);
    check("store_es", plain[0], 0xaaaa000000000004ULL);
    st_ss(plain, 0xaaaa000000000005ULL);
    check("store_ss", plain[0], 0xaaaa000000000005ULL);
    fsbuf[0] = 0;
    st_cs_after_fs(0, 0xaaaa000000000006ULL);
    check("store_cs_fs", fsbuf[0], 0xaaaa000000000006ULL);

    /* 5. The NOP padding runs and control reaches the sentinel. */
    check("nop_span", nop_span(), 0x5a5a5a5a5a5a5a5aULL);

    /* 6. NOTRACK spellings behave as plain indirect branches here. The direct
     * call is not decoration: an indirect target must be lifted for the M2
     * dispatcher to know it, and the reachable set is grown from direct calls,
     * so the callee is anchored here exactly as the M2 indirect fixture
     * anchors its target. */
    notrack_target();
    check("notrack_direct", *(volatile unsigned long long *)&target_value,
          0xfeedfacecafebeefULL);
    target_value = 0;
    notrack_call();
    check("notrack_call", *(volatile unsigned long long *)&target_value,
          0xfeedfacecafebeefULL);
    target_value = 0;
    notrack_jmp();
    check("notrack_jmp", *(volatile unsigned long long *)&target_value,
          0xfeedfacecafebeefULL);

    puts_("failures=");
    puthex(failures);
    putc_('\n');
    flush();
    syscall3(SYS_exit, (long)failures, 0, 0);
    for (;;)
        ;
}
