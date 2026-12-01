/* atomics: the M4-2 locked RMW / xchg / mfence subset, on aligned globals.
 *
 * Every memory operand is an 8-byte aligned global, which is exactly the
 * alignment LLVM's atomicrmw needs. Unaligned guest atomics are a documented
 * limitation of the M4-2 subset, so nothing here pretends to support them.
 *
 * The inline asm sequences, all on 64-bit operands:
 *
 *   lock addq $0x11, g   RMW, then the flags must describe the new value
 *   lock subq $0x27, g
 *   lock incq g          CF keeps what the preceding cmpq left behind
 *   lock xorq $0x5a, g
 *   xchgq %r, g          the register receives the old memory word
 *   mfence
 *
 * Each step prints "<tag> <16 hex digits>\n" with the resulting memory word,
 * and locked add/sub/inc also print the CF/ZF/SF/OF/PF bits as a number, so a
 * wrong flag or a wrong memory value changes stdout. As in the other
 * fixtures the exit status is fixed (42): the differential test compares
 * stdout byte-for-byte and the status as a second signal.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* Natural alignment is part of the contract: LLVM's atomicrmw requires it, so
 * the attribute is explicit instead of relying on the ABI's default layout. */
static unsigned long g_add __attribute__((aligned(8))) = 0x00000000ffffffe0UL;
static unsigned long g_sub __attribute__((aligned(8))) = 0x0000000000000010UL;
static unsigned long g_inc __attribute__((aligned(8))) = 0x000000007fffffffUL;
static unsigned long g_xor __attribute__((aligned(8))) = 0x00000000ff00ff00UL;
static unsigned long g_xchg __attribute__((aligned(8))) = 0x0123456789abcdefUL;

/* One write(2) call: the fixture never links a libc. */
static void write_all(const char *p, long n)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
}

static void put_hex(unsigned long v)
{
    char buf[17];
    int i = 0;
    while (i < 16) {
        unsigned long nib = (v >> (unsigned long)(60 - 4 * i)) & 0xfUL;
        buf[i] = "0123456789abcdef"[nib];
        i = i + 1;
    }
    buf[16] = '\n';
    write_all(buf, 17);
}

#define REPORT(tag, value) \
    do { \
        write_all((tag), (long)(sizeof(tag) - 1)); \
        put_hex(value); \
    } while (0)

/* CF=bit0, ZF=bit1, SF=bit2, OF=bit3, PF=bit4. */
#define FLAG_BITS(cf, zf, sf, of, pf) \
    ((unsigned long)(cf) | ((unsigned long)(zf) << 1) | ((unsigned long)(sf) << 2) \
     | ((unsigned long)(of) << 3) | ((unsigned long)(pf) << 4))

static unsigned long lock_add(void)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long v = 0x11UL;
    __asm__ volatile ("lock addq %[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_add),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [v] "r"(v)
                      : "cc", "memory");
    unsigned long bits = FLAG_BITS(cf, zf, sf, of, pf);
    REPORT("add   ", g_add);
    REPORT("add-f ", bits);
    return g_add;
}

static unsigned long lock_sub(void)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long v = 0x27UL;
    __asm__ volatile ("lock subq %[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_sub),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [v] "r"(v)
                      : "cc", "memory");
    unsigned long bits = FLAG_BITS(cf, zf, sf, of, pf);
    REPORT("sub   ", g_sub);
    REPORT("sub-f ", bits);
    return g_sub;
}

static unsigned long lock_inc(void)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long one = 1UL;
    __asm__ volatile ("cmpq %[one], %[zero]\n\t"   /* 0 < 1: CF must become 1 */
                      "lock incq %[m]\n\t"         /* inc must leave CF alone */
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_inc),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [one] "r"(one), [zero] "r"(0UL)
                      : "cc", "memory");
    unsigned long bits = FLAG_BITS(cf, zf, sf, of, pf);
    REPORT("inc   ", g_inc);
    REPORT("inc-f ", bits);
    return g_inc;
}

static unsigned long lock_xor(void)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long v = 0x5aUL;
    __asm__ volatile ("lock xorq %[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_xor),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [v] "r"(v)
                      : "cc", "memory");
    unsigned long bits = FLAG_BITS(cf, zf, sf, of, pf);
    REPORT("xor   ", g_xor);
    REPORT("xor-f ", bits);
    return g_xor;
}

static unsigned long xchg_mem(void)
{
    unsigned long out = 0x5555555555555555UL;
    __asm__ volatile ("xchgq %[r], %[m]"
                      : [m] "+m"(g_xchg), [r] "+r"(out)
                      :
                      : "memory");
    REPORT("xchg-o", out);
    REPORT("xchg-m", g_xchg);
    return out;
}

int _start(void)
{
    unsigned long acc = lock_add();
    acc ^= lock_sub();
    acc += lock_inc();
    acc ^= lock_xor();
    acc += xchg_mem();
    __asm__ volatile ("mfence" ::: "memory");
    /* The status is fixed on purpose: the values above are what the test
     * compares, through stdout. */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
