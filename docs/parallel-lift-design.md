# Parallel lift — design

Question: can lift (ELF -> IR/C99 translation in `build/x64lang`) be parallelized?

## Evidence so far

- Pipeline (`src/x64/lift/dispatch.c6:824` `lift_program`): collect entry ->
  `lf_discover` (fixpoint scan, decode #1) -> `lf_finish_funcs` (sort) ->
  `lf_prescan` (decode #2, fixups/leaders/dispatch tables) -> fixed-order emit
  header sections -> `lf_emit_functions` (decode #3 + `lf_emit_function`)
  -> `lf_emit_start`. IR lands in one whole-program `ir.Buf`.
  Byte-identical output is a hard contract (fixed emit order).
- After prescan the program is frozen: Elf bytes, Linker bases/scope, sorted
  `Func[]`, dispatch/exports/import tables are all readonly. `lf_emit_function`
  (dispatch.c6:567) is then a pure per-function text producer: own decode,
  leaders, fixups, SSA counter reset per function; cross-function refs by
  computed name, no later patching.
- Blockers are concentrated, not diffuse: single `Lifter` + reusable
  insns/leaders/fixups arrays (`src/x64/machine.c6:204`, swapped per
  function/module at dispatch.c6:759-777), `ir.g_ref[16]` ring
  (`src/x64/ir.c6:118`), `diag.g_line` (`src/x64/diag.c6:22`), `lf_msg`
  (`src/x64/lift/driver.c6:322`), process-mode globals (set-once candidates).
  All decode/lower const tables are `static const`.
- Tool is a native binary built by `c6c` (`build.sh:25-29`); zero threading in
  `src/` today. `--c99-jobs` only feeds the generated Makefile.
- Measured (guest n40, sub-003 partial): lift 1.13s, translate ~8.3s,
  cc -j8 84.7s, link 0.23s. The cc stage already parallelizes and dominates;
  the serial in-tool part is ~10% of that pipeline. uya-scale split pending
  (sub-005) — if the serial fraction is similar there, parallel emit alone
  buys little end-to-end unless translate/C-shard rendering joins in.

## Plan

Phase 1 (this work): parallelize `lf_emit_functions` at function grain.

- Freeze point is after `lf_prescan` + dispatch/export build
  (dispatch.c6:886-889); discovery and prescan stay serial.
- Work queue over sorted function index; each worker gets a cloned `Lifter`
  (own insns/leaders/fixups arrays, own `ir.Buf`, zeroed frame/stats) and
  renders into its own slot. `lf_emit_function` itself unchanged apart from
  taking the worker `Lifter`.
- Join in sorted (mod, addr) index order by the main thread -> byte-identical
  output. First error = lowest function index among worker errors.
- Neutralize the concentrated globals: `g_ref` ring into `Buf` (or
  thread-local), `diag.g_line` thread-local / caller buffer, `lf_msg`
  per-`Prog`. Mode globals: set-once-before-spawn invariant, documented.
- New `--lift-jobs N` flag (Cli near `c99_jobs`, main.c6:101); default 1 =
  today's serial path unchanged. `nproc`-style default only if explicit cap
  and memory budget are respected.

Path fork — decided by sub-004 probe: in-process pthread threads.
`pthread_create`/`join` link and run with zero extra flags (c6c's built-in
runtime provides threads; `-pthread`/`-lpthread` are no-ops, build.sh
unchanged). Two c6c bugs constrain the shape: (1) declaring
`__thread`/`_Thread_local` in a TU turns ALL of that TU's globals into
per-thread copies — never use TLS near shared state; per-worker state
travels in heap structs passed via the pthread arg (cloned `Lifter`, own
`Buf` — which also carries its own `g_ref` ring — own diag buffer).
(2) `_Atomic++` loses updates under contention — the work-queue index is
`pthread_mutex_t`-guarded. `sysconf(_SC_NPROCESSORS_ONLN)` works.
Fork-worker remains a documented fallback but is not needed.

Phase 2 (later, separate): prescan per-function fill with OR-mergeable
accumulators + deterministic import merge (fixups.c6, plt.c6, link/model.c6);
c99 shard rendering parallelization (c99/emit.c6 globals) keeping
`plan_slices` serial; c99.sh grouped-link loop parallel (sub-002 scheme 2,
independent small win, may ship first).

## Measured phase split (sub-005, uya-agent ELF 8.5MB, 8924 functions)

Wall-clock, `date +%s%N`, binary md5-identical across worktrees:

| phase | guest n1200 | guest uya-agent |
| --- | ---: | ---: |
| lift (ELF->IR) | 20.0s | 100.4s |
| translate (derived: full-lift) | ~118.7s | ~212.9s |
| full ELF->c99 in-tool | 138.7s | 313.3s |
| cc objects -j8 -O0 | 122.5s | 1164.5s |
| link | 0.23s (n400) | negligible |

Amdahl at 8 cores (cc held -j8): in-tool serial fraction of
ELF->c99+cc pipeline is 313/(313+1164) = 21%. Whole in-tool parallel ->
~5.5x on that segment / 1.24x end-to-end; lf_emit only (~1/3 of lift,
unmeasured assumption) -> ~1.03x end-to-end. Honest framing: parallel lift
mainly accelerates the in-tool phase (313s -> ~50s if lift+translate both
parallelize) and standalone IR lift (100s -> ~15-30s); end-to-end c99 build
is cc-dominated and already parallel. Phase 2 (translate shard rendering)
is where most in-tool time sits, so it is the larger follow-up.

## Acceptance

- Byte-identical output vs serial (`--lift-jobs 1`) on test guests, all backends.
- Speedup measured on the largest available guest; report wall-clock lift
  phase serial vs jobs=4/8.
- Existing lift/ir/c99 test suites pass with both default and `--lift-jobs 4`.
