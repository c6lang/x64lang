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

## Status — M2 done (multi-DSO, closed-set dlopen, SMC trap)

Implemented and tested today (binary version `0.3.0-m2`):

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
  `switch` over the lifted function entries. An unknown target is
  `guest trap ... reason 4` (exit 132); there is no interpreter fallback.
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
  `%x64.state`/ZF/SF/CF/OF/PF, four guest windows, the 11-syscall runtime
  (`read`, `write`, `writev`, `close`, `brk`, `mmap`, `munmap`,
  `clock_gettime`, `getpid`, `exit`, `exit_group`), deterministic IR, and
  native/wasm32 differential tests. M2 extends it; it does not rewrite it.
- `./tests/run.sh` ends `PASS: x64lang M2` (172 ok, 0 FAIL; one skip: the
  `dlopen` fixture has no native reference because its `dl*` symbols stay
  undefined for the runtime trampolines, while lifted-native and wasm32 both
  exit 42). `tests/insns.sh` passes its 59 records, `tests/m2_runtime.sh`
  passes 29 checks, and the 9-module C6 suite runs 620 tests with 0 failures.

Not implemented yet (each limit is an error or a trap, never a silent guess):

- runtime re-lifting, JIT, checkpoint/resume, and interpreter fallback: SMC
  writes and unknown indirect targets trap (exit 132); they are not re-lifted;
- arbitrary `dlopen`: only lift-time inputs are loadable, `dlclose` is
  NODELETE (no unmap, no fini, no data reset), binding is immediate, and there
  is no lazy binding or PLT lifting;
- TLS (`%fs`, `TPOFF*`/`TLSGD`/`TLSDESC`), IFUNC, `DT_RELR` (a typed link
  error with relink advice), `DT_REL`, `TEXTREL`, `DT_SYMBOLIC`, symbol
  versions, `mprotect`/RELRO, threads, signals, `fork`/`exec`, and guest
  argv/env;
- 32-bit wasm pointer windows: the guest can only address the image (≤ 8 MiB
  per module, ≤ 16 modules), the 64 KiB stack, the 4 MiB heap, the 16 MiB
  mmap window, the 64 KiB rt window, and the module slots under `0x10000000`;
  there is no general 64-bit address space;
- only those 11 syscalls; no open/stat/socket, and no `errno` (there is no
  TLS);
- integer subset only: no `adc`/`sbb`, general 16-bit (`0x66`) operands,
  x87/SSE/AVX/MMX, string ops, `loop`/`jrcxz`, or atomics;
- `call`/`ret` stay flattened onto LLVM calls (no guest return address), the
  `rcx`/`r11` clobber after `syscall` is not modelled, and `AF` is not updated;
- `jmp rel32` into the middle of another lifted function is a lift-time error,
  and a `foo@plt` address used as a function pointer is not dispatcher-known.

## Quick start

```sh
./build.sh                                  # c6c -> build/x64lang (alias: build/x64lift)
./build/x64lang app -o app.ll               # deterministic LLVM IR
./build/x64lang app --lib dist/libdep.so -o app.ll --stats
./build/x64lang app --lib dist/libplug.so --lift-all -o app.ll
./scripts/build-wasm.sh app app.wasm --lib dist/libdep.so
node tests/run_host.mjs app.wasm --expect-exit N
./tests/run.sh                              # full M1 + M2 acceptance
./tests/insns.sh                            # instruction differential (59 records)
./tests/m2_runtime.sh                       # dlopen/SMC runtime self-check (29)
for m in types diag elf link decode ir machine lower lift; do
    c6c -I src -test "src/x64/$m.c6" || exit 1
done
```

`build.sh` needs the C6 compiler; override its path with `C6C=/path/to/c6c`.
`tests/run.sh` also needs `gcc`, `clang`, `node` and `sha256sum` (and optionally
`opt`/`qemu-x86_64`). Every test is offline and reproducible. The C6 suite is
run one module per `c6c` process: c6c's test registry is a fixed 512-slot
table, so one command over the whole import closure can silently drop tests.

## CLI

```sh
$ ./build/x64lang --version
x64lang 0.3.0-m2

$ ./build/x64lang main_add --lib libadd.so --dump-symbols
[main_add] image base=0x0000000000000000 size=0x5000 entry=0x0000000000001020 ...
[main_add] symbol  0x0000000000001020 size=29     _start
[libadd.so] image base=0x0000000000000000 size=0x1000 entry=0x0000000000000000 ...
...

$ ./build/x64lang main_add --lib libadd.so -o main_add.ll --stats
x64lang: wrote main_add.ll (26536 bytes of LLVM IR)
x64lang: stats functions=4 instructions=15 syscalls=1 traps=0 modules=2 \
relocs=2 exports=3 dispatcher=4

$ ./scripts/build-wasm.sh --native main_add main_add.native --lib libadd.so
$ ./scripts/build-wasm.sh main_add main_add.wasm --lib libadd.so
```

The CLI takes exactly one positional input (the main program); DSOs are given
with repeatable `--lib <path>` or resolved through repeatable
`--lib-path <dir>` from `DT_NEEDED`. `--lift-all` also lifts every sized
`STT_FUNC` in `.symtab` (needed when a local function is only called through a
pointer). `--dump-symbols` prefixes each line with `[<module>]` once there is
more than one module; `--stats` reports `functions`, `instructions`,
`syscalls`, `traps`, `modules`, `relocs`, `exports` and `dispatcher` (the case
count of `@__x64_call`). A failed lift never leaves a half-written `.ll`
behind; errors print `x64lang: <message>` on stderr with exit code 1 (input
error) or 2 (usage error), and a guest trap exits 132 (134 for a bad address).
The `inspect`/`build`/`verify` subcommands described in `docs/product.md` are
the product surface of M3, not of today's binary.

## Layout

```text
src/main.c6          CLI driver
src/x64/types.c6     fixed-width integers, GPR numbers, RFLAGS bits
src/x64/diag.c6      diagnostics with guest address / bytes
src/x64/elf.c6       ELF64 + dynamic-section reader (bounded, no execution)
src/x64/decode.c6    x86_64 decoder (hard errors, no guessing)
src/x64/ir.c6        deterministic LLVM IR text buffer
src/x64/machine.c6   lifter state, CPU-state/flags/memory IR helpers
src/x64/lower.c6     per-instruction semantics
src/x64/link.c6      module model: symbols, relocations, GOT/PLT, init order
src/x64/lift.c6      seeds, CFG, multi-module IR emission
wasm/x64_runtime.c   the syscall + dlopen + SMC runtime (wasm32 + native)
wasm/host-node.mjs   Node host adapter
wasm/host-worker.mjs browser Worker host adapter
scripts/build-wasm.sh  lift -> clang -> wasm-ld -> .wasm (+ sha256)
tests/run.sh         the M1 + M2 acceptance test
tests/insns.sh       the instruction differential (59 records)
tests/m2_runtime.sh  dlopen/dlsym/dlclose/dlerror + SMC runtime self-check
tests/wasm_runtime.sh runtime + Node host self-check (M1, mock module)
tests/host_worker_smoke.mjs  Worker host self-check
docs/                product, design, semantics, wasm, m1/m2-design, roadmap, ...
```

Guest memory is a set of explicit windows (details in `docs/semantics.md` §6
and §12):

| window | base | size |
| --- | --- | --- |
| image (module 0) | ELF `image_base` (ET_EXEC) or `0x10000000` (ET_DYN) | `image_size` ≤ 8 MiB |
| DSO module (id 1..n) | `0x10000000 + id * 0x01000000` | `image_size` ≤ 8 MiB |
| stack | `0x7fffff800000` | 64 KiB |
| heap | `0x4000000` | 4 MiB |
| mmap | `0x5000000` | 16 MiB |
| rt | `0x6000000` | 64 KiB |

## Documentation

- [`docs/product.md`](docs/product.md) — product definition, wasm-linux
  vertical, milestones and gates.
- [`docs/design.md`](docs/design.md) — frontend architecture and IR model; §7
  keeps the M0 target text with the M2 as-built differences marked.
- [`docs/m2-design.md`](docs/m2-design.md) — the frozen M2 engineering
  contract: modules, relocations, dispatcher, dlopen, SMC, tests.
- [`docs/semantics.md`](docs/semantics.md) — the exact ISA subset, flag and
  memory semantics, syscall contract, M2 program model, and every deliberate
  deviation.
- [`docs/wasm.md`](docs/wasm.md) — the wasm runtime, host ABI, M2 services,
  build pipeline and reproducibility contract.
- [`docs/m1-design.md`](docs/m1-design.md) — the historical M1 contract and its
  as-built deviations.
- [`docs/roadmap.md`](docs/roadmap.md) — M0 → M4 with acceptance criteria per
  stage, wasm-linux first.
- [`docs/coding-style.md`](docs/coding-style.md) — mandatory C6 rules.

## Copyright and licenses

Translation does not change copyright ownership. A translated binary is
another representation of the original work and remains subject to the
original software's license. x64lang is a tool, not a license bypass: users
are responsible for having the right to translate and distribute the input
binary. The frontend's own license is not declared yet; it must land in `LICENSE`
before the first release, and third-party notices belong in `NOTICE`. No
third-party lifter code (in particular no AGPL McSema/RetDec/Remill code) is
copied into this repository; only public ISA documentation is referenced.
