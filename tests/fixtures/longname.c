/* longname: symbol names longer than the old x64.elf NAME_MAX = 512, from the
 * ELF string table to a real call on the *direct* backend.
 *
 * This fixture is the regression for the one refusal that kept the alpine:3.22
 * `node` closure out of the lifter entirely:
 *
 *     x64lang: /usr/bin/node: bad symbol name offset at 0x000000000025832b
 *
 * 0x25832b is a 520-byte Itanium mangled name in node's .strtab, and
 * x64.elf's NAME_MAX was 512. The bound is not a buffer -- str_at() and
 * dynstr_at() hand back a pointer into the mapped file, no copy -- so the fix
 * is a larger ceiling plus a refusal that names the actual length, and nothing
 * downstream has to fit in it. This fixture is what proves the *whole* path
 * still works after that: the four names below are 511, 520, 600 and 691 bytes
 * (the last two are node's own .symtab and .dynstr longest), they land in
 * .strtab, x64.elf reads them byte-exactly, the linker keeps them, the direct
 * backend seeds one lifted function per symbol-table entry, and the guest calls
 * each of them.
 *
 * 511 is the case that must keep working exactly as before (it fit under the old
 * bound); 520 is node's .symtab name; 600 is comfortably over; 691 is node's
 * longest .dynstr name. Each function returns a different function of its
 * argument, so a call that resolved to the *wrong* long-named function changes
 * its record instead of passing.
 *
 * Every record is printed as "tag ok"/"tag BAD" and the exit status is 0 only
 * when all of them pass, so the native run is the oracle: tests/run.sh's
 * d6_case compares the direct module's stdout and exit status with it byte for
 * byte. The identifier length is checked by tests/run.sh as well (the fixture is
 * only useful while those names are really that long).
 */
#define SYS_write 1
#define SYS_exit 60

static long sys_write(const char *p, unsigned long n)
{
    long ret = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(p), "d"(n)
                      : "rcx", "r11", "memory");
    return ret;
}

static unsigned long slen(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    return n;
}

static int failures = 0;

static void rec(const char *label, int ok)
{
    sys_write(label, slen(label));
    if (ok) {
        sys_write(" ok\n", 4);
    } else {
        sys_write(" BAD\n", 5);
        failures++;
    }
}

/* 511 bytes: one short of the old NAME_MAX, so this is the "did not regress"
 * leg. */
__attribute__((noinline)) unsigned int
_ZN5c6os8longnameA12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXE(unsigned int x)
{
    return x + 0x511u;
}

/* 520 bytes: node's .symtab name length, the one that was refused. */
__attribute__((noinline)) unsigned int
_ZN5c6os8longnameB12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXXXXXE(unsigned int x)
{
    return x ^ 0x520u;
}

/* 600 bytes. */
__attribute__((noinline)) unsigned int
_ZN5c6os8longnameC12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXE(unsigned int x)
{
    return x * 3u + 0x600u;
}

/* 691 bytes: node's longest .dynstr name. */
__attribute__((noinline)) unsigned int
_ZN5c6os8longnameD12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsE(unsigned int x)
{
    return x - 0x691u;
}

void _start(void)
{
    unsigned int x = 0x1234u;
    rec("longname_511", _ZN5c6os8longnameA12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXE(x) == 0x1745u);
    rec("longname_520", _ZN5c6os8longnameB12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXXXXXE(x) == 0x1714u);
    rec("longname_600", _ZN5c6os8longnameC12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXE(x) == 0x3c9cu);
    rec("longname_691", _ZN5c6os8longnameD12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsE(x) == 0xba3u);

    long status = failures == 0 ? 0 : 1;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(status)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
