/* SPDX-License-Identifier: MIT */
/* tests/fixtures/nulljmp.c — a direct `jmp` to address 0, native vs lifted.
 *
 * nullcall_dead/nullcall_live cover the same hole for the `call` encoding: an
 * undefined weak function is resolved to 0 by the linker, and a static link
 * drops the relocation that named it, so .text holds a bare `call 0` /
 * `jmp 0`. `e9 rel32` with rel32 = -(address of the next instruction) reaches
 * address 0 from anywhere in .text, so the encoding is spelled out with
 * `.byte`/`.long` and does not depend on a symbol existing.
 *
 * The branch is a *tail* position (the last real instruction of null_jump),
 * which is the shape glibc emits for a weak hook it tail-calls: the lifter
 * cannot seed address 0 as an entry, so the direct backend must lower it as
 * the dispatcher's reason-4 trap instead of refusing the function, and the
 * block after it stays reachable through the guard.
 *
 * Two behaviours, selected by -DTAKEN:
 *   (default)  the guard is 0, so the jump never runs: the lift has to
 *              succeed and the program prints its record and exits 0;
 *   -DTAKEN    the guard is 1, so the jump runs: the native ELF faults with
 *              SIGSEGV (there is no code at address 0) and the lifted program
 *              takes the reason-4 trap, printing
 *              `x64lang: guest trap at 0x... reason 4` and exiting 132.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

#ifdef TAKEN
static volatile int guard = 1;
#else
static volatile int guard = 0;
#endif

/* Undefined and weak: the linker resolves the reference to 0, and the
 * relocation that named it is applied and dropped, leaving the bare
 * `jmp 0` bytes this fixture is about -- the same thing that happens inside
 * the real binaries this behaviour was found in. A hand-written absolute
 * displacement cannot express it: the assembler does not know the section's
 * link address, so the target has to come from a relocation like this one. */
extern void null_target(void) __attribute__((weak));

/* A tail `jmp 0`: 0xe9 followed by the rel32 `null_target - . - 4`. The
 * assembler turns that into a PC-relative relocation with addend -4 against
 * null_target, and the linker (S = 0) writes -(address of the next
 * instruction), so the branch reaches address 0. */
static void null_jump(void)
{
    __asm__ volatile (".byte 0xe9\n\t"
                      ".long null_target - . - 4\n\t"
                      ".weak null_target\n\t"
                      :
                      :
                      : "memory");
}

static const char msg[] = "nulljmp: the guarded null jump was not taken\n";
static const char msg_taken[] = "nulljmp: the null jump returned\n";

void _start(void)
{
    if (guard)
        null_jump();
#ifndef TAKEN
    {
        long ret = 0;
        __asm__ volatile ("syscall"
                          : "=a"(ret)
                          : "a"((long)SYS_write), "D"(1L), "S"(msg),
                            "d"((long)(sizeof(msg) - 1))
                          : "rcx", "r11", "memory");
        (void)ret;
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
#else
    {
        long ret = 0;
        __asm__ volatile ("syscall"
                          : "=a"(ret)
                          : "a"((long)SYS_write), "D"(1L), "S"(msg_taken),
                            "d"((long)(sizeof(msg_taken) - 1))
                          : "rcx", "r11", "memory");
        (void)ret;
    }
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(1L)
                      : "rcx", "r11", "memory");
#endif
    __builtin_unreachable();
}