/* SPDX-License-Identifier: MIT */
/* demo/rtld-m1/mainstub.c -- the stub main program of the runtime-loader E2E
 * demo.
 *
 * It is a DSO with one constructor, because `x64lang --module` lifts a DSO
 * with no entry point: the loader runs the module's init_array, and this
 * constructor is what that init_array calls.  Inside it the *real* lift path
 * is exercised end to end:
 *
 *   dlopen("libfoo.so", RTLD_NOW)   -> the lifter maps the PLT call to
 *                                      @__x64_dlopen, which under -DX64_RTLD
 *                                      asks the host through
 *                                      env.__x64_host_load_module
 *   dlsym(handle, "foo")            -> the loader's appended symbol rows
 *   foo(7, 5)                       -> the import table / slot map, i.e. a
 *                                      call_indirect into libfoo's wasm module
 *   write(1, "foo(7,5)=12\n", 11)   -> raw syscall (no libc in a -nostdlib
 *                                      DSO), so the value has to come back
 *                                      through the lifted code to be printed.
 *
 * The string literals live in this module's image, which the host copies into
 * the shared memory before it installs the image window (see host.mjs), so the
 * write buffer is really read out of guest memory. */

extern void *dlopen(const char *path, int flags);
extern void *dlsym(void *handle, const char *name);

/* No libc: the syscall instruction is what the lifter recognises. */
static long sys3(long nr, long a, long b, long c)
{
    long r;

    __asm__ volatile("syscall" : "=a"(r) : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}

#define SAY(fd, s) sys3(1, (fd), (long)(s), (long)(sizeof(s) - 1))

__attribute__((constructor)) static void rtld_m1_probe(void)
{
    void *h;
    int (*f)(int, int);
    int v;

    h = dlopen("libfoo.so", 2 /* RTLD_NOW */);
    if (h == 0) {
        SAY(2, "dlopen(\"libfoo.so\") failed\n");
        return;
    }
    f = (int (*)(int, int))dlsym(h, "foo");
    if (f == 0) {
        SAY(2, "dlsym(handle, \"foo\") failed\n");
        return;
    }
    v = f(7, 5);
    if (v == 12)
        SAY(1, "foo(7,5)=12\n");
    else
        SAY(2, "foo(7,5) returned the wrong value\n");
}

int main(void)
{
    return 0;
}
