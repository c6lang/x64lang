# `--lift-jobs`: emitting the direct backend's function bodies in parallel

The direct backend (ELF -> lift plan -> `x64.decode` -> `x64.wasm.blocks` ->
`x64.wasm.lower` -> `x64.wasm.encode`) used to run its two phases single-threaded:
`lift_plan` (discovery, reachability, the fixup pre-scan, the dispatcher census)
and then the body loop in `wm_program_into` (`src/x64/wasm/module.c6`), which
turns each function into a wasm body in declaration order and appends it to the
module's code section.

This note describes how both phases became `--lift-jobs`-parallel, why the body
loop is parallelised with `fork()` and not with threads, and what the measured
gain (and its ceiling) is on this host. The pre-scan half (Phase A) landed
earlier; the body loop (Phase B) is what the rest of this file is mostly about.

Everything below is a `--lift-jobs N` (default 1) decision: with `N <= 1` the
emitter runs the untouched serial loop, so the flag cannot change any output.
That property is what the determinism section argues and what the acceptance
runs check.

## 1. Where the time goes

On the busybox input (`--backend=direct --soft-mmu --lift-all`, 1503 bodies,
11.3 MB of wasm), `X64LANG_TIMING=1` at `--lift-jobs 1`:

| segment                  | ms    |
| ------------------------ | ----- |
| `lift.discover`          | 161.2 |
| `lift.finish_funcs`      |  16.3 |
| `lift.prescan`           | 482.2 |
| `lift.count_dispatch`    |  85.1 |
| **`direct.plan`**        | 745.0 |
| `emit.setup` (prologue)  |  95.6 |
| `emit.phase` (body loop) | 614.2 |
| `emit.tail` (epilogue)   |  18.7 |
| **`direct.emit`**        | 740.7 |
| **wall**                 | ~1498 |

So the wall clock splits roughly 50/50 between the plan and the emission. The
plan is where the parallel pre-scan of Phase A helps (`lift.prescan` 482 -> 85 ms
at `--lift-jobs 16`); the body loop is what this change parallelises.

Inside the 614 ms body phase, the instrumented per-body parts are `emit.views`
14.2 (view construction), `emit.analyse` 25.5 (block/CFG model) and `emit.body`
430.9 (`wb_emit` + `x64.wasm.encode`) -- 471 ms. The remaining ~139 ms is the
per-body plumbing around them: the re-entry arrays, `w_begin_body`,
`wl_prologue`/`wl_enter` and `w_end_body`. All of it moves into the children, so
`emit.phase` is the number the split has to shrink, and `emit.setup` /
`emit.tail` -- the fixed prologue (types, imports, function declarations, names,
the helpers declared before the guest functions) and the epilogue (the wrapper,
the x87/transcendental helpers, `__w_slot`, `__w_resume`, the data image and the
initial stack) -- are parent work that `--lift-jobs` cannot touch.

## 2. Why processes instead of threads

The obvious design -- one pthread per range, sharing `WModule`/`Prog` -- is not
safe in this code base, and the reason is not the shared mutable model, it is
c6's error handling.

The direct lowering reports every failure through c6's `err()`/`try`/`catch`, and
c6 keeps that error in **process-wide** statics:

```
c6c/lib/rt.c6:350-355
    char *c6c_err_msg = 0;      /* 350 */
    static int c6c_err_flag;    /* 355 */
    static int c6c_err_id;      /* 356 */
```

Every fallible call site is compiled to a read of `__tcc_err_flag_get()` plus a
branch, so two threads that are inside fallible code at the same time see each
other's errors: a raise in one thread makes another thread's *successful* call
look like a failure, and whichever thread reaches `catch` first takes the id and
the message and clears the flag.

That is not a rare diagnostic glitch, because the block model deliberately uses
a failure as **control flow**: `wb_emit` raises `UNRESOLVED` for a structured
shape it cannot express, and `wm_emit_fn` catches it and retries the same body in
the dispatcher shape. On the busybox input that happens for **373 of 1503
bodies** (24.8%), so a thread-based worker pool would race on the error slot a
quarter of the time -- and the failure is silent when it lands on a body that
was going to succeed.

A first attempt at the thread design reproduced exactly that: bodies failed to
emit with `no open block label lands on this branch target` and `a body is
already open` (`src/x64/wasm/blocks.c6:1146`, where `wb_emit` raises
`UNRESOLVED` looking for a label that a peer thread's `catch` had already
cleared), which are the block model recovering from a *spurious* raise, not a
logic bug.

`fork()` sidesteps the whole class of problem: a child has its own copy of every
global (the error slot included), its own heap and its own scratch, so it runs
the *serial* body loop unchanged over its range. `fork()` is safe at this point
because the emit phase starts with no other thread alive -- `lift_plan` joined
its pre-scan workers -- so no lock can be held by a thread the child does not
have.

The cost of `fork()` is one process creation (~0.3 ms) and one copy of the
range's code bytes out of a shared mapping (~15 us per MB). What a thread design
would have needed in per-worker scratch pools, `fork` gives for free: the child
inherits the parent's warm decode slot (`g_scratch`,
`src/x64/wasm/module.c6:882`), the block model's pools and the lifter's pre-scan
buffers copy-on-write, so no worker pays a setup cost.

### Sharing results back

A child cannot return a value through `waitpid`, so each range gets one
`MAP_SHARED|MAP_ANONYMOUS` mapping (`WM_FORK_FLAGS 0x21`) with the layout

```
0                    WmForkOut  (the done flag and the stats)
WM_FORK_HEAD (128)   the range's code bytes
...                  re-entry rows (24 bytes each)
...                  coverage bits, OR-ed into the parent's set
```

`WmForkOut` (`src/x64/wasm/module.c6:3910`) carries `done` (0 running, 1 ok,
2 failed), the code length, `min_body`/`max_body`, the per-body counters
(`insns`, `syscalls`, `traps`, `uses_x87`, `uses_trans`), the block/shape counters
and the timing fields. The child writes all of it and then publishes by storing
`done` last; the parent reads it only after `waitpid`, which is a full barrier,
so no atomic operations are needed.

The code area is sized `x86_bytes * 64 + 8 MiB` (`WM_FORK_CODE_RATIO`,
`WM_FORK_CODE_SLACK`, `src/x64/wasm/module.c6`). Busybox-sized images measured so far
expands under 4.5x, and the largest single body seen (a `_start` with 4000 calls)
expands 27x -- the fixed 8 MiB slack covers that. A range that somehow exceeded
its reservation reports failure, and the parent then runs the serial loop, so the
reservation can never truncate a build.

## 3. The split, the children and the join

`wm_emit_bodies_parallel` (`src/x64/wasm/module.c6:4178`) is called from
`wm_program_into` right after the fixed prologue and before the serial body loop
(`src/x64/wasm/module.c6:4826`); when it returns 0 the serial loop runs unchanged:

```c
int par0 = wm_emit_bodies_parallel(img, m, &l, stt, nfn, entry_slot, &cover,
                                   st, survey) catch ex { return err(...); };
bool par = par0 != 0;
...
while (!par && i < nfn) { ... }
```

It bails out and reports "not parallel" when

- `wm_lift_jobs <= 1` (the default) or the run is a survey
  (`--lift-jobs` must not change a survey's shape),
- the plan has fewer than `WM_EMIT_MIN_BODIES` (64) bodies,
- `calloc`/`mmap`/`fork` fails in the parent.

The split is over the **declaration order** (`stt[]`), because
`w_begin_body` refuses a body that is not the next one:
`fn == m->nimport + m->nbodies` (`src/x64/wasm/encode.c6:1234-1235`). Each range is
therefore a contiguous run `[lo, hi)` of `stt[]`, and the join is a
concatenation in range order -- which is the serial order.

Ranges are weighted by the plan's per-function byte count (`cum[]`). Range `c`
targets `want = (total - cum[a]) / (ranges_left)` and stops *before* the body
that would overshoot it, but never takes fewer than one body and never takes a
body a later range needs, so `ranges <= nbody` makes every range non-empty. The
last range takes the rest, because a weighted stop can land one body short of the
end and a body nobody emits is a hole.

Two details the first working version got wrong and that are worth keeping:

- **The stop must not force the remainder into the last range.** The first draft
  walked with `at + 1 < last` for every range and then let the last one absorb
  everything after it; with the plan's largest body (a `_start` calling 4000
  functions, 2.7 MB of wasm) near the end, that body landed in the last range
  together with a full share of ordinary bodies and dictated the wall. The
  current walk stops before an overshooting body, so such a body ends up alone
  in a range of its own -- which is the best that can be done for it, since one
  wasm body cannot be split. It still bounds the wall at its own emission time,
  which is why bigst's emit speedup tops out near 2.2x (section 6).
- **Two ranges per worker** (`WM_EMIT_RANGES_PER_JOB`, capped at 64 by
  `WM_MAX_EMIT_RANGES`). Body cost is not proportional to body bytes -- a
  dispatcher-shaped body with many blocks costs several times what a
  straight-line body of the same size does -- so a `jobs`-way split leaves the
  slowest range dictating the wall. Cutting twice as many ranges halves the
  longest range. The price is one more `fork` and one more reservation per
  range; on busybox that made the emit segment 35% shorter at `--lift-jobs 2`
  and 24% shorter at 4, measured both ways on the same host (see the table
  below).

`wm_fork_range` (`:4133`) is the child's entry: `mmap` the mapping, write the
header, run `wm_emit_body_range` (`:3965`, the serial body loop restricted to
`[lo, hi)`), then a second pass over the range's rows to copy them into the
mapping, then the coverage bits (`wm_cover_bytes`, `:3992`), then `_exit`. A
failure stores `done = 2` and `_exit(1)`; the parent never reads a child's
diagnostic (see below).

The parent joins in range order with `w_chain_bytes`
(`src/x64/wasm/encode.c6:963`, a thin wrapper over the chain's `chain_bytes`
because the join needs the fallible form) and accumulates:

- `m->nbodies`, `min_body`, `max_body` and the per-body counters
  (`l->insns`, `syscalls`, `traps`, `uses_x87`, `uses_trans`);
- the coverage set (`cover->mem`), OR-ed range by range;
- the block/shape counters of `WDirectStats`;
- the re-entry rows: `wl_resume_add` per row, in range order, which is the order
  the serial loop would have appended them.

Then it `munmap`s every mapping and returns 1.

## 4. Determinism

`--lift-jobs N` must not be able to change a byte of the artifact, and the
argument has three independent legs:

1. **Each body is emitted by the same code.** The child runs
   `wm_emit_body_range`, which is the serial loop body for body -- same
   `wm_views`, same `wb_analyse`, same `wb_emit`, same `x64.wasm.encode`. The
   only difference is the range's bounds. Nothing about a body's bytes depends
   on which worker emitted it: there is no per-worker address allocation in the
   encoder (the chain is a linked list of chunks and the offsets are the chain's
   own lengths), and the block model's pools are per-process, not per-body.
2. **The join is in declaration order.** Code bytes, re-entry rows and coverage
   are concatenated/OR-ed in range order, i.e. exactly the serial sequence. The
   body counters are sums; `min_body`/`max_body` are min/max.
3. **The failure path is the serial path.** A child never writes a diagnostic
   and never decides the build's fate: if any child reports `done != 1`, the
   parent throws away everything and reruns the serial loop, which produces the
   message and the (absent) artifact exactly as `--lift-jobs 1` does. So a
   parallel run cannot report a different error, and cannot report success where
   the serial run would fail.

What this rules out is *spurious* success or failure: the state that could make
a body emit differently (the error slot, the scratch pools) is per-process in a
child, and the join order is fixed. What it does not rule out is a *timing*
difference, and there is none to have: no output depends on a clock.

Verified (all on the busybox input, `--soft-mmu --lift-all`):

- `--lift-jobs 1 2 3 4 8 16 32` all write 11,309,079 bytes with
  sha256 `885ee5d0615deaf1b7f37279c5797c85acdd54ba9193d590f7ff9013a5b205d3`;
- `--lift-jobs 4` repeated 8 times: 8/8 that same sha256;
- the pre-change binary (branch `dsh/jobs-prescan` at `6a3dfda`, built before
  any of this) produced the same file: same sha256, so `--lift-jobs 1` is
  byte-identical to the baseline (the negative control);
- a 2-module closure (PIE + one DSO, 401 bodies): `--lift-jobs 1/2/3/8`
  identical;
- bigst (4002 bodies): `--lift-jobs 1/4/16` identical;
- the Alpine busybox + musl image (`img/busybox --lib img/ld-musl-x86_64.so.1`,
  4155 bodies): `--lift-jobs 1/4/8` identical at both flag settings, *after*
  the `setjmp_cont` fix in §5 -- before it, `--lift-jobs 1` and `4` disagreed by
  3,492 bytes;
- the failure path (bigst with one `.byte 0x06` in the middle of a function):
  `--lift-jobs 1/4/16` print the identical one-line diagnostic
  (`unsupported opcode at 0x00000000004137fc [06] in a3500`, sha256 of stderr
  `85e40943ede376d9bd682b54bdc7d61cad93a8680d53f30e6c7e34f633e4361f`) and write
  no artifact.

## 5. Phase A: the pre-scan pool at module scope

`lf_prescan_parallel` (`src/x64/lift/fixups.c6`, pool at `:478-560`) is the
thread-based half, and it is thread-based safely because a pre-scan worker only
returns a value or raises on a *genuine* refusal (no retry-as-control-flow), and
the merge is per-function in function order. Its scratch is pooled at module
scope -- `static struct LfPreScratch lf_pre_pool[LF_PRE_SLOTS]` (`:517`),
grown by `lf_pre_pool_grow` (`:522`) and armed by `lf_pre_pool_arm` (`:560`) --
so a second `lift_plan` in the same process (the unit tests, or a driver that
lifts twice) reuses the arrays instead of faulting them in again. `lf_pre_free`
no longer frees pool-owned arrays; `free` is a no-op in the freestanding
runtime, so pool-forever is the house style (see
`docs/x64lang-lifter-memory.md`).

One piece of pre-scan state was *not* range-independent, and it is why this
section exists twice: `setjmp_cont`, the return sites of the setjmp-family calls
`lf_mark_leaders` notes and `lf_prescan_one` reads back to decide a leader's
`named` flag (the dispatcher row a longjmp can name). It is a fixed
`LF_MAX_SETJMP` (32) array per `Lifter`, and `lf_note_setjmp_cont` silently
drops what does not fit. Filled module-wide by the serial pre-scan it overflowed
and stopped recording, so a later function's own continuation was not found and
its leader lost `named`; each forked/threaded range worker, starting from a
fresh copy and owning only its own range, had room for its own and found it.
The artifact therefore depended on the path: on the Alpine busybox + musl image,
block rows 177958..177963 and 178109 came out `named=0` at `--lift-jobs 1` and
`named=1` in a worker, which changes 10 bodies and 3,492 bytes of the raw
module -- i.e. `--lift-jobs 1` and `--lift-jobs 4` disagreed, and the phase-B
emitter was not the cause (forcing the pre-scan serial at `--lift-jobs 4`
reproduced the `--lift-jobs 1` bytes exactly). The fix is
`lf_begin_setjmp_cont` (`src/x64/lift/scan.c6`): each per-function entry point --
`lf_prescan_one` for the plan, `lf_emit_one` for the IR chain -- clears the table
before `lf_mark_leaders`, so the answer is "a continuation *of this function*",
which is what both consumers ask and is the same at any job count. `setjmp_impl`
is deliberately *not* cleared: it memoises a property of an address, so its
truncation only costs a re-classification.

Consequence for the negative control: on an input with more than 32
setjmp-family call sites, flag-off bytes could not be job-count-stable before
this fix, so a pre-fix sha256 for such an input is not reproducible. On inputs
that never overflowed (every fixture measured, a 3000-function guest) the bytes
are unchanged.

Measured: `pre.setup` (the per-worker pool sizing) is 5.3 ms at `--lift-jobs 2`
and 39-41 ms at 16 -- that is 32 slots each sizing to its own largest range,
which is the price of not sharing between threads. At 16 jobs `pre.total` is
84.4 ms = `pre.setup` 39.1 + `pre.parallel` 43.8 + `pre.merge` 1.5, so the pool
setup is now as expensive as the parallel part it enables: the next step there
is to size the slots from the *widest* range once instead of per slot.

## 6. Measurements

Host: 44 logical cores, 62 GB RAM, but shared -- other builds on this box hold
the load average at 10-55, so absolute times move by 20-30% between runs and a
1-2% difference is noise. Method: `/tmp/bench.py`, 7 repetitions per row, the
median of wall and of child CPU (`getrusage(RUSAGE_CHILDREN)`), peak
`VmHWM`/`Threads:` sampled every 2 ms from `/proc/<pid>/status`, peak live
children sampled from `/proc/<pid>/task/<pid>/children`, `X64LANG_TIMING=1`.

### busybox input (`--soft-mmu --lift-all`, 1503 bodies)

| jobs | wall ms | speedup | CPU s | NLWP | kids | RSS MB | `direct.plan` | `direct.emit` | emit speedup | `emit.setup` | `emit.phase` | phase speedup | `emit.fork` | `emit.merge` | worker max/min |
| ---: | ------: | ------: | ----: | ---: | ---: | -----: | ------------: | ------------: | -----------: | -----------: | -----------: | ------------: | ----------: | -----------: | -------------: |
|    1 |  1497.8 |   1.00x | 1.496 |    1 |    0 |   40.9 |         740.0 |         739.6 |        1.00x |         95.4 |        613.5 |         1.00x |           - |            - |              - |
|    2 |   855.1 |   1.75x | 1.554 |    3 |    4 |   42.1 |         518.2 |         314.9 |        2.35x |         95.4 |        189.4 |         3.24x |       177.7 |         11.1 |    173.7/112.6 |
|    4 |   667.5 |   2.24x | 1.572 |    5 |    8 |   43.6 |         401.1 |         246.7 |        3.00x |         95.4 |        120.3 |         5.10x |       106.2 |         13.9 |     101.4/ 47.4 |
|    8 |   602.0 |   2.49x | 1.618 |    9 |   16 |   47.6 |         358.1 |         228.4 |        3.24x |         95.3 |         91.7 |         6.69x |        70.2 |         21.3 |      63.5/ 18.0 |
|   16 |   619.6 |   2.42x | 1.811 |   17 |   31 |   51.9 |         348.1 |         237.1 |        3.12x |        113.5 |         91.0 |         6.74x |        62.4 |         27.7 |      42.0/  5.4 |

`NLWP` is the main process's thread count (the pre-scan pool, `jobs + 1`); the
emit workers are *processes* and appear under `kids`, which is `2 * jobs`
(rounded down when a sample misses one). RSS grows 27% at 16 jobs: each child
faults in its own copy of the pages it writes. `emit.setup` (the prologue) and
`emit.merge` (the join) are parent work and do not shrink -- at 16 jobs they are
half of the emit segment.

Amdahl, with the numbers above. At `--lift-jobs 1` the wall is plan 740 + emit
739.6; a perfect emit would leave 758 ms, a 1.98x cap -- *unless the plan also
scales*, which it does (740 -> 348, from the pre-scan pool of Phase A). What
`--lift-jobs` can actually divide at 16 jobs is the body phase, 613.5 ms, and a
perfect split would make it ~20 ms; it measures 91.0 (6.74x). The serial floor
that remains is `direct.plan` 348 + `emit.setup` 113 + `emit.merge` 28 +
`emit.tail` ~19 + driver ~12 = ~520 ms, i.e. a 2.88x cap, and the measured
2.42x is 84% of that cap. So the body loop is no longer the thing to optimise: at 8 and 16
jobs the wall is set by the plan and by the emit prologue. `--lift-jobs 8` and
`16` are within noise of each other on this box for the same reason -- the
phase is already at 91 ms and what is left does not divide.

The `worker max/min` spread is the split's remaining inefficiency: at 16 jobs
the busiest range takes 42.0 ms and the lightest 5.4 ms, so the wall is the
busiest range plus the fork. Balancing on blocks or instructions instead of x86
bytes would close most of that (see the next section).

### bigst (4002 tiny bodies, one 2.7 MB body)

| jobs | wall ms | speedup | CPU s | `direct.plan` | `direct.emit` | emit speedup | worker max |
| ---: | ------: | ------: | ----: | ------------: | ------------: | -----------: | ---------: |
|    1 |   684.0 |   1.00x | 0.683 |         264.6 |         391.6 |        1.00x |          - |
|    2 |   501.7 |   1.36x | 0.718 |         258.9 |         214.6 |        1.82x |      132.4 |
|    4 |   528.1 |   1.30x | 0.751 |         271.3 |         224.3 |        1.75x |      136.7 |
|    8 |   529.5 |   1.29x | 0.761 |         270.9 |         230.5 |        1.70x |      138.8 |
|   16 |   565.9 |   1.21x | 0.840 |         290.2 |         248.1 |        1.58x |      134.3 |

This input is the honest counter-example: 4000 of its 4002 bodies are ~9
instructions, and the one `_start` that calls all of them expands to 2.7 MB of
wasm -- 46% of the emit CPU in a single body that cannot be split. Its
`worker max` is therefore the same ~135 ms at every job count and bounds the
emit speedup at ~2.2x; past `--lift-jobs 2` the extra children only add CPU
(+23% at 16). Small bodies pay the per-child fork and page-fault costs without
having the work to amortise them, which is what `WM_EMIT_MIN_BODIES` (64) and
the range multiplier are for.

### 2-module closure (PIE + DSO, 401 bodies)

| jobs | wall ms | speedup | `direct.plan` | `direct.emit` | emit speedup |
| ---: | ------: | ------: | ------------: | ------------: | -----------: |
|    1 |   134.7 |   1.00x |          84.0 |          40.9 |        1.00x |
|    2 |   126.5 |   1.06x |          89.2 |          27.4 |        1.49x |
|    4 |   132.7 |   1.02x |          94.2 |          27.9 |        1.47x |
|    8 |   144.0 |   0.94x |         105.0 |          29.2 |        1.40x |
|   16 |   169.6 |   0.79x |         127.1 |          31.8 |        1.29x |

The emit segment gains 1.5x, but the *plan* is 62% of the wall and it grows with
`--lift-jobs` (the pre-scan's per-worker pool sizing dominates at 400
functions), so the wall clock gets worse. `WM_EMIT_MIN_BODIES = 64` does not
help here -- 401 bodies is 6x the threshold -- the pre-scan does. A future
`LF_PRE_MIN_FUNCS`-style gate on the *emit* side would have to key off the emit
share instead: for a 400-body image the emit segment is 30% of the wall and
`--lift-jobs 1` is the right answer.

The multi-module numbers are from a synthetic closure (`/tmp/mm/mainbig` +
`/tmp/mm/libbig.so`, 400 exported functions), not from `git` or a glibc PIE,
because the lifter refuses glibc's overlapping `STT_FUNC` symbols
(`libc.so.6: function ... partially overlaps ...`); no real-world multi-module
closure is liftable by this backend today.

## 7. What is still serial, and what to do next

At `--lift-jobs 16` the busybox wall is 619.6 ms: plan 348.1 + emit 237.1 + ~34
of driver and file I/O. Neither of the two big pieces is the body loop any more.

Inside the plan:

- `lift.discover` 159.6 ms (`discover.init_seeds` 50.1 + one `entry_at` scan
  94.2 + the rest): serial, and the biggest remaining block.
- `lift.prescan` 84.5 ms -- already parallel, but 39.1 of it is `pre.setup`
  (per-slot pool sizing) and only 43.8 is the parallel part.
- `lift.count_dispatch` ~85-100 ms: serial, and it grows slightly at high job
  counts (the parallel pre-scan hands it more per-function state to walk).

Inside the emit segment:

- `emit.setup` 95-113 ms: the fixed prologue (the type/import/function/table/
  memory/global/export sections, the name section, the helper bodies declared
  before the guest functions). Serial by construction -- the code section's
  layout is fixed before the first body.
- `emit.merge` 28 ms at 16 jobs: the join's copy of 11.3 MB of code plus the
  re-entry rows and the coverage OR. Serial, and it grows with the range count.
- `emit.tail` ~19 ms: the wrapper, the x87/transcendental helper bodies,
  `__w_slot`, `__w_resume`, the data image and the initial stack.

Ordered by expected payoff:

1. **Split `lift.discover`'s scan** the same way Phase A splits the pre-scan:
   the leader walk is per-function and its results merge in function order.
   94 ms of it is one `entry_at` scan.
2. **`lift.count_dispatch`**: per-function block/dispatcher census; parallel by
   the same shape.
3. **A better emit weight.** Body cost is driven by blocks and instructions, not
   by x86 bytes; the plan already computes a block count per function
   (`WFunc`/`WBlk`), and weighting by it would shrink the `worker max/min`
   spread (42.0 vs 5.4 ms at 16 jobs) to ~2x. That is the cheapest few tens of ms
   left on the emit side.
4. **Shrink or parallelise the emit prologue.** `emit.setup` is 95-113 ms of
   parent work: the fixed sections, the name and export tables, and the helper
   bodies (syscall, flags, xlate and the x87/transcendental stubs) that have to
   be declared before the first guest function. The helper bodies' *count* is
   known before any guest body is emitted, so they could go out as the
   lowest-index ranges and be joined first; the section/table/name construction
   would still be serial.
5. **Overlap the plan and the emit.** A body can be emitted as soon as its
   function is reachable and analysed, so the emit children could start before
   the whole plan is done. That is the only way to go below the plan's floor,
   and it is a much larger change: the prologue still needs the whole plan.
6. **A `--lift-jobs` gate on the emit side** (if the emit segment is under ~30%
   of the wall, do not fork). The `2mod` table shows the case where forking is
   pure loss; the decision needs a cheap estimate, and the plan already knows
   the body byte total and the function count.

Not worth doing: a work-stealing pool of *threads*. The error slot is process
scope, so any thread design has to either give each worker its own error state
(a c6 runtime change) or avoid `try`/`catch` in the body loop entirely (which
the dispatcher retry makes impossible). `fork` is the design that does not
require either.

## 8. How this was verified

```
$ ./build.sh
$ for j in 1 2 3 4 8 16 32; do
    ./build/x64lang <busybox> --backend=direct --soft-mmu --lift-all \
        --lift-jobs $j -o /tmp/o-$j.wasm
    sha256sum /tmp/o-$j.wasm
  done            # one sha256, 885ee5d0..., for every j
$ ./tests/insns.sh                 # PASS, 549 ok
$ ./tests/program_module.sh        # PASS, 56 ok
$ ./tests/split_proto.sh           # PASS, 52 ok
$ ./tests/m4_table_dispatch.sh     # PASS, 31 ok
$ bash tests/run.sh                # 1070 ok, 1 skip, 17 FAIL, exit 1; the same
                                   # 17 FAIL lines and the same counts in two runs
                                   # before and after the change, and the causes
                                   # reproduce on the 6a3dfda tree (see below)
```

The 17 failures are not from this change. `c6c -I src -test
src/x64/wasm/module.c6` fails identically with the file checked out from
`6a3dfda` (`lf_now_ms` undeclared, `src/x64/wasm/module.c6:3220` in the
baseline, same seven `整程序发射` / table tests then reported as missing);
`src/x64/link/deps.c6:362` (`mmap_window_base` undeclared) fails the link and
lift `-test` builds, and that file is untouched here; the two SSE2 saturation
rows in `decode`/`lower`, the `hello.wasm 9792 > 8192` budget and the L29/L30
m3-cache legs are all in files or budgets this branch never modifies. The
`FAIL: x64lang M4` line is the summary of those same budget legs (M4 reports
6 ok because L29/L30 failed before it could report more).

Two standalone scripts outside `tests/run.sh` also fail, both pre-existing:

- `tests/mmu_sw.sh` (1129 ok, exit 1) fails four rows of
  `tests/expected/default-artifacts.sha256` (`build/xtest.ll` and three
  `build/mmu-sw/bench-*-default.wasm`). A binary built from `6a3dfda` sources
  produces the identical four hashes in this environment (e.g.
  `bench-cold-default.wasm` 76f869db...), so it is stale-manifest drift, not a
  byte of this change.
- `tests/wasm_runtime.sh` (28 ok, exit 1) needs only clang and node -- it never
  invokes `build/x64lang` -- so this change cannot reach it.
