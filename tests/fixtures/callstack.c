/* SPDX-License-Identifier: MIT */
/* callstack: the guest x86-64 call frame is real, not just the wasm call.
 *
 * docs/semantics.md 5: a guest `call` decrements %rsp by 8 and writes the
 * return address at [%rsp]; a matching `ret` reads it back, adds 8 and resumes
 * the caller. A SysV callee may assume %rsp % 16 == 8 at entry and any guest
 * function may read [%rsp] (a backtrace, a thunk, __builtin_return_address),
 * so the lifted run must reproduce both facts exactly.
 *
 * Every probe below is a real assembly function that records, as its first
 * two instructions, the entry %rsp % 16 and the qword at [%rsp]. Its caller
 * stores the address of the instruction after the calling `call` in a global
 * before the call. The C driver then checks that the recorded remainder is 8
 * and that the recorded [%rsp] is that exact address. The checks cover:
 *
 *   - a plain direct call;
 *   - a nested direct call (middle -> leaf), so the pushed frame composes;
 *   - an indirect call through a function pointer (the target is anchored by
 *     a direct call first, because the lifter grows its reachable set from
 *     direct edges);
 *   - a tail call: the target must see the *outer* caller's return address,
 *     because a `jmp` pushes nothing and the callee's `ret` consumes it;
 *   - `ret $24`: the callee pops the return address and drops three stack
 *     argument slots, so the caller's %rsp is restored exactly;
 *   - an indirect jump into the middle of a function that already moved %rsp
 *     for its own locals. This is an intra-function jump, not a new call: it
 *     must not re-run the symbol-entry ABI check against the outer frame.
 *
 * Only match/BAD words and the failure count are printed, never an address:
 * the native build and the lifted build run at different addresses but must
 * agree byte for byte on this transcript, both must print failures=0 and both
 * must exit 0.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 *         -fno-stack-protector -fno-pic
 */
#define SYS_write 1
#define SYS_exit 60

typedef void (*probe_fn)(void);

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static char out[4096];
static unsigned long out_len;

static void flush(void)
{
    syscall3(SYS_write, 1, (long)out, (long)out_len);
    out_len = 0;
}

static void putc_(char c) { out[out_len++] = c; }

static void puts_(const char *s)
{
    unsigned long i = 0;
    while (s[i])
        putc_(s[i++]);
}

static void puthex(unsigned long long v)
{
    int i;
    for (i = 15; i >= 0; i--)
        putc_("0123456789abcdef"[(v >> (i * 4)) & 0xf]);
}

/* Entry-state slots written by the assembly probes. They are global because
 * the top-level asm refers to them by name. */
unsigned long long cs_failures;
unsigned long long cs_want_ra;
unsigned long long cs_want_leaf_ra;
unsigned long long cs_direct_sp, cs_direct_ra;
unsigned long long cs_middle_sp, cs_middle_ra;
unsigned long long cs_leaf_sp, cs_leaf_ra;
unsigned long long cs_indirect_sp, cs_indirect_ra;
unsigned long long cs_tail_bridge_sp, cs_tail_bridge_ra;
unsigned long long cs_tail_target_sp, cs_tail_target_ra;
unsigned long long cs_retimm_sp, cs_retimm_ra;
unsigned long long cs_midjump_sp, cs_midjump_ra;

void cs_direct_entry(void);
void cs_indirect_entry(void);
void cs_leaf(void);
void cs_middle(void);
void cs_tail_bridge(void);
void cs_tail_target(void);
void cs_retimm_entry(void);
void cs_midjump_entry(void);
void cs_call_direct(void);
void cs_call_nested(void);
void cs_call_indirect(void);
void cs_call_tail(void);
void cs_call_retimm(void);
void cs_call_midjump(void);

/* The indirect target is reached through this real function pointer. */
probe_fn volatile cs_indirect_fn = cs_indirect_entry;

/* Record entry %rsp % 16 and [%rsp] in the two named slots, then return. */
#define CS_PROBE(sym, sp, ra)                                                \
    ".globl " sym "\n"                                                       \
    ".type " sym ",@function\n"                                              \
    sym ":\n"                                                                \
    "  mov %rsp, %rax\n"                                                     \
    "  and $15, %eax\n"                                                      \
    "  mov %rax, " sp "(%rip)\n"                                             \
    "  mov (%rsp), %rax\n"                                                   \
    "  mov %rax, " ra "(%rip)\n"                                             \
    "  ret\n"                                                                \
    ".size " sym ", .-" sym "\n"

__asm__(
    CS_PROBE("cs_direct_entry", "cs_direct_sp", "cs_direct_ra")

    /* A direct call with the expected return address in cs_want_ra. */
    ".globl cs_call_direct\n"
    ".type cs_call_direct,@function\n"
    "cs_call_direct:\n"
    "  sub $8, %rsp\n"
    "  lea 1f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call cs_direct_entry\n"
    "1:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_call_direct, .-cs_call_direct\n"

    /* Nested direct calls: wrapper -> middle -> leaf. middle records its own
     * entry frame and names the instruction after its inner call. */
    CS_PROBE("cs_leaf", "cs_leaf_sp", "cs_leaf_ra")
    ".globl cs_middle\n"
    ".type cs_middle,@function\n"
    "cs_middle:\n"
    "  mov %rsp, %rax\n"
    "  and $15, %eax\n"
    "  mov %rax, cs_middle_sp(%rip)\n"
    "  mov (%rsp), %rax\n"
    "  mov %rax, cs_middle_ra(%rip)\n"
    "  sub $8, %rsp\n"
    "  lea 2f(%rip), %rax\n"
    "  mov %rax, cs_want_leaf_ra(%rip)\n"
    "  call cs_leaf\n"
    "2:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_middle, .-cs_middle\n"
    ".globl cs_call_nested\n"
    ".type cs_call_nested,@function\n"
    "cs_call_nested:\n"
    "  sub $8, %rsp\n"
    "  lea 3f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call cs_middle\n"
    "3:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_call_nested, .-cs_call_nested\n"

    /* Indirect call through a function pointer. */
    CS_PROBE("cs_indirect_entry", "cs_indirect_sp", "cs_indirect_ra")
    ".globl cs_call_indirect\n"
    ".type cs_call_indirect,@function\n"
    "cs_call_indirect:\n"
    "  sub $8, %rsp\n"
    "  lea 4f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call *cs_indirect_fn(%rip)\n"
    "4:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_call_indirect, .-cs_call_indirect\n"

    /* Tail call: cs_tail_bridge jmps to cs_tail_target. Both must observe the
     * return address pushed by the one call in cs_call_tail. */
    CS_PROBE("cs_tail_target", "cs_tail_target_sp", "cs_tail_target_ra")
    ".globl cs_tail_bridge\n"
    ".type cs_tail_bridge,@function\n"
    "cs_tail_bridge:\n"
    "  mov %rsp, %rax\n"
    "  and $15, %eax\n"
    "  mov %rax, cs_tail_bridge_sp(%rip)\n"
    "  mov (%rsp), %rax\n"
    "  mov %rax, cs_tail_bridge_ra(%rip)\n"
    "  jmp cs_tail_target\n"
    ".size cs_tail_bridge, .-cs_tail_bridge\n"
    ".globl cs_call_tail\n"
    ".type cs_call_tail,@function\n"
    "cs_call_tail:\n"
    "  sub $8, %rsp\n"
    "  lea 5f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call cs_tail_bridge\n"
    "5:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_call_tail, .-cs_call_tail\n"

    /* ret imm16: three 8-byte argument slots plus the return address. */
    ".globl cs_retimm_entry\n"
    ".type cs_retimm_entry,@function\n"
    "cs_retimm_entry:\n"
    "  mov %rsp, %rax\n"
    "  and $15, %eax\n"
    "  mov %rax, cs_retimm_sp(%rip)\n"
    "  mov (%rsp), %rax\n"
    "  mov %rax, cs_retimm_ra(%rip)\n"
    "  ret $24\n"
    ".size cs_retimm_entry, .-cs_retimm_entry\n"
    ".globl cs_call_retimm\n"
    ".type cs_call_retimm,@function\n"
    "cs_call_retimm:\n"
    "  sub $24, %rsp\n"
    "  lea 6f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call cs_retimm_entry\n"
    "6:\n"
    "  ret\n"
    ".size cs_call_retimm, .-cs_call_retimm\n"

    /* Mid-function indirect jump. The entry block reserves a local slot and
     * clears it, so [%rsp] is no longer the return address, then jumps to its
     * own tail block. That is an intra-function edge: the tail block must run
     * with the outer frame intact and must not be mistaken for a new symbol
     * entry (where the frame check would compare the local slot against the
     * return address and trap reason 8). */
    ".globl cs_midjump_entry\n"
    ".type cs_midjump_entry,@function\n"
    "cs_midjump_entry:\n"
    "  sub $32, %rsp\n"
    "  movq $0, (%rsp)\n"
    "  lea 7f(%rip), %rax\n"
    "  jmp *%rax\n"
    "7:\n"
    "  add $32, %rsp\n"
    "  mov %rsp, %rax\n"
    "  and $15, %eax\n"
    "  mov %rax, cs_midjump_sp(%rip)\n"
    "  mov (%rsp), %rax\n"
    "  mov %rax, cs_midjump_ra(%rip)\n"
    "  ret\n"
    ".size cs_midjump_entry, .-cs_midjump_entry\n"
    ".globl cs_call_midjump\n"
    ".type cs_call_midjump,@function\n"
    "cs_call_midjump:\n"
    "  sub $8, %rsp\n"
    "  lea 8f(%rip), %rax\n"
    "  mov %rax, cs_want_ra(%rip)\n"
    "  call cs_midjump_entry\n"
    "8:\n"
    "  add $8, %rsp\n"
    "  ret\n"
    ".size cs_call_midjump, .-cs_call_midjump\n"

    /* _start is not a C function: the kernel enters with %rsp 16-byte aligned
     * (not the SysV callee state of 8 mod 16), so align it explicitly and call
     * the C driver exactly like a normal caller would. */
    ".globl _start\n"
    ".type _start,@function\n"
    "_start:\n"
    "  and $-16, %rsp\n"
    "  call cs_run\n"
    "  mov %eax, %edi\n"
    "  mov $60, %eax\n"
    "  syscall\n"
    "  ud2\n"
    ".size _start, .-_start\n"
);

static void check(const char *name, unsigned long long sp,
                  unsigned long long ra, unsigned long long want)
{
    puts_(name);
    if (sp == 8)
        puts_(" rsp=8");
    else {
        puts_(" rsp=");
        puthex(sp);
    }
    puts_(ra == want ? " ret=ok\n" : " ret=BAD\n");
    flush();
    if (sp != 8 || ra != want)
        cs_failures++;
}

long cs_run(void)
{
    /* Anchor the indirect target in the reachable set, then test the real
     * indirect edge. */
    cs_indirect_entry();

    cs_call_direct();
    check("direct", cs_direct_sp, cs_direct_ra, cs_want_ra);

    cs_call_nested();
    check("nested_middle", cs_middle_sp, cs_middle_ra, cs_want_ra);
    check("nested_leaf", cs_leaf_sp, cs_leaf_ra, cs_want_leaf_ra);

    cs_call_indirect();
    check("indirect", cs_indirect_sp, cs_indirect_ra, cs_want_ra);

    cs_call_tail();
    check("tail_bridge", cs_tail_bridge_sp, cs_tail_bridge_ra, cs_want_ra);
    check("tail_target", cs_tail_target_sp, cs_tail_target_ra, cs_want_ra);

    cs_call_retimm();
    check("retimm", cs_retimm_sp, cs_retimm_ra, cs_want_ra);

    cs_call_midjump();
    check("midjump", cs_midjump_sp, cs_midjump_ra, cs_want_ra);

    puts_("failures=");
    puthex(cs_failures);
    putc_('\n');
    flush();
    return (long)cs_failures;
}
