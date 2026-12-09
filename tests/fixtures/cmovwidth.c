/* SPDX-License-Identifier: MIT */
/* tests/fixtures/cmovwidth.c — cmovcc's *write width*, which is the part of
 * CMOVcc the condition does not gate.
 *
 * x86-64 zero-extends every 32-bit register write, and CMOVcc writes its
 * destination whatever the condition says: when the condition is false the
 * value written is the destination's own, after the same 32-bit wrap. So
 *
 *   cmovel %k[s], %k[d]   d = 0xAAAAAAAA_00000005, condition false
 *
 * leaves d = 0x00000000_00000005, not 0xAAAAAAAA_00000005. The 16-bit form is
 * the other half of the rule: `cmovew` merges into the low 16 bits and leaves
 * 16..63 alone, and the 64-bit form replaces all eight bytes. Nothing here is
 * about flags or about the selected value -- every record dumps the *whole*
 * destination register, so a lowering that only moves the right 32 bits still
 * fails the record:
 *
 *   cmov32n  32-bit, condition false   want 0000000000000005  (upper half cleared)
 *   cmov32t  32-bit, condition true    want 0000000077777777  (zero-extended)
 *   cmov16t  16-bit, condition true    want aaaaaaaa00007777  (upper 48 kept)
 *   cmov16n  16-bit, condition false   want aaaaaaaa00000005  (upper 48 kept)
 *   cmov64t  64-bit, condition true    want deadbeefcafebabe  (all eight bytes)
 *   cmov64n  64-bit, condition false   want aaaaaaaa00000005  (untouched)
 *
 * The `n` rows are what the direct backend's wl_cmovcc used to get wrong: it
 * skipped the whole instruction on a false condition, so `cmov32n` printed
 * aaaaaaaa00000005 (docs/x64lang-s5-tcb-argv-plan.md §6.1.7, §6.1.10). The
 * `t` rows pin the other side of the same select -- the true arm must still be
 * written through wl_put_gpr's width policy rather than a bare local.set.
 *
 * The destination and source registers are GCC's choice ("+r"/"r"); every
 * probe reads the destination back as a 64-bit value, and the fixture prints
 * one deterministic record per case plus the checksum of everything it printed
 * as the exit status, like tests/fixtures/insns.c. The native binary, built
 * from this same source, is the reference for both D6 legs in tests/run.sh
 * (1:1 and --soft-mmu) -- and it is the reference by construction: the record
 * values above are the hardware's.
 *
 * -O0 is deliberate: at -O1 the compiler folds these constants and the cmov
 * disappears (tests/run.sh passes -O0 for this fixture).
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[256];
static unsigned int olen = 0;
static unsigned long chk = 0;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        olen = olen + 1;
        i = i - 4;
    }
    chk = chk + v;
}

static void ostr(const char *s)
{
    while (*s != '\0') {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void orec(const char *tag, unsigned long v)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- the six probes ------------------------------------------------------ */

/* 32-bit destination whose upper half is nonzero. A 32-bit CMOVcc in 64-bit
 * mode clears that upper half whether or not the condition holds, so both
 * 32-bit probes end up zero-extended. */
static unsigned long t_cmov32_taken(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0x1111111177777777UL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "cmpq %%rax, %%rax\n\t"
        "cmovel %k[s], %k[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "cc");
    return d;
}

static unsigned long t_cmov32_not(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0x1111111177777777UL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "movq $6, %%rcx\n\t"
        "cmpq %%rcx, %%rax\n\t"
        "cmovel %k[s], %k[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "rcx", "cc");
    return d;
}

/* 16-bit: the low two bytes move, 16..63 keep whatever the destination had. */
static unsigned long t_cmov16_taken(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0x1111111177777777UL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "cmpq %%rax, %%rax\n\t"
        "cmovew %w[s], %w[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "cc");
    return d;
}

static unsigned long t_cmov16_not(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0x1111111177777777UL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "movq $6, %%rcx\n\t"
        "cmpq %%rcx, %%rax\n\t"
        "cmovew %w[s], %w[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "rcx", "cc");
    return d;
}

/* 64-bit: all eight bytes, no extension question. */
static unsigned long t_cmov64_taken(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0xDEADBEEFCAFEBABEUL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "cmpq %%rax, %%rax\n\t"
        "cmoveq %[s], %[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "cc");
    return d;
}

static unsigned long t_cmov64_not(void)
{
    unsigned long d = 0xAAAAAAAA00000005UL;
    unsigned long s = 0xDEADBEEFCAFEBABEUL;
    __asm__ volatile (
        "movq $5, %%rax\n\t"
        "movq $6, %%rcx\n\t"
        "cmpq %%rcx, %%rax\n\t"
        "cmoveq %[s], %[d]\n\t"
        : [d]"+r"(d)
        : [s]"r"(s)
        : "rax", "rcx", "cc");
    return d;
}

void _start(void)
{
    orec("cmov32n", t_cmov32_not());
    orec("cmov32t", t_cmov32_taken());
    orec("cmov16t", t_cmov16_taken());
    orec("cmov16n", t_cmov16_not());
    orec("cmov64t", t_cmov64_taken());
    orec("cmov64n", t_cmov64_not());

    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_exit), "D"((long)(chk & 0xFFUL))
                      : "rcx", "r11", "memory");
}