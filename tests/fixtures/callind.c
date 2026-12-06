/* callind.c -- the indirect call differential (FF /2).
 *
 * `call *r/m64` is the only way a static binary reaches a function it did not
 * name at the call site: switch tables, vtable/ops structs, callbacks and the
 * memcpy-family IFUNCs all use it. The target is a runtime guest address, so
 * the lifted call has to map an address to a lifted function at run time.
 *
 * The fixture covers the operand shapes the decoder can hand the lowering --
 * `call *tab(,%rax,8)` (base + scaled index, the switch-table form),
 * `call *8(%rbx)` (a function pointer inside an object), `call *%r10` (a plain
 * register) and a call target that is itself a memory operand recomputed each
 * iteration -- and it keeps every callee in the same lifted binary so the
 * dispatcher has to find it. Each callee returns a value only it can produce,
 * and the record also prints the caller's own state across the call, so a
 * clobbered register or a broken guest call frame is a byte difference.
 *
 * The recursion case pins the guest frame: a function that calls itself through
 * a pointer must still see its own arguments after the inner call returns.
 */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;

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

static void rec(u64 id, u64 v)
{
    char b[34];
    hx16(id, b);
    b[16] = ' ';
    hx16(v, b + 17);
    b[33] = '\n';
    put(b, 34);
}

static u64 f_add(u64 x) { return x + 1; }
static u64 f_mul(u64 x) { return x * 3; }
static u64 f_xor(u64 x) { return x ^ 0xa5a5a5a5a5a5a5a5ULL; }
static u64 f_neg(u64 x) { return (u64)0 - x; }

/* volatile, so gcc cannot devirtualise the calls below */
static u64 (* const volatile tab[4])(u64) = { f_add, f_mul, f_xor, f_neg };

struct ops {
    u64 pad;
    u64 (*fn)(u64);
};

static const struct ops obj = { 0xdeadbeef, f_mul };

/* A callee that calls through a pointer itself, so the dispatcher runs inside a
 * lifted callee and not only from _start. */
static u64 (* const volatile inner)(u64) = f_add;
static u64 outer(u64 x) { return inner(x) * 2; }

/* Self-recursion through a function pointer: the guest frame has to survive. */
static u64 (* volatile self)(u64, u64);
static u64 rec2(u64 n, u64 acc)
{
    if (n == 0)
        return acc;
    return self(n - 1, acc + n);
}

int _start(void)
{
    u64 i;
    for (i = 0; i < 4; i++) {
        u64 before = 0x1111111111111111ULL * (i + 1);
        u64 r = tab[i](0x1000 + i);
        rec(i + 1, r);
        rec(0x10 + i, before);   /* the caller's own value across the call */
    }
    {
        u64 (* volatile fp)(u64) = f_xor;
        rec(0x20, fp(0));
        rec(0x21, outer(7));
    }
    {
        struct ops o = obj;
        rec(0x22, o.fn(5));
        /* the same pointer reached through a register, not a memory operand */
        u64 (*fp)(u64) = o.fn;
        __asm__ volatile ("" : "+r"(fp));
        rec(0x23, fp(9));
    }
    self = rec2;
    rec(0x24, self(10, 0));
    long ret;
    __asm__ volatile ("syscall" : "=a"(ret) : "a"((long)SYS_exit), "D"(0L)
        : "rcx", "r11", "memory");
    __builtin_unreachable();
}