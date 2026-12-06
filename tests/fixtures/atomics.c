/* atomics: the M4-2 locked RMW / xchg / mfence plus the M6 lock cmpxchg
 * subset, on aligned globals.
 *
 * Every memory operand is naturally aligned (8-byte for the qword slots, 4 for
 * the dword and 1 for the byte), which is exactly the alignment LLVM's
 * atomicrmw and cmpxchg need. Unaligned guest atomics are a documented
 * limitation of this subset, so nothing here pretends to support them.
 *
 * The inline asm sequences:
 *
 *   lock addq $0x11, g   RMW, then the flags must describe the new value
 *   lock subq $0x27, g
 *   lock incq g          CF keeps what the preceding cmpq left behind
 *   lock xorq $0x5a, g
 *   xchgq %r, g          the register receives the old memory word
 *   lock cmpxchgq/rl/b   equal -> slot updated, ZF set; unequal -> RAX gets the
 *                        old slot and ZF clear, both with the CF/PF/SF/OF of the
 *                        implicit acc - dest subtraction
 *   mfence
 *
 * Each step prints "<tag> <16 hex digits>\n" with the resulting memory word,
 * and the locked forms also print the CF/ZF/SF/OF/PF bits as a number, so a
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

/* xadd slots, one per width, chosen so the sum sets the flags hardware defines
 * for ADD: 0x7fff... + 1 overflows into the signed minimum (OF/SF), 0xffffffff
 * + 1 carries out and zeroes the word (CF/ZF), and 0x7f + 1 sets OF in a byte. */
static unsigned long g_xadd64 __attribute__((aligned(8))) = 0x7fffffffffffffffUL;
static unsigned int g_xadd32 __attribute__((aligned(4))) = 0xffffffffU;
static unsigned char g_xadd8 __attribute__((aligned(1))) = 0x7fU;

/* cmpxchg operands, one per width. The byte and dword slots are naturally
 * aligned like the word ones above (LLVM's `cmpxchg` requires it). */
static unsigned long g_cx64 __attribute__((aligned(8))) = 0x00c0ffee00c0ffeeUL;
static unsigned int g_cx32 __attribute__((aligned(4))) = 0xdeadbeefU;
static unsigned char g_cx8 __attribute__((aligned(1))) = 0x80U;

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

/* ---- xadd --------------------------------------------------------------- */

/* `lock xadd` is the one locked RMW with two outputs: the slot becomes
 * slot+src and the *source register* receives the old word. Both are printed,
 * so an implementation that forgets the second write (or writes the source
 * from a stale copy) changes stdout. The flags are the ADD flags of the sum.
 *
 * The register is an output operand ("+r"), because the instruction really
 * does write it -- that is what distinguishes xadd from add. */
static unsigned long xadd64(unsigned long src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long old = src;
    __asm__ volatile ("lock xaddq %[r], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_xadd64), [r] "+r"(old),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      :
                      : "cc", "memory");
    REPORT("xa64-o", old);
    REPORT("xa64-m", g_xadd64);
    REPORT("xa64-f", FLAG_BITS(cf, zf, sf, of, pf));
    return old;
}

static unsigned long xadd32(unsigned int src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned int old = src;
    __asm__ volatile ("lock xaddl %[r], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_xadd32), [r] "+r"(old),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      :
                      : "cc", "memory");
    REPORT("xa32-o", (unsigned long)old);
    REPORT("xa32-m", (unsigned long)g_xadd32);
    REPORT("xa32-f", FLAG_BITS(cf, zf, sf, of, pf));
    return (unsigned long)old;
}

static unsigned long xadd8(unsigned char src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned char old = src;
    __asm__ volatile ("lock xaddb %[r], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]"
                      : [m] "+m"(g_xadd8), [r] "+q"(old),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      :
                      : "cc", "memory");
    REPORT("xa8-o ", (unsigned long)old);
    REPORT("xa8-m ", (unsigned long)g_xadd8);
    REPORT("xa8-f ", FLAG_BITS(cf, zf, sf, of, pf));
    return (unsigned long)old;
}

/* `xaddq %rbx,%rbx` with both operands the same register: hardware stores SRC
 * (the old value) and then DEST (the sum), so rax-style self-xadd leaves
 * 2*old in the register. A destination-first implementation would leave old,
 * which is exactly what this line would print. */
static unsigned long xadd_self(void)
{
    unsigned long v = 0x123456789UL;
    __asm__ volatile ("xaddq %[v], %[v]"
                      : [v] "+r"(v)
                      :
                      : "cc");
    REPORT("xself-v", v);
    return v;
}

/* ---- lock cmpxchg ------------------------------------------------------- */

/* The accumulator is preset, then one `lock cmpxchg`: on a match the slot takes
 * the source value and the accumulator keeps the old word, on a mismatch the
 * accumulator takes the old word and the slot is untouched. The five flags
 * Intel defines for the implicit acc - dest subtraction are packed, so a
 * backend that drops the flags (or the store) changes stdout. */
static unsigned long cmpxchg64(unsigned long expect, unsigned long src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned long out = 0;
    __asm__ volatile ("movq %[e], %%rax\n\t"
                      "lock cmpxchgq %[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]\n\t"
                      "movq %%rax, %[r]"
                      : [m] "+m"(g_cx64), [r] "=r"(out),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [e] "r"(expect), [v] "r"(src)
                      : "rax", "cc", "memory");
    REPORT("cx64-a", out);
    REPORT("cx64-f", FLAG_BITS(cf, zf, sf, of, pf));
    REPORT("cx64-m", g_cx64);
    return out;
}

static unsigned long cmpxchg32(unsigned int expect, unsigned int src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned int out = 0;
    __asm__ volatile ("movl %k[e], %%eax\n\t"
                      "lock cmpxchgl %k[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]\n\t"
                      "movl %%eax, %k[r]"
                      : [m] "+m"(g_cx32), [r] "=r"(out),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [e] "r"(expect), [v] "r"(src)
                      : "rax", "cc", "memory");
    REPORT("cx32-a", (unsigned long)out);
    REPORT("cx32-f", FLAG_BITS(cf, zf, sf, of, pf));
    REPORT("cx32-m", (unsigned long)g_cx32);
    return (unsigned long)out;
}

static unsigned long cmpxchg8(unsigned char expect, unsigned char src)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned char sf = 0;
    unsigned char of = 0;
    unsigned char pf = 0;
    unsigned char out = 0;
    __asm__ volatile ("movb %b[e], %%al\n\t"
                      "lock cmpxchgb %b[v], %[m]\n\t"
                      "setc %[cf]\n\t"
                      "setz %[zf]\n\t"
                      "sets %[sf]\n\t"
                      "seto %[of]\n\t"
                      "setp %[pf]\n\t"
                      "movb %%al, %b[r]"
                      : [m] "+m"(g_cx8), [r] "=q"(out),
                        [cf] "=qm"(cf), [zf] "=qm"(zf), [sf] "=qm"(sf),
                        [of] "=qm"(of), [pf] "=qm"(pf)
                      : [e] "q"(expect), [v] "q"(src)
                      : "rax", "cc", "memory");
    REPORT("cx8-a ", (unsigned long)out);
    REPORT("cx8-f ", FLAG_BITS(cf, zf, sf, of, pf));
    REPORT("cx8-m ", (unsigned long)g_cx8);
    return (unsigned long)out;
}

int _start(void)
{
    unsigned long acc = lock_add();
    acc ^= lock_sub();
    acc += lock_inc();
    acc ^= lock_xor();
    acc += xchg_mem();
    /* Equal, 64-bit: the slot takes the source, the accumulator keeps the old
     * word and ZF is set (CF/PF/SF/OF are those of 0 - 0). */
    acc ^= cmpxchg64(0x00c0ffee00c0ffeeUL, 0xfeedfacecafebabeUL);
    /* Unequal, 32-bit against the 64-bit slot's new value: the accumulator
     * receives the old dword, the slot is untouched. */
    acc += cmpxchg32(0x11223344U, 0x55667788U);
    /* Equal, 8-bit: 0x80 vs 0x80, so the slot becomes 0x7f and PF/ZF come from
     * the zero difference. */
    acc += cmpxchg8(0x80U, 0x7fU);
    /* Locked xadd at all three widths: the slot gets the sum, the source
     * register gets the old word, and the flags describe the sum. */
    acc ^= xadd64(1UL);
    acc += xadd32(1U);
    acc ^= xadd8(1U);
    /* Same-register form: 2*old must survive, not old. */
    acc += xadd_self();
    __asm__ volatile ("mfence" ::: "memory");
    /* The status is fixed on purpose: the values above are what the test
     * compares, through stdout. */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
