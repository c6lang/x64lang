/* SPDX-License-Identifier: MIT */
/* tests/fixtures/undecodable.c -- one function whose body does not decode, and a
 * program that runs correctly without it.
 *
 * `bad` is reached by a direct call from _start (through a volatile flag that is
 * 0, so the call never happens at run time) which is what makes the seeder claim
 * it: in reachable mode a direct call target is a hard seed, and under
 * --lift-all every symbol is. Its body is `48 0f c7 f0` = rdrand %rax, an
 * encoding the decoder refuses by name ("rdrand (0f c7 /6) is not in this
 * subset") and one no skip class covers, so it is the shape that used to abort
 * the whole lift during seed discovery.
 *
 * The program itself never executes the bad body: _start prints "ok" and exits 0.
 * That is the point of --skip-undecodable -- the hole is recorded, named and
 * reported, and the rest of the program still lifts and runs.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 */
#define SYS_write 1
#define SYS_exit 60

static volatile int flag = 0;

static long __attribute__((noinline, used)) bad(void)
{
    long ret = 0;
    /* rdrand %rax -- refused by the decoder, not executed by this program. */
    __asm__ volatile (".byte 0x48,0x0f,0xc7,0xf0" : "=a"(ret) : : "cc");
    return ret + 1;
}

static void owrite(const char *s, long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(s), "d"(n)
                      : "rcx", "r11", "memory");
}

void _start(void)
{
    if (flag)
        bad();
    owrite("ok\n", 3);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
