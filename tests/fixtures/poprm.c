/* poprm: `8F /0` pop r/m, the ModRM form of pop, plus the stack-width rules.
 *
 * The form that needs real evidence is the memory destination. Hardware loads
 * the slot at the *old* RSP, increments RSP, and only then computes the
 * destination's effective address from the incremented RSP (Intel SDM, POP:
 * "the POP instruction computes the effective address of the operand after it
 * increments the ESP register"). So `popq 8(%rsp)` stores at old_rsp + 16, not
 * at old_rsp + 8. A pre-increment implementation writes a *different slot*, so
 * every probe prints the whole scratch stack together with the RSP delta and
 * the differential test compares those bytes with the CPU's.
 *
 *   popq 8(%rsp)    8d...: load [S], rsp = S+8, store at S+16
 *   popw 8(%rsp)    same order at the 16-bit slot width: load [S..S+2),
 *                   rsp = S+2, store 2 bytes at S+10
 *   8f c0           pop r/m with mod=3, the register encoding of pop
 *   66 8f c0        pop r/m16 into a register: rsp += 2, only ax is written
 *
 * The probes switch RSP to a scratch stack and restore it inside the same asm
 * block. Every address in those blocks is absolute (RIP-relative), so nothing
 * depends on the stack pointer while it points at the scratch area.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit 60

/* One write(2) call: the fixture never links a libc. */
static void write_all(const char *p, long n)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
}

static void put_hex(unsigned long v)
{
    char buf[17];
    int i = 0;
    while (i < 16) {
        unsigned long nib = (v >> (unsigned long)(60 - 4 * i)) & 0xfUL;
        buf[i] = "0123456789abcdef"[nib];
        i = i + 1;
    }
    buf[16] = '\n';
    write_all(buf, 17);
}

#define REPORT(tag, value) \
    do { \
        write_all((tag), (long)(sizeof(tag) - 1)); \
        put_hex(value); \
    } while (0)

/* The scratch stack, the saved RSP and the RSP the pop left behind. The asm
 * blocks refer to them by name, so they must keep their symbols (used) and the
 * blocks themselves use RIP-relative addressing only. */
static unsigned long g_stk[8] __attribute__((aligned(8), used));
static unsigned long g_save_rsp __attribute__((used));
static unsigned long g_new_rsp __attribute__((used));
static unsigned long g_out __attribute__((used));
static unsigned long g_out2 __attribute__((used));

/* 8f 44 24 08 = popq 8(%rsp): the popped word comes from the old RSP and the
 * destination address from the incremented one. */
static void pop_mem64(void)
{
    __asm__ volatile (
        "movq %%rsp, g_save_rsp(%%rip)\n\t"
        "leaq g_stk(%%rip), %%rsp\n\t"
        "popq 8(%%rsp)\n\t"
        "movq %%rsp, g_new_rsp(%%rip)\n\t"
        "movq g_save_rsp(%%rip), %%rsp\n\t"
        ::: "memory", "cc");
}

/* 66 8f 44 24 08 = popw 8(%rsp): same order, two-byte slot, RSP += 2. */
static void pop_mem16(void)
{
    __asm__ volatile (
        "movq %%rsp, g_save_rsp(%%rip)\n\t"
        "leaq g_stk(%%rip), %%rsp\n\t"
        "popw 8(%%rsp)\n\t"
        "movq %%rsp, g_new_rsp(%%rip)\n\t"
        "movq g_save_rsp(%%rip), %%rsp\n\t"
        ::: "memory", "cc");
}

/* 66 48 8f 44 24 08 = 0x66 + REX.W pop r/m64 8(%rsp). REX.W overrides the
 * 66H operand-size prefix, so this is the eight-byte form, not the 16-bit one
 * (the RSP delta printed below is what says so). The assembler will not spell
 * it, so the bytes are written directly. */
static void pop_mem64_rexw(void)
{
    __asm__ volatile (
        "movq %%rsp, g_save_rsp(%%rip)\n\t"
        "leaq g_stk(%%rip), %%rsp\n\t"
        ".byte 0x66, 0x48, 0x8f, 0x44, 0x24, 0x08\n\t"
        "movq %%rsp, g_new_rsp(%%rip)\n\t"
        "movq g_save_rsp(%%rip), %%rsp\n\t"
        ::: "memory", "cc");
}

/* 8f c0 = popq %rax (mod=3), the register encoding of pop r/m. The assembler
 * spells `popq %rax` as 58, so the ModRM form is written as bytes. */
static void pop_reg64(void)
{
    __asm__ volatile (
        "movabsq $0x1111222233334444, %%rax\n\t"
        "movabsq $0x0f0f0f0f0f0f0f0f, %%rbx\n\t"
        "pushq %%rbx\n\t"
        ".byte 0x8f, 0xc0\n\t"        /* popq %rax */
        "movq %%rax, g_out(%%rip)\n\t"
        "movq %%rbx, g_out2(%%rip)\n\t"
        ::: "rax", "rbx", "memory", "cc");
}

/* 66 8f c0 = popw %ax: the slot is two bytes and only ax is written, so the
 * upper 48 bits of rax survive. The 8-byte push and the 2-byte pop are
 * rebalanced inside the block. */
static void pop_reg16(void)
{
    __asm__ volatile (
        "movabsq $0x1111222233334444, %%rax\n\t"
        "movabsq $0x0f0f0f0f0f0f0f0f, %%rbx\n\t"
        "pushq %%rbx\n\t"
        ".byte 0x66, 0x8f, 0xc0\n\t"  /* popw %ax */
        "addq $6, %%rsp\n\t"
        "movq %%rax, g_out(%%rip)\n\t"
        ::: "rax", "rbx", "memory", "cc");
}

int _start(void)
{
    /* ---- popq 8(%rsp): the destination EA uses the incremented RSP. ---- */
    g_stk[0] = 0x1111111111111111UL;
    g_stk[1] = 0x2222222222222222UL;
    g_stk[2] = 0x3333333333333333UL;
    g_stk[3] = 0x4444444444444444UL;
    pop_mem64();
    REPORT("pm64-0", g_stk[0]);
    REPORT("pm64-1", g_stk[1]);
    REPORT("pm64-2", g_stk[2]);
    REPORT("pm64-3", g_stk[3]);
    REPORT("pm64-r", (g_new_rsp - (unsigned long)g_stk));

    /* ---- popw 8(%rsp): two-byte slot, RSP += 2, then the EA. ---- */
    g_stk[0] = 0x1111222233334444UL;
    g_stk[1] = 0x9999888877776666UL;
    g_stk[2] = 0x5555666677778888UL;
    pop_mem16();
    REPORT("pm16-0", g_stk[0]);
    REPORT("pm16-1", g_stk[1]);
    REPORT("pm16-2", g_stk[2]);
    REPORT("pm16-r", (g_new_rsp - (unsigned long)g_stk));

    /* ---- 0x66 + REX.W: REX.W wins, so the slot stays eight bytes. ---- */
    g_stk[0] = 0x1111222233334444UL;
    g_stk[1] = 0x9999888877776666UL;
    g_stk[2] = 0x5555666677778888UL;
    pop_mem64_rexw();
    REPORT("pw64-1", g_stk[1]);
    REPORT("pw64-2", g_stk[2]);
    REPORT("pw64-r", (g_new_rsp - (unsigned long)g_stk));

    /* ---- the register form of the same opcode. ---- */
    g_out = 0;
    g_out2 = 0;
    pop_reg64();
    REPORT("pr64-a", g_out);
    REPORT("pr64-b", g_out2);
    g_out = 0;
    pop_reg16();
    REPORT("pr16-a", g_out);

    /* The status is fixed on purpose: the values above are what the test
     * compares, through stdout. */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(42L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
