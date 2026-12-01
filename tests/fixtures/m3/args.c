/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m3/args.c — the M3 argv/env initial-stack fixture.
 *
 * No libc, no crt, static non-PIE. The kernel enters with rsp pointing at
 * argc, so _start hands that pointer to m3_main, which walks the Linux-shaped
 * initial stack built by docs/m3-design.md §2.3:
 *
 *   argv = ["prog", "alpha", "beta"], env = {"FOO": "bar"}, stdin "ping"
 *
 *   argc=3
 *   argv[0]=prog
 *   argv[1]=alpha
 *   argv[2]=beta
 *   env[0]=FOO=bar
 *   stdin=ping
 *
 * Every line is written with write(2) and the program exits 0. The wasm leg
 * makes createRuntime() build the same stack, so the same text must come out
 * of the gcc reference, the lifted native build and the lifted wasm build.
 *
 * -DM3_DUMP_RSP builds the second, minimal program used by tests/run.sh L36
 * (docs/m3-design.md §8.4): it prints the initial rsp as 16 hex digits and
 * returns the known status 42, so the legacy path's M2 constant
 * 0x7fffff810000 is visible from inside the guest without a debugger. The
 * default build keeps the argv/env/stdin output above byte-for-byte.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
#define SYS_read 0
#define SYS_exit 60

static long sys_write(long fd, const void *buf, unsigned long len)
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(fd), "S"(buf), "d"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

static long sys_read(long fd, void *buf, unsigned long len)
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_read), "D"(fd), "S"(buf), "d"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

/* Short writes are possible on a pipe; keep going until the bytes are out. */
static void write_all(const char *buf, unsigned long len)
{
    unsigned long off = 0;

    while (off < len) {
        long ret = sys_write(1, buf + off, len - off);
        if (ret <= 0)
            return;
        off += (unsigned long)ret;
    }
}

static void write_str(const char *s)
{
    unsigned long len = 0;

    while (s[len] != '\0')
        len++;
    write_all(s, len);
}

/* argc and the indices are < 1000, so subtraction is enough and the fixture
 * needs no division. */
static void write_dec(unsigned long v)
{
    char buf[4];
    unsigned long n = 0;
    unsigned long digit = 0;

    if (v >= 100) {
        digit = 0;
        while (v >= 100) {
            v -= 100;
            digit++;
        }
        buf[n++] = (char)('0' + digit);
    }
    if (n > 0 || v >= 10) {
        digit = 0;
        while (v >= 10) {
            v -= 10;
            digit++;
        }
        buf[n++] = (char)('0' + digit);
    }
    buf[n++] = (char)('0' + v);
    write_all(buf, n);
}

long m3_main(unsigned long *sp);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n"
        "call m3_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

#ifdef M3_DUMP_RSP
/* L36: the initial rsp as 16 hex digits, then the known status 42. Shifts are
 * enough, so the fixture needs no division and stays inside the M1 subset. */
static void write_hex(unsigned long v)
{
    static const char hex[] = "0123456789abcdef";
    char buf[17];
    int shift = 60;
    int i = 0;

    while (shift >= 0) {
        buf[i++] = hex[(v >> shift) & 0xfUL];
        shift -= 4;
    }
    buf[i++] = '\n';
    write_all(buf, 17);
}

long m3_main(unsigned long *sp)
{
    write_str("rsp=");
    write_hex((unsigned long)sp);
    return 42;
}
#else
long m3_main(unsigned long *sp)
{
    unsigned long argc = sp[0];
    unsigned long *argv = sp + 1;
    unsigned long *envp = argv + argc + 1;
    char stdin_buf[64];
    unsigned long i = 0;
    long got = 0;

    write_str("argc=");
    write_dec(argc);
    write_str("\n");

    while (i < argc) {
        write_str("argv[");
        write_dec(i);
        write_str("]=");
        write_str((const char *)argv[i]);
        write_str("\n");
        i++;
    }

    i = 0;
    while (envp[i] != 0) {
        write_str("env[");
        write_dec(i);
        write_str("]=");
        write_str((const char *)envp[i]);
        write_str("\n");
        i++;
    }

    write_str("stdin=");
    got = sys_read(0, stdin_buf, sizeof(stdin_buf));
    if (got > 0)
        write_all(stdin_buf, (unsigned long)got);
    else
        write_str("<eof>");
    write_str("\n");
    return 0;
}
#endif
