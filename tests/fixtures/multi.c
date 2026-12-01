/* SPDX-License-Identifier: MIT */
/* multi: the M1 multi-function fixture (mutual calls + three syscalls).
 *
 *   bounce_even(n) <-> bounce_odd(n)   two real functions calling each other
 *   _start: write(1, "multi:")
 *           writev(1, iov, 2)          " call-chain" + " + writev"
 *           write(1, " + three-syscalls\n")
 *           exit(26)
 *
 * The three guest functions force more than one lifted module entry and the
 * three non-exit syscalls force the runtime's write and writev paths; exit is
 * the fourth syscall. The text is constant and the recursion input is
 * volatile, so no pid, time or address can leak into stdout while the bounces
 * still cannot be folded away.
 *
 * Built at -O0 so each write stays a distinct syscall instruction: the
 * --stats assertion counts syscall instructions in the lifted IR, not dynamic
 * calls.
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_writev 20
#define SYS_exit 60

static const char head[] = "multi:";
static const char part_a[] = " call-chain";
static const char part_b[] = " + writev";
static const char ok_tail[] = " + three-syscalls\n";
static const char bad_tail[] = " + unexpected-bounce\n";

struct x64_iovec {
    unsigned long base;
    unsigned long len;
};

static const struct x64_iovec iov[2] = {
    { (unsigned long)part_a, sizeof(part_a) - 1 },
    { (unsigned long)part_b, sizeof(part_b) - 1 },
};

/* Volatile so gcc cannot constant-fold the recursion away at any -O level. */
static volatile long bounce_input = 12;

__attribute__((noinline)) long bounce_odd(long n);

__attribute__((noinline)) long bounce_even(long n)
{
    if (n <= 0)
        return 0;
    return bounce_odd(n - 1) + 3;
}

__attribute__((noinline)) long bounce_odd(long n)
{
    if (n <= 0)
        return 1;
    return bounce_even(n - 1) + 2;
}

#define WRITE_LITERAL(arr)                                                   \
    do {                                                                     \
        long ret_ = 0;                                                       \
        __asm__ volatile ("syscall"                                          \
                          : "=a"(ret_)                                       \
                          : "a"((long)SYS_write), "D"(1L), "S"(arr),         \
                            "d"((long)(sizeof(arr) - 1))                     \
                          : "rcx", "r11", "memory");                         \
        (void)ret_;                                                          \
    } while (0)

void _start(void)
{
    long v = bounce_even(bounce_input);
    long ret = 0;

    WRITE_LITERAL(head);
    /* writev(1, iov, 2): two constant iovecs in the guest image. */
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_writev), "D"(1L), "S"(iov), "d"(2L)
                      : "rcx", "r11", "memory");
    (void)ret;
    if (v == 30)
        WRITE_LITERAL(ok_tail);
    else
        WRITE_LITERAL(bad_tail);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(26L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
