# tests/ir — LLVM IR corpora for the x64.c99 backend

There are two corpora here, with different jobs:

| corpus | files | committed | checked by |
| --- | --- | --- | --- |
| `tests/ir/*.ll` | 16 curated samples | yes | `tests/ir/roundtrip.sh` |
| `tests/ir/baseline/*.ll` | every real fixture that lifts | **no** (generated, ~23 MiB) | `tests/ir/all.sh` |

`tests/ir/baseline/` is generated on demand and kept out of the tree: at
22.64 MiB it is over the "do not commit large generated files" line, and it is
reproducible from `tests/fixtures/` in about ten seconds. The only committed
file there is `skipped.txt`, the list of fixtures that cannot lift.

## Full fixture corpus (`tests/ir/baseline/`)

`tests/ir/all.sh` builds the native ELF for every repository fixture, lifts it
with `build/x64lang --backend=ir`, and then runs the same roundtrip check as
`roundtrip.sh` over the result.

```sh
tests/ir/all.sh --generate --jobs 8   # rebuild corpus, then check it
tests/ir/all.sh --jobs 8              # check the existing corpus
sh -n tests/ir/all.sh                 # it is POSIX sh, not bash
```

If `tests/ir/baseline/` is empty (fresh checkout) the corpus is generated even
without `--generate`, so the plain check command works everywhere. `--jobs N`
runs both the fixture builds and the per-file checks N at a time; each checked
file gets its own temporary directory. A missing `llvm-as` is a hard failure.

The check per file is exactly `roundtrip.sh`'s:

1. `parse_text()` reads the `.ll`, `print_module()` writes `a.ll`;
2. `a.ll` is parsed again and printed as `b.ll`;
3. `a.ll` and `b.ll` must be byte identical (the printer is a fixed point);
4. `/usr/lib/llvm-19/bin/llvm-as` must accept `a.ll`.

The last line is `baseline: N passed, M failed, K skipped`; the run exits
non-zero when `M` is not zero. `K` is the number of entries in
`tests/ir/baseline/skipped.txt`, so the count is stable between a generated
run and a check-only run.

### How the fixture list is derived

`all.sh --generate` does not keep a fixture list of its own:

- every `build_fixture` line in `tests/run.sh` is compiled with that line's
  extra flags (`-O0`, `-D...`, `-fPIE`, ...) and `tests/run.sh`'s verbatim
  `FIXTURE_FLAGS`; the output name (`hello`, `ifunc2`, `x87gap_call_fp`, ...)
  becomes the baseline file name, with no timestamp or run-dependent part;
- every top-level `tests/fixtures/*.c` that has no `build_fixture` line is
  added with the default flags; `mprotect_sw.c` uses its contract mode 0
  (`-DMPROTECT_SW_MODE=0`).

That is 123 builds: 80 `build_fixture` variants plus 44 other top-level
fixture sources, with `net_echo.c` skipped before gcc. 108 become baseline
modules; 15 lift refusals plus `net_echo` are the 16 known skips below.

`tests/fixtures/m2/`, `m3/`, `m4/` and `pm/` are not included: they are DSO or
driver inputs for the loader/harness tests, not standalone `-nostdlib` ELF
fixtures.

### Known skips (`tests/ir/baseline/skipped.txt`)

These are baseline-known failures, not regressions of `all.sh`; the fixture
purpose or the IR subset explains each one.

| fixture | reason |
| --- | --- |
| `net_echo` | needs libc and a network peer; not a freestanding fixture |
| `alu` | `9c` (LAHF) is not in the lifter's opcode subset |
| `badop` | intentionally unsupported opcode `06` (negative fixture) |
| `fini_bad` | zero-sized `_fini` with no terminating ret (negative fixture) |
| `init_bad` | `.init_array` size not a multiple of 8 (negative fixture) |
| `init_many` | more than 128 `.init_array` entries (negative fixture) |
| `init_oob` | `.fini_array` slot outside every module (negative fixture) |
| `lockskip_bad` | branch target is not an instruction boundary (negative fixture) |
| `midjcc_bad` | branch target is not an instruction boundary (negative fixture) |
| `midjump_bad` | branch target is not an instruction boundary (negative fixture) |
| `x87gap_entry` | unmodelled `db e0` (`fneni`) in `_start`; must stay fatal |
| `funcptr` | unreachable VEX implementation; the IR path needs `--lift-all` |
| `funcptr_skip` | same VEX implementation as `funcptr` |
| `addrfunc_avx_direct` | VEX callback reached by a direct call (negative fixture) |
| `x87gap_call` | unmodelled x87 body behind a call; the IR path needs `--lift-all` |
| `x87gap_call_fp` | VEX/SSE-FP body behind a call; the IR path needs `--lift-all` |

### Corpus size

At the time of writing: 108 files, 23,738,979 bytes = 22.64 MiB. The largest
modules are `dblshift.ll` (2.37 MB), `callseed_cap.ll` (2.10 MB),
`shiftcov.ll` (1.93 MB) and `alu_rmr.ll` (1.77 MB). This is why the corpus is
generated instead of committed; `tests/ir/baseline/skipped.txt` is the only
tracked file in that directory.

The corpus is the byte-for-byte baseline for the later "streaming parser vs
whole-module parser produce identical output" comparison, so file names follow
the fixture names and never contain a timestamp or a temporary directory.

## Curated samples (`tests/ir/*.ll`)

These 16 `.ll` files are the committed samples for `src/x64/c99/parse.c6`.
Each file is a *representative* LLVM IR module: it was copied from a baseline
build and then either kept whole, trimmed to a size budget, or extracted as a
verbatim window around the interesting instructions.

`.ll` here means "LLVM IR text that the x64.c99 parser accepts" — the LLVM
version is 19 (`llvm-as` 19.1.4), and every file is accepted by
`/usr/lib/llvm-19/bin/llvm-as`.

### How the curated corpus is used

`tests/ir/roundtrip.sh` (POSIX sh) is the single re-runnable check for the
samples. For every `.ll` file in this directory it:

1. parses the file with `parse_text()`;
2. prints it back with `print_module()`;
3. parses that printed text again;
4. prints it again;
5. requires the two printed texts to be byte-identical (the printer is a
   fixed point);
6. requires `llvm-as` to accept the printed module.

Run it with:

```sh
tests/ir/roundtrip.sh
```

The one-line-per-file output is `types, globals, decls, funcs, blocks,
instructions, bytes`. A failing file prints its diagnostic and the run exits
non-zero.

### Files

| file | source (baseline) | shapes covered |
| --- | --- | --- |
| `01-hello.ll` | `hello.ll` (whole) | minimal module: one `define`, dispatcher globals, `ret` |
| `02-int-alu.ll` | `aluops.ll` (whole) | integer ALU: `add sub mul udiv urem shl lshr ashr and or xor` |
| `03-switch-phi.ll` | `jumptable.ll` (whole) | `switch` with default label and case arrays; `phi` with block predecessors |
| `04-loops.ll` | `backedge.ll` (whole) | loops, back edges, `br` conditional/ unconditional, `icmp` |
| `05-indirect-call.ll` | `callind.ll` (whole) | direct and indirect `call`, dispatcher `@x64_dispatch`, `%fp` callee, `#0` attributes |
| `06-atomic-cmpxchg.ll` | `insns.ll` (verbatim window, `cmpxchg ptr %t13341`) | `cmpxchg ptr %p, iN %c, iN %n seq_cst seq_cst`, `extractvalue { i64, i1 }`, `%x64.state` type |
| `07-fence.ll` | `fences.ll` (whole, size-trimmed) | `fence seq_cst`, `cmpxchg`/`xchg`/`atomicrmw` around the fence |
| `08-atomicrmw.ll` | `xchg.ll` (whole) | `atomicrmw { xchg add and or xor } ptr, iN , seq_cst`; `cmpxchg` |
| `09-sse-vectors.ll` | `ssecvt2.ll` (whole) | SSE vectors: `<4 x i32> <2 x i64> <8 x i16>`, `shufflevector`, `extractelement`, `insertelement` |
| `10-mask-bitcast.ll` | `movmsk.ll` (whole) | mask `bitcast <N x i1> to iN`, `icmp`+`zext`/`trunc`, vector masks |
| `11-x87.ll` | `x87gap_call_fp.ll` (whole) | x87 `half`/`float`/`double`, `fadd fmul fdiv fsub`, `fptrunc`, `fpext` |
| `12-string-mem.ll` | `strcov.ll` (trimmed to budget) | `c"..."` strings, `memcpy`, `memset`, string constants and escapes |
| `13-tls-segment.ll` | `segpfx.ll` (whole) | TLS: `thread_local` globals, `%fs`/`%gs` segment registers, `getelementptr` |
| `14-multi-dso.ll` | `multi.ll` (whole) | multi-DSO: repeated module-level `define`/`declare` groups |
| `15-setjmp.ll` | `ljtab.ll` (whole) | `setjmp`/`longjmp` tables, `alloca`, `getelementptr` multi-index |
| `16-i128.ll` | `i128.ll` (whole) | `i128` integers, 128-bit constant folding, `inttoptr`/`ptrtoint` |

### Notes on trimming (honesty)

- Files marked *(whole)* are byte-for-byte the baseline file.
- `06-atomic-cmpxchg.ll` is a **verbatim window**: lines 15835–15972 of
  `insns.ll`'s `@__start` body, with its surrounding module preamble
  (typedefs, globals, declarations) kept, and a minimal `define` wrapper
  added. The `cmpxchg`/`extractvalue` instruction text is unmodified.
- `07-fence.ll` keeps the baseline module preamble and declarations, plus a
  size-trimmed set of function bodies. The fence instructions are
  unmodified.
- `12-string-mem.ll` is trimmed to a size budget; only functions whose
  bodies contain `memcpy`/string instructions, plus the module preamble,
  are kept.

### What is *not* covered

- `i128` *division* (`__divti3`-style) is not exercised end-to-end.
- `llvm.memcpy.p0.p0.i128` and other exotic intrinsics are not present.
- `addrspace` (`x86_fp80`-style) is not present in this corpus.
