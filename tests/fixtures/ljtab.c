/* SPDX-License-Identifier: MIT */
/* tests/fixtures/ljtab.c -- a stored-rip table: interior labels named only by
 * absolute words in .rodata.
 *
 * `goto *tab[i]` compiles to `jmp *tab(,%rdi,8)` with three absolute addresses in
 * .rodata, so the targets exist in the image as *data*: no branch displacement
 * names them, no symbol covers them, and a decoder that only follows control
 * flow sees a single indirect jump. They are interior blocks of the function
 * that performs the jump, so the transfer is a tail jump inside one body -- no
 * frame is unwound -- but the address still has to be a block start the runtime
 * can name. The lifter's data-word scan (lf_add_extra_block) is what promotes
 * them, and both backends must then reach the right one of the three.
 *
 * The exit status is the checksum of the three results. */
#define SYS_write 1
#define SYS_exit 60

typedef unsigned long long u64;

static void put(const void *p, unsigned long n)
{
    long ret;
    __asm__ volatile ("syscall" : "=a"(ret)
        : "a"((long)SYS_write), "D"(1L), "S"(p), "d"((long)n)
        : "rcx", "r11", "memory");
    (void)ret;
}

static void hx16(u64 v, char *p)
{
    static const char hx[] = "0123456789abcdef";
    int i;
    for (i = 15; i >= 0; i--) {
        p[i] = hx[v & 15];
        v >>= 4;
    }
}

/* tag value */
static void rec(const char *tag, u64 v)
{
    char b[48];
    int n = 0;
    while (tag[n] != 0 && n < 15) {
        b[n] = tag[n];
        n++;
    }
    while (n < 16)
        b[n++] = ' ';
    b[16] = ' ';
    hx16(v, b + 17);
    b[33] = '\n';
    put(b, 34);
}

__attribute__((noinline)) static u64 lj_stored(u64 i)
{
    static const void *const tab[3] = { &&lj_t0, &&lj_t1, &&lj_t2 };
    static volatile u64 pick;
    pick = i;
    goto *tab[pick];
lj_t0:
    return 40;
lj_t1:
    return 50;
lj_t2:
    return 60;
}

void _start(void)
{
    u64 r1 = lj_stored(0);
    u64 r2 = lj_stored(1);
    u64 r3 = lj_stored(2);
    rec("stored0", r1);
    rec("stored1", r2);
    rec("stored2", r3);
    int ok = r1 == 40 && r2 == 50 && r3 == 60;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(ok ? 46 : 1))
                      : "rcx", "r11", "memory");
    for (;;)
        ;
}
