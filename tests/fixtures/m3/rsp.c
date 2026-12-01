/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m3/rsp.c — print the initial rsp as 16 hex digits.
 *
 * The legacy (no argv/env) path must hand @_start the M2 constant
 * 0x7fffff810000; the process path must hand it a lower, 16-byte aligned
 * address. tests/m3_args.sh compares both, so the runtime's rsp contract is
 * visible from inside the guest without a debugger (docs/m3-design.md §8.4
 * L36).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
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

unsigned long rsp_main(unsigned long sp);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n"
        "call rsp_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

unsigned long rsp_main(unsigned long sp)
{
    static const char hex[] = "0123456789abcdef";
    char buf[17];
    int shift = 60;
    int i = 0;

    while (shift >= 0) {
        buf[i++] = hex[(sp >> shift) & 0xfUL];
        shift -= 4;
    }
    buf[i++] = '\n';
    write_all(buf, 17);
    return 0;
}
