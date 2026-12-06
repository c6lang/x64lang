/* SPDX-License-Identifier: MIT */
/* tests/fixtures/x87const.c -- the x87 constant loads (d9 e8..ee) and the
 * conditional moves (da/db c0..df).
 *
 * Each constant is loaded with its own mnemonic and stored back with fstpt, so
 * the record is the 10-byte 80-bit payload the instruction actually pushed:
 *
 *   fld1 (d9 e8)   fldl2t (d9 e9)  fldl2e (d9 ea)  fldpi (d9 eb)
 *   fldlg2 (d9 ec) fldln2 (d9 ed)  fldz (d9 ee)
 *
 * The payloads are the probed hardware values (docs/semantics.md "x87 常量
 * 加载"): fld1 is 3fff 8000...  and fldz is all zero including the exponent,
 * which is why the model can push an exact encoding instead of evaluating a
 * host long double.
 *
 * The second half pins the eight conditional moves. Each one sets a known
 * combination of CF/ZF/PF with an integer cmp, then executes the move and
 * prints the resulting ST(0). fcmovb moves on CF, fcmove on ZF, fcmovbe on
 * CF|ZF, fcmovu on PF, and the db spellings are the negations of those, so a
 * model that mixed up the condition (or moved unconditionally) shows up in the
 * payload.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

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

static unsigned char OUT[16] __attribute__((aligned(16)));

/* Store ST(0) as an 80-bit payload and print the ten bytes. */
#define CONST(tag, insn)                                                      \
static void tag(void)                                                         \
{                                                                             \
    __asm__ volatile (insn "\n\t"                                             \
                      "fstpt %0"                                              \
                      : "=m"(*(unsigned char (*)[10])OUT)                      \
                      :                                                       \
                      : "st");                                                \
    obytes(#tag, OUT, 10);                                                    \
}

CONST(fld1, "fld1")
CONST(fldl2t, "fldl2t")
CONST(fldl2e, "fldl2e")
CONST(fldpi, "fldpi")
CONST(fldlg2, "fldlg2")
CONST(fldln2, "fldln2")
CONST(fldz, "fldz")

/* Two distinguishable constants on the stack: ST(0) = 0.0 (fldz) and
 * ST(1) = 1.0 (fld1). The move either keeps 0.0 or replaces it with 1.0, and
 * the ten-byte payload says which -- all zeros or 3fff 8000 0000 0000 0000.
 *
 * `state` selects the flag combination the integer compare leaves behind:
 *   cmpl $0, zero  ->  0 - 0  -> CF=0 ZF=1 PF=1
 *   cmpl $1, zero  ->  0 - 1  -> CF=1 ZF=0 PF=1  (0xff has even parity)
 *   cmpl $2, zero  ->  0 - 2  -> CF=1 ZF=0 PF=0  (0xfe has odd parity)
 * so every condition is exercised both ways. */
static int zero = 0;

static void cmov(const char *tag, int state, int cond)
{
    if (state == 0) {
        __asm__ volatile ("fld1\n\t"
                          "fldz\n\t"
                          "cmpl $0, %0" : : "r"(zero) : "cc", "st", "memory");
    } else if (state == 1) {
        __asm__ volatile ("fld1\n\t"
                          "fldz\n\t"
                          "cmpl $1, %0" : : "r"(zero) : "cc", "st", "memory");
    } else {
        __asm__ volatile ("fld1\n\t"
                          "fldz\n\t"
                          "cmpl $2, %0" : : "r"(zero) : "cc", "st", "memory");
    }
    switch (cond) {
    case 0: __asm__ volatile ("fcmovb %%st(1), %%st" ::: "st"); break;
    case 1: __asm__ volatile ("fcmove %%st(1), %%st" ::: "st"); break;
    case 2: __asm__ volatile ("fcmovbe %%st(1), %%st" ::: "st"); break;
    case 3: __asm__ volatile ("fcmovu %%st(1), %%st" ::: "st"); break;
    case 4: __asm__ volatile ("fcmovnb %%st(1), %%st" ::: "st"); break;
    case 5: __asm__ volatile ("fcmovne %%st(1), %%st" ::: "st"); break;
    case 6: __asm__ volatile ("fcmovnbe %%st(1), %%st" ::: "st"); break;
    default: __asm__ volatile ("fcmovnu %%st(1), %%st" ::: "st"); break;
    }
    /* fstpt pops the value that was moved; discard the other one too, so each
     * record leaves the x87 stack exactly as it found it (eight records would
     * otherwise overflow it and the later records would read garbage). */
    __asm__ volatile ("fstpt %0\n\t"
                      "fstp %%st(0)" : "=m"(*(unsigned char (*)[10])OUT) :: "st");
    obytes(tag, OUT, 10);
}

void _start(void)
{
    __asm__ volatile ("andq $-16, %%rsp" : : : "memory");
    fld1(); fldl2t(); fldl2e(); fldpi(); fldlg2(); fldln2(); fldz();
    /* Every condition under all three flag states. */
    cmov("b_0", 0, 0); cmov("e_0", 0, 1); cmov("be_0", 0, 2); cmov("u_0", 0, 3);
    cmov("nb_0", 0, 4); cmov("ne_0", 0, 5); cmov("nbe_0", 0, 6); cmov("nu_0", 0, 7);
    cmov("b_1", 1, 0); cmov("e_1", 1, 1); cmov("be_1", 1, 2); cmov("u_1", 1, 3);
    cmov("nb_1", 1, 4); cmov("ne_1", 1, 5); cmov("nbe_1", 1, 6); cmov("nu_1", 1, 7);
    cmov("b_2", 2, 0); cmov("e_2", 2, 1); cmov("be_2", 2, 2); cmov("u_2", 2, 3);
    cmov("nb_2", 2, 4); cmov("ne_2", 2, 5); cmov("nbe_2", 2, 6); cmov("nu_2", 2, 7);
    {
        long status = (long)(chk & 0xffUL);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}
