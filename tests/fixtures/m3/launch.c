/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m3/launch.c — execve with a controlled argv[0] and env.
 *
 * `exec -a` is a bash extension and bash re-invents PWD/SHLVL, so a shell is
 * not a deterministic way to give the gcc-built args fixture an exact argv and
 * environment. This launcher gets its own argc/argv/envp from the real Linux
 * initial stack (the same shape M3 builds) and calls execve(2) directly:
 *
 *   launch empty <path> <argv0> [<arg>...]   envp = { NULL }
 *   launch foo   <path> <argv0> [<arg>...]   envp = { "FOO=bar", NULL }
 *
 * It never returns on success and exits 127 when execve fails.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
#define SYS_execve 59
#define SYS_exit 60

static long sys_execve(const char *path, char *const argv[], char *const envp[])
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_execve), "D"(path), "S"(argv), "d"(envp)
                      : "rcx", "r11", "memory");
    return ret;
}

static long sys_write(long fd, const void *buf, unsigned long len)
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(fd), "S"(buf), "d"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

static void write_str(const char *s)
{
    unsigned long len = 0;

    while (s[len] != '\0')
        len++;
    sys_write(2, s, len);
}

static int str_eq(const char *a, const char *b)
{
    long i = 0;

    while (a[i] != '\0' && a[i] == b[i])
        i++;
    return a[i] == b[i];
}

unsigned long launch_main(unsigned long *sp);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n"
        "call launch_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

unsigned long launch_main(unsigned long *sp)
{
    static char foo_env[] = "FOO=bar";
    static char usage[] = "usage: launch empty|foo <path> <argv0> [<arg>...]\n";
    unsigned long argc = sp[0];
    char **argv = (char **)(sp + 1);
    char *new_argv[258];
    char *empty_envp[1];
    char *foo_envp[2];
    unsigned long i = 0;
    unsigned long n = 0;
    int with_env = 0;

    if (argc < 4) {
        write_str(usage);
        return 2;
    }
    if (str_eq(argv[1], "empty"))
        with_env = 0;
    else if (str_eq(argv[1], "foo"))
        with_env = 1;
    else {
        write_str(usage);
        return 2;
    }
    if (argc - 3 > 256) {
        write_str("launch: too many arguments\n");
        return 2;
    }
    while (i + 3 < argc) {
        new_argv[n++] = argv[i + 3];
        i++;
    }
    new_argv[n] = (char *)0;
    empty_envp[0] = (char *)0;
    foo_envp[0] = foo_env;
    foo_envp[1] = (char *)0;

    if (sys_execve(argv[2], new_argv, with_env ? foo_envp : empty_envp) < 0) {
        write_str("launch: execve failed\n");
        return 127;
    }
    return 0;
}
