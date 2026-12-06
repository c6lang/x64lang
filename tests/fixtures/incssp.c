/* SPDX-License-Identifier: MIT */
/* tests/fixtures/incssp.c — the lifted CET shadow-stack increment is an
 * honest no-op: this model has no shadow stack, so INCSSPD/INCSSPQ has
 * nothing to advance. The count register is only *read*, so it must keep its
 * full 64-bit value (the 32-bit form must not clear the upper half), a
 * neighbouring register must be untouched, and CF/ZF/SF/OF must survive.
 *
 * The fixture is deliberately lifted-only, like rdssp.c: this host's CPU
 * implements no CET, so executing the bytes natively is host-dependent, and
 * there is no native value to compare against. The lifted program asserts the
 * model's contract and reports through its exit code (docs/semantics.md
 * 2.18).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[128];
static unsigned int olen = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void obool(const char *name, int v)
{
    while (*name != 0) {
        obuf[olen] = *name;
        olen = olen + 1;
        name = name + 1;
    }
    obuf[olen] = '=';
    olen = olen + 1;
    obuf[olen] = (char)(v ? '1' : '0');
    olen = olen + 1;
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* f3 48 0f ae e9 = incsspq %rcx: the exact encoding in _Unwind_Resume. The
 * count (rcx) is seeded with both halves non-zero and must be untouched. */
static int incsspq_keeps_rcx(void)
{
    unsigned long v = 0x123456789abcdef0UL;
    __asm__ volatile (".byte 0xf3,0x48,0x0f,0xae,0xe9" : "+c"(v));
    return v == 0x123456789abcdef0UL;
}

/* f3 0f ae e9 = incsspd %ecx: the 32-bit count must leave the whole rcx
 * alone, including its upper 32 bits (a write-back would clear them). */
static int incsspd_keeps_rcx(void)
{
    unsigned long v = 0xfedcba9876543210UL;
    __asm__ volatile (".byte 0xf3,0x0f,0xae,0xe9" : "+c"(v));
    return v == 0xfedcba9876543210UL;
}

/* f3 48 0f ae ea = incsspq %rdx: the second incsspq in _Unwind_Resume. */
static int incsspq_keeps_rdx(void)
{
    unsigned long v = 0x0f1e2d3c4b5a6978UL;
    __asm__ volatile (".byte 0xf3,0x48,0x0f,0xae,0xea" : "+d"(v));
    return v == 0x0f1e2d3c4b5a6978UL;
}

/* cmpl $7, %eax with eax = 5 gives CF=1, ZF=0, SF=1, OF=0; incsspq must leave
 * all four exactly as they were. */
static int incsspq_keeps_flags(void)
{
    unsigned char cf = 0;
    unsigned char zf = 1;
    unsigned char sf = 0;
    unsigned char of = 0;
    __asm__ volatile ("movl $5, %%eax\n\t"
                      "cmpl $7, %%eax\n\t"
                      ".byte 0xf3,0x48,0x0f,0xae,0xe9\n\t"
                      "setc %0\n\t"
                      "sete %1\n\t"
                      "sets %2\n\t"
                      "seto %3\n\t"
                      : "=r"(cf), "=r"(zf), "=r"(sf), "=r"(of)
                      :
                      : "eax", "rcx", "cc");
    return cf == 1 && zf == 0 && sf == 1 && of == 0;
}

/* The 32-bit form under a different flag pattern: ZF=1, CF=0, SF=0, OF=0. */
static int incsspd_keeps_flags(void)
{
    unsigned char cf = 1;
    unsigned char zf = 0;
    unsigned char sf = 1;
    unsigned char of = 1;
    __asm__ volatile ("cmpl %%eax, %%eax\n\t"
                      ".byte 0xf3,0x0f,0xae,0xe9\n\t"
                      "setc %0\n\t"
                      "sete %1\n\t"
                      "sets %2\n\t"
                      "seto %3\n\t"
                      : "=r"(cf), "=r"(zf), "=r"(sf), "=r"(of)
                      :
                      : "eax", "rcx", "cc");
    return cf == 0 && zf == 1 && sf == 0 && of == 0;
}

int _start(void)
{
    int keepq = incsspq_keeps_rcx();
    int keepd = incsspd_keeps_rcx();
    int keepx = incsspq_keeps_rdx();
    int flagsq = incsspq_keeps_flags();
    int flagsd = incsspd_keeps_flags();

    obool("keepq", keepq);
    obool("keepd", keepd);
    obool("keepx", keepx);
    obool("flagsq", flagsq);
    obool("flagsd", flagsd);
    oflush();

    int ok = keepq && keepd && keepx && flagsq && flagsd;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 0 : 1))
                      : "rcx", "r11", "memory");
    return 0;
}
