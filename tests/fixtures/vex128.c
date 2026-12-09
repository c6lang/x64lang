/* vex128: the VEX-encoded 128-bit forms and jrcxz, from bytes to output.
 *
 * This is the end-to-end leg for two encodings the decoder did not have:
 *
 *   - VEX (c4/c5). gcc compiles the 128-bit intrinsics to `vpXor`, `vpAndn`,
 *     `vpCmpEqB`, `vpMovMskB`, `vpAddB`, `vpshufb`, `vmovdqu` and `vzeroupper`
 *     at -mavx, and every one of them is the three-operand shape
 *     `vOP dst, v1, r/m`. The distinguishing case is dst == r/m and v1 != dst: a
 *     lowering that keeps reading the destination as the first source (the
 *     legacy SSE reading) computes dst ^ dst = 0 there, while the VEX reading
 *     computes v1 ^ dst. The first check is exactly that pair.
 *
 *   - jrcxz/jecxz (e3 rel8). The condition is "the counter register is zero",
 *     the register is selected by the *address-size* prefix (0x67 -> ecx, read
 *     zero-extended), and no flag is read or written: one check makes that last
 *     part observable by deciding a later `jne` on a comparison the branch sits
 *     between.
 *
 * The program prints one record per check and exits 0 when they all pass, so the
 * native and lifted runs must agree on both the text and the status. It is built
 * with -mavx (build_fixture takes extra flags), which is what makes the
 * assembler emit VEX; the mnemonics are written out so the encodings are chosen
 * by this file and not by whatever gcc decides to inline.
 */
#define SYS_write 1
#define SYS_exit 60

static long sys_write(const char *p, unsigned long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned long slen(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    return n;
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    sys_write(label, slen(label));
    if (ok) {
        sys_write(" ok\n", 4);
    } else {
        sys_write(" BAD\n", 5);
        failures++;
    }
}

/* vpxor with dst == r/m and vvvv != dst: Intel `vpxor xmm1, xmm2, xmm1`, i.e.
 * xmm1 = xmm2 ^ xmm1. Reading the destination as the first source gives
 * xmm1 ^ xmm1 = 0, which is what the legacy 66 0f ef would have computed. */
static void check_vpxor(const unsigned long *a, const unsigned long *b,
                        unsigned long *r)
{
    __asm__ volatile (
        "vmovdqu  (%1), %%xmm1\n\t"
        "vmovdqu  (%2), %%xmm2\n\t"
        "vpxor    %%xmm1, %%xmm2, %%xmm1\n\t"
        "vmovdqu  %%xmm1, (%0)\n\t"
        "vzeroupper\n\t"
        :
        : "r"(r), "r"(a), "r"(b)
        : "xmm1", "xmm2", "memory");
}

/* vpandn dst, v1, r/m = ~v1 & r/m: asymmetric in both sources and in the
 * destination, so a wrong source order shows as well. */
static void check_vpandn(const unsigned long *a, const unsigned long *b,
                         unsigned long *r)
{
    __asm__ volatile (
        "vmovdqu  (%1), %%xmm1\n\t"
        "vmovdqu  (%2), %%xmm2\n\t"
        "vpandn   %%xmm2, %%xmm1, %%xmm0\n\t"
        "vmovdqu  %%xmm0, (%0)\n\t"
        "vzeroupper\n\t"
        :
        : "r"(r), "r"(a), "r"(b)
        : "xmm0", "xmm1", "xmm2", "memory");
}

/* vpcmpeqb + vpmovmskb: the compare leaves a per-byte mask and the movmskb packs
 * its high bits into a GPR -- the one VEX form here whose destination is not an
 * xmm register. */
static unsigned long check_cmpeq(const unsigned long *a, const unsigned long *b)
{
    unsigned long mask = 0;
    __asm__ volatile (
        "vmovdqu    (%1), %%xmm1\n\t"
        "vmovdqu    (%2), %%xmm2\n\t"
        "vpcmpeqb   %%xmm2, %%xmm1, %%xmm3\n\t"
        "vpmovmskb  %%xmm3, %0\n\t"
        "vzeroupper\n\t"
        : "=r"(mask)
        : "r"(a), "r"(b)
        : "xmm1", "xmm2", "xmm3");
    return mask;
}

/* vpaddb: per-byte wrap-around addition, no carry between the byte lanes. */
static void check_vpaddb(const unsigned long *a, const unsigned long *b,
                         unsigned long *r)
{
    __asm__ volatile (
        "vmovdqu  (%1), %%xmm1\n\t"
        "vmovdqu  (%2), %%xmm2\n\t"
        "vpaddb   %%xmm2, %%xmm1, %%xmm1\n\t"
        "vmovdqu  %%xmm1, (%0)\n\t"
        "vzeroupper\n\t"
        :
        : "r"(r), "r"(a), "r"(b)
        : "xmm1", "xmm2", "memory");
}

static void addb_ref(const unsigned long *a, const unsigned long *b,
                     unsigned long *out)
{
    const unsigned char *x = (const unsigned char *)a;
    const unsigned char *y = (const unsigned char *)b;
    unsigned char *z = (unsigned char *)out;
    int i = 0;
    while (i < 16) {
        z[i] = (unsigned char)(x[i] + y[i]);
        i++;
    }
}

/* vpshufb (the VEX 0F 38 00 form, the three-byte map): every index byte selects
 * a source lane, and 0x80 zeroes the destination lane instead. */
static void check_vpshufb(const unsigned long *a, const unsigned long *idx,
                          unsigned long *r)
{
    __asm__ volatile (
        "vmovdqu  (%1), %%xmm1\n\t"
        "vmovdqu  (%2), %%xmm2\n\t"
        "vpshufb  %%xmm2, %%xmm1, %%xmm0\n\t"
        "vmovdqu  %%xmm0, (%0)\n\t"
        "vzeroupper\n\t"
        :
        : "r"(r), "r"(a), "r"(idx)
        : "xmm0", "xmm1", "xmm2", "memory");
}

/* jrcxz: taken iff rcx == 0 (the 64-bit default address size). 1 when taken. */
static unsigned long jrcxz_taken(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "xor     %%eax, %%eax\n\t"
        "mov     %1, %%rcx\n\t"
        "jrcxz   1f\n\t"
        "mov     $7, %%rax\n\t"
        "1:\n\t"
        "mov     %%rax, %0\n\t"
        : "=r"(r)
        : "r"(c)
        : "rax", "rcx");
    return r == 0;
}

/* jecxz: 0x67 selects ecx, read zero-extended, so a 64-bit counter whose low
 * half is zero *is* zero for this branch. */
static unsigned long jecxz_taken(unsigned long c)
{
    unsigned long r = 0;
    __asm__ volatile (
        "xor     %%eax, %%eax\n\t"
        "mov     %1, %%rcx\n\t"
        "jecxz   1f\n\t"
        "mov     $7, %%rax\n\t"
        "1:\n\t"
        "mov     %%rax, %0\n\t"
        : "=r"(r)
        : "r"(c)
        : "rax", "rcx");
    return r == 0;
}

/* The branch must not touch the flags: `cmp $5, v` sets ZF, jrcxz sits between
 * that comparison and the `jne` that consumes it. A condition materialised as a
 * flag word inside the branch would clobber ZF and change the jne's answer. */
static unsigned long jrcxz_flags(unsigned long v)
{
    unsigned long r = 0;
    __asm__ volatile (
        "mov     $0, %%rax\n\t"
        "cmp     $5, %1\n\t"
        "mov     $0, %%ecx\n\t"     /* rcx = 0, mov does not touch the flags */
        "jrcxz   1f\n\t"
        "mov     $9, %%rax\n\t"
        "1:\n\t"
        "jne     2f\n\t"
        "mov     $1, %%rax\n\t"
        "2:\n\t"
        "mov     %%rax, %0\n\t"
        : "=r"(r)
        : "r"(v)
        : "rax", "rcx");
    return r;
}

void _start(void)
{
    unsigned long a[2] = {0x1122334455667788ul, 0x99aabbccddeeff00ul};
    unsigned long b[2] = {0xff00ff00ff00ff00ul, 0x0f0f0f0f0f0f0f0ful};
    unsigned long r[2] = {0, 0};
    unsigned long want[2] = {0, 0};
    unsigned long eq[2] = {0, 0};

    check_vpxor(a, b, r);
    rec("vex_xor", r[0] == (a[0] ^ b[0]) && r[1] == (a[1] ^ b[1])
                   && r[0] != 0 && r[1] != 0);

    check_vpandn(a, b, r);
    rec("vex_andn", r[0] == (~a[0] & b[0]) && r[1] == (~a[1] & b[1]));

    /* The low lane is equal and the high lane is not, so the movmskb must be
     * exactly 0x00ff: a src/dst mix-up moves that mask to the other half. */
    eq[0] = a[0];
    eq[1] = ~a[1];
    rec("vex_cmpeq", check_cmpeq(a, eq) == 0x00fful);

    check_vpaddb(a, b, r);
    addb_ref(a, b, want);
    rec("vex_addb", r[0] == want[0] && r[1] == want[1]);

    /* Index byte 0 and all of the high lane are 0x80 (those lanes are zeroed);
     * every other index byte is 0, so its lane takes source byte 0. */
    unsigned long idx[2] = {0x0000000000000080ul, 0x8080808080808080ul};
    check_vpshufb(a, idx, r);
    rec("vex_shufb", (r[0] & 0xfful) == 0
                     && ((r[0] >> 8) & 0xfful) == (a[0] & 0xfful)
                     && r[1] == 0);

    rec("jrcxz_zero", jrcxz_taken(0) == 1);
    rec("jrcxz_nonzero", jrcxz_taken(1) == 0);
    rec("jecxz_high", jecxz_taken(0x100000000ul) == 1);
    rec("jrcxz_high", jrcxz_taken(0x100000000ul) == 0);
    rec("jrcxz_flags_eq", jrcxz_flags(5) == 1);
    rec("jrcxz_flags_ne", jrcxz_flags(6) == 0);

    long status = failures == 0 ? 0 : 1;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(status)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}