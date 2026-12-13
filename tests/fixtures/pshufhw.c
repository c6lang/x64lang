/* SPDX-License-Identifier: MIT */
/* tests/fixtures/pshufhw.c -- the 0f 70 shuffle family: pshufd (66), pshuflw
 * (f2) and pshufhw (f3), in their register and memory forms.
 *
 * What the records pin:
 *   - which half the immediate shuffles. pshuflw rewrites words 0..3 and copies
 *     words 4..7; pshufhw is the mirror image -- it rewrites words 4..7 and
 *     copies words 0..3; pshufd selects four 32-bit lanes. Reading the wrong
 *     half, or reading the immediate's nibble from the wrong bits, changes
 *     these bytes.
 *   - that the copied half comes from the *source*, not from the destination.
 *     Every case loads a poison pattern into the destination register first, so
 *     an implementation that preserved the destination's untouched half (as
 *     `shufps`/`shufpd` do) prints 0xdead.. instead of the source's words.
 *   - that the imm8 selects words two bits per lane, in the same positions for
 *     all three forms: 0xe4 is the identity (0,1,2,3), 0x4e gives (2,3,0,1),
 *     0x1b reverses, 0xb1 swaps pairs, 0xfc is (0,3,3,3) -- four distinct
 *     per-lane bit groups -- and 0x00/0xff collapse every lane onto word 0/3.
 *   - that a memory source is 16 bytes read from the address, not "the base
 *     register number used as an XMM number": the mem cases use %rdi = 9, which
 *     would otherwise be mistaken for %xmm9.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned short u16;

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

/* Eight distinct words, so every lane of a wrong shuffle is visible. */
static u16 SRC[8] __attribute__((aligned(16))) = {
    0xf001, 0xf002, 0xf003, 0xf004, 0xf005, 0xf006, 0xf007, 0xf008
};
/* A destination that must never appear in the result: the forms under test copy
 * their untouched half from the source, so any 0xdead byte in the output means
 * the lowering kept the destination instead. */
static u16 POI[8] __attribute__((aligned(16))) = {
    0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead, 0xdead
};
static u16 OUT[8] __attribute__((aligned(16)));

/* One case: xmm1 = SRC, xmm2 = POISON, run the encoding, print xmm2.
 * `modrm` is 0xd1 for the register form (%xmm1 -> %xmm2) or 0x17 for the memory
 * form (9(%rdi) is not used; %rdi = SRC with rm = 7). */
#define CASE(tag, pfx, modrm, imm)                                            \
    do {                                                                      \
        __asm__ volatile ("movdqa (%[s]), %%xmm1\n\t"                         \
                          "movdqa (%[p]), %%xmm2\n\t"                         \
                          ".byte " #pfx ", 0x0f, 0x70, " #modrm ", " #imm "\n\t" \
                          "movdqa %%xmm2, (%[o])\n\t"                         \
                          :                                                   \
                          : [s] "r"(SRC), [p] "r"(POI), [o] "r"(OUT)          \
                          : "xmm1", "xmm2", "memory");                        \
        obytes(tag, OUT, 16);                                                 \
    } while (0)

/* The same three with a memory source. %rdi carries the address (register
 * number 7): a decoder or lowering that used the base register's number as the
 * XMM number reads %xmm7 here and prints the poison instead of the shuffle. */
#define CASEM(tag, pfx, imm)                                                  \
    do {                                                                      \
        __asm__ volatile ("movdqa (%[p]), %%xmm2\n\t"                         \
                          "movq %[a], %%rdi\n\t"                             \
                          ".byte " #pfx ", 0x0f, 0x70, 0x17, " #imm "\n\t"    \
                          "movdqa %%xmm2, (%[o])\n\t"                         \
                          :                                                   \
                          : [a] "r"(SRC), [p] "r"(POI), [o] "r"(OUT)          \
                          : "xmm1", "xmm2", "rdi", "memory");                 \
        obytes(tag, OUT, 16);                                                 \
    } while (0)

void _start(void)
{
    /* See tests/fixtures/ssepack.c: the entry point is entered without a call,
     * so realign the stack before any 16-byte spill. */
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    /* ---- pshufd: 66 0f 70, four 32-bit lanes from the immediate ---------- */
    CASE("pshufd_r_e4", 0x66, 0xd1, 0xe4);
    CASE("pshufd_r_4e", 0x66, 0xd1, 0x4e);
    CASE("pshufd_r_1b", 0x66, 0xd1, 0x1b);
    CASE("pshufd_r_b1", 0x66, 0xd1, 0xb1);
    CASE("pshufd_r_fc", 0x66, 0xd1, 0xfc);
    CASE("pshufd_r_00", 0x66, 0xd1, 0x00);
    CASE("pshufd_r_ff", 0x66, 0xd1, 0xff);
    CASEM("pshufd_m_4e", 0x66, 0x4e);
    CASEM("pshufd_m_fc", 0x66, 0xfc);

    /* ---- pshuflw: f2 0f 70, words 0..3 shuffled, 4..7 from the source ---- */
    CASE("pshuflw_r_e4", 0xf2, 0xd1, 0xe4);
    CASE("pshuflw_r_4e", 0xf2, 0xd1, 0x4e);
    CASE("pshuflw_r_1b", 0xf2, 0xd1, 0x1b);
    CASE("pshuflw_r_b1", 0xf2, 0xd1, 0xb1);
    CASE("pshuflw_r_fc", 0xf2, 0xd1, 0xfc);
    CASE("pshuflw_r_00", 0xf2, 0xd1, 0x00);
    CASE("pshuflw_r_ff", 0xf2, 0xd1, 0xff);
    CASEM("pshuflw_m_4e", 0xf2, 0x4e);
    CASEM("pshuflw_m_fc", 0xf2, 0xfc);

    /* ---- pshufhw: f3 0f 70, words 4..7 shuffled, 0..3 from the source ---- */
    CASE("pshufhw_r_e4", 0xf3, 0xd1, 0xe4);
    CASE("pshufhw_r_4e", 0xf3, 0xd1, 0x4e);
    CASE("pshufhw_r_1b", 0xf3, 0xd1, 0x1b);
    CASE("pshufhw_r_b1", 0xf3, 0xd1, 0xb1);
    CASE("pshufhw_r_fc", 0xf3, 0xd1, 0xfc);
    CASE("pshufhw_r_00", 0xf3, 0xd1, 0x00);
    CASE("pshufhw_r_ff", 0xf3, 0xd1, 0xff);
    CASEM("pshufhw_m_4e", 0xf3, 0x4e);
    CASEM("pshufhw_m_fc", 0xf3, 0xfc);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
