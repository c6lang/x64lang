/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m3/startup.c — the M3 Linux initial-stack startup probe.
 *
 * No libc, no crt, static non-PIE. _start hands its rsp to startup_main, which
 * walks the whole documented initial stack (docs/m3-design.md §2.3):
 *
 *   argc, argv[argc] == NULL, envp[], envp NULL, auxv[] ending in AT_NULL,
 *   strings above the pointer block, and rsp 16-byte aligned;
 *
 * then it validates the image entries against the ELF header itself:
 *
 *   AT_PHDR is the virtual address of the program-header table, so the ELF
 *   header sits at AT_PHDR - e_phoff (e_phoff is 64 for the ELF64 fixtures);
 *   e_phnum/e_phentsize must equal AT_PHNUM/AT_PHENT, e_entry must equal
 *   AT_ENTRY, AT_BASE is zero for a static ET_EXEC, and AT_EXECFN must be a
 *   non-null readable pointer.
 *
 * The printed values are identical for the gcc reference (which runs on the
 * real kernel) and both lifted builds, so tests/m3_args.sh can compare the
 * bytes and cross-check the addresses with readelf. A failure prints
 * `layout=bad:<n>` and returns 1.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_write 1
#define SYS_exit 60

#define AT_NULL 0
#define AT_PHDR 3
#define AT_PHENT 4
#define AT_PHNUM 5
#define AT_BASE 7
#define AT_ENTRY 9
#define AT_EXECFN 31
#define ET_EXEC 2

static long sys_write(long fd, const void *buf, unsigned long len)
{
    long ret = 0;

    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(fd), "S"(buf), "d"(len)
                      : "rcx", "r11", "memory");
    return ret;
}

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

static unsigned short rd16(const unsigned char *p)
{
    return (unsigned short)((unsigned short)p[0] |
                            ((unsigned short)p[1] << 8));
}

static unsigned int rd32(const unsigned char *p)
{
    return (unsigned int)p[0] | ((unsigned int)p[1] << 8) |
           ((unsigned int)p[2] << 16) | ((unsigned int)p[3] << 24);
}

static unsigned long rd64(const unsigned char *p)
{
    unsigned long lo = rd32(p);
    unsigned long hi = rd32(p + 4);
    return lo | (hi << 32);
}

static void write_dec(unsigned long v)
{
    char buf[24];
    unsigned long n = 0;
    unsigned long div = 1000000000000000000UL;

    while (div > 1 && v < div)
        div /= 10;
    while (div > 0) {
        buf[n++] = (char)('0' + (v / div));
        v %= div;
        div /= 10;
    }
    write_all(buf, n);
}

static void write_hex64(unsigned long v)
{
    static const char hex[] = "0123456789abcdef";
    char buf[18];
    int shift = 60;
    int i = 0;

    buf[i++] = '0';
    buf[i++] = 'x';
    while (shift >= 0) {
        buf[i++] = hex[(v >> shift) & 0xfUL];
        shift -= 4;
    }
    write_all(buf, (unsigned long)i);
}

static int str_len_ok(const char *s)
{
    unsigned long i = 0;

    while (i < 8192 && s[i] != '\0')
        i++;
    return i < 8192;
}

long startup_main(unsigned long *sp);

__attribute__((naked, noreturn)) void _start(void)
{
    __asm__ volatile (
        "mov %rsp, %rdi\n"
        "call startup_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

long startup_main(unsigned long *sp)
{
    unsigned long argc = sp[0];
    char **argv = (char **)(sp + 1);
    char **envp = argv + argc + 1;
    char **q = envp;
    unsigned long *auxv;
    unsigned long *a;
    unsigned long at_phdr = 0;
    unsigned long at_phnum = 0;
    unsigned long at_phent = 0;
    unsigned long at_entry = 0;
    unsigned long at_base = 0;
    unsigned long at_execfn = 0;
    unsigned long aux_words = 0;
    const unsigned char *eh;
    unsigned long i;
    int bad = 0;

    /* rsp must point at argc and be 16-byte aligned. */
    if ((unsigned long)sp & 15UL)
        bad = 1;
    if (argc < 1 || argc > 256)
        bad = 2;
    if (bad == 0 && argv[argc] != 0)
        bad = 3;

    while (bad == 0 && *q != 0) {
        if (++aux_words > 256) {
            bad = 4;
            break;
        }
        q++;
    }
    auxv = (unsigned long *)(q + 1);

    a = auxv;
    i = 0;
    while (bad == 0 && i < 64) {
        unsigned long type = a[0];
        unsigned long value = a[1];

        if (type == AT_NULL) {
            aux_words = i * 2 + 2;
            break;
        }
        if (type == AT_PHDR)
            at_phdr = value;
        else if (type == AT_PHENT)
            at_phent = value;
        else if (type == AT_PHNUM)
            at_phnum = value;
        else if (type == AT_BASE)
            at_base = value;
        else if (type == AT_ENTRY)
            at_entry = value;
        else if (type == AT_EXECFN)
            at_execfn = value;
        a += 2;
        i++;
    }
    if (bad == 0 && (i >= 64 || a[0] != AT_NULL))
        bad = 5;
    if (bad == 0 && (at_phdr == 0 || at_phnum == 0 || at_phent == 0 ||
                     at_entry == 0 || at_execfn == 0))
        bad = 6;

    /* Every argv/env string lives above the auxv vector. */
    if (bad == 0) {
        unsigned long aux_end = (unsigned long)(auxv + aux_words);

        i = 0;
        while (i < argc) {
            /* The first string starts exactly at the end of the pointer block
             * when no alignment hole was needed, so equality is valid. */
            if (!str_len_ok(argv[i]) ||
                (unsigned long)argv[i] < aux_end) {
                bad = 7;
                break;
            }
            i++;
        }
        i = 0;
        while (bad == 0 && envp[i] != 0) {
            if (!str_len_ok(envp[i]) ||
                (unsigned long)envp[i] < aux_end) {
                bad = 8;
                break;
            }
            i++;
        }
    }

    /* The auxv image entries must equal the ELF header's own values. */
    if (bad == 0) {
        eh = (const unsigned char *)(at_phdr - 64);
        if (rd32(eh) != 0x464c457fUL)
            bad = 9;
        else if (rd16(eh + 16) != ET_EXEC)
            bad = 10;
        else if (rd64(eh + 32) != 64)
            bad = 11;
        else if (rd16(eh + 54) != at_phent)
            bad = 12;
        else if (rd16(eh + 56) != at_phnum)
            bad = 13;
        else if (rd64(eh + 24) != at_entry)
            bad = 14;
        else if (at_base != 0)
            bad = 15;
        else if (!str_len_ok((const char *)at_execfn))
            bad = 16;
    }

    if (bad != 0) {
        write_str("layout=bad:");
        write_dec((unsigned long)bad);
        write_str("\n");
        return 1;
    }

    write_str("argc=");
    write_dec(argc);
    write_str("\nargv0=");
    write_str(argv[0]);
    write_str("\nat_phdr=");
    write_hex64(at_phdr);
    write_str("\nat_phnum=");
    write_dec(at_phnum);
    write_str("\nat_phent=");
    write_dec(at_phent);
    write_str("\nat_base=");
    write_dec(at_base);
    write_str("\nat_entry=");
    write_hex64(at_entry);
    write_str("\nlayout=ok\n");
    return 0;
}
