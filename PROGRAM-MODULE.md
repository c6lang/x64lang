# Program modules: `x64lang --program-module`

Status: implemented and verified. This file is the reference for the flags, the
module layout, the host wiring, the measured cost on the official static
BusyBox, and the gap that is still open for `exec`.

Scope of the change (all inside x64lang; no host, adapter or firmware change):

| file | change |
| --- | --- |
| `src/x64/link.c6` | `--program-module` process-wide mode: `set_program_module()`, `program_module()`, `module_like()` (the shape a program module and a `--module` DSO share); `rtld_table()` now includes it |
| `src/x64/link/relocs.c6`, `src/x64/link/deps.c6` | an undefined symbol / a missing `DT_NEEDED` becomes a loader row in this mode too, instead of a hard error |
| `src/main.c6` | `--program-module` flag, help text, `--table-base` accepted, `--module` + `--program-module` refused, lift cache off in this mode |
| `src/x64/lift.c6`, `src/x64/lift/dispatch.c6`, `src/x64/lift/plt.c6`, `src/x64/lift/fixups.c6` | the metadata block, the import stubs, the external linkage of lifted bodies and the import rows are emitted for `module_like()`, not only for `--module` |
| `scripts/build-wasm.sh` | `--program-module`: the same imported-Memory/imported-Table link as `--module`, plus the export set a loader reads; a pre-lifted `.ll` is accepted in the loader modes |
| `tests/program_module.sh`, `tests/program_module.mjs` | the acceptance leg (wired into `tests/run.sh` as M4 L39) |
| `tests/fixtures/pm/hello2.c`, `tests/fixtures/pm/dsoprobe.c`, `tests/expected/pm_hello2.out` | the two fixtures the coexistence leg uses |

## 1. Flags

```
x64lang <static-ET_EXEC> --program-module [--table-base <n>] [-o out.ll]
scripts/build-wasm.sh --program-module [--table-base <n>] [--global-base <n>]
                      [--initial-memory <n>] [--max-memory <n>]
                      <input.elf|input.ll> <output.wasm> [extra cc flags...]
```

* `--program-module` (lifter): lift the whole program — entry discovered from
  `e_entry`, `@_start` emitted — and additionally emit the module metadata block
  (`@x64_module_*`), the import rows (`@x64_import_*`) and the published
  dispatch table, with every lifted body carrying external linkage.
* `--table-base <n>` (decimal): this module's first slot in the shared table.
  Recorded in the IR *and* passed to `wasm-ld --table-base=n`; the two must be
  the same number (the host checks that they are, see §5).
* `scripts/build-wasm.sh --program-module`: adds `--import-memory`,
  `--import-table`, `--no-entry`, `--global-base`, `--table-base`,
  `--initial-memory/--max-memory`, `-DX64_RTLD=1` (so `wasm/x64_rtld.c` is
  linked) and the export list of §2. It is refused with `--native`, and
  `--module` + `--program-module` together are refused (a module has no entry).
* A program module is **not** a DSO: it keeps its own process windows
  (`@x64_mem`, `@x64_stack`, `@x64_heap`, `@x64_mmap`, `@x64_rt`, and the TLS
  window when the ELF has a `PT_TLS`), while `--module` declares those
  `external` and lets the loader place them.

## 2. Module layout

Imports (the loader-facing contract; the runtime imports are exactly what the
monolithic wasm32 link imports):

```
env.memory                      the process's one WebAssembly.Memory
env.__indirect_function_table   the process's one WebAssembly.Table
env.__x64_host_{exit,fd_write,fd_read,fd_close,clock_gettime,getpid,
                argc,envc,arg,env}     (default link: the ten services)
linux.syscall                          (alternative: scripts/build-wasm.sh
                                        --linux-abi, one import, nr + a1..a6)
```

Nothing else. In particular a program module defines no memory and no table, so
`new WebAssembly.Instance` for it takes the host's two objects by identity.

Exports, in three groups:

1. the program itself — `_start() -> i64` (the lifted entry: load image,
   relocations, IFUNC slots, initial stack, constructors, guest `_start`, guest
   destructors, return `rax`), `x64_init_module(i64)`, `x64_fini_module(i64)`,
   `x64_program_abi()`, `x64_runtime_abi()`.
2. the loader interface the runtime already exports in this link —
   `__x64_call(i64, ptr)`, `x64_slot_lookup`, `x64_rtld_register_module`,
   `x64_rtld_register_export`, `x64_rtld_finish_module`, `x64_rtld_stat`,
   `x64_rtld_at_base`, `x64_rtld_slot_{addr,slot,count}` (the cross-module map
   the dispatcher's unknown arm reads), `x64_last_trap{,_module,_offset}`.
3. the module metadata a loader reads, all exported **data** symbols (a wasm
   global whose value is the symbol's linear-memory offset, which is how the
   loader gets the address without a symbol table):

| export | content |
| --- | --- |
| `x64_module_soname` | `ptr` to the module's soname (the file name when `DT_SONAME` is absent) |
| `x64_module_{base,size,text_size,data_size,bss_size}` | guest image base/size and the three section totals |
| `x64_module_needed{_count,_missing_count}`, `x64_module_needed`, `x64_module_needed_missing` | `DT_NEEDED` names and the subset this lift could not find |
| `x64_module_init{_count}`, `x64_module_init_array`, `x64_module_fini{_count}`, `x64_module_fini_array` | `DT_INIT`/`DT_FINI_ARRAY` guest addresses |
| `x64_module_table{_base,_count,_addrs,_slots,_kinds}` | this module's window in the shared table: base, row count, and the three parallel row arrays `addr/slot/kind` |
| `x64_import{_count,_names,_sym,_offset,_addend,_type,_bind}` | one row per undefined symbol (empty for a static ET_EXEC; populated for a PIE/DSO-shaped input) |
| `x64_sym{_count,_names,_addr,_mod,_kind}` | the export table (`dlsym`'s input; empty for a stripped static binary) |
| `x64_win{_count,_base,_size,_ptr}` + `x64_win_add` + `x64_probe` | the guest window table the module's own `@x64_addr` uses |

Metadata row semantics (`x64_module_table_*`): row `i` says *guest address
`addr[i]` resumes in table slot `slot[i]`*; `kind[i] == 1` marks a runtime
trampoline (`dlopen`/`dlsym`/`dlclose`/`dlerror`), `0` a lifted function. That
is the whole host/guest contract for registering a module's code — the loader
copies the `(addr, slot)` pairs into the program's `@x64_rtld_slot_*` map (or
into its own registry) and can then dispatch into this module.

Data segments: the module's globals are its own data window at `--global-base`,
in this shape for `tests/fixtures/hello` at `--global-base 1048576`:

```
0x100000   @x64_mem (image), @x64_rt, @x64_stack, @x64_heap, @x64_mmap,
           the runtime's tables, the metadata rows   30,072,168 bytes of data
+64 KiB    the host-side C stack of wasm/x64_runtime.c (__stack_pointer =
           31,186,288), i.e. the linker's default --stack-size
```

`@x64_mmap` (16 MiB), `@x64_heap` (4 MiB), `@x64_stack` (8 MiB + 4 KiB pad) and
`@x64_rt` (64 KiB) are `zeroinitializer` globals, and wasm-ld emits them as
zeroed data segments in this link: that is where the ~30 MB comes from, and it
is a property of the existing loader link (`--rtld` alone has the same size),
not of this mode. It gzips to **36,765 bytes** for hello, so the cost is an
on-disk/cache concern, not a runtime one: gzip 30 MB → 36 KiB.

Elem segment: `--table-base <n>` puts this module's functions at slots
`[n, n + <number of address-taken lifted functions>)`. For hello that is one
slot (`n`), for BusyBox 3,869 functions at `[65536, 69405)`; the *dispatch
rows* are a different, larger count (57,308 for BusyBox: one per basic-block
leader too) and several rows may name the same slot.

## 3. `_start`, the stack and argv

`_start` is the same entry the monolithic link exports, unchanged:

1. `@x64_load_image()` copies the ELF's `PT_LOAD` bytes from the embedded
   blob into `@x64_mem` (the lift carries the image bytes, so the loader never
   reads the ELF);
2. `@x64_load_tls` / `@x64_tls_setup` when the ELF has a `PT_TLS`;
3. `@x64_apply_relocs()`, `@x64_apply_ifuncs()`;
4. `sp = @x64_init_stack()` builds the Linux initial stack — `argc`, `argv[]`,
   a NULL `envp`, `auxv` (`AT_PHDR`/`AT_ENTRY`/`AT_BASE`/`AT_PAGESZ`…) — at the
   top of the 8 MiB `@x64_stack` window. `argv`/`envp` come through the
   runtime's process interface (`__x64_host_argc`/`_arg`/`_env`, or the
   compile-time `X64_LINUX_ABI_ARGV` vector in a `--linux-abi` build);
   `__x64_host_argc() == -1` keeps the M2 legacy rsp constant;
5. `rflags = 514`, x87/MXCSR reset, `@x64_init_program()` (the guest's
   `DT_INIT` + `init_array`), then the guest entry at `%st.rip` with `%rsp`
   from step 4, then `@x64_fini_program()`, then `ret i64 <rax>`.

So the host does not build a stack and does not pass an `argv` pointer: it
publishes `argc/argv/envp` through the import it already had to provide, calls
`_start()`, and reads the return value (or catches the exit import). **A loader
must not call `x64_init_module(0)` before `_start`** — `_start` already runs the
program's constructors; a second call would run them twice. `x64_init_module`/
`x64_fini_module` are exported for the DSO case and for a host that runs the
constructors itself instead of using `_start`.

## 4. Host wiring (exact)

`tests/program_module.mjs` is the reference host; this is everything it does:

```js
const memory = new WebAssembly.Memory({ initial: N_PAGES, maximum: N_PAGES });
const table  = new WebAssembly.Table({ initial: T, maximum: T, element: 'anyfunc' });
const imports = { env: { memory, __indirect_function_table: table,
                         __x64_host_exit, __x64_host_fd_write, /* …the ten… */ },
                  linux: { syscall } };           // --linux-abi shape only
const instance = new WebAssembly.Instance(new WebAssembly.Module(bytes), imports);
instance.exports._start();                        // returns i64, or the exit import throws
```

* every module of the process gets the *same* `memory` and `table` objects, and
  declares the same `--initial-memory`/`--max-memory` and at least the same
  table size (a module that declares more fails the import with `LinkError`);
* each program module gets its own `--global-base` (a 30 MB window each) and a
  disjoint `--table-base` window, so nothing it owns overlaps another module's;
* the metadata is read through the exported data globals: `exports.<name>.value`
  is the linear-memory offset, and the rows are then read with a `DataView`;
* the lowest slot the module publishes must equal `x64_module_table_base` — that
  is how the host detects an IR that was lifted with a different `--table-base`
  than it was linked with;
* a DSO in the same instance is a `--module` lift: the host places its windows
  itself (writing `@x64_win_ptr`), sharing the *process* windows (stack, heap,
  mmap, rt) with the program module by guest base, then registers it through
  `x64_rtld_register_module`/`register_export` and writes the `(addr, slot)` row
  into the program's `@x64_rtld_slot_*` map. `x64_win_add` is how a loader-owned
  guest window (the descriptor strings) becomes readable by the program module.

## 5. Verification

`C6C=/home/winger/.local/bin/c6c ./build.sh` → rc 0;
`./tests/insns.sh` → PASS; `./tests/run.sh` → `PASS: x64lang M4` (see the
report for the counts). The new leg is M4 L39:
`tests/program_module.sh` → `PASS: program module`, 56 ok lines:

* hello and hello2 lifted with `--program-module`, each run through one
  external Memory and Table: `_start` exported, image metadata named, the
  module's slots in its own table window, stdout byte-identical to
  `tests/expected/hello.out` / `pm_hello2.out`, exit 0;
* the monolithic link of the same `tests/fixtures/hello.c` produces the same
  stdout and exit (`tests/run_host.mjs`), so the mode is transparent;
* two program modules + one DSO in one Memory/Table: 5+5 windows disjoint, table
  windows `[1,+1)` and `[4096,+1)`, both `_start`s run, the DSO's function lands
  at slot 12288, `x64_win_add` accepts the loader window, the DSO is registered
  as module 1 (`pm_mark` at `0x10001000` → slot 12288), and the dispatch through
  the program's `__x64_call` reaches the DSO body (marker `0xc6` in the shared
  heap window).

`patch-program-module.diff` carries the script's contents but not its mode, so
`chmod +x tests/program_module.sh` after applying it (every other `tests/*.sh`
is executable in the tree).

## 6. The official static BusyBox

Input: `/home/winger/c6x-guests/final/elf/e435053a/36cb337928452e93/guest.fixed.elf`
(1,145,088 bytes, static `ET_EXEC`, stripped, uClibc BusyBox 1.36).

```
$ time build/x64lang guest.fixed.elf --program-module --table-base 65536 -o bb.ll --stats
x64lang: stats functions=3869 instructions=325344 syscalls=220 traps=6 \
         modules=1 relocs=0 exports=0 dispatcher=57308 skipped=2
```

| step | time | result |
| --- | --- | --- |
| lift (IR) | 29.4 s | 200,682,446 bytes of LLVM IR, 3,869 functions / 325,344 instructions, 2 functions skipped (SSSE3/SSE4 `0f 38` / `0f 3a` encodings) |
| wasm link (`-Oz`, clang 19) | 312.9 s | 50,435,239-byte module (30 MB zeroed windows + ~20 MB code) |

Run (argv through the existing host mechanism, one external Memory of 512 MiB
and a 131,072-slot Table):

```
$ PM_IMAGE_BYTES=536870912 PM_TABLE_SLOTS=131072 \
  node tests/program_module.mjs run bb.wasm --argv busybox,echo,hello \
       --expect-out hello.expected --expect-exit 0
ok: the module imports env.memory instead of defining it
ok: the module imports env.__indirect_function_table instead of defining it
ok: the module defines no memory and no table of its own
ok: the module exports _start as a function
ok: the module metadata names its image (base 0x400000, 1171456 bytes)
ok: the module publishes 57308 dispatch row(s) in table window [65536, 122844)
ok: every published slot lies inside the recorded table window
ok: the lowest published slot 65536 is exactly the recorded window base (the metadata and the link agree)
ok: table.get(slot) is non-null for every slot the module published
ok: the slot just past the module's last one (69405) is still empty
ok: the module carries its own 6 process windows …
ok: exit code 0 matches --expect-exit 0
ok: stdout is byte-identical to hello.expected (6 bytes)
ok: 13 program-module checks
```

`busybox echo hello` printed `hello\n` and exited 0 through the program-module
path; lift + link + run is one 1145 KiB ELF → a 50,435,239-byte module in
**342 s** on this machine (a second run of the same link took 244 s, so the
wasm-ld half is I/O bound). Note `exports=0`: the binary is stripped and statically linked, so it has
no `.dynsym` and publishes no `dlsym` symbols — a program module needs none for
its own run.

## 7. What the loader still lacks for `exec`

1. **One guest address space, not one per program module.** Each program module
   defines its own windows, so `0x400000` means "this module's image" in every
   one of them; two program modules share the *wasm* memory but each has a
   private *guest* address space. That is right for `exec` (one image runs at a
   time) and wrong for sharing a data pointer between two programs. A real
   shared guest layout needs the program module to declare its windows
   `external` like `--module` does, with the loader placing them — the machinery
   exists (`x64_win_add`, `@x64_win_ptr`), but a program module's image would
   then have to be placed at its guest base by the host, and the lift would have
   to stop embedding `PT_LOAD` bytes into its own data window. That is the next
   step, not a bug in this one.
2. **`exec` state.** `_start` builds its own initial stack and runs the
   constructors, but nothing stops the *previous* program: no `exit`/`fini`
   handshake, no `AT_EXECFN`/`fd` inheritance, no signal-disposition reset, and
   the old program's `@x64_rt` (its dlopen registry, trap record, buffers) is
   still reachable through the old instance. A loader that runs `_start` on a
   fresh instance is correct only if the old instance is never entered again.
3. **Refcount / NODELETE only.** `dlclose` semantics are the `--module` ones: no
   unmapping, slots never recycled, code stays. `exec` needs "the old program
   module is gone", which is the same problem as (2).
4. **Table sizing is the loader's.** A module cannot grow a table that has
   already been imported, and a program module publishes its window only after
   the link; the loader must size the one table for the sum of all modules'
   windows (BusyBox alone needs 122,844 slots).
5. **`argv` is a runtime property, not a module property.** The ten-service
   build asks the host for `argc/argv` at `_start` time — one process interface
   per instance, which is what an `exec` needs, but the program module cannot
   carry its own `argv` unless the link pins it (`X64_LINUX_ABI_ARGV`).
