# Integration of the six dynamic-module items

Tree: `/tmp/int`, copied from `/home/winger/x64lang` `e03ef57` (clean) with
`rsync -a --exclude build`. Reference copy: `/tmp/int-pristine`.

| item | what it adds | main files |
|---|---|---|
| 1 | runtime guest window table `@x64_win_add`, binary-search `@x64_addr`/`@x64_probe` | `src/x64/lift/addr.c6`, `lift.c6`, `machine.c6`, `tests/win_table.sh` |
| 2 | shared imported memory/table dispatch, `@x64_dispatch_*`, `@x64_rtld_slot_*`, `--rtld` mode | `lift/dispatch.c6`, `link/model.c6`, `tests/m4_table_dispatch.{sh,mjs}` |
| 3+4 | `--module` mode: one DSO, no entry, externalised process memory, `FX_IMPORT`, `@x64_import_stub_<n>`, `@x64_module_*` | `src/main.c6`, `lift.c6`, `lift/module.c6`, `lift/driver.c6`, `link.c6` |
| 5+6 | runtime loader `wasm/x64_rtld.c`, host `__x64_host_load_module`, `-DX64_RTLD` | `wasm/x64_rtld.c`, `wasm/x64_runtime.c`, `scripts/build-wasm.sh` |

Patch order: mod2 (3+4) → w2 (2) → w3 (5+6) → w1 (1). All four applied with
`patch -p1`; three files needed a hand merge, listed below.

## Conflicts and their resolution

1. `scripts/build-wasm.sh` — w2 rewrote the link step into one
   `if [ "$MODULE" -eq 1 ] || [ "$RTLD" -eq 1 ]` block (`--import-memory`,
   `--import-table`, `--table-base`, export list); the rtld patch's hunks #1/#2
   added a second `RTLD` variable, `-DX64_RTLD=1` and `wasm/x64_rtld.c` to the
   old single-mode link line. Those two hunks were dropped from the patch
   (`head -1391 /tmp/w3/patch-rtld.diff`) and merged by hand into the new
   block: `RTLD` stays one variable, `-DX64_RTLD=1` + `wasm/x64_rtld.c` +
   the seven `--export-if-defined=x64_rtld_*`/`x64_slot_lookup` flags apply to
   the `--rtld` link only, `--module` keeps its own export list. MEM flags are
   space-separated (`--initial-memory 134217728`), the patch's `=` form is not
   accepted by the script.
2. `src/x64/lift.c6` — the module-mode `external` declarations of
   `@x64_mem`/`@x64_stack`/`@x64_heap`/`@x64_mmap`/`@x64_rt` and the window
   table rewrite touch the same emission function. Resolution: keep the
   one `bool dso = x64.link.module_mode();` branch, emit the *mutable* window
   arrays (`@x64_win_base/_size/_ptr`, `@x64_win_count`, `@x64_win_add`) in
   both modes and only the row *contents* differ (module mode starts with null
   pointers, the host fills them). `lift/module.c6` is included before
   `lift/addr.c6` so `lf_emit_window_table` sees the module-mode helpers.
3. `src/x64/lift/addr.c6` — w1 replaces the compile-time
   `@x64_addr` chain with a binary search over `@x64_win_base/_size/_ptr[_count]`
   exactly where w2's module-mode branch made the five process pointers
   external. Both survive: the search is unchanged, it just reads the pointer
   array at run time, so a module-mode module whose pointers the host filled in
   and a default module whose pointers are constants take the same code path.
   `lf_emit_window_table` now emits `@x64_win_count = global i64 <n>` (was a
   constant chain) — that is why every default artifact hash moves.
4. `src/x64/lift/driver.c6`, `lift/discover.c6` — jump-table seeding kept in
   both (the module patch and the window patch each rewrote neighbouring
   code in `driver.c6`); `discover.c6` is untouched by w1, so the seeding is
   still emitted before the dispatch tables are built.
5. **Semantic gap, not a textual conflict** — item 2's dispatcher reads the
   emitted `@x64_rtld_slot_addr/_slot/_count` arrays, while item 5's loader kept
   its own `g_slot_addr/g_slot_idx` map. The two patches never touched the same
   line, so `patch` found no conflict; the result was a loader that registered a
   module the dispatcher could not see (the E2E demo trapped reason 4). Fixed in
   `wasm/x64_rtld.c`: `rt_publish_slots()` mirrors `g_slot_*` into the emitted
   arrays (weak symbols, so a `--rtld`-less IR still links) after every
   `rt_slot_add`, so `x64_slot_lookup` and `@__x64_call` see one map.
6. `wasm/x64_runtime.c` — all 14 rtld hunks are inside `#ifdef X64_RTLD`; with
   `-DX64_RTLD` undefined the file expands to the pre-patch expressions byte for
   byte (default artifacts and `--soft-mmu` unchanged), and the identity-syscall
   forwarding stays in both modes.

## Changes made after the patches (integration only)

- `wasm/x64_rtld.c`: `rt_publish_slots()` + weak `@x64_rtld_slot_*` externs (item 5 → item 2, see 5 above).
- `tests/win_table.sh` needs `chmod +x` — `diff -ruN` cannot carry the mode; run `chmod +x tests/win_table.sh` once after applying `patch-all-items.diff`.
- `tests/expected/default-artifacts.sha256` regenerated from the integrated
  build (the window item changes every default `.ll`/`.wasm`; the 3
  `build/mmu-sw/*-default.wasm` rows come from `tests/mmu_sw.sh`). Verified:
  102/102 rows match, 0 drift. The `--soft-mmu` rows are untouched.
- `demo/rtld-m1/` (new): the end-to-end demo below.

## Proven end to end — `demo/rtld-m1`

`sh demo/rtld-m1/build.sh && node demo/rtld-m1/host.mjs` → **24/24 checks,
`foo(7,5)=12` printed by the lifted guest.**

Two real ELF objects (`libfoo.c`, `mainstub.c`) are lifted by
`scripts/build-wasm.sh --module` into two wasm modules that share one
`WebAssembly.Memory` and one `WebAssembly.Table`. `main.wasm`'s lifted
constructor calls `dlopen("libfoo.so")` → `env.__x64_host_load_module` → the
host loader (items 5/6) instantiates `libfoo.wasm` with the same memory/table,
reads its descriptor, `x64_rtld_register_module/_export`, `_initialize`,
`x64_init_module(0)`; the lifted `dlsym("foo")` finds the symbol, and the call
`f(7,5)` leaves through `@__x64_call` → item 2's addr→slot map → `call_indirect`
into `libfoo.wasm`'s `foo` → back with 0xc. Before the bytes exist the same
`dlopen` fails softly (NULL + `dlerror`, host reason 1 = NOTFOUND), also proven.

Three steps are demo-local, and the demo says so in `host.mjs`:

1. **The descriptor is hand-written** (`demo/rtld-m1/desc.c`, linked into the
   real lifted module). Item 4/8 does not emit descriptor IR yet, so nothing in
   the tree can produce the 80-byte header + 32-byte rows. The stub is built
   from the fixture's own `nm -D` `st_value`s and its `DT_SONAME`, and the host
   validates every row against the shared table before registering.
2. **The host installs the process windows** (`@x64_win_ptr` rows + PT_LOAD
   bytes of the image). A `--module` lift externalises
   `@x64_mem`/`@x64_stack`/... and cannot place them; the layout is the
   embedder's. The process windows are shared between the two modules (same
   guest base → same bytes), the image window is private per module.
3. **The descriptor's names are relocated into a loader window** with item 1's
   `@x64_win_add`. Every `--module` image claims guest base `0x10000000` (module
   slot 0), so one module's data cannot be addressed through another module's
   window table; the host reads the strings as linear-memory offsets and
   re-materialises them at `0x30000000` in a window it adds at load time. A
   per-module base from the lift (and an emitted descriptor carrying guest
   addresses) removes this step.

`dlopen` of an already-loaded path, `dlclose` (fini + nulled slots, NODELETE
semantics) and reload into a fresh instance are *not* in this demo; they are
exercised by the w3 prototype below.

## Suites

| command | result |
|---|---|
| `C6C=/home/winger/.local/bin/c6c ./build.sh` | rc 0, `47651` symbols |
| `./tests/insns.sh` | PASS |
| `./tests/run.sh` | `PASS: x64lang M4`, 595 ok, 1 skip, 0 FAIL — the x87 "trap if run" test block now pins the decoder's two-tier contract (docs/semantics.md 2.12); unit tests 1310 across 10 modules (decode 123 / machine 171 / lower 406 / lift 512) |
| `./tests/win_table.sh` | PASS (10 checks) |
| `./tests/m4_table_dispatch.sh` | PASS (27 checks) |
| `./tests/mmu_sw.sh` | 21 FAIL vs 29 at `e03ef57`, all 21 also fail there (benchmark-timing checks + the 8 `.ll drifted` rows, which are stale-artifact drift in the untouched tree: its manifest does not match its own fresh build; regenerated here) |
| `/tmp/w3/demo/run.sh` with `X64LANG=/tmp/int` | 58/58 PASS — prototype loader (dlopen/dlsym/dlclose/reload) against the integrated `wasm/` |

## Not integrated

- `/tmp/w3/patch-adapter.diff` (sha256 `5425de90…`) is **not** applied: it
  targets `web/x64-alpine/web/adapter.mjs` at rtos-c6 `c2b3505`, i.e. a
  different repository, and is only for the browser demo. Apply it there, on a
  copy, against that commit.
- Items 4/8 in the original numbering (descriptor emission from the lift,
  per-module base) are not in any of the four patches; see 1 and 3 above.