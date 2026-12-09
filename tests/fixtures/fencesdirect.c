/* fencesdirect: lfence/mfence/sfence on the *direct* backend, from bytes to
 * output.
 *
 * tests/fixtures/fences.c is the IR chain's leg for the same three encodings
 * (native, lifted native, wasm32 via tests/run.sh 8m). This is the direct
 * backend's leg: the same 0f ae /5,/6,/7 row, but lowered by
 * src/x64/wasm/lower.c6's wl_fence, which emits one explicit wasm nop per fence
 * instead of dropping the instruction (docs/semantics.md 2.12.2 states both
 * backends' semantics in one place).
 *
 * What the fixture pins, per record, is the *observable* outcome of the shape the
 * fence appears in rather than the fence itself (a fence changes no value a
 * single-threaded guest can read):
 *
 *   - a store, the fence, then the load that reads the store back;
 *   - the fence inside a loop body whose back edge is a branch, so the block
 *     model has to keep the fence in the middle of a block and the loop edge
 *     intact (8 iterations, a sum that must come out exact);
 *   - lfence between two loads whose results are added;
 *   - mfence, then a `cmpl` + `jne` whose taken edge is decided by the loaded
 *     word: the branch after the fence must still see the store before it;
 *   - the three fences between a known `cmp` and the `setcc`s that read it, so a
 *     fence that wrote a flag would change the record;
 *   - the three fences between two known register writes and their reads;
 *   - two stores with a fence between them, then both loads;
 *   - the ModRM.r/m = 1 spellings (0f ae e9/f1/f9) and the REX.B spellings
 *     (41 0f ae e8/f0/f8), which hardware executes as the same three fences.
 *
 * Every record is printed as "tag ok" or "tag BAD", and the exit status is 0
 * only when all of them pass, so the native run is the oracle: tests/run.sh's
 * d6_case compares the direct module's stdout and exit status with it byte for
 * byte. The encodings are written as .byte so the bytes are this file's choice
 * and not gcc's.
 */
#define SYS_write 1
#define SYS_exit 60

static long sys_write(const char *p, unsigned long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned long slen(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    return n;
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    sys_write(label, slen(label));
    if (ok) {
        sys_write(" ok\n", 4);
    } else {
        sys_write(" BAD\n", 5);
        failures++;
    }
}

/* The two store/load targets, volatile so the reload is a real access. */
static volatile unsigned int shared;
static volatile unsigned int shared2;

/* store -> sfence -> the load that reads it back */
static unsigned int store_sfence_load(unsigned int v)
{
    unsigned int got = 0;
    __asm__ volatile (
        "movl %1, shared(%%rip)\n\t"
        ".byte 0x0f,0xae,0xf8\n\t"           /* sfence */
        "movl shared(%%rip), %0\n\t"
        : "=r"(got)
        : "r"(v)
        : "memory");
    return got;
}

/* The fence inside a loop body: store, sfence, reload, and a back edge that is
 * a real conditional branch. A fence that changed the word, or that made the
 * block model lose the loop edge, changes the sum or the iteration count. */
static unsigned int fence_loop(unsigned int n)
{
    unsigned int sum = 0;
    unsigned int i = 0;
    while (i < n) {
        unsigned int want = i * 0x01010101u;
        unsigned int got = 0;
        __asm__ volatile (
            "movl %1, shared(%%rip)\n\t"
            ".byte 0x0f,0xae,0xf8\n\t"       /* sfence */
            "movl shared(%%rip), %0\n\t"
            : "=r"(got)
            : "r"(want)
            : "memory");
        if (got != want)
            return 0xffffffffu;
        sum = sum + got;
        i++;
    }
    return sum;
}

/* lfence between two loads whose results are added */
static unsigned int lfence_between_loads(unsigned int a, unsigned int b)
{
    unsigned int r = 0;
    shared = a;
    shared2 = b;
    __asm__ volatile (
        "movl shared(%%rip), %%eax\n\t"
        ".byte 0x0f,0xae,0xe8\n\t"           /* lfence */
        "addl shared2(%%rip), %%eax\n\t"
        "movl %%eax, %0\n\t"
        : "=r"(r)
        :
        : "rax", "memory");
    return r;
}

/* mfence, then a `cmpl` + `jne` whose taken edge reads the word the store
 * before the fence wrote */
static int mfence_then_branch(unsigned int v)
{
    unsigned int r = 0;
    __asm__ volatile (
        "movl %1, shared(%%rip)\n\t"
        ".byte 0x0f,0xae,0xf0\n\t"           /* mfence */
        "cmpl %1, shared(%%rip)\n\t"
        "jne 1f\n\t"
        "movl $1, %0\n\t"
        "jmp 2f\n\t"
        "1:\n\t"
        "movl $0, %0\n\t"
        "2:\n\t"
        : "=r"(r)
        : "r"(v)
        : "cc", "memory");
    return (int)(r & 1u);
}

/* The three fences between a known `cmp` and the setcc's that read it: a fence
 * that wrote a flag turns the record into BAD. */
static int fence_keeps_flags(void)
{
    unsigned int zf = 0;
    unsigned int cf = 0;
    __asm__ volatile (
        "movl $0x11223344, %%eax\n\t"
        "cmpl $0x11223344, %%eax\n\t"        /* ZF = 1, CF = 0 */
        ".byte 0x0f,0xae,0xe8\n\t"           /* lfence */
        ".byte 0x0f,0xae,0xf0\n\t"           /* mfence */
        ".byte 0x0f,0xae,0xf8\n\t"           /* sfence */
        "sete %b0\n\t"
        "setc %b1\n\t"
        : "=r"(zf), "=r"(cf)
        :
        : "rax", "cc", "memory");
    return (zf & 1u) == 1u && (cf & 1u) == 0u;
}

/* The three fences between two known register writes and their reads. */
static int fence_keeps_registers(void)
{
    unsigned long a = 0;
    unsigned long b = 0;
    __asm__ volatile (
        "movl $0x11223344, %%eax\n\t"
        "movl $0x88776655, %%ebx\n\t"
        ".byte 0x0f,0xae,0xe8\n\t"           /* lfence */
        ".byte 0x0f,0xae,0xf0\n\t"           /* mfence */
        ".byte 0x0f,0xae,0xf8\n\t"           /* sfence */
        "movl %%eax, %k0\n\t"
        "movl %%ebx, %k1\n\t"
        : "=r"(a), "=r"(b)
        :
        : "rax", "rbx", "memory");
    return a == 0x11223344ul && b == 0x88776655ul;
}

/* Two stores with an sfence between them, then both loads: the order the guest
 * wrote must be the order it reads back. */
static int fence_store_order(void)
{
    unsigned int a = 0;
    unsigned int b = 0;
    __asm__ volatile (
        "movl $0x11111111, shared(%%rip)\n\t"
        ".byte 0x0f,0xae,0xf8\n\t"           /* sfence */
        "movl $0x22222222, shared2(%%rip)\n\t"
        ".byte 0x0f,0xae,0xf8\n\t"           /* sfence */
        "movl shared(%%rip), %0\n\t"
        "movl shared2(%%rip), %1\n\t"
        : "=r"(a), "=r"(b)
        :
        : "memory");
    return a == 0x11111111u && b == 0x22222222u;
}

/* ModRM.r/m = 1: `0f ae e9/f1/f9` are lfence/mfence/sfence with the r/m field
 * ignored, so the same three fences must leave the word alone. */
static int fence_rm1(void)
{
    unsigned int got = 0;
    __asm__ volatile (
        "movl $0x5a5a5a5a, shared(%%rip)\n\t"
        ".byte 0x0f,0xae,0xe9\n\t"           /* lfence, r/m = 1 */
        ".byte 0x0f,0xae,0xf1\n\t"           /* mfence, r/m = 1 */
        ".byte 0x0f,0xae,0xf9\n\t"           /* sfence, r/m = 1 */
        "movl shared(%%rip), %0\n\t"
        : "=r"(got)
        :
        : "memory");
    return got == 0x5a5a5a5au;
}

/* REX.B in front of the same three: `41 0f ae e8/f0/f8` (the prefix extends an
 * r/m field the fence does not use, so it is still the same instruction). */
static int fence_rexb(void)
{
    unsigned int got = 0;
    __asm__ volatile (
        "movl $0xa5a5a5a5, shared(%%rip)\n\t"
        ".byte 0x41,0x0f,0xae,0xe8\n\t"      /* lfence */
        ".byte 0x41,0x0f,0xae,0xf0\n\t"      /* mfence */
        ".byte 0x41,0x0f,0xae,0xf8\n\t"      /* sfence */
        "movl shared(%%rip), %0\n\t"
        : "=r"(got)
        :
        : "memory");
    return got == 0xa5a5a5a5u;
}

void _start(void)
{
    rec("fence_store_load", store_sfence_load(0x89abcdefu) == 0x89abcdefu);
    /* 8 iterations of 0x01010101*i: 0x01010101 * 28 = 0x1c1c1c1c (wraps). */
    rec("fence_loop", fence_loop(8) == 0x1c1c1c1cu);
    rec("fence_lfence_loads", lfence_between_loads(0x01020304u, 0x05060708u)
                                  == 0x06080a0cu);
    rec("fence_mfence_branch", mfence_then_branch(0x13579bdfu) == 1);
    rec("fence_flags", fence_keeps_flags());
    rec("fence_registers", fence_keeps_registers());
    rec("fence_store_order", fence_store_order());
    rec("fence_rm1", fence_rm1());
    rec("fence_rexb", fence_rexb());

    long status = failures == 0 ? 0 : 1;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(status)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
