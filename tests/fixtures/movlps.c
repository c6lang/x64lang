/* SPDX-License-Identifier: MIT */
/* tests/fixtures/movlps.c -- 0f 13 /r, movlps m64, xmm: the low-half store.
 *
 * This is the mirror of 0f 17 (movhps m64, xmm), which was already modelled, and
 * it is the encoding Chromium stopped on: `0f 13 43 40` = movlps %xmm0,0x40(%rbx).
 * The two encodings are one instruction apart in meaning, so what this fixture
 * pins is *which half* is read and *how much* is written:
 *
 *   - the low qword of the source goes out, the high qword does not. The
 *     destination buffer is pre-filled with 0xee before every record, so a
 *     lowering that stored the high half (i.e. that reused the 0f 17 case)
 *     prints 21..28 instead of 11..18.
 *   - exactly 8 bytes are written. The 8 bytes after the store keep their 0xee,
 *     which a 16-byte store -- the easy mistake, since the source is a full XMM
 *     -- cannot pass. The record at BUF+3 makes the same point on an *unaligned*
 *     m64: movlps is not an aligned move and must not fault there.
 *   - the ModRM.reg field selects the source XMM (0f 13 0f reads %xmm1, whose
 *     pattern is a1..a8/b1..b8), and the rm field is a memory operand, never a
 *     register number: %rdi/%rsi/%rbx/%r8 all carry the buffer address, so a
 *     lowering that used the rm number as an XMM number reads a stale register.
 *   - the displacement and REX.B forms decode: disp8 (the exact Chrome bytes),
 *     disp32, base %rsi, and base %r8 under REX.B.
 *
 * The last two records are the 0f 17 sibling on the same poisoned buffer, so the
 * half order of the pair is visible side by side rather than asserted in prose.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned char u8;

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

static void ohex2(u8 v)
{
    u8 hi = (u8)((v >> 4) & 15);
    u8 lo = (u8)(v & 15);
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
    const u8 *q = (const u8 *)p;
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

/* ---- data ----------------------------------------------------------------
 * S0's low and high halves are disjoint byte ranges (11..18 / 21..28) and S1's
 * are too (a1..a8 / b1..b8), so "which half" and "which register" are both
 * readable straight off the printed bytes. */
static u8 S0[16] __attribute__((aligned(16))) = {
    0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18,
    0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28
};
static u8 S1[16] __attribute__((aligned(16))) = {
    0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8,
    0xb1, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8
};
/* The store target. Pre-filled with 0xee before every record: bytes that the
 * instruction does not write keep 0xee, and bytes it must write cannot be
 * accidentally right. */
static u8 BUF[0x100] __attribute__((aligned(16)));

static void poison(void)
{
    unsigned int i = 0;
    while (i < 0x100) {
        BUF[i] = 0xee;
        i = i + 1;
    }
}

/* Load both source patterns, point every base register the records use at BUF,
 * run `body`, then print the 16 bytes at BUF + off. */
#define REC(tag, off, body)                                                   \
    do {                                                                      \
        poison();                                                             \
        __asm__ volatile ("movdqu (%[s0]), %%xmm0\n\t"                        \
                          "movdqu (%[s1]), %%xmm1\n\t"                        \
                          "movq %[buf], %%rdi\n\t"                            \
                          "movq %[buf], %%rsi\n\t"                            \
                          "movq %[buf], %%rbx\n\t"                            \
                          "movq %[buf], %%r8\n\t"                             \
                          body                                                \
                          :                                                   \
                          : [s0] "r"(S0), [s1] "r"(S1), [buf] "r"(BUF)        \
                          : "xmm0", "xmm1", "rdi", "rsi", "rbx", "r8",        \
                            "memory");                                        \
        obytes(tag, BUF + (off), 16);                                         \
    } while (0)

void _start(void)
{
    /* The entry point is entered without a call, so realign before any
     * 16-byte spill (see tests/fixtures/ssepack.c). */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    /* The two source patterns, so the reference output states what "low" and
     * "high" mean for every record below. */
    obytes("src0", S0, 16);
    obytes("src1", S1, 16);

    /* ---- 0f 13: the low qword of the source, 8 bytes out ----------------- */
    /* movlps %xmm0,(%rdi) -- the plain m64 form. Expect 1112131415161718 then
     * eight untouched 0xee bytes. */
    REC("low_rdi", 0x00, ".byte 0x0f,0x13,0x07\n\t");
    /* movlps %xmm0,0x40(%rbx) -- the exact bytes Chromium stopped on. */
    REC("low_d8", 0x40, ".byte 0x0f,0x13,0x43,0x40\n\t");
    /* movlps %xmm0,0x80(%rdi) -- the disp32 form. */
    REC("low_d32", 0x80, ".byte 0x0f,0x13,0x87,0x80,0x00,0x00,0x00\n\t");
    /* movlps %xmm0,(%rsi) -- base 6: a decoder that took the rm number as an
     * XMM number would read %xmm6. */
    REC("low_rsi", 0x00, ".byte 0x0f,0x13,0x06\n\t");
    /* 41 0f 13 00 = movlps %xmm0,(%r8) -- REX.B extends the base. */
    REC("low_r8", 0x00, ".byte 0x41,0x0f,0x13,0x00\n\t");
    /* movlps %xmm0,0x3(%rsi): an *unaligned* m64. movlps is not an aligned
     * move, so this must store 8 bytes at BUF+3 and not fault. */
    REC("low_unal", 0x03, ".byte 0x0f,0x13,0x46,0x03\n\t");
    /* movlps %xmm1,(%rdi) -- ModRM.reg = 1, so the source is %xmm1: a1..a8. */
    REC("low_x1", 0x00, ".byte 0x0f,0x13,0x0f\n\t");

    /* ---- 0f 17 for contrast: the high qword, same buffer ----------------- */
    /* movhps %xmm0,(%rdi) -- expect 2122232425262728 then 0xee. */
    REC("high_rdi", 0x00, ".byte 0x0f,0x17,0x07\n\t");
    /* movhps %xmm1,(%rdi) -- b1..b8, not a1..a8. */
    REC("high_x1", 0x00, ".byte 0x0f,0x17,0x0f\n\t");

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
