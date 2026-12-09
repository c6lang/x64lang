/* procimage: report the process image the kernel started this program with.
 *
 *   argc=3
 *   argv1=alpha
 *   argv2=beta
 *   envc=2
 *   probe=X64C_ARGV_PROBE=probe-value
 *
 * no libc, no crt, static non-PIE: _start must read %rsp itself, because the
 * kernel's initial stack ([argc][argv][NULL][envp][NULL][auxv]) is only
 * addressable before the compiler's prologue moves the frame.  Nothing here is
 * x86-specific except the two syscalls, and the fixture never looks at argv[0]
 * (the native reference and the C99 product are two different paths).
 *
 * tests/c99/run.sh runs this twice with the same arguments and an `env -i`
 * environment -- once natively, once as the product of scripts/c99.sh -- and
 * requires byte-identical stdout and the same exit status.  It is the only
 * fixture that can catch a product whose guest never sees the real command
 * line: every other fixture ignores argv.
 */
#define SYS_write 1
#define SYS_exit 60

static char buf[1024];
static unsigned long len;

static void put(const char *s)
{
    while (*s != 0)
        buf[len++] = *s++;
}

static void putnum(long v)
{
    char tmp[24];
    int n = 0;

    if (v < 0) {
        buf[len++] = '-';
        v = -v;
    }
    do {
        tmp[n++] = (char)('0' + v % 10);
        v /= 10;
    } while (v != 0);
    while (n > 0)
        buf[len++] = tmp[--n];
}

static void line(const char *name, const char *value)
{
    put(name);
    put("=");
    put(value);
    put("\n");
}

void procimage_main(void *stack);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile ("mov %rsp, %rdi\n\t"
                      "call procimage_main\n\t"
                      "mov %eax, %edi\n\t"
                      "mov $60, %eax\n\t"
                      "syscall\n\t");
}

void procimage_main(void *stack)
{
    unsigned long *sp = (unsigned long *)stack;
    long argc = (long)sp[0];
    char **argv = (char **)(sp + 1);
    char **envp = argv + argc + 1;
    long envc = 0;
    long i;
    long ret = 0;

    put("argc=");
    putnum(argc);
    put("\n");
    line("argv1", argc > 1 ? argv[1] : "<none>");
    line("argv2", argc > 2 ? argv[2] : "<none>");
    while (envp[envc] != 0)
        envc++;
    put("envc=");
    putnum(envc);
    put("\n");
    line("probe", envc > 0 ? envp[0] : "<none>");

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(buf),
                        "d"((long)len)
                      : "rcx", "r11", "memory");
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}