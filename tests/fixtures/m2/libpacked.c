/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/libpacked.c — the DT_RELR fixture.
 *
 * Built without -Wl,-z,nopack-relative-relocs so a modern binutils, when the
 * distribution enables packed relative relocations by default, turns the
 * pointer below into a DT_RELR bitmap instead of .rela.dyn RELATIVE. M2
 * decodes that table into the flat relocation array (src/x64/elf.c6
 * relr_decode / relr_emit), so the lift accepts the module and counts the
 * decoded slots in --stats relocs= (docs/m2-design.md 11.4 L12c):
 *
 *   relocs = .rela.dyn entries + .rela.plt entries + DT_RELR decoded slots
 *
 * Toolchain outcome (gcc 12.3, GNU ld 2.41): the exact command below still
 * emits a plain .rela.dyn with RELACOUNT (4) and no DT_RELR, so unless the
 * runner adds -Wl,-z,pack-relative-relocs the L12c leg is skip:, not FAIL.
 * With that extra flag this ld emits 2 table words that decode to 4 slots;
 * readelf -r prints them as "4 offsets" under .relr.dyn, and L12c compares
 * that number with the tool's own relocs= counter.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -shared -fPIC -O1 tests/fixtures/m2/libpacked.c -o libpacked.so
 *   gcc -shared -fPIC -O1 -Wl,-z,pack-relative-relocs \
 *       -Wl,-soname,libpacked-relr.so tests/fixtures/m2/libpacked.c \
 *       -o libpacked-relr.so
 */
static const char packed_text[] = "packed";

/* used: keep the address-bearing table even if the load is folded. */
static const char *const packed_ptr __attribute__((used)) = packed_text;

long packed_first(void)
{
    return (long)packed_ptr[0];
}