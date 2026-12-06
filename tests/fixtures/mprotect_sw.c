/* SPDX-License-Identifier: MIT */
/* mprotect_sw.c — software page-permission table acceptance fixture.
 *
 * Build with -DMPROTECT_SW_MODE=<n>; each mode is a separate _start because a
 * protection fault terminates the process and cannot be caught in this
 * user-mode model. The shared raw-syscall scaffolding keeps every expected
 * byte under the fixture's control:
 *
 *   0  non-faulting validation + PROT_NONE -> RW -> PROT_READ transitions
 *   1  PROT_NONE read faults
 *   2  PROT_NONE write faults
 *   3  PROT_READ write faults (the load before it succeeds)
 *   4  write(2) into a PROT_NONE buffer returns -EFAULT; restore makes it work
 *   5  mprotect on an unmapped mmap-window page and a freed page is -ENOMEM
 *   6  after munmap the page is PROT_NONE and a load faults
 *   7  mprotect on an image (.data) page: PROT_READ load works, store faults
 *   8  mprotect on a stack page: PROT_READ load works, store faults
 *
 * Records are `tag:16-hex-digits`, all flushed before a fault. */
#include <stddef.h>

#ifndef MPROTECT_SW_MODE
#error "define MPROTECT_SW_MODE"
#endif

#define SYS_read 0
#define SYS_write 1
#define SYS_mmap 9
#define SYS_mprotect 10
#define SYS_munmap 11
#define SYS_exit 60

#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20

static char obuf[1024];
static unsigned int olen;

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
    obuf[olen++] = (char)c;
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        oputc((unsigned int)(d < 10 ? '0' + d : 'a' + d - 10));
        i -= 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0)
        oputc((unsigned int)*s++);
}

static void orec(const char *tag, long v)
{
    ostr(tag);
    oputc(':');
    ohex((unsigned long)v);
    oputc('\n');
    oflush();
}

static long raw_mmap(unsigned long len, unsigned long prot)
{
    long ret;
    register long r10 __asm__("r10") = 0x22L;
    register long r8 __asm__("r8") = -1L;
    register long r9 __asm__("r9") = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_mmap), "D"(0), "S"(len), "d"(prot),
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

static long raw_munmap(unsigned long addr, unsigned long len)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_munmap), "D"(addr), "S"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

static void exit_now(long code)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

static volatile unsigned char image_page[4096] __attribute__((aligned(4096))) =
    {1};

int _start(void)
{
#if MPROTECT_SW_MODE == 8
    volatile unsigned char stack_page[4096] __attribute__((aligned(4096)));
    long rc;
    stack_page[0] = 1;
    rc = raw_mprotect((unsigned long)stack_page, 4096, PROT_READ);
    orec("readonly", rc);
    orec("load", (long)stack_page[0]);
    stack_page[0] = 7;
    orec("store", (long)stack_page[0]);
    exit_now(0);
#elif MPROTECT_SW_MODE == 7
    long rc;
    rc = raw_mprotect((unsigned long)image_page, 4096, PROT_READ);
    orec("readonly", rc);
    orec("load", (long)image_page[0]);
    image_page[0] = 7;
    orec("store", (long)image_page[0]);
    exit_now(0);
#else
    volatile unsigned char *p;
    long rc;

    p = (volatile unsigned char *)raw_mmap(4096, PROT_READ | PROT_WRITE);
    if ((long)p <= 0) {
        orec("mmap", (long)p);
        exit_now(1);
    }
    ostr("mmap:ok\n");
    oflush();

#if MPROTECT_SW_MODE == 0
    p[0] = 0x42;
    rc = raw_mprotect((unsigned long)p, 4096, PROT_NONE);
    orec("none", rc);
    rc = raw_mprotect((unsigned long)p, 4096, PROT_READ | PROT_WRITE);
    orec("rw", rc);
    p[0] = 0x43;
    orec("store", (long)p[0]);
    orec("load", (long)p[0]);
    rc = raw_mprotect((unsigned long)p, 4096, PROT_READ);
    orec("readonly", rc);
    orec("load-ro", (long)p[0]);
    rc = raw_mprotect(0x0dead000UL, 4096, PROT_READ);
    orec("outside", rc);
    rc = raw_mprotect((unsigned long)p, 0, PROT_READ);
    orec("len0", rc);
    rc = raw_mprotect((unsigned long)p + 1, 4096, PROT_READ);
    orec("misalign", rc);
    rc = raw_mprotect((unsigned long)p, 4096, PROT_READ | 0x10UL);
    orec("badprot", rc);
    exit_now(0);
#elif MPROTECT_SW_MODE == 1
    p[0] = 0x42;
    orec("before", (long)p[0]);
    rc = raw_mprotect((unsigned long)p, 4096, PROT_NONE);
    orec("none", rc);
    orec("read", (long)p[0]); /* faults */
#elif MPROTECT_SW_MODE == 2
    rc = raw_mprotect((unsigned long)p, 4096, PROT_NONE);
    orec("none", rc);
    p[0] = 0x43; /* faults */
    orec("store", (long)p[0]);
#elif MPROTECT_SW_MODE == 3
    p[0] = 0x42;
    rc = raw_mprotect((unsigned long)p, 4096, PROT_READ);
    orec("readonly", rc);
    orec("load", (long)p[0]);
    p[0] = 0x43; /* faults */
    orec("store", (long)p[0]);
#elif MPROTECT_SW_MODE == 4
    {
        long written;
        p[0] = 'X';
        rc = raw_mprotect((unsigned long)p, 4096, PROT_NONE);
        orec("none", rc);
        __asm__ volatile ("syscall"
                          : "=a"(written)
                          : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(1L)
                          : "rcx", "r11", "memory");
        orec("protected", written);
        rc = raw_mprotect((unsigned long)p, 4096, PROT_READ | PROT_WRITE);
        orec("rw", rc);
        __asm__ volatile ("syscall"
                          : "=a"(written)
                          : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(1L)
                          : "rcx", "r11", "memory");
        orec("restored", written);
        exit_now(0);
    }
#elif MPROTECT_SW_MODE == 5
    rc = raw_mprotect((unsigned long)p + 8192, 4096, PROT_READ);
    orec("unmapped-window", rc);
    rc = raw_munmap((unsigned long)p, 4096);
    orec("munmap", rc);
    rc = raw_mprotect((unsigned long)p, 4096, PROT_READ);
    orec("freed", rc);
    exit_now(0);
#elif MPROTECT_SW_MODE == 6
    p[0] = 0x42;
    rc = raw_munmap((unsigned long)p, 4096);
    orec("munmap", rc);
    orec("read", (long)p[0]); /* faults */
#else
#error "bad MPROTECT_SW_MODE"
#endif
    exit_now(0);
#endif
}
