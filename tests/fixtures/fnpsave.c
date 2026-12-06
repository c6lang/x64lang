/* SPDX-License-Identifier: MIT */
/* tests/fixtures/fnpsave.c — the shaped function-pointer store.
 *
 * A C compiler that initialises a callback slot at run time (a lazily bound
 * table, a vtable the constructor fills in, `if (fn == NULL) fn = impl;`)
 * emits the address as an immediate into memory, not into a register:
 *
 *     movq $impl, cell(%rip)      48 c7 05 <disp32> <imm32>
 *     movq $impl, 0x40(%rdi)      48 c7 47 40 <imm32>
 *
 * Nothing else in the image names `impl`: the address is never loaded into a
 * GPR, the target data section holds zero at link time (the store happens at
 * run time), and no branch reaches the body. So the branch walk cannot see the
 * edge, the data-word scan has no word to read, and the first `call *slot`
 * traps reason 4 (unknown control-flow target). That was busybox's md5sum and
 * tar (`movq $sub_x,0x40(%rbx)` / `movq $sub_y,0x48(%rbx)`) and od
 * (`movq $sub_z,cell(%rip)`) at 0x4ac5bb, 0x4889a0 and 0x48fb86.
 *
 * lf_startup_addr (src/x64/lift/discover.c6) now treats an immediate MOV whose
 * destination is memory exactly like the register form: it is a static code
 * pointer write, so the stored address becomes a seeded entry. The check that
 * keeps this honest is the surrounding one -- the value is still only a
 * *candidate* entry until a call or an export proves it.
 *
 * Both encodings are spelled out in asm so the fixture does not depend on what
 * gcc decides to emit. The targets are `.L` labels, so they never reach
 * .symtab and only the store can name them, and each returns a different
 * constant so the records identify which slot ran: 3 + 5 + 7 + 11 = 26.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-pic -fcf-protection=none
 */
__asm__(
    ".text\n"
    /* fnps_init: three immediate stores to a RIP-relative table. */
    ".globl fnps_init\n"
    ".type fnps_init,@function\n"
    "fnps_init:\n"
    "  movq $fnps_a, fnps_tab(%rip)\n"
    "  movq $fnps_b, fnps_tab+8(%rip)\n"
    "  movq $fnps_c, fnps_tab+16(%rip)\n"
    "  ret\n"
    ".size fnps_init, . - fnps_init\n"

    /* fnps_init_base: the same store with a base+disp operand, the shape
     * busybox's md5sum/tar use on a struct field. */
    ".globl fnps_init_base\n"
    ".type fnps_init_base,@function\n"
    "fnps_init_base:\n"
    "  movq $fnps_d, 0x40(%rdi)\n"
    "  ret\n"
    ".size fnps_init_base, . - fnps_init_base\n"

    /* fnps_call: an indirect call through the table slot. */
    ".globl fnps_call\n"
    ".type fnps_call,@function\n"
    "fnps_call:\n"
    "  lea fnps_tab(%rip), %rdx\n"
    "  mov (%rdx,%rdi,8), %rax\n"
    "  call *%rax\n"
    "  ret\n"
    ".size fnps_call, . - fnps_call\n"

    /* The targets are local STT_FUNC symbols with a size: no branch and no
     * linker-visible table entry names them, so the only static edge is the
     * immediate store above. A sized symbol (not .L) is what makes the store
     * seedable at all -- lf_seed_code_ref only accepts an address that is a
     * real function entry, which is the check that keeps a stray immediate
     * from becoming a function. */
    ".type fnps_a,@function\n"
    "fnps_a:\n"
    "  mov $3, %eax\n"
    "  ret\n"
    ".size fnps_a, . - fnps_a\n"
    ".type fnps_b,@function\n"
    "fnps_b:\n"
    "  mov $5, %eax\n"
    "  ret\n"
    ".size fnps_b, . - fnps_b\n"
    ".type fnps_c,@function\n"
    "fnps_c:\n"
    "  mov $7, %eax\n"
    "  ret\n"
    ".size fnps_c, . - fnps_c\n"
    ".type fnps_d,@function\n"
    "fnps_d:\n"
    "  mov $11, %eax\n"
    "  ret\n"
    ".size fnps_d, . - fnps_d\n"

    ".data\n"
    ".align 8\n"
    ".globl fnps_tab\n"
    "fnps_tab:\n"
    "  .quad 0\n"
    "  .quad 0\n"
    "  .quad 0\n"
    ".text\n"
);

extern void fnps_init(void);
extern void fnps_init_base(void *base);   /* stores at 0x40(base) */
extern long fnps_call(long);

struct slot {
    long pad[8];
    long fn;
};

static struct slot base_slot;

int _start(void)
{
    long sum = 0;
    fnps_init();
    fnps_init_base(&base_slot);
    sum += fnps_call(0);    /* 3 */
    sum += fnps_call(1);    /* 5 */
    sum += fnps_call(2);    /* 7 */
    /* The base+disp slot: the same indirect call path, its target named only
     * by the immediate store. */
    sum += ((long (*)(void))base_slot.fn)();   /* 11 */
    __asm__ volatile("syscall" : : "a"(60L), "D"(sum) : "rcx", "r11", "memory");
    for (;;)
        ;
}