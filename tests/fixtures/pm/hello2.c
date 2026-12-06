/* hello2: the second program module of the coexistence check.
 *
 * The same shape as tests/fixtures/hello.c -- one function, two syscalls -- so
 * two of them can share one Memory and one Table and each still print its own
 * line. Distinct bytes make it obvious which instance produced which output.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg[] = "hello from the second program module\n";

void _start(void)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(msg),
                        "d"((long)(sizeof(msg) - 1))
                      : "rcx", "r11", "memory");
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
