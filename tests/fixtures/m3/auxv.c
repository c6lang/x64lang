/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m3/auxv.c — the AT_RANDOM initial-stack entry.
 *
 * No libc, no crt, static non-PIE. The kernel enters with rsp pointing at
 * argc, so _start hands that pointer to auxv_main(), which walks the
 * Linux-shaped initial stack (docs/m3-design.md §2.3) to the auxv vector and
 * looks for AT_RANDOM (x86-64 number 25). Inside the guest it asserts:
 *
 *   at_random=present        the entry exists and its value is not null;
 *   at_random_readable=16    the 16 bytes can be read (a lifted run whose
 *                            pointer is bad traps with the guest address
 *                            diagnostic instead of printing this line);
 *   at_random_stable=yes     a second read yields the same 16 bytes and a
 *                            second auxv walk yields the same pointer, so the
 *                            glibc canary derived from them is stable inside
 *                            one process;
 *   at_random_disjoint=yes   the 16 bytes overlap neither an argv/env string
 *                            nor the auxv vector itself.
 *
 * Every line is identical for the gcc reference, the lifted native build and
 * the lifted wasm build, so tests/m3_args.sh compares them byte for byte. The
 * fixture never prints the bytes: the gcc reference runs on a real kernel with
 * genuine randomness, while x64lang documents one deterministic value for its
 * user-mode model (docs/m3-design.md §2.6).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
#define SYS_exit 60

#define AT_NULL 0
#define AT_RANDOM 25
#define RANDOM_LEN 16

static long sys_write(long fd, const void *buf, unsigned long len)
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(fd), "S"(buf), "d"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

/* Short writes are possible on a pipe; keep going until the bytes are out. */
static void write_all(const char *buf, unsigned long len)
{
    unsigned long off = 0;

    while (off < len) {
        long ret = sys_write(1, buf + off, len - off);
        if (ret <= 0)
            return;
        off += (unsigned long)ret;
    }
}

static void write_str(const char *s)
{
    unsigned long len = 0;

    while (s[len] != '\0')
        len++;
    write_all(s, len);
}

static unsigned long str_len(const char *s)
{
    unsigned long len = 0;

    while (s[len] != '\0')
        len++;
    return len;
}

/* 1 when [a, a+alen) and [b, b+blen) share at least one byte. All values come
 * from the initial stack, so the additions cannot wrap. */
static int region_overlap(unsigned long a, unsigned long alen,
                          unsigned long b, unsigned long blen)
{
    return a < b + blen && b < a + alen;
}

long auxv_main(unsigned long *sp);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n"
        "call auxv_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

long auxv_main(unsigned long *sp)
{
    unsigned long argc = sp[0];
    unsigned long *argv = sp + 1;
    unsigned long *envp = argv + argc + 1;
    unsigned long *walk = envp;
    unsigned long *auxv = 0;
    unsigned long *a = 0;
    unsigned long *auxv_end = 0;
    unsigned long random = 0;
    unsigned long random_again = 0;
    volatile const unsigned char *rp = 0;
    unsigned char first[RANDOM_LEN];
    unsigned char second[RANDOM_LEN];
    unsigned long i = 0;
    int stable = 1;
    int disjoint = 1;

    /* argv[argc] is the NULL terminator, envp starts right after it and ends
     * at its own NULL; the auxv vector starts at the next word. */
    while (*walk != 0)
        walk++;
    auxv = walk + 1;

    a = auxv;
    while (a[0] != AT_NULL) {
        if (a[0] == AT_RANDOM) {
            if (random == 0)
                random = a[1];
            else if (random_again == 0)
                random_again = a[1];
        }
        a += 2;
    }
    auxv_end = a;

    if (random == 0) {
        write_str("at_random=missing\n");
        return 1;
    }
    write_str("at_random=present\n");

    /* The reads are volatile and separated by a compiler barrier, so both
     * really touch guest memory; an unreadable pointer is a lifted trap. */
    rp = (volatile const unsigned char *)random;
    i = 0;
    while (i < RANDOM_LEN) {
        first[i] = rp[i];
        i++;
    }
    __asm__ volatile ("" ::: "memory");
    i = 0;
    while (i < RANDOM_LEN) {
        second[i] = rp[i];
        i++;
    }
    write_str("at_random_readable=16\n");

    if (random_again != 0 && random_again != random)
        stable = 0;
    i = 0;
    while (i < RANDOM_LEN) {
        if (first[i] != second[i])
            stable = 0;
        i++;
    }
    write_str(stable ? "at_random_stable=yes\n" : "at_random_stable=no\n");

    /* No overlap with any argv/env string... */
    i = 0;
    while (i < argc) {
        unsigned long len = str_len((const char *)argv[i]) + 1;

        if (region_overlap(random, RANDOM_LEN, argv[i], len))
            disjoint = 0;
        i++;
    }
    i = 0;
    while (envp[i] != 0) {
        unsigned long len = str_len((const char *)envp[i]) + 1;

        if (region_overlap(random, RANDOM_LEN, envp[i], len))
            disjoint = 0;
        i++;
    }
    /* ...nor with the auxv vector itself (AT_NULL pair included). */
    if (region_overlap(random, RANDOM_LEN, (unsigned long)auxv,
                       (unsigned long)(auxv_end - auxv) + 16))
        disjoint = 0;
    write_str(disjoint ? "at_random_disjoint=yes\n"
                       : "at_random_disjoint=no\n");

    return (stable && disjoint) ? 0 : 1;
}
