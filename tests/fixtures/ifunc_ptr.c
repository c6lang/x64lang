/* ifunc_ptr: a static non-PIE program that uses an IFUNC both as a direct
 * call and as a function pointer.
 *
 *   In a static non-PIE link `&pick_add` is the address of the IFUNC's .plt
 *   stub, not the resolver or an implementation: the linker stores the stub
 *   address in `fnptr` and a later `call *fnptr` enters the stub, whose only
 *   instruction is `jmp *slot(%rip)`. The slot has one R_X86_64_IRELATIVE and
 *   is filled by @x64_apply_ifuncs. The lifted dispatcher must recognise the
 *   stub address and follow the same slot; without that it reports reason 4
 *   at the stub.
 *
 *   The default build uses both shapes in one run:
 *       direct = pick_add(0) + fnptr(10)
 *   so the direct FX_SLOT path and the function-pointer alias path are both
 *   exercised against the same native oracle.
 *
 *   IFUNC_PTR_ONLY drops the direct call, for the negative build that selects
 *   a VEX-encoded candidate: the only way to reach the implementation is the
 *   function pointer, so a reason-4 trap there proves the alias followed the
 *   slot to the candidate instead of stopping at the PLT stub.
 *
 *   IFUNC_APPLY_SELF is the native oracle: a static non-PIE link has no
 *   loader that applies .rela.plt, so the oracle walks the IRELATIVE table
 *   itself, exactly like the other ifunc fixtures.
 *
 * build: gcc -nostdlib -static -no-pie -O1 ... -DIFUNC_MODE=2 [-DIFUNC_PTR_ONLY]
 *        [-DIFUNC_MODE=3 -DIFUNC_HAVE_AVX=1] [-DIFUNC_APPLY_SELF=1]
 */
#define SYS_write 1
#define SYS_exit 60

#ifndef IFUNC_MODE
#define IFUNC_MODE 2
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
/* The same VEX candidate as ifunc.c: explicit bytes, so the decoder's
 * CPU-feature skip is independent of what this gcc emits around it. */
__attribute__((noinline, used)) static long impl_avx(long x)
{
    int r;
    __asm__ volatile (
        ".byte 0xc5, 0xf9, 0x6e, 0xc7\n"   /* vmovd %edi,%xmm0 */
        ".byte 0xc5, 0xf9, 0xfe, 0xc0\n"   /* vpaddd %xmm0,%xmm0,%xmm0 */
        ".byte 0xc5, 0xf9, 0x7e, 0xc0\n"   /* vmovd %xmm0,%eax */
        : "=a"(r)
        : "D"(x)
        : "xmm0");
    return r;
}
#endif

int ifunc_mode = IFUNC_MODE;

static void *pick(void)
{
#if defined(IFUNC_HAVE_AVX)
    if (ifunc_mode == 3)
        return (void *)impl_avx;
#endif
    if (ifunc_mode == 2)
        return (void *)impl_two;
    return (void *)impl_one;
}

long pick_add(long) __attribute__((ifunc("pick")));

#if defined(IFUNC_PTR_ONLY)
/* The linker only creates the IFUNC's .plt stub when some code calls it
 * directly. Keep one such call in the image but unreachable from _start, so
 * the pointer in `fnptr` is the real stub address while every executed call
 * has to go through the function-pointer alias. */
__attribute__((used, noinline)) static long force_plt(long x)
{
    return pick_add(x);
}
#endif

/* A volatile function pointer forces a real indirect call through the value
 * the linker stored. For an IFUNC that value is the .plt stub address. */
static long (*volatile fnptr)(long) = pick_add;

#if defined(IFUNC_APPLY_SELF)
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
#ifdef IFUNC_APPLY_SELF
    apply_irelative();
#endif
#ifdef IFUNC_PTR_ONLY
    long v = fnptr(10);
#else
    /* Both call shapes: a direct call resolves through the same PLT slot,
     * then the function pointer goes through the alias. */
    long v = pick_add(0) + fnptr(10);
#endif
    out[0] = (char)('0' + (char)v);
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
