/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/smc_ok.c — data-driven dispatch, the supported half of
 * self-modification.
 *
 * ops[] lives in writable .data. _start replaces ops[0] (initially plus)
 * with minus, then calls through the table: minus(50, 8) == 42. The store
 * lands in a non-executable segment, so the M2 store check must let it
 * through; native and lifted runs must both exit 42.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' -L<dir> \
 *       tests/fixtures/m2/smc_ok.c -o smc_ok
 */
#define SYS_exit 60

static long plus(long a, long b)
{
    return a + b;
}

static long minus(long a, long b)
{
    return a - b;
}

static long (*volatile ops[])(long, long) = { plus, minus };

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
    ops[0] = minus;
    exit_now(ops[0](50, 8));
}
