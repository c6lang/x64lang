/* SPDX-License-Identifier: MIT */
/* tests/fixtures/divzero.c — guest divide errors for the M1 #DE trap path.
 *
 * The guest executes a divide that raises #DE. Architecturally the divide
 * error covers two cases, and both are exercised here:
 *   - a zero divisor (the default and DIVZERO32 variants),
 *   - a quotient that does not fit in the destination (IDIVOVF and IDIVOVF32:
 *     INT64_MIN / -1 and INT32_MIN / -1).
 * The lifted program must report either through @__x64_trap (reason 2) and
 * exit 132 (128 + SIGILL, the runtime's single trap exit status). A native run
 * instead dies with SIGFPE, which the shell reports as 136 (128 + 8); the
 * difference between 136 and 132 is the shell's signal mapping, not a
 * difference in the guest-visible trap.
 *
 * DIVZERO32 selects the 32-bit form so both the 64-bit divide loop and the
 * narrow host-divide path are covered. The divisor is volatile so gcc cannot
 * fold the division away.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_exit 60

static volatile unsigned long a64 = 100;
static volatile unsigned long z64 = 0;
static volatile unsigned int a32 = 100;
static volatile unsigned int z32 = 0;

void _start(void)
{
#if defined(IDIVOVF)
    /* rdx:rax = INT64_MIN, then idivq by -1: the true quotient 2^63 has no
     * 64-bit signed representation, so this is the overflow #DE. */
    unsigned long q = 0;
    __asm__ volatile (
        "movq $1, %%rax\n\t"
        "shlq $63, %%rax\n\t"
        "cqto\n\t"
        "movq $-1, %%rcx\n\t"
        "idivq %%rcx\n\t"
        "movq %%rax, %[q]\n\t"
        : [q]"=r"(q)
        :
        : "rax", "rdx", "rcx", "cc", "memory");
#elif defined(IDIVOVF32)
    /* edx:eax = INT32_MIN, then idivl by -1: the quotient 2^31 does not fit in
     * 32 bits, the same #DE at the narrow width. */
    unsigned int q = 0;
    __asm__ volatile (
        "movl $0x80000000, %%eax\n\t"
        "cltd\n\t"
        "movl $-1, %%ecx\n\t"
        "idivl %%ecx\n\t"
        "movl %%eax, %[q]\n\t"
        : [q]"=r"(q)
        :
        : "rax", "rdx", "rcx", "cc", "memory");
#elif defined(IDIVOVF16)
    /* dx:ax = INT16_MIN, then idivw by -1: the quotient 32768 does not fit in
     * 16 bits. The narrow signed divide is a separate path in both backends
     * (the operand has to be sign-extended out of the 16-bit register), so the
     * overflow has to be shown there too. */
    unsigned int q = 0;
    __asm__ volatile (
        "movw $0x8000, %%ax\n\t"
        "movw $0xffff, %%dx\n\t"
        "movw $-1, %%cx\n\t"
        "idivw %%cx\n\t"
        "movzwl %%ax, %[q]\n\t"
        : [q]"=r"(q)
        :
        : "rax", "rdx", "rcx", "cc", "memory");
#elif defined(IDIVOVF8)
    /* ax = INT8_MIN (-128), then idivb by -1: the quotient 128 does not fit in
     * al. */
    unsigned int q = 0;
    __asm__ volatile (
        "movb $0x80, %%al\n\t"
        "movb $0xff, %%ah\n\t"
        "movb $-1, %%cl\n\t"
        "idivb %%cl\n\t"
        "movzbl %%al, %[q]\n\t"
        : [q]"=r"(q)
        :
        : "rax", "rcx", "cc", "memory");
#elif defined(DIVZERO32)
    unsigned int q = 0;
    __asm__ volatile (
        "movl %[a], %%eax\n\t"
        "xorl %%edx, %%edx\n\t"
        "divl %[z]\n\t"
        "movl %%eax, %[q]\n\t"
        : [q]"=r"(q)
        : [a]"r"(a32), [z]"r"(z32)
        : "rax", "rdx", "cc", "memory");
#else
    unsigned long q = 0;
    __asm__ volatile (
        "movq %[a], %%rax\n\t"
        "xorq %%rdx, %%rdx\n\t"
        "divq %[z]\n\t"
        "movq %%rax, %[q]\n\t"
        : [q]"=r"(q)
        : [a]"r"(a64), [z]"r"(z64)
        : "rax", "rdx", "cc", "memory");
#endif
    (void)q;
    __asm__ volatile("syscall" :: "a"((long)SYS_exit), "D"(0L)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}
