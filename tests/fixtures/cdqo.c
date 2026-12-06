/* SPDX-License-Identifier: MIT */
/* tests/fixtures/cdqo.c — the 0x98/0x99 accumulator sign-extension family,
 * executed on real hardware and compared with the lifted program.
 *
 * The six forms write three different widths, and the write width is the whole
 * semantics: cwde (98) and cdq (99) write 32 bits and therefore *clear* the
 * upper half of the destination, cbw (66 98) and cwd (66 99) write 16 bits and
 * *merge* into the upper 48, and cdqe (REX.W 98) and cqo (REX.W 99) write all
 * 64. A lifter that uses one width for all six passes every "obvious" test and
 * fails here.
 *
 * Each probe loads a full 64-bit rax/rdx, sets the flags with a real
 * instruction, reads CF/PF/ZF/SF/OF through setcc (pushf/popf are outside the
 * subset and refused by name), executes the encoded form as .byte so the exact
 * encoding is what is under test, and reads the same five flags again. The
 * record therefore carries the *whole* rax and rdx after the instruction plus
 * the flags on both sides, so:
 *   - a wrong write width shows up as different rax/rdx bytes,
 *   - a flag write shows up as fb != fa (the native run folds that into the
 *     checksum, so the reference itself proves the "no flags affected" rule),
 *   - a wrong sign bit (15 vs 31 vs 63) shows up at the boundary seeds.
 *
 * The prefix order is part of the contract too: only the REX that immediately
 * precedes the opcode counts, so `66 48 98` is cdqe while `48 66 98` is cbw
 * (the 0x66 kills the dead REX). Both spellings are executed here, and both
 * were checked against this CPU before the decoder was changed.
 *
 * The native binary is the reference: the lifted program must print the same
 * bytes and exit with the same code.
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* ---- deterministic output ------------------------------------------------ */

static char obuf[256];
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

static void ohex16(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        obuf[olen] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        olen = olen + 1;
        i = i - 4;
    }
    chk = chk + v;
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

/* One measurement: the whole rax and rdx after the instruction, and the five
 * modelled flags before and after, packed as cf|pf<<1|zf<<2|sf<<3|of<<4. */
struct probe {
    unsigned long rax;
    unsigned long rdx;
    unsigned char fb;
    unsigned char fa;
};

static void orec(const char *tag, const struct probe *p, int fsel)
{
    ostr(tag);
    obuf[olen] = '/';
    olen = olen + 1;
    obuf[olen] = (char)('0' + fsel);
    olen = olen + 1;
    obuf[olen] = ':';
    olen = olen + 1;
    ohex16(p->rax);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex16(p->rdx);
    obuf[olen] = ':';
    olen = olen + 1;
    ohex2(p->fb);
    ohex2(p->fa);
    obuf[olen] = '\n';
    olen = olen + 1;
    oflush();
}

/* ---- the probe harness ---------------------------------------------------
 *
 * fsel picks the flag state the instruction must leave alone:
 *   0: cmpq $-1, %rdx      -- derived from the rdx seed, so it varies per case
 *                              (rdx = 0xffffffffffffffff makes ZF=1, the other
 *                              seeds make PF=0);
 *   1: xorl %ecx,%ecx + cmpl $1,%ecx -- CF=1, SF=1, PF=1, ZF=0, OF=0 (a borrow);
 *   2: movl $0x7fffffff,%ecx + addl $1,%ecx -- OF=1, SF=1, PF=1, ZF=0, CF=0.
 * Together they cover every modelled flag bit in both states, and the record
 * carries fb and fa so "the instruction changed a flag" is a visible diff (and
 * a nonzero flagdiff in the native self-check).
 */
#define PROBE(fsetup, seq)                                                     \
    __asm__ volatile (fsetup "\n\t"                                            \
                      "setb %[b0]\n\t" "setp %[b1]\n\t" "setz %[b2]\n\t"       \
                      "sets %[b3]\n\t" "seto %[b4]\n\t"                        \
                      seq "\n\t"                                               \
                      "setb %[a0]\n\t" "setp %[a1]\n\t" "setz %[a2]\n\t"       \
                      "sets %[a3]\n\t" "seto %[a4]\n\t"                        \
                      : [b0] "=qm"(bcf), [b1] "=qm"(bpf), [b2] "=qm"(bzf),     \
                        [b3] "=qm"(bsf), [b4] "=qm"(bof),                      \
                        [a0] "=qm"(acf), [a1] "=qm"(apf), [a2] "=qm"(azf),     \
                        [a3] "=qm"(asf), [a4] "=qm"(aof),                      \
                        [ax] "+a"(ax), [dx] "+d"(dx)                           \
                      : : "cc", "rcx")

/* One function per encoding, so the .byte sequence sits next to its name. */
#define DEF_PROBE(fn, seq)                                                     \
    static void fn(struct probe *o, unsigned long ax, unsigned long dx,        \
                   int fsel)                                                   \
    {                                                                          \
        unsigned char bcf = 0, bpf = 0, bzf = 0, bsf = 0, bof = 0;             \
        unsigned char acf = 0, apf = 0, azf = 0, asf = 0, aof = 0;             \
        if (fsel == 0) {                                                       \
            PROBE("cmpq $-1, %%rdx", seq);                                     \
        } else if (fsel == 1) {                                                \
            PROBE("xorl %%ecx, %%ecx\n\tcmpl $1, %%ecx", seq);                 \
        } else {                                                               \
            PROBE("movl $0x7fffffff, %%ecx\n\taddl $1, %%ecx", seq);           \
        }                                                                      \
        o->rax = ax;                                                           \
        o->rdx = dx;                                                           \
        o->fb = (unsigned char)(bcf | (bpf << 1) | (bzf << 2) | (bsf << 3)    \
                                | (bof << 4));                                 \
        o->fa = (unsigned char)(acf | (apf << 1) | (azf << 2) | (asf << 3)    \
                                | (aof << 4));                                 \
    }

DEF_PROBE(p_cwde, ".byte 0x98")              /* 98          cwde  ax -> eax  */
DEF_PROBE(p_cbw, ".byte 0x66,0x98")          /* 66 98       cbw   al -> ax   */
DEF_PROBE(p_cdqe, ".byte 0x48,0x98")         /* REX.W 98    cdqe  eax -> rax */
DEF_PROBE(p_cdqe_rw, ".byte 0x66,0x48,0x98") /* REX last: REX.W wins          */
DEF_PROBE(p_cbw_wr, ".byte 0x48,0x66,0x98")  /* 0x66 after REX: dead REX      */
DEF_PROBE(p_cdq, ".byte 0x99")               /* 99          cdq   eax -> edx */
DEF_PROBE(p_cwd, ".byte 0x66,0x99")          /* 66 99       cwd   ax -> dx   */
DEF_PROBE(p_cqo, ".byte 0x48,0x99")          /* REX.W 99    cqo   rax -> rdx */
DEF_PROBE(p_cqo_rw, ".byte 0x66,0x48,0x99")  /* REX last: REX.W wins          */
DEF_PROBE(p_cwd_wr, ".byte 0x48,0x66,0x99")  /* 0x66 after REX: dead REX      */

/* ---- seeds ---------------------------------------------------------------
 *
 * axs covers both ends of every width the family sign-extends: the 8-bit
 * (0x7f/0x80), 16-bit (0x7fff/0x8000/0xffff) and 32-bit (0x7fffffff/
 * 0x80000000) boundaries, each with nonzero upper bits so a wrong write width
 * cannot hide, plus 0 and all-ones.
 *
 * dxs gives rdx a nonzero upper 48 bits, a zero upper half and all-ones, so
 * the 16-bit forms (which must preserve the upper 48) and the 32-bit ones
 * (which must clear the upper 32) are told apart.
 */
static const unsigned long axs[13] = {
    0x0000000000000000UL, 0x000000000000007fUL, 0x0000000000000080UL,
    0x1122334455667780UL, 0x1122334455667fffUL, 0x1122334455668000UL,
    0x112233445566ffffUL, 0x000000007fffffffUL, 0x0000000080000000UL,
    0x112233447fffffffUL, 0x1122334480000000UL, 0xffffffff80000000UL,
    0xffffffffffffffffUL,
};

static const unsigned long dxs[3] = {
    0x123456789abcdef0UL,
    0x0000000000000000UL,
    0xffffffffffffffffUL,
};

static const char *const ax_names[13] = {
    "ax=0", "ax=7f", "ax=80", "ax=7780", "ax=7fff", "ax=8000", "ax=ffff",
    "eax=7fffffff", "eax=80000000", "eax=7fffffff/hi", "eax=80000000/hi",
    "eax=80000000/hi2", "all-ones",
};

static const char *const dx_names[3] = {"dx=tx", "dx=0", "dx=-1"};

/* ---- driver ------------------------------------------------------------- */

int _start(void)
{
    struct probe p;
    unsigned int i = 0;
    unsigned int j = 0;
    unsigned long flagdiff = 0;

    /* The 0x98 family: only rax may change; rdx is loaded and must come back
     * untouched, which the record shows byte for byte. */
    while (i < 13) {
        int fsel = (int)(i % 3);
        p_cwde(&p, axs[i], dxs[0], fsel);
        orec(ax_names[i], &p, fsel);
        flagdiff = flagdiff + (p.fb != p.fa);
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        int fsel = (int)((i + 1) % 3);
        p_cbw(&p, axs[i], dxs[0], fsel);
        orec(ax_names[i], &p, fsel);
        flagdiff = flagdiff + (p.fb != p.fa);
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        int fsel = (int)((i + 2) % 3);
        p_cdqe(&p, axs[i], dxs[0], fsel);
        orec(ax_names[i], &p, fsel);
        flagdiff = flagdiff + (p.fb != p.fa);
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        int fsel = (int)(i % 3);
        p_cdqe_rw(&p, axs[i], dxs[0], fsel);
        orec(ax_names[i], &p, fsel);
        flagdiff = flagdiff + (p.fb != p.fa);
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        int fsel = (int)((i + 1) % 3);
        p_cbw_wr(&p, axs[i], dxs[0], fsel);
        orec(ax_names[i], &p, fsel);
        flagdiff = flagdiff + (p.fb != p.fa);
        i = i + 1;
    }

    /* The 0x99 family: rax is the source, rdx is both the destination and the
     * upper-half witness, so every form runs over all three rdx seeds. */
    i = 0;
    while (i < 13) {
        j = 0;
        while (j < 3) {
            int fsel = (int)((i + j) % 3);
            p_cdq(&p, axs[i], dxs[j], fsel);
            orec(dx_names[j], &p, fsel);
            flagdiff = flagdiff + (p.fb != p.fa);
            j = j + 1;
        }
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        j = 0;
        while (j < 3) {
            int fsel = (int)((i + j + 1) % 3);
            p_cwd(&p, axs[i], dxs[j], fsel);
            orec(dx_names[j], &p, fsel);
            flagdiff = flagdiff + (p.fb != p.fa);
            j = j + 1;
        }
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        j = 0;
        while (j < 3) {
            int fsel = (int)((i + j + 2) % 3);
            p_cqo(&p, axs[i], dxs[j], fsel);
            orec(dx_names[j], &p, fsel);
            flagdiff = flagdiff + (p.fb != p.fa);
            j = j + 1;
        }
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        j = 0;
        while (j < 3) {
            int fsel = (int)((i + j) % 3);
            p_cqo_rw(&p, axs[i], dxs[j], fsel);
            orec(dx_names[j], &p, fsel);
            flagdiff = flagdiff + (p.fb != p.fa);
            j = j + 1;
        }
        i = i + 1;
    }
    i = 0;
    while (i < 13) {
        j = 0;
        while (j < 3) {
            int fsel = (int)((i + j + 1) % 3);
            p_cwd_wr(&p, axs[i], dxs[j], fsel);
            orec(dx_names[j], &p, fsel);
            flagdiff = flagdiff + (p.fb != p.fa);
            j = j + 1;
        }
        i = i + 1;
    }

    /* The native self-check: no form above may change a modelled flag, so
     * flagdiff is 0 on hardware and the lifted run must print the same line. */
    ostr("flagdiff:");
    ohex2((unsigned char)flagdiff);
    ostr("\n");
    oflush();

    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(chk & 0xffUL))
                      : "rcx", "r11", "memory");
    return 0;
}
