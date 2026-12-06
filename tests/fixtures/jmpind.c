/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jmpind.c — an indirect *jump* whose target is another
 * function's entry.
 *
 * `jmp *r/m64` (FF /4) is how a static image performs a tail transfer through a
 * value it only knows at run time: musl's cancellation/cleanup thunk
 * (`{fn, arg}` on the stack, `jmp *%rax`), a computed-goto dispatch, a
 * PLT-shaped stub, a compiler's switch over function pointers. The target is a
 * guest address, so the lifted program has to map it to a lifted function at
 * run time, and because the jump pushes no return address the callee's `ret`
 * must land in the *original* caller -- a doubled frame or a pushed return
 * address is a `guest return address mismatch`, not a silent difference.
 *
 * The fixture keeps every target in the same lifted binary, and covers the
 * ways the address can reach the jump:
 *
 *   jmpind_tab   `jmp *tab(,%rdi,8)`  an absolute function-pointer table in
 *                                     .data (the `{f, g, h}` ops-table shape)
 *   jmpind_reg   `lea t(%rip),%rax; jmp *%rax`  the address is only ever taken
 *   jmpind_mem   `jmp *jmpind_late(%rip)`       the slot is written at run time,
 *                                     so its value is not in the image at all
 *   jmpind_call  `lea t(%rip),%rax; call *%rax` the same address through the
 *                                     indirect *call* path, so the two must
 *                                     agree on the same slot
 *
 * Each target returns a value only that target can produce, the record prints
 * it, and the exit status is a checksum over the records, so a wrong slot or a
 * broken frame moves a byte and the status together. The `.data` table also
 * makes the targets *address-taken but never called directly*: without the
 * data-pointer seed and the reachability walk they are functions the module
 * does not emit, which is exactly the busybox thunk's shape.
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;

__asm__(
    ".text\n"
    /* t1(x) = x + 1 */
    ".globl jmpind_t1\n"
    ".type jmpind_t1,@function\n"
    "jmpind_t1:\n"
    "  lea 1(%rdi),%rax\n"
    "  ret\n"
    ".size jmpind_t1, . - jmpind_t1\n"
    /* t2(x) = x * 3 */
    ".globl jmpind_t2\n"
    ".type jmpind_t2,@function\n"
    "jmpind_t2:\n"
    "  lea (%rdi,%rdi,2),%rax\n"
    "  ret\n"
    ".size jmpind_t2, . - jmpind_t2\n"
    /* t3(x) = x ^ 0xa5 */
    ".globl jmpind_t3\n"
    ".type jmpind_t3,@function\n"
    "jmpind_t3:\n"
    "  mov %rdi,%rax\n"
    "  xor $0xa5,%rax\n"
    "  ret\n"
    ".size jmpind_t3, . - jmpind_t3\n"

    /* tab(idx, x): tail-jump to tab[idx](x) through an absolute table. */
    ".globl jmpind_tab\n"
    ".type jmpind_tab,@function\n"
    "jmpind_tab:\n"
    "  lea jmpind_ptrs(%rip),%rax\n"
    "  mov (%rax,%rdi,8),%rax\n"
    "  mov %rsi,%rdi\n"
    "  jmp *%rax\n"
    ".size jmpind_tab, . - jmpind_tab\n"
    /* reg(x): the target address only ever *taken* by a lea. */
    ".globl jmpind_reg\n"
    ".type jmpind_reg,@function\n"
    "jmpind_reg:\n"
    "  lea jmpind_t2(%rip),%rax\n"
    "  jmp *%rax\n"
    ".size jmpind_reg, . - jmpind_reg\n"
    /* mem(x): the target comes from a slot written at run time. */
    ".globl jmpind_mem\n"
    ".type jmpind_mem,@function\n"
    "jmpind_mem:\n"
    "  jmp *jmpind_late(%rip)\n"
    ".size jmpind_mem, . - jmpind_mem\n"
    /* call(x): the same address through `call *%rax`. */
    ".globl jmpind_call\n"
    ".type jmpind_call,@function\n"
    "jmpind_call:\n"
    "  lea jmpind_t3(%rip),%rax\n"
    "  call *%rax\n"
    "  add $2,%rax\n"
    "  ret\n"
    ".size jmpind_call, . - jmpind_call\n"

    ".data\n"
    ".balign 8\n"
    ".globl jmpind_ptrs\n"
    ".type jmpind_ptrs,@object\n"
    "jmpind_ptrs:\n"
    "  .quad jmpind_t1, jmpind_t2, jmpind_t3\n"
    ".size jmpind_ptrs, . - jmpind_ptrs\n"
    ".globl jmpind_late\n"
    ".type jmpind_late,@object\n"
    "jmpind_late:\n"
    "  .quad jmpind_t1\n"
    ".size jmpind_late, . - jmpind_late\n"
    ".text\n"
);

extern u64 jmpind_t3(u64);
extern u64 jmpind_tab(u64 idx, u64 x);
extern u64 jmpind_reg(u64 x);
extern u64 jmpind_mem(u64 x);
extern u64 jmpind_call(u64 x);
extern u64 jmpind_late;

static void put(const void *p, unsigned long n)
{
    long ret;
    __asm__ volatile ("syscall" : "=a"(ret)
        : "a"((long)SYS_write), "D"(1L), "S"(p), "d"((long)n)
        : "rcx", "r11", "memory");
    (void)ret;
}

static void hx16(u64 v, char *p)
{
    static const char hx[] = "0123456789abcdef";
    int i;
    for (i = 15; i >= 0; i--) {
        p[i] = hx[v & 15];
        v >>= 4;
    }
}

/* tag value */
static void rec(const char *tag, u64 v)
{
    char b[48];
    int n = 0;
    while (tag[n] != 0 && n < 15) {
        b[n] = tag[n];
        n++;
    }
    while (n < 16)
        b[n++] = ' ';
    b[16] = ' ';
    hx16(v, b + 17);
    b[33] = '\n';
    put(b, 34);
}

void _start(void)
{
    long rc;
    u64 r1 = jmpind_tab(0, 100);
    u64 r2 = jmpind_tab(1, 100);
    u64 r3 = jmpind_tab(2, 100);
    u64 r4 = jmpind_reg(7);
    /* The slot's value does not exist in the image: this store is the only
     * place the second target is ever written. */
    jmpind_late = (u64)&jmpind_t3;
    u64 r5 = jmpind_mem(15);
    u64 r6 = jmpind_call(9);
    rec("tab0", r1);
    rec("tab1", r2);
    rec("tab2", r3);
    rec("reg", r4);
    rec("mem", r5);
    rec("call", r6);
    /* 101 + 300 + (100^0xa5) + 21 + (15^0xa5) + (9^0xa5 + 2) */
    int ok = r1 == 101 && r2 == 300 && r3 == (100ull ^ 0xa5ull)
          && r4 == 21 && r5 == (15ull ^ 0xa5ull) && r6 == ((9ull ^ 0xa5ull) + 2);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 46 : 1))
                      : "rcx", "r11", "memory");
    (void)rc;
    for (;;)
        ;
}