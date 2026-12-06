/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_array.c — a static ET_EXEC with real constructors and
 * destructors in .init_array/.fini_array.
 *
 * The fixture is linked with -nostdlib, so there is no libc startup to run the
 * arrays; _start walks both arrays explicitly around its own byte, exactly as
 * crt1.o would. The lifted program's @_start wrapper also calls
 * @x64_init_program before the guest entry, so the constructor is idempotent:
 * the native run sees the explicit call and the lifted run sees the wrapper's
 * call first and the explicit one as a no-op. The destructor is reached
 * explicitly before the exit syscall (an exit does not return, so the wrapper's
 * @x64_fini_program after the guest entry is not the observable path).
 *
 * The constructor entry is a zero-sized `frame_dummy`-shaped stub in `.text`:
 * it calls note_init and tail-jumps to a second zero-sized stub that returns.
 * The destructor entry is the same shape without the tail jump. Neither stub
 * is called by name anywhere, so the only way they enter the lifted set is the
 * lifter's static .init_array/.fini_array discovery.
 *
 * Native, lifted-native and wasm32 must all print the same bytes ("ISF") and
 * exit 0: the constructor runs before _start's own byte and the destructor
 * after it.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
static long xsys(long nr, long a, long b, long c)
{
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

static int init_done;

__attribute__((noinline, used)) static void note_init(void)
{
    if (init_done)
        return;
    init_done = 1;
    xsys(1, 1, (long)"I", 1);
}

__attribute__((noinline, used)) static void note_fini(void)
{
    xsys(1, 1, (long)"F", 1);
}

__asm__(
    ".text\n"
    ".globl init_stub\n"
    ".type init_stub,@function\n"
    "init_stub:\n"
    "  call note_init\n"
    "  jmp tm_stub\n"
    ".size init_stub, 0\n"
    ".globl tm_stub\n"
    ".type tm_stub,@function\n"
    "tm_stub:\n"
    "  ret\n"
    ".size tm_stub, 0\n"
    ".globl fini_stub\n"
    ".type fini_stub,@function\n"
    "fini_stub:\n"
    "  call note_fini\n"
    "  ret\n"
    ".size fini_stub, 0\n"
    ".section .init_array,\"aw\",@init_array\n"
    ".quad init_stub\n"
    ".section .fini_array,\"aw\",@fini_array\n"
    ".quad fini_stub\n"
    ".previous\n"
);

typedef void (*fn_t)(void);
extern fn_t __init_array_start[];
extern fn_t __init_array_end[];
extern fn_t __fini_array_start[];
extern fn_t __fini_array_end[];

void _start(void)
{
    fn_t *p = __init_array_start;
    while (p < __init_array_end) {
        (*p)();
        p++;
    }
    xsys(1, 1, (long)"S", 1);
    p = __fini_array_end;
    while (p > __fini_array_start) {
        p--;
        (*p)();
    }
    xsys(60, 0, 0, 0);
    for (;;)
        ;
}
