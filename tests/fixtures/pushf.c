/* pushf: `9c` pushf / `9d` popf, the RFLAGS image on and off the stack.
 *
 * Every record is a 16-hex-digit value the native CPU and the lifted program
 * both have to produce, so nothing here is expected text the front end wrote.
 * Every record is deterministic: the flag state each probe starts from is
 * established inside the same asm block, so a change in gcc's code generation
 * between two calls cannot move a record.
 *
 * What the records pin:
 *
 *   quiet / bit1   the image after `cld; xor %eax,%eax` -- CF=0, PF=1, ZF=1,
 *                  SF=0, DF=0, OF=0, so the six modelled bits are 0x046 and
 *                  bit 1 must be 1 on top of them. Bit 1 is architecturally
 *                  pinned to 1 and is *not* clearable: `popf` with bit 1 clear
 *                  leaves it set (bit1_not_clear / bit1_after_pop). A lifter
 *                  that pushed the flag word raw would print 0x046 instead of
 *                  0x047 and this record would differ.
 *   lazy_*         the image taken *immediately* after an ALU operation, with
 *                  the push in the same asm block so no setcc and no second
 *                  operation can land between them. That is the case where the
 *                  model's flags are still pending: pushf has to materialise
 *                  CF/ZF/SF/OF/PF into real values, not push a stale word.
 *                  add/cmp/sub/shl/stc cover every flag kind the model has.
 *   pushf*_delta   the four pushf spellings and the two popf ones, each with
 *                  the RSP delta the CPU actually produces: 66 9c = 2,
 *                  48 9c = 8, 66 48 9c = 8 (REX.W is last, so it wins),
 *                  48 66 9c = 2 (a REX before a legacy prefix is dead).
 *   pushfw_slot    the 16-bit slot itself, with a known flag state.
 *   rt_xor_*       pushf, toggle bits of the image *in place on the stack*,
 *                  popf, then read the six modelled flags back with setcc. The
 *                  state pushf saw is 0x046, so the record is
 *                  (0x046 ^ pattern | 2) & AGREE: a round trip through the
 *                  stack, with the stack contents edited in between.
 *   rt_set_*       the same with an absolute image stored over the pushed one,
 *                  so the record is exactly (pattern | 2) & AGREE.
 *   rtw_*          the 16-bit popfw form of the same round trip.
 *   df_rt          the one modelled flag with no setcc: std, pushf, cld, popf,
 *                  then read DF back through pushf. A popf whose mask forgets
 *                  DF prints 0x046 here instead of 0x446.
 *   setcc_*        a fixed image popped and read the other way, through setcc,
 *                  so the bits branches and cmovs consume are proven to be the
 *                  ones popf wrote.
 *   rsp_restored   1 when every scratch-stack probe put RSP back.
 *
 * What the records deliberately do NOT compare: AF, IF, TF, IOPL, NT, AC and
 * ID. Hardware writes several of them (AF, TF, NT and AC are writable by popf
 * at CPL 3; IF and IOPL are not) and this model has no state for any of them,
 * so the mask below drops them instead of pretending to agree. The model's own
 * contract -- those bits read 0 and the write is silently ignored, never a
 * trap -- is pinned separately by tests/fixtures/pushf_model.c.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* Everything that must agree: the six modelled flags (CF|PF|ZF|SF|DF|OF =
 * 0xCC5), bit 1 (which hardware pins to 1), the reserved bits 3/5/15 and every
 * bit above 21 -- those are 0 on the CPU and 0 in the model. The dropped bits
 * are AF(4), TF(8), IF(9), IOPL(12,13), NT(14), RF(16), VM(17), AC(18),
 * VIF(19), VIP(20), ID(21). */
#define AGREE 0xffffffffffc08cefUL
/* The six modelled flags: what popf is allowed to write back. */
#define MODELLED 0xcc5UL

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

/* Read the six modelled flags with setcc and pack them into the real RFLAGS
 * bit positions, so a packed record is directly comparable with an image
 * record. Every setcc runs before the first shift: `shl` would clobber the
 * flags this is trying to read. */
#define READBACK \
    "setc %%al\n\t" \
    "setz %%r8b\n\t" \
    "sets %%r9b\n\t" \
    "seto %%r10b\n\t" \
    "setp %%r11b\n\t" \
    "pushfq\n\t" \
    "popq %%rcx\n\t" \
    "movzbl %%r8b, %%r8d\n\t" \
    "shll $6, %%r8d\n\t" \
    "orl %%r8d, %%eax\n\t" \
    "movzbl %%r9b, %%r9d\n\t" \
    "shll $7, %%r9d\n\t" \
    "orl %%r9d, %%eax\n\t" \
    "movzbl %%r10b, %%r10d\n\t" \
    "shll $11, %%r10d\n\t" \
    "orl %%r10d, %%eax\n\t" \
    "movzbl %%r11b, %%r11d\n\t" \
    "shll $2, %%r11d\n\t" \
    "orl %%r11d, %%eax\n\t" \
    "andl $1024, %%ecx\n\t" \
    "orl %%ecx, %%eax\n\t" \
    "movq %%rax, %0\n\t" \
    "cld"

#define RB_CLOBBER "rax", "rcx", "r8", "r9", "r10", "r11", "cc", "memory"

static unsigned long g_stk[16] __attribute__((aligned(16), used));
static unsigned long g_save_rsp __attribute__((used));
static unsigned long g_before __attribute__((used));
static unsigned long g_after __attribute__((used));
static unsigned long g_payload __attribute__((used));
static unsigned long g_main_rsp __attribute__((used));

/* --- the image in a quiet state, and bit 1 ------------------------------- */

static unsigned long img_base(void)
{
    unsigned long v;
    __asm__ volatile ("cld\n\txorl %%eax, %%eax\n\tpushfq\n\tpopq %0"
                      : "=r"(v) : : "rax", "cc", "memory");
    return v;
}

/* Bit 1 cannot be cleared: pop a word with bit 1 clear, push it back. */
static unsigned long img_after_clear_bit1(void)
{
    unsigned long v;
    __asm__ volatile ("cld\n\t"
                      "xorl %%eax, %%eax\n\t"
                      "pushfq\n\t"
                      "popq %%rax\n\t"
                      "andq $-3, %%rax\n\t"   /* clear bit 1 */
                      "pushq %%rax\n\t"
                      "popfq\n\t"
                      "pushfq\n\t"
                      "popq %0"
                      : "=r"(v) : : "rax", "cc", "memory");
    return v;
}

/* --- lazy flags: the push in the same block as the operation ------------- */

#define LAZY(name, body)                                                    \
static unsigned long name(void)                                             \
{                                                                           \
    unsigned long v;                                                        \
    __asm__ volatile ("cld\n\t" body "\n\tpushfq\n\tpopq %0"                \
                      : "=r"(v) : : "rax", "rcx", "cc", "memory");          \
    return v;                                                               \
}

LAZY(img_add11,  "movq $1, %%rax\n\tmovq $1, %%rcx\n\taddq %%rcx, %%rax")
LAZY(img_addneg, "movq $-1, %%rax\n\tmovq $1, %%rcx\n\taddq %%rcx, %%rax")
LAZY(img_cmpmin, "movq $-9223372036854775807, %%rax\n\tdecq %%rax\n\t"
                 "movq $-1, %%rcx\n\tcmpq %%rcx, %%rax")
LAZY(img_cmp00,  "xorq %%rax, %%rax\n\txorq %%rcx, %%rcx\n\tcmpq %%rcx, %%rax")
LAZY(img_sub53,  "movq $5, %%rax\n\tmovq $3, %%rcx\n\tsubq %%rcx, %%rax")
LAZY(img_shl1,   "movq $-9223372036854775808, %%rax\n\tshlq $1, %%rax")
LAZY(img_stc,    "xorl %%eax, %%eax\n\tstc")

/* --- the four pushf spellings and the two popf ones ---------------------- */

/* Each probe points RSP into the middle of the scratch array, establishes the
 * base flag state, executes the one spelling, and records the delta and (for
 * the pushes) the slot it wrote. */
#define PUSH_PROBE(name, bytes, slot)                                       \
static void name(void)                                                      \
{                                                                           \
    __asm__ volatile (                                                      \
        "movq %%rsp, g_save_rsp(%%rip)\n\t"                                 \
        "leaq g_stk+64(%%rip), %%rsp\n\t"                                   \
        "cld\n\t"                                                           \
        "xorl %%eax, %%eax\n\t"     /* CF=0 PF=1 ZF=1 SF=0 OF=0 */          \
        "stc\n\t"                   /* and CF=1, for a 0x047 image */       \
        "movq %%rsp, g_before(%%rip)\n\t"                                   \
        bytes "\n\t"                                                        \
        "movq %%rsp, g_after(%%rip)\n\t"                                    \
        slot "\n\t"                                                         \
        "movq g_save_rsp(%%rip), %%rsp\n\t"                                 \
        ::: "rax", "cc", "memory");                                         \
}

PUSH_PROBE(p_pushfw,      ".byte 0x66, 0x9c",
           "movzwq (%%rsp), %%rax\n\tmovq %%rax, g_payload(%%rip)")
PUSH_PROBE(p_pushfq_rexw, ".byte 0x48, 0x9c",
           "movq (%%rsp), %%rax\n\tmovq %%rax, g_payload(%%rip)")
PUSH_PROBE(p_pushfw_rexw, ".byte 0x66, 0x48, 0x9c",
           "movq (%%rsp), %%rax\n\tmovq %%rax, g_payload(%%rip)")
PUSH_PROBE(p_pushf_rexw66, ".byte 0x48, 0x66, 0x9c",
           "movq (%%rsp), %%rax\n\tmovq %%rax, g_payload(%%rip)")
PUSH_PROBE(p_popfw,       ".byte 0x66, 0x9d",
           "movq $0, g_payload(%%rip)")
PUSH_PROBE(p_popfq_rexw,  ".byte 0x48, 0x9d",
           "movq $0, g_payload(%%rip)")

/* --- the round trip ------------------------------------------------------ */

/* pushf, toggle bits of the image in place on the stack, popf, read back. */
static unsigned long rt_xor(unsigned long pattern)
{
    unsigned long out;
    __asm__ volatile ("cld\n\t"
                      "xorl %%eax, %%eax\n\t"
                      "pushfq\n\t"
                      "xorq %1, (%%rsp)\n\t"
                      "popfq\n\t" READBACK
                      : "=m"(out) : "r"(pattern) : RB_CLOBBER);
    return out;
}

/* pushf, store an absolute image over the pushed one, popf, read back. */
static unsigned long rt_set(unsigned long pattern)
{
    unsigned long out;
    __asm__ volatile ("cld\n\t"
                      "xorl %%eax, %%eax\n\t"
                      "pushfq\n\t"
                      "movq %1, (%%rsp)\n\t"
                      "popfq\n\t" READBACK
                      : "=m"(out) : "r"(pattern) : RB_CLOBBER);
    return out;
}

/* The 16-bit form: popfw reads two bytes, so the image is stored as a word and
 * RSP moves by 2. */
static unsigned long rtw_set(unsigned long pattern)
{
    unsigned long out;
    __asm__ volatile ("cld\n\t"
                      "xorl %%eax, %%eax\n\t"
                      "movq %%rsp, g_save_rsp(%%rip)\n\t"
                      "leaq g_stk+64(%%rip), %%rsp\n\t"
                      "movq %1, (%%rsp)\n\t"
                      ".byte 0x66, 0x9d\n\t"       /* popfw */
                      "movq g_save_rsp(%%rip), %%rsp\n\t"
                      READBACK
                      : "=m"(out) : "r"(pattern) : RB_CLOBBER);
    return out;
}

/* std; pushf; cld; popf: DF has to come back through the stack image. */
static unsigned long df_rt(void)
{
    unsigned long v;
    __asm__ volatile ("std\n\t"
                      "pushfq\n\t"
                      "cld\n\t"
                      "popfq\n\t"
                      "pushfq\n\t"
                      "popq %0\n\t"
                      "cld"
                      : "=r"(v) : : "cc", "memory");
    return v;
}

/* A fixed image popped and read the other way, through setcc. */
static unsigned long popfq_then_setcc(unsigned long image)
{
    unsigned long out;
    __asm__ volatile ("cld\n\t"
                      "xorl %%eax, %%eax\n\t"
                      "pushq %1\n\t"
                      "popfq\n\t" READBACK
                      : "=m"(out) : "r"(image) : RB_CLOBBER);
    return out;
}

static void record_image(const char *tag, long len, unsigned long v)
{
    write_all(tag, len);
    put_hex(v & AGREE);
}

#define IMG(tag, fn) record_image((tag), (long)(sizeof(tag) - 1), (fn)())

int _start(void)
{
    unsigned long quiet;
    unsigned long cleared;
    unsigned long now;

    __asm__ volatile ("movq %%rsp, %0" : "=m"(g_main_rsp));

    quiet = img_base();
    cleared = img_after_clear_bit1();
    IMG("quiet           ", img_base);
    write_all("bit1            ", 16);
    put_hex((quiet >> 1) & 1UL);
    IMG("bit1_not_clear  ", img_after_clear_bit1);
    write_all("bit1_after_pop  ", 16);
    put_hex((cleared >> 1) & 1UL);

    /* lazy flags: each image is taken in the same block as its operation */
    IMG("lazy_add11      ", img_add11);
    IMG("lazy_addneg     ", img_addneg);
    IMG("lazy_cmpmin     ", img_cmpmin);
    IMG("lazy_cmp00      ", img_cmp00);
    IMG("lazy_sub53      ", img_sub53);
    IMG("lazy_shl1       ", img_shl1);
    IMG("lazy_stc        ", img_stc);

    /* the spellings and their stack deltas */
    p_pushfw();
    REPORT("pushfw_slot     ", g_payload & 0x0cefUL);
    REPORT("pushfw_delta    ", g_before - g_after);
    p_pushfq_rexw();
    REPORT("pushfq_delta    ", g_before - g_after);
    p_pushfw_rexw();
    REPORT("pushfw_rexw_dlta", g_before - g_after);
    p_pushf_rexw66();
    REPORT("pushf_rexw66    ", g_before - g_after);
    p_popfw();
    REPORT("popfw_delta     ", g_after - g_before);
    p_popfq_rexw();
    REPORT("popfq_delta     ", g_after - g_before);

    /* the round trip through the stack: every modelled bit has to survive */
    REPORT("df_rt           ", df_rt() & AGREE);
    REPORT("rt_xor_cf       ", rt_xor(0x0001) & AGREE);
    REPORT("rt_xor_zf       ", rt_xor(0x0040) & AGREE);
    REPORT("rt_xor_sf       ", rt_xor(0x0080) & AGREE);
    REPORT("rt_xor_df       ", rt_xor(0x0400) & AGREE);
    REPORT("rt_xor_of       ", rt_xor(0x0800) & AGREE);
    REPORT("rt_xor_all      ", rt_xor(0x0cc5) & AGREE);
    REPORT("rt_set_none     ", rt_set(0x0002) & AGREE);
    REPORT("rt_set_cf       ", rt_set(0x0003) & AGREE);
    REPORT("rt_set_zf       ", rt_set(0x0042) & AGREE);
    REPORT("rt_set_sf       ", rt_set(0x0082) & AGREE);
    REPORT("rt_set_df       ", rt_set(0x0402) & AGREE);
    REPORT("rt_set_of       ", rt_set(0x0802) & AGREE);
    REPORT("rt_set_pf       ", rt_set(0x0006) & AGREE);
    REPORT("rt_set_all      ", rt_set(0x0cc7) & AGREE);
    REPORT("rtw_set_none    ", rtw_set(0x0002) & AGREE);
    REPORT("rtw_set_cf      ", rtw_set(0x0003) & AGREE);
    REPORT("rtw_set_df      ", rtw_set(0x0402) & AGREE);
    REPORT("rtw_set_all     ", rtw_set(0x0cc7) & AGREE);

    /* the same round trip read through setcc, which is what branches consume */
    REPORT("setcc_none      ", popfq_then_setcc(0x0002) & MODELLED);
    REPORT("setcc_all       ", popfq_then_setcc(0x0cc7) & MODELLED);
    REPORT("setcc_cf        ", popfq_then_setcc(0x0003) & MODELLED);
    REPORT("setcc_zf        ", popfq_then_setcc(0x0042) & MODELLED);
    REPORT("setcc_sf        ", popfq_then_setcc(0x0082) & MODELLED);
    REPORT("setcc_of        ", popfq_then_setcc(0x0802) & MODELLED);
    REPORT("setcc_pf        ", popfq_then_setcc(0x0006) & MODELLED);

    /* every scratch-stack probe put RSP back: 1 on both sides, 0 otherwise */
    __asm__ volatile ("movq %%rsp, %0" : "=m"(now));
    REPORT("rsp_restored    ", now == g_main_rsp ? 1UL : 0UL);

    /* The status is fixed on purpose: the values above are what the test
     * compares, through stdout. */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
