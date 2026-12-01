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

## Status — M1 done (wasm-linux static multi-function + real syscall runtime)

Implemented and tested today:

- ELF64 reader: program/section headers, `.text`/`.rodata`/`.data`, `.symtab`/
  `.dynsym` + string tables, `ET_EXEC` and basic `ET_DYN`; every offset and size
  is bounds-checked, and malformed input returns a structured error.
- Reachable-set lifting: starting at the entry, only functions reachable
  through direct `call rel32` targets are decoded and emitted. An unsupported
  opcode in an unreachable sized `STT_FUNC` does not block the lift; one in the
  reachable set is still a hard error with the guest address and raw bytes.
- Bounded x86_64 decoder: M0's subset plus `leave`, `push imm`/`push r/m`,
  `ret imm16`, `movsx`, `xchg`, `bswap`, `neg`/`not`, `imul` (2- and
  3-operand), one-operand `mul`/`imul`/`div`/`idiv`, `cdq`/`cqo`, `setcc`,
  `cmovcc`, `shl`/`shr`/`sar` (1/imm8/cl), multi-byte `nop`, `ud2`/`int3`, and
  `endbr64` as a no-op. Unknown opcodes, unknown addressing, indirect
  `call`/`jmp`, `adc`/`sbb` and SSE stay hard errors.
- LLVM IR generation: explicit `%x64.state` (GPRs, rip, rflags), explicit
  ZF/SF/CF/OF/PF, guest memory as `volatile` loads/stores through
  `@x64_addr(i64, i64)` / `@x64_check_range(i64, i64)`, four window globals,
  `declare i64 @__x64_syscall(i64, i64, i64, i64, i64, i64, i64)`,
  deterministic text output, guest functions named `x64_<addr>_<name>`, and
  `@_start` carrying the `stackrealign` attribute.
- Real syscall runtime: `wasm/x64_runtime.c`, one source built for wasm32 and
  native x86-64, implements `read`, `write`, `writev`, `close`, `brk`, `mmap`,
  `munmap`, `clock_gettime`, `getpid`, `exit`, `exit_group` with Linux
  `-errno` returns. `wasm/host-node.mjs` and `wasm/host-worker.mjs` are the two
  host adapters; `scripts/build-wasm.sh` does lift -> clang -> wasm-ld and
  records the sha256.
- Differential tests: `hello`, `sumloop`, `aluops`, `multi` and `reachable`
  run through the real runtime natively and on **wasm32 in Node**, with
  byte-identical stdout and matching exit codes; `badaddr` proves the
  address+width trap (exit 134), `badop` the lift-time hard error, and
  `tests/insns.sh` compares 57 instruction-semantics records plus the
  divide-error and ud2/int3 trap paths.
- `./tests/run.sh` ends `PASS: x64lang M1` (93 checks, 0 failures); the
  8-file `c6c -test` command runs 484 tests with 0 failures.

Not implemented yet (designed in [`docs/design.md`](docs/design.md) and
sequenced in [`docs/roadmap.md`](docs/roadmap.md)):

- one LLVM module per program only — no multi-DSO linking, relocations, GOT/PLT,
  `init_array`, TLS or dynamic loader;
- indirect `call`/`jmp`, jump tables, self-modifying code — hard errors;
- 32-bit wasm pointer windows: the guest can only address the image (≤ 8 MiB),
  the 64 KiB stack, the 4 MiB heap and the 16 MiB mmap window; there is no
  general 64-bit address space;
- only the 11 syscalls above; no open/stat/socket, no threads, signals,
  `fork`/`exec`, and no argv/env for the guest;
- integer subset only: no `adc`/`sbb`, general 16-bit (`0x66`) operands,
  x87/SSE/AVX/MMX, string ops, `loop`/`jrcxz`, or atomics;
- `call`/`ret` are flattened onto LLVM calls (no guest return address), the
  `rcx`/`r11` clobber after `syscall` is not modelled, `AF` is not updated;
- no lazy binding, no incremental re-lift, no TLS.

## Quick start

```sh
./build.sh                                  # c6c -> build/x64lang (alias: build/x64lift)
./build/x64lang app -o app.ll               # deterministic LLVM IR
./scripts/build-wasm.sh app app.wasm        # real runtime + wasm32 link + sha256
node tests/run_host.mjs app.wasm --expect-exit N
./tests/run.sh                              # fixtures, unit tests, native + wasm32
c6c -I src -test src/x64/*.c6               # C6 module tests only
```

`build.sh` needs the C6 compiler; override its path with `C6C=/path/to/c6c`.
`tests/run.sh` also needs `gcc`, `clang`, `node` and `sha256sum` (and optionally
`opt`/`qemu-x86_64`). Every test is offline and reproducible.

## CLI

```sh
$ ./build/x64lang --version
x64lang 0.2.0-m1

$ ./build/x64lang app --dump-symbols     # entry, sections, symbols
image base=0x0000000000400000 size=0x2000 entry=0x0000000000401005 type=ET_EXEC
...
symbol  0x0000000000401005 size=39     _start

$ ./build/x64lang app -o app.ll --stats  # deterministic LLVM IR + counters
x64lang: wrote app.ll (8369 bytes of LLVM IR)
x64lang: stats functions=3 instructions=72 syscalls=5 traps=0

$ ./scripts/build-wasm.sh --native app app.native  # same IR, host reference
$ ./scripts/build-wasm.sh app app.wasm             # same IR, wasm32 + sha256
```

The CLI is deliberately thin: it loads an ELF, lifts it, writes `.ll`, prints the
IR to stdout with `--dump-ir`, and prints `x64lang: <message>` on stderr with exit
code 1 (input error) or 2 (usage error). A failed lift never leaves a half-written
`.ll` behind. The `inspect`/`build`/`verify` subcommands described in
`docs/product.md` are the product surface of M3, not of today's binary.

## Layout

```text
src/main.c6          CLI driver
src/x64/types.c6     fixed-width integers, GPR numbers, RFLAGS bits
src/x64/diag.c6      diagnostics with guest address / bytes
src/x64/elf.c6       ELF64 reader (bounded, no guest execution)
src/x64/decode.c6    x86_64 decoder (hard errors, no guessing)
src/x64/ir.c6        deterministic LLVM IR text buffer
src/x64/machine.c6   lifter state, CPU-state/flags/memory IR helpers
src/x64/lower.c6     per-instruction semantics
src/x64/lift.c6      reachable set, CFG, module emission
wasm/x64_runtime.c   the syscall runtime (wasm32 + native reference)
wasm/host-node.mjs   Node host adapter
wasm/host-worker.mjs browser Worker host adapter
scripts/build-wasm.sh  lift -> clang -> wasm-ld -> .wasm (+ sha256)
tests/run.sh         the M1 acceptance test
tests/insns.sh       the instruction differential
tests/wasm_runtime.sh runtime + Node host self-check (mock module)
tests/host_worker_smoke.mjs  Worker host self-check
docs/                product, design, semantics, wasm, m1-design, roadmap, ...
```

Guest memory is four explicit windows (details in `docs/semantics.md` §6):

| window | base | size |
| --- | --- | --- |
| image | ELF `image_base` | `image_size` (≤ 8 MiB) |
| stack | `0x7fffffe00000` | 64 KiB |
| heap | `0x4000000` | 4 MiB |
| mmap | `0x5000000` | 16 MiB |

## Documentation

- [`docs/product.md`](docs/product.md) — product definition, wasm-linux vertical,
  milestones and gates.
- [`docs/design.md`](docs/design.md) — frontend architecture, IR model, and the
  multi-ELF/DSO design for M2.
- [`docs/semantics.md`](docs/semantics.md) — the exact ISA subset, flag and
  memory semantics, syscall contract, and every deliberate deviation.
- [`docs/wasm.md`](docs/wasm.md) — the wasm runtime, host ABI, build pipeline
  and reproducibility contract.
- [`docs/m1-design.md`](docs/m1-design.md) — the M1 engineering contract and
  its as-built deviations.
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
