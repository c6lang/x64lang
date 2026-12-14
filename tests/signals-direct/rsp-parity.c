/* SPDX-License-Identifier: MIT */
/* tests/signals-direct/rsp-parity.c — the entry parity of a *direct-lifted*
 * signal handler: `%rsp % 16 == 8`, exactly what a `call` gives a callee
 * (docs/signals-direct.md, "Entry alignment").
 *
 * Why this needs its own fixture. tests/signals-direct/alarm.c proves that
 * delivery reaches the guest's handler and that rt_sigreturn unwinds it, but
 * its handler only stores and makes a write syscall -- nothing that cares about
 * %rsp's low bits. The defect this pins is invisible to that handler and fatal
 * to a real one: the runtime used to enter the handler with %rsp 16-byte
 * aligned (parity 0 instead of the ABI's 8), so the first 16-byte SSE spill in
 * the handler -- musl's vfprintf does `movaps %xmm0,0x10(%r8)` with
 * %r8 = %rsp+0x20, i.e. an address the compiler computed assuming the ABI
 * parity -- landed on an odd 8-byte boundary. The guest then took the direct
 * backend's misaligned-SSE memory trap (host reason 6) and the process exited
 * 132.
 *
 * The handler below keeps a 16-byte vector live across a call, which is how a
 * compiler ends up spilling it with movaps to a frame slot it believes is
 * 16-byte aligned: gcc -O1 emits `movaps %xmm0,0x20(%rsp)` in the handler body,
 * and that address is 16-byte aligned only when the *entry* parity was 8 --
 * `push %rbp; sub $0x38,%rsp` maps entry 8 to a body %rsp that is 0 mod 16 and
 * entry 0 to 8 mod 16.
 *
 * So the two observations are:
 *
 *   body %rsp & 15 == 0   the entry parity was the ABI's 8 (the movaps above
 *                         did not trap, and the vector came back intact)
 *   body %rsp & 15 == 8   the entry parity was 0; the movaps either trapped
 *                         (host reason 6, exit 132) or, if the compiler had
 *                         spilled somewhere harmless, this line would say so --
 *                         which is why _start checks it and does not just print
 *   no PARITY line        the handler never ran
 *
 * Expected output with the fix, under tests/direct_host.mjs and under the c6os
 * adapter:
 *
 *   PARITY 0
 *   ok
 *   exit 0
 *
 * Freestanding like alarm.c: no libc, raw syscalls, and the handler returns
 * through an explicit musl-shaped restorer (rt_sigreturn(15)).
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
static volatile i64 seen_parity;
static volatile float seen_sum;

typedef float v4f __attribute__((vector_size(16)));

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

static void say_i64(i64 v)
{
    char b[24];
    i64 i = 24;
    if (v == 0) {
        b[--i] = '0';
    } else {
        while (v > 0 && i > 0) {
            b[--i] = (char)('0' + (v % 10));
            v /= 10;
        }
    }
    sys6(NR_write, 1, (i64)&b[i], 24 - i, 0, 0, 0);
}

/* musl's __restore_rt, byte for byte. */
__asm__(".text\n"
        ".globl parity_restore_rt\n"
        ".type parity_restore_rt,@function\n"
        "parity_restore_rt:\n"
        "\tmovq $15, %rax\n"
        "\tsyscall\n"
        "\thlt\n"
        ".size parity_restore_rt, .-parity_restore_rt\n");
extern void parity_restore_rt(void);

static void on_alarm(i64 sig)
{
    (void)sig;
    /* The low four bits of this function's own %rsp, i.e. after the compiler's
     * `push %rbp; sub $N`. 0 means the ABI entry parity (8) held: 8 - 8 = 0.
     * This is a *witness*, the movaps spill below is the proof. */
    i64 par;
    __asm__ volatile("movq %%rsp, %0\n\tandq $15, %0" : "=r"(par) :: "memory");
    seen_parity = par;
    /* A 16-byte vector that stays live across the write below: the compiler
     * spills it to a frame slot it aligns with movaps, which is the instruction
     * that faults when the entry parity is wrong. `volatile` keeps the value
     * honest and stops the compiler from folding the whole thing away. */
    volatile v4f v = {1.0f, 2.0f, 3.0f, 4.0f};
    v = v + (v4f){0.0f, 0.0f, 0.0f, 0.0f};
    say("PARITY ", 7);
    say_i64(par);
    say("\n", 1);
    seen_sum = v[0] + v[1] + v[2] + v[3];
    hits++;
}

void _start(void)
{
    static struct ksa sa;
    static struct itimerval it;
    sa.handler = on_alarm;
    sa.flags = SA_RESTORER;
    sa.restorer = parity_restore_rt;
    sa.mask = 0;
    if (sys6(NR_rt_sigaction, SIGALRM, (i64)&sa, 0, 8, 0, 0) < 0) {
        say("sigaction failed\n", 17);
        sys6(NR_exit_group, 4, 0, 0, 0, 0, 0);
    }
    it.value.sec = 0;
    it.value.usec = 1000;
    it.interval.sec = 0;
    it.interval.usec = 0;
    if (sys6(NR_setitimer, 0, (i64)&it, 0, 0, 0, 0) < 0) {
        say("setitimer failed\n", 17);
        sys6(NR_exit_group, 5, 0, 0, 0, 0, 0);
    }
    i64 n = 0;
    while (hits == 0 && n < 4000000) {
        sys6(NR_getpid, 0, 0, 0, 0, 0, 0);
        n++;
    }
    if (hits == 0) {
        say("nohandler\n", 10);
        sys6(NR_exit_group, 3, 0, 0, 0, 0, 0);
    }
    /* The parity is part of the contract, so it is checked, not just printed:
     * a tolerated wrong parity must not exit 0. */
    if (seen_parity != 0) {
        say("bad parity\n", 11);
        sys6(NR_exit_group, 6, 0, 0, 0, 0, 0);
    }
    if (seen_sum != 10.0f) {
        say("bad spill\n", 10);
        sys6(NR_exit_group, 7, 0, 0, 0, 0, 0);
    }
    say("ok\n", 3);
    sys6(NR_exit_group, 0, 0, 0, 0, 0, 0);
    for (;;)
        ;
}
