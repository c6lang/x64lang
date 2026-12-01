/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/main_add.c — a PIE whose _start calls libadd.so's add().
 *
 * _start calls add(20, 22) through the PLT (the relocatable object carries
 * R_X86_64_PLT32 against add) and exits with the returned value, so the
 * native reference is exit 42 and no stdout.
 *
 * build (docs/m2-design.md 11.2; -ladd must follow the source on toolchains
 * whose gcc passes --as-needed, otherwise the library is dropped untested):
 *   gcc -pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
 *       -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,'$ORIGIN' \
 *       -L<dir> tests/fixtures/m2/main_add.c -ladd -o main_add
 *
 * Linker outcome (GNU ld 2.41): the final ET_DYN carries a
 * R_X86_64_JUMP_SLOT for add, not R_X86_64_PLT32; PLT32 is the input .o's
 * relocation and ld consumes it into the PLT stub. With the design's
 * "-ladd tests/.../main_add.c" order (library before the object) this gcc's
 * --as-needed drops libadd.so, no DT_NEEDED is written, and the PLT slot
 * becomes R_X86_64_NONE; the source-before-library order above is required.
 * Adding -Wl,--emit-relocs keeps the input PLT32 against add in .rela.text
 * (and still runs natively as exit 42), which is what the design's readelf
 * self-check and the section-relocation-based fixup pre-scan need.
 */
#define SYS_exit 60

long add(long a, long b);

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
    exit_now(add(20, 22));
}
