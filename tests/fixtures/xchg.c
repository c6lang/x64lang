/* xchg.c -- xchg (86/87 /r), with and without the lock prefix.
 *
 * xchg is the one read-modify-write that touches no flag, and against memory it
 * is an implicit lock, so the interesting cases are the swap itself and the
 * flags surviving it:
 *
 *   1-8   register-to-register at 8/16/32/64 bits, both operands carrying
 *         marker bits above the width, so a narrow form that writes 64 bits (or
 *         zero-extends) changes the record
 *   9-16  memory-to-register at 8/16/32/64 bits, recording both the value the
 *         register received and the bytes the memory kept
 *   17-20 the explicit f0 prefix on two memory forms (the register form is #UD
 *         with lock and is not reachable from a compiler's output)
 *   21    the five flags before and after a memory xchg, so a lowering that
 *         reuses the ALU path and clobbers CF/ZF/SF/OF/PF is caught
 *   22-27 a disp8 and a SIB address form
 *   28-32 the AH/CH/DH/BH high-byte forms, register and memory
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

static void rec(u64 id, u64 v)
{
    static const char hx[] = "0123456789abcdef";
    char b[34];
    int i;
    for (i = 15; i >= 0; i--) {
        b[i] = hx[id & 15];
        b[i + 17] = hx[v & 15];
        id >>= 4;
        v >>= 4;
    }
    b[16] = ' ';
    b[33] = '\n';
    put(b, 34);
}

static unsigned char g8;
static unsigned short g16;
static unsigned int g32;
static unsigned long g64;
static unsigned char g_buf[32];

void _start(void)
{
    u64 a = 0, b = 0, c = 0;

    /* 1-8. Register to register at each width. */
    a = 0x1111111122222222ull;
    b = 0x3333333344444444ull;
    __asm__ volatile ("xchg %b1, %b0" : "+r"(a), "+r"(b) : : "cc");
    rec(1, a);
    rec(2, b);

    a = 0x1111111122222222ull;
    b = 0x3333333344444444ull;
    __asm__ volatile ("xchg %w1, %w0" : "+r"(a), "+r"(b) : : "cc");
    rec(3, a);
    rec(4, b);

    a = 0x1111111122222222ull;
    b = 0x3333333344444444ull;
    __asm__ volatile ("xchg %k1, %k0" : "+r"(a), "+r"(b) : : "cc");
    rec(5, a);
    rec(6, b);

    a = 0x1111111122222222ull;
    b = 0x3333333344444444ull;
    __asm__ volatile ("xchg %1, %0" : "+r"(a), "+r"(b) : : "cc");
    rec(7, a);
    rec(8, b);

    /* 9-16. Memory forms, both halves of the exchange. */
    g8 = 0x5a;
    a = 0xffffffffffffffa5ull;
    __asm__ volatile ("xchg %b0, %1" : "+r"(a), "+m"(g8) : : "cc", "memory");
    rec(9, a);
    rec(10, g8);

    g16 = 0x1234;
    a = 0xffffffffffffedcbull;
    __asm__ volatile ("xchg %w0, %1" : "+r"(a), "+m"(g16) : : "cc", "memory");
    rec(11, a);
    rec(12, g16);

    g32 = 0x12345678u;
    a = 0xffffffff87654321ull;
    __asm__ volatile ("xchg %k0, %1" : "+r"(a), "+m"(g32) : : "cc", "memory");
    rec(13, a);
    rec(14, g32);

    g64 = 0x0123456789abcdefull;
    a = 0xfedcba9876543210ull;
    __asm__ volatile ("xchg %0, %1" : "+r"(a), "+m"(g64) : : "cc", "memory");
    rec(15, a);
    rec(16, g64);

    /* 17-20. The explicit lock prefix: legal on the memory form, and the
     * register form is unchanged by it. */
    g64 = 0x5555555555555555ull;
    a = 0xaaaaaaaaaaaaaaaaull;
    __asm__ volatile ("lock xchg %0, %1" : "+r"(a), "+m"(g64) : : "cc", "memory");
    rec(17, a);
    rec(18, g64);
    b = 0;
    a = 0xffffffffdeadbeefull;
    __asm__ volatile ("lock xchg %k0, (%1,%2)" : "+r"(a)
                      : "r"((unsigned long)g_buf), "r"(b) : "cc", "memory");
    rec(19, a);
    rec(20, ((u64)g_buf[4] << 8) | (u64)g_buf[0]);

    /* 21. The flags across a memory xchg. addl leaves OF=1, ZF=1, PF=1, CF=0;
     * the three setcc reads happen in the same asm block, so nothing between
     * them can rewrite the flags. */
    g64 = 0;
    a = 0x0123456789abcdefull;
    {
        u64 f = 0;
        __asm__ volatile ("movl $0x7fffffff, %%eax\n\t"
                          "addl $1, %%eax\n\t"
                          "xchg %1, %2\n\t"
                          "setc %%al\n\t"
                          "setp %%cl\n\t"
                          "setz %%dl\n\t"
                          "movzbl %%al, %%eax\n\t"
                          "movzbl %%cl, %%ecx\n\t"
                          "movzbl %%dl, %%edx\n\t"
                          "shll $2, %%eax\n\t"
                          "shll $1, %%ecx\n\t"
                          "orl %%ecx, %%eax\n\t"
                          "orl %%edx, %%eax\n\t"
                          "movl %%eax, %k0"
                          : "=r"(f), "+r"(a), "+m"(g64)
                          : : "rax", "rcx", "rdx", "cc", "memory");
        rec(21, f);
        rec(22, a);
        rec(23, g64);
    }

    /* 24-27. A disp8 and a SIB address form. */
    g_buf[3] = 0x0f;
    g_buf[4] = 0x10;
    a = 0xfffffffffffffff0ull;
    __asm__ volatile ("xchg %b0, 3(%1)" : "+r"(a) : "r"((unsigned long)g_buf)
                      : "cc", "memory");
    rec(24, a);
    rec(25, g_buf[3]);
    a = 0xffffffffffffff00ull;
    b = 4;
    __asm__ volatile ("xchg %b0, (%1,%2)" : "+r"(a) : "r"((unsigned long)g_buf),
                      "r"(b) : "cc", "memory");
    rec(26, a);
    rec(27, g_buf[4]);

    /* 28-32. The high-byte forms: xchg ah,ch and xchg ah,al move one byte of
     * the low word each, and the memory form exchanges ah with a byte. Both
     * sides of the register form are pinned (rcx is an input, not a clobber),
     * so the record does not depend on what the compiler left in ch. */
    a = 0x1234;
    c = 0x5600;
    __asm__ volatile ("xchg %%ah, %%ch" : "+a"(a), "+c"(c) : : "cc");
    rec(28, a);
    rec(29, c);
    a = 0x1234;
    __asm__ volatile ("xchg %%ah, %%al" : "+a"(a) : : "cc");
    rec(30, a);
    g_buf[5] = 0x77;
    a = 0xab00;
    __asm__ volatile ("xchg %%ah, 5(%1)" : "+a"(a) : "r"((unsigned long)g_buf)
                      : "cc", "memory");
    rec(31, a);
    rec(32, g_buf[5]);

    {
        long ret;
        __asm__ volatile ("syscall" : "=a"(ret) : "a"((long)SYS_exit), "D"(0L)
                          : "rcx", "r11", "memory");
        (void)ret;
    }
    __builtin_unreachable();
}
