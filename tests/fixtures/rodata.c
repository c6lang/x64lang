/* rodata: a program's entire observable behaviour is one .rodata read.
 *
 *   write(1, "hello from separate-code\n", 24)
 *   exit(0)
 *
 * tests/d5_slim.sh links this twice, because where the literal *lands* is the
 * point:
 *
 *   gcc -nostdlib -static -no-pie -O1 ... rodata.c -o rodata
 *       the default separate-code layout: .text is the only thing in the R E
 *       PT_LOAD and .rodata has its own R load.
 *   ... -Wl,-z,noseparate-code rodata.c -o rodata-merged
 *       one R E load holds .text *and* .rodata, so the executable segment is
 *       not all code. Dropping it as "the instructions are already in the code
 *       section" would print NULs: the backend has to notice, and that link is
 *       the negative control for the rule.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg[] = "hello from separate-code\n";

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
