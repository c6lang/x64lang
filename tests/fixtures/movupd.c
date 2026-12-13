/* SPDX-License-Identifier: MIT */
/* tests/fixtures/movupd.c -- 66 0f 10 / 66 0f 11: the movupd load and store,
 * register and memory forms, aligned and misaligned.
 *
 * What the records pin:
 *   - the operand is 16 bytes, exactly like movups: the load and the store copy
 *     a whole 128-bit pattern, never the 4/8-byte scalar access of
 *     movss/movsd, which is what a decoder that treated the 0x66 prefix as a
 *     plain operand-size override would produce (a prefix the file header
 *     already warns is part of the opcode here).
 *   - neither direction faults on a misaligned operand. The load and the store
 *     below run at offset 8 inside a canary region, which movapd/movdqa would
 *     reject with a #GP: if this leg dies, the lowering picked the aligned
 *     helper.
 *   - the store writes exactly 16 bytes: the canaries on both sides of the
 *     16 bytes it owns keep their 0xee fill, which is what a 4-byte or 8-byte
 *     store (or an off-by-one 17-byte one) would break.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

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

static void obytes(const char *tag, const void *p, unsigned int n)
{
    const unsigned char *q = (const unsigned char *)p;
    unsigned int i = 0;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    while (i < n) {
        ohex2(q[i]);
        i = i + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- data ---------------------------------------------------------------- */

/* 16 distinct bytes each; A and B differ everywhere so a wrong half-word read
 * shows up in every lane. */
static unsigned char A[32] __attribute__((aligned(16))) = {
    0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
    0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff
};
static unsigned char B[32] __attribute__((aligned(16))) = {
    0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47,
    0x48, 0x49, 0x4a, 0x4b, 0x4c, 0x4d, 0x4e, 0x4f
};
static unsigned char OUT[32] __attribute__((aligned(16)));

void _start(void)
{
    /* See tests/fixtures/ssepack.c: the entry point is entered without a call,
     * so realign the stack before any 16-byte spill. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    /* Register to register: 66 0f 10 d1 = movupd %xmm1,%xmm2 (modrm reg = 2 is
     * the destination, rm = 1 the source). %xmm2 starts as A so a form that
     * decoded to a no-op prints A twice instead of B. */
    __asm__ volatile ("movdqa (%[b]), %%xmm1\n\t"
                      "movdqa (%[a]), %%xmm2\n\t"
                      ".byte 0x66, 0x0f, 0x10, 0xd1\n\t"
                      "movdqa %%xmm2, (%[o])\n\t"
                      :
                      : [a] "r"(A), [b] "r"(B), [o] "r"(OUT)
                      : "xmm1", "xmm2", "memory");
    obytes("movupd_rr", OUT, 16);

    /* Load, aligned. 66 0f 10 17 = movupd (%rdi),%xmm2. */
    __asm__ volatile ("movq %[a], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x10, 0x17\n\t"
                      "movdqa %%xmm2, (%[o])\n\t"
                      :
                      : [a] "r"(A), [o] "r"(OUT)
                      : "xmm2", "rdi", "memory");
    obytes("movupd_ld_aligned", OUT, 16);

    /* Load, misaligned: offset 8 inside A. 66 0f 10 17 again, and it must not
     * fault -- movapd (66 0f 28 17) would reject this address. */
    __asm__ volatile ("movq %[a8], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x10, 0x17\n\t"
                      "movdqa %%xmm2, (%[o])\n\t"
                      :
                      : [a8] "r"(A + 8), [o] "r"(OUT)
                      : "xmm2", "rdi", "memory");
    obytes("movupd_ld_misaligned", OUT, 16);

    /* Store, aligned: 66 0f 11 17 = movupd %xmm2,(%rdi), then the whole 32-byte
     * canary region is printed so an over- or under-wide store shows up. */
    __asm__ volatile ("movdqa (%[a]), %%xmm2\n\t"
                      "movq %[o], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x11, 0x17\n\t"
                      :
                      : [a] "r"(B), [o] "r"(OUT)
                      : "xmm2", "rdi", "memory");
    obytes("movupd_st_aligned", OUT, 32);

    /* Store, misaligned: the canaries at OUT[0..7] and OUT[24..31] must keep
     * their fill and exactly OUT[8..23] must be B[0..15]. */
    {
        unsigned int i = 0;
        while (i < 32) {
            OUT[i] = (unsigned char)0xee;
            i = i + 1;
        }
    }
    __asm__ volatile ("movdqa (%[a]), %%xmm2\n\t"
                      "movq %[o8], %%rdi\n\t"
                      ".byte 0x66, 0x0f, 0x11, 0x17\n\t"
                      :
                      : [a] "r"(B), [o8] "r"(OUT + 8)
                      : "xmm2", "rdi", "memory");
    obytes("movupd_st_misaligned", OUT, 32);

    /* Register to register through the store spelling: 66 0f 11 d0 =
     * movupd %xmm2,%xmm0 -- modrm reg = 2 is the source and rm = 0, the r/m
     * operand, is the written one. %xmm0 starts as A, so a decoder that mixed
     * up the two directions of 0f 10 and 0f 11 leaves A here. */
    __asm__ volatile ("movdqa (%[a]), %%xmm0\n\t"
                      "movdqa (%[b]), %%xmm2\n\t"
                      ".byte 0x66, 0x0f, 0x11, 0xd0\n\t"
                      "movdqa %%xmm0, (%[o])\n\t"
                      :
                      : [a] "r"(A), [b] "r"(B), [o] "r"(OUT)
                      : "xmm0", "xmm2", "memory");
    obytes("movupd_rr_st", OUT, 16);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
