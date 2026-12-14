/* pushf_model: what the model does with the RFLAGS bits it does not model.
 *
 * `popf` at CPL 3 writes more than the six flags this subset models. Measured
 * on the CPU (docs/semantics.md 2.34): AF, TF, NT and AC *are* writable, and
 * IF, IOPL, RF, VM, VIF and VIP are ignored. The model has no state for any of
 * them, so the only honest options are "silently drop the write" and "trap";
 * it drops it, because a named trap on `pushf; popf` would make an everyday
 * prologue fatal for a program the rest of the subset runs fine.
 *
 * That choice is a *contract*, so it is pinned here rather than left to prose.
 * `popf` writes exactly the six modelled bits (0x0cc5) and hardware's bit 1;
 * every other bit of the flag word keeps the value it already had, which is
 * the entry word's (docs/semantics.md 3: the control bits start at 0x202, so
 * IF reads 1 and AF/TF/NT/AC/ID read 0):
 *
 *   1. popping an image with every unmodelled bit set is not a trap -- the run
 *      reaches the end and exits 0 (a trap would exit 132 through
 *      @__x64_trap);
 *   2. every modelled bit in that image comes back;
 *   3. bit 1 reads 1 whatever the image said;
 *   4. every unmodelled bit reads what the entry word had -- 0 for AF, TF, NT,
 *      AC and ID, 1 for IF -- and nothing the popped image tried to write;
 *   5. the same holds for the 16-bit `66 9d` form and for `48 9d`, whose stack
 *      slots are 2 and 8 bytes.
 *
 * It is lifted-only on purpose: natively this image sets TF, so the CPU
 * single-steps into SIGTRAP (measured: exit 133) and there is no native stdout
 * to compare with. The value-for-value differential for the bits both sides
 * model is tests/fixtures/pushf.c.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

#define MODELLED 0x0cc5UL        /* CF|PF|ZF|SF|DF|OF */
#define BIT1 0x0002UL
/* AF(4) TF(8) IF(9) IOPL(12,13) NT(14) RF(16) VM(17) AC(18) VIF(19) VIP(20)
 * ID(21) -- every bit popf touches on hardware that this model has no state
 * for. */
#define UNMODELLED 0x3f7310UL

/* What a popf of `image` must leave behind, given the word it started from:
 * the modelled bits from the image, bit 1 forced, everything else inherited. */
#define CONTRACT(base, image) \
    ((((base) & ~(MODELLED | BIT1)) | ((image) & MODELLED) | BIT1))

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
        put_hex((unsigned long)(value)); \
    } while (0)

static unsigned long g_stk[16] __attribute__((aligned(16), used));
static unsigned long g_save_rsp __attribute__((used));
static unsigned long g_before __attribute__((used));
static unsigned long g_after __attribute__((used));

/* The live image, with no operation in between that could change it. */
static unsigned long img_now(void)
{
    unsigned long v;
    __asm__ volatile ("pushfq\n\tpopq %0" : "=r"(v) : : "memory");
    return v;
}

/* popfq an image, then pushfq the result back. Both use the real stack. */
static unsigned long popfq_image(unsigned long image)
{
    unsigned long v;
    __asm__ volatile ("pushq %1\n\tpopfq\n\tpushfq\n\tpopq %0\n\tcld"
                      : "=r"(v) : "r"(image) : "cc", "memory");
    return v;
}

/* The same through 66 9d, on the scratch stack, recording the RSP delta. */
static unsigned long popfw_image(unsigned long image)
{
    unsigned long v;
    __asm__ volatile (
        "movq %%rsp, g_save_rsp(%%rip)\n\t"
        "leaq g_stk+64(%%rip), %%rsp\n\t"
        "movq %1, (%%rsp)\n\t"
        "movq %%rsp, g_before(%%rip)\n\t"
        ".byte 0x66, 0x9d\n\t"
        "movq %%rsp, g_after(%%rip)\n\t"
        "movq g_save_rsp(%%rip), %%rsp\n\t"
        "pushfq\n\tpopq %0\n\tcld"
        : "=r"(v) : "r"(image) : "cc", "memory");
    return v;
}

/* And through 48 9d. */
static unsigned long popfq_rexw_image(unsigned long image)
{
    unsigned long v;
    __asm__ volatile (
        "movq %%rsp, g_save_rsp(%%rip)\n\t"
        "leaq g_stk+64(%%rip), %%rsp\n\t"
        "movq %1, (%%rsp)\n\t"
        "movq %%rsp, g_before(%%rip)\n\t"
        ".byte 0x48, 0x9d\n\t"
        "movq %%rsp, g_after(%%rip)\n\t"
        "movq g_save_rsp(%%rip), %%rsp\n\t"
        "pushfq\n\tpopq %0\n\tcld"
        : "=r"(v) : "r"(image) : "cc", "memory");
    return v;
}

int _start(void)
{
    unsigned long base;
    unsigned long image;
    unsigned long got64;
    unsigned long got16;
    unsigned long gotrexw;
    unsigned long want;
    unsigned long delta16;
    unsigned long deltarexw;
    long bad = 0;

    base = img_now();
    /* Every modelled bit and every unmodelled bit at once. */
    image = MODELLED | UNMODELLED;
    want = CONTRACT(base, image);

    got64 = popfq_image(image);
    got16 = popfw_image(image);
    delta16 = g_after - g_before;
    gotrexw = popfq_rexw_image(image);
    deltarexw = g_after - g_before;

    REPORT("entry_image     ", base);
    REPORT("popped_image    ", image);
    REPORT("popfq_image     ", got64);
    REPORT("popfw_image     ", got16);
    REPORT("popfq_rexw_image", gotrexw);
    REPORT("popfw_delta     ", delta16);
    REPORT("popfq_rexw_delta", deltarexw);
    REPORT("wanted_image    ", want);

    /* 1. reaching this line at all is the no-trap leg. */
    /* 2..4: the image is exactly the contract. */
    if (got64 != want)
        bad = bad + 1;
    if (got16 != want)
        bad = bad + 2;
    if (gotrexw != want)
        bad = bad + 4;
    /* 5: the slot widths. */
    if (delta16 != 2)
        bad = bad + 8;
    if (deltarexw != 8)
        bad = bad + 16;
    /* Name the broken half when it breaks: modelled bits, bit 1, unmodelled. */
    if ((got64 & MODELLED) != MODELLED)
        bad = bad + 32;
    if ((got64 & BIT1) != BIT1)
        bad = bad + 64;
    if ((got64 & UNMODELLED) != (base & UNMODELLED))
        bad = bad + 128;

    REPORT("verdict         ", (unsigned long)(bad == 0 ? 1 : 0));

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(bad)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
