/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/main_tls.c — a PIE that reads and writes libtls.so's TLS.
 *
 * libtls.so owns `__thread long tls_var = 7` and is built with
 * -ftls-model=initial-exec, so its two accessors reach the variable through the
 * GOT word R_X86_64_TPOFF64 fills and a %fs-relative load/store. _start reads
 * the .tdata init value (7), stores 9 through tls_set() and reads it back, so
 * the native reference is exit 0 with no stdout and the two exits 1 and 2 mean
 * "the initialiser was not copied into the block" and "the store did not land
 * in the block" respectively.
 *
 * build (docs/m2-design.md 11.2; -ltls must follow the source so --as-needed
 * does not drop the library):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' \
 *       -L<dir> tests/fixtures/m2/main_tls.c -ltls -o main_tls
 */
#define SYS_exit 60

long tls_get(void);
void tls_set(long v);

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
    if (tls_get() != 7)
        exit_now(1);
    tls_set(9);
    if (tls_get() != 9)
        exit_now(2);
    exit_now(0);
}