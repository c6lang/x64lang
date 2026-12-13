/* split: the smallest program with a call, so it can be cut in two.
 *
 *   _start()        write(1, "part A: _start\n");  split_second(41);  exit
 *   split_second()  write(1, "part B: split_second\n");  return x + 1
 *
 * The prototype of --func-range (tests/split_proto.sh) needs exactly this shape:
 * two lifted functions at two guest addresses, one of them reachable only
 * through a direct call from the other, and observable output on both sides of
 * the cut. `noinline` is load-bearing: with the two bodies merged into one the
 * lift has a single function and there is nothing to split.
 *
 * build: gcc -O1 -nostdlib -static -no-pie -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg_a[] = "part A: _start\n";
static const char msg_b[] = "part B: split_second\n";
static const char msg_r_ok[] = "result: 42\n";
static const char msg_r_bad[] = "result: not 42\n";

static long sys_write(const char *s, long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(s), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

__attribute__((noinline)) long split_second(long x)
{
    sys_write(msg_b, (long)(sizeof(msg_b) - 1));
    return x + 1;
}

void _start(void)
{
    sys_write(msg_a, (long)(sizeof(msg_a) - 1));
    long r = split_second(41);
    long code = r == 42 ? 0 : 1;
    if (code == 0)
        sys_write(msg_r_ok, (long)(sizeof(msg_r_ok) - 1));
    else
        sys_write(msg_r_bad, (long)(sizeof(msg_r_bad) - 1));
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
