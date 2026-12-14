/* SPDX-License-Identifier: MIT */
/* tests/fixtures/tjwild_main.c -- the program half of the tjwild differential:
 * reachable code that materialises the guest address of a stripped DSO's
 * unnamed code rectangle (tests/fixtures/tjwild_lib.c).
 *
 * The constant is the program model's own rule, not a guess: link_assign_bases
 * (x64/link.c6) starts its cursor at MODULE_BASE 0x10000000, gives the first
 * module (this PIE) that address and advances by max(page-rounded image size,
 * MODULE_SLOT 0x1000000), so libtjwild.so is the second module and lands at
 * 0x11000000. The blob sits at the start of its .text, so the guest address is
 * 0x11000000 + .text's address. tests/insns.sh computes the constant from
 * `readelf -SW` and passes it in as TJWILD_NAMED, so a layout change makes the
 * fixture fail loudly instead of quietly testing nothing.
 *
 * The value is only *stored and tested for its low bit*; nothing calls through
 * it, so it cannot influence behaviour on any of the three paths. That is the
 * point: a value that looks like a code address must not become an executable
 * body, and the program's output proves it (the direct backend's artifact has
 * no body there -- the address is a named hole whose execution would trap).
 *
 * No libc: _start does its own two syscalls, so what the native run and the
 * lifted ones print is exactly the record and the status below. */
#define SYS_write 1
#define SYS_exit 60

#ifndef TJWILD_NAMED
#define TJWILD_NAMED 0x11001000u
#endif

extern long tjwild_host(long a);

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

void _start(void)
{
    /* volatile: -O1 has to keep the store, and the store is the instruction the
     * lifter reads as an address materialisation (`movl $0x...,0x..(%rsp)`,
     * the C7 /0 memory form that lf_seed_code_ref seeds from). The blob is
     * 16-byte aligned, so its low bit is 0; asserting that keeps the value
     * live without dereferencing it. */
    volatile unsigned int named = TJWILD_NAMED;
    long host = tjwild_host(35);
    unsigned int low = named & 1u;
    put("host=", host);
    /* 35 + 7 through the cross-module PLT, and the named value read back so it
     * cannot be folded away. A lift that treated the value as a code address
     * and then lost the real export -- or that ran the decoded `call` -- would
     * change one of the two. */
    exit_now(host == 42 && low == 0u ? 42 : 1);
    for (;;)
        ;
}
