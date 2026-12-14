/* SPDX-License-Identifier: MIT */
/* tests/fixtures/vexdirect.c -- the VEX.128 encodings the direct backend lowers.
 *
 * tests/fixtures/vexwire.c is the same family through the IR chain and it
 * includes the 256-bit records; this one stops at 128 bits on purpose, because
 * src/x64/wasm/lower.c6 models the vector file as sixteen v128 locals -- a
 * VEX.256 or EVEX form has no state to be lowered into and wl_sse refuses it by
 * name, so no record here may set the length bit or use the 0x62 prefix. Every
 * record below has to lift, and the three columns -- the native run, the IR
 * chain's module, the direct module -- have to print the same bytes.
 *
 * What the records pin:
 *
 *   - the three-operand reading. %xmm0 is destination only; VEX.vvvv (%xmm1) is
 *     the *first* source and r/m (%xmm2 or the 16 bytes at %rsi) the second.
 *     %xmm0 starts as 0x5a poison, so a lowering that reads the destination as
 *     an operand, or that forgets that vvvv plays the legacy destination's role,
 *     prints 0x5a lanes instead of the answer.
 *   - the memory operand of a packed form needs no 16-byte alignment, for the
 *     operations whose *legacy* encoding does require it. Six records read
 *     through MB + 8, which is 8 mod 16: vpaddd, vpand, vpxor, vpunpcklwd,
 *     vmovups and vmovdqu. Measured on this host, `paddd (%rsi),%xmm0` at that
 *     address raises #GP(0) and `vpaddd (%rsi),%xmm1,%xmm0` executes; the same
 *     16 bytes at MB (16-byte aligned) print the identical answer, so a
 *     lowering that read the wrong half of MB, or that faulted, cannot pass.
 *     src/x64/lower/sse.c6 keys `aligned` on the operation; the direct backend
 *     has to key it on the encoding, which is wl_sse_needs_align in
 *     src/x64/wasm/lower.c6, and the vpsubd_m128_aligned record here is the
 *     three-way half of that rule. (The unaligned spelling of vpsubd, whose
 *     row does carry the legacy check, is tests/fixtures/vexalign.c.)
 *   - the aligned moves stay aligned. vmovaps and vmovdqa -- load and store --
 *     are probed at MB, an address where they are legal, because the faulting
 *     spelling ends the run on hardware as well as in the model and would take
 *     every other record with it.
 *   - which forms the decoder admits at all. vpaddw/vpsubw/vaddps/vaddpd and
 *     the packs arrive through vex_vec3_reg, i.e. register sources only, since
 *     their lowering still carries the legacy m128 rule; only their register
 *     forms are recorded here, and vpsubd's memory form is the deliberate
 *     exception because decode/vex.c6 does accept it through vex_vec3.
 *   - the crossings into the GPR file. vmovd writes 4 bytes and zeroes the
 *     rest, vpmovmskb collects one mask bit per byte lane's sign, so those two
 *     print %eax as eight hex digits instead of a vector.
 *   - the write width of a VEX.128 result. Every vector record prints 32 bytes
 *     of OUT: the 16 the instruction writes and the 16 bytes behind them, which
 *     each record prefills with 0xee. A lowering that spilled a 256-bit store,
 *     or that wrote the upper half of a register through the destination
 *     address, changes those trailing bytes and the compare fails. What the
 *     trailing half deliberately does *not* claim is the architectural
 *     upper-half zeroing: bits 128..255 of a YMM are not observable through the
 *     VEX.128 subset at all (every register operand is 128 bits wide), and
 *     every encoding that could observe or write them is VEX.256/EVEX, which
 *     this backend refuses by name rather than truncating. That refusal is
 *     pinned separately by lifting tests/fixtures/vexwire.c with
 *     --backend=direct (the `c5 fe 6f 0f` vmovdqu ymm record):
 *         ... [c5 fe 6f 0f] vex unsupported by the direct backend
 *     In this backend the half is therefore always zero because it does not
 *     exist, and vexwire.c pins the *IR* chain's real zeroing.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 * (no -mavx: every VEX byte is spelled out from objdump's own output for the
 * same mnemonics, so the encodings are pinned to what was measured).
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long long u64;

static char obuf[1024];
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

static void ohex2(unsigned char v)
{
    unsigned char hi = (unsigned char)((v >> 4) & 15);
    unsigned char lo = (unsigned char)(v & 15);
    obuf[olen] = (char)(hi < 10 ? '0' + hi : 'a' + hi - 10);
    olen = olen + 1;
    obuf[olen] = (char)(lo < 10 ? '0' + lo : 'a' + lo - 10);
    olen = olen + 1;
    chk = chk + (unsigned long)v;
}

static void ohex1(unsigned char n)
{
    obuf[olen] = (char)(n < 10 ? '0' + n : 'a' + n - 10);
    olen = olen + 1;
}

static void ohex8(u32 v)
{
    int i;
    for (i = 7; i >= 0; i--)
        ohex1((unsigned char)((v >> (i * 4)) & 15));
}

static void ostr(const char *s)
{
    while (*s != 0) {
        obuf[olen] = *s;
        olen = olen + 1;
        s = s + 1;
    }
}

static void obytes(const char *tag, const void *p, unsigned int n)
{
    const unsigned char *q = (const unsigned char *)p;
    unsigned int i = 0;
    ostr(tag);
    obuf[olen] = ':';
    olen = olen + 1;
    while (i < n) {
        ohex2(q[i]);
        i = i + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- data ---------------------------------------------------------------
 * Sixteen bytes per source, no value shared between the two, so a swapped
 * operand shows up as different bytes rather than as a plausible answer. The
 * dword pair straddles the wrap (0x80000000 + 1, 0 - 1) and the signed bounds. */
static u32 A[4] __attribute__((aligned(32))) = {
    0x00000005u, 0x7fffffffu, 0x80000000u, 0xffffffffu
};
static u32 B[4] __attribute__((aligned(32))) = {
    0x00010001u, 0x80000001u, 0x7ffffffeu, 0xffff8000u
};
#define Abytes ((const u8 *)A)
#define Bbytes ((const u8 *)B)

/* The same 16 bytes at two addresses: SRC_AL is a multiple of 16, SRC_MIS is 8
 * mod 16, which is where the legacy packed forms raise #GP(0) and AVX does not.
 * Two addresses inside one buffer cannot both hold B -- they overlap -- so the
 * copies are 24 bytes apart and a record that read the wrong one, or the wrong
 * half of either, prints different bytes. */
static u8 MB[64] __attribute__((aligned(16)));
#define SRC_AL  (MB)
#define SRC_MIS (MB + 24)

/* pshufb indices: no two equal and all below 16 except the two with bit 7 set,
 * which is the "write zero to this lane" rule rather than an index. */
static u8 IB[16] = {
    0, 0x83, 1, 14, 2, 13, 3, 12, 4, 11, 5, 10, 6, 0x87, 7, 8
};
/* add over single and double precision, exact in binary, so no rounding mode
 * can move a result. */
static const u32 FA1[4] = {
    0x3fc00000u, 0xc0100000u, 0x41000000u, 0x3e800000u
};
static const u32 FA2[4] = {
    0x3f000000u, 0x40400000u, 0x40000000u, 0xbf000000u
};
static const u64 GA1[2] = {
    0x3ff8000000000000ull, 0xc002000000000000ull
};
static const u64 GA2[2] = {
    0x3fe0000000000000ull, 0x4008000000000000ull
};
static u8 POI[16] __attribute__((aligned(32)));
static u8 OUT[32] __attribute__((aligned(32)));
static u8 EXP[32];
static u32 GEXP;
static u32 GOUT;
static u32 GV;

static int errs = 0;

static float bitsf(u32 x)
{
    float f;
    __builtin_memcpy(&f, &x, 4);
    return f;
}

static double bitsd(u64 x)
{
    double d;
    __builtin_memcpy(&d, &x, 8);
    return d;
}

static u32 fbits(float f)
{
    u32 x;
    __builtin_memcpy(&x, &f, 4);
    return x;
}

static u64 dbits(double d)
{
    u64 x;
    __builtin_memcpy(&x, &d, 8);
    return x;
}

/* Every record prints 32 bytes of OUT: the 16 the instruction is defined to
 * write, followed by the 16 that must stay exactly as the record prefilled them
 * (0xee). The result half starts zero-filled so each expectation only has to
 * write the lanes it defines; the tail half is the "no 32-byte spill" pin --
 * a direct lowering that stored a full VEX.256 width, or that widened the store
 * past 16 bytes, puts *something* there and the byte compare catches it. */
static void exp_zero(void)
{
    int i;
    for (i = 0; i < 16; i++)
        EXP[i] = 0;
    for (i = 16; i < 32; i++)
        EXP[i] = 0xee;
}

static void exp_put(int byte, const void *p, int n)
{
    const u8 *q = (const u8 *)p;
    int i;
    for (i = 0; i < n; i++)
        EXP[byte + i] = q[i];
}

static void exp_dwords(const u32 *a, const u32 *b, int sub)
{
    int i;
    exp_zero();
    for (i = 0; i < 4; i++) {
        u32 v = sub ? (u32)(a[i] - b[i]) : (u32)(a[i] + b[i]);
        exp_put(4 * i, &v, 4);
    }
}

/* punpck: the low or high half of each source, alternating into the result and
 * starting from the first source (the operand the legacy form kept in the
 * destination), on lanes of w bytes. */
static void exp_unpck(const u8 *a, const u8 *b, int w, int half)
{
    int per = 16 / w;
    int j;
    exp_zero();
    for (j = 0; j < per / 2; j++) {
        int si = half * (per / 2) + j;
        exp_put(2 * j * w, a + si * w, w);
        exp_put((2 * j + 1) * w, b + si * w, w);
    }
}

static u16 sat16(int v)
{
    if (v > 32767)
        return 32767;
    if (v < -32768)
        return (u16)0x8000;
    return (u16)v;
}

/* vpackssdw: four signed dwords from each operand, clamped to signed words,
 * the first operand's in the low half and the second's in the high half. */
static void exp_pack16(const u32 *a, const u32 *b)
{
    int i;
    exp_zero();
    for (i = 0; i < 4; i++) {
        u16 x = sat16((int)a[i]);
        u16 y = sat16((int)b[i]);
        exp_put(2 * i, &x, 2);
        exp_put(8 + 2 * i, &y, 2);
    }
}

static void check(const char *tag)
{
    int i;
    for (i = 0; i < 32; i++) {
        if (OUT[i] != EXP[i]) {
            ostr("BAD ");
            ostr(tag);
            obuf[olen] = '\n';
            olen = olen + 1;
            oflush();
            errs = errs + 1;
            return;
        }
    }
}

/* The shared prologue: %rdi = the first source (into %xmm1, VEX.vvvv), %rsi =
 * the second source (into %xmm2, and the address the m128 forms read), %rdx =
 * the 0x5a poison (into %xmm0, the destination), %rcx = OUT, %eax = GV for the
 * forms that read a GPR. The loads and the store are vmovdqu, the unaligned
 * move, so no record can inherit an alignment fault from the harness itself. */
#define VPRO                                                                         \
    "movq %[f], %%rdi\n\t"                                                           \
    "movq %[s], %%rsi\n\t"                                                           \
    "movq %[p], %%rdx\n\t"                                                           \
    "movq %[o], %%rcx\n\t"                                                           \
    "movl %[v], %%eax\n\t"                                                           \
    ".byte 0xc5, 0xfa, 0x6f, 0x0f\n\t"   /* vmovdqu (%rdi),%xmm1 */                  \
    ".byte 0xc5, 0xfa, 0x6f, 0x16\n\t"   /* vmovdqu (%rsi),%xmm2 */                  \
    ".byte 0xc5, 0xfa, 0x6f, 0x02\n\t"   /* vmovdqu (%rdx),%xmm0 */

#define VREGS "rdi", "rsi", "rdx", "rcx", "rax", "xmm0", "xmm1", "xmm2", "memory"

/* A form whose result is %xmm0: store it to OUT and print 32 bytes -- the 16
 * the VEX.128 store is defined to write plus the 16 that must not move. */
#define VCASE(tag, ...)                                                          \
    do {                                                                        \
        int i_;                                                                  \
        for (i_ = 0; i_ < 32; i_++)                                             \
            OUT[i_] = 0xee;                                                      \
        __asm__ volatile (                                                      \
            VPRO                                                                \
            __VA_ARGS__ "\n\t"                                                  \
            ".byte 0xc5, 0xfa, 0x7f, 0x01"   /* vmovdqu %xmm0,(%rcx) */         \
            :                                                                   \
            : [f] "r"(FSRC), [s] "r"(SSRC), [p] "r"(POI),                       \
              [o] "r"(OUT), [v] "m"(GV)                                        \
            : VREGS);                                                           \
        obytes(tag, OUT, 32);                                                   \
        check(tag);                                                             \
    } while (0)

/* A form whose result is the *store*: the record writes (%rcx) = OUT itself,
 * from %xmm1 -- so OUT, prefilled with 0xee, shows a store that never happened,
 * and storing the destination's poison instead shows up as 0x5a. */
#define VCASE_ST(tag, ...)                                                       \
    do {                                                                        \
        int i_;                                                                  \
        for (i_ = 0; i_ < 32; i_++)                                             \
            OUT[i_] = 0xee;                                                      \
        __asm__ volatile (                                                      \
            VPRO                                                                \
            __VA_ARGS__                                                          \
            :                                                                   \
            : [f] "r"(FSRC), [s] "r"(SSRC), [p] "r"(POI),                       \
              [o] "r"(OUT), [v] "m"(GV)                                        \
            : VREGS);                                                           \
        obytes(tag, OUT, 32);                                                   \
        check(tag);                                                             \
    } while (0)

/* A form whose result is a GPR: %eax is read back and printed as eight hex
 * digits, and the vector file is not consulted. */
#define VCASE_G(tag, ...)                                                        \
    do {                                                                        \
        GOUT = 0xa5a5a5a5u;                                                      \
        __asm__ volatile (                                                      \
            VPRO                                                                \
            __VA_ARGS__ "\n\t"                                                  \
            "movl %%eax, %[g]\n\t"                                              \
            : [g] "=m"(GOUT)                                                    \
            : [f] "r"(FSRC), [s] "r"(SSRC), [p] "r"(POI),                       \
              [o] "r"(OUT), [v] "m"(GV)                                        \
            : VREGS);                                                           \
        ostr(tag);                                                              \
        obuf[olen] = ':';                                                        \
        olen = olen + 1;                                                         \
        ohex8(GOUT);                                                             \
        obuf[olen] = '\n';                                                       \
        olen = olen + 1;                                                         \
        oflush();                                                                \
        if (GOUT != GEXP) {                                                      \
            ostr("BAD ");                                                       \
            ostr(tag);                                                           \
            obuf[olen] = '\n';                                                   \
            olen = olen + 1;                                                     \
            oflush();                                                            \
            errs = errs + 1;                                                     \
        }                                                                       \
    } while (0)

static const void *FSRC;
static const void *SSRC;

/* The bytes, exactly as objdump printed them for the mnemonic in the comment:
 * c5 = the two-byte VEX prefix with R = 1, then vvvv stored inverted (0xf_ for
 * the three-operand forms, 0xfe/0xf8-style all-ones for a form with no third
 * operand), L = 0 (no record here sets the length bit), pp = the mandatory
 * prefix class, then the opcode and the ModRM byte: 0xc2 = mod 3 / r/m 2, i.e.
 * %xmm2; 0x06 = (%rsi); 0x07 = (%rdi); 0x09 = (%rcx); 0xc0 = %eax; 0xc1 = %xmm1.
 * vpshufb needs the three-byte c4 form because its opcode lives in the 0f 38
 * map. */

void _start(void)
{
    int i;
    u32 vmov = 0x12345678u;
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");

    for (i = 0; i < 16; i++)
        POI[i] = 0x5a;
    for (i = 0; i < 32; i++) {
        MB[i] = 0;
        OUT[i] = 0xee;
    }
    for (i = 0; i < 16; i++) {
        MB[i] = Bbytes[i];          /* SRC_AL  : address 0 mod 16 */
        MB[24 + i] = Bbytes[i];     /* SRC_MIS : address 8 mod 16 */
    }

    /* ---- vpaddd: register, and through MB + 8 ---------------------------- */
    FSRC = A; SSRC = B;
    exp_dwords(A, B, 0);
    VCASE("vpaddd_r128", ".byte 0xc5, 0xf1, 0xfe, 0xc2");
    SSRC = SRC_MIS;
    VCASE("vpaddd_m128", ".byte 0xc5, 0xf1, 0xfe, 0x06");
    SSRC = SRC_AL;
    VCASE("vpaddd_m128_aligned", ".byte 0xc5, 0xf1, 0xfe, 0x06");

    /* ---- vpsubd at the aligned address. Its row is the one that carries the
     * legacy 16-byte rule, so the unaligned spelling of the same instruction
     * -- which hardware runs and the decoder accepts -- is tests/fixtures/
     * vexalign.c, measured against the direct backend alone. */
    FSRC = A; SSRC = SRC_AL;
    exp_dwords(A, B, 1);
    VCASE("vpsubd_m128_aligned", ".byte 0xc5, 0xf1, 0xfa, 0x06");

    /* ---- the bitwise four ----------------------------------------------- */
    FSRC = A; SSRC = B;
    for (i = 0; i < 16; i++)
        EXP[i] = (u8)(Abytes[i] & Bbytes[i]);
    VCASE("vpand_r128", ".byte 0xc5, 0xf1, 0xdb, 0xc2");
    SSRC = SRC_MIS;
    VCASE("vpand_m128", ".byte 0xc5, 0xf1, 0xdb, 0x06");
    FSRC = A; SSRC = B;
    for (i = 0; i < 16; i++)
        EXP[i] = (u8)(Abytes[i] | Bbytes[i]);
    VCASE("vpor_r128", ".byte 0xc5, 0xf1, 0xeb, 0xc2");
    for (i = 0; i < 16; i++)
        EXP[i] = (u8)(Abytes[i] ^ Bbytes[i]);
    VCASE("vpxor_r128", ".byte 0xc5, 0xf1, 0xef, 0xc2");
    SSRC = SRC_MIS;
    VCASE("vpxor_m128", ".byte 0xc5, 0xf1, 0xef, 0x06");
    FSRC = A; SSRC = B;
    for (i = 0; i < 16; i++)
        EXP[i] = (u8)(~Abytes[i] & Bbytes[i]);
    VCASE("vpandn_r128", ".byte 0xc5, 0xf1, 0xdf, 0xc2");

    /* ---- the byte compares and the unsigned min --------------------------
     * vpcmpgtb's expectation goes through the 0x80 bias -- the signed order of
     * two bytes is the unsigned order of the biased bytes -- rather than
     * `(signed char)a > (signed char)b`. That spelling gives gcc a byte-width
     * cmp whose operands straddle the signed range (127 against -128), which
     * sets OF, and the direct backend mis-evaluates the OF==1 signed
     * conditions: cc 12/13/14/15 come out of wf_push_sf_vs_of as the constants
     * L=1, GE=0, LE=1, G=0, so `127 > -128` reads as false there (see the
     * setcc table probe in the report; no VEX is involved in that defect). The
     * unsigned compare rides CF, which the backend computes correctly, and the
     * record bytes themselves never depended on the harness flags. */
    for (i = 0; i < 16; i++)
        EXP[i] = (u8)(Abytes[i] == Bbytes[i] ? 0xff : 0x00);
    VCASE("vpcmpeqb_r128", ".byte 0xc5, 0xf1, 0x74, 0xc2");
    for (i = 0; i < 16; i++)
        EXP[i] = ((u8)(Abytes[i] ^ 0x80) > (u8)(Bbytes[i] ^ 0x80))
                 ? 0xff : 0x00;
    VCASE("vpcmpgtb_r128", ".byte 0xc5, 0xf1, 0x64, 0xc2");
    for (i = 0; i < 16; i++)
        EXP[i] = Abytes[i] < Bbytes[i] ? Abytes[i] : Bbytes[i];
    VCASE("vpminub_r128", ".byte 0xc5, 0xf1, 0xda, 0xc2");

    /* ---- vpshufb: the 0f 38 map, and bit 7 of an index writes zero ------- */
    FSRC = A; SSRC = IB;
    for (i = 0; i < 16; i++)
        EXP[i] = (IB[i] & 0x80) ? 0 : Abytes[IB[i] & 15];
    VCASE("vpshufb_r128", ".byte 0xc4, 0xe2, 0x71, 0x00, 0xc2");

    /* ---- the interleaves and the pack ----------------------------------
     * vpunpcklwd takes the memory form (its lowering loads unaligned);
     * vpunpckhwd and vpackssdw take register sources only. */
    FSRC = A; SSRC = B;
    exp_unpck(Abytes, Bbytes, 2, 0);
    VCASE("vpunpcklwd_r128", ".byte 0xc5, 0xf1, 0x61, 0xc2");
    SSRC = SRC_MIS;
    exp_unpck(Abytes, Bbytes, 2, 0);
    VCASE("vpunpcklwd_m128", ".byte 0xc5, 0xf1, 0x61, 0x06");
    FSRC = A; SSRC = B;
    exp_unpck(Abytes, Bbytes, 2, 1);
    VCASE("vpunpckhwd_r128", ".byte 0xc5, 0xf1, 0x69, 0xc2");
    exp_pack16(A, B);
    VCASE("vpackssdw_r128", ".byte 0xc5, 0xf1, 0x6b, 0xc2");

    /* ---- the packed FP arithmetic (register sources only) -------------- */
    FSRC = FA1; SSRC = FA2;
    exp_zero();
    for (i = 0; i < 4; i++) {
        float r = bitsf(FA1[i]) + bitsf(FA2[i]);
        u32 v = fbits(r);
        exp_put(4 * i, &v, 4);
    }
    VCASE("vaddps_r128", ".byte 0xc5, 0xf0, 0x58, 0xc2");

    FSRC = GA1; SSRC = GA2;
    exp_zero();
    for (i = 0; i < 2; i++) {
        double r = bitsd(GA1[i]) + bitsd(GA2[i]);
        u64 v = dbits(r);
        exp_put(8 * i, &v, 8);
    }
    VCASE("vaddpd_r128", ".byte 0xc5, 0xf1, 0x58, 0xc2");

    /* ---- the moves, from MB + 8 and from MB ----------------------------- */
    FSRC = A; SSRC = SRC_MIS;
    exp_zero();
    for (i = 0; i < 16; i++)
        EXP[i] = Bbytes[i];
    VCASE("vmovups_ld_m128", ".byte 0xc5, 0xf8, 0x10, 0x06");
    VCASE("vmovdqu_ld_m128", ".byte 0xc5, 0xfa, 0x6f, 0x06");
    SSRC = SRC_AL;
    VCASE("vmovaps_ld_m128", ".byte 0xc5, 0xf8, 0x28, 0x06");
    VCASE("vmovdqa_ld_m128", ".byte 0xc5, 0xf9, 0x6f, 0x06");

    /* The stores, from %xmm1 (16 bytes of A) into OUT at %rcx (32-byte
     * aligned, so the two aligned spellings are legal where they are used). */
    FSRC = A; SSRC = B;
    exp_zero();
    for (i = 0; i < 16; i++)
        EXP[i] = Abytes[i];
    VCASE_ST("vmovups_st_m128", ".byte 0xc5, 0xf8, 0x11, 0x09");
    VCASE_ST("vmovdqu_st_m128", ".byte 0xc5, 0xfa, 0x7f, 0x09");
    VCASE_ST("vmovaps_st_m128", ".byte 0xc5, 0xf8, 0x29, 0x09");
    VCASE_ST("vmovdqa_st_m128", ".byte 0xc5, 0xf9, 0x7f, 0x09");

    /* ---- the crossings into the GPR file -------------------------------- */
    FSRC = A; SSRC = B; GV = vmov;
    exp_zero();
    exp_put(0, &vmov, 4);
    VCASE("vmovd_gpr_xmm", ".byte 0xc5, 0xf9, 0x6e, 0xc0");
    GV = 0u;
    GEXP = 0x5a5a5a5au;
    VCASE_G("vmovd_xmm_gpr", ".byte 0xc5, 0xf9, 0x7e, 0xc0");
    GEXP = 0u;
    for (i = 0; i < 16; i++)
        if (Abytes[i] & 0x80)
            GEXP |= (1u << i);
    VCASE_G("vpmovmskb", ".byte 0xc5, 0xf9, 0xd7, 0xc1");

    ostr("selfcheck errors: ");
    {
        int v = errs;
        obuf[olen] = (char)('0' + (v / 10) % 10);
        olen = olen + 1;
        obuf[olen] = (char)('0' + v % 10);
        olen = olen + 1;
    }
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();

    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
