/* hello: the smallest honest x86_64 user program.
 *
 *   write(1, "hello from c6 x64 frontend\n", 27)
 *   exit(0)
 *
 * no libc, no crt, static non-PIE: the ELF entry is _start and the whole
 * program is one function. Its lifted form must print the same line.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg[] = "hello from c6 x64 frontend\n";

void _start(void)
{
    long ret = 0;
    /* write(1, msg, sizeof(msg) - 1) */
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(msg),
                        "d"((long)(sizeof(msg) - 1))
                      : "rcx", "r11", "memory");
    /* exit(0) */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
