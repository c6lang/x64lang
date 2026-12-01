/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/libpacked.c — the DT_RELR negative fixture.
 *
 * Built without -Wl,-z,nopack-relative-relocs so a modern binutils, when the
 * distribution enables packed relative relocations by default, turns the
 * pointer below into DT_RELR instead of .rela.dyn RELATIVE. M2 must reject it
 * (docs/m2-design.md 1.5 / 11.4 L12c) with a message that names DT_RELR and
 * suggests relinking with -z nopack-relative-relocs.
 *
 * Toolchain outcome (gcc 12.3, GNU ld 2.41): the exact command below still
 * emits a plain .rela.dyn with RELACOUNT (4) and no DT_RELR, so unless the
 * runner adds -Wl,-z,pack-relative-relocs the L12c leg is skip:, not FAIL.
 * With that extra flag this ld does emit DT_RELR, so the negative leg can be
 * made live on this toolchain rather than skipped.
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -shared -fPIC -O1 tests/fixtures/m2/libpacked.c -o libpacked.so
 */
static const char packed_text[] = "packed";

/* used: keep the address-bearing table even if the load is folded. */
static const char *const packed_ptr __attribute__((used)) = packed_text;

long packed_first(void)
{
    return (long)packed_ptr[0];
}
