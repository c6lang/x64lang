/* SPDX-License-Identifier: MIT */
/* nullcall_live: an executed direct call to address 0.
 *
 * null_target is an undefined weak function, so the ELF resolves it to 0 and
 * the call becomes a direct `call 0` with no relocation. Unlike nullcall_dead
 * the instruction runs, so the two engines must produce their documented
 * outcomes: the native ELF faults with SIGSEGV (there is no code at address 0),
 * and the lifted program takes the dispatcher's reason-4 trap, printing
 * `x64lang: guest trap at 0x0000000000000000 reason 4` and exiting 132.
 *
 * tests/run.sh records the native status as evidence only; the assertion is
 * the lifted exit code and diagnostic, because a lifted run never reproduces a
 * host SIGSEGV (docs/semantics.md §8).
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_exit 60

/* Undefined and weak: the ELF resolves this reference to 0 (NULL). */
extern void null_target(void) __attribute__((weak));

void _start(void)
{
    /* Reached unconditionally: `call 0`. */
    null_target();
    /* Dead once the dispatcher traps; kept so the program is well formed if
     * the call ever returned. */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
