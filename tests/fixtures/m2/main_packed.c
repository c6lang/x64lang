/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/main_packed.c — a PIE that needs libpacked.so.
 *
 * _start calls packed_first() through the PLT (the relocatable object carries
 * R_X86_64_PLT32 against packed_first) and exits with packed_first() - 'p',
 * so a native run of a working pair is exit 0. The DT_NEEDED on the packed
 * DSO is what makes libpacked-relr.so a real input of the lift, not just an
 * extra --lib module (M2 L12c).
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' \
 *       tests/fixtures/m2/main_packed.c <dir>/libpacked-relr.so -o main_packed
 */
#define SYS_exit 60

long packed_first(void);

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
    exit_now(packed_first() - 'p');
}