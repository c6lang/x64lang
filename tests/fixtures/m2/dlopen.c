/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/dlopen.c — dlopen/dlsym/dlclose through the M2 runtime.
 *
 * _start opens libadd.so with RTLD_NOW, looks up add, calls add(20, 22),
 * closes the handle and exits 42 only if every step succeeded:
 *
 *   dlopen fails                         -> exit 1
 *   dlsym fails                          -> exit 2
 *   dlclose fails                        -> exit 3
 *   add(20, 22) != 42                    -> exit 4
 *
 * The three dl* calls must stay SHN_UNDEF; docs/m2-design.md section 8.2 binds
 * them to the runtime trampolines. Linker outcome (GNU ld 2.41): the design's
 * --unresolved-symbols=ignore-all alone makes ld drop them completely (no
 * .dynsym entries and three R_X86_64_NONE slots in .rela.plt), so the M2
 * runtime has nothing to bind. Add -Wl,-E (or build this fixture with
 * -shared -Wl,-e,_start) so ld keeps UND dlopen/dlsym/dlclose plus their
 * R_X86_64_JUMP_SLOT slots. Either way there is no honest native reference:
 * the host loader has no definition for the three symbols and the native
 * binary dies in the loader before _start, so tests/expected/m2/dlopen.exit
 * (42) is the fixture's defined success code, used by the lifted legs only.
 * It is not a fabricated lifted transcript. Adding -Wl,--emit-relocs keeps
 * the four input PLT32 references in .rela.text too.
 *
 * build (docs/m2-design.md 11.2 plus the -Wl,-E note above):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-E -Wl,-rpath,'$ORIGIN' \
 *       -L<dir> tests/fixtures/m2/dlopen.c -o dlopen
 */
#define SYS_exit 60
#define RTLD_NOW 2

extern void *dlopen(const char *path, int flags);
extern void *dlsym(void *handle, const char *name);
extern int dlclose(void *handle);

typedef long (*binop)(long, long);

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
    void *h = dlopen("libadd.so", RTLD_NOW);
    if (h == 0)
        exit_now(1);

    binop f = (binop)dlsym(h, "add");
    if (f == 0) {
        dlclose(h);
        exit_now(2);
    }

    long v = f(20, 22);
    if (dlclose(h) != 0)
        exit_now(3);
    exit_now(v == 42 ? 42 : 4);
}
