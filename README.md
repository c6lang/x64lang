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

## Status — M0 done (static, single module)

Implemented and tested today:

- ELF64 reader: program/section headers, `.text`/`.rodata`/`.data`, `.symtab`/
  `.dynsym` + string tables, `ET_EXEC` and basic `ET_DYN`; every offset and size
  is bounds-checked, and malformed input returns a structured error.
- Bounded x86_64 decoder: `mov` (reg/imm/direct memory), `lea`, `add`/`sub`/
  `inc`/`dec`, `xor`/`and`/`or`, `cmp`/`test`, `movzx`/`movsxd`, direct
  `jcc`/`jmp`, `call`/`ret`, `syscall`, `nop`, `push`/`pop`, correct REX,
  ModRM/SIB and disp/imm lengths. Unknown opcode, unknown addressing or an
  indirect jump is an error naming the address and bytes.
- LLVM IR generation: explicit `%x64.state` (GPRs, rip, rflags), explicit
  ZF/SF/CF/OF/PF, guest memory as `volatile` loads/stores through `@x64_addr`,
  `declare i64 @__x64_syscall(i64, i64, i64, i64, i64, i64, i64)`, deterministic
  text output, guest functions named `x64_<addr>_<name>`.
- Differential tests: three x86_64 fixtures (`hello`, `sumloop`, `aluops`)
  lifted, compiled by clang and run natively and on **wasm32 in Node**, with
  identical guest-visible results; `badop` proves the hard-error path.
- 23 C6 `test` blocks (103 test runs once `c6c -test` expands imports), 0 failures; 31 assertions in `tests/run.sh`.

Not implemented yet (designed in [`docs/design.md`](docs/design.md) and
sequenced in [`docs/roadmap.md`](docs/roadmap.md)):

- one LLVM module per ELF only — no multi-DSO linking, relocations, GOT/PLT,
  `init_array`, TLS or dynamic loader;
- indirect `call`/`jmp`, jump tables, self-modifying code — hard errors;
- only `write` and `exit` syscalls are wired up by the reference runtime;
- integer subset only: no shifts, `mul`/`div`, `neg`, `adc`/`sbb`, `setcc`/
  `cmov`, 16-bit (`0x66`) forms, SSE/x87, string ops or atomics;
- `call`/`ret` are flattened onto LLVM calls (no guest return address), the
  `rcx`/`r11` clobber after `syscall` is not modelled, `AF` is not updated.

## Quick start

```sh
./build.sh                 # c6c -> build/x64lang (alias: build/x64lift)
./tests/run.sh             # fixtures, unit tests, native + wasm32 legs
c6c -I src -test src/x64/*.c6   # C6 module tests only
```

`build.sh` needs the C6 compiler; override its path with `C6C=/path/to/c6c`.
`tests/run.sh` also needs `gcc`, `clang`, `node` and (optionally) `qemu-x86_64`.
Every test is offline and reproducible.

## CLI

```sh
$ ./build/x64lang --version
x64lang 0.1.0-m0

$ ./build/x64lang app --dump-symbols     # entry, sections, symbols
image base=0x0000000000400000 size=0x2000 entry=0x0000000000401005 type=ET_EXEC
...
symbol  0x0000000000401005 size=39     _start

$ ./build/x64lang app -o app.ll          # deterministic LLVM IR
x64lang: wrote app.ll (8369 bytes of LLVM IR)

$ clang -O2 -Wno-override-module app.ll tests/runtime/x64_runtime.c -o app.native
$ clang --target=wasm32 -O2 -nostdlib -Wl,--no-entry -Wl,--export=_start \
        -Wl,--allow-undefined app.ll tests/runtime/wasm_shim.c -o app.wasm
```

The CLI is deliberately thin: it loads an ELF, lifts it, writes `.ll`, and
prints `x64lang: <message>` on stderr with exit code 1 (input error) or 2
(usage error). A failed lift never leaves a half-written `.ll` behind. The
`inspect`/`build`/`verify` subcommands described in `docs/product.md` are the
product surface of M1/M3, not of today's binary.

## Layout

```text
src/main.c6          CLI driver
src/x64/types.c6     fixed-width integers, GPR numbers, RFLAGS bits
src/x64/diag.c6      diagnostics with guest address / bytes
src/x64/elf.c6       ELF64 reader (bounded, no guest execution)
src/x64/decode.c6    x86_64 decoder (hard errors, no guessing)
src/x64/ir.c6        deterministic LLVM IR text buffer
src/x64/lift.c6      instruction -> LLVM IR translation
tests/run.sh         the acceptance test
tests/runtime/       native + wasm32 syscall shims used by the tests
docs/                product, design, semantics, roadmap, coding style
```

## Documentation

- [`docs/product.md`](docs/product.md) — product definition, wasm-linux vertical,
  milestones and gates.
- [`docs/design.md`](docs/design.md) — frontend architecture, IR model, and the
  multi-ELF/DSO design for M1/M2.
- [`docs/semantics.md`](docs/semantics.md) — the exact ISA subset, flag and
  memory semantics, syscall contract, and every deliberate deviation.
- [`docs/roadmap.md`](docs/roadmap.md) — M0 → M4 with acceptance criteria per
  stage, wasm-linux first.
- [`docs/coding-style.md`](docs/coding-style.md) — mandatory C6 rules.

## Copyright and licenses

Translation does not change copyright ownership. A translated binary is
another representation of the original work and remains subject to the
original software's license. x64lang is a tool, not a license bypass: users
are responsible for having the right to translate and distribute the input
binary. The frontend's own license will be declared in `LICENSE` once the
initial implementation lands; third-party notices belong in `NOTICE`. No
third-party lifter code (in particular no AGPL McSema/RetDec/Remill code) is
copied into this repository; only public ISA documentation is referenced.
