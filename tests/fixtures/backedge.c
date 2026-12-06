/* SPDX-License-Identifier: MIT */
/* tests/fixtures/backedge.c — a lifted function whose first instruction is
 * also a branch target. This is the shape the LLVM verifier rejects with
 * "Entry block to function must not have predecessors!" when the emitter puts
 * the guest `L<addr>` label directly at the top of the function body.
 *
 * `backedge_entry` is the simplest form: the loop head IS the symbol entry, so
 * the `jg 1b` back edge targets the function's first instruction.
 * `backedge_call` only prepares the accumulator and tail-jumps to it, which
 * both seeds it as a lifted entry and keeps the C call site arg-free.
 *
 * `backedge_container` is the uya-agent _dl_mcount shape: one sized symbol
 * whose first 6 bytes are a cold prologue that must never run, followed by two
 * instruction-boundary fragments (`+6` and the byte after fragment A's ret).
 * `backedge_entryA` / `backedge_entryB` tail-jump into those fragments, so each
 * becomes its own lifted entry (the mid-function rule), and both fragments end
 * in a back edge to their own first instruction. That gives one containing
 * symbol with two lifted fragments, both of them entry blocks that would have
 * a predecessor without the dedicated synthetic entry block.
 *
 * Native and lifted runs must agree: 15 (whole-function loop) + 10 (fragment A,
 * five iterations of +2) + 12 (fragment B, four iterations of +3) leaves 42 as
 * the exit status only when every fragment ran exactly once and no cold
 * prologue ran.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
__asm__(
    ".text\n"
    /* A plain symbol entry whose first instruction is a back-edge target. */
    ".globl backedge_entry\n"
    ".type backedge_entry,@function\n"
    "backedge_entry:\n"
    "1:\n"
    "  add %edi, %eax\n"
    "  dec %edi\n"
    "  jg 1b\n"
    "  ret\n"
    ".size backedge_entry, . - backedge_entry\n"
    ".globl backedge_call\n"
    ".type backedge_call,@function\n"
    "backedge_call:\n"
    "  mov $5, %edi\n"
    "  xor %eax, %eax\n"
    "  jmp backedge_entry\n"
    ".size backedge_call, . - backedge_call\n"

    /* Two mid-function fragments, both starting on an instruction boundary
     * inside one sized symbol, both with a back edge to their first byte. */
    ".type backedge_container,@function\n"
    "backedge_container:\n"
    "  mov $0x7fffffff, %eax\n"       /* cold prologue, must not run */
    "  nop\n"
    "backedge_fragA:\n"            /* NOTYPE: fragment A address */
    "2:\n"                             /* fragment A: container+6 */
    "  add $2, %edx\n"
    "  dec %edi\n"
    "  jg 2b\n"
    "  mov %edx, %eax\n"
    "  ret\n"
    "backedge_fragB:\n"            /* NOTYPE: fragment B address */
    "3:\n"                             /* fragment B: after fragment A's ret */
    "  add $3, %eax\n"
    "  dec %edi\n"
    "  jg 3b\n"
    "  ret\n"
    ".size backedge_container, . - backedge_container\n"

    ".globl backedge_entryA\n"
    ".type backedge_entryA,@function\n"
    "backedge_entryA:\n"
    "  xor %edx, %edx\n"
    "  jmp 2b\n"
    ".size backedge_entryA, . - backedge_entryA\n"

    ".globl backedge_entryB\n"
    ".type backedge_entryB,@function\n"
    "backedge_entryB:\n"
    "  xor %eax, %eax\n"
    "  jmp 3b\n"
    ".size backedge_entryB, . - backedge_entryB\n"
);

extern int backedge_call(void);
extern int backedge_entryA(int count);
extern int backedge_entryB(int count);

void _start(void)
{
    long rc;
    int whole = backedge_call();      /* 15 */
    int frag_a = backedge_entryA(5);  /* 10 */
    int frag_b = backedge_entryB(4);  /* 12 */
    int ok = whole == 15 && frag_a == 10 && frag_b == 12;
    __asm__ volatile("syscall"
                     : "=a"(rc)
                     : "a"(60L), "D"((long)(ok ? 42 : 1))
                     : "rcx", "r11", "memory");
    for (;;)
        ;
}
