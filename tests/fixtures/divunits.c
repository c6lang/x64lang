/* SPDX-License-Identifier: MIT */
/* tests/fixtures/divunits.c — the div/idiv value differential.
 *
 * divzero.c covers the two #DE cases. This fixture covers the answers a divide
 * *returns* when it does not fault, at every width the decoder has a divide path
 * for: 8, 16, 32 and 64 bits, unsigned `div` and signed `idiv`.
 *
 * The cases are the ones a quotient or remainder bug hides in:
 *   - divisor 1 (quotient = dividend, remainder 0) and divisor 2 where it is
 *     inexact;
 *   - divisor -1 with a dividend that is not INT_MIN (the negate path), and
 *     divisor -1 with INT_MIN+1 (the largest quotient that still fits);
 *   - a non-zero high half (ah/dx/edx/rdx), i.e. a wide dividend whose quotient
 *     is small;
 *   - an inexact negative division at every width, where the remainder takes
 *     the *dividend's* sign and |r| < |d| — the case a remainder computed after
 *     the quotient's sign flip gets wrong by a whole divisor;
 *   - INT_MIN by a positive and by a negative constant;
 *   - a high-half dividend whose 128-bit value exceeds the destination width.
 *
 * Each record carries the quotient, the remainder and the six arithmetic flags
 * read *after* the divide. The flags are seeded with a known CMP right before
 * it (7 - 9 = -2: CF=1, SF=1, PF=0, ZF=0, OF=0, i.e. 0x81), so the recorded
 * the divide left the flag register alone. div/idiv write no architectural
 * flag, so on a real x86 the seeded word survives and a lowering that clobbers
 * its lazy flag state reports a different word here.
 *
 * One text line per case ("<case>:<quotient>:<remainder>:<flags>", all hex) is
 * written with one write(2), so the native and lifted runs are compared byte for
 * byte and a difference names the case and the field.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

struct divcase {
    unsigned long long lo;      /* low half of the dividend */
    unsigned long long hi;      /* high half: ah / dx / edx / rdx */
    unsigned long long dv;      /* the divisor */
    unsigned long long sign;    /* 1 = idiv, 0 = div */
    unsigned long long width;   /* 0 = 8-bit, 1 = 16, 2 = 32, 3 = 64 */
};

#define NCASES 27

static const struct divcase cases[NCASES] = {
    /* ---- 8 bit ---- */
    { 0x7f, 0, 1, 0, 0},                       /* 127 / 1                */
    { 0xff, 0, 2, 0, 0},                       /* 255 / 2 = 127 r 1      */
    { 0xf9, 0xff, 1, 1, 0},                    /* -7 / 1                 */
    { 0xf9, 0xff, (unsigned long long)-1, 1, 0},   /* -7 / -1 = 7        */
    { 0x81, 0xff, 3, 1, 0},                    /* -127 / 3 = -42 r -1    */
    { 0x80, 0xff, (unsigned long long)-3, 1, 0},   /* -128 / -3 = 42 r -2 */
    /* ---- 16 bit ---- */
    { 0x7fff, 0, 1, 0, 1},                     /* 32767 / 1              */
    { 0xffff, 0, 0x11, 0, 1},                  /* 65535 / 17 = 3855      */
    { 0xfff9, 0xffff, 1, 1, 1},                /* -7 / 1                 */
    { 0xfff9, 0xffff, (unsigned long long)-1, 1, 1},
    { 0x8001, 0xffff, 32767, 1, 1},            /* INT16_MIN+1 / 32767    */
    { 0x0000, 0x0001, 0x1000, 0, 1},           /* 65536 / 4096 = 16      */
    /* ---- 32 bit ---- */
    { 0x7fffffff, 0, 1, 0, 2},                 /* INT32_MAX / 1          */
    { 0xfffffff9, 0xffffffff, 1, 1, 2},        /* -7 / 1                 */
    { 0xfffffff9, 0xffffffff, (unsigned long long)-1, 1, 2},
    { 0x80000001, 0xffffffff, (unsigned long long)-1, 1, 2},
    { 0x00000000, 0x00000001, 2, 0, 2},         /* 2^32 / 2 = 2^31        */
    { 0x80000000, 0xffffffff, 3, 1, 2},        /* INT32_MIN / 3          */
    { 0x80000000, 0xffffffff, (unsigned long long)-3, 1, 2},
    /* ---- 64 bit ---- */
    { 0x7fffffffffffffffULL, 0, 1, 0, 3},      /* INT64_MAX / 1          */
    { (unsigned long long)-7, (unsigned long long)-1, 1, 1, 3},
    { (unsigned long long)-7, (unsigned long long)-1, (unsigned long long)-1, 1, 3},
    { 0x8000000000000001ULL, 0xffffffffffffffffULL,
      (unsigned long long)-1, 1, 3},           /* INT64_MIN+1 / -1       */
    { 0x0000000000000000ULL, 0x0000000000000001ULL, 2, 0, 3},
    { 0x8000000000000000ULL, 0xffffffffffffffffULL, 7, 1, 3},
    { 0xffffffffffffffffULL, 0, 7, 0, 3},      /* (2^64-1) / 7           */
    { 0xfedcba9876543210ULL, 0xffffffffffffffffULL, 7, 1, 3},
};

/* One text line per case: "<case>:<q>:<r>:<flags>", each value in hex. Text
 * keeps the differential readable (and lets insns.sh print the first and last
 * record); the format is fixed by this fixture, and the native run is the
 * reference, so nothing here encodes an expected value. */
static char obuf[NCASES * 40];
static unsigned olen;
static unsigned ncase;

static void ohex(unsigned long long v, unsigned digits)
{
    int i = (int)digits - 1;
    while (i >= 0) {
        unsigned d = (unsigned)((v >> (unsigned)(4 * i)) & 0xf);
        obuf[olen++] = (char)(d < 10 ? '0' + d : 'a' + (d - 10));
        i--;
    }
}

/* cf|pf<<1|zf<<2|sf<<3|of<<4: the five modelled flags as one byte. */
static unsigned long long pack(unsigned char cf, unsigned char pf,
                               unsigned char zf, unsigned char sf,
                               unsigned char of)
{
    return (unsigned long long)(cf & 1)
         | ((unsigned long long)(pf & 1) << 1)
         | ((unsigned long long)(zf & 1) << 2)
         | ((unsigned long long)(sf & 1) << 3)
         | ((unsigned long long)(of & 1) << 4);
}

static void put(unsigned long long q, unsigned long long r,
                unsigned long long flags)
{
    ohex(ncase, 2);
    obuf[olen++] = ':';
    ohex(q, 16);
    obuf[olen++] = ':';
    ohex(r, 16);
    obuf[olen++] = ':';
    ohex(flags, 2);
    obuf[olen++] = '\n';
    ncase = ncase + 1;
}

/* The four widths, one function per width and sign. Each one:
 *
 *   movq $7, %r10 ; cmpq $9, %r10      the seeded flag word (7 - 9 = -2)
 *   load both dividend halves, div/idiv, copy q and r out
 *   setb/setp/setz/sets/seto           the five flags the divide left behind
 *
 * pushfq/popq are deliberately not used: they are outside the lifted subset
 * (the decoder refuses them by name), so the flags are read through setcc
 * exactly like tests/fixtures/cdqo.c and tests/fixtures/alu.c do. The setcc
 * sequence comes before the moves that copy q/r out, and neither the setcc
 * writes nor the movzx/mov instructions touch the flag register, so the word is
 * the state the divide produced.
 */
static void div8(unsigned long long lo, unsigned long long hi,
                 unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movb %b[lo], %%al\n\tmovb %b[hi], %%cl\n\tmovb %%cl, %%ah\n\t"
        "divb %b[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movzbl %%al, %%ecx\n\tmovl %%ecx, %k0\n\t"
        "movzbl %%ah, %%ecx\n\tmovl %%ecx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rcx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void idiv8(unsigned long long lo, unsigned long long hi,
                  unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movb %b[lo], %%al\n\tmovb %b[hi], %%cl\n\tmovb %%cl, %%ah\n\t"
        "idivb %b[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movzbl %%al, %%ecx\n\tmovl %%ecx, %k0\n\t"
        "movzbl %%ah, %%ecx\n\tmovl %%ecx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rcx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void div16(unsigned long long lo, unsigned long long hi,
                  unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movw %w[lo], %%ax\n\tmovw %w[hi], %%dx\n\t"
        "divw %w[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movzwl %%ax, %%ecx\n\tmovl %%ecx, %k0\n\t"
        "movzwl %%dx, %%ecx\n\tmovl %%ecx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rcx", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void idiv16(unsigned long long lo, unsigned long long hi,
                   unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movw %w[lo], %%ax\n\tmovw %w[hi], %%dx\n\t"
        "idivw %w[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movzwl %%ax, %%ecx\n\tmovl %%ecx, %k0\n\t"
        "movzwl %%dx, %%ecx\n\tmovl %%ecx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rcx", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void div32(unsigned long long lo, unsigned long long hi,
                  unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movl %k[lo], %%eax\n\tmovl %k[hi], %%edx\n\t"
        "divl %k[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movl %%eax, %k0\n\tmovl %%edx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void idiv32(unsigned long long lo, unsigned long long hi,
                   unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movl %k[lo], %%eax\n\tmovl %k[hi], %%edx\n\t"
        "idivl %k[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movl %%eax, %k0\n\tmovl %%edx, %k1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void div64(unsigned long long lo, unsigned long long hi,
                  unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movq %[lo], %%rax\n\tmovq %[hi], %%rdx\n\t"
        "divq %[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movq %%rax, %0\n\tmovq %%rdx, %1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

static void idiv64(unsigned long long lo, unsigned long long hi,
                   unsigned long long dv)
{
    unsigned long long q, r;
    unsigned char cf, pf, zf, sf, of;
    __asm__ volatile(
        "movq $7, %%r10\n\tcmpq $9, %%r10\n\t"
        "movq %[lo], %%rax\n\tmovq %[hi], %%rdx\n\t"
        "idivq %[dv]\n\t"
        "setb %[cf]\n\tsetp %[pf]\n\tsetz %[zf]\n\tsets %[sf]\n\tseto %[of]\n\t"
        "movq %%rax, %0\n\tmovq %%rdx, %1\n\t"
        : "=&r"(q), "=&r"(r), [cf]"=qm"(cf), [pf]"=qm"(pf), [zf]"=qm"(zf),
          [sf]"=qm"(sf), [of]"=qm"(of)
        : [lo]"r"(lo), [hi]"r"(hi), [dv]"r"(dv)
        : "rax", "rdx", "r10", "cc", "memory");
    put(q, r, pack(cf, pf, zf, sf, of));
}

void _start(void)
{
    unsigned i = 0;
    while (i < NCASES) {
        const struct divcase *c = &cases[i];
        switch (c->width) {
        case 0:
            if (c->sign != 0)
                idiv8(c->lo, c->hi, c->dv);
            else
                div8(c->lo, c->hi, c->dv);
            break;
        case 1:
            if (c->sign != 0)
                idiv16(c->lo, c->hi, c->dv);
            else
                div16(c->lo, c->hi, c->dv);
            break;
        case 2:
            if (c->sign != 0)
                idiv32(c->lo, c->hi, c->dv);
            else
                div32(c->lo, c->hi, c->dv);
            break;
        default:
            if (c->sign != 0)
                idiv64(c->lo, c->hi, c->dv);
            else
                div64(c->lo, c->hi, c->dv);
            break;
        }
        i++;
    }
    __asm__ volatile("syscall" :: "a"((long)SYS_write), "D"(1L),
                     "S"((long)obuf), "d"((long)olen)
                     : "rcx", "r11", "memory");
    __asm__ volatile("syscall" :: "a"((long)SYS_exit), "D"(0L)
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}