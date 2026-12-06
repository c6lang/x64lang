/* SPDX-License-Identifier: MIT */
/* tests/fixtures/rdssp.c — the lifted CET shadow-stack read is the
 * architectural "shadow stack disabled" model: 0 in the destination register
 * and no flag write (docs/semantics.md 2.17).
 *
 * This model has no CET shadow stack, so RDSSP must report the disabled state
 * as 0 -- exactly the value `_Unwind_Resume` compares against 0 to decide
 * whether a shadow stack is active. A fabricated non-zero SSP would take the
 * shadow-stack path in that code; an undefined destination would too.
 *
 * The fixture is deliberately lifted-only: this host's CPU does not implement
 * CET at all, so executing the bytes natively raises #UD, and on a CET host
 * with a shadow stack enabled the native value would not be 0 either. The
 * native binary is built (so the byte encodings are assembled) but never run;
 * the harness runs the lifted program and requires exit 0.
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

/* rdsspq %rdx: rdx is seeded, the instruction must replace it with 0. */
static unsigned long rdsspq_zero(void)
{
    unsigned long v = 0xdeadbeefcafef00dUL;
    __asm__ volatile (".byte 0xf3,0x48,0x0f,0x1e,0xca" : "+d"(v));
    return v;
}

/* rdsspd %edi: the 32-bit form must also clear the upper half of rdi. */
static unsigned long rdsspd_zero(void)
{
    unsigned long v = 0xffffffffffffffffUL;
    __asm__ volatile (".byte 0xf3,0x0f,0x1e,0xcf" : "+D"(v));
    return v;
}

/* CF=1, ZF=0 before the 64-bit read: the read must leave both unchanged. */
static int flags_cf(void)
{
    unsigned char cf = 0;
    unsigned char zf = 1;
    __asm__ volatile ("movl $5, %%eax\n\t"
                      "cmpl $7, %%eax\n\t"
                      ".byte 0xf3,0x48,0x0f,0x1e,0xca\n\t"
                      "setc %0\n\t"
                      "sete %1\n\t"
                      : "=r"(cf), "=r"(zf)
                      :
                      : "eax", "rdx", "cc");
    return cf == 1 && zf == 0;
}

/* ZF=1, CF=0 before the 32-bit read. */
static int flags_zf(void)
{
    unsigned char cf = 1;
    unsigned char zf = 0;
    __asm__ volatile ("cmpl %%eax, %%eax\n\t"
                      ".byte 0xf3,0x0f,0x1e,0xca\n\t"
                      "setc %0\n\t"
                      "sete %1\n\t"
                      : "=r"(cf), "=r"(zf)
                      :
                      : "eax", "rdx", "cc");
    return cf == 0 && zf == 1;
}

int _start(void)
{
    unsigned long q = rdsspq_zero();
    unsigned long d = rdsspd_zero();
    int zero64 = q == 0;
    int zero32 = d == 0;
    int cf = flags_cf();
    int zf = flags_zf();

    obool("zero64", zero64);
    obool("zero32", zero32);
    obool("cf", cf);
    obool("zf", zf);
    oflush();

    int ok = zero64 && zero32 && cf && zf;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 0 : 1))
                      : "rcx", "r11", "memory");
    return 0;
}
