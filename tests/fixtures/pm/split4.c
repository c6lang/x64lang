/* split4: the same program as split.c, cut four ways instead of two.
 *
 * tests/split_proto.sh's four-slice legs need a lift with *four* function
 * addresses, so that --func-range can be given four complementary ranges and a
 * call that leaves a slice is the normal case rather than the exception. Two of
 * the four calls below are made through a volatile function pointer: those are
 * the ones the lifted code resolves through @__x64_call, which is exactly the
 * path the shared core dispatcher has to keep working when the target lives in
 * another slice.
 *
 *   _start()      write("slice 1: _start\n"); split_two(2) direct;
 *                 (*fp3)() -> split_three; (*fp4)() -> leaf_four
 *   split_two()   write("slice 2: split_two\n")
 *   split_three() write("slice 3: split_three\n")
 *   leaf_four()   write("slice 4: leaf_four\n")
 *
 * _start is defined last so that it is the *highest* address, like in split.c:
 * slice 1 has to be [_start, max) for the loader module to own the entry point.
 *
 * build: gcc -O1 -nostdlib -static -no-pie -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg_1[] = "slice 1: _start\n";
static const char msg_2[] = "slice 2: split_two\n";
static const char msg_3[] = "slice 3: split_three\n";
static const char msg_4[] = "slice 4: leaf_four\n";

static long sys_write(const char *s, long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(s), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

/* volatile function pointers: gcc may not fold these into direct calls, so the
 * lift really does emit `call void @__x64_call(...)` for them. */
static void (*volatile fp3)(long);
static void (*volatile fp4)(long);

__attribute__((noinline)) void split_two(long x)
{
    (void)x;
    sys_write(msg_2, (long)(sizeof(msg_2) - 1));
}

__attribute__((noinline)) void split_three(long x)
{
    (void)x;
    sys_write(msg_3, (long)(sizeof(msg_3) - 1));
}

__attribute__((noinline)) void leaf_four(long x)
{
    (void)x;
    sys_write(msg_4, (long)(sizeof(msg_4) - 1));
}

void _start(void)
{
    sys_write(msg_1, (long)(sizeof(msg_1) - 1));
    split_two(2);
    fp3 = split_three;
    fp3(3);
    fp4 = leaf_four;
    fp4(4);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
