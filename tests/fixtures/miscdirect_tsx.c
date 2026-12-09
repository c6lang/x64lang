/* miscdirect_tsx: xend and xtest on the *direct* backend, from bytes to exit
 * status. These are the two RTM forms whose ISA answer needs transactional
 * state the model does not have, so the direct backend refuses them *by
 * behaving as the architecture does when there is no transaction*: a #UD,
 * which the model reports as the reason-3 trap -- the same body `ud2` gets, so
 * a guest that reaches one stops instead of continuing as if it had committed.
 *
 * That is the honest choice, and it is also why this fixture cannot be a
 * native-vs-direct one: on this host (RTM present, /proc/cpuinfo `rtm`) the
 * native xend commits and the native xtest asks the real transaction state,
 * while the model has neither. The fixture therefore asserts the model and
 * reports through the trap:
 *
 *   - it prints one line first, so a run that dies at the instruction is
 *     distinguishable from one that never got there;
 *   - TSX_XTEST selects 0f 01 d6 (xtest) instead of 0f 01 d5 (xend); both are
 *     the same trap, and both are built so one dropped case is caught;
 *   - reaching the instruction must end the process through @__x64_trap with
 *     reason 3 and exit status 132, and the "SURVIVED" line after it must
 *     never be printed. tests/run.sh checks all three.
 *
 * xabort's defined-outside-a-transaction no-op is the one TSX form that *is*
 * comparable natively and is in tests/fixtures/miscdirect.c; xbegin's
 * deterministic abort is pinned by tests/fixtures/xbegin.c (also on the direct
 * backend, since this slice).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none [-DTSX_XTEST]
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

static void put(const char *p)
{
    sys_write(p, slen(p));
}

void _start(void)
{
#ifdef TSX_XTEST
    put("xtest next\n");
    __asm__ volatile (".byte 0x0f, 0x01, 0xd6" ::: "memory"); /* xtest */
    put("xtest SURVIVED\n");
#else
    put("xend next\n");
    __asm__ volatile (".byte 0x0f, 0x01, 0xd5" ::: "memory");  /* xend */
    put("xend SURVIVED\n");
#endif
    /* Reached only if the model ignored the instruction: exit 0 would make a
     * silent no-op look like a pass, so this path exits 1. */
    {
        long status = 1;
        __asm__ volatile ("syscall"
                          :
                          : "a"((long)SYS_exit), "D"(status)
                          : "rcx", "r11", "memory");
        __builtin_unreachable();
    }
}