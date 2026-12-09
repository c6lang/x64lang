/* s6p_fpucw: fldcw and fldenv force bit 6 of the x87 control word.
 *
 * docs/x64lang-direct-d3-plan.md 9f.10. The architecture hardwires bit 6 of the
 * control word to 1 on every control-word load: `fldcw 0x0000` reads back
 * 0x0040 through fnstcw, `fldcw 0xffff` reads back 0x1f7f (reserved bits 7 and
 * 13..15 read back 0). The IR model (x64.lower.x87's x87_fldcw/x87_fldenv) and
 * the direct backend's fxrstor already stored `(v & 0x1f3f) | 0x0040`; the
 * direct backend's fldcw and fldenv stored `v & 0x1f3f`, so a program that
 * loaded 0x0000 or 0x003f saw 0x0000 or 0x003f back where the hardware answers
 * 0x0040 or 0x007f.
 *
 * Native and lifted agree byte for byte here, so this is a differential leg:
 * the native stdout is the oracle and the direct module must print the same
 * records. The records are:
 *
 *   start    fninit leaves 0x037f (the read-back path itself is sane)
 *   fldcw    in:got for seven control words, fldcw then fnstcw
 *   fldenv   in:got for four control words, a 28-byte environment whose cw@0 is
 *            the word and everything else is zero, then fldenv and fnstcw
 *   stenv    fldcw 0x0000, fnstenv: the cw word the environment image carries
 *            (the store path, not changed by the fix, must still read 0x0040)
 *   fstcw    the waiting spelling of the same read-back
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit  60

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned char ebuf[28];

static void hex4(char *p, unsigned long v)
{
    int i = 0;
    while (i < 4) {
        unsigned long d = (v >> (12 - 4 * i)) & 15UL;
        p[i] = (char)(d < 10UL ? '0' + d : 'a' + (d - 10UL));
        i = i + 1;
    }
}

/* tag:in:got\n */
static void rec(const char *tag, unsigned long in, unsigned long got)
{
    char line[48];
    int n = 0;
    while (*tag != 0) {
        line[n] = *tag;
        n = n + 1;
        tag = tag + 1;
    }
    line[n] = ':';
    hex4(line + n + 1, in);
    line[n + 5] = ':';
    hex4(line + n + 6, got);
    line[n + 10] = '\n';
    syscall3(SYS_write, 1L, (long)line, (long)(n + 11));
}

static void clear_env(void)
{
    int i = 0;
    while (i < 28) {
        ebuf[i] = 0;
        i = i + 1;
    }
}

int _start(void)
{
    static const unsigned short cws[7] = {0x0000U, 0x0040U, 0x0080U, 0x003fU,
                                          0x0c00U, 0xffffU, 0x037fU};
    static const unsigned short ens[4] = {0x0000U, 0xffffU, 0x003fU, 0x0b7fU};
    int i = 0;

    {
        unsigned short got = 0;
        __asm__ volatile ("fninit\n\tfnstcw %0" : "=m"(got) : : "memory");
        rec("start", 0x037fUL, (unsigned long)got);
    }

    while (i < 7) {
        unsigned short got = 0;
        unsigned short in = cws[i];
        __asm__ volatile ("fninit\n\tfldcw %1\n\tfnstcw %0"
                          : "=m"(got) : "m"(in) : "memory");
        rec("fldcw", (unsigned long)in, (unsigned long)got);
        i = i + 1;
    }

    i = 0;
    while (i < 4) {
        unsigned short got = 0;
        unsigned short in = ens[i];
        clear_env();
        ebuf[0] = (unsigned char)(in & 0xffU);
        ebuf[1] = (unsigned char)(in >> 8);
        __asm__ volatile ("fninit\n\tfldenv %1\n\tfnstcw %0"
                          : "=m"(got) : "m"(ebuf) : "memory");
        rec("fldenv", (unsigned long)in, (unsigned long)got);
        i = i + 1;
    }

    {
        unsigned short in = 0x0000U;
        __asm__ volatile ("fninit\n\tfldcw %0\n\tfnstenv %1"
                          : : "m"(in), "m"(ebuf) : "memory");
        rec("stenv", 0x0000UL,
            (unsigned long)(ebuf[0] | (ebuf[1] << 8)));
    }

    {
        unsigned short got = 0;
        unsigned short in = 0x0000U;
        __asm__ volatile ("fninit\n\tfldcw %1\n\tfstcw %0"
                          : "=m"(got) : "m"(in) : "memory");
        rec("fstcw", (unsigned long)in, (unsigned long)got);
    }

    __asm__ volatile ("fninit" : : : "memory");
    syscall3(SYS_exit, 0L, 0L, 0L);
    return 0;
}
