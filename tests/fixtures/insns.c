/* SPDX-License-Identifier: MIT */
/* tests/fixtures/insns.c — the M1 instruction semantics, on real code.
 *
 * Every M1 mnemonic added in lower.c6 is reachable from _start. Ordinary C is
 * compiled at -O1 with volatile globals so the compiler keeps the plain
 * register-form instruction encodings; the fixed-register forms (rdx:rax, cl,
 * rax-implicit xchg) are written as inline asm because C cannot express them.
 *
 * The program prints one deterministic record per group as hex text and exits
 * with a checksum of everything it printed. The native binary is the
 * reference: the lifted program must print the same bytes and exit with the
 * same code.
 *
 * Deviations this fixture deliberately does not compare:
 *   - flags that Intel leaves undefined are not dumped: MUL/IMUL define only
 *     CF and OF (SF/ZF/AF/PF are undefined), DIV/IDIV define no flags, and OF
 *     after a shift by more than one is undefined;
 *   - uncaught traps (ud2/int3/divide error) live in their own fixtures.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static volatile unsigned long v64 = 0;
static volatile unsigned int v32 = 0;
static volatile unsigned char v8 = 0;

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

/* ---- leave / push / ret imm ---------------------------------------------- */

/* A hand-written frame: push rbp, rbp = rsp, two pushed values, then leave
 * must reload rbp and leave rsp pointing at the return address.  The pushed
 * values prove push imm32 (sign-extended) and push r/m64. */
__attribute__((naked)) static unsigned long t_leave(unsigned long x)
{
    __asm__ volatile (
        "pushq %rbp\n"
        "movq %rsp, %rbp\n"
        "pushq %rdi\n"
        "popq %rax\n"
        "pushq $4660\n"
        "popq %rdx\n"
        "pushq $-2\n"
        "popq %rcx\n"
        "addq %rdx, %rax\n"
        "addq %rcx, %rax\n"
        "leave\n"
        "ret\n");
}

/* A stdcall-style callee: the caller pushes the argument and `ret $8` removes
 * it. The lifted call leaves no return address on the guest stack, so the
 * callee's `ret imm16` must add exactly the immediate; comparing rsp across
 * the sequence pins that, because a missing add would leave the caller's stack
 * eight bytes low for the rest of the program. */
__attribute__((used, naked)) static unsigned long t_retimm_callee(void)
{
    __asm__ volatile (
        "pushq %rbp\n"
        "movq %rsp, %rbp\n"
        "movq $4660, %rax\n"
        "leave\n"
        "ret $8\n");
}

static unsigned long t_retimm(void)
{
    unsigned long r = 0;
    unsigned long sp0 = 0;
    unsigned long sp1 = 0;
    __asm__ volatile (
        "movq %%rsp, %[sp0]\n\t"
        "pushq $0x41\n\t"
        "call t_retimm_callee\n\t"
        "movq %%rsp, %[sp1]\n\t"
        "movq %%rax, %[r]\n\t"
        : [r]"=r"(r), [sp0]"=r"(sp0), [sp1]"=r"(sp1)
        :
        : "rax", "cc", "memory");
    return r ^ (sp0 - sp1);
}

/* push r/m64 from memory, then pop it back. */
static unsigned long t_push_mem(unsigned long x)
{
    unsigned long r = 0;
    v64 = x ^ 0x5a5a5a5aUL;
    /* The decoder models push r/m only with REX.W, so spell the prefix out. */
    __asm__ volatile ("leaq v64(%%rip), %%rax\n\t"
                      "rex.W pushq (%%rax)\n\t"
                      "popq %0\n\t"
                      : "=r"(r)
                      :
                      : "rax", "memory");
    return r;
}

/* ---- movsx --------------------------------------------------------------- */

static unsigned long t_movsx(unsigned long x)
{
    unsigned long a = 0;
    unsigned long b = 0;
    unsigned int c = 0;
    unsigned int d = 0;
    unsigned char b8 = (unsigned char)(x & 0xffUL);
    v8 = b8;
    v32 = (unsigned int)(x & 0xffffUL);
    __asm__ volatile ("movsbq %1, %0" : "=r"(a) : "m"(v8) : "memory");
    __asm__ volatile ("movswq %1, %0" : "=r"(b) : "m"(v32) : "memory");
    __asm__ volatile ("movsbl %1, %0" : "=r"(c) : "m"(v8) : "memory");
    __asm__ volatile ("movswl %1, %0" : "=r"(d) : "m"(v32) : "memory");
    return a + b + (unsigned long)c + (unsigned long)d;
}

/* ---- xchg ---------------------------------------------------------------- */

static unsigned long t_xchg(unsigned long x)
{
    unsigned long a = x;
    unsigned long b = x ^ 0x1111111111111111UL;
    unsigned long m = x + 0x2222222222222222UL;
    unsigned long rax_form = x ^ 0x3333333333333333UL;
    unsigned int w = (unsigned int)x;
    unsigned char byte = (unsigned char)x;
    __asm__ volatile ("xchgq %0, %1" : "+r"(a), "+r"(b) : : "memory");
    __asm__ volatile ("xchgq %0, %1" : "+r"(m), "+m"(v64) : : "memory");
    __asm__ volatile ("movq %1, %%rax\n\txchgq %%rax, %0"
                      : "+r"(rax_form)
                      : "r"(x)
                      : "rax", "memory");
    __asm__ volatile ("xchgl %0, %1" : "+r"(w), "+m"(v32) : : "memory");
    __asm__ volatile ("xchgb %0, %1" : "+q"(byte), "+m"(v8) : : "memory");
    return a ^ b ^ m ^ rax_form ^ (unsigned long)w ^ (unsigned long)byte;
}

/* ---- bswap --------------------------------------------------------------- */

static unsigned long t_bswap(unsigned long x)
{
    unsigned int w = (unsigned int)x;
    unsigned long q = x;
    __asm__ volatile ("bswapl %0" : "+r"(w));
    __asm__ volatile ("bswapq %0" : "+r"(q));
    return ((unsigned long)w << 32) | (q & 0xffffffffUL);
}

/* ---- neg / not ----------------------------------------------------------- */

static unsigned long t_neg64(long v, unsigned char *fl)
{
    unsigned long r = 0;
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[v], %%rax\n\t"
        "negq %%rax\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movq %%rax, %[r]\n\t"
        : [r]"=r"(r), [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p)
        : [v]"r"(v)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return r;
}

static unsigned long t_neg32(int v)
{
    unsigned int r = 0;
    __asm__ volatile ("movl %1, %%eax\n\tnegl %%eax\n\tmovl %%eax, %0"
                      : "=r"(r) : "r"((unsigned int)v) : "rax", "cc");
    return (unsigned long)r;
}

static unsigned long t_neg8(unsigned char v)
{
    unsigned char r = v;
    __asm__ volatile ("negb %0" : "+q"(r) : : "cc");
    return (unsigned long)r;
}

static unsigned long t_negmin64(void)
{
    unsigned char o = 0, s = 0, z = 0;
    unsigned long r = 0;
    __asm__ volatile (
        "movq $1, %%rax\n\t"
        "shlq $63, %%rax\n\t"
        "negq %%rax\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\t"
        "movq %%rax, %[r]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [r]"=r"(r)
        :
        : "rax", "cc", "memory");
    return r ^ ((unsigned long)o << 8) ^ ((unsigned long)s << 16) ^ ((unsigned long)z << 24);
}

/* not must leave every flag alone: cmp sets ZF=1/CF=0, then not, then setcc. */
static unsigned long t_not(unsigned long v)
{
    unsigned long r = v;
    unsigned char z = 0, c = 0, o = 0;
    __asm__ volatile (
        "cmpq %[v], %[v]\n\t"
        "notq %[r]\n\t"
        "setz %[z]\n\tsetc %[c]\n\tseto %[o]\n\t"
        : [r]"+r"(r), [z]"=r"(z), [c]"=r"(c), [o]"=r"(o)
        : [v]"r"(v)
        : "cc", "memory");
    return r ^ ((unsigned long)z << 8) ^ ((unsigned long)c << 16) ^ ((unsigned long)o << 24);
}

/* ---- inc / dec overflow -------------------------------------------------- */

/* Hardware reference for the INC/DEC signed wrap. Intel sets OF on INC only
 * when the W-bit result is the signed minimum (the operand was INT_MAX) and on
 * DEC only when the W-bit source is the signed minimum (INT_MIN wraps to
 * INT_MAX). The old approximation (INC: result == -1, DEC: source == 0)
 * disagrees on `inc 0x7f`/`inc INT_MAX` (OF=1) and on `dec 0` (OF=0), so every
 * boundary below executes the real instruction and reads OF with seto. Field 1
 * is an FNV-style mix of the ten W-bit results and field 2 packs the ten OF
 * bits, the first case in the highest used bit. */
static unsigned long t_incdec(unsigned long *ofs)
{
    unsigned long acc = 0xcbf29ce484222325UL;
    unsigned long bits = 0;
    unsigned char r8 = 0;
    unsigned int r32 = 0;
    unsigned long r64 = 0;
    unsigned long o8 = 0, o32 = 0, o64 = 0;

    /* 8-bit: inc 0x7f -> 0x80 OF=1; inc 0xff -> 0x00 OF=0;
     *        dec 0x80 -> 0x7f OF=1; dec 0x00 -> 0xff OF=0. */
    r8 = 0x7f;
    __asm__ volatile ("incb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    acc = (acc ^ (unsigned long)r8) * 0x100000001b3UL;
    bits = (bits << 1) | o8;

    r8 = 0xff;
    __asm__ volatile ("incb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    acc = (acc ^ (unsigned long)r8) * 0x100000001b3UL;
    bits = (bits << 1) | o8;

    r8 = 0x80;
    __asm__ volatile ("decb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    acc = (acc ^ (unsigned long)r8) * 0x100000001b3UL;
    bits = (bits << 1) | o8;

    r8 = 0x00;
    __asm__ volatile ("decb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    acc = (acc ^ (unsigned long)r8) * 0x100000001b3UL;
    bits = (bits << 1) | o8;

    /* 32-bit: inc 0x7fffffff -> 0x80000000 OF=1;
     *         dec 0x80000000 -> 0x7fffffff OF=1; dec 0 -> 0xffffffff OF=0. */
    r32 = 0x7fffffffU;
    __asm__ volatile ("incl %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r32), "=&r"(o32) : : "cc");
    acc = (acc ^ (unsigned long)r32) * 0x100000001b3UL;
    bits = (bits << 1) | (unsigned long)o32;

    r32 = 0x80000000U;
    __asm__ volatile ("decl %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r32), "=&r"(o32) : : "cc");
    acc = (acc ^ (unsigned long)r32) * 0x100000001b3UL;
    bits = (bits << 1) | (unsigned long)o32;

    r32 = 0;
    __asm__ volatile ("decl %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r32), "=&r"(o32) : : "cc");
    acc = (acc ^ (unsigned long)r32) * 0x100000001b3UL;
    bits = (bits << 1) | (unsigned long)o32;

    /* 64-bit: inc INT64_MAX -> INT64_MIN OF=1;
     *         dec INT64_MIN -> INT64_MAX OF=1; dec 0 -> -1 OF=0. */
    r64 = 0x7fffffffffffffffUL;
    __asm__ volatile ("incq %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r64), "=&r"(o64) : : "cc");
    acc = (acc ^ r64) * 0x100000001b3UL;
    bits = (bits << 1) | o64;

    r64 = 0x8000000000000000UL;
    __asm__ volatile ("decq %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r64), "=&r"(o64) : : "cc");
    acc = (acc ^ r64) * 0x100000001b3UL;
    bits = (bits << 1) | o64;

    r64 = 0;
    __asm__ volatile ("decq %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+r"(r64), "=&r"(o64) : : "cc");
    acc = (acc ^ r64) * 0x100000001b3UL;
    bits = (bits << 1) | o64;

    *ofs = bits;
    return acc;
}

/* The combined `incdec` line hashes all ten results; this dedicated record
 * packs the four INT8 boundaries as raw bytes so a byte-lane failure is
 * readable without reversing the FNV mix. Field 1 is
 * r(inc 0x7f) | r(inc 0xff)<<8 | r(dec 0x80)<<16 | r(dec 0x00)<<24 and field
 * 2 is the four OF bits. */
static unsigned long t_incdec8(unsigned long *ofs)
{
    unsigned long res = 0;
    unsigned long bits = 0;
    unsigned char r8 = 0;
    unsigned long o8 = 0;

    r8 = 0x7f;
    __asm__ volatile ("incb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    res = res | (unsigned long)r8;
    bits = (bits << 1) | o8;

    r8 = 0xff;
    __asm__ volatile ("incb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    res = res | ((unsigned long)r8 << 8);
    bits = (bits << 1) | o8;

    r8 = 0x80;
    __asm__ volatile ("decb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    res = res | ((unsigned long)r8 << 16);
    bits = (bits << 1) | o8;

    r8 = 0x00;
    __asm__ volatile ("decb %0\n\tseto %b1\n\tmovzbl %b1, %k1"
                      : "+q"(r8), "=&r"(o8) : : "cc");
    res = res | ((unsigned long)r8 << 24);
    bits = (bits << 1) | o8;

    *ofs = bits;
    return res;
}

/* ---- imul: two and three operand ---------------------------------------- */

/* IMUL defines only CF and OF; SF, ZF, AF and PF are architecturally
 * undefined, so the checksum records just the two defined bits. */
static unsigned long t_imul2(long a, long b, unsigned char *fl)
{
    unsigned long r = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "imulq %[b], %%rax\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movq %%rax, %[r]\n\t"
        : [r]"=r"(r), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = c; fl[2] = 0; fl[3] = 0; fl[4] = 0;
    return r;
}

static unsigned long t_imul2_32(int a, int b)
{
    unsigned int r = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "imull %[b], %%eax\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movl %%eax, %[r]\n\t"
        : [r]"=r"(r), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"((unsigned int)a), [b]"r"((unsigned int)b)
        : "rax", "cc", "memory");
    return (unsigned long)r ^ ((unsigned long)o << 32) ^ ((unsigned long)c << 40);
}

static unsigned long t_imul3(long a)
{
    unsigned long r8 = 0;
    unsigned long r32 = 0;
    unsigned int w = 0;
    __asm__ volatile ("imulq $7, %1, %0" : "=r"(r8) : "r"(a));
    __asm__ volatile ("imulq $305419896, %1, %0" : "=r"(r32) : "r"(a));
    __asm__ volatile ("imull $7, %1, %0" : "=r"(w) : "r"((unsigned int)a));
    return r8 ^ r32 ^ (unsigned long)w;
}

/* ---- one-operand imul / mul --------------------------------------------- */

/* One-operand IMUL again defines only CF/OF. The high half is architecture-
 * defined and is included in the returned value. */
static unsigned long t_imul1(long a, long b, unsigned char *fl)
{
    unsigned long lo = 0;
    unsigned long hi = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "imulq %[b]\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movq %%rax, %[lo]\n\t"
        "movq %%rdx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    fl[0] = o; fl[1] = c; fl[2] = 0; fl[3] = 0; fl[4] = 0;
    return lo ^ hi;
}

static unsigned long t_imul1_32(int a, int b)
{
    unsigned int lo = 0;
    unsigned int hi = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "imull %[b]\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movl %%eax, %[lo]\n\t"
        "movl %%edx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"((unsigned int)a), [b]"r"((unsigned int)b)
        : "rax", "rdx", "cc", "memory");
    return ((unsigned long)hi << 32) ^ (unsigned long)lo
           ^ ((unsigned long)o << 8) ^ ((unsigned long)c << 16);
}

static unsigned long t_imul1_8(unsigned char a, unsigned char b)
{
    unsigned int ax = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "imulb %[b]\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movzwl %%ax, %[ax]\n\t"
        : [ax]"=r"(ax), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"((unsigned int)a), [b]"q"(b)
        : "rax", "cc", "memory");
    return (unsigned long)ax ^ ((unsigned long)o << 32) ^ ((unsigned long)c << 40);
}

static unsigned long t_mul1(unsigned long a, unsigned long b, unsigned char *fl)
{
    unsigned long lo = 0;
    unsigned long hi = 0;
    unsigned char o = 0, c = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "mulq %[b]\n\t"
        "seto %[o]\n\tsetc %[c]\n\t"
        "movq %%rax, %[lo]\n\t"
        "movq %%rdx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi), [o]"=r"(o), [c]"=r"(c)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    fl[0] = o; fl[1] = c; fl[2] = 0; fl[3] = 0; fl[4] = 0;
    return lo ^ hi;
}

static unsigned long t_mul1_32(unsigned int a, unsigned int b)
{
    unsigned int lo = 0;
    unsigned int hi = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "mull %[b]\n\t"
        "movl %%eax, %[lo]\n\t"
        "movl %%edx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    return ((unsigned long)hi << 32) ^ (unsigned long)lo;
}

/* ---- div / idiv ---------------------------------------------------------- */

static unsigned long t_div64(unsigned long a, unsigned long b)
{
    unsigned long lo = 0;
    unsigned long hi = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "xorq %%rdx, %%rdx\n\t"
        "divq %[b]\n\t"
        "movq %%rax, %[lo]\n\t"
        "movq %%rdx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    return lo ^ (hi << 32);
}

/* A 128-bit dividend with a nonzero high half: rdx:rax = 2^64 + 1000000007,
 * divided by 7. The quotient does not fit in 64 bits of input alone, so this
 * pins the shift/subtract loop's high-half handling rather than only its
 * low-half entry. */
static unsigned long t_div64hi(void)
{
    unsigned long lo = 0;
    unsigned long hi = 0;
    __asm__ volatile (
        "movq $1000000007, %%rax\n\t"
        "movq $1, %%rdx\n\t"
        "movq $7, %%rcx\n\t"
        "divq %%rcx\n\t"
        "movq %%rax, %[lo]\n\t"
        "movq %%rdx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        :
        : "rax", "rdx", "rcx", "cc", "memory");
    return lo ^ (hi << 32);
}

static unsigned long t_div32(unsigned int a, unsigned int b)
{
    unsigned int lo = 0;
    unsigned int hi = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "xorl %%edx, %%edx\n\t"
        "divl %[b]\n\t"
        "movl %%eax, %[lo]\n\t"
        "movl %%edx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    return ((unsigned long)hi << 32) ^ (unsigned long)lo;
}

static unsigned long t_div8(unsigned int a, unsigned char b)
{
    unsigned long ax = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "divb %[b]\n\t"
        "movq %%rax, %[ax]\n\t"
        : [ax]"=r"(ax)
        : [a]"r"(a), [b]"q"(b)
        : "rax", "cc", "memory");
    return ax & 0xffffUL;
}

static unsigned long t_idiv64(long a, long b)
{
    unsigned long lo = 0;
    unsigned long hi = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "cqto\n\t"
        "idivq %[b]\n\t"
        "movq %%rax, %[lo]\n\t"
        "movq %%rdx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        : [a]"r"(a), [b]"r"(b)
        : "rax", "rdx", "cc", "memory");
    return lo ^ (hi << 32);
}

static unsigned long t_idiv32(int a, int b)
{
    int lo = 0;
    int hi = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "cltd\n\t"
        "idivl %[b]\n\t"
        "movl %%eax, %[lo]\n\t"
        "movl %%edx, %[hi]\n\t"
        : [lo]"=r"(lo), [hi]"=r"(hi)
        : [a]"r"((unsigned int)a), [b]"r"((unsigned int)b)
        : "rax", "rdx", "cc", "memory");
    return ((unsigned long)(unsigned int)hi << 32) ^ (unsigned long)(unsigned int)lo;
}

static unsigned long t_idiv8(unsigned int a, unsigned char b)
{
    unsigned long ax = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "idivb %[b]\n\t"
        "movq %%rax, %[ax]\n\t"
        : [ax]"=r"(ax)
        : [a]"r"(a), [b]"q"(b)
        : "rax", "cc", "memory");
    return ax & 0xffffUL;
}

/* ---- cdq / cqo ----------------------------------------------------------- */

static unsigned long t_cdq(void)
{
    unsigned int eax = 0;
    unsigned int edx = 0;
    __asm__ volatile (
        "movl $2147483648, %%eax\n\t"
        "cltd\n\t"
        "movl %%eax, %[eax]\n\t"
        "movl %%edx, %[edx]\n\t"
        : [eax]"=r"(eax), [edx]"=r"(edx)
        :
        : "rax", "rdx", "cc", "memory");
    return ((unsigned long)edx << 32) ^ (unsigned long)eax;
}

static unsigned long t_cqo(void)
{
    unsigned long rax = 0;
    unsigned long rdx = 0;
    __asm__ volatile (
        "movq $-1, %%rax\n\t"
        "cqto\n\t"
        "movq %%rax, %[rax]\n\t"
        "movq %%rdx, %[rdx]\n\t"
        : [rax]"=r"(rax), [rdx]"=r"(rdx)
        :
        : "rax", "rdx", "cc", "memory");
    return rdx ^ rax;
}

/* ---- setcc --------------------------------------------------------------- */

static unsigned long t_setcc(unsigned long a, unsigned long b)
{
    unsigned char e = 0, ne = 0, be = 0, ae = 0, le = 0, ge = 0;
    unsigned char o = 0, p = 0, mem = 0;
    __asm__ volatile (
        "cmpq %[b], %[a]\n\t"
        "sete %[e]\n\tsetne %[ne]\n\tsetbe %[be]\n\tsetae %[ae]\n\t"
        "setle %[le]\n\tsetge %[ge]\n\tseto %[o]\n\tsetp %[p]\n\t"
        "sete %[mem]\n\t"
        : [e]"=r"(e), [ne]"=r"(ne), [be]"=r"(be), [ae]"=r"(ae),
          [le]"=r"(le), [ge]"=r"(ge), [o]"=r"(o), [p]"=r"(p), [mem]"=m"(mem)
        : [a]"r"(a), [b]"r"(b)
        : "cc", "memory");
    return (unsigned long)e | ((unsigned long)ne << 1) | ((unsigned long)be << 2)
           | ((unsigned long)ae << 3) | ((unsigned long)le << 4)
           | ((unsigned long)ge << 5) | ((unsigned long)o << 6)
           | ((unsigned long)p << 7) | ((unsigned long)mem << 8);
}

/* ---- cmovcc -------------------------------------------------------------- */

/* 32-bit destination whose upper half is nonzero. A 32-bit CMOVcc in 64-bit
 * mode clears the destination's upper half whether or not the condition holds
 * (hardware-verified), so both tests end up with a zero-extended value. */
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

static unsigned long t_cmov64(unsigned long a, unsigned long b, unsigned long s)
{
    unsigned long d = a ^ 0x55aa55aa55aa55aaUL;
    __asm__ volatile (
        "cmpq %[b], %[a]\n\t"
        "cmovlq %[s], %[d]\n\t"
        "cmpq %[b], %[a]\n\t"
        "cmovneq %[s], %[d]\n\t"
        : [d]"+r"(d)
        : [a]"r"(a), [b]"r"(b), [s]"r"(s)
        : "cc");
    return d;
}

/* ---- shifts -------------------------------------------------------------- */

static unsigned long t_shift_imm(unsigned long a, unsigned long b)
{
    unsigned long shl = a;
    unsigned long shr = b;
    unsigned long sar = a;
    unsigned int shl32 = (unsigned int)a;
    unsigned int shr32 = (unsigned int)b;
    int sar32 = (int)a;
    unsigned char shl8 = (unsigned char)a;
    signed char sar8 = (signed char)a;
    __asm__ volatile ("shlq $5, %0" : "+r"(shl));
    __asm__ volatile ("shrq $37, %0" : "+r"(shr));
    __asm__ volatile ("sarq $5, %0" : "+r"(sar));
    __asm__ volatile ("shll $5, %0" : "+r"(shl32));
    __asm__ volatile ("shrl $37, %0" : "+r"(shr32));
    __asm__ volatile ("sarl $5, %0" : "+r"(sar32));
    __asm__ volatile ("shlb $3, %0" : "+q"(shl8));
    __asm__ volatile ("sarb $3, %0" : "+q"(sar8));
    return shl ^ shr ^ sar ^ (unsigned long)shl32 ^ (unsigned long)shr32
           ^ (unsigned long)(unsigned int)sar32 ^ (unsigned long)shl8
           ^ (unsigned long)(unsigned char)sar8;
}

static unsigned long t_shift_cl(unsigned long a, unsigned int n)
{
    unsigned long shl = a;
    unsigned long shr = a;
    unsigned long sar = a;
    unsigned int w = (unsigned int)a;
    signed char sar8 = (signed char)a;
    __asm__ volatile ("movl %1, %%ecx\n\tshlq %%cl, %0" : "+r"(shl) : "r"(n) : "rcx", "cc");
    __asm__ volatile ("movl %1, %%ecx\n\tshrq %%cl, %0" : "+r"(shr) : "r"(n) : "rcx", "cc");
    __asm__ volatile ("movl %1, %%ecx\n\tsarq %%cl, %0" : "+r"(sar) : "r"(n) : "rcx", "cc");
    __asm__ volatile ("movl %1, %%ecx\n\tshll %%cl, %k0" : "+r"(w) : "r"(n) : "rcx", "cc");
    __asm__ volatile ("movl %1, %%ecx\n\tsarb %%cl, %0" : "+q"(sar8) : "r"(n) : "rcx", "cc");
    return shl ^ shr ^ sar ^ (unsigned long)w ^ (unsigned long)(unsigned char)sar8;
}

/* 64-bit shl with a masked count of 1 (cl = 65): OF is defined here. */
static unsigned long t_shift_cl_one(unsigned long a, unsigned char *fl)
{
    unsigned long shl = a;
    unsigned long shr = a;
    unsigned long sar = a;
    unsigned char shl_o = 0, shl_c = 0, shr_o = 0, sar_o = 0;
    __asm__ volatile (
        "movl $65, %%ecx\n\tshlq %%cl, %[shl]\n\t"
        "seto %[shl_o]\n\tsetc %[shl_c]\n\t"
        "movl $65, %%ecx\n\tshrq %%cl, %[shr]\n\t"
        "seto %[shr_o]\n\t"
        "movl $65, %%ecx\n\tsarq %%cl, %[sar]\n\t"
        "seto %[sar_o]\n\t"
        : [shl]"+r"(shl), [shr]"+r"(shr), [sar]"+r"(sar),
          [shl_o]"=r"(shl_o), [shl_c]"=r"(shl_c),
          [shr_o]"=r"(shr_o), [sar_o]"=r"(sar_o)
        :
        : "rcx", "cc", "memory");
    fl[0] = shl_o;
    fl[1] = shl_c;
    fl[2] = shr_o;
    fl[3] = sar_o;
    fl[4] = 0;
    return shl ^ shr ^ sar;
}

/* Define a shift-by-zero flag probe: flags set by cmp 0,0 (ZF=1, CF=0,
 * OF=0, SF=0, PF=1) must survive the shift, and the destination must be
 * unchanged (for the 32-bit form the caller sees the full 64-bit value). */
#define SHIFT_ZERO_FLAGS(name, insn, width)                                   \
    static unsigned long name(unsigned long d, unsigned char *fl)            \
    {                                                                        \
        unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;                     \
        __asm__ volatile (                                                   \
            "xorl %%eax, %%eax\n\t"                                          \
            "xorl %%ecx, %%ecx\n\t"                                          \
            "cmpq %%rax, %%rax\n\t"                                          \
            insn width "\n\t"                                                \
            "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t" \
            : [d]"+r"(d), [o]"=r"(o), [s]"=r"(s), [z]"=r"(z),                \
              [c]"=r"(c), [p]"=r"(p)                                         \
            :                                                                \
            : "rax", "rcx", "cc", "memory");                                 \
        fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;               \
        return d;                                                            \
    }

SHIFT_ZERO_FLAGS(t_shl64_zero, "shlq %%cl, %[d]", "")
SHIFT_ZERO_FLAGS(t_shr64_zero, "shrq %%cl, %[d]", "")
SHIFT_ZERO_FLAGS(t_sar64_zero, "sarq %%cl, %[d]", "")
SHIFT_ZERO_FLAGS(t_shl32_zero, "shll %%cl, %k[d]", "")
SHIFT_ZERO_FLAGS(t_shr32_zero, "shrl %%cl, %k[d]", "")
SHIFT_ZERO_FLAGS(t_sar32_zero, "sarl %%cl, %k[d]", "")

/* Masked count 64 (64-bit) / 32 (32-bit) must also behave like count zero. */
static unsigned long t_shift_cl_full(unsigned long d, unsigned int n)
{
    unsigned long a = d;
    unsigned long b = d;
    __asm__ volatile ("movl %1, %%ecx\n\tshlq %%cl, %0" : "+r"(a) : "r"(n) : "rcx", "cc");
    __asm__ volatile ("movl %1, %%ecx\n\tshll %%cl, %k0" : "+r"(b) : "r"(n) : "rcx", "cc");
    return a ^ b;
}

/* ---- misc: multi-byte nop ------------------------------------------------ */

static unsigned long t_nop(unsigned long x)
{
    unsigned long r = x;
    __asm__ volatile ("nop\n\t.byte 0x0f, 0x1f, 0x44, 0x00, 0x00\n\t"
                      ".byte 0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00\n\t"
                      ".byte 0x0f, 0x1f, 0x84, 0x00, 0, 0, 0, 0\n\t"
                      "addq $1, %0"
                      : "+r"(r)
                      :
                      : "memory");
    return r;
}

/* ---- driver -------------------------------------------------------------- */

static unsigned long pack5(const unsigned char *f)
{
    return (unsigned long)f[0] | ((unsigned long)f[1] << 1)
           | ((unsigned long)f[2] << 2) | ((unsigned long)f[3] << 3)
           | ((unsigned long)f[4] << 4);
}

void _start(void)
{
    unsigned char fl[8];
    unsigned long r = 0;
    unsigned long f = 0;

    orec("leave", t_leave(0x1111111111111111UL), 0, 1);
    orec("retimm", t_retimm(), 0, 1);
    orec("pushmem", t_push_mem(0x2222222222222222UL), 0, 1);
    orec("movsx", t_movsx(0xfedcba98UL), 0, 1);
    orec("xchg", t_xchg(0x123456789abcdef0UL), 0, 1);
    orec("bswap", t_bswap(0x0123456789abcdefUL), 0, 1);

    r = t_neg64(-7, fl);
    f = pack5(fl);
    orec("neg64", r, f, 2);
    orec("neg64min", t_negmin64(), 0, 1);
    orec("neg32", t_neg32(-2147483647 - 1), 0, 1);
    orec("neg8", t_neg8(0x80), 0, 1);
    orec("not", t_not(0x0123456789abcdefUL), 0, 1);

    {
        unsigned long incdec_of = 0;
        unsigned long incdec8_of = 0;

        r = t_incdec(&incdec_of);
        orec("incdec", r, incdec_of, 2);
        r = t_incdec8(&incdec8_of);
        orec("incdec8", r, incdec8_of, 2);
    }

    r = t_imul2(-123456789, 987654321, fl);
    f = pack5(fl);
    orec("imul2", r, f, 2);
    r = t_imul2(0x100000000L, 0x100000000L, fl);
    f = pack5(fl);
    orec("imul2of", r, f, 2);
    orec("imul2_32", t_imul2_32(0x40000000, 4), 0, 1);
    orec("imul3", t_imul3(0x123456789UL), 0, 1);

    r = t_imul1(0x123456789L, 0x1000, fl);
    f = pack5(fl);
    orec("imul1", r, f, 2);
    r = t_imul1(0x4000000000000000L, 5, fl);
    f = pack5(fl);
    orec("imul1of", r, f, 2);
    orec("imul1_32", t_imul1_32(0x40000000, 8), 0, 1);
    orec("imul1_8", t_imul1_8(200, 200), 0, 1);

    r = t_mul1(0x123456789abcdef0UL, 0x1000000000UL, fl);
    f = pack5(fl);
    orec("mul1", r, f, 2);
    orec("mul1_32", t_mul1_32(0xfedcba98, 0x12345678), 0, 1);

    orec("div64", t_div64(1000000007UL, 7), 0, 1);
    orec("div64hi", t_div64hi(), 0, 1);
    orec("div32", t_div32(1000000007U, 7), 0, 1);
    orec("div8", t_div8(1000, 7), 0, 1);
    orec("idiv64", t_idiv64(-1000000007L, 7), 0, 1);
    orec("idiv64neg", t_idiv64(-1000000007L, -7), 0, 1);
    orec("idiv32", t_idiv32(-1000000007, 7), 0, 1);
    orec("idiv32neg", t_idiv32(-1000000007, -7), 0, 1);
    orec("idiv8", t_idiv8(0xfffffd44U, 7), 0, 1);
    orec("idiv8neg", t_idiv8(0xfffffd44U, 0xf9), 0, 1);
    orec("cdq", t_cdq(), 0, 1);
    orec("cqo", t_cqo(), 0, 1);

    orec("setcc_eq", t_setcc(5, 5), 0, 1);
    orec("setcc_lt", t_setcc(3, 9), 0, 1);
    orec("setcc_gt", t_setcc(9, 3), 0, 1);
    orec("cmov32", t_cmov32_taken(), 0, 1);
    orec("cmov32n", t_cmov32_not(), 0, 1);
    orec("cmov64", t_cmov64(3, 9, 0xdeadbeefcafebabeUL), 0, 1);
    orec("cmov64b", t_cmov64(9, 3, 0xdeadbeefcafebabeUL), 0, 1);

    orec("shift_imm", t_shift_imm(0x8123456789abcdefUL, 0xfedcba9876543210UL), 0, 1);
    orec("shift_cl0", t_shift_cl(0x8123456789abcdefUL, 0), 0, 1);
    orec("shift_cl1", t_shift_cl(0x8123456789abcdefUL, 1), 0, 1);
    orec("shift_cl32", t_shift_cl(0x8123456789abcdefUL, 32), 0, 1);
    orec("shift_cl33", t_shift_cl(0x8123456789abcdefUL, 33), 0, 1);
    orec("shift_cl63", t_shift_cl(0x8123456789abcdefUL, 63), 0, 1);
    orec("shift_cl255", t_shift_cl(0x8123456789abcdefUL, 255), 0, 1);

    r = t_shift_cl_one(0x4000000000000001UL, fl);
    f = pack5(fl);
    orec("shift_one", r, f, 2);

    r = t_shl64_zero(0x1111111122222222UL, fl);
    f = pack5(fl);
    orec("shl64zero", r, f, 2);
    r = t_shr64_zero(0x1111111122222222UL, fl);
    f = pack5(fl);
    orec("shr64zero", r, f, 2);
    r = t_sar64_zero(0x1111111122222222UL, fl);
    f = pack5(fl);
    orec("sar64zero", r, f, 2);
    r = t_shl32_zero(0xaaaaaaaa22222222UL, fl);
    f = pack5(fl);
    orec("shl32zero", r, f, 2);
    r = t_shr32_zero(0xaaaaaaaa22222222UL, fl);
    f = pack5(fl);
    orec("shr32zero", r, f, 2);
    r = t_sar32_zero(0xaaaaaaaa22222222UL, fl);
    f = pack5(fl);
    orec("sar32zero", r, f, 2);

    orec("shift_full", t_shift_cl_full(0x123456789abcdef0UL, 64), 0, 1);
    orec("shift_full32", t_shift_cl_full(0xaaaaaaaa12345678UL, 32), 0, 1);
    orec("nop", t_nop(0x7fffffffffffffffUL), 0, 1);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
