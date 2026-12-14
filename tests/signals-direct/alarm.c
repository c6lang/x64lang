/* SPDX-License-Identifier: MIT */
/* tests/signals-direct/alarm.c — setitimer(ITIMER_REAL) + SIGALRM, the smallest
 * guest that proves a *direct-lifted* program can receive a host-delivered
 * signal and run its own rt_sigaction handler (docs/signals-direct.md).
 *
 * Freestanding on purpose: no libc, raw syscalls, and the handler returns
 * through an explicit restorer that issues rt_sigreturn(15) -- musl's and
 * glibc's shape, i.e. the case the engine has to handle (a handler that simply
 * `ret`s is the easy half). The host arms the timer: ITIMER_REAL belongs to the
 * kernel row (c6os adapter.mjs _fireDueTimers), so this fixture only asks for
 * it and lets the host turn the expiry into a pending SIGALRM.
 *
 * Expected output, both under tests/direct_host.mjs and under the c6os adapter:
 *
 *   ALARM
 *   ok
 *   exit 0
 *
 * A guest that never entered the handler prints "nohandler" and exits 3, so a
 * silent miss can never look like a pass.
 */

typedef long i64;
typedef unsigned long u64;

/* The one ABI: rax = nr, then rdi, rsi, rdx, r10, r8, r9. */
static i64 sys6(i64 nr, i64 a1, i64 a2, i64 a3, i64 a4, i64 a5, i64 a6)
{
    register i64 r10 __asm__("r10") = a4;
    register i64 r8 __asm__("r8") = a5;
    register i64 r9 __asm__("r9") = a6;
    i64 ret;
    __asm__ volatile("syscall"
                     : "=a"(ret)
                     : "a"(nr), "D"(a1), "S"(a2), "d"(a3), "r"(r10), "r"(r8),
                       "r"(r9)
                     : "rcx", "r11", "memory");
    return ret;
}

static volatile i64 hits;

/* The kernel's x86-64 struct sigaction. */
struct ksa {
    void (*handler)(i64);
    u64 flags;
    void (*restorer)(void);
    u64 mask;
};

struct itimerval {
    struct { i64 sec, usec; } interval;
    struct { i64 sec, usec; } value;
};

#define NR_write 1
#define NR_rt_sigaction 13
#define NR_rt_sigreturn 15
#define NR_setitimer 38
#define NR_getpid 39
#define NR_exit_group 231
#define SIGALRM 14
#define SA_RESTORER 0x04000000ull

static void say(const char *s, i64 n)
{
    sys6(NR_write, 1, (i64)s, n, 0, 0, 0);
}

/* musl's __restore_rt, byte for byte: the handler returns through syscall 15,
 * not through `ret`. The runtime restores the interrupted context and abandons
 * this code; `hlt` is what would run if it did not. */
__asm__(".text\n"
        ".globl alarm_restore_rt\n"
        ".type alarm_restore_rt,@function\n"
        "alarm_restore_rt:\n"
        "\tmovq $15, %rax\n"
        "\tsyscall\n"
        "\thlt\n"
        ".size alarm_restore_rt, .-alarm_restore_rt\n");
extern void alarm_restore_rt(void);

static void on_alarm(i64 sig)
{
    (void)sig;
    hits++;
    /* A handler that makes syscalls: the second half of the contract, because
     * the boundary inside a handler must not recurse into another delivery. */
    say("ALARM\n", 6);
}

void _start(void)
{
    static struct ksa sa;
    static struct itimerval it;
    sa.handler = on_alarm;
    sa.flags = SA_RESTORER;
    sa.restorer = alarm_restore_rt;
    sa.mask = 0;
    if (sys6(NR_rt_sigaction, SIGALRM, (i64)&sa, 0, 8, 0, 0) < 0) {
        say("sigaction failed\n", 17);
        sys6(NR_exit_group, 4, 0, 0, 0, 0, 0);
    }
    it.value.sec = 0;
    it.value.usec = 1000;           /* 1 ms from now */
    it.interval.sec = 0;
    it.interval.usec = 0;
    if (sys6(NR_setitimer, 0, (i64)&it, 0, 0, 0, 0) < 0) {
        say("setitimer failed\n", 17);
        sys6(NR_exit_group, 5, 0, 0, 0, 0, 0);
    }
    /* The spin: every syscall is a delivery point, which is exactly what the
     * engine promises. Nothing here polls the signal itself. */
    i64 n = 0;
    while (hits == 0 && n < 4000000) {
        sys6(NR_getpid, 0, 0, 0, 0, 0, 0);
        n++;
    }
    if (hits != 0) {
        say("ok\n", 3);
        sys6(NR_exit_group, 0, 0, 0, 0, 0, 0);
    }
    say("nohandler\n", 10);
    sys6(NR_exit_group, 3, 0, 0, 0, 0, 0);
    for (;;)
        ;
}
