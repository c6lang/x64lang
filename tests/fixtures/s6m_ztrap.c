/* s6m_ztrap: one byte at the address s6m_zlen passes with a zero length must
 * still be refused.
 *
 * docs/x64lang-direct-d3-plan.md 9f.19. The other half of the zero-length rule:
 * `write(fd, buf, 0)` is legal for any `buf`, and `write(fd, buf, 1)` is not
 * legal for a `buf` that is not mapped. The two legs use the same pointer
 * (0xdeadbeef) on purpose -- "the address is fine when nothing is accessed and
 * refused when one byte is" is the whole statement, and it is one fixture pair
 * away from being two unrelated tests.
 *
 * The two backends answer the one-byte form *differently*, and both answers are
 * their documented ones:
 *
 *   - native: the kernel copies the byte, finds the page unmapped and returns
 *     -EFAULT (-14). No signal, no trap: the syscall is simply refused, and the
 *     record prints `ztrap ok` because -14 is what it expected.
 *   - direct (--soft-mmu): the module translates the buffer *before* the host
 *     sees it, so an address outside every window is the runtime's diagnosed
 *     trap -- exit 134 with `x64lang: bad guest address 0x…deadbeef width 1` on
 *     stderr, exactly as it was before S6m. The trap is the direct backend's
 *     answer for every unmapped access, not a special case of this fixture.
 *
 * So the native run is the EFAULT oracle and the lifted run is the trap oracle;
 * tests/run.sh's M2 L24 asserts both, and asserts that the *zero-length* leg
 * next to it exits 0. A fix that widened the window rule instead of exempting
 * width 0 would make this leg exit 0, and a fix that only special-cased the
 * syscall marshalling would leave the zero-length leg trapping: the pair
 * separates the two mistakes.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none
 */
#define SYS_write 1
#define SYS_exit  60
#define EFAULT    14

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
    char *bogus = (char *)0xdeadbeefUL;

    /* One byte, same pointer as s6m_zlen's zero-length transfers. */
    long w = syscall3(SYS_write, 1L, (long)bogus, 1L);

    int ok = w == -(long)EFAULT;
    if (ok)
        put("ztrap ok\n", 9);
    else
        put("ztrap BAD\n", 10);
    syscall3(SYS_exit, ok ? 0L : 1L, 0L, 0L);
    return 0;
}
