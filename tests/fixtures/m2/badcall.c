/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/badcall.c — an indirect call to a bogus unmapped address.
 *
 * bogus is a volatile function pointer holding 0xdeadbeef; _start calls
 * through it. Natively that is an unmapped user address, so the CPU raises
 * SIGSEGV and the process dies (shell status 139) before the fall-through
 * exit_now(0). tests/expected/m2/badcall.exit records that native outcome.
 *
 * The lifted program must instead report the M2 dispatcher's unknown indirect
 * target (docs/m2-design.md 6.4: reason 4) and exit 132. No native .err file
 * exists: the native run produces no M2 diagnostic, and the runtime's stderr
 * is not a native reference.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' -L<dir> \
 *       tests/fixtures/m2/badcall.c -o badcall
 */
#define SYS_exit 60

typedef long (*binop)(long, long);

static binop volatile bogus = (binop)0xdeadbeefUL;

static __attribute__((noreturn)) void exit_now(long code)
{
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(code)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}

void _start(void)
{
    long v = bogus(20, 22);
    exit_now(v);
}
