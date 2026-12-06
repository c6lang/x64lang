/* SPDX-License-Identifier: MIT */
/* tests/fixtures/m4/modprobe.c — the second wasm module of the cross-instance
 * dispatch proof (tests/m4_table_dispatch.sh, docs/wasm.md §2.6).
 *
 * This is not a guest ELF: it is a plain wasm32 module that the *host*
 * instantiates after the lifted main module, into the same WebAssembly.Memory
 * and the same WebAssembly.Table. It is what a runtime-loaded DSO looks like
 * from the shared table's point of view: an elem segment that publishes two
 * functions at a fixed slot window (--table-base=8192) and one data window
 * (--global-base=2097152) inside the shared image.
 *
 *   x64_probe(st)      the target the main module's @__x64_call dispatches to:
 *                      it writes the marker 0xc6 at MODPROBE_MARK and returns.
 *                      Its signature is `void (i32)`, i.e. the lifted ABI
 *                      `(ptr %st) -> void`, so a call_indirect through the
 *                      shared table type-checks.
 *   x64_probe_bad(st)  `int (i32)`: the same slot window, a different wasm
 *                      signature. A call_indirect to it must trap, not
 *                      silently return, which is the type-safety check.
 *
 * The two arrays are `used` and address-taken, which is what makes wasm-ld emit
 * the elem segment at all: a function whose address is never taken gets no
 * table slot (docs/wasm.md §2.6, "only address-taken functions get a slot").
 *
 * build (tests/m4_table_dispatch.sh):
 *   clang --target=wasm32 -O2 -nostdlib -ffreestanding -fno-builtin -Wall \
 *       -Wl,--no-entry -Wl,--import-memory -Wl,--import-table \
 *       -Wl,--initial-memory=67108864 -Wl,--max-memory=67108864 \
 *       -Wl,--global-base=2097152 -Wl,--table-base=8192 \
 *       -Wl,--export-if-defined=x64_probe_slots \
 *       -Wl,--export-if-defined=x64_probe_bad_slots \
 *       tests/fixtures/m4/modprobe.c -o probe.wasm
 */
#define MODPROBE_MARK 0x2ff000

/* The dispatch target: the shared signature, an observable side effect, no
 * guest state. %st is unused because the point is the call itself. */
void x64_probe(int st) __attribute__((used));
void x64_probe(int st)
{
    (void)st;
    *(volatile unsigned char *)(MODPROBE_MARK) = 0xc6;
}

/* The wrong-signature twin. */
int x64_probe_bad(int st) __attribute__((used));
int x64_probe_bad(int st)
{
    (void)st;
    return 1;
}

/* Address-taken: these two words are the module's published table indices, and
 * the host reads them back out of the shared memory (exactly like the lifted
 * module's @x64_dispatch_fn rows) instead of guessing the linker's order. */
void (*const x64_probe_slots[])(int) __attribute__((used)) = { x64_probe };
int (*const x64_probe_bad_slots[])(int) __attribute__((used)) = { x64_probe_bad };