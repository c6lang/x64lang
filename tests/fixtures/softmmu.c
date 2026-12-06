/* SPDX-License-Identifier: MIT */
/* tests/fixtures/softmmu.c -- the D5 differential fixture.
 *
 * Three guest windows are exercised through ordinary x86-64 code, with no
 * runtime help beyond the syscalls the fixtures already use:
 *
 *   stack  a 4 KiB local array, i.e. a guest address near 0x7fffff..., ~100 TiB
 *          from the image at 0x400000. No 1:1 wasm32 memory can hold both. The
 *          buffer is filled, summed back and the *guest address* of the array is
 *          checked to be above 4 GiB: a backend that handed back a host offset
 *          (at most a few tens of MiB) instead of a guest VA fails here.
 *   mmap   one anonymous read/write mapping via syscall 9. The mapping must read
 *          as zero, then it is filled and summed back. Its guest VA is far from
 *          the stack, the image and the brk.
 *   brk    syscall 12: the current break, then a one-page growth, then two
 *          stores at the ends of the new page and a read-back.
 *
 * The program prints only *relations* and the sixteen bytes it read back, never
 * a raw address: both backends have their own guest geometry (the direct table's
 * mmap base is 0x80000000, the IR runtime's is 0x05000000), so an address in the
 * output would differ for a reason that is not a bug. The sampled bytes, the ok
 * flags and the exit status are the differential.
 *
 *   stack=ok high=yes sum=ok data=0123456789abcdef
 *   mmap=ok zero=yes sum=ok data=0123456789abcdef
 *   brk=ok grow=yes
 *
 * The fixture stays inside the direct backend's current instruction subset on
 * purpose: no shift (A1), no SSE, no libc, and every ALU compare is
 * register-with-register or memory-as-destination (`cmp $0,(mem)`), because the
 * direct lowering accepts only the memory-*destination* ALU forms so far.
 * `i & 15` and byte sums only.
 */
static long sys4(long nr, long a, long b, long c)
{
    long ret;
    __asm__ volatile("syscall"
                     : "=a"(ret)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return ret;
}

static long sys6(long nr, long a, long b, long c, long d, long e, long f)
{
    long ret;
    register long r10 __asm__("r10") = d;
    register long r8 __asm__("r8") = e;
    register long r9 __asm__("r9") = f;
    __asm__ volatile("syscall"
                     : "=a"(ret)
                     : "a"(nr), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9)
                     : "rcx", "r11", "memory");
    return ret;
}

static void out(const char *s, unsigned long n)
{
    sys4(1, 1, (long)s, (long)n);
}

static unsigned long slen(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    return n;
}

static void say(const char *s)
{
    out(s, slen(s));
}

static const char ALPHABET[] = "0123456789abcdef";

/* Print the first `n` bytes of `p`, one character each: readable in a log and a
 * direct fingerprint of what the guest actually read back. */
static void say_bytes(const volatile unsigned char *p, unsigned long n)
{
    char buf[32];
    unsigned long i = 0;
    while (i < n && i < sizeof(buf) - 1) {
        buf[i] = (char)p[i];
        i++;
    }
    buf[i] = '\n';
    out(buf, i + 1);
}

/* The same folding sum over a byte sequence and over its expected values. Both
 * loops are register arithmetic once the byte is loaded, so the *comparison* is
 * a register/register one and does not depend on an ALU form the direct
 * backend cannot encode yet. */
/* Two folding accumulators over a byte sequence: a sum and an xor. Both are
 * plain register arithmetic between loads (the direct backend has no shift and
 * no imul yet, and rejects the ALU forms whose *source* is memory), so the
 * comparison at the end is register-with-register. They are not a cryptographic
 * digest -- the sixteen sampled bytes below are the order-sensitive check --
 * but over 8 KiB they catch a translation that reads or writes the wrong
 * window, an off-by-one window offset, or a store that never reached the
 * guest's bytes. */
static volatile unsigned long FOLD_XOR;

static unsigned long fold(const volatile unsigned char *p, unsigned long n)
{
    unsigned long i;
    unsigned long sum = 0;
    unsigned long xh = 0;
    for (i = 0; i < n; i++) {
        unsigned long got = p[i];
        sum = sum + got;
        xh = xh ^ got;
    }
    FOLD_XOR = xh;
    return sum;
}

static unsigned long fold_expect(unsigned long n)
{
    unsigned long i;
    unsigned long sum = 0;
    unsigned long xh = 0;
    for (i = 0; i < n; i++) {
        unsigned long want = (unsigned char)ALPHABET[i & 15ul];
        sum = sum + want;
        xh = xh ^ want;
    }
    FOLD_XOR = xh;
    return sum;
}

#define STACK_BYTES 4096ul
#define MMAP_BYTES 8192ul

static void probe_stack(void)
{
    volatile unsigned char buf[STACK_BYTES];
    unsigned long i;
    unsigned long va;
    unsigned long got;
    unsigned long want;
    unsigned long gotx;
    unsigned long wantx;
    for (i = 0; i < STACK_BYTES; i++)
        buf[i] = (unsigned char)ALPHABET[i & 15ul];
    got = fold(buf, STACK_BYTES);
    gotx = FOLD_XOR;
    want = fold_expect(STACK_BYTES);
    wantx = FOLD_XOR;
    va = (unsigned long)&buf[0];
    /* The address is the guest's stack window on both backends, which is above
     * 4 GiB; a host offset in the direct module's memory is not. */
    say("stack=ok ");
    say(va > 0x100000000ul ? "high=yes " : "high=no ");
    say(got == want && gotx == wantx ? "sum=ok data=" : "sum=bad data=");
    say_bytes(buf, 16);
}

static void probe_mmap(void)
{
    /* mmap(NULL, 8192, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) */
    long p = sys6(9, 0, (long)MMAP_BYTES, 3, 0x22, -1, 0);
    volatile unsigned char *m;
    unsigned long i;
    unsigned long zero = 1;
    unsigned long got;
    unsigned long want;
    unsigned long gotx;
    unsigned long wantx;
    if (p <= 0) {
        say("mmap=fail\n");
        return;
    }
    m = (volatile unsigned char *)p;
    /* A fresh anonymous mapping reads as zero, through the same translation the
     * stores below use; the compare has memory as its destination operand. */
    for (i = 0; i < MMAP_BYTES; i++)
        if (m[i] != 0)
            zero = 0;
    for (i = 0; i < MMAP_BYTES; i++)
        m[i] = (unsigned char)ALPHABET[i & 15ul];
    got = fold(m, MMAP_BYTES);
    gotx = FOLD_XOR;
    want = fold_expect(MMAP_BYTES);
    wantx = FOLD_XOR;
    say("mmap=ok ");
    say(zero ? "zero=yes " : "zero=no ");
    say(got == want && gotx == wantx ? "sum=ok data=" : "sum=bad data=");
    say_bytes(m, 16);
}

static void probe_brk(void)
{
    long cur = sys4(12, 0, 0, 0);
    long next;
    volatile unsigned char *h;
    if (cur <= 0) {
        say("brk=fail\n");
        return;
    }
    next = sys4(12, cur + 4096, 0, 0);
    if (next != cur + 4096) {
        say("brk=bad grow=no\n");
        return;
    }
    h = (volatile unsigned char *)cur;
    h[0] = 0x5a;
    h[4095] = 0xa5;
    say("brk=ok ");
    say(h[0] == 0x5a && h[4095] == 0xa5 ? "grow=yes\n" : "grow=bad\n");
}

void _start(void)
{
    probe_stack();
    probe_mmap();
    probe_brk();
    sys4(60, 0, 0, 0);
    for (;;) {
    }
}