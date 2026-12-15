/* SPDX-License-Identifier: MIT */
/* tests/fixtures/init_parity_main.c — the PIE half of the init_parity pair.
 *
 * Links a DT_NEEDED libinitparity.so whose .init_array constructor must run
 * before _start. The constructor prints `PARITY 0` and sets the flag that makes
 * init_parity_value() return 42; _start exits 0 only when both the constructor
 * ran and the call reached the DSO. A direct harness that poses the wrapper's
 * constructor call with bad SysV parity traps reason 6 inside the constructor
 * or prints a nonzero parity, so this leg fails.
 *
 * build: gcc -pie -O1 -nostdlib -fno-omit-frame-pointer -fcf-protection=none
 *        -fno-stack-protector -Wl,-e,_start -Wl,-z,nopack-relative-relocs
 *        -Wl,-rpath,'$ORIGIN' -L<dir> tests/fixtures/init_parity_main.c
 *        -linitparity -o init_parity_main
 */
#define SYS_exit 60

long init_parity_value(void);

static __attribute__((noreturn)) void exit_now(long code)
{
    __asm__ volatile("syscall"
                     :
                     : "a"((long)SYS_exit), "D"(code)
                     : "rcx", "r11", "memory");
    __builtin_unreachable();
}

void _start(void)
{
    exit_now(init_parity_value() == 42 ? 0 : 1);
}
