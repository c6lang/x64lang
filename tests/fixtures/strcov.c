/* strcov.c -- the string family and the direction flag differential.
 *
 * cld/std write DF (RFLAGS bit 10) and nothing else; movs/stos/lods/cmps/scas
 * read it together with the implicit index registers RSI/RDI/RCX (or ESI/EDI/
 * ECX under 0x67). Every case is set up so that a wrong direction, a wrong
 * element width, a missed `rep` guard, a counter that is not decremented after
 * the element, or a comparison that picks the wrong operand order changes a
 * recorded byte:
 *
 *   1-3   rep movsb forward, backward (DF=1) and the DF=1-then-0 handoff
 *   4-5   overlapping copies in both directions (forward smears, backward is
 *         a memmove) -- the one case where DF is observable from the data
 *   6-8   element widths 2/4/8 for movs, and rep stos at 1/2/4/8
 *   9-10  rep lods at 1/4/8, including the byte accumulator merge
 *   11-13 repne scasb found / not found, repe scasb stopping early
 *   14-16 repe cmpsb equal and differing, and the [rsi]-[rdi] operand order
 *   17    scasb with DF=1
 *   18-19 a single-shot form (no rep) leaving RCX untouched, and rep with
 *         RCX=0 touching no memory
 *   20    the 0x67 (32-bit address and counter) form
 *   21    a backward rep movsq
 *
 * The records are `id value` pairs of 16 hex digits, so the native run, the
 * lifted IR chain and the direct backend can be compared byte for byte.
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;

static void put(const void *p, unsigned long n)
{
    long ret;
    __asm__ volatile ("syscall" : "=a"(ret)
        : "a"((long)SYS_write), "D"(1L), "S"(p), "d"((long)n)
        : "rcx", "r11", "memory");
    (void)ret;
}

static void hx16(u64 v, char *p)
{
    static const char hx[] = "0123456789abcdef";
    int i;
    for (i = 15; i >= 0; i--) {
        p[i] = hx[v & 15];
        v >>= 4;
    }
}

static void rec(u64 id, u64 v)
{
    char b[34];
    hx16(id, b);
    b[16] = ' ';
    hx16(v, b + 17);
    b[33] = '\n';
    put(b, 34);
}

/* A multiply-free fold of a byte buffer (`h = (h << 5) + h + byte`), so the
 * fixture stays inside the instruction subset every backend lowers. */
static u64 fold(const volatile unsigned char *p, int n)
{
    u64 h = 0xcbf29ce484222325ull;
    int i;
    for (i = 0; i < n; i++)
        h = (h << 5) + h + (u64)p[i];
    return h;
}

static void fill(volatile unsigned char *p, int n, unsigned char v)
{
    int i;
    for (i = 0; i < n; i++)
        p[i] = v;
}

static void copy(volatile unsigned char *d, const volatile unsigned char *s,
                 int n)
{
    int i;
    for (i = 0; i < n; i++)
        d[i] = s[i];
}

static volatile unsigned char g_src[64];
static volatile unsigned char g_dst[64];
static volatile unsigned char g_alt[64];
static volatile u64 g_out[8];

/* The pattern the source buffers are reset to: distinct per index and never
 * zero, so a wrong direction or width shows up in the fold. */
static void reset_src(void)
{
    int i;
    for (i = 0; i < 64; i++)
        g_src[i] = (unsigned char)((i << 3) ^ i ^ 1);
}

/* Its own scope so no compiler's scratch state can leak between cases. */
#define ASM(body) __asm__ volatile (body \
    ::: "rax", "rbx", "rcx", "rdx", "rsi", "rdi", "memory")

int _start(void)
{
    reset_src();

    /* 1. rep movsb forward: DF already clear (the entry value, 0x202). */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $16, %%ecx\n\t"
        "cld\n\t"
        "rep movsb\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)\n\t"
        "movq %%rcx, g_out+16(%%rip)");
    rec(1, fold(g_dst, 20));
    rec(2, g_out[0] - (u64)(unsigned long)g_src);
    rec(3, g_out[1] - (u64)(unsigned long)g_dst);
    rec(4, g_out[2]);

    /* 2. rep movsb backward: DF=1 walks both index registers down. */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "addq $15, %%rsi\n\t"
        "addq $15, %%rdi\n\t"
        "movl $16, %%ecx\n\t"
        "std\n\t"
        "rep movsb\n\t"
        "cld\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(5, fold(g_dst, 20));
    rec(6, g_out[0] - (u64)(unsigned long)g_src);
    rec(7, g_out[1] - (u64)(unsigned long)g_dst);

    /* 3. The block above ended with cld, so this forward copy must walk up
     * without clearing DF itself: a std that leaks out of a block fails here. */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "rep movsb\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(8, fold(g_dst, 12));
    rec(9, g_out[0] - (u64)(unsigned long)g_dst);

    /* 4. Overlapping copy with DF=0: each element is read *after* the previous
     * one was written one byte higher, so the source smears forward. */
    fill(g_src, 16, 0);
    fill(g_src + 0, 8, 0x10);
    for (int i = 0; i < 8; i++)
        g_src[i] = (unsigned char)(0x20 + i);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_src+1(%%rip), %%rdi\n\t"
        "movl $7, %%ecx\n\t"
        "cld\n\t"
        "rep movsb\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(10, fold(g_src, 12));
    rec(11, g_out[0] - (u64)(unsigned long)g_src);

    /* 5. The same overlap with DF=1 is the memmove answer: the copy runs from
     * the top down, so every source byte is still the original. */
    for (int i = 0; i < 8; i++)
        g_src[i] = (unsigned char)(0x20 + i);
    ASM("leaq g_src+6(%%rip), %%rsi\n\t"
        "leaq g_src+7(%%rip), %%rdi\n\t"
        "movl $7, %%ecx\n\t"
        "std\n\t"
        "rep movsb\n\t"
        "cld\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(12, fold(g_src, 12));
    rec(13, g_out[0] - (u64)(unsigned long)g_src);

    /* 6. rep movsw / movsl / movsq: one record per element width. */
    reset_src();
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $3, %%ecx\n\t"
        "cld\n\t"
        "rep movsw\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(14, fold(g_dst, 10));
    rec(15, g_out[0] - (u64)(unsigned long)g_dst);
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $2, %%ecx\n\t"
        "rep movsl\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(16, fold(g_dst, 10));
    rec(17, g_out[0] - (u64)(unsigned long)g_dst);
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $2, %%ecx\n\t"
        "rep movsq\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(18, fold(g_dst, 18));
    rec(19, g_out[0] - (u64)(unsigned long)g_dst);

    /* 7. rep stos at all four widths: the store value is the accumulator. */
    fill(g_dst, 48, 0xee);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "movl $0xa5, %%eax\n\t"
        "cld\n\t"
        "rep stosb\n\t"
        "movq %%rdi, g_out+0(%%rip)\n\t"
        "movq %%rax, g_out+8(%%rip)");
    rec(20, fold(g_dst, 12));
    rec(21, g_out[0] - (u64)(unsigned long)g_dst);
    rec(22, g_out[1]);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $3, %%ecx\n\t"
        "movl $0xbeef, %%eax\n\t"
        "rep stosw\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(23, fold(g_dst, 10));
    rec(24, g_out[0] - (u64)(unsigned long)g_dst);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $2, %%ecx\n\t"
        "movl $0x12345678, %%eax\n\t"
        "rep stosl\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(25, fold(g_dst, 10));
    rec(26, g_out[0] - (u64)(unsigned long)g_dst);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $2, %%ecx\n\t"
        "movabsq $0x0102030405060708, %%rax\n\t"
        "rep stosq\n\t"
        "movq %%rdi, g_out+0(%%rip)");
    rec(27, fold(g_dst, 18));
    rec(28, g_out[0] - (u64)(unsigned long)g_dst);

    /* 8. rep lods at 1/4/8. The byte form must *merge* into AL, so the upper
     * half of the seeded RAX has to survive. */
    reset_src();
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "movl $4, %%ecx\n\t"
        "movabsq $0xdead000000000000, %%rax\n\t"
        "cld\n\t"
        "rep lodsb\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rax, g_out+8(%%rip)");
    rec(29, g_out[0] - (u64)(unsigned long)g_src);
    rec(30, g_out[1]);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "movl $2, %%ecx\n\t"
        "movabsq $0xffffffffffffffff, %%rax\n\t"
        "rep lodsl\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rax, g_out+8(%%rip)");
    rec(31, g_out[0] - (u64)(unsigned long)g_src);
    rec(32, g_out[1]);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "movl $2, %%ecx\n\t"
        "rep lodsq\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rax, g_out+8(%%rip)");
    rec(33, g_out[0] - (u64)(unsigned long)g_src);
    rec(34, g_out[1]);

    /* 9. repne scasb: compare AL against [RDI], repeat while different. */
    fill(g_dst, 32, 0x11);
    g_dst[3] = 0x5a;
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "movl $0x5a, %%eax\n\t"
        "cld\n\t"
        "repne scasb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)\n\t"
        "sete %%dl\n\t"
        "setne %%bl\n\t"
        "movzbl %%dl, %%edx\n\t"
        "movzbl %%bl, %%ebx\n\t"
        "shll $1, %%edx\n\t"
        "orl %%ebx, %%edx\n\t"
        "movq %%rdx, g_out+16(%%rip)");
    rec(35, g_out[0]);
    rec(36, g_out[1] - (u64)(unsigned long)g_dst);
    rec(37, g_out[2]);

    /* ...and the not-found case: the counter runs out with RDI one past the
     * last element it compared. */
    fill(g_dst, 32, 0x11);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $6, %%ecx\n\t"
        "movl $0x99, %%eax\n\t"
        "repne scasb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(38, g_out[0]);
    rec(39, g_out[1] - (u64)(unsigned long)g_dst);

    /* 10. repe scasb stops on the first difference: four equal elements with
     * RCX = 8 leave RCX = 4. */
    fill(g_dst, 32, 0x11);
    fill(g_dst, 4, 0x77);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "movl $0x77, %%eax\n\t"
        "cld\n\t"
        "repe scasb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(41, g_out[0]);
    rec(42, g_out[1] - (u64)(unsigned long)g_dst);

    /* 11. repe cmpsb on equal buffers consumes the whole count... */
    reset_src();
    copy(g_alt, g_src, 32);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_alt(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "cld\n\t"
        "repe cmpsb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rsi, g_out+8(%%rip)\n\t"
        "movq %%rdi, g_out+16(%%rip)");
    rec(43, g_out[0]);
    rec(44, g_out[1] - (u64)(unsigned long)g_src);
    rec(45, g_out[2] - (u64)(unsigned long)g_alt);

    /* ...and on a difference at the third element it stops with RCX = 5 and
     * the flags of *that* comparison: [rsi] 0x20 > [rdi] 0x10, so CF=0/ZF=0. */
    copy(g_alt, g_src, 32);
    g_alt[2] = 0x10;
    g_src[2] = 0x20;
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_alt(%%rip), %%rdi\n\t"
        "movl $8, %%ecx\n\t"
        "repe cmpsb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rsi, g_out+8(%%rip)\n\t"
        "setc %%al\n\t"
        "sete %%bl\n\t"
        "sets %%dl\n\t"
        "seto %%sil\n\t"
        "movzbl %%al, %%eax\n\t"
        "movzbl %%bl, %%ebx\n\t"
        "movzbl %%dl, %%edx\n\t"
        "movzbl %%sil, %%esi\n\t"
        "shll $1, %%ebx\n\t"
        "orl %%ebx, %%eax\n\t"
        "shll $2, %%edx\n\t"
        "orl %%edx, %%eax\n\t"
        "shll $3, %%esi\n\t"
        "orl %%esi, %%eax\n\t"
        "movq %%rax, g_out+16(%%rip)");
    rec(46, g_out[0]);
    rec(47, g_out[1] - (u64)(unsigned long)g_src);
    rec(48, g_out[2]);

    /* 12. The operand order is [RSI] - [RDI]: swapping the buffers flips
     * CF/SF, so a lifter that subtracts the other way round cannot hide. */
    reset_src();
    copy(g_alt, g_src, 32);
    g_alt[0] = 0x40;
    g_src[0] = 0x10;
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_alt(%%rip), %%rdi\n\t"
        "movl $1, %%ecx\n\t"
        "cld\n\t"
        "repe cmpsb\n\t"
        "setc %%al\n\t"
        "sete %%bl\n\t"
        "sets %%dl\n\t"
        "movzbl %%al, %%eax\n\t"
        "movzbl %%bl, %%ebx\n\t"
        "movzbl %%dl, %%edx\n\t"
        "shll $1, %%ebx\n\t"
        "orl %%ebx, %%eax\n\t"
        "shll $2, %%edx\n\t"
        "orl %%edx, %%eax\n\t"
        "movq %%rax, g_out+0(%%rip)");
    rec(49, g_out[0]);
    ASM("leaq g_alt(%%rip), %%rsi\n\t"
        "leaq g_src(%%rip), %%rdi\n\t"
        "movl $1, %%ecx\n\t"
        "repe cmpsb\n\t"
        "setc %%al\n\t"
        "sete %%bl\n\t"
        "sets %%dl\n\t"
        "movzbl %%al, %%eax\n\t"
        "movzbl %%bl, %%ebx\n\t"
        "movzbl %%dl, %%edx\n\t"
        "shll $1, %%ebx\n\t"
        "orl %%ebx, %%eax\n\t"
        "shll $2, %%edx\n\t"
        "orl %%edx, %%eax\n\t"
        "movq %%rax, g_out+0(%%rip)");
    rec(50, g_out[0]);

    /* 13. scasb with DF=1 scans downward from the top of the buffer. */
    fill(g_dst, 32, 0x11);
    g_dst[4] = 0x33;
    ASM("leaq g_dst+9(%%rip), %%rdi\n\t"
        "movl $6, %%ecx\n\t"
        "movl $0x33, %%eax\n\t"
        "std\n\t"
        "repne scasb\n\t"
        "cld\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(51, g_out[0]);
    rec(52, g_out[1] - (u64)(unsigned long)g_dst);

    /* 14. A single-shot movsb (no rep) must not touch RCX at all. */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src(%%rip), %%rsi\n\t"
        "leaq g_dst(%%rip), %%rdi\n\t"
        "movl $0x1234, %%ecx\n\t"
        "cld\n\t"
        "movsb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rsi, g_out+8(%%rip)\n\t"
        "movq %%rdi, g_out+16(%%rip)");
    rec(53, g_out[0]);
    rec(54, g_out[1] - (u64)(unsigned long)g_src);
    rec(55, g_out[2] - (u64)(unsigned long)g_dst);
    rec(56, fold(g_dst, 4));

    /* 15. rep with RCX = 0 stores nothing and leaves both indices alone. */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "xorl %%ecx, %%ecx\n\t"
        "rep stosb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(57, g_out[0]);
    rec(58, g_out[1] - (u64)(unsigned long)g_dst);
    rec(59, fold(g_dst, 4));

    /* 16. addr32 rep stosb: ECX/EDI address the same buffers (static data is
     * well below 4 GiB), and the 32-bit writes zero-extend EDI. */
    fill(g_dst, 32, 0xee);
    ASM("leaq g_dst(%%rip), %%rdi\n\t"
        "movl $5, %%ecx\n\t"
        "movl $0x6b, %%eax\n\t"
        "cld\n\t"
        "addr32 rep stosb\n\t"
        "movq %%rcx, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(60, fold(g_dst, 8));
    rec(61, g_out[0]);
    rec(62, g_out[1] - (u64)(unsigned long)g_dst);

    /* 17. Backward rep movsq: DF=1 at eight bytes per element. */
    reset_src();
    fill(g_dst, 32, 0xee);
    ASM("leaq g_src+16(%%rip), %%rsi\n\t"
        "leaq g_dst+16(%%rip), %%rdi\n\t"
        "movl $3, %%ecx\n\t"
        "std\n\t"
        "rep movsq\n\t"
        "cld\n\t"
        "movq %%rsi, g_out+0(%%rip)\n\t"
        "movq %%rdi, g_out+8(%%rip)");
    rec(63, fold(g_dst, 26));
    rec(64, g_out[0] - (u64)(unsigned long)g_src);
    rec(65, g_out[1] - (u64)(unsigned long)g_dst);

    long ret;
    __asm__ volatile ("syscall" : "=a"(ret) : "a"((long)SYS_exit), "D"(0L)
        : "rcx", "r11", "memory");
    __builtin_unreachable();
}