/* xsavedirect: the XSAVE family (xsave/xrstor/xsaveopt) on the *direct*
 * backend, from bytes to output. Derived from fxsavedirect.c: the legacy
 * 512-byte image is the fxsave image, and this file adds what XSAVE adds on
 * top of it -- the 64-byte alignment rule, the XSTATE_BV header merge at
 * offset 512, and the per-component gating on EDX:EAX.
 *
 * xsavec/xsaves/xrstors are deliberately NOT executed here: this host does
 * not advertise them (CPUID leaf D, subleaf 1 bit 1 clear) and executing them
 * raises #SIGILL natively, so no native oracle exists for them. The model
 * lowers all six forms identically (the difference is unobservable with
 * XCR0 = x87|SSE only) and the decode tests cover the bytes; this fixture
 * pins the semantics through the three forms the hardware accepts.
 *
 * tests/fixtures/x87.c is the IR chain's leg for the same 0f ae /0,/1 group and
 * tests/fixtures/mxcsr.c its leg for ldmxcsr/stmxcsr; this is the direct
 * backend's leg for both, because the two share one word --
 * docs/semantics.md 2.12: the FXSAVE image's mxcsr@24 and the word
 * ldmxcsr/stmxcsr move are the same guest MXCSR, so they agree by construction
 * rather than by two constants that happen to match.
 *
 * What the records pin, in the order they print:
 *
 *   - the image's own fields: the first eight bytes (cw@0, sw@2, the abridged
 *     tag word@4, the reserved byte@5, and fop@6, which is zero -- the model
 *     writes no last-instruction opcode and the probed hardware writes zero
 *     there too), mxcsr@24 and mxcsr_mask@28 = 0x0000ffff;
 *   - the eight ST slots at 32+16i: payload and sign/exponent word, plus the
 *     six bytes past the ten-byte payload, which must be zero. The stack is
 *     rotated (eight pushes, one pop) so exactly one slot is *empty*, and the
 *     payload of an empty slot is architecturally undefined -- the hardware
 *     keeps the popped value, this backend's pop writes an SNaN-shaped marker
 *     on purpose (x64/wasm/lower.c6's XF_POP), and neither is observable
 *     through any instruction. So slot 7 is pinned as *written* (no byte of it
 *     is still 0xaa), not as a value; the abridged tag word is what says it is
 *     empty, and that is a record;
 *   - the image's cw@0 comes back through fxrstor as the architecture loads a
 *     control word -- `(v & 0x1f3f) | 0x0040`, with bit 6 forced to 1 -- so
 *     `rtcw` compares the live word `fnstcw` reads after the restore with the
 *     word the image carried: a model that stored `v & 0x1f3f` returns 0x033f
 *     for a saved 0x037f and the record says BAD;
 *   - the sixteen XMM slots at 160+16i: the low half of slot 0, its high half,
 *     and the low half of slot 15, which pin the base, the stride and that the
 *     whole 128 bits land in the image;
 *   - bytes 416..511, the gap between the image and the header: the buffer is
 *     primed with 0xaa, so the count of bytes that changed must be 0, exactly
 *     as the fxsave leg says even though there is now a header further up;
 *   - fip@8 and fdp@16 are the one field whose *value* cannot be a record. They
 *     name the address of the last x87 instruction and of its memory operand;
 *     the model tracks neither and writes zeros (semantics.md 2.12 gap 1), while
 *     the hardware writes the real pair, so comparing the value would pin a
 *     difference instead of a behaviour. What both must do is *write* the field,
 *     and that is what the record says: after a save into a buffer primed with
 *     0xaa, no byte of 8..23 is still 0xaa;
 *   - the round trip: fxsave, then clobber *everything* (fninit plus three
 *     pushes, all sixteen XMM registers zeroed), then fxrstor, then compare the
 *     control word, the second save's cw/sw/abridged-tag word, the live MXCSR,
 *     all seven surviving payloads (in stack order, through the rotated TOP) and
 *     all sixteen XMM registers;
 *   - MXCSR through stmxcsr/ldmxcsr: the reset word, a set word, the same word
 *     inside the image, and the word fxrstor puts back;
 *   - the FZ/DAZ bits: set them, read them back through stmxcsr, put the image
 *     through fxsave/fxrstor and read them back again. They are *carried*
 *     verbatim -- that is all a model that never flushes a denormal can honestly
 *     promise (semantics.md 2.12.3) -- and the record pins the carrying;
 *   - the rounding control is not merely carried: with RC=00 cvtsd2si(2.7) is 3
 *     and with RC=11 it is 2, on the hardware and on the lifted module alike,
 *     because the direct backend's conversions read the guest's RC out of this
 *     same word (wl_rc).
 *
 * The XSAVE records on top of the fxsave ones: `bv` (the merged XSTATE_BV at
 * offset 512 -- the save OR-merges the component bits into the *existing* low
 * byte and never writes the rest of the header), `hdrrest` (how many of bytes
 * 520..575 changed: must be 0), `beyond` (bytes 576..63 of the buffer: must be
 * untouched), and the gating records -- `g1`/`g2`/`g0` pin that a masked-off
 * component's bytes keep their primed contents on save and are not restored,
 * and `gstarts` pins that a restore with EAX=0x10 (no modelled bit) restores
 * nothing even from a BV claiming both (probed on the host).
 *
 * With -DXS_ALIGN the program is one misaligned xsave instead: the XSAVE area
 * must be 64-byte aligned, so the access raises #GP(0), which Linux delivers as
 * SIGSEGV (a native run is reported by the shell as 139) and the lifted module
 * reports through @__x64_trap as reason 6, exiting 132. The buffer itself is
 * 64-byte aligned, so the only misaligned thing (+16) is the address under
 * test, and it is computed at run time so nothing can fold it.
 *
 * Every record is printed as "tag 0123456789abcdef" or "tag ok"/"tag BAD", and
 * the exit status is 0 only when all of them pass, so the native run is the
 * oracle: tests/run.sh's d6_case compares the direct module's stdout and exit
 * status with it byte for byte. The instructions under test are written as .byte
 * so the bytes are this file's choice and not gcc's.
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

static void put(const char *p, unsigned long n)
{
    sys_write(p, n);
}

static void puthex(char *b, unsigned long v)
{
    const char *d = "0123456789abcdef";
    int i;
    for (i = 0; i < 16; i++)
        b[i] = d[(v >> (60 - 4 * i)) & 15];
}

/* "tag <16 hex digits>\n" */
static void hx(const char *tag, unsigned long v)
{
    char b[18];
    put(tag, slen(tag));
    puthex(b, v);
    b[16] = '\n';
    put(b, 17);
}

/* "tag <a> <b>\n" -- two words on one line, so a slot's payload and its
 * sign/exponent word stay one record. */
static void hx2(const char *tag, unsigned long a, unsigned long b)
{
    char buf[40];
    put(tag, slen(tag));
    puthex(buf, a);
    buf[16] = ' ';
    puthex(buf + 17, b);
    buf[33] = '\n';
    put(buf, 34);
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    put(label, slen(label));
    if (ok) {
        put(" ok\n", 4);
    } else {
        put(" BAD\n", 5);
        failures++;
    }
}

#ifdef XS_ALIGN

/* The area is 64-byte aligned; the address handed to xsave is +16 into it,
 * which the ISA makes #GP(0): no partial save, no silent fix-up. */
static unsigned char buf[1024] __attribute__((aligned(64)));

void _start(void)
{
    unsigned char *p = buf + 16;
    __asm__ volatile (".byte 0x0f,0xae,0x21"          /* xsave (%rcx) */
                      : : "a"(3u), "d"(0u), "c"(p) : "memory");
    /* only reached when the alignment check is missing: then the misaligned
     * save "worked", and this program says so with a nonzero exit */
    __asm__ volatile ("syscall" : : "a"((long)SYS_exit), "D"(1L) : "rcx", "r11",
                      "memory");
    __builtin_unreachable();
}

#else

/* The 576-byte XSAVE area (512-byte legacy image + 64-byte header), 64-byte
 * aligned as the family requires, with 64 bytes of slack past it so a save
 * that writes too far is observable. Primed with 0xaa before a save so a field
 * the save does not write is visible as an untouched byte. */
#define XSZ 640
static unsigned char img[XSZ] __attribute__((aligned(64)));
static unsigned char img2[XSZ] __attribute__((aligned(64)));

/* Eight distinct 80-bit payloads: five differ in their low mantissa bits, one
 * carries a different exponent, one is negative, so a slot-order mistake or a
 * sign/exponent mix-up cannot survive the round trip. `packed` keeps each entry
 * ten bytes. */
struct ext {
    unsigned long long m;
    unsigned short se;
} __attribute__((packed));

static const struct ext vals[8] = {
    { 0x8000000000000001ULL, 0x3fff },
    { 0x8000000000000002ULL, 0x3fff },
    { 0x8000000000000003ULL, 0x3fff },
    { 0x8000000000000004ULL, 0x3fff },
    { 0x8000000000000005ULL, 0x3fff },
    { 0x8000000000000006ULL, 0x3fff },
    { 0xc000000000000000ULL, 0x4000 },
    { 0x8000000000000000ULL, 0xbfff },
};

static unsigned char got[8][10];

static unsigned char xin[16][16];
static unsigned char xgot[16][16];

/* The guest MXCSR, moved only by the instructions under test. */
static unsigned int mxword;

static void mx_ldmxcsr(unsigned int w)
{
    mxword = w;
    __asm__ volatile ("ldmxcsr %0" : : "m"(mxword) : "memory");
}

static unsigned int mx_stmxcsr(void)
{
    unsigned int w = 0;
    __asm__ volatile (".byte 0x0f,0xae,0x1f"          /* stmxcsr (%rdi) */
                      : : "D"(&w) : "memory");
    return w;
}

/* xsave/xrstor/xsaveopt with the mask in EAX, EDX=0, the area pointer in RCX:
 * the probe-validated shape (ModRM rm=1, reg=/digit). */
static void xs_save(unsigned int mask, unsigned char *p)
{
    __asm__ volatile (".byte 0x0f,0xae,0x21"          /* xsave (%rcx) */
                      : : "a"(mask), "d"(0u), "c"(p) : "memory");
}

static void xs_restore(unsigned int mask, unsigned char *p)
{
    __asm__ volatile (".byte 0x0f,0xae,0x29"          /* xrstor (%rcx) */
                      : : "a"(mask), "d"(0u), "c"(p) : "memory");
}

static void xs_saveopt(unsigned int mask, unsigned char *p)
{
    __asm__ volatile (".byte 0x0f,0xae,0x31"          /* xsaveopt (%rcx) */
                      : : "a"(mask), "d"(0u), "c"(p) : "memory");
}

static void set_cw(unsigned short w)
{
    __asm__ volatile ("fldcw %0" : : "m"(w) : "memory");
}

static unsigned short get_cw(void)
{
    unsigned short w = 0;
    __asm__ volatile ("fnstcw %0" : "=m"(w) : : "memory");
    return w;
}

static void set_xmm3(unsigned long long v)
{
    __asm__ volatile ("movq %0, %%xmm3" : : "r"(v) : "memory");
}

static unsigned long long get_xmm3(void)
{
    unsigned char buf16[16];
    unsigned long long v = 0;
    int k;
    __asm__ volatile ("movdqu %%xmm3,%0" : "=m"(buf16) : : "memory");
    for (k = 0; k < 8; k++)
        v |= ((unsigned long long)buf16[k]) << (8 * k);
    return v;
}

/* Prime the whole area 0xaa, then clear the whole 64-byte header: a restore
 * whose header claims a component outside XCR0 (BV) or sets an XCOMP/reserved
 * bit raises #GP on hardware (probed), so the restore legs -- like glibc's
 * resolver, which zeroes the header slots before saving -- start from a
 * header the machine accepts. The model ANDs the BV with the mask and 3 and
 * ignores the rest (docs/semantics.md 2.12.2). */
static void prime_clean(void)
{
    int i;
    for (i = 0; i < XSZ; i++)
        img[i] = 0xaa;
    for (i = 512; i < 576; i++)
        img[i] = 0;
    for (i = 0; i < XSZ; i++)
        img2[i] = 0xaa;
}

static void prime(void)
{
    int i;
    for (i = 0; i < XSZ; i++) {
        img[i] = 0xaa;
        img2[i] = 0xaa;
    }
}

void _start(void)
{
    unsigned long v;
    unsigned short cw = 0;
    int i, j;

    /* Keep the tables reachable *by name* from the asm blocks below: a static
     * that only an asm string names can be dropped by -O1, and then the lea
     * would not link. */
    __asm__ volatile ("" : : "m"(vals), "m"(xin), "m"(got), "m"(xgot)
                      : "memory");

    /* ---- the image layout ------------------------------------------------ */
    /* One asm block, so nothing the compiler might do to a register can come
     * between the state being built and the save that has to publish it: a
     * reset state, eight pushes and one pop (TOP rotates, one physical register
     * ends up empty and its payload stays stale, which the hardware also keeps
     * and saves), all sixteen XMM registers from a distinct pattern, then
     * fxsave. */
    for (i = 0; i < 16; i++)
        for (j = 0; j < 16; j++)
            xin[i][j] = (unsigned char)(i * 37 + j * 11 + 1);
    prime_clean();
    __asm__ volatile (
        "fninit\n\t"
        "fldt 0(%0)\n\t"
        "fldt 10(%0)\n\t"
        "fldt 20(%0)\n\t"
        "fldt 30(%0)\n\t"
        "fldt 40(%0)\n\t"
        "fldt 50(%0)\n\t"
        "fldt 60(%0)\n\t"
        "fldt 70(%0)\n\t"
        "fstp %%st(0)\n\t"
        "movdqu 0(%1), %%xmm0\n\t"
        "movdqu 16(%1), %%xmm1\n\t"
        "movdqu 32(%1), %%xmm2\n\t"
        "movdqu 48(%1), %%xmm3\n\t"
        "movdqu 64(%1), %%xmm4\n\t"
        "movdqu 80(%1), %%xmm5\n\t"
        "movdqu 96(%1), %%xmm6\n\t"
        "movdqu 112(%1), %%xmm7\n\t"
        "movdqu 128(%1), %%xmm8\n\t"
        "movdqu 144(%1), %%xmm9\n\t"
        "movdqu 160(%1), %%xmm10\n\t"
        "movdqu 176(%1), %%xmm11\n\t"
        "movdqu 192(%1), %%xmm12\n\t"
        "movdqu 208(%1), %%xmm13\n\t"
        "movdqu 224(%1), %%xmm14\n\t"
        "movdqu 240(%1), %%xmm15\n\t"
        ".byte 0x0f,0xae,0x21\n\t"                /* xsave (%rcx) */
        : : "r"(vals), "r"(xin), "a"(3u), "d"(0u), "c"(img) : "memory");
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[i]) << (8 * i);
    hx("head", v);                       /* cw, sw, abridged tw, fop */
    rec("twone", img[4] == 0xfe);        /* exactly the popped register empty */
    v = 0;
    for (i = 24; i < 32; i++)
        v |= ((unsigned long)img[i]) << (8 * (i - 24));
    hx("mx", v);                         /* mxcsr, mxcsr_mask */
    v = 0;
    for (i = 8; i < 24; i++)
        if (img[i] == 0xaa)
            v++;
    hx("fipfdpw", v);                    /* 8..23 written, value not pinned */
    /* The eight logical slots. */
    for (i = 0; i < 8; i++) {
        char tag[4];
        unsigned long m = 0;
        unsigned long se;
        for (j = 0; j < 8; j++)
            m |= ((unsigned long)img[32 + 16 * i + j]) << (8 * j);
        se = (unsigned long)img[32 + 16 * i + 8]
           | ((unsigned long)img[32 + 16 * i + 9] << 8);
        tag[0] = 's';
        tag[1] = 't';
        tag[2] = (char)('0' + i);
        tag[3] = 0;
        /* slot 7 is the empty one: its payload is undefined, so only the
         * occupied slots get a value record */
        if (i < 7)
            hx2(tag, m, se);
    }
    v = 0;
    for (i = 0; i < 16; i++)
        if (img[32 + 16 * 7 + i] == 0xaa)
            v++;
    hx("st7w", v);                       /* written, value undefined */
    /* The six bytes past each ten-byte payload: the model has no such bytes and
     * must write zeros, not leave 0xaa there. */
    v = 0;
    for (i = 0; i < 8; i++)
        for (j = 10; j < 16; j++)
            if (img[32 + 16 * i + j] != 0)
                v++;
    hx("pad", v);
    /* The XMM area: slot 0 both halves, slot 15 the low half. */
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[160 + i]) << (8 * i);
    hx("xmm0", v);
    v = 0;
    for (i = 8; i < 16; i++)
        v |= ((unsigned long)img[160 + i]) << (8 * (i - 8));
    hx("xmm0hi", v);
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[160 + 16 * 15 + i]) << (8 * i);
    hx("xmm15", v);
    /* The gap between image and header: 96 bytes the save must not touch. */
    v = 0;
    for (i = 416; i < 512; i++)
        if (img[i] != 0xaa)
            v++;
    hx("tail", v);
    /* The header: XSTATE_BV holds exactly the saved selection (3, merged into
     * the zeroed low byte), the rest of the 64 bytes untouched, and nothing
     * past 576 written. The 0xaa-merged variant is pinned by the gating leg
     * (bv1) below, on the save side only. */
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[512 + i]) << (8 * i);
    hx("bv", v);
    v = 0;
    for (i = 520; i < 576; i++)
        if (img[i] != 0)
            v++;
    hx("hdrrest", v);
    v = 0;
    for (i = 576; i < XSZ; i++)
        if (img[i] != 0xaa)
            v++;
    hx("beyond", v);

    /* ---- the round trip -------------------------------------------------- */
    /* Clobber every register, restore, and read the whole state back out -- one
     * block, for the same reason: the restored XMM registers must be read out
     * before anything else can touch them. The payloads come back through fstpt
     * in stack order, so the TOP the restore put back is part of what is
     * tested: the value at ST(0) after the restore must be the value that was
     * at ST(0) when the image was written. */
    __asm__ volatile (
        "fninit\n\t"
        "fldz\n\t"
        "fld1\n\t"
        "fldz\n\t"
        "pxor %%xmm0, %%xmm0\n\t"
        "pxor %%xmm1, %%xmm1\n\t"
        "pxor %%xmm2, %%xmm2\n\t"
        "pxor %%xmm3, %%xmm3\n\t"
        "pxor %%xmm4, %%xmm4\n\t"
        "pxor %%xmm5, %%xmm5\n\t"
        "pxor %%xmm6, %%xmm6\n\t"
        "pxor %%xmm7, %%xmm7\n\t"
        "pxor %%xmm8, %%xmm8\n\t"
        "pxor %%xmm9, %%xmm9\n\t"
        "pxor %%xmm10, %%xmm10\n\t"
        "pxor %%xmm11, %%xmm11\n\t"
        "pxor %%xmm12, %%xmm12\n\t"
        "pxor %%xmm13, %%xmm13\n\t"
        "pxor %%xmm14, %%xmm14\n\t"
        "pxor %%xmm15, %%xmm15\n\t"
        ".byte 0x0f,0xae,0x29\n\t"                /* xrstor (%rcx) */
        "fnstcw %0\n\t"
        "mov %3, %%rdx\n\t"
        ".byte 0x0f,0xae,0x02\n\t"                /* fxsave (%rdx) */
        "lea 0(%1), %%rdi\n\t"
        "fstpt 0(%%rdi)\n\t"
        "fstpt 10(%%rdi)\n\t"
        "fstpt 20(%%rdi)\n\t"
        "fstpt 30(%%rdi)\n\t"
        "fstpt 40(%%rdi)\n\t"
        "fstpt 50(%%rdi)\n\t"
        "fstpt 60(%%rdi)\n\t"
        "movdqu %%xmm0, 0(%2)\n\t"
        "movdqu %%xmm1, 16(%2)\n\t"
        "movdqu %%xmm2, 32(%2)\n\t"
        "movdqu %%xmm3, 48(%2)\n\t"
        "movdqu %%xmm4, 64(%2)\n\t"
        "movdqu %%xmm5, 80(%2)\n\t"
        "movdqu %%xmm6, 96(%2)\n\t"
        "movdqu %%xmm7, 112(%2)\n\t"
        "movdqu %%xmm8, 128(%2)\n\t"
        "movdqu %%xmm9, 144(%2)\n\t"
        "movdqu %%xmm10, 160(%2)\n\t"
        "movdqu %%xmm11, 176(%2)\n\t"
        "movdqu %%xmm12, 192(%2)\n\t"
        "movdqu %%xmm13, 208(%2)\n\t"
        "movdqu %%xmm14, 224(%2)\n\t"
        "movdqu %%xmm15, 240(%2)\n\t"
        : "=m"(cw) : "r"(got), "r"(xgot), "S"(img2), "c"(img), "a"(3u), "d"(0u)
        : "rdi", "memory");
    rec("rtcw", cw == (unsigned short)(img[0] | (img[1] << 8)));
    rec("rtwords", img2[0] == img[0] && img2[1] == img[1] && img2[2] == img[2]
                   && img2[3] == img[3] && img2[4] == img[4] && img2[5] == img[5]);
    /* The live word is the word that came out of the image. */
    v = (unsigned long)img[24] | ((unsigned long)img[25] << 8)
      | ((unsigned long)img[26] << 16) | ((unsigned long)img[27] << 24);
    rec("rtmx", mx_stmxcsr() == (unsigned int)v);
    {
        int same = 1;
        for (i = 0; i < 7; i++) {
            unsigned long long m = 0;
            unsigned long se = (unsigned long)got[i][8]
                             | ((unsigned long)got[i][9] << 8);
            for (j = 0; j < 8; j++)
                m |= ((unsigned long long)got[i][j]) << (8 * j);
            if (m != vals[6 - i].m || se != (unsigned long)vals[6 - i].se)
                same = 0;
        }
        rec("rtx87", same);
    }
    {
        int same = 1;
        for (i = 0; i < 16; i++)
            for (j = 0; j < 16; j++)
                if (xgot[i][j] != xin[i][j])
                    same = 0;
        rec("rtxmm", same);
    }

    /* ---- MXCSR through stmxcsr/ldmxcsr ----------------------------------- */
    mx_ldmxcsr(0x1f80u);
    hx("mxreset", mx_stmxcsr());
    mx_ldmxcsr(0x5f80u);
    hx("mxset", mx_stmxcsr());
    /* The same word inside the image: xsave publishes the live MXCSR. */
    prime_clean();
    xs_save(3u, img);
    v = 0;
    for (i = 24; i < 28; i++)
        v |= ((unsigned long)img[i]) << (8 * (i - 24));
    hx("mxinimg", v);
    /* and xrstor puts it back into the live MXCSR */
    mx_ldmxcsr(0x1f80u);
    xs_restore(3u, img);
    hx("mxrestore", mx_stmxcsr());
    mx_ldmxcsr(0x1f80u);
    hx("mxback", mx_stmxcsr());
    /* FZ (bit 15) and DAZ (bit 6) are carried, not honoured: the record pins the
     * carrying through both paths, and docs/semantics.md 2.12 gap 1b says in one
     * sentence that no direct lowering flushes a denormal. */
    mx_ldmxcsr(0x9f40u);
    hx("mxcarry", mx_stmxcsr());
    prime_clean();
    xs_save(3u, img);
    mx_ldmxcsr(0x1f80u);
    xs_restore(3u, img);
    hx("mxcarry2", mx_stmxcsr());
    mx_ldmxcsr(0x1f80u);

    /* ---- per-component gating ------------------------------------------ */
    /* Save side: a masked-off component keeps its primed bytes. */
    prime();
    __asm__ volatile ("fninit\n\t fld1" : : : "memory");
    xs_save(1u, img);
    hx("bv1", img[512]);                 /* 0xaa | 1 */
    rec("g1x87", img[0] != 0xaa);
    rec("g1sse", img[24] == 0xaa && img[160] == 0xaa);
    prime();
    __asm__ volatile ("fninit\n\t fld1" : : : "memory");
    xs_save(2u, img);
    rec("g2sse", img[160] != 0xaa);
    rec("g2x87", img[0] == 0xaa && img[32] == 0xaa);
    /* Zeroed header: the merged BV is exactly the selection. */
    prime();
    for (i = 512; i < 576; i++)
        img[i] = 0;
    xs_save(3u, img);
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[512 + i]) << (8 * i);
    hx("bv3", v);
    prime();
    for (i = 512; i < 576; i++)
        img[i] = 0;
    xs_saveopt(3u, img);
    v = 0;
    for (i = 0; i < 8; i++)
        v |= ((unsigned long)img[512 + i]) << (8 * i);
    hx("bvopt", v);
    /* Restore side: image with BV=3 (cw 0x037f after fninit, xmm3 = A). */
    prime_clean();
    __asm__ volatile ("fninit\n\t fld1" : : : "memory");
    set_xmm3(0x1122334455667788ULL);
    xs_save(3u, img);
    set_cw(0x027f);
    set_xmm3(0x99ULL);
    xs_restore(0x10u, img);              /* no modelled bit: nothing moves */
    rec("grest0cw", get_cw() == 0x027f);
    rec("grest0xmm", get_xmm3() == 0x99ULL);
    xs_restore(1u, img);                 /* x87 only */
    rec("grest1cw", get_cw() == 0x037f);
    rec("grest1xmm", get_xmm3() == 0x99ULL);
    set_cw(0x027f);
    xs_restore(2u, img);                 /* SSE only */
    rec("grest2cw", get_cw() == 0x027f);
    rec("grest2xmm", get_xmm3() == 0x1122334455667788ULL);

    /* The rounding control is honoured where a lowering reads it: cvtsd2si goes
     * through wl_rc, so the same double converts to 3 under RC=00 (nearest) and
     * to 2 under RC=11 (toward zero). */
    {
        static double two7 = 2.7;
        int near_, trunc;
        mx_ldmxcsr(0x1f80u);
        __asm__ volatile (".byte 0xf2,0x0f,0x2d,0x07"    /* cvtsd2si (%rdi),%eax */
                          : "=a"(near_) : "D"(&two7) : "memory");
        mx_ldmxcsr(0x7f80u);
        __asm__ volatile (".byte 0xf2,0x0f,0x2d,0x07"
                          : "=a"(trunc) : "D"(&two7) : "memory");
        mx_ldmxcsr(0x1f80u);
        rec("rcnear", near_ == 3);
        rec("rctrunc", trunc == 2);
    }

    __asm__ volatile ("syscall" : : "a"((long)SYS_exit), "D"((long)failures)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

#endif