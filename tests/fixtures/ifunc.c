/* ifunc: a static non-PIE program whose only call goes through an IFUNC.
 *
 *   pick_add() is declared with __attribute__((ifunc("pick"))), so the linker
 *   emits one R_X86_64_IRELATIVE relocation in .rela.plt: r_offset is the
 *   .got.plt slot and r_addend is pick() itself. The call in _start goes
 *   through the .plt stub that loads that slot, and nothing in the program
 *   fills the slot -- there is no libc here, so no __libc_start_main to apply
 *   the table. The lifted form therefore only prints the right byte if
 *   @x64_apply_ifuncs ran the guest resolver first; an unfilled slot still
 *   holds the lazy stub address and the dispatcher traps with reason 4.
 *
 *   IFUNC_MODE selects which implementation pick() returns, and the two
 *   implementations differ by one, so the two fixtures prove the value comes
 *   from executing pick() and not from a hardcoded choice. IFUNC_TAIL replaces
 *   the direct `call pick_add@plt` with a tail `jmp pick_add@plt` through a
 *   non-inlined bridge, the shape uya-agent's __memcpy_chk uses.
 *
 *   IFUNC_MODE=4 makes pick() return the address of a .data object. That is a
 *   legal IRELATIVE answer (the ABI says the resolver's result is the slot's
 *   value, whatever it is) and it is *not* code, so the call through the slot
 *   has no body to reach and must stay the reason-4 trap: the direct backend
 *   stores the value and dispatches it like any other guest address, it never
 *   assumes an IFUNC answer is an entry.
 *
 *   IFUNC_HAVE_AVX adds a third implementation written with VEX bytes and
 *   makes pick() name it for mode 3. The resolver's own code therefore
 *   references a function this decoder cannot lift, which is exactly the
 *   uya-agent __memcpy_sse2_unaligned shape: the reachable lift must discover
 *   the implementation as an IFUNC candidate, record it skipped (never guess
 *   it) and leave it out of the dispatcher, while the supported candidates in
 *   the same resolver stay lifted. Mode 3 selects it, so a run traps reason 4.
 *
 * build: gcc -nostdlib -static -no-pie -O1 ... -DIFUNC_MODE=1 [-DIFUNC_TAIL]
 *        [-DIFUNC_MODE=3 -DIFUNC_HAVE_AVX=1]
 */
#define SYS_write 1
#define SYS_exit 60

#ifndef IFUNC_MODE
#define IFUNC_MODE 1
#endif

static long impl_one(long x)
{
    return x + 1;
}

static long impl_two(long x)
{
    return x + 2;
}

#if defined(IFUNC_HAVE_AVX)
/* noinline/used + explicit bytes: the encoding must not depend on what gcc
 * emits around it, and the function must survive even though it is only named
 * by the resolver. The body opens with vpermilps, a VEX form in the 0f 3a map
 * that is outside the lifted subset, so this is the candidate that must be
 * reported skipped instead of aborting the lift. */
__attribute__((noinline, used)) static long impl_avx(long x)
{
    int r;
    __asm__ volatile (
        ".byte 0xc4, 0xe3, 0x79, 0x04, 0xc1, 0x01\n"  /* vpermilps $1,%xmm1,%xmm0 */
        "movl %k1, %0\n\t"
        "addl %k1, %0\n\t"
        : "=&a"(r)
        : "D"(x)
        : "xmm0", "xmm1");
    return r;
}
#endif

int ifunc_mode = IFUNC_MODE;

static void *pick(void)
{
#if defined(IFUNC_HAVE_AVX)
    /* Every branch is a real return value, so the resolver's code names all
     * three implementations. Mode 3 is the one that selects the skipped
     * candidate; modes 1 and 2 still print the supported one. */
    if (ifunc_mode == 3)
        return (void *)impl_avx;
#endif
#if IFUNC_MODE == 4
    /* Not a function at all: the slot's value is a .data address. */
    (void)impl_one;
    (void)impl_two;
    return (void *)&ifunc_mode;
#endif
    if (ifunc_mode == 2)
        return (void *)impl_two;
    return (void *)impl_one;
}

long pick_add(long) __attribute__((ifunc("pick")));

#if defined(IFUNC_TAIL)
/* The uya-agent shape: a direct tail `jmp` to the IFUNC's .plt stub, which
 * loads the GOT slot and jumps to the resolved implementation. That
 * implementation returns straight to the caller of pick_via_tail, so the
 * lifted tail keeps the flat call+return model (load the slot, dispatch the
 * value, then `ret void`). IFUNC_TAIL selects the shape; nothing else changes,
 * so the same oracle build still provides the native reference. */
__attribute__((noinline)) static long pick_via_tail(void)
{
    __asm__ volatile ("jmp pick_add@PLT" : : "D"(0L) : "memory");
    /* The jmp is the last executed instruction; the implementation returns to
     * _start, not here. This reachable-looking return keeps the compiler from
     * treating the bridge as noreturn and deleting the caller's continuation,
     * which would truncate _start's own syscalls. */
    return 0;
}
#endif

#if defined(IFUNC_APPLY_SELF)
/* The native oracle build. A static non-PIE link has no loader that applies
 * .rela.plt, so this build walks the IRELATIVE table itself: it is the step
 * crt1.o performs for a static PIE, written out so the native binary has a
 * defined result to compare against. The default (lifted) build has no such
 * step, so its slot can only be filled by @x64_apply_ifuncs. */
struct rela {
    unsigned long offset;
    unsigned long info;
    long addend;
};

extern const struct rela __rela_iplt_start[];
extern const struct rela __rela_iplt_end[];

static void apply_irelative(void)
{
    const struct rela *r = __rela_iplt_start;
    while (r < __rela_iplt_end) {
        if ((r->info & 0xffffffffUL) == 37) {   /* R_X86_64_IRELATIVE */
            unsigned long (*resolve)(void) = (void *)r->addend;
            *(unsigned long *)r->offset = resolve();
        }
        r++;
    }
}
#endif

void _start(void)
{
    char out[2];
    long ret = 0;
#if defined(IFUNC_APPLY_SELF)
    apply_irelative();
#endif
#if defined(IFUNC_TAIL)
    /* The resolver's return value reaches _start through the tail jump and the
     * implementation's own `ret`, exactly as a native run. */
    out[0] = (char)('0' + (char)pick_via_tail());
#else
    out[0] = (char)('0' + (char)pick_add(0));
#endif
    out[1] = '\n';
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(out),
                        "d"(2L)
                      : "rcx", "r11", "memory");
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
