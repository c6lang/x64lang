/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/libundef.c — a DSO with an undefined data object.
 *
 * -fPIC sends the access to undefined_here through the GOT, so the linked DSO
 * carries R_X86_64_GLOB_DAT against the SHN_UNDEF symbol undefined_here. M2
 * must reject the module at lift time (docs/m2-design.md 5.6):
 *
 *   x64lang: <main>: libundef.so: relocation at 0x... (R_X86_64_GLOB_DAT)
 *            needs symbol 'undefined_here', which no module defines
 *
 * The functions are noinline so the load/store survive -O1 and both the read
 * and write GOT slots are visible.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs \
 *       tests/fixtures/m2/libundef.c -o libundef.so
 */
extern long undefined_here;

__attribute__((noinline)) long read_undefined(void)
{
    return undefined_here;
}

__attribute__((noinline)) void write_undefined(long v)
{
    undefined_here = v;
}
