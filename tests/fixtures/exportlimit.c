/* SPDX-License-Identifier: MIT */
/* tests/fixtures/exportlimit.c -- a tiny shared object exporting four symbols.
 *
 * Built with `-shared -fPIC -nostdlib` and passed through --lib to give a
 * direct lift a small, deterministic number of dynamic exports (STT_FUNC,
 * STB_GLOBAL, STV_DEFAULT, defined), so --max-exports can be tested below,
 * at, and above the real count without depending on the host's libc.
 *
 * build: gcc -shared -fPIC -O1 -nostdlib tests/fixtures/exportlimit.c \
 *            -o build/fixtures/libexportlimit.so
 */
int exportlimit_add(int a, int b) { return a + b; }
int exportlimit_sub(int a, int b) { return a - b; }
int exportlimit_mul(int a, int b) { return a * b; }
int exportlimit_xor(int a, int b) { return a ^ b; }
