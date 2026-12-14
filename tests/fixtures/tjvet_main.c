/* SPDX-License-Identifier: MIT */
/* tests/fixtures/tjvet_main.c -- the program half of the tjvet differential:
 * reachable code that materialises an address the loader's own tables place
 * inside another module's instruction.
 *
 * The value is not a guess about where the DSO lands; it is the program model's
 * rule spelled out. link_assign_bases (x64/link.c6) starts its cursor at
 * MODULE_BASE 0x10000000, gives the first module -- this PIE, an ET_DYN -- that
 * address, and advances by max(page-rounded image size, MODULE_SLOT 0x1000000).
 * This program is a few KB, so libtjvet.so is the second module and lands at
 * 0x11000000; tjvet_host is at its vaddr 0x1000, so 0x11000000 + 0x1001 is the
 * byte one past the `mov` opcode inside it. tests/insns.sh asserts that
 * `--stats` reports a refused synthesis at exactly that address, so if the base
 * rule ever moves, this fixture fails loudly instead of stopping testing
 * anything.
 *
 * Two properties are asserted rather than assumed:
 *
 *   - the named constant is only *stored and tested for its low bit*; nothing
 *     dereferences it, so it cannot influence the program's behaviour on any of
 *     the three paths. A value that happens to look like a code address must not
 *     create a function.
 *   - tjvet_host is also *called*, through its PLT stub, with %eax poisoned
 *     first. The callee's first instruction overwrites %eax, so a lift that
 *     resumed anywhere inside that instruction -- or that lost the real entry --
 *     would return the poison instead of 0xffffe964. That is what makes the
 *     mid-instruction byte's two roles (refused entry, live operand) observable
 *     in stdout rather than only in the diagnostics.
 *
 * No libc: _start does its own two syscalls, so what the native run and the two
 * lifted ones print is exactly the record and the status below. */
#define SYS_write 1
#define SYS_exit 60

#ifndef TJVET_NAMED
#define TJVET_NAMED 0x11001001u
#endif

/* tjvet_host's own `mov $0xffffe964,%eax`, as the 64-bit value it leaves in
 * %rax. Any other value means the call did not enter at the function's first
 * instruction. */
#define TJVET_HOST_RET 0xffffe964L
#define TJVET_POISON 0xdeadbeefL

extern long tjvet_add(long a, long b);
extern long tjvet_host(long a, long b);

static void put(const char *tag, long v)
{
    char buf[64];
    long n = 0;
    long rc;
    while (tag[n] != 0)
        buf[n] = tag[n], n++;
    if (v < 0) {
        buf[n++] = '-';
        v = -v;
    }
    char digits[24];
    int d = 0;
    do {
        digits[d++] = (char)('0' + (int)(v % 10));
        v /= 10;
    } while (v != 0);
    while (d > 0)
        buf[n++] = digits[--d];
    buf[n++] = '\n';
    __asm__ volatile ("syscall"
                      : "=a"(rc)
                      : "a"((long)SYS_write), "D"(1L), "S"(buf), "d"(n)
                      : "rcx", "r11", "memory");
    (void)rc;
}

static void exit_now(long code)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

/* Call the export through its PLT stub with the destination register poisoned.
 * %rbx is listed as clobbered because the callee's second instruction is a
 * `neg %ebx` (libcap's next instruction, kept so the byte pattern above the
 * named one is the real shape); listing it makes the compiler save it, which is
 * exactly what a C caller of that asm function has to do. */
static long host_probe(long a, long b)
{
    long r = TJVET_POISON;
    __asm__ volatile ("movl $0xdeadbeef, %%eax\n\t"
                      "call tjvet_host\n\t"
                      : "=a"(r)
                      : "D"(a), "S"(b)
                      : "rbx", "rcx", "r11", "memory");
    return r;
}

void _start(void)
{
    /* volatile: -O1 has to keep the store, and the store is the instruction the
     * lifter reads as an address materialisation (`movl $0x11001001,0x6c(%rsp)`
     * -- the C7 /0 memory form that lf_seed_code_ref seeds from). */
    volatile unsigned int named = TJVET_NAMED;
    long sum = tjvet_add(40, 2);
    unsigned int low = named & 1u;
    long host = host_probe(1, 2);
    put("sum=", sum);
    put("host=", host);
    /* 40 + 2 through the cross-module PLT, the named value read back so it
     * cannot be folded away, and the poisoned call returning the callee's own
     * immediate. Any lost edge changes one of the three. */
    exit_now(sum == 42 && low == 1u && host == TJVET_HOST_RET ? 42 : 1);
    for (;;)
        ;
}
