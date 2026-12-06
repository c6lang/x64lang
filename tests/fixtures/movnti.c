/* SPDX-License-Identifier: MIT */
/* movnti.c — 0f c3: the non-temporal GPR store (MOVNTI).
 *
 * The decoder used to stop at `unsupported two-byte opcode 0x0f c3`, so a real
 * stripped static busybox could not be lifted: musl's memset streams its
 * large-size path through movnti, and any function that calls memset carries
 * that instruction in its reachable body. This fixture executes the exact
 * bytes the lift must now claim and requires the native run, the lifted native
 * run and the lifted wasm32 run to produce byte-for-byte the same stdout and
 * exit status.
 *
 * Every probe fills a 32-byte buffer with 0xa5, sets a known flag state
 * (`cmp $0, %ebx` with %ebx = 0x11223344: CF=0, ZF=0, SF=0, OF=0, PF=1),
 * performs one store, and prints the flags plus the first 16 bytes of the
 * buffer. The store must land at exactly the encoded width and effective
 * address, and it must leave all five flags alone:
 *
 *   store32            0f c3 07       movnti %eax,(%rdi)      4 bytes at 0
 *   store64            48 0f c3 07    movnti %rax,(%rdi)      8 bytes at 0
 *   store32_disp       0f c3 47 08    movnti %eax,0x8(%rdi)   4 bytes at 8
 *   store32_unaligned  0f c3 47 01    movnti %eax,1(%rdi)     4 bytes at 1
 *   store32_rexr       44 0f c3 07    movnti %r8d,(%rdi)      REX.R source
 *   store32_rexb       41 0f c3 07    movnti %eax,(%r15)      REX.B base
 *
 * The unaligned record is architectural, not padding: a non-temporal store has
 * no alignment requirement, and a lifter that routed it through an aligned
 * access path would fault the guest. The 64-bit form pins REX.W: without it
 * the same opcode stores four bytes, so a decoder that ignored REX.W would
 * leave the high half of the buffer untouched. REX.R and REX.B pin that the
 * register extensions are read from the right field (ModRM.reg is the source,
 * ModRM.r/m the destination).
 *
 * The three #UD spellings (0x66, ModRM.mod = 3 and LOCK) SIGILL on hardware
 * and are pinned by the decoder's unit tests instead: a fixture cannot execute
 * them.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[512];
static unsigned int olen = 0;

/* volatile so every reload is a real memory access: the point of the record is
 * the bytes the store left behind, not a constant the compiler folded. */
static volatile unsigned char buf[32] __attribute__((aligned(16)));

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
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

/* The five arithmetic flags the store must not touch, packed as bits 0..4. */
static unsigned long flagbits(unsigned char o, unsigned char cf, unsigned char zf,
                              unsigned char sf, unsigned char pf)
{
    return (unsigned long)(((unsigned int)o << 0) | ((unsigned int)cf << 1)
                           | ((unsigned int)zf << 2) | ((unsigned int)sf << 3)
                           | ((unsigned int)pf << 4));
}

/* tag:<flags> <buf[0..7]> <buf[8..15]> -- two 16-digit hex fields, flushed. */
static void orec(const char *tag, unsigned long fl, unsigned long lo,
                 unsigned long hi)
{
    ostr(tag);
    oputc(':');
    ohex(fl);
    oputc(' ');
    ohex(lo);
    oputc(' ');
    ohex(hi);
    oputc('\n');
    oflush();
}

/* Refill and read back the buffer around one store. */
static void obegin(void)
{
    unsigned int i = 0;
    while (i < 32) {
        buf[i] = 0xa5;
        i = i + 1;
    }
}

static void oend(const char *tag, unsigned char o, unsigned char cf,
                 unsigned char zf, unsigned char sf, unsigned char pf)
{
    unsigned long lo = *(volatile unsigned long *)&buf[0];
    unsigned long hi = *(volatile unsigned long *)&buf[8];
    orec(tag, flagbits(o, cf, zf, sf, pf), lo, hi);
}

/* 0f c3 07: the 32-bit store, the form musl's memset uses in this image. */
static void probe_store32(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    obegin();
    __asm__ volatile (
        "movq %5, %%rdi\n\t"
        "movl $0x11223344, %%eax\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x0f,0xc3,0x07\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base)
        : "rax", "rbx", "rcx", "rdi", "cc", "memory");
    oend("store32", o, cf, zf, sf, pf);
}

/* 48 0f c3 07: REX.W makes the same opcode an 8-byte store. */
static void probe_store64(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    unsigned long v = 0x1122334455667788UL;
    obegin();
    __asm__ volatile (
        "movq %5, %%rdi\n\t"
        "movq %6, %%rax\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x48,0x0f,0xc3,0x07\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base), "r"(v)
        : "rax", "rbx", "rcx", "rdi", "cc", "memory");
    oend("store64", o, cf, zf, sf, pf);
}

/* 0f c3 47 10: the disp8 is part of the destination's effective address. */
static void probe_store32_disp(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    obegin();
    __asm__ volatile (
        "movq %5, %%rdi\n\t"
        "movl $0x11223344, %%eax\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x0f,0xc3,0x47,0x08\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base)
        : "rax", "rbx", "rcx", "rdi", "cc", "memory");
    oend("store32_disp", o, cf, zf, sf, pf);
}

/* 0f c3 47 01: an unaligned destination is legal for a non-temporal store. */
static void probe_store32_unaligned(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    obegin();
    __asm__ volatile (
        "movq %5, %%rdi\n\t"
        "movl $0x11223344, %%eax\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x0f,0xc3,0x47,0x01\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base)
        : "rax", "rbx", "rcx", "rdi", "cc", "memory");
    oend("store32_unaligned", o, cf, zf, sf, pf);
}

/* 44 0f c3 07: REX.R extends the ModRM.reg *source* to r8d. */
static void probe_store32_rexr(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    unsigned int v = 0x55667788U;
    obegin();
    __asm__ volatile (
        "movq %5, %%rdi\n\t"
        "movl %6, %%r8d\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x44,0x0f,0xc3,0x07\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base), "r"(v)
        : "rax", "rbx", "rcx", "rdi", "r8", "cc", "memory");
    oend("store32_rexr", o, cf, zf, sf, pf);
}

/* 41 0f c3 07: REX.B extends the ModRM.r/m *base* to r15. */
static void probe_store32_rexb(void)
{
    unsigned char o, cf, zf, sf, pf;
    unsigned long base = (unsigned long)buf;
    obegin();
    __asm__ volatile (
        "movq %5, %%r15\n\t"
        "movl $0x11223344, %%eax\n\t"
        "movl $0x11223344, %%ebx\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "cmpl %%ecx, %%ebx\n\t"
        ".byte 0x41,0x0f,0xc3,0x07\n\t"
        "seto %0\n\t"
        "setc %1\n\t"
        "sete %2\n\t"
        "sets %3\n\t"
        "setp %4\n\t"
        : "=q"(o), "=q"(cf), "=q"(zf), "=q"(sf), "=q"(pf)
        : "r"(base)
        : "rax", "rbx", "rcx", "r15", "cc", "memory");
    oend("store32_rexb", o, cf, zf, sf, pf);
}

int _start(void)
{
    probe_store32();
    probe_store64();
    probe_store32_disp();
    probe_store32_unaligned();
    probe_store32_rexr();
    probe_store32_rexb();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}