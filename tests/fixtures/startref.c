/* SPDX-License-Identifier: MIT */
/* startref: the entry function names another function through an absolute
 * immediate instead of a direct branch.
 *
 * A normal C `_start` reaches its work through a direct call; here the
 * hand-written `_start` does `mov $startref_helper,%rax; call *%rax`, exactly
 * the shape a static crt leaves when it hands `main` to __libc_start_main.
 * `startref_helper` has no direct reference anywhere, so the reachable-set
 * walk cannot find it: only the startup-reference discovery pass can seed it.
 * If that pass is missing, the indirect call has no dispatcher case and traps
 * reason 4 at the helper address instead of printing "S".
 *
 * With -DSTARTREF_DATA the same `_start` loads the address of a data object
 * and reads it. That immediate is not a function and must not be seeded: a
 * pass that guesses from every absolute immediate would add a bogus dispatcher
 * row (or fail to bound the data as code); the expected run simply exits 0
 * after checking the byte.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 *        [-DSTARTREF_DATA]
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

#ifdef STARTREF_DATA
/* A data address, not a function: the startup pass must reject it. `used`
 * keeps the object even though only the top-level asm names it. */
__attribute__((used)) static const char startref_data[] = "D";

__asm__(
    ".text\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  mov $startref_data, %rax\n"
    "  cmpb $68, (%rax)\n"
    "  jne 1f\n"
    "  xor %edi, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    "1:\n"
    "  mov $1, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    ".size _start, .-_start\n"
);
#else
/* The helper is a real sized STT_FUNC and is named only by _start's absolute
 * immediate, so it enters the lifted set through the startup-reference pass. */
__attribute__((noinline, used)) static long startref_helper(void)
{
    xsys(SYS_write, 1, (long)"S", 1);
    return 0;
}

__asm__(
    ".text\n"
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  mov $startref_helper, %rax\n"
    "  call *%rax\n"
    "  xor %edi, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    ".size _start, .-_start\n"
);
#endif
