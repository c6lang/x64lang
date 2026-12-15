/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_parity.c — a DSO constructor that needs SysV entry parity.
 *
 * build: gcc -shared -fPIC -O1 -nostdlib -fno-omit-frame-pointer
 *        -fcf-protection=none -fno-stack-protector -Wl,-z,nopack-relative-relocs
 *        -Wl,-soname,libinitparity.so tests/fixtures/init_parity.c
 *
 * The direct backend's wrapper calls every DT_INIT_ARRAY constructor before the
 * guest entry, as an ordinary SysV function: a real `call` gives the callee
 * rsp % 16 == 8. It invokes the wasm body with WG_EXPECT 0 (the host-frame
 * sentinel), so it must subtract the 8-byte return-address parity itself.
 *
 * The constructor keeps a 16-byte vector live across a noinline call and takes
 * its address, so gcc -O1 spills it with `movaps` to a frame slot it assumes is
 * 16-byte aligned. It also records %rbp's low nibble after its prologue. With
 * an un-biased host call rsp enters 16-byte aligned, `push %rbp` leaves
 * rbp % 16 == 8, and the aligned SSE spill traps reason 6 — the exact first
 * trap of the lifted Chromium slices. With the parity fixed the constructor
 * prints `PARITY 0` and sets ctor_ran for init_parity_value().
 */
typedef long i64;
typedef unsigned long u64;
typedef float v4f __attribute__((vector_size(16)));

static volatile v4f sink;
static volatile i64 ctor_ran;

static i64 sys_write(i64 fd, const void *buf, u64 n)
{
    i64 ret;
    __asm__ volatile("syscall"
                     : "=a"(ret)
                     : "a"(1L), "D"(fd), "S"(buf), "d"(n)
                     : "rcx", "r11", "memory");
    return ret;
}

__attribute__((noinline)) static void spill(v4f *p)
{
    sink = *p;
}

__attribute__((noinline, used)) static void init_parity_ctor(void)
{
    v4f v = {1.0f, 2.0f, 3.0f, 4.0f};
    spill(&v);
    u64 par;
    __asm__ volatile("movq %%rbp, %0\n\tandq $15, %0" : "=r"(par) :: "memory");
    char b[10] = {'P', 'A', 'R', 'I', 'T', 'Y', ' ',
                  (char)('0' + (par & 15)), '\n', 0};
    sys_write(1, b, 9);
    ctor_ran = 1;
}

__attribute__((section(".init_array"), used))
static void (*const init_parity_slot)(void) = init_parity_ctor;

long init_parity_value(void)
{
    return ctor_ran ? 42 : 7;
}
