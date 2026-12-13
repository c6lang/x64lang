/* main_if.c: reaches an IFUNC exported by another module two ways.
 *
 *   - `R=` calls `ifunc_add(7)` through the executable's own .plt stub: the
 *     stub's GOT slot carries an R_X86_64_JUMP_SLOT for `ifunc_add`, whose
 *     definition in libif.so is STT_GNU_IFUNC. The lift must keep the call
 *     indirect through that slot (x64.machine.FX_SLOT) and fill it by running
 *     the resolver, never turn it into a direct call to `pick`.
 *   - `P=` calls it through a function pointer initialised from `ifunc_add`:
 *     in a PIE that is an R_X86_64_GLOB_DAT slot in .data.rel.ro, i.e. the
 *     same IFUNC answer landing in a data word rather than a PLT entry.
 *
 * Both must print 107 -- the value `ifunc_base` returns. The native run of this
 * same binary is the oracle (tests/expected/m2/main_if.out is derived from it
 * by the leg, so a resolver selected by CPU features still has to agree).
 *
 * build: gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs
 *        -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,$ORIGIN -L<M2FIX> -lif
 */

typedef long (*ifunc_fn)(long);

extern long ifunc_add(long);

/* The pointer form: the compiler emits a GLOB_DAT relocation for it, so the
 * word holds the resolver's answer, not the resolver. */
static ifunc_fn indirect = (ifunc_fn)ifunc_add;

static void sys_write(const char *p, long n)
{
    register long a __asm__("rax") = 1;      /* SYS_write */
    register long d __asm__("rdi") = 1;      /* stdout     */
    register long s __asm__("rsi") = (long)p;
    register long c __asm__("rdx") = n;
    __asm__ volatile ("syscall" : "+r"(a) : "r"(d), "r"(s), "r"(c)
                      : "rcx", "r11", "memory");
}

static void sys_exit(long code)
{
    register long a __asm__("rax") = 231;    /* SYS_exit_group */
    register long d __asm__("rdi") = code;
    __asm__ volatile ("syscall" : "+r"(a) : "r"(d) : "rcx", "r11", "memory");
}

static long put_dec(long v, char *b, long i)
{
    char t[24];
    long k = 0;
    if (v == 0)
        t[k++] = '0';
    while (v > 0) {
        t[k++] = (char)('0' + v % 10);
        v /= 10;
    }
    while (k)
        b[i++] = t[--k];
    return i;
}

void _start(void)
{
    char b[64];
    long i = 0;
    b[i++] = 'R'; b[i++] = '=';
    i = put_dec(ifunc_add(7), b, i);         /* through the .plt stub   */
    b[i++] = ' '; b[i++] = 'P'; b[i++] = '=';
    i = put_dec(indirect(7), b, i);          /* through the GLOB_DAT slot */
    b[i++] = '\n';
    sys_write(b, i);
    sys_exit(0);
    for (;;) {}
}
