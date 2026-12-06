/* SPDX-License-Identifier: MIT */
/* mprotect.c — x86-64 syscall 10 (mprotect): argument validation and the
 * non-faulting permission transitions.
 *
 * This user-mode model has no MMU: the runtime keeps a software page-permission
 * table and enforces read/write access at every guest load/store. This fixture
 * deliberately exercises only the non-faulting half (the faulting half lives in
 * tests/fixtures/mprotect_sw.c); it pins the syscall's validation contract and
 * the PROT_READ -> PROT_READ|PROT_WRITE round trip.
 *
 *   1. mmap(PROT_READ|PROT_WRITE), store, mprotect(PROT_READ), load succeeds
 *      (the page is readable on both the real kernel and the model);
 *   2. mprotect(PROT_READ|PROT_WRITE) again, store and load succeed;
 *   3. mprotect(len == 0) returns 0;
 *   4. a misaligned addr returns -EINVAL;
 *   5. a prot with an unknown bit returns -EINVAL (0x10 and a bit above 32);
 *   6. an addr+len that wraps 64 bits returns -EINVAL.
 *
 * Every record is printed as `tag:16-hex-digits`; _start exits 0. The gcc
 * build is the native reference, the lifted IR is linked with the runtime on
 * native x86-64 and wasm32, and all three stdout streams must be identical.
 *
 * One kernel difference is handled explicitly. Linux rejects a huge length
 * (the only way to make addr+len wrap on x86-64) with -ENOMEM before it
 * diagnoses the wrap; this model's documented contract is -EINVAL. A separate
 * native-reference build with MPROTECT_NATIVE_ORACLE defined substitutes the
 * documented -EINVAL for that single record, so the three outputs stay
 * comparable without pretending the host kernel answers EINVAL. The fixture
 * that gets lifted never defines the macro; see tests/run.sh §8n.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_mmap 9
#define SYS_mprotect 10
#define SYS_exit 60

#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20

static char obuf[1024];
static unsigned int olen = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf),
                        "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void oputc(unsigned int c)
{
    obuf[olen] = (char)c;
    olen = olen + 1;
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        oputc((unsigned int)(d < 10 ? '0' + d : 'a' + d - 10));
        i = i - 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0) {
        oputc((unsigned int)*s);
        s = s + 1;
    }
}

/* tag:value -- 16 hex digits, flushed so a later fault cannot hide it. */
static void orec(const char *tag, unsigned long v)
{
    ostr(tag);
    oputc(':');
    ohex(v);
    oputc('\n');
    oflush();
}

static long raw_mmap(void *addr, unsigned long len, unsigned long prot,
                     unsigned long flags, long fd, unsigned long off)
{
    long ret;
    register long r10 __asm__("r10") = (long)flags;
    register long r8 __asm__("r8") = fd;
    register long r9 __asm__("r9") = (long)off;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_mmap), "D"(addr), "S"(len), "d"(prot),
                        "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}

static long raw_mprotect(unsigned long addr, unsigned long len,
                         unsigned long prot)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_mprotect), "D"(addr), "S"(len),
                        "d"(prot)
                      : "rcx", "r11", "memory");
    return ret;
}

/* The overflow record. Only the native-reference build goes through the
 * oracle; the fixture that is lifted always issues the real syscall. */
static long overflow_mprotect(unsigned long addr, unsigned long len)
{
#if defined(MPROTECT_NATIVE_ORACLE)
    if (len > ~0UL - addr)
        return -22; /* docs/semantics.md §7: the model's documented answer */
#endif
    return raw_mprotect(addr, len, PROT_READ);
}

int _start(void)
{
    volatile unsigned char *p;
    long rc;

    p = (volatile unsigned char *)raw_mmap(0, 4096, PROT_READ | PROT_WRITE,
                                           MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if ((long)p <= 0) {
        orec("mmap", (unsigned long)(long)p);
        rc = 1;
    } else {
        ostr("mmap:ok\n");
        oflush();

        p[0] = 0x42;
        orec("store", (unsigned long)p[0]);

        rc = raw_mprotect((unsigned long)p, 4096, PROT_READ);
        orec("prot-r", (unsigned long)rc);
        orec("load", (unsigned long)p[0]);

        rc = raw_mprotect((unsigned long)p, 4096, PROT_READ | PROT_WRITE);
        orec("prot-rw", (unsigned long)rc);
        p[0] = 0x43;
        orec("store2", (unsigned long)p[0]);
        orec("load2", (unsigned long)p[0]);

        rc = raw_mprotect((unsigned long)p, 0, PROT_READ);
        orec("len0", (unsigned long)rc);
        rc = raw_mprotect((unsigned long)p + 1, 4096, PROT_READ);
        orec("misalign", (unsigned long)rc);
        rc = raw_mprotect((unsigned long)p, 4096, PROT_READ | 0x10UL);
        orec("badprot", (unsigned long)rc);
        rc = raw_mprotect((unsigned long)p, 4096,
                          PROT_READ | 0x100000000UL);
        orec("highprot", (unsigned long)rc);
        rc = overflow_mprotect(0xfffffffffffff000UL, 0x2000UL);
        orec("overflow", (unsigned long)rc);
        rc = 0;
    }

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(rc)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
