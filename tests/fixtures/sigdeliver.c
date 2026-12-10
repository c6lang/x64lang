/* tests/fixtures/sigdeliver.c — guest signal delivery acceptance fixture.
 *
 * Modeled on the uya-agent sigx contract (src/session/sigx.uya), but
 * -nostdlib with raw syscalls so the lifter stays small: the same
 * rt_sigaction(13) kernel_sigaction (32 bytes) glibc would send reaches
 * the runtime, including SA_RESTART|SA_RESTORER flags.
 *   - SIGINT handler writes a marker to fd 1 and exits 130;
 *   - SIGWINCH handler only sets a volatile flag;
 *   - main writes READY, then polls stdin forever, printing "WINCH\n"
 *     whenever the flag is observed;
 *   - SIGPIPE is set to SIG_IGN.
 * The harness sends SIGWINCH (process must survive and print WINCH),
 * then SIGINT (marker + exit 130).
 */
typedef unsigned long u64;
typedef long i64;

static volatile int winch_seen;

static i64 sys3(i64 nr, i64 a1, i64 a2, i64 a3)
{
    i64 ret;
    __asm__ volatile("syscall" : "=a"(ret)
                     : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                     : "rcx", "r11", "memory");
    return ret;
}
static i64 sys6(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    i64 ret;
    register i64 r10 __asm__("r10") = a4;
    register i64 r8 __asm__("r8") = a5;
    register i64 r9 __asm__("r9") = a6;
    __asm__ volatile("syscall" : "=a"(ret)
                     : "a"(nr), "D"(a1), "S"(a2), "d"(a3), "r"(r10), "r"(r8),
                       "r"(r9)
                     : "rcx", "r11", "memory");
    return ret;
}
static void die_exit(i64 code)
{
    sys3(231, code, 0, 0);
    __builtin_unreachable();
}
static void w1(const char *s, i64 n)
{
    (void)sys3(1, 1, (i64)s, n);
}

static void on_winch(int sig)
{
    (void)sig;
    winch_seen = 1;
}
static void on_int(int sig)
{
    static const char msg[] = "SIGINT-HANDLED\n";
    w1(msg, (i64)sizeof(msg) - 1);
    die_exit(128 + sig);
}

/* kernel_sigaction: handler, flags, restorer, mask (8 bytes each). */
struct kact {
    u64 handler;
    u64 flags;
    u64 restorer;
    u64 mask;
};
static void restorer(void)
{
    __asm__ volatile("mov $15, %rax\n\tsyscall\n\t");
}

static int install(int signo, void (*fn)(int))
{
    struct kact sa;
    sa.handler = (u64)(unsigned long)fn;
    sa.flags = 0x10000000ULL | 0x04000000ULL; /* SA_RESTART|SA_RESTORER */
    sa.restorer = (u64)(unsigned long)restorer;
    sa.mask = 0;
    return (int)sys6(13, signo, (i64)&sa, 0, 8, 0, 0);
}

void _start(void)
{
    struct pfd {
        int fd;
        short events;
        short revents;
    } pfd;
    static const char ready[] = "READY\n";
    static const char winch[] = "WINCH\n";

    if (install(2, on_int) != 0)
        die_exit(91); /* SIGINT */
    if (install(28, on_winch) != 0)
        die_exit(92); /* SIGWINCH */
    {
        struct kact sa;
        sa.handler = 1; /* SIG_IGN */
        sa.flags = 0x04000000ULL;
        sa.restorer = (u64)(unsigned long)restorer;
        sa.mask = 0;
        if (sys6(13, 13, (i64)&sa, 0, 8, 0, 0) != 0)
            die_exit(93); /* SIGPIPE */
    }
    w1(ready, (i64)sizeof(ready) - 1);
    pfd.fd = 0;
    pfd.events = 1; /* POLLIN */
    pfd.revents = 0;
    for (;;) {
        i64 r = sys3(7, (i64)&pfd, 1, -1); /* poll */
        if (winch_seen) {
            winch_seen = 0;
            w1(winch, (i64)sizeof(winch) - 1);
        }
        if (r < 0)
            continue;
        if (r > 0 && (pfd.revents & 1)) {
            char c;
            if (sys3(0, 0, (i64)&c, 1) <= 0)
                die_exit(94);
        }
    }
}
