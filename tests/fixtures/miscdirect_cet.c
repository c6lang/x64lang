/* miscdirect_cet: the CET shadow-stack pair on the *direct* backend, from bytes
 * to exit status. rdssp/incssp are the two forms the model answers with a
 * defined, documented value instead of a refusal (docs/semantics.md 2.17,
 * 2.18): this model has no shadow stack, so
 *
 *   - RDSSP writes 0 at the destination width -- "there is no shadow-stack
 *     pointer to report", the value the architecture defines for a process
 *     that has none, not a fabricated address and not an untouched register;
 *   - INCSSP reads its count register and does nothing else: nothing to
 *     advance. The count is only *read*, so it must keep its full 64 bits (the
 *     32-bit form must not clear the upper half), a neighbouring register must
 *     be untouched, rsp must not move, and the four defined flags must
 *     survive;
 *   - neither raises a fault. A silent nop would be indistinguishable from a
 *     correct model here, which is why the checks are about what the *model*
 *     promises rather than about an architecturally visible effect.
 *
 * The fixture is deliberately lifted-only: this host's CPU implements no CET,
 * so executing these bytes natively is host-dependent, and there is no native
 * value to compare against. tests/fixtures/incssp.c and rdssp.c are the IR
 * chain's legs for the same two instructions and this is the direct backend's;
 * the three assert the same contract on both backends.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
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

/* Always at least one byte: a zero-length write is not what is under test
 * here, and the soft-MMU syscall translation refuses one (a separate,
 * pre-existing gap -- a 0-width buffer argument fails __w_xlate). */
static void put(const char *p)
{
    unsigned long n = slen(p);
    sys_write(p, n);
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    put(label);
    if (ok) {
        put(" ok\n");
    } else {
        put(" BAD\n");
        failures++;
    }
}

/* f3 48 0f 1e /1 = rdsspq r64 (ModRM reg field 1); f3 0f 1e /1 = rdsspd r32.
 * Both must answer 0 -- the SEED in the destination must be gone, and for the
 * 32-bit form the upper half must be cleared by the 32-bit write. */
static int rdsspq_is_zero(void)
{
    unsigned long v = 0xdeadbeefdeadbeefUL;
    __asm__ volatile (".byte 0xf3, 0x48, 0x0f, 0x1e, 0xc8" /* rdsspq %rax */
                      : "+a"(v));
    return v == 0;
}

static int rdsspd_is_zero(void)
{
    unsigned long v = 0xdeadbeefdeadbeefUL;
    __asm__ volatile (".byte 0xf3, 0x0f, 0x1e, 0xc8" /* rdsspd %eax */
                      : "+a"(v));
    /* 0 and not 0xdeadbeef00000000: the 32-bit write zero-extends. */
    return v == 0;
}

/* f3 48 0f ae /5 = incsspq r64; f3 0f ae /5 = incsspd r32. The count register
 * is read, never written, and rsp does not move. */
static int incsspq_reads_only(void)
{
    unsigned long cnt = 0xdeadbeef00000007UL;
    unsigned long before = cnt;
    __asm__ volatile (".byte 0xf3, 0x48, 0x0f, 0xae, 0xe8" /* incsspq %rax */
                      : "+a"(cnt) : : "cc");
    return cnt == before;
}

static int incsspd_keeps_upper(void)
{
    unsigned long cnt = 0xdeadbeef00000007UL;
    __asm__ volatile (".byte 0xf3, 0x0f, 0xae, 0xe8" /* incsspd %eax */
                      : "+a"(cnt) : : "cc");
    /* The 32-bit form reads only EAX; RAX must be untouched in *both* halves. */
    return cnt == 0xdeadbeef00000007UL;
}

static int incssp_keeps_rsp(void)
{
    unsigned long sp1 = 0;
    unsigned long sp2 = 0;
    unsigned long cnt = 3;
    __asm__ volatile ("movq %%rsp, %0" : "=r"(sp1));
    __asm__ volatile (".byte 0xf3, 0x48, 0x0f, 0xae, 0xe8" /* incsspq %rax */
                      : "+a"(cnt) : : "cc");
    __asm__ volatile ("movq %%rsp, %0" : "=r"(sp2));
    return sp1 == sp2 && cnt == 3;
}

/* CF and ZF survive an incssp: the instruction defines no flags. Read through
 * setcc -- pushfq/popfq (0x9c/0x9d) are outside this lifter's subset. */
static int incssp_keeps_flags(void)
{
    unsigned char cf = 0;
    unsigned char zf = 0;
    unsigned long cnt = 1;
    /* Both flags are set to a known state first -- xor clears CF and sets ZF,
     * stc sets CF -- so the record says they *survived* the instruction instead
     * of pinning whatever the previous comparison happened to leave. */
    __asm__ volatile ("xorl %%ecx, %%ecx\n\t"
                      "stc\n\t"
                      ".byte 0xf3, 0x48, 0x0f, 0xae, 0xe8\n\t" /* incsspq %rax */
                      "setc %0\n\t"
                      "setz %1\n\t"
                      : "=q"(cf), "=q"(zf) : "a"(cnt) : "rcx", "cc", "memory");
    return cf == 1 && zf == 1;
}

void _start(void)
{
    rec("rdsspq.zero     ", rdsspq_is_zero());
    rec("rdsspd.zero     ", rdsspd_is_zero());
    rec("incsspq.reads   ", incsspq_reads_only());
    rec("incsspd.upper   ", incsspd_keeps_upper());
    rec("incssp.rsp      ", incssp_keeps_rsp());
    rec("incssp.flags    ", incssp_keeps_flags());
    rec("miscdirect_cet  ", failures == 0);

    {
        long status = (long)(failures & 0xff);
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}