/* SPDX-License-Identifier: MIT */
/* demo/rtld-m1/libfoo.c -- the stub DSO the runtime loader dlopen()s.
 *
 * Two exported functions and nothing else: no libc, no data, no TLS, so the
 * lift is small and the only thing the guest ever does with it is look "foo"
 * up with dlsym() and call it through the shared table.  It is built as a real
 * ET_DYN (gcc -shared -nostdlib) and lifted with `x64lang --module`, so it is
 * one runtime-loadable wasm module, not part of the main program's model. */

int foo(int a, int b)
{
    return a + b;
}

int bar(void)
{
    return 35;
}
