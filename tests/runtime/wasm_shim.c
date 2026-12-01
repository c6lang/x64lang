/* wasm32 shim for lifted modules.
 *
 * M0 does not implement a wasm syscall ABI: the goal of the wasm leg is to
 * prove the same .ll is target-neutral (compiles, instantiates, runs) and
 * that guest memory/flags lower to wasm32 without host-specific IR.  So
 * __x64_syscall records what happened instead of touching a host:
 *
 *   nn 1  (write) -> x64_wasm_writes++, return 0
 *   nr 60 (exit)  -> x64_wasm_exit = code, return 0  (execution continues)
 *
 * build: clang --target=wasm32 -nostdlib -Wl,--no-entry -Wl,--export=_start
 */
extern void *x64_addr(unsigned long long guest, unsigned long long width);

void *memcpy(void *dst, const void *src, unsigned long n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    for (unsigned long i = 0; i < n; i++)
        d[i] = s[i];
    return dst;
}

void *memset(void *dst, int c, unsigned long n)
{
    unsigned char *d = (unsigned char *)dst;
    for (unsigned long i = 0; i < n; i++)
        d[i] = (unsigned char)c;
    return dst;
}

long long x64_wasm_exit = -1;
long long x64_wasm_writes = 0;
long long x64_wasm_exit_seen = 0;
long long x64_wasm_last_nr = -1;
long long x64_wasm_calls = 0;
long long x64_wasm_trap_where = -1;
long long x64_wasm_bad = 0;

void __x64_bad_addr(unsigned long long addr, unsigned long long width)
{
    x64_wasm_bad = 1;
    (void)addr;
    (void)width;
    __builtin_trap();
}

long long __x64_syscall(long long nr, long long a1, long long a2, long long a3,
                         long long a4, long long a5, long long a6)
{
    (void)a4; (void)a5; (void)a6;
    x64_wasm_calls += 1;
    x64_wasm_last_nr = nr;
    if (nr == 1) {
        x64_wasm_writes += 1;
        /* Prove the whole buffer is mapped, not just its first byte. */
        (void)x64_addr((unsigned long long)a2, (unsigned long long)a3);
        return 0;
    }
    if (nr == 60) {
        x64_wasm_exit = a1;
        x64_wasm_exit_seen = 1;
        return 0;
    }
    return -38;
}

/* wasm-ld exports a data symbol as the *address* of the variable, so the
 * node check reads the recorded behaviour through these accessors instead of
 * poking linear memory. */
long long x64_wasm_get_writes(void) { return x64_wasm_writes; }
long long x64_wasm_get_exit(void) { return x64_wasm_exit; }
long long x64_wasm_get_exit_seen(void) { return x64_wasm_exit_seen; }

/* Reaching the end of a lifted function is a trap in the same way: the guest
 * would have run bytes we did not lift. In wasm there is no exit, so the
 * trap is an unreachable instruction; the node check treats that RuntimeError
 * as the expected end of a guest that has already called exit. */
void __x64_trap(unsigned long long where, unsigned long long what)
{
    x64_wasm_trap_where = (long long)where;
    (void)what;
    __builtin_trap();
}
