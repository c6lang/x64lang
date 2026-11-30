# x64lang

**x64lang** treats x86_64 machine code as a source language for LLVM:
ELF/DSO binaries are parsed, lifted to LLVM IR, and then compiled by LLVM for
a target such as native x86_64, wasm32, ARM64 or RISC-V.

**Product goal:** the first vertical is **wasm-linux** — a verifiable
frontend/runtime for moving licensed x86_64 Linux binaries to wasm32 (Node and
browser Worker), not a research demo and not a license bypass. ARM64/RISC-V are
later backends after the wasm path is stable. See
[`docs/product.md`](docs/product.md) for the product definition and gates.

This is an independent C6 project. The first bounded milestone (M0) is a
static, single-module frontend:

- ELF64 reader (program/section headers, symbols, basic relocations);
- bounded x86_64 decoder (no silent unknown instructions);
- explicit CPU state and flags in LLVM IR;
- `x64lang <elf> -o <out.ll>`;
- differential tests against native and qemu for small static fixtures.

Dynamic libraries are designed as **multiple source modules**: each ELF/DSO
will become an LLVM module with imports/exports, relocations and a runtime
loader. That is a later milestone, not an M0 claim. See `docs/design.md` and
`docs/roadmap.md` when they land; coding rules are in
[`docs/coding-style.md`](docs/coding-style.md).

## Status

The M0 implementation is being created by the build worker under
`/media/winger/_dde_data/c6-x64-llvm`; its sources will be moved into this
repository when the worker finishes. Until then this is the canonical
repository skeleton only.

## Copyright and licenses

Translation does not change copyright ownership. A translated binary is
another representation of the original work and remains subject to the
original software's license. x64lang is a tool, not a license bypass: users
are responsible for having the right to translate and distribute the input
binary. The frontend's own license will be declared in `LICENSE` once the
initial implementation lands; third-party notices belong in `NOTICE`.
