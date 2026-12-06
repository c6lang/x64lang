/* SPDX-License-Identifier: MIT */
/* vtable: a read-only function-pointer table in .data.rel.ro.
 *
 * The only reference to `vtable_cb` is the first pointer word of `vtable_ops`;
 * no instruction calls it directly. Without a data-section function-pointer
 * scan the dispatcher has no case for the callback and the indirect call below
 * traps reason 4 instead of printing "V". The table's second word names a data
 * object in the same section: it is an exact STT_OBJECT start, not a function,
 * and must never become a lifted body or a dispatcher row.
 *
 * _start loads the table address (a data LEA, which the address-materialisation
 * pass must reject), loads its first word and calls through it.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 *        -fno-stack-protector -fcf-protection=none -fPIE
 */
#define SYS_write 1
#define SYS_exit 60

static long xsys(long nr, long a, long b, long c)
{
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

__attribute__((used, section(".data.rel.ro"))) static const char vtable_data[] = "D";

__attribute__((noinline)) static void vtable_cb(void)
{
    xsys(SYS_write, 1, (long)"V", 1);
}

struct vtable_ops {
    void (*call)(void);
    const char *data;
};

__attribute__((used, section(".data.rel.ro")))
static const struct vtable_ops vtable_ops = { vtable_cb, vtable_data };

__asm__(
    ".text\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  lea vtable_ops(%rip), %rax\n"
    "  mov (%rax), %rax\n"
    "  call *%rax\n"
    "  xor %edi, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    ".size _start, .-_start\n"
);
