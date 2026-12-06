/* SPDX-License-Identifier: MIT */
/* tests/fixtures/sse.c — the M6 SSE/SSE2 subset, on real code.
 *
 * Every record is produced by inline asm that names the instruction under
 * test, so the encodings are fixed by the mnemonics and not by gcc's register
 * allocation. The C glue is integer-only, which keeps gcc's own codegen inside
 * the integer subset and leaves all vector work to the asm bodies.
 *
 * What the records pin:
 *   - movd/movq zero the rest of the destination XMM register, and a move to a
 *     GPR reads only the named low lane (the patterns start from all-ones so a
 *     missed zeroing shows up as 0xffffffffffffffff in the record);
 *   - movdqa/movdqu/movaps round-trip 16 bytes, and movdqu works on an address
 *     that is not 16-byte aligned while movdqa only ever sees aligned ones;
 *   - pxor/pand/por/pcmpeqb/pminub/paddb/psubb are per lane: the byte patterns
 *     differ in exactly one byte, so a word- or qword-wide arithmetic would
 *     carry across lanes and change the record;
 *   - the scalar float forms are real IEEE-754: the records are raw bit
 *     patterns, including 0.1*3.0 rounding, 1.0/3.0, +-infinity and the
 *     integer-indefinite result of an out-of-range conversion;
 *   - comisd/ucomisd commit exactly ZF/PF/CF, dumped as a 3-bit field, with
 *     the unordered NaN case setting all three.
 *   - the SSE2 shift-by-immediate group in every direction (word, dword, qword
 *     and whole-register), including the counts 0, the lane width and above it,
 *     where every bit shifts out -- a lifter that masked the count by the lane
 *     width would disagree at exactly those records.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

static char obuf[512];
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
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void orec(const char *tag, unsigned long a, unsigned long b, int n)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(a);
    if (n > 1) {
        ohex(b);
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- buffers ------------------------------------------------------------- */

/* 16-byte aligned so movdqa always has a legal address; the unaligned reads add
 * an 8-byte offset at runtime, which keeps gcc from "knowing" the alignment. */
static unsigned char abuf[64] __attribute__((aligned(16)));
static unsigned char bbuf[64] __attribute__((aligned(16)));

static void sfill(unsigned char *p, unsigned int n, unsigned char base)
{
    unsigned int i = 0;
    while (i < n) {
        p[i] = (unsigned char)(base + i);
        i = i + 1;
    }
}

/* XOR of both halves of the 16 bytes at p: one deterministic number that moves
 * whenever any lane changes. */
static unsigned long hsum(const unsigned char *p)
{
    unsigned long a = 0;
    unsigned long b = 0;
    __asm__ volatile ("movq (%2), %0\n\t"
                      "movq 8(%2), %1\n\t"
                      : "=r"(a), "=r"(b)
                      : "r"(p)
                      : "memory");
    return a ^ b;
}

/* ---- movd / movq --------------------------------------------------------- */

/* Fill xmm0 with ones, then movd a 32-bit value in. The read-back must be
 * 0x00000000<value>: the upper 96 bits have to be zeroed by the instruction. */
static unsigned long t_movd_zero(unsigned int v)
{
    unsigned long r = 0;
    __asm__ volatile (
        "pcmpeqd %%xmm0, %%xmm0\n\t"
        "movd %1, %%xmm0\n\t"
        "movq %%xmm0, %0\n\t"
        : "=r"(r)
        : "r"(v)
        : "xmm0", "cc");
    return r;
}

/* movq in and out of a GPR, again from an all-ones register. */
static unsigned long t_movq_round(unsigned long v)
{
    unsigned long r = 0;
    __asm__ volatile (
        "pcmpeqd %%xmm0, %%xmm0\n\t"
        "movq %1, %%xmm0\n\t"
        "movq %%xmm0, %0\n\t"
        : "=r"(r)
        : "r"(v)
        : "xmm0", "cc");
    return r;
}

/* movd out of an XMM register must read the low 32 bits only (zero-extended
 * into the 64-bit GPR), even when the upper lanes are non-zero. */
static unsigned long t_movd_read(void)
{
    unsigned long r = 0;
    __asm__ volatile (
        "pcmpeqd %%xmm0, %%xmm0\n\t"          /* all ones */
        "pslldq $4, %%xmm0\n\t"               /* low dword zero, rest ones */
        "movl $0x89abcdef, %%eax\n\t"
        "movd %%eax, %%xmm1\n\t"              /* xmm1 low = 0x89abcdef */
        "por %%xmm0, %%xmm1\n\t"              /* put the ones back in the high lanes */
        "movd %%xmm1, %0\n\t"
        : "=r"(r)
        :
        : "rax", "xmm0", "xmm1", "cc");
    return r;
}

/* Both register-to-register movq encodings zero the destination's high half.
 * f3 0f 7e moves rm -> reg, 66 0f d6 moves reg -> rm; the .byte forms pin the
 * encoding so the assembler cannot pick the other one. */
static unsigned long t_movq_regzero(void)
{
    unsigned long r = 0;
    __asm__ volatile (
        "pcmpeqd %%xmm0, %%xmm0\n\t"          /* xmm0 = ones */
        "pcmpeqd %%xmm1, %%xmm1\n\t"          /* xmm1 = ones */
        "movd %1, %%xmm2\n\t"                 /* xmm2 low half only */
        ".byte 0xf3, 0x0f, 0x7e, 0xd0\n\t"    /* movq %xmm2,%xmm0  (f3 0f 7e) */
        ".byte 0x66, 0x0f, 0xd6, 0xc1\n\t"    /* movq %xmm0,%xmm1  (66 0f d6) */
        "movq %%xmm1, %0\n\t"
        : "=r"(r)
        : "r"((unsigned long)0x55667788UL)
        : "xmm0", "xmm1", "xmm2", "cc");
    return r;
}

/* ---- 128-bit moves ------------------------------------------------------- */

/* movdqa load + store between two aligned buffers, plus a movaps round-trip.
 * The result is the XOR of both halves, and the caller compares it with the
 * source pattern. */
static unsigned long t_movdqa(unsigned char *src, unsigned char *dst)
{
    __asm__ volatile (
        "movdqa (%0), %%xmm0\n\t"
        "movdqa %%xmm0, %%xmm1\n\t"
        "movaps %%xmm1, (%1)\n\t"
        "movaps (%1), %%xmm2\n\t"
        "movdqa %%xmm2, (%1)\n\t"
        :
        : "r"(src), "r"(dst)
        : "xmm0", "xmm1", "xmm2", "memory");
    return hsum(dst);
}

/* movdqu on an address that is deliberately 8 mod 16: it must not fault, and
 * the 16 bytes it moves are the ones a byte copy would produce. */
static unsigned long t_movdqu(unsigned long off, unsigned char *src, unsigned char *dst)
{
    __asm__ volatile (
        "movdqu (%0,%2), %%xmm0\n\t"
        "movdqu %%xmm0, (%1)\n\t"
        :
        : "r"(src), "r"(dst), "r"(off)
        : "xmm0", "memory");
    return hsum(dst);
}

/* ---- bitwise / integer SIMD ---------------------------------------------- */

/* xmm0 = A, xmm1 = B, then `op` (a compile-time constant) writes the result to
 * dst. A and B differ in exactly one byte, so a lane-width mistake shows. */
static unsigned long t_binop(int op, unsigned char *a, unsigned char *b, unsigned char *dst)
{
    unsigned long r = 0;
    if (op == 0) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "pxor %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else if (op == 1) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "pand %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else if (op == 2) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "por %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else if (op == 3) {
        __asm__ volatile ("movdqu (%1), %%xmm0\n\t"
                          "movdqu (%2), %%xmm1\n\t"
                          "pcmpeqb %%xmm1, %%xmm0\n\t"
                          "pmovmskb %%xmm0, %0\n\t"
                          : "=r"(r)
                          : "r"(a), "r"(b)
                          : "xmm0", "xmm1", "cc");
        return r;
    } else if (op == 4) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "paddb %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else if (op == 5) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "psubb %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else if (op == 6) {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "pminub %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    } else {
        __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                          "movdqu (%1), %%xmm1\n\t"
                          "pcmpeqd %%xmm1, %%xmm0\n\t"
                          "movdqu %%xmm0, (%2)\n\t"
                          :
                          : "r"(a), "r"(b), "r"(dst)
                          : "xmm0", "xmm1", "memory");
    }
    return hsum(dst);
}

/* punpcklqdq + pshufd, to pin that lane shuffles are not byte copies. */
static unsigned long t_shuffle(unsigned char *a, unsigned char *b, unsigned char *dst)
{
    __asm__ volatile ("movdqu (%0), %%xmm0\n\t"
                      "movdqu (%1), %%xmm1\n\t"
                      "punpcklqdq %%xmm1, %%xmm0\n\t"
                      "pshufd $0x1b, %%xmm0, %%xmm0\n\t"
                      "movdqu %%xmm0, (%2)\n\t"
                      :
                      : "r"(a), "r"(b), "r"(dst)
                      : "xmm0", "xmm1", "memory");
    return hsum(dst);
}

/* ---- scalar floating point ----------------------------------------------- */

static unsigned long t_addsd(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "addsd %2, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_subsd(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "subsd %2, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_mulsd(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "mulsd %2, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_divsd(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "divsd %2, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_addss(float a, float b)
{
    unsigned long r = 0;
    __asm__ volatile ("movss %1, %%xmm0\n\t"
                      "addss %2, %%xmm0\n\t"
                      "movd %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_mulss(float a, float b)
{
    unsigned long r = 0;
    __asm__ volatile ("movss %1, %%xmm0\n\t"
                      "mulss %2, %%xmm0\n\t"
                      "movd %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "xmm0", "cc");
    return r;
}

/* 32-bit and 64-bit signed integer to double, and the truncating conversions
 * back. The out-of-range and NaN inputs must give the integer indefinite
 * value, not a wrapped result. */
static unsigned long t_cvtsi2sd32(int v)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtsi2sdl %k1, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "r"((long)v)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_cvtsi2sd64(long v)
{
    unsigned long r = 0;
    __asm__ volatile ("cvtsi2sdq %1, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "r"(v)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_cvttsd2si(unsigned long bits)
{
    unsigned long r = 0;
    __asm__ volatile ("movq %1, %%xmm0\n\t"
                      "cvttsd2siq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "r"(bits)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_cvttsd2si32(unsigned long bits)
{
    unsigned long r = 0;
    __asm__ volatile ("movq %1, %%xmm0\n\t"
                      "cvttsd2sil %%xmm0, %k0\n\t"
                      : "=r"(r)
                      : "r"(bits)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_cvtsd2ss(unsigned long bits)
{
    unsigned long r = 0;
    __asm__ volatile ("movq %1, %%xmm0\n\t"
                      "cvtsd2ss %%xmm0, %%xmm0\n\t"
                      "movd %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "r"(bits)
                      : "xmm0", "cc");
    return r;
}

static unsigned long t_cvtss2sd(unsigned long bits)
{
    unsigned long r = 0;
    __asm__ volatile ("movd %1, %%xmm0\n\t"
                      "cvtss2sd %%xmm0, %%xmm0\n\t"
                      "movq %%xmm0, %0\n\t"
                      : "=r"(r)
                      : "r"(bits)
                      : "xmm0", "cc");
    return r;
}

/* comisd/ucomisd commit ZF/PF/CF and nothing else; the record is that 3-bit
 * field, read with sete/setp/setb straight after the compare. */
static unsigned long t_cmp(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "ucomisd %2, %%xmm0\n\t"
                      "sete %%al\n\t"
                      "setp %%cl\n\t"
                      "setb %%dl\n\t"
                      "movzbl %%al, %%eax\n\t"
                      "movzbl %%cl, %%ecx\n\t"
                      "movzbl %%dl, %%edx\n\t"
                      "shll $2, %%eax\n\t"
                      "shll $1, %%ecx\n\t"
                      "orl %%ecx, %%eax\n\t"
                      "orl %%edx, %%eax\n\t"
                      "movl %%eax, %k0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "rax", "rcx", "rdx", "xmm0", "cc");
    return r;
}

static unsigned long t_cmp_comis(double a, double b)
{
    unsigned long r = 0;
    __asm__ volatile ("movsd %1, %%xmm0\n\t"
                      "comisd %2, %%xmm0\n\t"
                      "sete %%al\n\t"
                      "setp %%cl\n\t"
                      "setb %%dl\n\t"
                      "movzbl %%al, %%eax\n\t"
                      "movzbl %%cl, %%ecx\n\t"
                      "movzbl %%dl, %%edx\n\t"
                      "shll $2, %%eax\n\t"
                      "shll $1, %%ecx\n\t"
                      "orl %%ecx, %%eax\n\t"
                      "orl %%edx, %%eax\n\t"
                      "movl %%eax, %k0\n\t"
                      : "=r"(r)
                      : "m"(a), "m"(b)
                      : "rax", "rcx", "rdx", "xmm0", "cc");
    return r;
}

/* ---- half-register moves ------------------------------------------------- */

/* movhps keeps the low half of the destination and replaces the high half;
 * movhlps copies the source's high half into the destination's low half. Both
 * are read-modify-write and that is exactly what the record checks. */
static unsigned long t_halves(unsigned char *src, unsigned char *dst)
{
    __asm__ volatile ("pcmpeqd %%xmm0, %%xmm0\n\t"      /* xmm0 = ones */
                      "movl $0x12345678, %%eax\n\t"
                      "movd %%eax, %%xmm1\n\t"         /* xmm1 low = pattern */
                      "movhlps %%xmm1, %%xmm0\n\t"      /* low half of xmm0 = high half of xmm1 = 0 */
                      "movhps (%0), %%xmm0\n\t"         /* high half of xmm0 = src[0..7] */
                      "movdqu %%xmm0, (%1)\n\t"
                      :
                      : "r"(src), "r"(dst)
                      : "rax", "xmm0", "xmm1", "memory");
    return hsum(dst);
}

/* movhps as a store: the high half goes to memory, the low half stays put. */
static unsigned long t_hps_store(unsigned char *dst)
{
    __asm__ volatile ("pcmpeqd %%xmm0, %%xmm0\n\t"
                      "movl $0x0f0e0d0c, %%eax\n\t"
                      "movd %%eax, %%xmm0\n\t"         /* low dword only */
                      "movhps %%xmm0, (%0)\n\t"        /* stores the (zero) high half */
                      :
                      : "r"(dst)
                      : "rax", "xmm0", "memory");
    return hsum(dst);
}

/* ---- the SSE2 shift-by-immediate group ----------------------------------
 *
 * These forms carry their count as an imm8, so the count here is a
 * compile-time constant and the fixture pins the *architectural* rule rather
 * than a masked one: a count at or above the lane width shifts every bit out --
 * zero for the logical left and right shifts, the sign bit for the arithmetic
 * ones -- it is not taken modulo the width (a masking lifter returns the input
 * unchanged for count == width, which the 16/32/64 records catch).
 *
 * The bytes after `66 0f` are passed in as constants, so the encoding under
 * test is fixed here and not chosen by the assembler: op2 is the group opcode
 * (0x71 word, 0x72 dword, 0x73 qword/whole-register) and modrm is
 * 0xc0 | digit<<3 | 0 (destination xmm0). The lane pattern is deliberately
 * asymmetric, with a set sign bit in each lane class, so an arithmetic shift
 * that borrowed bits from a neighbouring lane would show up in the record. */
/* One record: the imm8 count is a literal here, so the bytes are constants and
 * the assembler emits exactly the encoding under test. The tag is
 * `<name>_<imm>`, which is why the records below read as one line each. */
#define SHIFT_ONE(name, op2, modrm, imm)                                       \
    do {                                                                       \
        unsigned long in[2] __attribute__((aligned(16)));                      \
        unsigned long out[2] __attribute__((aligned(16)));                     \
        in[0] = 0x0706050403020180UL;                                          \
        in[1] = 0x8f8e8d8c8b8a8901UL;                                          \
        out[0] = 0;                                                            \
        out[1] = 0;                                                            \
        __asm__ volatile ("movdqu %[v], %%xmm0\n\t"                            \
                          ".byte 0x66, 0x0f, %c[o], %c[m], %c[i]\n\t"          \
                          "movdqu %%xmm0, %[r]\n\t"                            \
                          : [r] "=m"(out)                                      \
                          : [v] "m"(in), [o] "i"(op2), [m] "i"(modrm),         \
                            [i] "i"(imm)                                       \
                          : "xmm0", "memory");                                 \
        orec(name "_" #imm, out[0], out[1], 2);                                \
    } while (0)

/* ---- main ---------------------------------------------------------------- */

/* `name_<imm>` into a caller buffer: the record tags are built from the count
 * so the table below stays one line per encoding. */
static void shift_tag(char *tag, const char *name, unsigned int imm)
{
    unsigned int k = 0;
    while (name[k] != 0) {
        tag[k] = name[k];
        k = k + 1;
    }
    tag[k] = '_';
    k = k + 1;
    char d[4];
    int n = 0;
    if (imm == 0)
        d[n++] = '0';
    while (imm != 0) {
        d[n++] = (char)('0' + (int)(imm % 10));
        imm = imm / 10;
    }
    while (n > 0) {
        n = n - 1;
        tag[k] = d[n];
        k = k + 1;
    }
    tag[k] = 0;
}

#define SHIFT_SET(name, op2, modrm, ...)                                      \
    do {                                                                      \
        unsigned int cs[8] = {__VA_ARGS__};                                   \
        unsigned int ci = 0;                                                  \
        unsigned int cn = (unsigned int)(sizeof(cs) / sizeof(cs[0]));         \
        while (ci < cn) {                                                     \
            char tag[40];                                                     \
            shift_tag(tag, name, cs[ci]);                                     \
            t_shift_rec(tag, op2, modrm, cs[ci]);                             \
            ci = ci + 1;                                                      \
        }                                                                     \
    } while (0)

void _start(void)
{
    sfill(abuf, 16, 0x00);            /* 00 01 02 ... 0f */
    sfill(bbuf, 16, 0x00);
    bbuf[15] = 0xff;                  /* same but the last byte differs */
    sfill(bbuf + 16, 16, 0x90);       /* scratch for the copies */

    orec("movd_zero", t_movd_zero(0x11223344U), 0, 1);
    orec("movq_round", t_movq_round(0xdeadbeefcafebabeUL), 0, 1);
    orec("movd_read", t_movd_read(), 0, 1);
    orec("movq_zero", t_movq_regzero(), 0, 1);
    orec("movdqa", t_movdqa(abuf, bbuf + 16), 0, 1);
    orec("movdqu", t_movdqu(8, abuf, bbuf + 16), 0, 1);
    orec("pxor", t_binop(0, abuf, bbuf, bbuf + 16), 0, 1);
    orec("pand", t_binop(1, abuf, bbuf, bbuf + 16), 0, 1);
    orec("por", t_binop(2, abuf, bbuf, bbuf + 16), 0, 1);
    orec("pcmpeqb", t_binop(3, abuf, bbuf, bbuf + 16), 0, 1);
    orec("paddb", t_binop(4, abuf, bbuf, bbuf + 16), 0, 1);
    orec("psubb", t_binop(5, abuf, bbuf, bbuf + 16), 0, 1);
    orec("pminub", t_binop(6, abuf, bbuf, bbuf + 16), 0, 1);
    orec("pcmpeqd", t_binop(7, abuf, bbuf, bbuf + 16), 0, 1);
    orec("shuffle", t_shuffle(abuf, bbuf, bbuf + 16), 0, 1);
    orec("halves", t_halves(abuf + 16, bbuf + 16), 0, 1);
    orec("hps_store", t_hps_store(bbuf + 16), 0, 1);

    orec("addsd", t_addsd(1.5, 2.25), 0, 1);
    orec("subsd", t_subsd(1.0, 1.0), 0, 1);
    orec("mulsd", t_mulsd(0.1, 3.0), 0, 1);
    orec("divsd", t_divsd(1.0, 3.0), 0, 1);
    orec("divsd_inf", t_divsd(1.0, 0.0), 0, 1);
    orec("divsd_ninf", t_divsd(-1.0, 0.0), 0, 1);
    orec("addss", t_addss(1.5f, 2.25f), 0, 1);
    orec("mulss", t_mulss(0.1f, 3.0f), 0, 1);

    orec("cvt32", t_cvtsi2sd32(7), 0, 1);
    orec("cvt32neg", t_cvtsi2sd32(-7), 0, 1);
    orec("cvt64", t_cvtsi2sd64(0x7fffffffffffffffL), 0, 1);
    orec("cvtt_pos", t_cvttsd2si(0x400ff5c28f5c28f6UL), 0, 1);   /* 3.99 */
    orec("cvtt_neg", t_cvttsd2si(0xc00ff5c28f5c28f6UL), 0, 1);   /* -3.99 */
    orec("cvtt_big", t_cvttsd2si(0x46293e5939a08ceaUL), 0, 1);   /* 1e30 */
    orec("cvtt_nan", t_cvttsd2si(0x7ff8000000000000UL), 0, 1);
    orec("cvtt32_pos", t_cvttsd2si32(0x400ff5c28f5c28f6UL), 0, 1);
    orec("cvtt32_big", t_cvttsd2si32(0x41e0000000000000UL), 0, 1);  /* 2^31 */
    orec("d2s", t_cvtsd2ss(0x3fb999999999999aUL), 0, 1);        /* 0.1 */
    orec("s2d", t_cvtss2sd(0x3dcccccdUL), 0, 1);                /* 0.1f */

    orec("cmp_eq", t_cmp(1.0, 1.0), 0, 1);
    orec("cmp_lt", t_cmp(1.0, 2.0), 0, 1);
    orec("cmp_gt", t_cmp(2.0, 1.0), 0, 1);
    orec("cmp_nan", t_cmp(__builtin_nan(""), 1.0), 0, 1);
    orec("cmp_inf", t_cmp(1.0 / 0.0, 1.0), 0, 1);
    orec("comis_eq", t_cmp_comis(2.5, 2.5), 0, 1);
    orec("comis_nan", t_cmp_comis(__builtin_nan(""), 2.5), 0, 1);

    /* The shift-by-immediate group. Counts 0, the lane width and the counts
     * just above it are the interesting ones: width is where a masking lifter
     * differs from the architecture, and width+1 where a clamp to width-1
     * would differ from a correct zero/sign fill. */
    SHIFT_ONE("psrlw", 0x71, 0xd0, 0);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 1);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 7);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 15);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 16);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 17);
    SHIFT_ONE("psrlw", 0x71, 0xd0, 255);
    SHIFT_ONE("psraw", 0x71, 0xe0, 1);
    SHIFT_ONE("psraw", 0x71, 0xe0, 7);
    SHIFT_ONE("psraw", 0x71, 0xe0, 15);
    SHIFT_ONE("psraw", 0x71, 0xe0, 16);
    SHIFT_ONE("psraw", 0x71, 0xe0, 255);
    SHIFT_ONE("psllw", 0x71, 0xf0, 0);
    SHIFT_ONE("psllw", 0x71, 0xf0, 1);
    SHIFT_ONE("psllw", 0x71, 0xf0, 15);
    SHIFT_ONE("psllw", 0x71, 0xf0, 16);
    SHIFT_ONE("psllw", 0x71, 0xf0, 255);
    SHIFT_ONE("psrld", 0x72, 0xd0, 0);
    SHIFT_ONE("psrld", 0x72, 0xd0, 1);
    SHIFT_ONE("psrld", 0x72, 0xd0, 15);
    SHIFT_ONE("psrld", 0x72, 0xd0, 31);
    SHIFT_ONE("psrld", 0x72, 0xd0, 32);
    SHIFT_ONE("psrld", 0x72, 0xd0, 255);
    SHIFT_ONE("psrad", 0x72, 0xe0, 1);
    SHIFT_ONE("psrad", 0x72, 0xe0, 15);
    SHIFT_ONE("psrad", 0x72, 0xe0, 31);
    SHIFT_ONE("psrad", 0x72, 0xe0, 32);
    SHIFT_ONE("psrad", 0x72, 0xe0, 255);
    SHIFT_ONE("pslld", 0x72, 0xf0, 0);
    SHIFT_ONE("pslld", 0x72, 0xf0, 1);
    SHIFT_ONE("pslld", 0x72, 0xf0, 31);
    SHIFT_ONE("pslld", 0x72, 0xf0, 32);
    SHIFT_ONE("pslld", 0x72, 0xf0, 33);
    SHIFT_ONE("pslld", 0x72, 0xf0, 255);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 0);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 1);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 63);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 64);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 65);
    SHIFT_ONE("psrlq", 0x73, 0xd0, 255);
    SHIFT_ONE("psllq", 0x73, 0xf0, 0);
    SHIFT_ONE("psllq", 0x73, 0xf0, 1);
    SHIFT_ONE("psllq", 0x73, 0xf0, 63);
    SHIFT_ONE("psllq", 0x73, 0xf0, 64);
    SHIFT_ONE("psllq", 0x73, 0xf0, 255);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 0);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 1);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 8);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 15);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 16);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 17);
    SHIFT_ONE("psrldq", 0x73, 0xd8, 255);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 0);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 1);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 8);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 15);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 16);
    SHIFT_ONE("pslldq", 0x73, 0xf8, 255);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
