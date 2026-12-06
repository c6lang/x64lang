/* SPDX-License-Identifier: MIT */
/* tests/fixtures/xorpd.c — xorps/xorpd (0f 57 / 66 0f 57), on real hardware.
 *
 * Every record is a whole 128-bit result printed byte by byte, produced by
 * raw opcode bytes so the encoding under test is exactly the one the lifter
 * sees:
 *
 *   0f 57 c1        xorps %xmm1,%xmm0      (register source)
 *   0f 57 01        xorps (%rcx),%xmm0     (aligned m128 source)
 *   66 0f 57 c1     xorpd %xmm1,%xmm0
 *   66 0f 57 01     xorpd (%rcx),%xmm0
 *
 * The data sets are chosen so a wrong implementation cannot hide:
 *   - "low" has identical low 8 bytes on both operands and different high 8:
 *     the low half of the result must be zero and the high half non-zero, so
 *     a 64-bit-only xor (or one that "preserves" the upper half) is visible;
 *   - "high" is the mirror case (identical high halves, different low);
 *   - "ones" folds an all-ones operand with an all-zeros one, the boundary the
 *     architectural bitwise definition makes trivial and a float-based
 *     approximation would get wrong;
 *   - the seed buffer is 16-byte aligned, which is required by the memory
 *     form (a misaligned XORPD raises #GP; tests/fixtures/ssealign.c pins that
 *     path).
 *
 * The register form also prints the *source* XMM afterwards: the destination
 * is also the first source, but the encoded source register must be left
 * untouched.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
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

static void ohex2(unsigned char v)
{
    unsigned char hi = (unsigned char)((v >> 4) & 15);
    unsigned char lo = (unsigned char)(v & 15);
    obuf[olen] = (char)(hi < 10 ? '0' + hi : 'a' + hi - 10);
    olen = olen + 1;
    obuf[olen] = (char)(lo < 10 ? '0' + lo : 'a' + lo - 10);
    olen = olen + 1;
    chk = chk + (unsigned long)v;
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

/* One record: tag plus `n` raw bytes as hex, one line. */
static void obytes(const char *tag, const unsigned char *p, unsigned int n)
{
    unsigned int i = 0;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    while (i < n) {
        ohex2(p[i]);
        i = i + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- data ---------------------------------------------------------------- */

/* 16-byte aligned: the memory form of both instructions requires it. */
static unsigned char A[64] __attribute__((aligned(16)));
static unsigned char B[64] __attribute__((aligned(16)));
static unsigned char C[64] __attribute__((aligned(16)));

static void sfill(unsigned char *p, unsigned int n, unsigned int base)
{
    unsigned int i = 0;
    while (i < n) {
        p[i] = (unsigned char)((base + i * 7u) & 0xffu);
        i = i + 1;
    }
}

/* ---- the four encodings -------------------------------------------------- */

/* xmm0 = A; xmm1 = B; op %xmm1,%xmm0; print the result and the source. */
static void reg_form(const char *tag, int pound66)
{
    void *pa = A, *pb = B, *pc = C;
    if (pound66) {
        __asm__ volatile (".byte 0xf3,0x0f,0x6f,0x02\n\t"   /* movdqu (%rdx),%xmm0 */
                          ".byte 0xf3,0x0f,0x6f,0x09\n\t"   /* movdqu (%rcx),%xmm1 */
                          ".byte 0x66,0x0f,0x57,0xc1\n\t"   /* xorpd %xmm1,%xmm0 */
                          ".byte 0xf3,0x0f,0x7f,0x03\n\t"   /* movdqu %xmm0,(%rbx) */
                          ".byte 0xf3,0x0f,0x7f,0x4b,0x10\n\t" /* movdqu %xmm1,16(%rbx) */
                          : : "d"(pa), "c"(pb), "b"(pc) : "xmm0", "xmm1", "memory");
    } else {
        __asm__ volatile (".byte 0xf3,0x0f,0x6f,0x02\n\t"
                          ".byte 0xf3,0x0f,0x6f,0x09\n\t"
                          ".byte 0x0f,0x57,0xc1\n\t"       /* xorps %xmm1,%xmm0 */
                          ".byte 0xf3,0x0f,0x7f,0x03\n\t"
                          ".byte 0xf3,0x0f,0x7f,0x4b,0x10\n\t"
                          : : "d"(pa), "c"(pb), "b"(pc) : "xmm0", "xmm1", "memory");
    }
    obytes(tag, C, 16);
    obytes("src", C + 16, 16);
}

/* xmm0 = A; op (%rcx),%xmm0 with %rcx = B; print the result. */
static void mem_form(const char *tag, int pound66)
{
    void *pa = A, *pb = B, *pc = C;
    if (pound66) {
        __asm__ volatile (".byte 0xf3,0x0f,0x6f,0x02\n\t"
                          ".byte 0x66,0x0f,0x57,0x01\n\t"   /* xorpd (%rcx),%xmm0 */
                          ".byte 0xf3,0x0f,0x7f,0x03\n\t"
                          : : "d"(pa), "c"(pb), "b"(pc) : "xmm0", "memory");
    } else {
        __asm__ volatile (".byte 0xf3,0x0f,0x6f,0x02\n\t"
                          ".byte 0x0f,0x57,0x01\n\t"       /* xorps (%rcx),%xmm0 */
                          ".byte 0xf3,0x0f,0x7f,0x03\n\t"
                          : : "d"(pa), "c"(pb), "b"(pc) : "xmm0", "memory");
    }
    obytes(tag, C, 16);
}

/* ---- one data set -------------------------------------------------------- */

static void one_set(const char *tag)
{
    ostr(tag);
    ostr(":\n");
    oflush();
    /* Both operands as encoded, register and memory, under both prefixes. */
    reg_form("regpd", 1);
    reg_form("regps", 0);
    mem_form("mempd", 1);
    mem_form("memps", 0);
}

int _start(void)
{
    /* Set 1: arbitrary distinct patterns. */
    sfill(A, 16, 0x10);
    sfill(B, 16, 0xa0);
    one_set("mix");

    /* Set 2: equal low halves, different high halves. */
    sfill(A, 16, 0x30);
    sfill(B, 16, 0x30);
    B[8] = (unsigned char)(B[8] ^ 0x5a);
    B[15] = (unsigned char)(B[15] ^ 0x01);
    one_set("low");

    /* Set 3: equal high halves, different low halves (the mirror image). */
    sfill(A, 16, 0x40);
    sfill(B, 16, 0x40);
    B[0] = (unsigned char)(B[0] ^ 0xff);
    B[7] = (unsigned char)(B[7] ^ 0x80);
    one_set("high");

    /* Set 4: all ones vs all zeros, and zeros vs all ones. */
    sfill(A, 16, 0x00);
    sfill(B, 16, 0x00);
    {
        unsigned int i = 0;
        while (i < 16) {
            A[i] = 0xff;
            i = i + 1;
        }
    }
    one_set("ones");

    /* The native self-check: the register source must never be written, so
     * the "src" lines above stay equal to B. Nothing to fold in beyond the
     * byte checksum the records already accumulate. */
    ostr("chk:");
    ohex2((unsigned char)(chk & 0xffUL));
    ostr("\n");
    oflush();

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(chk & 0xffUL))
                      : "rcx", "r11", "memory");
    return 0;
}
