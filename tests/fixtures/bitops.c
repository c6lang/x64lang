/* SPDX-License-Identifier: MIT */
/* tests/fixtures/bitops.c — BT/BTS/BTR/BTC at every width, native vs lifted.
 *
 * The encodings are spelled out with `.byte`, so the instruction under test is
 * exactly the one the decoder sees. Each register case seeds the destination
 * with a full 64-bit value whose upper half is distinctive, so a 32-bit write
 * (which must clear the upper half), a 16-bit write (which must merge), and a
 * BT (which must not write at all) are all visible in the record.
 *
 * The architectural rules these cases pin were measured on the CPU and match
 * the SDM's bit-string model (docs/semantics.md 2.11):
 *
 *   - register destination: the bit offset is taken modulo the operand width,
 *     for the register and the imm8 encoding alike;
 *   - memory destination, register offset: the offset is a signed bit string.
 *     The word containing the bit starts at EA + (offset DIV W*8)*W and the
 *     selected bit is offset MOD W*8, so offset 100 on a 64-bit form selects
 *     byte 12 bit 4, and offset -1 on a 16-bit form selects the byte below the
 *     base;
 *   - memory destination, imm8 offset: the immediate is masked modulo the
 *     operand width first, so `btsq $100` is bit 36 of the word at EA, not a
 *     word at EA+12;
 *   - the memory read is W bytes wide at the word address, which is why the
 *     buffer cases print 32 bytes: a one-byte implementation cannot produce
 *     them, and an unmasked immediate would touch the wrong word;
 *   - CF is the selected bit's old value and the other four arithmetic flags
 *     are untouched (the lifter's documented choice; the host preserves them
 *     too). The records capture CF/ZF/SF/OF/PF after presetting the flags to
 *     different states, so a lifter that commits all five flags fails here.
 *   - LOCK is valid only on the BTS/BTR/BTC memory forms. The locked cases run
 *     single-threaded; the differential still checks the final memory and CF
 *     against the CPU, and the emitter's single-atomicrmw shape is asserted by
 *     the lower unit tests.
 *
 * The program prints one deterministic record per case as hex text and exits
 * with a checksum of everything it printed. The native binary is the
 * reference: the lifted program must print the same bytes and exit with the
 * same code.
 *
 * build: the flags tests/insns.sh uses (-nostdlib -static -no-pie -O1 ...)
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

static char obuf[512];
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

static void onib(unsigned long v)
{
    unsigned long d = v & 15UL;
    obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
    olen = olen + 1;
    chk = chk + d;
}

static void obyte(unsigned long v)
{
    onib((v >> 4) & 15UL);
    onib(v & 15UL);
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        onib(v >> i);
        i = i - 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

/* Register record: tag, the 64-bit destination, and the packed flags
 * CF|ZF<<1|SF<<2|OF<<3|PF<<4. */
static void orec(const char *tag, unsigned long long v, unsigned long long fp)
{
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(v);
    ohex(fp);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

static unsigned char mbuf[128];

/* Memory record: tag, the packed flags, and the first 32 bytes of the scratch
 * buffer. The buffer is printed whole so a write to the wrong word or a write
 * wider than the selected byte cannot hide. */
static void omem(const char *tag, unsigned long long fp)
{
    unsigned int i;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex(fp);
    i = 0;
    while (i < 32) {
        obyte(mbuf[i]);
        i++;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- scratch buffer ------------------------------------------------------ */

static void mreset(void)
{
    unsigned int i = 0;
    while (i < 128) {
        mbuf[i] = (unsigned char)(0x5a ^ (i * 0x11));
        i++;
    }
}

/* ---- register-destination cases ----------------------------------------- */

/* Two flag presets. A leaves ZF=1 PF=1 SF=0 OF=0 (CF is overwritten); B leaves
 * ZF=0 PF=1 SF=1 OF=1; C leaves ZF=0 PF=0 SF=0 OF=0. Together they prove every
 * arithmetic flag is preserved whether it was set or clear. */
#define P_A "xorl %%r11d, %%r11d\n\t"
#define P_B "movl $0x7fffffff, %%r11d\n\tincl %%r11d\n\t"
#define P_C "xorl %%r11d, %%r11d\n\tincl %%r11d\n\t"

#define FREG(tag, bytes, val, off, preset)                                   \
    do {                                                                     \
        unsigned long long v = 0;                                            \
        unsigned char fcf = 0;                                               \
        unsigned char fzf = 0;                                               \
        unsigned char fsf = 0;                                               \
        unsigned char fof = 0;                                               \
        unsigned char fpf = 0;                                               \
        unsigned long long fp = 0;                                           \
        __asm__ volatile ("movq %[sv], %%rax\n\t"                            \
                          "movq %[so], %%rcx\n\t"                            \
                          preset                                             \
                          ".byte " bytes "\n\t"                              \
                          "movq %%rax, %[v]\n\t"                             \
                          "setc %[cf]\n\t"                                   \
                          "setz %[zf]\n\t"                                   \
                          "sets %[sf]\n\t"                                   \
                          "seto %[of]\n\t"                                   \
                          "setp %[pf]\n\t"                                   \
                          : [v] "=r"(v), [cf] "=m"(fcf), [zf] "=m"(fzf),     \
                            [sf] "=m"(fsf), [of] "=m"(fof), [pf] "=m"(fpf)   \
                          : [sv] "r"((unsigned long long)(val)),             \
                            [so] "r"((unsigned long long)(off))              \
                          : "rax", "rcx", "r11", "cc", "memory");            \
        fp = (unsigned long long)fcf | ((unsigned long long)fzf << 1)        \
             | ((unsigned long long)fsf << 2) | ((unsigned long long)fof << 3)\
             | ((unsigned long long)fpf << 4);                               \
        orec(tag, v, fp);                                                    \
    } while (0)

/* ---- memory-destination cases ------------------------------------------- */

/* `baseoff` moves the base inside mbuf so a negative bit-string offset stays
 * inside the printed window. `off` is loaded into %rcx for the register-index
 * forms and ignored by the immediate forms. */
#define FMEM(tag, bytes, baseoff, off, preset)                               \
    do {                                                                     \
        unsigned char fcf = 0;                                               \
        unsigned char fzf = 0;                                               \
        unsigned char fsf = 0;                                               \
        unsigned char fof = 0;                                               \
        unsigned char fpf = 0;                                               \
        unsigned long long fp = 0;                                           \
        mreset();                                                            \
        __asm__ volatile ("leaq %[sm], %%rdx\n\t"                            \
                          "addq %[bi], %%rdx\n\t"                           \
                          "movq %[so], %%rcx\n\t"                            \
                          preset                                             \
                          ".byte " bytes "\n\t"                              \
                          "setc %[cf]\n\t"                                   \
                          "setz %[zf]\n\t"                                   \
                          "sets %[sf]\n\t"                                   \
                          "seto %[of]\n\t"                                   \
                          "setp %[pf]\n\t"                                   \
                          : [cf] "=m"(fcf), [zf] "=m"(fzf),                  \
                            [sf] "=m"(fsf), [of] "=m"(fof), [pf] "=m"(fpf)   \
                          : [sm] "m"(mbuf), [bi] "i"((int)(baseoff)),        \
                            [so] "r"((unsigned long long)(off))              \
                          : "rdx", "rcx", "r11", "cc", "memory");            \
        fp = (unsigned long long)fcf | ((unsigned long long)fzf << 1)        \
             | ((unsigned long long)fsf << 2) | ((unsigned long long)fof << 3)\
             | ((unsigned long long)fpf << 4);                               \
        omem(tag, fp);                                                       \
    } while (0)

void _start(void)
{
    unsigned long long seed = 0x1122334455667788UL;

    /* ---- register destination, register offset -------------------------
     *
     * 48 0f a3 c1 = bt %rcx,%rax, 66 0f ab c1 = bts %cx,%ax,
     * 0f b3 c1 = btr %ecx,%eax, 0f bb c1 = btc %ecx,%eax. */
    FREG("bt64.0", "0x48, 0x0f, 0xa3, 0xc8", seed, 0UL, P_A);
    FREG("bt64.3", "0x48, 0x0f, 0xa3, 0xc8", seed, 3UL, P_B);
    FREG("bt64.mask65", "0x48, 0x0f, 0xa3, 0xc8", 2UL, 65UL, P_C);
    FREG("bt64.63", "0x48, 0x0f, 0xa3, 0xc8", 0x8000000000000000UL, 63UL, P_A);
    /* BT writes no destination at all: the full 64-bit seed survives. */
    FREG("bt32.nowrite", "0x0f, 0xa3, 0xc8", seed, 0UL, P_B);
    FREG("bt32.mask101", "0x0f, 0xa3, 0xc8", 2UL, 0x101UL, P_C);
    FREG("bt16.mask16", "0x66, 0x0f, 0xa3, 0xc8", seed, 16UL, P_A);
    FREG("bt16.15", "0x66, 0x0f, 0xa3, 0xc8", 0x8000UL, 15UL, P_B);
    /* BTS/BTR/BTC write the operand: a 32-bit write clears the upper half, a
     * 16-bit write merges into the upper 48 bits. */
    FREG("bts32.36", "0x0f, 0xab, 0xc8", 0UL, 36UL, P_A);
    FREG("bts16.20", "0x66, 0x0f, 0xab, 0xc8", seed, 20UL, P_B);
    FREG("btr64.100", "0x48, 0x0f, 0xb3, 0xc8", ~0UL, 100UL, P_C);
    FREG("btr16.17", "0x66, 0x0f, 0xb3, 0xc8", 0x112233445566778aUL, 17UL, P_A);
    FREG("btc64.100", "0x48, 0x0f, 0xbb, 0xc8", 0UL, 100UL, P_B);
    FREG("btc16.17", "0x66, 0x0f, 0xbb, 0xc8", seed, 17UL, P_C);
    /* ---- register destination, immediate offset ------------------------
     *
     * 0f ba /4../7: /4 bt, /5 bts, /6 btr, /7 btc. The imm8 is masked to the
     * operand width, so 0x64 on a 64-bit form is bit 36 and 0x24 on a 32-bit
     * form is bit 4. */
    FREG("bt32i.36", "0x0f, 0xba, 0xe0, 0x24", 0x10UL, 0UL, P_A);
    FREG("bt32i.cut", "0x0f, 0xba, 0xe0, 0x64", 0x10UL, 0UL, P_B);
    FREG("bt16i.20", "0x66, 0x0f, 0xba, 0xe0, 0x14", 0x10UL, 0UL, P_C);
    FREG("bt64i.100", "0x48, 0x0f, 0xba, 0xe0, 0x64", 0x1000000000UL, 0UL, P_A);
    FREG("bts64i.52", "0x48, 0x0f, 0xba, 0xe8, 0x34", 0UL, 0UL, P_B);
    FREG("btr64i.63", "0x48, 0x0f, 0xba, 0xf0, 0x3f", ~0UL, 0UL, P_C);
    FREG("btc32i.36", "0x0f, 0xba, 0xf8, 0x24", 0UL, 0UL, P_A);
    FREG("bts16i.16", "0x66, 0x0f, 0xba, 0xe8, 0x10", seed, 0UL, P_B);

    /* ---- memory destination, immediate offset --------------------------
     *
     * The immediate is masked first, and the access is the W-byte word at the
     * base: btsq $100 sets bit 36 (byte 4 bit 4), never the word at EA+12. */
    FMEM("btw.i0", "0x66, 0x0f, 0xba, 0x22, 0x00", 0, 0UL, P_A);
    FMEM("btw.i15", "0x66, 0x0f, 0xba, 0x22, 0x0f", 0, 0UL, P_B);
    FMEM("btl.i36", "0x0f, 0xba, 0x22, 0x24", 0, 0UL, P_C);
    FMEM("btq.i100", "0x48, 0x0f, 0xba, 0x22, 0x64", 0, 0UL, P_A);
    FMEM("btsw.i12", "0x66, 0x0f, 0xba, 0x2a, 0x0c", 0, 0UL, P_B);
    FMEM("btsl.i100", "0x0f, 0xba, 0x2a, 0x64", 0, 0UL, P_C);
    FMEM("btsq.i100", "0x48, 0x0f, 0xba, 0x2a, 0x64", 0, 0UL, P_A);
    FMEM("btrw.i0", "0x66, 0x0f, 0xba, 0x32, 0x00", 0, 0UL, P_B);
    FMEM("btrl.i31", "0x0f, 0xba, 0x32, 0x1f", 0, 0UL, P_C);
    FMEM("btrq.i63", "0x48, 0x0f, 0xba, 0x32, 0x3f", 0, 0UL, P_A);
    FMEM("btcw.i15", "0x66, 0x0f, 0xba, 0x3a, 0x0f", 0, 0UL, P_B);
    FMEM("btcl.i36", "0x0f, 0xba, 0x3a, 0x24", 0, 0UL, P_C);
    FMEM("btcq.i36", "0x48, 0x0f, 0xba, 0x3a, 0x24", 0, 0UL, P_A);

    /* ---- memory destination, register offset ---------------------------
     *
     * A signed bit string: 100 on a 64-bit form is byte 12, 60 is byte 7,
     * 28 on a 16-bit form is byte 3, and -1 on a 16-bit form is byte -1
     * (mbuf[7] when the base is mbuf+8). */
    FMEM("btw.r28", "0x66, 0x0f, 0xa3, 0x0a", 0, 28UL, P_A);
    FMEM("btl.r60", "0x0f, 0xa3, 0x0a", 0, 60UL, P_B);
    FMEM("btq.r100", "0x48, 0x0f, 0xa3, 0x0a", 0, 100UL, P_C);
    FMEM("btw.rm1", "0x66, 0x0f, 0xa3, 0x0a", 8, 0xffffffffffffffffUL, P_A);
    FMEM("btsw.r20", "0x66, 0x0f, 0xab, 0x0a", 0, 16UL, P_B);
    FMEM("btsl.r36", "0x0f, 0xab, 0x0a", 0, 32UL, P_C);
    FMEM("btsq.r60", "0x48, 0x0f, 0xab, 0x0a", 0, 60UL, P_A);
    FMEM("btrq.r100", "0x48, 0x0f, 0xb3, 0x0a", 0, 68UL, P_B);
    FMEM("btcq.r100", "0x48, 0x0f, 0xbb, 0x0a", 0, 100UL, P_C);
    FMEM("btsw.rm1", "0x66, 0x0f, 0xab, 0x0a", 8, 0xffffffffffffffffUL, P_A);

    /* ---- LOCK forms ---------------------------------------------------
     *
     * lock btsl $100,(%rdx), lock btrl %ecx,(%rdx), lock btcl $36,(%rdx).
     * Single-threaded, so the final memory and CF must equal the unlocked
     * result; the lower unit tests pin the atomicrmw shape. */
    FMEM("lock.btsl.i0", "0xf0, 0x0f, 0xba, 0x2a, 0x00", 0, 0UL, P_A);
    FMEM("lock.btrl.r36", "0xf0, 0x0f, 0xb3, 0x0a", 0, 36UL, P_B);
    FMEM("lock.btcl.i36", "0xf0, 0x0f, 0xba, 0x3a, 0x24", 0, 0UL, P_C);
    FMEM("lock.btsq.r100", "0xf0, 0x48, 0x0f, 0xab, 0x0a", 0, 96UL, P_A);

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
