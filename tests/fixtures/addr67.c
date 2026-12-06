/* addr67.c -- the 0x67 address-size prefix in the direct wasm32 backend.
 *
 * 0x67 in 64-bit mode shrinks the address *size* to 32 bits: the base and
 * index registers are read as their 32-bit halves, the effective address is
 * truncated to 32 bits before the access, and the implicit index registers of
 * the string family (RSI/RDI/RCX) become ESI/EDI/ECX -- the read is the low
 * half, the write zero-extends, so a `rep movsb` under 0x67 that borrows past
 * zero wraps at 4 GiB and not at 2^64.
 *
 * Every case here puts a poison value above bit 31 of the base register, so a
 * lowering that ignores 0x67 does not merely compute a wrong number -- it
 * addresses memory outside the image. That makes the record a real assertion
 * rather than a tautology: the correct 32-bit truncation is the only encoding
 * of these bytes that reaches the globals below.
 *
 *   1  mov (%eax),%rax         67 48 8b 00   the 64-bit load, 32-bit address
 *   2  mov %rax,(%ecx)         67 48 89 01   the 64-bit store, 32-bit address
 *   3  mov 8(%eax),%ecx        67 8b 48 08   a disp8 through the 32-bit base
 *   4  rep movsb               67 f3 a4      both index registers truncate
 *   5  stosb                   67 aa         the store-side index register
 *   6  movw $0x1234,(%eax)     67 66 c7 00   a 16-bit immediate store
 *
 * Record 2 is read back through the ordinary (no-prefix) path, so the prefixed
 * store and the unprefixed load have to agree on where the global is; record 4
 * copies out of a plain C array, so the prefixed string move and gcc's own
 * addressing have to agree too. The records are `id value` pairs of 16 hex
 * digits, so the native run, the lifted IR chain and the direct backend can be
 * compared byte for byte.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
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

static unsigned long g1 = 0x1122334455667788ul;
static unsigned short g16;
static unsigned char src[8] = {1, 2, 3, 4, 5, 6, 7, 8};
static unsigned char dst[8];
static unsigned char one;

void _start(void)
{
    u64 v = 0;
    u64 low = 0;

    /* 1: a 64-bit load through a 32-bit address. The base register's high half
     * is poison; only the truncation reaches g1. */
    low = (u64)(unsigned long)&g1 | 0x100000000ull;
    v = 0;
    __asm__ volatile (".byte 0x67,0x48,0x8b,0x00"        /* mov (%eax),%rax */
                      : "=a"(v) : "a"(low) : "memory");
    rec(1, v);

    /* 2: the matching 64-bit store, read back through the plain path. */
    low = (u64)(unsigned long)&g1 | 0x200000000ull;
    __asm__ volatile (".byte 0x67,0x48,0x89,0x01"        /* mov %rax,(%ecx) */
                      : : "a"(0x0102030405060708ull), "c"(low) : "memory");
    rec(2, g1);

    /* 3: disp8 on the 32-bit base. g16's neighbour supplies the bytes. */
    g16 = 0;
    low = (u64)(unsigned long)&g16 | 0x300000000ull;
    __asm__ volatile (".byte 0x67,0x8b,0x48,0x08"        /* mov 8(%eax),%ecx */
                      : "=c"(*(unsigned int *)&v)
                      : "a"(low) : "memory");
    rec(3, v & 0xffffffffull);

    /* 4: rep movsb under 0x67 -- both index registers carry poison high halves
     * and the copy must still land in dst. */
    __asm__ volatile ("cld" : : : "memory");
    __asm__ volatile (".byte 0x67,0xf3,0xa4"             /* rep movsb */
                      : : "S"((u64)(unsigned long)src | 0x400000000ull),
                          "D"((u64)(unsigned long)dst | 0x500000000ull),
                          "c"(8L)
                      : "memory");
    rec(4, ((u64)dst[0] << 40) | ((u64)dst[3] << 24) | ((u64)dst[7] << 8)
             | (u64)dst[7]);

    /* 5: stosb under 0x67, the store-side index register alone. */
    one = 0;
    low = (u64)(unsigned long)&one | 0x600000000ull;
    __asm__ volatile (".byte 0x67,0xaa"                  /* stosb %al,(%edi) */
                      : : "a"(0x5aull), "D"(low) : "memory");
    rec(5, one);

    /* 6: a 16-bit immediate store through the 32-bit base, then the plain
     * read-back. */
    g16 = 0;
    low = (u64)(unsigned long)&g16 | 0x700000000ull;
    __asm__ volatile (".byte 0x67,0x66,0xc7,0x00,0x34,0x12"
                      : : "a"(low) : "memory");
    rec(6, g16);

    __asm__ volatile ("syscall" : : "a"((long)SYS_exit), "D"(0L));
    for (;;)
        ;
}