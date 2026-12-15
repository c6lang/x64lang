/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ifunc_parity.c — a static non-PIE IFUNC resolver that needs
 * SysV entry parity.
 *
 * build: gcc -nostdlib -static -no-pie -fno-pic -O1 -fno-omit-frame-pointer
 *        -fcf-protection=none -fno-stack-protector
 *        tests/fixtures/ifunc_parity.c -o ifunc_parity
 *
 * The direct backend's wrapper calls every IFUNC resolver before _start. Its
 * host frame must enter with rsp % 16 == 8 like a call; otherwise the resolver's
 * `push %rbp` leaves rbp % 16 == 8 and its aligned vector spill (`movaps`)
 * traps reason 6. The resolver records %rbp's low nibble, and _start exits 0
 * only when the resolver selected the implementation and the parity was 0.
 * There is no native oracle because a static non-PIE link has no loader to
 * apply the IRELATIVE slot; the direct backend's own wrapper fills it.
 */
#define SYS_exit 60

typedef float v4f __attribute__((vector_size(16)));

static volatile v4f sink;
static volatile long seen_parity = 0x55;

__attribute__((noinline)) static void spill(v4f *p)
{
    sink = *p;
}

static long impl_one(long x)
{
    return x + 1;
}

static void *pick(void)
{
    v4f v = {1.0f, 2.0f, 3.0f, 4.0f};
    spill(&v);
    unsigned long par;
    __asm__ volatile("movq %%rbp, %0\n\tandq $15, %0" : "=r"(par) :: "memory");
    seen_parity = (long)par;
    return (void *)impl_one;
}

long add_one(long) __attribute__((ifunc("pick")));

static __attribute__((noreturn)) void exit_now(long code)
{
    __asm__ volatile("syscall"
                     :
                     : "a"((long)SYS_exit), "D"(code)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}

void _start(void)
{
    long r = add_one(41);
    exit_now(r == 42 && seen_parity == 0 ? 0 : 1);
}
