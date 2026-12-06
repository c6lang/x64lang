/* SPDX-License-Identifier: MIT */
/* nullcall_dead: a guarded call to an undefined weak function.
 *
 * The linker resolves an undefined weak function to address 0 and a static
 * link drops the PLT32/PC32 relocation that named it, so the taken arm of the
 * guard holds a bare `call 0` in .text with no relocation. gcc keeps that arm
 * because the condition is a volatile load, but the object is zero at run
 * time, so the null call never executes.
 *
 * What the fixture proves: a reloc-free direct call to address 0 is the
 * dispatcher's reason-4 runtime trap, not a lift-time "call target is not a
 * lifted function entry" error, and the never-taken arm changes no observable
 * behavior. The lifter must also split the block after the call (the trap path
 * ends in `unreachable`), which tests/run.sh checks with the LLVM verifier.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fcf-protection=none ...
 */
#define SYS_write 1
#define SYS_exit 60

static const char msg[] = "nullcall: dead null call not taken\n";

/* Undefined and weak: the ELF resolves this reference to 0 (NULL). */
extern void null_target(void) __attribute__((weak));

/* Volatile, so the compiler keeps the branch and the call, and zero at run
 * time, so the arm is never entered. */
volatile unsigned long null_guard;

void _start(void)
{
    long ret = 0;
    /* write(1, msg, sizeof(msg) - 1) */
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_write), "D"(1L), "S"(msg),
                        "d"((long)(sizeof(msg) - 1))
                      : "rcx", "r11", "memory");
    if (null_guard)
        null_target();
    /* exit(0) */
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(0L)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
