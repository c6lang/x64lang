/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m2/libtls.c — the TLS negative fixture.
 *
 * __thread tls_var with the initial-exec model produces a local-exec-style
 * TLS relocation (R_X86_64_TPOFF64) in the DSO, which M2 must reject with
 * "TLS is not supported in M2" (docs/m2-design.md 5.2 / 11.4 L12b).
 *
 * Toolchain outcome (gcc 12.3, GNU ld 2.41): the exact command emits one
 * R_X86_64_TPOFF64 against tls_var and DT_FLAGS STATIC_TLS, so the L12b leg
 * is live rather than skipped. If another compiler cannot emit a TLS
 * relocation with -ftls-model=initial-exec, the build command may fail and
 * run.sh prints skip: (docs/m2-design.md 11.4).
 *
 * build (docs/m2-design.md 11.2):
 *   gcc -shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs -fPIC \
 *       -ftls-model=initial-exec tests/fixtures/m2/libtls.c -o libtls.so
 */
__thread long tls_var = 7;

long tls_get(void)
{
    return tls_var;
}

void tls_set(long v)
{
    tls_var = v;
}
