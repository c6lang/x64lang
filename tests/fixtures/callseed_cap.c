/* SPDX-License-Identifier: MIT */
/* tests/fixtures/callseed_cap.c — the cap case of a synthesized seed.
 *
 * tests/fixtures/callseed.c covers the seed that can be bounded. This one is
 * the shape that cannot: the direct call target is symbol-less *and* its body
 * has no ret/hlt/jmp terminator anywhere near it (a long straight line of
 * arithmetic), so neither the symbol tables nor the terminator rule can say
 * where the function ends. The lift must stop at LF_SEED_CAP_INSNS /
 * LF_SEED_CAP_BYTES with a diagnostic that names the synthesized seed, the
 * address and the cap -- never guess a size, and never keep decoding into
 * whatever the next function is.
 *
 * tests/run.sh removes callseed_cap_blob's symbol (`objcopy
 * --strip-symbol=callseed_cap_blob`) and asserts the error. The exit code of
 * the fixture is unimportant; the lift never gets that far. */
#define SYS_exit 60

/* 2100 `inc` instructions exceed LF_SEED_CAP_INSNS (2048) before the compiler's
 * own terminator, and the pair of them is wider than any symbol body in the
 * image, so whichever cap binds first is the one the diagnostic must name. */
static __attribute__((noinline)) long callseed_cap_blob(long x)
{
    __asm__ volatile (".rept 2100\n\tinc %0\n\t.endr" : "+r"(x));
    return x;
}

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
    exit_now(callseed_cap_blob(1));
}
