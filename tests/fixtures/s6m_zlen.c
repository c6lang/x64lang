/* s6m_zlen: a zero-length syscall buffer is legal at *any* address.
 *
 * docs/x64lang-direct-d3-plan.md 9f.19. Linux permits any pointer for a
 * zero-length transfer -- no byte of it is read or written -- so
 * `write(fd, buf, 0)` and `read(fd, buf, 0)` must return 0 whatever `buf` is,
 * including a value that is not mapped in the guest at all. That is the ABI
 * the guest expects and the answer the IR chain's runtime gives (`sys_write`/
 * `sys_read` return 0 before touching the buffer, wasm/x64_runtime.c).
 *
 * The pointer here is 0xdeadbeef: it is not in any window of the direct
 * module's soft-MMU table (the rows are the scratch page at 0x100, the image at
 * 0x400000, the heap at 0x4000000, the rt window at 0x6000000, the mmap window
 * at 0x80000000 and the stack at 0x7fffff010000), so a one-byte access to it
 * traps -- that half is tests/fixtures/s6m_ztrap.c. Before S6m this fixture
 * failed on the *zero-length* calls with
 *
 *   x64lang: bad guest address 0x00000000deadbeef width 0
 *
 * because __w_xlate's accept rule began with `width > 0`. Note that the old
 * message was the same for a *mapped* pointer: the rule refused every
 * zero-width access, not only the unmapped ones, which is why the IR chain's
 * rdtsc.c/rdssp.c/incssp.c could not run as direct legs (each ends with an
 * empty flush) and why the S6e/S6f fixtures write at least one byte.
 *
 * Native and lifted agree byte for byte here (the record and the exit status),
 * so this is a differential leg, not a lifted-only one: the syscall numbers are
 * the same on both sides and only the address model differs.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_read  0
#define SYS_exit  60

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static void put(const char *s, unsigned long n)
{
    syscall3(SYS_write, 1L, (long)s, (long)n);
}

int _start(void)
{
    /* Not mapped anywhere: any byte at it would trap. */
    char *bogus = (char *)0xdeadbeefUL;

    /* Both zero-length transfers must be accepted and must answer 0. */
    long w = syscall3(SYS_write, 1L, (long)bogus, 0L);
    long r = syscall3(SYS_read, 0L, (long)bogus, 0L);

    int ok = w == 0 && r == 0;
    if (ok)
        put("zlen ok\n", 8);
    else
        put("zlen BAD\n", 9);
    syscall3(SYS_exit, ok ? 0L : 1L, 0L, 0L);
    return 0;
}
