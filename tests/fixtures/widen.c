/* widen.c -- the sign/zero extension and partial-register-write differential.
 *
 * The M1 extension encodings (0F B6/B7/BE/BF for movzx/movsx at 8 and 16 bits,
 * 63 /r for movsxd from 32 bits) read a register or a memory operand that is
 * *narrower* than the destination.  A narrow register write merges into the
 * 64-bit register -- `movb $0x80, %al` leaves bits 8..63 alone, which is the
 * architecture and is why gcc may keep live garbage there -- so an extension
 * must cut the source down to its own width *before* it widens.  A lowering
 * that trusts the local's upper bits (or that widens a 32-bit source with a
 * plain 32-bit write) silently returns the stale high half.
 *
 * Every case therefore preloads a full 64-bit seed with every bit set in the
 * top half, writes only the low part, and then extends.  The seed bits are the
 * whole point: with a zero high half an incorrect extension is invisible.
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

/* Run `code` on RAX seeded with every upper bit set, then record RAX. */
#define SEED 0x1234567890abcdefULL
#define P(id, code) do {                                                  \
        u64 v_;                                                           \
        __asm__ volatile ("mov %1, %%rax\n\t" code "\n\tmov %%rax, %0"    \
            : "=r"(v_) : "r"((u64)SEED) : "rax");                         \
        rec(id, v_);                                                      \
    } while (0)

static char byte_src = (char)0x80;
static unsigned short word_src = 0x8001u;
static unsigned int dword_src = 0x80000000u;

int _start(void)
{
    long r;

    /* A narrow write merges: the seeded high half must survive untouched. */
    P(1, "movb $0x01, %%al");
    P(2, "movw $0x1101, %%ax");
    P(3, "movb $0x11, %%ah");
    /* ...while a 32-bit write zero-extends into the upper half. */
    P(4, "movl $0x80000000, %%eax");

    /* movzx/movsx from a byte register with live upper bits. */
    P(5, "movb $0x80, %%al\n\tmovzbl %%al, %%eax");
    P(6, "movb $0x80, %%al\n\tmovsbl %%al, %%eax");
    P(7, "movb $0x80, %%al\n\tmovzbq %%al, %%rax");
    P(8, "movb $0x80, %%al\n\tmovsbq %%al, %%rax");

    /* ...from a word register. */
    P(9, "movw $0x8001, %%ax\n\tmovzwl %%ax, %%eax");
    P(10, "movw $0x8001, %%ax\n\tmovswl %%ax, %%eax");
    P(11, "movw $0x8001, %%ax\n\tmovzwq %%ax, %%rax");
    P(12, "movw $0x8001, %%ax\n\tmovswq %%ax, %%rax");

    /* ...from a dword register (movsxd, 63 /r). */
    P(13, "movl $0x80000000, %%eax\n\tmovslq %%eax, %%rax");
    P(14, "movl $0xffffffff, %%eax\n\tmovslq %%eax, %%rax");
    P(15, "movl $0x7fffffff, %%eax\n\tmovslq %%eax, %%rax");

    /* The high-byte registers are the same source width as AL but a different
     * byte of the register, so a read has to shift down before it widens. A
     * REX.W form cannot name AH/CH/DH/BH at all (the encoding has no room for
     * both), so the high-byte cases are 32-bit destinations. */
    P(16, "movzbl %%ah, %%eax");
    P(17, "movsbl %%ah, %%eax");
    P(18, "mov %%rax, %%rdx\n\tmovzbl %%dl, %%eax");
    P(19, "mov %%rax, %%rdx\n\tmovsbl %%dh, %%eax");

    /* Memory operands: the load itself is the narrow read. */
    __asm__ volatile ("movsbl %1, %k0" : "=r"(r) : "m"(byte_src));
    rec(20, (u64)r);
    __asm__ volatile ("movzbl %1, %k0" : "=r"(r) : "m"(byte_src));
    rec(21, (u64)r);
    __asm__ volatile ("movsbq %1, %0" : "=r"(r) : "m"(byte_src));
    rec(22, (u64)r);
    __asm__ volatile ("movswq %1, %0" : "=r"(r) : "m"(word_src));
    rec(23, (u64)r);
    __asm__ volatile ("movslq %1, %0" : "=r"(r) : "m"(dword_src));
    rec(24, (u64)r);

    /* An extension feeding an ALU op re-reads the same narrow source. */
    P(25, "movb $0x80, %%al\n\tmovzbl %%al, %%edx\n\tadd $0x7f, %%edx\n\tmov %%rdx, %%rax");

    long ret;
    __asm__ volatile ("syscall" : "=a"(ret) : "a"((long)SYS_exit), "D"(0L)
        : "rcx", "r11", "memory");
    __builtin_unreachable();
}