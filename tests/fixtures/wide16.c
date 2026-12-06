/* SPDX-License-Identifier: MIT */
/* tests/fixtures/wide16.c — the 0x66 16-bit operand forms, on real code.
 *
 * Every 16-bit form the decoder and lifter now model is reachable from
 * _start: the plain C code below is compiled by gcc, which emits its own
 * 0x66-prefixed instructions for `unsigned short` arithmetic, and the forms C
 * cannot express (register-only partial writes, cbw/cwd, pushw/popw, the
 * 0x67+0x66 pair) are written as inline asm so the assembler chooses the
 * encoding.
 *
 * The program prints one deterministic record per check as hex text and exits
 * with a checksum of everything it printed. The native binary is the
 * reference: the lifted program must print the same bytes and exit with the
 * same code, so a wrong 16-bit width, a missing partial-write merge, or a
 * flag computed at the wrong width shows up as a diff rather than as a
 * hand-written expectation.
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static volatile unsigned short v16 = 0;

/* Four adjacent 16-bit slots: a store that widened beyond two bytes would
 * clobber a neighbour and change the recorded value. */
static volatile unsigned short slots[4];

/* ---- deterministic output ------------------------------------------------ */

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
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void orec(const char *tag, unsigned long a, unsigned long b)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(a);
    ohex(b);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- mov: a 16-bit register write preserves the upper 48 bits ------------ */

/* 66 b8 imm16 / 66 89 /r: writing ax must leave bits 16..63 alone, while the
 * same value written through a 32-bit form would zero the upper half. */
static unsigned long t_preserve_ax(unsigned long seed, unsigned short v)
{
    unsigned long r = seed;
    __asm__ volatile ("movw %1, %%ax" : "+a"(r) : "r"(v));
    return r;
}

static unsigned long t_preserve_bx(unsigned long seed, unsigned short v)
{
    unsigned long r = seed;
    __asm__ volatile ("movw %1, %%bx" : "+b"(r) : "r"(v));
    return r;
}

/* 66 89 /r between two registers: mov %dx,%cx from a memory-loaded source. */
static unsigned long t_preserve_cx(unsigned long seed, unsigned short v)
{
    unsigned long r = seed;
    unsigned short s = v;
    __asm__ volatile ("movw %1, %%cx" : "+c"(r) : "r"(s));
    return r;
}

/* A 16-bit memory store must touch exactly two bytes: slots[1] is written and
 * slots[0]/slots[2] keep their sentinels. */
static unsigned long t_store16(unsigned short a)
{
    slots[0] = 0x1111;
    slots[1] = 0x2222;
    slots[2] = 0x3333;
    v16 = a;
    slots[1] = v16;
    return ((unsigned long)slots[0] << 32) | ((unsigned long)slots[1] << 16)
           | (unsigned long)slots[2];
}

/* ---- ALU: the result and the flags are 16 bits wide --------------------- */

/* cf|zf|sf|of|pf packed into five bits, from cmpw of two 16-bit values. */
static unsigned long t_cmpw_flags(unsigned short a, unsigned short b)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned short lhs = a;
    __asm__ volatile ("cmpw %6, %1\n\t"
                      "setb %0\n\t"
                      "setz %2\n\t"
                      "sets %3\n\t"
                      "seto %4\n\t"
                      "setp %5\n\t"
                      : "=q"(cf), "+r"(lhs), "=q"(zf), "=q"(sf), "=q"(of),
                        "=q"(pf)
                      : "r"(b)
                      : "cc");
    return (unsigned long)cf | ((unsigned long)zf << 1) | ((unsigned long)sf << 2)
           | ((unsigned long)of << 3) | ((unsigned long)pf << 4);
}

/* addw wraps at 0xffff and its CF comes from bit 15, not bit 31 or 63. */
static unsigned long t_addw_flags(unsigned short a, unsigned short b)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned short sum = 0;
    unsigned short lhs = a;
    __asm__ volatile ("addw %3, %1\n\t"
                      "setb %0\n\t"
                      "setz %2\n\t"
                      : "=q"(cf), "+r"(lhs), "=q"(zf)
                      : "r"(b)
                      : "cc");
    sum = lhs;
    return ((unsigned long)sum << 2) | ((unsigned long)cf << 1)
           | (unsigned long)zf;
}

static unsigned long t_subw_flags(unsigned short a, unsigned short b)
{
    unsigned char cf = 0;
    unsigned short diff = 0;
    unsigned short lhs = a;
    __asm__ volatile ("subw %2, %1\n\t"
                      "setb %0\n\t"
                      : "=q"(cf), "+r"(lhs)
                      : "r"(b)
                      : "cc");
    diff = lhs;
    return ((unsigned long)diff << 1) | (unsigned long)cf;
}

/* incw/decw wrap inside 16 bits and leave CF alone. */
static unsigned long t_incdec16(unsigned short a)
{
    unsigned short x = a;
    unsigned short y = a;
    unsigned char cf = 0;
    /* 0 - 1 borrows, so CF is 1 on entry; incw and decw must leave it alone. */
    __asm__ volatile ("movw $0, %%ax\n\t"
                      "cmpw $1, %%ax\n\t"
                      "incw %0\n\t"
                      "setb %1\n\t"
                      "decw %0\n\t"
                      "decw %0\n\t"
                      : "+r"(x), "=q"(cf)
                      :
                      : "ax", "cc");
    __asm__ volatile ("decw %0" : "+r"(y) : : "cc");
    return ((unsigned long)x << 32) | ((unsigned long)y << 16)
           | (unsigned long)cf;
}

/* negw/notw are 16-bit unary operations with 16-bit flags. */
static unsigned long t_negnot16(unsigned short a)
{
    unsigned short n = a;
    unsigned short m = a;
    unsigned char cf = 0;
    __asm__ volatile ("negw %1\n\t"
                      "setb %0\n\t"
                      : "=q"(cf), "+r"(n)
                      :
                      : "cc");
    __asm__ volatile ("notw %0" : "+r"(m));
    return ((unsigned long)n << 32) | ((unsigned long)m << 16)
           | (unsigned long)cf;
}

/* ---- shifts and rotates ------------------------------------------------- */

static unsigned long t_shifts16(unsigned short a, unsigned char c)
{
    unsigned short l = a;
    unsigned short r = a;
    unsigned short s = a;
    unsigned short cl = a;
    __asm__ volatile ("shlw $3, %0" : "+r"(l) : : "cc");
    __asm__ volatile ("shrw $1, %0" : "+r"(r) : : "cc");
    __asm__ volatile ("sarw $2, %0" : "+r"(s) : : "cc");
    __asm__ volatile ("shlw %1, %0" : "+r"(cl) : "c"(c) : "cc");
    return ((unsigned long)l << 48) | ((unsigned long)r << 32)
           | ((unsigned long)s << 16) | (unsigned long)cl;
}

static unsigned long t_rotates16(unsigned short a, unsigned char c)
{
    unsigned short l = a;
    unsigned short r = a;
    unsigned short cl = a;
    __asm__ volatile ("rolw $4, %0" : "+r"(l) : : "cc");
    __asm__ volatile ("rorw $3, %0" : "+r"(r) : : "cc");
    __asm__ volatile ("rorw %1, %0" : "+r"(cl) : "c"(c) : "cc");
    return ((unsigned long)l << 32) | ((unsigned long)r << 16)
           | (unsigned long)cl;
}

/* ---- widening moves, sign extensions and the accumulator forms ---------- */

static unsigned long t_extend16(unsigned char b, unsigned short w)
{
    unsigned short z = 0;
    unsigned short s = 0;
    unsigned int zw = 0;
    unsigned int sw = 0;
    __asm__ volatile ("movzbw %1, %0" : "=r"(z) : "q"(b) : "cc");
    __asm__ volatile ("movsbw %1, %0" : "=r"(s) : "q"(b) : "cc");
    __asm__ volatile ("movzwl %1, %0" : "=r"(zw) : "r"(w) : "cc");
    __asm__ volatile ("movswl %1, %0" : "=r"(sw) : "r"(w) : "cc");
    return ((unsigned long)z << 48) | ((unsigned long)s << 32)
           | ((unsigned long)(unsigned short)zw << 16)
           | (unsigned long)(unsigned short)sw;
}

/* cbw/cwd: the 16-bit forms of the accumulator sign extensions. */
static unsigned long t_cbw_cwd(unsigned char b, unsigned short w)
{
    unsigned int ax_out = 0;
    unsigned int dx_out = 0;
    unsigned char al = b;
    unsigned short ax = w;
    __asm__ volatile ("movb %1, %%al\n\t"
                      "cbtw\n\t"
                      "movzwl %%ax, %0"
                      : "=r"(ax_out)
                      : "q"(al)
                      : "ax", "cc");
    __asm__ volatile ("movw %1, %%ax\n\t"
                      "cwtd\n\t"
                      "movzwl %%dx, %0"
                      : "=r"(dx_out)
                      : "r"(ax)
                      : "ax", "dx", "cc");
    return ((ax_out & 0xffffUL) << 16) | (dx_out & 0xffffUL);
}

/* ---- 16-bit stack traffic ----------------------------------------------- */

/* pushw/popw move rsp by exactly two bytes each and round-trip the value. */
static unsigned long t_pushpop16(unsigned short v)
{
    unsigned long sp0 = 0;
    unsigned long sp1 = 0;
    unsigned short val = v;
    __asm__ volatile ("movq %%rsp, %0\n\t"
                      "pushw %2\n\t"
                      "popw %2\n\t"
                      "movq %%rsp, %1\n\t"
                      : "=r"(sp0), "=r"(sp1), "+r"(val)
                      :
                      : "memory");
    return (unsigned long)(val & 0xffff) | ((sp0 - sp1) << 16);
}

/* ---- the two-operand 16-bit forms C cannot spell ------------------------ */

static unsigned long t_misc16(unsigned short a, unsigned short b)
{
    unsigned short im = a;
    unsigned short cm = a;
    unsigned short lk = 0;
    unsigned int a32 = (unsigned int)(unsigned long)&v16;
    unsigned long out = 0;
    __asm__ volatile ("imulw %1, %0" : "+r"(im) : "r"(b) : "cc");
    /* cmovow: only taken when OF is set, which the cmpl below does not set. */
    __asm__ volatile ("cmpl %2, %2\n\t"
                      "cmovow %1, %0"
                      : "+r"(cm)
                      : "r"(b), "r"((unsigned int)a)
                      : "cc");
    v16 = 0;
    __asm__ volatile ("lock; addw %1, %0" : "+m"(v16) : "r"(a) : "cc", "memory");
    lk = v16;
    /* 67 66 c7 00 imm16: 32-bit addressing with a 16-bit immediate store. The
     * fixture is linked at 0x400000, so the zero-extended address fits. */
    v16 = 0;
    __asm__ volatile (".byte 0x67,0x66,0xc7,0x00,0x34,0x12"
                      :
                      : "a"(a32)
                      : "memory");
    out = v16;
    return ((unsigned long)im << 48) | ((unsigned long)cm << 32)
           | ((unsigned long)lk << 16) | (out & 0xffffUL);
}

/* ---- driver ------------------------------------------------------------- */

int _start(void)
{
    unsigned long pres = 0x123456789abcdef0UL;

    orec("presax", t_preserve_ax(pres, 0x1111), 0);
    orec("presbx", t_preserve_bx(pres, 0x2222), 0);
    orec("prescx", t_preserve_cx(pres, 0x3333), 0);
    orec("store16", t_store16(0x4444), 0);
    orec("cmpw-1", t_cmpw_flags(0x8000, 0x0001), 0);
    orec("cmpw-2", t_cmpw_flags(0x0000, 0x0000), 0);
    orec("cmpw-3", t_cmpw_flags(0x7fff, 0xffff), 0);
    orec("addw-1", t_addw_flags(0xffff, 0x0001), 0);
    orec("addw-2", t_addw_flags(0x7fff, 0x0001), 0);
    orec("subw", t_subw_flags(0x0000, 0x0001), 0);
    orec("incdec", t_incdec16(0xffff), 0);
    orec("negnot", t_negnot16(0x8001), 0);
    orec("shifts", t_shifts16(0x8081, 5), 0);
    orec("rots", t_rotates16(0x1234, 7), 0);
    orec("extend", t_extend16(0x80, 0x8001), 0);
    orec("cbwcwd", t_cbw_cwd(0x80, 0x8000), 0);
    orec("pushpop", t_pushpop16(0xbeef), 0);
    orec("misc16", t_misc16(0x1234, 0x0002), 0);

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(chk & 0xffUL))
                      : "rcx", "r11", "memory");
    return 0;
}
