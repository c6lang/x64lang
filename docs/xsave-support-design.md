# XSAVE-family support — design (fix uya-agent skipped functions)

Symptoms (uya-agent lift):
```
skipped _dl_runtime_resolve_xsave:  XSAVE at ... [0f ae 64 24 40 ...]  (0f ae /4 xsave)
skipped _dl_runtime_resolve_xsavec: XSAVE at ... [0f c7 64 24 40 ...]  (0f c7 /4 xsavec)
```

## Current state (grep evidence)

- Decode refuses: `0f ae /4../6` mem (xsave/xrstor/xsaveopt) and `0f c7 /3../5`
  mem (xrstors/xsavec/xsaves) — `src/x64/decode/sse.c6:1886-1916`, named refusal.
- Discovery skip-classifier names them "XSAVE": `src/x64/lift/discover.c6:2708-2877`.
- fxsave/fxrstor (`0f ae /0,/1`) fully modeled in both lower paths:
  IR `src/x64/lower/x87.c6:583-700`, direct-wasm `src/x64/wasm/lower.c6:9304+`.
  Legacy 512B image: header words + MXCSR live word @24 + 8 XMM slots,
  bytes 416-511 untouched. 16B alignment validated.
- Model CPU: CPUID advertises XSAVE|OSXSAVE, xgetbv answers XCR0=3
  (x87+SSE only; no AVX/opmask/supervisor components exist in the model).
  docs/semantics.md §2.12.3 already notes the 416-511 tail is XSAVE area.

## Plan (legacy-component subset, architecturally faithful for XCR0=3)

Since the model has only x87+SSE state, the XSAVE area layout reduces to:
64B XSTATE header + legacy FXSAVE image at offset 64; no extended
components exist to save. All six forms share this layout:

- `xsave` (0f ae /4), `xsaveopt` (/6), `xsavec` (0f c7 /4), `xsaves` (0f c7 /5):
  write header (XSTATE_BV = saved x87|SSE bits = model XCR0 & 3, XCOMP_BV = 0),
  then the existing fxsave image at operand+64. Area validated 576 bytes.
  XSAVEOPT may legally always save; XSAVEC/XSAVES compacted == standard here
  because no extended/supervisor components are enabled.
- `xrstor` (0f ae /5), `xrstors` (0f c7 /3): read header; restore legacy
  image at operand+64 for components whose XSTATE_BV bits are set
  (per-component if the existing fxrstor helpers admit it, else legacy
  restore when either bit set — document the approximation).

Alignment: verify what the glibc resolvers do (objdump the guest); enforce
the ISA rule the guest satisfies (64B for xsave family) via the same
validation path fxsave uses, else keep 16B and document.

## Change points

1. `src/x64/decode/sse.c6` — decode the six forms (M_X87-style operands,
   no 66/F3 prefixes, mirror fxsave prefix rules in decode/incssp.c6).
2. `src/x64/lift/discover.c6` lf_skip_feature — stop naming these "XSAVE"
   skips (register forms/clflush stays refused by name).
3. `src/x64/lower/x87.c6` (IR path; c99 inherits via IR) — xsave/xrstor
   lowering reusing x87_fxsave/x87_fxrstor bodies at +64 plus header.
4. `src/x64/wasm/lower.c6` (direct path) — analog xw_ helpers.
5. Tests: flip decode xrstor-refusal test (decode/tests.c6:1125) to
   acceptance, add uya-byte-shaped cases (0f ae 64 24 40 / 0f c7 64 24 40);
   runtime fixture modeled on tests/fixtures/fxsavedirect.c if feasible.
6. docs/semantics.md §2.10/§2.12 — document the subset semantics.

## Acceptance

- uya-agent `--backend=ir` and `--backend=c99`: zero XSAVE skips
  (stats skipped drops by these 2; function count +2).
- Byte-identical across --lift-jobs 1/4 (new stable hash; hash necessarily
  changes vs pre-fix because the two functions now lift).
- decode/lower unit tests + tests/ir/all.sh pass; fixture native-vs-lifted
  stdout equal if fixture added.
