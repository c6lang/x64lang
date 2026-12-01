/* sumloop: a real loop, a direct call and a stack frame.
 *
 *   long step(long acc, long i)  -- noinline, forces a real call/ret
 *   _start: i = 1..10, acc = step(acc, i), exit(acc)  => exit code 55
 *
 * the lifted program must exit with the same code as the native binary.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_exit 60

__attribute__((noinline)) long step(long acc, long i)
{
    return acc + i;
}

int _start(void)
{
    long acc = 0;
    long i = 1;
    while (i <= 10) {
        acc = step(acc, i);
        i = i + 1;
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(acc)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
