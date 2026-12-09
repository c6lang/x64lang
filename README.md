# x64lang

**x64lang** treats x86_64 machine code as a source language for LLVM:
ELF/DSO binaries are parsed, lifted to LLVM IR, and then compiled by LLVM for
a target such as wasm32, native x86_64, ARM64 or RISC-V.

**Product goal:** the first vertical is **wasm-linux** — a verifiable
frontend/runtime for moving licensed x86_64 Linux binaries to wasm32 (Node and
browser Worker), not a research demo and not a license bypass. ARM64/RISC-V are
later backends, after the wasm path is stable. See
[`docs/product.md`](docs/product.md) for the product definition and gates.

This is an independent C6 project. `x64lang` is a **binary lifter**: x86_64 is
untyped, variable-length machine code, so the frontend recovers a control flow
graph, the CPU state, guest memory and the syscall ABI — it is not a text
parser. Everything it cannot prove is a **hard error with the guest address and
the raw bytes**, never a silent guess.

## Status — M1–M4 implemented (`0.4.0-m3` package surface)

M1 and M2 are implemented and tested: the multi-DSO program model, closed-set
`dlopen`, the dispatcher and the SMC trap all work, and the wasm runtime is
real code, not a test shim. **M3 adds the delivery surface** — a zero-dependency
ESM package, a DOM-free core, a Worker protocol for Node and the browser, the
Linux-shaped initial stack (ABI 3), structured traps with a diagnostic table,
streaming capture/budgets/cancellation, `--notice`, and the lift/wasm caches.

The **M3 acceptance gate landed** (M3-A, `0fc0105`); the
**M4 cross-backend gate has landed** too: `tests/run.sh` now runs `L20`–`L38` and ends
`PASS: x64lang M4` — 227 ok with one explained `dlopen` skip (M1/M2 172 ok,
M3 53 ok, M4 2 ok), plus 688 C6 unit tests with 0 failures. M4-1 (`1c0d21d`)
makes the native reference build for aarch64 and riscv64, and M4-2 (`5f9af23`)
maps `lock`/`xchg`/`mfence` to LLVM atomics; `tests/m4_cross.sh` and
`tests/m4_atomics.sh` run the same IR on x86-64, qemu-aarch64, qemu-riscv64 and
wasm32 and require byte-identical output. The narrow M3 tests below remain the
per-card evidence.

### What M3 adds

- **Package surface** (`package.json`, `0.4.0-m3`): Node >= 20, ESM only,
  zero runtime dependencies, MIT. Exports `.`, `./api`, `./worker`, `./core`
  and `./package.json`. The package is `private: true` — this tree is packed
  locally (`npm pack`) for verification, it is not published to npm.
- **Main-thread API** (`js/api.mjs`): `createRuntime(options)` →
  `{ run, dispose, argv, env }`; `run()` → `{ exitCode, stdoutBytes,
  stderrBytes, error?, truncated, cache }`.
- **Worker API** (`js/worker-api.mjs`, `js/worker-host.mjs`):
  `createWorkerRuntime`, `createNodeWorkerFactory`,
  `createBrowserWorkerFactory`, `workerUrl`; one message protocol, a lazily
  created worker, hard termination for `AbortSignal`/`timeoutMs`, and **no
  shared memory**.
- **DOM-free core** (`js/core.mjs`): no `node:*` import and no
  `process`/`Buffer`/DOM access. The Node adapter (`js/node-api.mjs`) loads
  `node:fs`, the default stdin and the default worker factory only when the
  Node main thread actually needs them. `wasm/host-node.mjs` and
  `wasm/host-worker.mjs` remain as re-export shims for M1/M2 callers.
- **ABI 3** (`wasm/x64_runtime.c` plus the lifter): the
  `x64_program_abi()`/`x64_runtime_abi()` probes (both return 3),
  `x64_init_stack()` for the Linux-shaped argv/env stack, a 144-byte frozen
  trap record behind `x64_last_trap()` with `x64_last_trap_module()`/
  `x64_last_trap_offset()`, and the `@x64_diag_fn_*` function table. Without
  `argv`/`env` the initial `rsp` is the M2 constant and M1/M2 fixture output
  is byte-identical.
- **Ten host imports** under `env`: the six M1 imports (`fd_write`, `fd_read`,
  `fd_close`, `clock_gettime`, `getpid`, `exit`) plus four process imports
  (`argc`, `envc`, `arg`, `env`). The exact signatures are in
  [`docs/wasm.md`](docs/wasm.md) §5.
- **Errors and notice**: `X64TrapError` carries `kind`, `where`, `reason`,
  `addr`, `value`, up to 16 instruction bytes, `symbol`, `module`, `offset`,
  `exitCode` and a multi-line `panel`; `X64HostError` carries a stable `code`.
  `x64lang --notice` prints the licensing/limits statement and exits 0.
- **Caching**: the CLI lift cache (`--cache-dir`, `--no-cache`) keys on each
  module's build-id (or file SHA-256), the lift options and the tool version;
  the Node wasm cache is opt-in through `createRuntime({ cacheDir })`. The
  browser Cache API is **not** implemented; a browser keeps only an in-process
  map, and byte/`Module` inputs never touch a disk cache.
- **Narrow M3 tests**: `tests/m3_hash.sh`, `tests/m3_args.sh`,
  `tests/m3_panel.sh`, `tests/m3_api.sh`, `tests/m3_stream.sh`,
  `tests/m3_worker.sh`, `tests/m3_chromium.sh` (headless Chromium; skips when
  the browser is absent), `tests/m3_cache.sh`, `tests/m3_wasm_cache.sh`,
  `tests/m3_notice.sh` and `tests/m3_docs.sh`. They are offline and
  deterministic; the Chromium leg only connects to `127.0.0.1`.

### M1/M2 base (unchanged by M3)

- **Program model**: one program = N modules (the main executable, every
  `DT_NEEDED` DSO, and any `--lib` input), all known at lift time and emitted
  as **one LLVM module**. Module 0 is the main program; an `ET_DYN` module
  takes the slot `0x10000000 + id * 0x01000000` (DSOs start at
  `0x11000000`), and every module gets its own guest window.
- **Relocations / GOT**: `R_X86_64_64`, `PC32`, `PLT32`, `GLOB_DAT`,
  `JUMP_SLOT`, `RELATIVE`, `COPY`, `32`, `32S` and `PC64` are resolved at lift
  time; GOT slots are real guest memory. PLT stubs are **not** lifted: `call
  foo@plt` becomes a direct call to the defining module, while `call *r/m` and
  `jmp *r/m` (`ff /2`, `ff /4`) keep the indirect shape.
- **Dispatcher**: indirect targets go through `@__x64_call`, a deterministic
  `switch` over every lifted function entry **and every basic-block leader of
  every lifted function** (deduplicated). A block case stores the target in
  `%st.rip`, calls the function that owns the block, and the function's
  synthetic `entry` block switches on `%st.rip` to the matching guest label;
  direct calls, init/fini and IFUNC resolvers store the callee entry there too.
  An unknown or non-boundary target is `guest trap ... reason 4` (exit 132);
  there is no interpreter fallback.
- **Closed-set `dlopen`**: `dlopen`/`dlsym`/`dlclose`/`dlerror` work only for
  libraries that were lifted (`DT_NEEDED` or `--lib`). Failure returns 0 or -1
  plus a `dlerror` string; runtime `dlopen` of a new `.so` is not supported.
- **Constructors**: `DT_INIT`/`init_array` run dependencies-first before the
  entry, `DT_FINI`/`fini_array` in reverse order after a normal return, and the
  same `x64_init_module(id)` runs on the first `dlopen`.
- **SMC trap**: every guest store goes through `@x64_store_addr`; a write into
  lifted executable bytes prints `x64lang: self-modifying code at 0x...:
  write to 0x... width N` and exits 132. Rewriting data (function-pointer
  tables, GOT slots) still takes effect on the next indirect call.
- The M1 base is unchanged: ELF64 reader, bounded x86_64 decoder, explicit
  `%x64.state`/ZF/SF/CF/OF/PF, four guest windows, the 12-syscall runtime
  (`read`, `write`, `writev`, `close`, `brk`, `mmap`, `mprotect`, `munmap`,
  `clock_gettime`, `getpid`, `exit`, `exit_group`), deterministic IR, and
  native/wasm32 differential tests. `mprotect` is a software page-permission
  table: PROT_NONE/read/write faults are deterministic (exit 134), and
  `PROT_READ|PROT_WRITE` restores access; `PROT_EXEC` is accepted but not
  enforced because lifted code never fetches from guest bytes
  (`docs/semantics.md` §6/§7).

## What M3 does not do

Each limit is an error or a trap, never a silent guess:

- **No interpreter, JIT or runtime re-lifting.** Self-modifying code is a
  diagnosed trap (exit 132); an unknown indirect target is reason 4 (exit 132).
  There is no checkpoint/resume protocol.
- **No arbitrary `dlopen`.** Only lift-time inputs are loadable; `dlclose` is
  NODELETE (no unmap, no fini, no data reset), binding is immediate, and there
  is no lazy binding or PLT lifting.
- **No TLS, `STT_GNU_IFUNC` symbol lookup, `DT_RELR`, `DT_REL`, `TEXTREL`,
  `DT_SYMBOLIC`, symbol versions, RELRO page protection, threads, signals,
  `fork`/`exec`, guest signals or guest `errno`.** `mprotect` enforces
  read/write permissions through its software page table but does not
  implement PROT_EXEC fetch protection (lifted code is Wasm code).
  `R_X86_64_IRELATIVE` slots
  are supported: the guest resolver runs before `_start` and its return value
  fills the GOT slot (`docs/semantics.md` §12.7). `AbortSignal`/`timeoutMs` are host cancellation, not
  signals; on the main thread they are cooperative (checked at host import
  boundaries), and only a worker run is hard-terminated.
- **No general 64-bit address space.** wasm32 can address only the module
  windows (≤ 16 MiB each, ≤ 16 modules), the 64 KiB stack, the 4 MiB heap, the
  16 MiB mmap window and the 64 KiB rt window.
- **Only the 12 syscalls above.** No `open`/`stat`/socket, no file mappings,
  no `MAP_FIXED`, no partial `munmap`.
- **Integer subset only.** No x87/AVX/MMX, `loop`/`jrcxz`, `pushf`/`popf` or
  `musttail`; `adc`/`sbb` (the accumulator forms and every group-1
  register/r-m form), general 16-bit (`0x66`) operands, the SSE2 subset,
  `bsf`/`bsr` and `tzcnt`/`lzcnt` (`f3 0f bc`/`f3 0f bd`) are lifted (§2.2 — a
  zero-source `bsf`/`bsr` leaves the destination unchanged, which is this
  implementation's documented choice for an architecturally undefined result,
  while a zero-source `tzcnt`/`lzcnt` returns the operand width and sets CF).
  `movs`/`stos`/`lods`/
  `cmps`/`scas` and their `rep`/`repe`/`repne` forms are lifted (§2.8), with
  `cld`/`std` maintaining `DF`.
- **`call`/`ret` stay flattened** onto LLVM calls (no guest return address),
  the `rcx`/`r11` clobber after `syscall` is not modelled, and `AF` is not
  updated.
- **No browser Cache API and no persistent compiled `WebAssembly.Module`.**
  The Node wasm cache is explicit (`cacheDir`) and Node-only; a browser uses
  only an in-process map. `{ path }` is Node-only.
- **No Node-worker cold-start budget assertion yet.** The main-thread cold
  start and the four `.wasm` sizes are measured against the §7.8 hard budgets;
  the worker startup number is a documented budget, not a test assertion.
- **M4 covers little-endian aarch64/riscv64 only.** `clang --target=…` plus
  `ld.lld` builds the native reference for both, and `qemu-aarch64` /
  `qemu-riscv64` run it in the gate. Big-endian hosts, unaligned guest atomics
  and non-Linux hosts are not covered; `atomicrmw` relies on natural alignment.
- Test time is offline: no network, and the browser leg binds only
  `127.0.0.1`.

## Quick start

```sh
./build.sh                                  # c6c -> build/x64lang (alias: build/x64lift)
./build/x64lang app -o app.wasm             # default: the direct wasm32 backend
./build/x64lang app -o app.ll --backend=ir  # the explicit LLVM-IR pipeline
./build/x64lang app --backend=c99 -o app.d/ # standard C99 source tree (multi-file)
./scripts/c99.sh app app.bin --time         # ... and compile+link it with the host cc
./build/x64lang app --lib dist/libdep.so -o app.ll --backend=ir --stats
./build/x64lang app --lib dist/libplug.so --lift-all -o app.ll --backend=ir
./scripts/build-wasm.sh app app.wasm --lib dist/libdep.so
node tests/run_host.mjs app.wasm --expect-exit N
./tests/run.sh                              # the M1+M2+M3+M4 acceptance gate
./tests/insns.sh                            # instruction differential (59 records)
./tests/m2_runtime.sh                       # dlopen/SMC runtime self-check (29)
./tests/linux_abi_native.sh                 # native C99 syscall bridge (real mkdirat/open/read/ioctl)
for m in types diag elf link decode ir machine lower lift; do
    c6c -I src -test "src/x64/$m.c6" || exit 1
done
```

`build.sh` needs the C6 compiler; override its path with `C6C=/path/to/c6c`.
`tests/run.sh` also needs `gcc`, `clang`, `node` and `sha256sum` (and optionally
`opt`/`qemu-x86_64`). Every test is offline and reproducible. The C6 suite is
run one module per `c6c` process: c6c's test registry is a fixed 512-slot
table, so one command over the whole import closure can silently drop tests.
A module assembled from parts is tested through its parent: the C99 backend is
one module, `src/x64/c99.c6`, which `#include`s `src/x64/c99/*.c6` (the same
pattern as `src/x64/lift.c6`), so `c6c -test src/x64/c99.c6` is its only unit
run — a part compiled on its own does not parse. See `docs/c99-design.md` §6.

M3 test commands (each one is also a card gate):

```sh
for t in m3_hash m3_args m3_panel m3_api m3_stream m3_worker \
         m3_chromium m3_cache m3_wasm_cache m3_notice m3_docs; do
    flock /tmp/x64lang-verify.lock "tests/$t.sh" || exit 1
done
```

Tests are serialised with `flock /tmp/x64lang-verify.lock` because compile and
link steps share the build directory. `tests/m3_chromium.sh` prints `skip:` and
still passes when Chromium is not installed; missing `gcc`/`clang` is a hard
failure, not a skip.

## Install and import

The repository is the package. `npm pack` produces a zero-dependency tarball;
unpack it and import the subpaths (Node >= 20, ESM only):

```js
import { createRuntime, X64TrapError } from 'x64lang/api';
import {
    createWorkerRuntime,
    createNodeWorkerFactory,
    createBrowserWorkerFactory,
    workerUrl,
} from 'x64lang/api';
```

`x64lang` (the root export) re-exports the same public surface. `x64lang/core`
exposes the DOM-free validation/run helpers for adapters; `x64lang/worker` is
the worker-side entry (`createWorkerHost`). The package does not publish to
npm from this tree (`private: true`), so the relative paths
(`./js/api.mjs`, `./wasm/host-node.mjs`) used by the tests keep working
unchanged.

## Main-thread API

```js
import { createRuntime } from 'x64lang/api';

const runtime = await createRuntime({
    wasm: { path: 'build/app.wasm' },   // Node only; bytes/Module also work
    argv: ['app', '--flag'],            // turns on the process interface
    env: { LANG: 'C' },
    stdin: 'ping\n',                    // Uint8Array/ArrayBuffer/string/null
    stdout: (bytes) => process.stdout.write(bytes),
    stderr: (bytes) => process.stderr.write(bytes),
    captureLimit: 8 * 1024 * 1024,      // per stream, default 8 MiB
    maxOutputBytes: 64 * 1024 * 1024,   // stdout+stderr, default 64 MiB
    signal: AbortSignal.timeout(5000),
});
const result = await runtime.run();
console.log(result.exitCode, result.cache);
if (result.error) console.error(result.error.panel);
```

- `wasm` accepts a `WebAssembly.Module`, an `ArrayBuffer`/view, `{ bytes }`,
  `{ path }` (Node) or `{ url }` (platform `fetch`). A bad or missing input
  rejects with `X64HostError` (`code: 'options'`/`'wasm'`) before anything is
  instantiated.
- `argv`/`env` are snapshotted and frozen by `createRuntime`; passing either
  one enters **process mode**. Omitting both keeps the M2 constant `rsp`, so
  old artifacts and fixtures are unchanged. Limits: `argv` 1..256 entries
  (at most 8192 UTF-8 bytes each), `env` 0..256 entries, 49152 bytes total;
  overflow is a hard error, never a truncation.
- `stdin` is injected bytes or a UTF-8 string; `null`/omitted means the host
  stdin (`fs.readSync(0)` on the Node main thread, immediate EOF in a
  worker/browser). `read()` never blocks the event loop.
- `stdout`/`stderr` accept a function or `{ write(bytes) }`. One guest `write`
  is one sink call; async sinks are awaited in guest order before `run()`
  resolves. A `false` return from a Node `Writable` is ignored — no backpressure
  is modelled — and a throwing sink gives the guest `-EIO` while the run keeps
  the first sink error. Every stream is also captured, up to `captureLimit`;
  beyond that only the copy truncates (`truncated.*`), the stream continues.
- `maxOutputBytes` is the only hard output gate: the chunk that would cross it
  is not delivered and the run resolves with `exitCode: 1` and
  `error.code: 'budget'`.
- `run()` is single-use. `dispose()` is idempotent; a later `run()` fails with
  `code: 'disposed'`. A trap resolves with `exitCode: 132` (or 134) and an
  `X64TrapError`; a normal `exit` has no `error`.
- `timeoutMs` (1..3600000, omitted means none) and `signal` are **host**
  cancellations. On the main thread they are noticed at the next host import
  (fd read/write/close, clock, exit, argv/env), so a synthetic wasm loop that
  never calls an import cannot be preempted. In a worker they terminate it.

## Worker API

```js
import {
    createWorkerRuntime, createNodeWorkerFactory, workerUrl,
} from 'x64lang/api';

const runtime = await createWorkerRuntime({
    wasm: new Uint8Array(wasmBytes),   // bytes or WebAssembly.Module
    argv: ['app', 'alpha'],
    env: { FOO: 'bar' },
    stdin: 'ping\n',
    workerFactory: await createNodeWorkerFactory(),  // default on Node
    timeoutMs: 30000,
});
const { exitCode, stdoutBytes, error } = await runtime.run();
await runtime.dispose();
```

- On Node, `createWorkerRuntime` can use its default `worker_threads` factory;
  `createNodeWorkerFactory()` returns the same factory explicitly. In a
  browser, pass `workerFactory: createBrowserWorkerFactory(workerUrl)` or
  `workerUrl`. A browser module worker must be same-origin and served as
  `text/javascript`; `file://` does not work.
- The factory is called lazily on the first `run()`. `run()` is single-use and
  `dispose()` is idempotent. An abort or timeout hard-terminates the worker
  (a worker cannot cooperatively interrupt synchronous wasm).
- `wasm` must be bytes or a `Module`: a worker does not read files or fetch
  URLs, so read `{ path }`/`{ url }` first on the calling thread. `stdin` is
  copied unless `transferStdin: true`; `stdout`/`stderr` chunks are
  transferred one message per guest write.
- The terminal message is exactly one `exit` or `error`; the protocol carries
  an `id` (currently always 1), but there is no `SharedArrayBuffer` and no
  shared memory. Types: `types/worker.d.ts`.

## Errors and `--notice`

```js
import { X64Exit, X64TrapError, X64HostError } from 'x64lang/api';
```

- `X64Exit` is the internal guest-exit exception (`code & 0xff`); `run()`
  converts it to a status. It stays exported for M1/M2 callers.
- `X64TrapError` is produced only on the trap paths. Its `panel` is the exact
  multi-line diagnostic; `message` is its first line. Example:

  ```text
  X64TrapError: undefined instruction at 0x0000000000401000 (reason 3)
    bytes  0f 0b
    symbol _start (module badop, offset 0x0)
    exit   132
  ```

- `X64HostError.code` is one of `options`, `wasm`, `link`, `host`, `worker`,
  `aborted`, `timeout`, `budget`, `cache`, `abi`, `disposed`.
- `x64lang --notice` prints the frontend license, the translation-is-not-
  relicensing stance, the M3 limits and the no-authorization-bypass statement,
  then exits 0. It needs no input file and writes no output. `--help` lists
  `--notice`, `--cache-dir` and `--no-cache`.

## CLI

```sh
$ ./build/x64lang --version
x64lang 0.4.0-m3

$ ./build/x64lang main_add --lib libadd.so --dump-symbols --backend=ir
[main_add] image base=0x0000000000000000 size=0x5000 entry=0x0000000000001020 ...
[main_add] symbol  0x0000000000001020 size=29     _start
[libadd.so] image base=0x0000000000000000 size=0x1000 entry=0x0000000000000000 ...
...

$ ./build/x64lang main_add --lib libadd.so -o main_add.ll --backend=ir --stats
x64lang: wrote main_add.ll (26536 bytes of LLVM IR)
x64lang: stats functions=4 instructions=15 syscalls=1 traps=0 modules=2 \
relocs=2 exports=3 dispatcher=4

$ ./scripts/build-wasm.sh --native main_add main_add.native --lib libadd.so
$ ./scripts/build-wasm.sh main_add main_add.wasm --lib libadd.so
```

### Default backend: direct wasm32

`x64lang` emits wasm32 directly from the decoded x86-64 by default
(`src/x64/wasm/`); `-o` names the `.wasm`. The set of instructions it can encode
is the dispatch table in `src/x64/wasm/lower.c6`, and that table is also the
coverage number `--stats` reports (`coverage=<n> opcodes`, plus
`backend=direct`, `direct_functions=`, `direct_insns=` and
`unsupported_insns=`, always 0 on a successful run). An instruction outside the
table is a hard error -- no auto mode, no silent fallback to the IR pipeline:

```sh
$ ./build/x64lang app -o app.wasm
app: 0x0000000000401010 [0f 57 c0] sse unsupported by the direct backend
$ echo $?
1
```

The line is emitted once per run, names the decoder's address, every opcode byte
and the mnemonic, and no output file is written (not even a partial one: the
module is renamed into place only after it is complete). `--backend=ir` selects
the old lift -> LLVM IR -> clang pipeline explicitly and its bytes are
unchanged; `X64LANG_BACKEND=<ir|direct|c99>` sets the default when the flag is
absent, accepts only those three values, and `auto` is a usage error (exit 2).
IR-path-only options (`--lib`, `--lift-all`, `--dump-ir`, `--module`,
`--program-module`, `--rtld`, `--table-base`, `--soft-mmu`,
`--soft-mmu-outline`, the lift cache) are accepted by `--backend=ir` and
`--backend=c99`; the direct backend refuses them by name rather than ignoring
them.
`--soft-mmu-outline` needs `--soft-mmu`: it replaces that path's per-access
inline TLB probe with a call to the runtime's `x64_mmu_read`/`x64_mmu_write`
helper, so guest-visible behaviour is unchanged and the artifact is smaller
(`docs/wasm.md` §4a, measured sizes there); the inline path stays the default.

### C99 backend: standard C source

`--backend=c99` lifts the guest exactly like `--backend=ir` (same lifter, same
program model: multi-DSO, relocations, init/fini, ifuncs, the dispatcher) but
emits **C99 source** instead of LLVM IR text, and the host `cc` builds it. The
point is that the semantics live in one place: a new guest instruction changes
the lifter's IR, and `--backend=ir`, `--backend=direct` and `--backend=c99` all
follow from it (`docs/c99-design.md`).

Multi-file output is the default. `-o app.d/` writes `x64c_types.h` (types),
`x64c_globals.h` (extern globals), one `x64c_proto_N.h` per code slice,
`x64c_data_N.c` (constant arrays), `x64c_code_N.c` (functions) and a
`Makefile`; `make -j` compiles the slices in parallel and a translation unit
includes only the prototype headers of the slices it actually calls, so no
mega-header is ever parsed N times. `-o app.c` emits a single file, for small
programs and for debugging the emitter.

```sh
$ ./build/x64lang app --backend=c99 -o app.d/ --stats
x64lang: wrote app.d/ (3 code slices, 2 data slices)
x64lang: stats backend=c99 functions=412 instructions=58031 slices=5 ...

$ sh scripts/c99.sh app app.bin --time
c99: 3 code slices, 2 data slices
c99: lift 0.02s translate 0.11s cc 1.34s link 0.04s total 1.51s
```

`scripts/c99.sh` runs the whole pipeline (translate, compile with `nproc` jobs,
link with `-fuse-ld=lld` when it exists, two-level link above 500 slices) and
owns the defaults; `--opt auto` picks `-O0` when the generated C is 512 MiB or
more and `-O2` otherwise, `--jobs N` overrides the parallelism, `--single-file`
forces one file. `--c99-max-ops`, `--c99-jobs` and `--c99-max-includes` are the
emitter knobs. The gate for this backend is `tests/c99/run.sh` (differential
against the native reference, plus the slice-invariance leg), wired into
`tests/run.sh` as L40–L42.

The CLI takes exactly one positional input (the main program); DSOs are given
with repeatable `--lib <path>` or resolved through repeatable
`--lib-path <dir>` from `DT_NEEDED`. `--lift-all` also lifts every sized
`STT_FUNC` in `.symtab` (needed when a local function is only called through a
pointer). A seeded function whose only lift failure is a CPU-feature encoding
the decoder does not implement yet (VEX/EVEX/AVX prefixes, the SSE `0f ae`
fence/state group, the `0f 38`/`0f 3a` SIMD maps) is not an abort under
`--lift-all`: it is recorded, left out of the module and reported — one
`; skipped <symbol> at 0x<addr> ...` line in the IR header, the same line on
stderr, and a `skipped=<n>` field on the stats line (omitted when zero). Every
other lift error is still a hard, whole-program error, and a call to a skipped
function is the dispatcher's reason-4 trap, never a guessed body, so a survey
never claims to have lifted code it left out. `--dump-symbols` prefixes each
line with `[<module>]` once there is more than one module; `--stats` reports
`functions`, `instructions`, `syscalls`, `traps`, `modules`, `relocs`,
`exports` and `dispatcher` (the case count of `@__x64_call`). A failed lift
never leaves a half-written `.ll` behind; errors print `x64lang: <message>` on
stderr with exit code 1 (input error) or 2 (usage error), and a guest trap
exits 132 (134 for a bad address).

The CLI lifts only; it does **not** run the guest. `inspect`/`build`/`verify`
subcommands remain product targets of a later release, not part of M3. The
runtime ABI 3 symbols are emitted into the `.ll`/`.wasm`, and
`scripts/build-wasm.sh` exports the runtime probes and diagnostics tables the
Node/browser API needs.

### Lift cache and Node wasm cache

- `--cache-dir <dir>` enables the lift cache: `<dir>/lift/<key>.ll` plus a
  line-oriented `.manifest`. The key is SHA-256 of `x64lang-cache-v1`,
  `tool=0.4.0-m3`, `abi=3`, each module's `build-id:<hex>` (or
  `sha256:<hex>` when the ELF has no build-id), plus the `opt=` line with
  `lift_all=<0|1> soft_mmu=<0|1> mmu_outline=<0|1>`. A hit prints `cache=hit` (plus
  `build_id=` on `--stats`) and reuses the IR; a missing entry is
  `cache=miss`; a damaged entry is deleted, re-lifted and reported as
  `cache=corrupt`.
- `--no-cache` never reads, writes or deletes a lift-cache entry and adds no
  `cache=` field to stats. The cache is off by default; there is no implicit
  cache directory and no `X64LANG_CACHE_DIR` fallback in this tree.
- `createRuntime({ wasm: { path } | { url }, cacheDir })` (Node only) enables
  the **wasm** cache: `<cacheDir>/wasm/<sha256>.wasm` plus a four-line
  manifest. `RunResult.cache` reports `'off' | 'miss' | 'hit' | 'corrupt'`.
  Byte and `Module` inputs have no artifact to cache and stay `'off'`; a
  browser rejects `cacheDir` as an options error. A cache write failure warns
  once and never fails the run.

Budgets (§7.8) are hard, measured by `tests/budget.mjs`: `hello.wasm` ≤ 8 KiB,
`m2/main_add.wasm` ≤ 16 KiB, `m2/dlopen.wasm` and `multi.wasm` ≤ 32 KiB, the
`npm pack` tarball ≤ 256 KiB, main-thread cold start (compile+run) ≤ 25 ms and
Node worker startup+hello ≤ 500 ms. The worker number is not yet asserted by
a test; the other numbers are.

## Layout

```text
src/main.c6          CLI driver
src/hash.c6          SHA-256 (build-id fallback, cache keys)
src/x64/types.c6     fixed-width integers, GPR numbers, RFLAGS bits
src/x64/diag.c6      diagnostics with guest address / bytes
src/x64/elf.c6       ELF64 + dynamic-section reader (bounded, no execution)
src/x64/decode.c6    x86_64 decoder (hard errors, no guessing)
src/x64/ir.c6        deterministic LLVM IR text buffer
src/x64/machine.c6   lifter state, CPU-state/flags/memory IR helpers
src/x64/lower.c6     per-instruction semantics
src/x64/link.c6      module model: symbols, relocations, GOT/PLT, init order
src/x64/lift.c6      seeds, CFG, multi-module IR emission, ABI 3 symbols
src/x64/c99.c6       C99 backend: one module, #includes src/x64/c99/*.c6
src/x64/c99/*.c6     AST, parser, emitter core + the five instruction groups
wasm/x64_runtime.c   syscall + dlopen + SMC + ABI 3 runtime (wasm32 + native)
js/api.mjs           public API: createRuntime, createWorkerRuntime
js/core.mjs          DOM-free core: options, run loop, sinks, capture
js/errors.mjs        X64Exit, X64TrapError, X64HostError, panel
js/node-api.mjs      lazy Node helpers: fs stdin, worker factory, cacheDir
js/worker-api.mjs    host-side worker runtime (isomorphic)
js/worker-host.mjs   worker-side protocol entry (isomorphic)
js/cache.mjs         Node wasm artifact cache helpers (isomorphic, lazy node:*)
types/*.d.ts         public TypeScript declarations
wasm/host-node.mjs   compatibility shim -> ../js/api.mjs
wasm/host-worker.mjs compatibility shim -> ../js/worker-host.mjs
scripts/build-wasm.sh  lift -> clang -> wasm-ld -> .wasm (+ sha256)
tests/run.sh         the M1+M2+M3+M4 acceptance gate
tests/m3_*.sh        narrow M3 card tests
tests/m4_*.sh        narrow M4 cross-backend tests
docs/                product, design, semantics, wasm, m1/m2/m3-design, roadmap, ...
```

Guest memory is a set of explicit windows (details in `docs/semantics.md` §6
and §12):

| window | base | size |
| --- | --- | --- |
| image (module 0) | ELF `image_base` (ET_EXEC) or `0x10000000` (ET_DYN) | `image_size` ≤ 16 MiB |
| DSO module (id 1..n) | `0x10000000 + id * 0x01000000` | `image_size` ≤ 16 MiB |
| stack | `0x7fffff800000` | 64 KiB |
| heap | `0x4000000` | 4 MiB |
| mmap | `0x5000000` | 16 MiB |
| rt | `0x6000000` | 64 KiB |

## Documentation

- [`docs/product.md`](docs/product.md) — product definition, wasm-linux
  vertical, milestones, as-built M2/M3 surface and remaining product questions.
- [`docs/design.md`](docs/design.md) — frontend architecture, IR model and the
  M1/M2/M3 as-built shapes; §7 keeps the M0 target text with the M2
  differences marked.
- [`docs/m3-design.md`](docs/m3-design.md) — the frozen M3 engineering
  contract: ABI 3, initial stack, package/API, Worker protocol, streaming,
  traps/notice, caching/budgets and the L20–L36 test legs.
- [`docs/m2-design.md`](docs/m2-design.md) — the frozen M2 engineering
  contract: modules, relocations, dispatcher, dlopen, SMC, tests.
- [`docs/semantics.md`](docs/semantics.md) — the exact ISA subset, flag and
  memory semantics, syscall contract, program model, and every deliberate
  deviation.
- [`docs/wasm.md`](docs/wasm.md) — the wasm runtime, ABI 3, the ten host
  imports, Worker/streaming semantics, exit codes, build pipeline and limits.
- [`docs/m1-design.md`](docs/m1-design.md) — the historical M1 contract and its
  as-built deviations.
- [`docs/roadmap.md`](docs/roadmap.md) — M0 → M4 with acceptance criteria per
  stage, wasm-linux first, and the honest M3 remaining list.
- [`docs/coding-style.md`](docs/coding-style.md) — mandatory C6 rules.
- [`TODO.md`](TODO.md) — the execution checklist with card commit hashes.

## Copyright and licenses

Translation does not change copyright ownership. A translated binary is
another representation of the original work and remains subject to the
original software's license. x64lang is a tool, not a license bypass: users
are responsible for having the right to translate and distribute the input
binary. The frontend's own license is MIT (see [`LICENSE`](LICENSE)); the
`--notice` text and [`NOTICE`](NOTICE) state the same stance. No third-party
lifter code (in particular no AGPL McSema/RetDec/Remill code) is copied into
this repository; only public ISA documentation is referenced.
