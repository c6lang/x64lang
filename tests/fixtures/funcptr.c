/* funcptr: one supported implementation and one AVX implementation of the
 * same add, chosen through a function pointer.
 *
 *   op_sse2  plain integer add: SSE2-era code this front end implements
 *            completely, so --lift-all must lift it into the dispatcher.
 *   op_avx   the same result after a VEX-encoded vpermilps, written as
 *            explicit .byte so the instruction bytes do not depend on what
 *            gcc does around them. vpermilps lives in the 0f 3a map, outside
 *            the VEX subset this lifter implements, so --lift-all must report
 *            this function skipped (never guessed) and a call to it must be
 *            the dispatcher's reason-4 trap.
 *
 * _start calls whichever the global selector names, through a function
 * pointer, so neither implementation is statically reachable: only the whole
 * program survey (--lift-all) puts the supported one in the dispatcher.
 *
 * FUNCPTR_CALL_AVX=0 runs op_sse2 (the lifted program prints 5 and exits 0,
 * exactly like the native binary); FUNCPTR_CALL_AVX=1 runs op_avx (the native
 * binary still prints 5, the lifted one must trap reason 4 at op_avx).
 *
 * build: gcc -nostdlib -static -no-pie -O1 ... [-DFUNCPTR_CALL_AVX=1]
 */
#define SYS_write 1
#define SYS_exit 60

#ifndef FUNCPTR_CALL_AVX
#define FUNCPTR_CALL_AVX 0
#endif

static int op_sse2(int a, int b)
{
    return a + b;
}

/* noinline/used: both implementations must survive even though only one is
 * called, because the fixture is about the whole-program survey. */
__attribute__((noinline, used)) static int op_avx(int a, int b)
{
    int r;
    __asm__ volatile (
        ".byte 0xc4, 0xe3, 0x79, 0x04, 0xc1, 0x01\n"  /* vpermilps $1,%xmm1,%xmm0 */
        "movl %1, %0\n\t"
        "addl %2, %0\n\t"
        : "=&a"(r)
        : "D"(a), "S"(b)
        : "xmm0", "xmm1");
    return r;
}

typedef int (*binop)(int, int);

/* volatile: the choice has to happen at run time through the pointer, not be
 * folded into one direct call by the compiler. */
static volatile int selector = FUNCPTR_CALL_AVX;

void _start(void)
{
    char out[2];
    long ret;
    binop f = selector != 0 ? op_avx : op_sse2;
    out[0] = (char)('0' + (char)f(2, 3));
    out[1] = '\n';
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(out),
                        "d"(2L)
                      : "rcx", "r11", "memory");
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
