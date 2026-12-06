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
#define SYS_arch_prctl 158
#define ARCH_SET_FS 0x1002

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

/* push r/m64 from memory, then pop it back. The bare ff /6 is the 64-bit
 * default in 64-bit mode; no REX.W is needed (gcc emits exactly this form for
 * a by-value aggregate argument). */
static unsigned long t_push_mem(unsigned long x)
{
    unsigned long r = 0;
    v64 = x ^ 0x5a5a5a5aUL;
    __asm__ volatile ("leaq v64(%%rip), %%rax\n\t"
                      "pushq (%%rax)\n\t"
                      "popq %0\n\t"
                      : "=r"(r)
                      :
                      : "rax", "memory");
    return r;
}

/* push rax / pop rbx: the register form is the same eight-byte slot and rsp
 * must round-trip exactly. */
static unsigned long t_push_reg(unsigned long x)
{
    unsigned long r = 0;
    unsigned long sp0 = 0;
    unsigned long sp1 = 0;
    __asm__ volatile ("movq %%rsp, %[s0]\n\t"
                      "pushq %[x]\n\t"
                      "popq %[r]\n\t"
                      "movq %%rsp, %[s1]\n\t"
                      : [r]"=r"(r), [s0]"=r"(sp0), [s1]"=r"(sp1)
                      : [x]"r"(x)
                      : "memory");
    return r ^ (sp0 - sp1);
}

/* pushw/popw: 0x66 selects the two-byte form, so rsp moves by two and only
 * the low 16 bits of the register reach memory. */
static unsigned long t_push16(unsigned short v)
{
    unsigned short x = v;
    unsigned long sp0 = 0;
    unsigned long sp1 = 0;
    __asm__ volatile ("movq %%rsp, %[s0]\n\t"
                      "pushw %[x]\n\t"
                      "popw %[x]\n\t"
                      "movq %%rsp, %[s1]\n\t"
                      : [s0]"=r"(sp0), [s1]"=r"(sp1), [x]"+r"(x)
                      :
                      : "memory");
    return ((unsigned long)x << 16) | (sp0 - sp1);
}

/* Repeated legacy prefixes: `66 66 89` is still one 16-bit move, three 0x66
 * on 0x90 are still a nop, and `67 67 8b` is still one 32-bit-address load.
 * The bytes are spelled out because C cannot ask for the repeated spelling. */
static unsigned long t_repeat_prefix(unsigned long x)
{
    unsigned long ax = 0x1111111122223333UL;
    unsigned long bx = 0x4444444455556666UL;
    unsigned long nop = 0;
    unsigned int load = 0;
    unsigned int addr = (unsigned int)(unsigned long)&v32;
    v32 = (unsigned int)x;
    __asm__ volatile (".byte 0x66,0x66,0x89,0xd8"   /* mov %bx,%ax */
                      : "+a"(ax)
                      : "b"(bx));
    __asm__ volatile (".byte 0x66,0x66,0x66,0x90\n\t"
                      "movq $7, %0"
                      : "=r"(nop)
                      :
                      : "cc");
    __asm__ volatile ("movl %[a], %%eax\n\t"
                      ".byte 0x67,0x67,0x8b,0x00"   /* mov (%eax),%eax */
                      : "=a"(load)
                      : [a]"r"(addr)
                      : "memory");
    /* Upper 32 bits of ax survive a 16-bit mov; the 32-bit load is exactly
     * v32 and zero-extended; the nop says seven. */
    return (ax >> 16) ^ ((unsigned long)load << 8) ^ nop;
}

/* A repeated LOCK is idempotent: f0 f0 addq is one locked read-modify-write. */
static unsigned long t_repeat_lock(unsigned long x)
{
    v64 = x;
    __asm__ volatile ("movq %[p], %%rax\n\t"
                      "movq $3, %%rbx\n\t"
                      ".byte 0xf0,0xf0,0x48,0x01,0x18\n\t"
                      :
                      : [p]"r"(&v64)
                      : "rax", "rbx", "cc", "memory");
    return v64;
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

/* ---- test (f6/f7 /0): flags only, never a write --------------------------- */

/* group-3 /0 is `test r/m, imm`: gas and LLVM MC encode `test dword ptr [x],
 * 0x8000` as f7 03 followed by the imm32, and the canonical `test r/m, r` is
 * 0x84/0x85. The bytes are spelled out so the encoding under test is exactly
 * the one the decoder handles, and every helper returns its destination after
 * the instruction -- a stray write would change the record. */

/* f7 07 00 80 00 00 = test dword ptr [rdi], 0x8000 */
static unsigned long t_test32_lo(unsigned int *slot, unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[ptr], %%rdi\n\t"
        ".byte 0xf7, 0x07\n\t"
        ".long 0x00008000\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p)
        : [ptr]"r"(slot)
        : "rdi", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return (unsigned long)*slot;
}

/* f7 07 01 00 00 80 = test dword ptr [rdi], 0x80000001: the operand has bit
 * 31 set, so SF=1, and bit 0 gives an odd low byte, so PF=0. */
static unsigned long t_test32_sf(unsigned int *slot, unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[ptr], %%rdi\n\t"
        ".byte 0xf7, 0x07\n\t"
        ".long 0x80000001\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p)
        : [ptr]"r"(slot)
        : "rdi", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return (unsigned long)*slot;
}

/* f6 07 80 = test byte ptr [rdi], 0x80: the 0xf6 form, always 8 bits. */
static unsigned long t_test8(unsigned char *slot, unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[ptr], %%rdi\n\t"
        ".byte 0xf6, 0x07\n\t"
        ".byte 0x80\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p)
        : [ptr]"r"(slot)
        : "rdi", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return (unsigned long)*slot;
}

/* 48 f7 07 00 00 00 80 = test qword ptr [rdi], 0xffffffff80000000: the imm32
 * is sign-extended to the 64-bit operand, so a slot of 0x0000000080000000
 * ANDs to zero while 0xffffffff80000000 keeps every bit. A zero-extending
 * lifter would make both records non-zero and fail the differential. */
static unsigned long t_test64(unsigned long *slot, unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[ptr], %%rdi\n\t"
        ".byte 0x48, 0xf7, 0x07\n\t"
        ".long 0x80000000\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p)
        : [ptr]"r"(slot)
        : "rdi", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return *slot;
}

/* 85 c8 = test eax, ecx: the canonical register-register form. eax keeps its
 * value, so the returned register proves the destination was not written. */
static unsigned long t_test_reg(unsigned long a, unsigned long mask,
                                unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    unsigned long r = 0;
    __asm__ volatile (
        "movl %k[a], %%eax\n\t"
        "movl %k[m], %%ecx\n\t"
        ".byte 0x85, 0xc8\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movl %%eax, %k[r]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p),
          [r]"=r"(r)
        : [a]"r"(a), [m]"r"(mask)
        : "rax", "rcx", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return r;
}

/* f7 c0 0f 00 00 00 = test eax, 0xf: group-3 /0 with a register r/m, the
 * other half of the encoding. eax must survive. */
static unsigned long t_test_imm_reg(unsigned long a, unsigned char *fl)
{
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    unsigned long r = 0;
    __asm__ volatile (
        "movl %k[a], %%eax\n\t"
        ".byte 0xf7, 0xc0\n\t"
        ".long 0x0000000f\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movl %%eax, %k[r]\n\t"
        : [o]"=r"(o), [s]"=r"(s), [z]"=r"(z), [c]"=r"(c), [p]"=r"(p),
          [r]"=r"(r)
        : [a]"r"(a)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return r;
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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
        "movl %k[a], %%eax\n\t"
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

/* ---- cmpxchg ------------------------------------------------------------- */

/* One aligned global per width, so the compare and the store hit a real memory
 * operand and the record can show the slot afterwards. */
static unsigned long cx64_slot __attribute__((aligned(8)));
static unsigned int cx32_slot __attribute__((aligned(4)));
static unsigned char cx8_slot __attribute__((aligned(1)));

/* The locked forms: the accumulator is preset, then lock cmpxchg updates either
 * the slot (equal) or the accumulator (unequal). The five flags Intel defines
 * for the implicit acc - dest subtraction are read with setcc, and the
 * accumulator is copied out, so a wrong ZF, CF, PF, SF or OF (or a swapped
 * store direction) changes the printed records. */
static unsigned long t_cmpxchg64(unsigned long expect, unsigned long src,
                                 unsigned char *fl)
{
    unsigned long out = 0;
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movq %[e], %%rax\n\t"
        "lock cmpxchgq %[v], %[m]\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movq %%rax, %[r]\n\t"
        : [m] "+m"(cx64_slot), [r] "=r"(out), [o] "=r"(o), [s] "=r"(s),
          [z] "=r"(z), [c] "=r"(c), [p] "=r"(p)
        : [e] "r"(expect), [v] "r"(src)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return out;
}

static unsigned long t_cmpxchg32(unsigned int expect, unsigned int src,
                                 unsigned char *fl)
{
    unsigned int out = 0;
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movl %k[e], %%eax\n\t"
        "lock cmpxchgl %k[v], %[m]\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movl %%eax, %k[r]\n\t"
        : [m] "+m"(cx32_slot), [r] "=r"(out), [o] "=r"(o), [s] "=r"(s),
          [z] "=r"(z), [c] "=r"(c), [p] "=r"(p)
        : [e] "r"(expect), [v] "r"(src)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return (unsigned long)out;
}

static unsigned long t_cmpxchg8(unsigned char expect, unsigned char src,
                                unsigned char *fl)
{
    unsigned char out = 0;
    unsigned char o = 0, s = 0, z = 0, c = 0, p = 0;
    __asm__ volatile (
        "movb %b[e], %%al\n\t"
        "lock cmpxchgb %b[v], %[m]\n\t"
        "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"
        "movb %%al, %b[r]\n\t"
        : [m] "+m"(cx8_slot), [r] "=q"(out), [o] "=r"(o), [s] "=r"(s),
          [z] "=r"(z), [c] "=r"(c), [p] "=r"(p)
        : [e] "q"(expect), [v] "q"(src)
        : "rax", "cc", "memory");
    fl[0] = o; fl[1] = s; fl[2] = z; fl[3] = c; fl[4] = p;
    return (unsigned long)out;
}

/* The register form (mod=3) without LOCK: the destination is rcx and the
 * accumulator still receives the old destination on a mismatch. */
static unsigned long t_cmpxchg_reg(unsigned long expect, unsigned long src,
                                   unsigned long dest, unsigned char *fl)
{
    unsigned long out = 0;
    unsigned char z = 0, c = 0;
    __asm__ volatile (
        "movq %[e], %%rax\n\t"
        "movq %[d], %%rcx\n\t"
        "cmpxchgq %[v], %%rcx\n\t"
        "setz %[z]\n\tsetc %[c]\n\t"
        "movq %%rax, %[r]\n\t"
        : [r] "=r"(out), [z] "=r"(z), [c] "=r"(c)
        : [e] "r"(expect), [v] "r"(src), [d] "r"(dest)
        : "rax", "rcx", "cc");
    fl[0] = z; fl[1] = c; fl[2] = 0; fl[3] = 0; fl[4] = 0;
    return out;
}

/* ---- movsxd (one-byte 0x63) ---------------------------------------------- */

/* `movslq` is the encoding gcc emits for int -> long. The explicit forms pin
 * both signs, the 32-bit boundaries, and the register (mod=3) and memory
 * (ModRM) addressing paths without depending on gcc's choice of encoding. */
static volatile int m32_slot;

static unsigned long t_movsxd_reg(int v)
{
    unsigned long o = 0;
    __asm__ volatile ("movslq %k[v], %[o]" : [o] "=r"(o) : [v] "r"(v));
    return o;
}

static unsigned long t_movsxd_mem(int v)
{
    unsigned long o = 0;
    m32_slot = v;
    __asm__ volatile ("movslq %[m], %[o]" : [o] "=r"(o) : [m] "m"(m32_slot));
    return o;
}

/* The plain C widening that gcc compiles to movslq on its own. */
static unsigned long t_movsxd_c(int v)
{
    long w = (long)v;
    return (unsigned long)w;
}

/* ---- string instructions, rep and DF ------------------------------------- */

/* Three static buffers so the implicit-address registers can point at real
 * bytes: sbuf is the usual source, xbuf is what the FS base is set to, and dbuf
 * is pre-filled with 0xa5 so the dirty range proves exactly which bytes a
 * store form wrote (an over-write past RCX cannot hide). */
static unsigned char sbuf[64];
static unsigned char xbuf[64];
static unsigned char dbuf[64];

#define SFILL 0xa5

static void sreset(unsigned char seed)
{
    unsigned int i = 0;
    while (i < 64) {
        sbuf[i] = (unsigned char)(seed + i * 7U);
        xbuf[i] = (unsigned char)(seed ^ (i * 13U) ^ 0x5aU);
        dbuf[i] = SFILL;
        i = i + 1;
    }
}

/* arch_prctl(ARCH_SET_FS, base) is what every static glibc TLS access starts
 * with; the lifted runtime implements it on the per-context FS base, so the
 * string group can point %fs:0 at xbuf without hard-coding an address. */
static long arch_set_fs(const void *base)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_arch_prctl), "D"((long)ARCH_SET_FS),
                        "S"((long)base)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned long hsum(const unsigned char *p, unsigned int n)
{
    unsigned long h = 0xcbf29ce484222325UL;
    unsigned int i = 0;
    while (i < n) {
        h = (h ^ (unsigned long)p[i]) * 0x100000001b3UL;
        i = i + 1;
    }
    return h;
}

/* The first and last byte of dbuf that a store form touched, packed as two
 * 16-bit fields; -1/-1 means the whole buffer is still 0xa5. */
static unsigned long dirty(void)
{
    long lo = -1;
    long hi = -1;
    unsigned int i = 0;
    while (i < 64) {
        if (dbuf[i] != SFILL) {
            if (lo < 0) {
                lo = (long)i;
            }
            hi = (long)i;
        }
        i = i + 1;
    }
    return ((unsigned long)(lo & 0xffffL) << 16) | (unsigned long)(hi & 0xffffL);
}

/* (ds, dd, cx) as three 16-bit signed fields, so one record pins all three
 * implicit registers after the instruction. */
static unsigned long regpack(long ds, long dd, long cx)
{
    return ((unsigned long)(ds & 0xffffL) << 32)
           | ((unsigned long)(dd & 0xffffL) << 16)
           | (unsigned long)(cx & 0xffffL);
}

static unsigned long t_smovsb(unsigned int n, long *ds, long *dd, long *c)
{
    const unsigned char *s = sbuf;
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    __asm__ volatile ("cld\n\trep movsb"
                      : "+S"(s), "+D"(d), "+c"(cnt)
                      :
                      : "memory");
    *ds = (long)((const unsigned char *)s - sbuf);
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

static unsigned long t_smovsb_back(unsigned int n, long *ds, long *dd, long *c)
{
    const unsigned char *s = sbuf + n - 1;
    unsigned char *d = dbuf + n - 1;
    unsigned long cnt = n;
    __asm__ volatile ("std\n\trep movsb\n\tcld"
                      : "+S"(s), "+D"(d), "+c"(cnt)
                      :
                      : "memory");
    *ds = (long)((const unsigned char *)s - sbuf);
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

/* The same backward copy with std and rep in separate statements: DF has to
 * survive in the guest flag word between two lowered instructions. */
static unsigned long t_sdf_split(unsigned int n, long *ds, long *dd, long *c)
{
    const unsigned char *s = sbuf + n - 1;
    unsigned char *d = dbuf + n - 1;
    unsigned long cnt = n;
    __asm__ volatile ("std" : : : "memory");
    __asm__ volatile ("rep movsb" : "+S"(s), "+D"(d), "+c"(cnt) : : "memory");
    __asm__ volatile ("cld" : : : "memory");
    *ds = (long)((const unsigned char *)s - sbuf);
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

static unsigned long t_sstos(unsigned long v, unsigned int n, long *dd, long *c)
{
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    unsigned long a = v;
    __asm__ volatile ("cld\n\trep stosb"
                      : "+D"(d), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

static unsigned long t_sstosl(unsigned long v, unsigned int n, long *dd, long *c)
{
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    unsigned long a = v;
    __asm__ volatile ("cld\n\trep stosl"
                      : "+D"(d), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

static unsigned long t_sstosq(unsigned long v, unsigned int n, long *dd, long *c)
{
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    unsigned long a = v;
    __asm__ volatile ("cld\n\trep stosq"
                      : "+D"(d), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

/* lodsb writes AL and nothing else, so the accumulator's upper bits must
 * survive: the initial value is deliberately full of 1s in every other byte. */
static unsigned long t_slodsb(unsigned long init, unsigned int n, long *ds,
                              long *c)
{
    const unsigned char *s = sbuf;
    unsigned long cnt = n;
    unsigned long a = init;
    __asm__ volatile ("cld\n\trep lodsb"
                      : "+S"(s), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    *ds = (long)((const unsigned char *)s - sbuf);
    *c = (long)cnt;
    return a;
}

/* lodsl writes EAX, which zero-extends into RAX. */
static unsigned long t_lodsl(unsigned long init, unsigned int n, long *ds,
                             long *c)
{
    const unsigned char *s = sbuf;
    unsigned long cnt = n;
    unsigned long a = init;
    __asm__ volatile ("cld\n\trep lodsl"
                      : "+S"(s), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    *ds = (long)((const unsigned char *)s - sbuf);
    *c = (long)cnt;
    return a;
}

#define SFLAGS                                                                    \
    "seto %[o]\n\tsets %[s]\n\tsetz %[z]\n\tsetc %[c]\n\tsetp %[p]\n\t"

static void sfl(unsigned char *fl, unsigned char o, unsigned char s,
                unsigned char z, unsigned char c, unsigned char p)
{
    fl[0] = o;
    fl[1] = s;
    fl[2] = z;
    fl[3] = c;
    fl[4] = p;
}

/* repe cmpsb: continue while the bytes are equal. */
static void t_scmps(unsigned char *fl, long *ds, long *dd, long *c)
{
    const unsigned char *s = sbuf;
    unsigned char *d = dbuf;
    unsigned long cnt = 16;
    unsigned char o = 0, sf = 0, z = 0, cf = 0, p = 0;
    __asm__ volatile ("cld\n\trepe cmpsb\n\t" SFLAGS
                      : [o] "=r"(o), [s] "=r"(sf), [z] "=r"(z), [c] "=r"(cf),
                        [p] "=r"(p), "+S"(s), "+D"(d), "+c"(cnt)
                      :
                      : "memory");
    sfl(fl, o, sf, z, cf, p);
    *ds = (long)((const unsigned char *)s - sbuf);
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
}

/* repne scasb: continue while the bytes differ, so the loop finds the needle. */
static void t_sscas(unsigned long needle, unsigned int n, unsigned char *fl,
                    long *dd, long *c)
{
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    unsigned long a = needle;
    unsigned char o = 0, sf = 0, z = 0, cf = 0, p = 0;
    __asm__ volatile ("cld\n\trepne scasb\n\t" SFLAGS
                      : [o] "=r"(o), [s] "=r"(sf), [z] "=r"(z), [c] "=r"(cf),
                        [p] "=r"(p), "+D"(d), "+c"(cnt), "+a"(a)
                      :
                      : "memory");
    sfl(fl, o, sf, z, cf, p);
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
}

/* FS:[0] as the movsb source: the base comes from arch_prctl and only the
 * source side takes it (the destination is ES:[rdi], whose base is 0). */
static unsigned long t_smovs_fs(unsigned int n, long *ds, long *dd, long *c)
{
    const unsigned char *s = (const unsigned char *)0;
    unsigned char *d = dbuf;
    unsigned long cnt = n;
    __asm__ volatile ("cld\n\t.byte 0x64, 0xf3, 0xa4"
                      : "+S"(s), "+D"(d), "+c"(cnt)
                      :
                      : "memory");
    *ds = (long)(unsigned long)s;
    *dd = (long)(d - dbuf);
    *c = (long)cnt;
    return 0;
}

/* One-shot `cmpsb %fs:(rsi),es:(rdi)` with the same base. */
static void t_scmps_fs(unsigned char *fl, long *ds, long *dd)
{
    const unsigned char *s = (const unsigned char *)0;
    unsigned char *d = dbuf;
    unsigned char o = 0, sf = 0, z = 0, cf = 0, p = 0;
    __asm__ volatile ("cld\n\t.byte 0x64, 0xa6\n\t" SFLAGS
                      : [o] "=r"(o), [s] "=r"(sf), [z] "=r"(z), [c] "=r"(cf),
                        [p] "=r"(p), "+S"(s), "+D"(d)
                      :
                      : "memory");
    sfl(fl, o, sf, z, cf, p);
    *ds = (long)(unsigned long)s;
    *dd = (long)(d - dbuf);
}

/* 67 f3 a5: ECX counts 32-bit elements and ESI/EDI are the address registers.
 * The pointers carry a 1 in bit 32, so an implementation that ignored the
 * 0x67 prefix would address 4 GiB too high instead of accidentally working. */
static unsigned long t_smovs67(unsigned int n, long *ds, long *dd, long *c)
{
    const unsigned char *s =
        (const unsigned char *)((unsigned long)sbuf | 0x100000000UL);
    unsigned char *d = (unsigned char *)((unsigned long)dbuf | 0x100000000UL);
    unsigned long cnt = n;
    __asm__ volatile ("cld\n\t.byte 0x67, 0xf3, 0xa5"
                      : "+S"(s), "+D"(d), "+c"(cnt)
                      :
                      : "memory");
    *ds = (long)((unsigned long)s - (unsigned long)sbuf);
    *dd = (long)((unsigned long)d - (unsigned long)dbuf);
    *c = (long)cnt;
    return 0;
}

/* f3 c3 (rep ret) is AMD's return thunk spelling; it behaves as a plain ret. */
__attribute__((used, naked)) static unsigned long t_repret(unsigned long x)
{
    __asm__ volatile (
        "leaq 7(%rdi), %rax\n"
        ".byte 0xf3, 0xc3\n");
}

/* f3 90 (pause) is a no-op for a single-threaded guest. */
static unsigned long t_pause(unsigned long x)
{
    __asm__ volatile (".byte 0xf3, 0x90" : : : "memory");
    return x + 0x1234;
}


/* ---- driver -------------------------------------------------------------- */

static unsigned long pack5(const unsigned char *f)
{
    return (unsigned long)f[0] | ((unsigned long)f[1] << 1)
           | ((unsigned long)f[2] << 2) | ((unsigned long)f[3] << 3)
           | ((unsigned long)f[4] << 4);
}

/* ---- 0x67 (address-size override) ---------------------------------------- */

/* The binary is static and non-PIE, so a real 32-bit absolute address reaches
 * these globals: the same situation as the `67 e8` call gcc emits in
 * uya-agent's _start. The 0x67 encodings are spelled as bytes because gas
 * silently drops the prefix on some forms ("skipping prefixes on `call'") and
 * picks the moffs encoding for an absolute mov; the differential run below
 * then executes exactly these bytes natively and lifted. */
volatile unsigned int x32_mem;

extern unsigned x32_load_abs(void);
extern void x32_store_abs(unsigned v);
extern unsigned x32_load_base(unsigned long p);
extern unsigned x32_load_eip(void);
extern unsigned x32_call67(void);
extern unsigned x32_leal(unsigned long p);

__asm__(
    ".text\n\t"
    /* unsigned x32_load_abs(void): mov eax,[disp32], SIB base=5 mod=0 */
    ".globl x32_load_abs\n\t"
    ".type x32_load_abs,@function\n"
    "x32_load_abs:\n\t"
    "  .byte 0x67,0x8b,0x04,0x25\n\t"
    "  .long x32_mem\n\t"
    "  ret\n\t"
    ".size x32_load_abs,.-x32_load_abs\n\t"
    /* void x32_store_abs(unsigned v): mov [disp32],eax */
    ".globl x32_store_abs\n\t"
    ".type x32_store_abs,@function\n"
    "x32_store_abs:\n\t"
    "  movl %edi,%eax\n\t"
    "  .byte 0x67,0x89,0x04,0x25\n\t"
    "  .long x32_mem\n\t"
    "  ret\n\t"
    ".size x32_store_abs,.-x32_store_abs\n\t"
    /* unsigned x32_load_base(unsigned long p): mov eax,[eax]; the high half of
     * the 64-bit argument must be ignored by the 32-bit address. */
    ".globl x32_load_base\n\t"
    ".type x32_load_base,@function\n"
    "x32_load_base:\n\t"
    "  movq %rdi,%rax\n\t"
    "  .byte 0x67,0x8b,0x00\n\t"
    "  ret\n\t"
    ".size x32_load_base,.-x32_load_base\n\t"
    /* unsigned x32_load_eip(void): mov eax,[eip+disp32] (mod=00,rm=101). Under
     * 0x67 that encoding stays instruction-relative, but to EIP. */
    ".globl x32_load_eip\n\t"
    ".type x32_load_eip,@function\n"
    "x32_load_eip:\n\t"
    "  .byte 0x67,0x8b,0x05\n\t"
    "  .long x32_mem - . - 4\n\t"
    "  ret\n\t"
    ".size x32_load_eip,.-x32_load_eip\n\t"
    /* unsigned x32_call67(void): the addr32 direct call the decoder rejected.
     * The callee returns to the ret below, which returns to the C caller. */
    ".globl x32_call67\n\t"
    ".type x32_call67,@function\n"
    "x32_call67:\n\t"
    "  .byte 0x67,0xe8\n\t"
    "  .long x32_callee - . - 4\n\t"
    "  ret\n\t"
    ".size x32_call67,.-x32_call67\n\t"
    ".globl x32_callee\n\t"
    ".type x32_callee,@function\n"
    "x32_callee:\n\t"
    "  movl $0x2a,%eax\n\t"
    "  ret\n\t"
    ".size x32_callee,.-x32_callee\n\t"
    /* unsigned x32_leal(unsigned long p): lea eax,[eax+0x10]; the 32-bit
     * address sum wraps, so 0xfffffff8 + 0x10 is 8. */
    ".globl x32_leal\n\t"
    ".type x32_leal,@function\n"
    "x32_leal:\n\t"
    "  movl %edi,%eax\n\t"
    "  .byte 0x67,0x8d,0x40,0x10\n\t"
    "  ret\n\t"
    ".size x32_leal,.-x32_leal\n\t"
);

void _start(void)
{
    unsigned char fl[8];
    unsigned long r = 0;
    unsigned long f = 0;

    orec("leave", t_leave(0x1111111111111111UL), 0, 1);
    orec("retimm", t_retimm(), 0, 1);
    orec("pushmem", t_push_mem(0x2222222222222222UL), 0, 1);
    orec("pushreg", t_push_reg(0x3333333333333333UL), 0, 1);
    orec("push16", t_push16(0xbeef), 0, 1);
    orec("repeatpfx", t_repeat_prefix(0x12345678UL), 0, 1);
    orec("repeatlock", t_repeat_lock(5), 0, 1);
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

    /* test: the destination is never written. Every memory record prints the
     * slot after the instruction, so a stray store changes the output; the
     * register records print the destination register itself. The operands are
     * chosen so ZF, SF, PF=1 and PF=0 each appear at least once. */
    {
        unsigned int t32_slot = 0x00008018U;
        unsigned char t8_slot = 0x80;
        unsigned long t64_slot = 0xffffffff80000000UL;

        /* 0x00008018 & 0x8000 = 0x8000 (bit 15 is set): the non-zero result
         * path, ZF=0, SF=0, PF=1 (low byte 0x00), CF=OF=0. */
        r = t_test32_lo(&t32_slot, fl);
        orec("test32nz", r, pack5(fl), 2);
        /* 0x00010000 has bit 16, not bit 15, so the AND is zero: ZF=1, PF=1. */
        t32_slot = 0x00010000U;
        r = t_test32_lo(&t32_slot, fl);
        orec("test32z", r, pack5(fl), 2);
        /* 0x80000001 & 0x80000001 = 0x80000001: SF=1, ZF=0, PF=0. */
        t32_slot = 0x80000001U;
        r = t_test32_sf(&t32_slot, fl);
        orec("test32sf", r, pack5(fl), 2);

        /* 0xffffffff80000000 & 0xffffffff80000000 = itself: SF=1, ZF=0, PF=1
         * (low byte 0x00). */
        r = t_test64(&t64_slot, fl);
        orec("test64imm-m", r, pack5(fl), 2);
        /* The imm32 0x80000000 is sign-extended, so it covers bits 31..63.
         * 0x0000000100000000 (bit 32) ANDs to itself: ZF=0, PF=1. A lifter
         * that zero-extended the imm32 would AND it to zero and print 0x14
         * here instead of 0x10, so this record pins the sign extension. */
        t64_slot = 0x0000000100000000UL;
        r = t_test64(&t64_slot, fl);
        orec("test64hi", r, pack5(fl), 2);

        /* testb: 0x80 & 0x80 = 0x80 -> SF=1, ZF=0, PF=0 (one bit). */
        r = t_test8(&t8_slot, fl);
        orec("test8sf", r, pack5(fl), 2);
        /* 0x00 & 0x80 = 0 -> ZF=1, SF=0, PF=1. */
        t8_slot = 0x00;
        r = t_test8(&t8_slot, fl);
        orec("test8z", r, pack5(fl), 2);

        /* test eax, ecx: 0x80000000 & 0x0000000f = 0 -> ZF=1, PF=1, and eax
         * still holds 0x80000000. */
        r = t_test_reg(0x80000000UL, 0x0000000fUL, fl);
        orec("testreg", r, pack5(fl), 2);
        /* 0x8000000f & 0x0000000f = 0x0f -> ZF=0, PF=1 (four bits). */
        r = t_test_reg(0x8000000fUL, 0x0000000fUL, fl);
        orec("testregnz", r, pack5(fl), 2);

        /* test eax, 0xf: 0x80000000 & 0xf = 0 -> ZF=1, PF=1, eax unchanged. */
        r = t_test_imm_reg(0x80000000UL, fl);
        orec("testimmreg", r, pack5(fl), 2);
        /* 0x00000003 & 0xf = 3 -> ZF=0, PF=0 (two bits). */
        r = t_test_imm_reg(0x00000003UL, fl);
        orec("testimmregnz", r, pack5(fl), 2);
    }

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

    /* movsxd: one-byte 0x63, register and memory, positive and negative. */
    orec("movsxd_pos", t_movsxd_reg(0x12345678), 0, 1);
    orec("movsxd_neg", t_movsxd_reg(-123456789), 0, 1);
    orec("movsxd_max", t_movsxd_reg(2147483647), 0, 1);
    orec("movsxd_min", t_movsxd_reg(-2147483647 - 1), 0, 1);
    orec("movsxd_m0", t_movsxd_mem(-123456789), 0, 1);
    orec("movsxd_m1", t_movsxd_mem(0x7ffffffd), 0, 1);
    orec("movsxd_c", t_movsxd_c(-2147483647 - 1), 0, 1);

    /* cmpxchg: equal -> slot updated and ZF=1; unequal -> accumulator updated
     * and ZF=0, with the CF/PF/SF/OF of the implicit acc - dest subtraction.
     * The "--" records are the slot after the instruction, so a swapped store
     * direction cannot pass. */
    cx64_slot = 0x1122334455667788UL;
    r = t_cmpxchg64(0x1122334455667788UL, 0x99aabbccddeeff00UL, fl);
    f = pack5(fl);
    orec("cx64eq", r, f, 2);
    orec("cx64eq-m", cx64_slot, 0, 1);
    r = t_cmpxchg64(0x1122334455667788UL, 0x0102030405060708UL, fl);
    f = pack5(fl);
    orec("cx64ne", r, f, 2);
    orec("cx64ne-m", cx64_slot, 0, 1);

    cx32_slot = 0x89abcdefU;
    r = t_cmpxchg32(0x89abcdefU, 0x01234567U, fl);
    f = pack5(fl);
    orec("cx32eq", r, f, 2);
    orec("cx32eq-m", (unsigned long)cx32_slot, 0, 1);
    r = t_cmpxchg32(0x11223344U, 0x55667788U, fl);
    f = pack5(fl);
    orec("cx32ne", r, f, 2);
    orec("cx32ne-m", (unsigned long)cx32_slot, 0, 1);

    cx8_slot = 0x80;
    r = t_cmpxchg8(0x80, 0x7f, fl);
    f = pack5(fl);
    orec("cx8eq", r, f, 2);
    orec("cx8eq-m", (unsigned long)cx8_slot, 0, 1);
    r = t_cmpxchg8(0x00, 0x7f, fl);
    f = pack5(fl);
    orec("cx8ne", r, f, 2);
    orec("cx8ne-m", (unsigned long)cx8_slot, 0, 1);

    r = t_cmpxchg_reg(0x1111111111111111UL, 0x2222222222222222UL,
                      0x1111111111111111UL, fl);
    f = pack5(fl);
    orec("cxrgeq", r, f, 2);
    r = t_cmpxchg_reg(0x3333333333333333UL, 0x2222222222222222UL,
                      0x4444444444444444UL, fl);
    f = pack5(fl);
    orec("cxrgne", r, f, 2);

    /* 0x67: the same code runs natively and lifted; the low absolute address
     * keeps every case inside a 32-bit effective address. */
    x32_mem = 0x5a5a5a5aU;
    orec("addr32_load_abs", x32_load_abs(), 0, 1);
    x32_store_abs(0x11223344U);
    orec("addr32_store_abs", x32_mem, 0, 1);
    orec("addr32_load_base",
         x32_load_base(((unsigned long)&x32_mem) | 0x100000000UL), 0, 1);
    orec("addr32_load_eip", x32_load_eip(), 0, 1);
    orec("addr32_call", x32_call67(), 0, 1);
    orec("addr32_lea", x32_leal(0xfffffff8UL), 0, 1);

    /* string instructions: the dirty range proves how many bytes a store form
     * wrote, the checksum proves what they are, and regpack pins the implicit
     * index/count registers after the instruction. */
    {
        long ds = 0, dd = 0, cx = 0;
        unsigned char fl[5];

        sreset(0x31);
        t_smovsb(16, &ds, &dd, &cx);
        orec("movsb_fwd", dirty(), hsum(dbuf, 16), 2);
        orec("movsb_fwd-r", regpack(ds, dd, cx), 0, 1);

        sreset(0x31);
        t_smovsb_back(16, &ds, &dd, &cx);
        orec("movsb_back", dirty(), hsum(dbuf, 16), 2);
        orec("movsb_back-r", regpack(ds, dd, cx), 0, 1);

        sreset(0x31);
        t_sdf_split(16, &ds, &dd, &cx);
        orec("df_split", dirty(), hsum(dbuf, 16), 2);
        orec("df_split-r", regpack(ds, dd, cx), 0, 1);

        /* RCX = 0: nothing is written, read or counted. */
        sreset(0x31);
        t_smovsb(0, &ds, &dd, &cx);
        orec("movsb_zero", dirty(), hsum(dbuf, 16), 2);
        orec("movsb_zero-r", regpack(ds, dd, cx), 0, 1);

        sreset(0x31);
        t_sstos(0x5a, 8, &dd, &cx);
        orec("stosb", dirty(), hsum(dbuf, 8), 2);
        orec("stosb-r", regpack(0, dd, cx), 0, 1);

        sreset(0x31);
        t_sstosl(0x11223344UL, 4, &dd, &cx);
        orec("stosl", dirty(), hsum(dbuf, 16), 2);
        orec("stosl-r", regpack(0, dd, cx), 0, 1);

        sreset(0x31);
        t_sstosq(0x1122334455667788UL, 2, &dd, &cx);
        orec("stosq", dirty(), hsum(dbuf, 16), 2);
        orec("stosq-r", regpack(0, dd, cx), 0, 1);

        sreset(0x31);
        orec("lodsb", t_slodsb(0xdeadbeefdeadbe00UL, 6, &ds, &cx), 0, 1);
        orec("lodsb-r", regpack(ds, 0, cx), 0, 1);
        orec("lodsl", t_lodsl(0xdeadbeefcafebabeUL, 3, &ds, &cx), 0, 1);
        orec("lodsl-r", regpack(ds, 0, cx), 0, 1);

        /* repe cmpsb on equal buffers: all 16 elements compared, ZF=1. */
        sreset(0x31);
        {
            unsigned int i = 0;
            while (i < 16) {
                dbuf[i] = sbuf[i];
                i = i + 1;
            }
        }
        t_scmps(fl, &ds, &dd, &cx);
        orec("cmps_eq", pack5(fl), 0, 1);
        orec("cmps_eq-r", regpack(ds, dd, cx), 0, 1);

        /* The first difference stops the loop: element 3 differs. */
        sreset(0x31);
        {
            unsigned int i = 0;
            while (i < 16) {
                dbuf[i] = sbuf[i];
                i = i + 1;
            }
            dbuf[3] = (unsigned char)(dbuf[3] ^ 0xff);
        }
        t_scmps(fl, &ds, &dd, &cx);
        orec("cmps_ne", pack5(fl), 0, 1);
        orec("cmps_ne-r", regpack(ds, dd, cx), 0, 1);

        /* repne scasb finds the needle at element 5, then runs off the end. */
        sreset(0x31);
        {
            unsigned int i = 0;
            while (i < 16) {
                dbuf[i] = 0x11;
                i = i + 1;
            }
            dbuf[5] = 0x33;
        }
        t_sscas(0x33, 16, fl, &dd, &cx);
        orec("scas_hit", pack5(fl), 0, 1);
        orec("scas_hit-r", regpack(0, dd, cx), 0, 1);
        t_sscas(0x44, 16, fl, &dd, &cx);
        orec("scas_miss", pack5(fl), 0, 1);
        orec("scas_miss-r", regpack(0, dd, cx), 0, 1);

        /* FS as the source base, set through the same arch_prctl the lifted
         * runtime implements: only base-relative results are printed. */
        sreset(0x31);
        if (arch_set_fs(xbuf) == 0) {
            t_smovs_fs(8, &ds, &dd, &cx);
            orec("movs_fs", dirty(), hsum(dbuf, 8), 2);
            orec("movs_fs-r", regpack(ds, dd, cx), 0, 1);
            {
                unsigned int i = 0;
                while (i < 8) {
                    dbuf[i] = xbuf[i];
                    i = i + 1;
                }
            }
            {
                unsigned int i = 0;
                while (i < 64) {
                    dbuf[i] = 0xa5;
                    i = i + 1;
                }
            }
            t_scmps_fs(fl, &ds, &dd);
            orec("cmps_fs", pack5(fl), 0, 1);
            orec("cmps_fs-r", regpack(ds, dd, 0), 0, 1);
        } else {
            orec("movs_fs", 0xbadUL, 0, 1);
        }

        sreset(0x31);
        t_smovs67(4, &ds, &dd, &cx);
        orec("movs67", dirty(), hsum(dbuf, 16), 2);
        orec("movs67-r", regpack(ds, dd, cx), 0, 1);

        orec("rep_ret", t_repret(0x1000UL), 0, 1);
        orec("pause", t_pause(0x2000UL), 0, 1);
    }

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
