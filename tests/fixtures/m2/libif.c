/* libif.c: a shared object that *exports* an STT_GNU_IFUNC -- the shape
 * glibc's libc.so.6 uses for memset/memcpy/strcmp, and the reason every
 * glibc-linked input used to stop x64lang at its first relocation.
 *
 *   - `ifunc_add` is declared with __attribute__((ifunc("pick"))), so its
 *     .dynsym entry has st_info type STT_GNU_IFUNC and st_value = the address
 *     of the resolver `pick`. st_value is therefore NOT a callable address: a
 *     loader calls `pick` and stores the *return value* in the GOT slot.
 *   - `pick` is static, so nothing outside this DSO can name it; the only way
 *     the implementations get reached is through the slot.
 *   - `has_avx` is the fixture's CPU-feature view. It is 0 -- baseline x86-64 --
 *     which is exactly what x64lang's CPUID model advertises to a guest
 *     (src/x64/lower/m1.c6: leaf 1 ECX reports XSAVE|OSXSAVE and leaves AVX
 *     clear, leaf 7 reports nothing, so no VEX-using variant can be selected).
 *     Stating it as data instead of executing CPUID keeps the native run and
 *     the lifted run agreeing on a host whose real CPU has AVX2; the point
 *     under test is that the *resolver's own code* picks the implementation,
 *     not that x64lang guessed one.
 *
 * The two implementations return different constants, so stdout identifies
 * which one ran: 107 = ifunc_base, 207 = ifunc_alt. Calling the resolver as if
 * it were the implementation would print an address instead of either.
 *
 * build: gcc -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs
 *        -Wl,-soname,libif.so
 */

typedef long (*ifunc_fn)(long);

long ifunc_base(long x) { return x + 100; }
long ifunc_alt(long x)  { return x + 200; }

static const int has_avx = 0;

static ifunc_fn pick(void)
{
    return has_avx ? ifunc_alt : ifunc_base;
}

long ifunc_add(long) __attribute__((ifunc("pick")));
