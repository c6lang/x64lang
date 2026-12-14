/* SPDX-License-Identifier: MIT */
/* tests/fixtures/vexalign.c -- the encodings where the direct backend has to
 * decide memory alignment from the *prefix*, not from the operation.
 *
 * This leg is native versus the direct module only, and that is the finding it
 * records. Five packed forms reach src/x64/wasm/lower.c6 with an m128 source and
 * an SSE lowering that carries the legacy 16-byte rule -- SS_PSUBD, SS_PMINUB,
 * SS_PMAXUB, SS_PMINSW, SS_PMINUD, the intersection of decode/vex.c6's
 * `vex_vec3` (memory accepted) with src/x64/lower/sse.c6's `aligned = 1` rows:
 *
 *   vpsubd  c5 f1 fa 06     vpminud c4 e2 71 3b 06
 *   vpminub c5 f1 da 06     vpmaxub c5 f1 de 06     vpminsw c5 f1 ea 06
 *
 * In the legacy spelling (`psubd (%rsi),%xmm0`) the same address raises #GP(0);
 * under VEX it executes, because AVX dropped the alignment requirement from
 * every form that is not the explicit aligned move. So the flag the lowering
 * shares with the legacy encoding must not be inherited by the VEX encoding --
 * that is what wl_sse_needs_align in src/x64/wasm/lower.c6 does -- and each
 * record here reads through MB + 24, an address that is 8 mod 16, then repeats
 * the same 16 bytes at MB. A backend that faults prints nothing after the
 * record; one that reads the wrong half of MB prints different bytes; either way
 * the byte compare against the native run shows it.
 *
 * The IR chain cannot carry these records today: src/x64/lower/vex.c6 routes a
 * VEX packed form straight into the legacy SSE lowering, which calls sse_align16
 * for exactly the five operations above, and the guest traps with "misaligned
 * SSE memory operand" where hardware computes the answer. Measured on this host:
 * the same ELF runs natively (rc 0) and exits 132 under the IR chain. That is a
 * defect in the IR chain's alignment rule, not in this fixture, so the records
 * stay out of tests/fixtures/vexdirect.c -- which is a three-way leg and has to
 * agree in every column -- and are measured here instead.
 *
 * Harness arithmetic avoids signed narrow comparisons for an unrelated reason:
 * the direct backend mis-evaluates the OF==1 signed conditions, so the signed
 * min derives its order from the unsigned order of the 0x8000-biased words.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long long u64;

static char obuf[1024];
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

/* The operands, with the signed word extremes (-32768, 32767) and the wrap
 * straddling dwords, so a min/max that picked its lane by the wrong signedness
 * cannot pass. */
static u32 A[4] __attribute__((aligned(32))) = {
    0x00000005u, 0x7fffffffu, 0x80000000u, 0xffffffffu
};
static u32 B[4] __attribute__((aligned(32))) = {
    0x00010001u, 0x80000001u, 0x7ffffffeu, 0xffff8000u
};
#define Abytes ((const u8 *)A)
#define Bbytes ((const u8 *)B)

/* MB holds B twice: at MB (0 mod 16) and at MB + 24 (8 mod 16). */
static u8 MB[64] __attribute__((aligned(16)));
static u8 POI[16] __attribute__((aligned(32)));
static u8 OUT[32] __attribute__((aligned(32)));
static u8 EXP[16];

static int errs = 0;

static void exp_zero(void)
{
    int i;
    for (i = 0; i < 16; i++)
        EXP[i] = 0;
}

static void exp_put(int byte, const void *p, int n)
{
    const u8 *q = (const u8 *)p;
    int i;
    for (i = 0; i < n; i++)
        EXP[byte + i] = q[i];
}

static void check(const char *tag)
{
    int i;
    for (i = 0; i < 16; i++) {
        if (OUT[i] != EXP[i]) {
            ostr("BAD ");
            ostr(tag);
            obuf[olen] = '\n';
            olen = olen + 1;
            oflush();
            errs = errs + 1;
            return;
        }
    }
}

/* %rdi = first source (%xmm1, VEX.vvvv), %rsi = second source, both as %xmm2 and
 * as the address the m128 form reads, %rdx = the 0x5a poison (%xmm0, the
 * destination), %rcx = OUT. All four harness moves are vmovdqu. */
#define VCASE(tag, ...)                                                          \
    do {                                                                        \
        __asm__ volatile (                                                      \
            "movq %[f], %%rdi\n\t"                                              \
            "movq %[s], %%rsi\n\t"                                              \
            "movq %[p], %%rdx\n\t"                                              \
            "movq %[o], %%rcx\n\t"                                              \
            ".byte 0xc5, 0xfa, 0x6f, 0x0f\n\t"   /* vmovdqu (%rdi),%xmm1 */     \
            ".byte 0xc5, 0xfa, 0x6f, 0x16\n\t"   /* vmovdqu (%rsi),%xmm2 */     \
            ".byte 0xc5, 0xfa, 0x6f, 0x02\n\t"   /* vmovdqu (%rdx),%xmm0 */     \
            __VA_ARGS__ "\n\t"                                                  \
            ".byte 0xc5, 0xfa, 0x7f, 0x01"       /* vmovdqu %xmm0,(%rcx) */     \
            :                                                                   \
            : [f] "r"(FSRC), [s] "r"(SSRC),                                     \
              [p] "r"(POI), [o] "r"(OUT)                                        \
            : "rdi", "rsi", "rdx", "rcx", "xmm0", "xmm1", "xmm2", "memory");     \
        obytes(tag, OUT, 16);                                                   \
        check(tag);                                                             \
    } while (0)

static const void *FSRC;
static const void *SSRC;

static void exp_sub_dwords(void)
{
    int i;
    exp_zero();
    for (i = 0; i < 4; i++) {
        u32 v = (u32)(A[i] - B[i]);
        exp_put(4 * i, &v, 4);
    }
}

static void exp_min_dwords(void)
{
    int i;
    exp_zero();
    for (i = 0; i < 4; i++) {
        u32 v = A[i] < B[i] ? A[i] : B[i];
        exp_put(4 * i, &v, 4);
    }
}

static void exp_min_bytes(void)
{
    int i;
    exp_zero();
    for (i = 0; i < 16; i++)
        EXP[i] = Abytes[i] < Bbytes[i] ? Abytes[i] : Bbytes[i];
}

static void exp_max_bytes(void)
{
    int i;
    exp_zero();
    for (i = 0; i < 16; i++)
        EXP[i] = Abytes[i] > Bbytes[i] ? Abytes[i] : Bbytes[i];
}

/* Signed word min through the 0x8000 bias: the signed order of two words is the
 * unsigned order of the biased words. */
static void exp_min_words(void)
{
    const u16 *wa = (const u16 *)Abytes;
    const u16 *wb = (const u16 *)Bbytes;
    int i;
    exp_zero();
    for (i = 0; i < 8; i++) {
        u16 a = (u16)(wa[i] ^ 0x8000u);
        u16 b = (u16)(wb[i] ^ 0x8000u);
        u16 v = a < b ? wa[i] : wb[i];
        exp_put(2 * i, &v, 2);
    }
}

void _start(void)
{
    int i;
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    for (i = 0; i < 16; i++)
        POI[i] = 0x5a;
    for (i = 0; i < 32; i++) {
        MB[i] = 0;
        OUT[i] = 0xee;
    }
    for (i = 0; i < 16; i++) {
        MB[i] = Bbytes[i];          /* 0 mod 16 */
        MB[24 + i] = Bbytes[i];     /* 8 mod 16 */
    }

    /* ---- vpsubd: the record the whole file exists for --------------------- */
    FSRC = A;
    exp_sub_dwords();
    SSRC = MB + 24;
    VCASE("vpsubd_mis", ".byte 0xc5, 0xf1, 0xfa, 0x06");
    SSRC = MB;
    VCASE("vpsubd_al", ".byte 0xc5, 0xf1, 0xfa, 0x06");

    /* ---- the min/max family, same lowering, same legacy flag -------------- */
    exp_min_dwords();
    SSRC = MB + 24;
    VCASE("vpminud_mis", ".byte 0xc4, 0xe2, 0x71, 0x3b, 0x06");
    SSRC = MB;
    VCASE("vpminud_al", ".byte 0xc4, 0xe2, 0x71, 0x3b, 0x06");

    exp_min_words();
    SSRC = MB + 24;
    VCASE("vpminsw_mis", ".byte 0xc5, 0xf1, 0xea, 0x06");
    SSRC = MB;
    VCASE("vpminsw_al", ".byte 0xc5, 0xf1, 0xea, 0x06");

    exp_max_bytes();
    SSRC = MB + 24;
    VCASE("vpmaxub_mis", ".byte 0xc5, 0xf1, 0xde, 0x06");
    SSRC = MB;
    VCASE("vpmaxub_al", ".byte 0xc5, 0xf1, 0xde, 0x06");

    exp_min_bytes();
    SSRC = MB + 24;
    VCASE("vpminub_mis", ".byte 0xc5, 0xf1, 0xda, 0x06");
    SSRC = MB;
    VCASE("vpminub_al", ".byte 0xc5, 0xf1, 0xda, 0x06");

    ostr("selfcheck errors: ");
    {
        int v = errs;
        obuf[olen] = (char)('0' + (v / 10) % 10);
        olen = olen + 1;
        obuf[olen] = (char)('0' + v % 10);
        olen = olen + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
