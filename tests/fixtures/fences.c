/* SPDX-License-Identifier: MIT */
/* fences.c — 0f ae /5,/6,/7: lfence, mfence and sfence on the 0f ae row.
 *
 * The decoder used to treat the whole 0f ae group as one unimplemented CPU
 * feature, so the reachable lift of uya-agent skipped
 * __memmove_sse2_unaligned_erms at its opening sfence and selecting that IFUNC
 * implementation was a reason-4 trap. This fixture executes the exact bytes
 * the lift must now claim, and requires the native run, the lifted native run
 * and the lifted wasm32 run to produce byte-for-byte the same stdout and exit
 * status.
 *
 * Each record runs one fixed sequence in a single inline-asm block:
 *
 *     movl $0x11223344, %eax        a known value in a register
 *     movl $0x88776655, %ebx        a second known value
 *     movl $0x89abcdef, shared(%rip)   a store *before* the fence
 *     cmpl %ebx, %eax               a known flag state (CF=1, ZF=0, SF=1,
 *                                   OF=1, PF=0 for this subtraction)
 *     <the fence>                   0f ae e8/f0/f8, its non-canonical r/m
 *                                  variants e9/f1/f9, and REX.B forms
 *     seto/setc/sete/sets/setp      the flags *after* the fence
 *
 * and then prints the two register values, the memory word reloaded after the
 * fence, and the five flags. The fence must leave every register, every flag
 * and the stored word untouched; a backend that mis-decodes it as another
 * 0f ae member, drops the registers or reorders the store past the load
 * changes stdout. The exit status is fixed at 42.
 *
 * The r/m=1 and REX.B forms are architectural, not padding: probed on the
 * host, `0f ae e9/f1/f9` and `41 0f ae e8/f0/f8` all execute as the same three
 * fences (ModRM.r/m and REB.B/W are ignored for this row; 0x66 is #UD and is
 * pinned by the decoder's unit test instead).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static char obuf[512];
static unsigned int olen = 0;

/* The store/load target. volatile so the reload after the fence is a real
 * memory access and cannot be folded with the store. */
static volatile unsigned int shared;

static void oflush(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(obuf), "d"((long)olen)
                      : "rcx", "r11", "memory");
    olen = 0;
}

static void oputc(unsigned int c)
{
    obuf[olen] = (char)c;
    olen = olen + 1;
}

static void ohex(unsigned long v)
{
    int i = 60;
    while (i >= 0) {
        unsigned long d = (v >> i) & 15UL;
        oputc((unsigned int)(d < 10 ? '0' + d : 'a' + d - 10));
        i = i - 4;
    }
}

static void ostr(const char *s)
{
    while (*s != 0) {
        oputc((unsigned int)*s);
        s = s + 1;
    }
}

/* tag:v1 v2 v3 v4 -- four 16-digit hex fields and a newline, flushed. */
static void orec(const char *tag, unsigned long v1, unsigned long v2,
                 unsigned long v3, unsigned long v4)
{
    ostr(tag);
    oputc(':');
    ohex(v1);
    oputc(' ');
    ohex(v2);
    oputc(' ');
    ohex(v3);
    oputc(' ');
    ohex(v4);
    oputc('\n');
    oflush();
}

/* One probe: known registers, known flags and a store, then the fence, then
 * the flags/register/memory state the guest can observe. The store is issued
 * before the fence and the reload after it, so the record also pins that the
 * fence does not disturb the memory order of a single-threaded run. */
#define PROBE(fn, tag, bytes)                                                \
    static void probe_##fn(void)                                             \
    {                                                                        \
        unsigned char o, cf, zf, sf, pf;                                     \
        unsigned long a = 0;                                                 \
        unsigned long b = 0;                                                 \
        __asm__ volatile (                                                   \
            "movl $0x11223344, %%eax\n\t"                                    \
            "movl $0x88776655, %%ebx\n\t"                                    \
            "movl $0x89abcdef, shared(%%rip)\n\t"                            \
            "cmpl %%ebx, %%eax\n\t"                                          \
            bytes "\n\t"                                                     \
            "seto %0\n\t"                                                    \
            "setc %1\n\t"                                                    \
            "sete %2\n\t"                                                    \
            "sets %3\n\t"                                                    \
            "setp %4\n\t"                                                    \
            : "=r"(o), "=r"(cf), "=r"(zf), "=r"(sf), "=r"(pf),               \
              "=a"(a), "=b"(b)                                               \
            :                                                                \
            : "cc", "memory");                                               \
        orec(tag, a, b, (unsigned long)shared,                               \
             (unsigned long)(((unsigned int)o << 0) | ((unsigned int)cf << 1) \
                             | ((unsigned int)zf << 2)                       \
                             | ((unsigned int)sf << 3)                       \
                             | ((unsigned int)pf << 4)));                    \
    }

/* The three canonical encodings. */
PROBE(lfence, "lfence", ".byte 0x0f,0xae,0xe8")
PROBE(mfence, "mfence", ".byte 0x0f,0xae,0xf0")
PROBE(sfence, "sfence", ".byte 0x0f,0xae,0xf8")
/* ModRM.r/m is ignored by hardware on the fence row. */
PROBE(lfence_rm1, "lfence-rm1", ".byte 0x0f,0xae,0xe9")
PROBE(mfence_rm1, "mfence-rm1", ".byte 0x0f,0xae,0xf1")
PROBE(sfence_rm1, "sfence-rm1", ".byte 0x0f,0xae,0xf9")
/* REX.B is ignored too (it extends an r/m field the fence does not use). */
PROBE(lfence_rexb, "lfence-rexb", ".byte 0x41,0x0f,0xae,0xe8")
PROBE(mfence_rexb, "mfence-rexb", ".byte 0x41,0x0f,0xae,0xf0")
PROBE(sfence_rexb, "sfence-rexb", ".byte 0x41,0x0f,0xae,0xf8")

int _start(void)
{
    probe_lfence();
    probe_mfence();
    probe_sfence();
    probe_lfence_rm1();
    probe_mfence_rm1();
    probe_sfence_rm1();
    probe_lfence_rexb();
    probe_mfence_rexb();
    probe_sfence_rexb();
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
