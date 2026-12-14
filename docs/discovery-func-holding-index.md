# Discovery `lf_func_holding` index

Status: implementation complete and verified on the local suite; the Chromium
bounded run completes discovery but is stopped by two pre-existing hard bounds
before final plan/emit stats.  See "Chrome bounded run" and "Remaining
blockers" below.

## 1. Current situation

`lf_func_holding(Prog *p, LiftMod *m, u64 abs)` answers "which lifted function
strictly contains `abs`?" during discovery.  Its callers are:

- `src/x64/lift/discover.c6:3267` (`lf_seed_pointer_value`, the pointer-word /
  `R_X86_64_RELATIVE` addend classifier);
- `src/x64/lift/discover.c6:3368` (`lf_seed_data_refs`).

The original implementation was a linear scan of `m->funcs[0..nfunc)`:

```c
for (fi = 0; fi < m->nfunc; fi++)
    if (abs > f->addr && abs - f->addr < f->size)
        return f;
return 0;
```

Chromium's discovery asks this question for every data pointer slot and every
relative relocation (roughly 0.9M queries against a table that grows to 529,730
lifted functions in the final run; the initial symbol-entry table before
`--recover-entries`/`--lift-all` synthesis is 217,660 entries).  The original
linear scan is `O(nreloc * nfunc)`: the old baseline run spent
`discover.stripped_pointers = 1,017,889.6 ms` and was still inside discovery at
the 3600 s timeout (`t=3594.2s scanned=465282 total=502066`, exit 124).

## 2. Semantics that must not change

The linear scan defines these exact rules:

1. return `NULL` when `m->nfunc == 0`;
2. test the half-open interval strictly inside the function:
   `abs > f->addr && abs - f->addr < f->size` (the subtraction is unsigned, so
   wrap-around is well defined; `size <= 1` contains no strictly-inside
   address);
3. return the **first** matching element in `funcs[]` order, so overlapping
   entries (including mid-function entries) resolve to the lowest index;
4. do not require `funcs[]` to be sorted (discovery appends entries at
   arbitrary addresses).

The index preserves all four rules: `lf_hold_lookup` re-checks the live `Func`
with the same expression and returns the minimum `funcs[]` index among all
matches in the queried page.  If the index cannot be built (allocation failure,
a pathological page span, or the node cap), `lf_hold_off` is set and the exact
linear loop remains as the fallback.  The answer never depends on index
availability.

## 3. Chosen design: page map with an open-addressed hash table

Definitions in `src/x64/lift/discover.c6`:

- `LF_HOLD_PAGE_SHIFT = 12` (4 KiB guest pages);
- `LF_HOLD_MAX_NODES = 4,194,304` nodes, each `{ u32 fi; u32 next; }` (8 bytes);
- a lazy index on each `LiftMod`:
  - `hold_keys[]` / `hold_head[]`: power-of-two open-addressed hash map from
    page number to the head node of a chain (load factor < 3/4, linear probing);
  - `hold_nodes[]`: node chains, one node per `(page, func index)` touched by
    the open interval `(addr, addr + size)`;
  - `hold_n`: number of contiguous `funcs[]` entries represented.  A query
    rebuilds lazily when `hold_n != nfunc`; a new entry appended by
    `lf_add_func_named` calls `lf_hold_put` and extends the index in place when
    it is contiguous with the represented prefix;
  - `hold_off`: sticky disable flag after an index allocation/span failure.

Lifecycle and concurrency:

- `lf_add_func_named` calls `lf_hold_put(m, m->nfunc - 1)` right after
  `lf_fidx_put`, so the index follows the growing table during discovery;
- `lf_finish_funcs` sorts `funcs[]` and drops both `fidx` and `hold` (the index
  is keyed by `funcs[]` index, so a sort invalidates it); the next query lazily
  rebuilds for the sorted table;
- `lf_free_func_tables` frees `hold_keys`, `hold_head`, `hold_nodes`;
- worker clones in `dispatch.c6` clear `hold_*` so a worker cannot free or
  mutate the parent's table; each worker rebuilds privately if needed;
- a query re-checks the live `Func` (the decode tail-cut can shrink a `size`
  after insertion); a stale chain node simply fails the exact check.  The page
  chain can only contain extra candidates, never miss a live interval, because
  every page of the inserted interval received a node and sizes only shrink
  after indexing in this path.

The page index is lazy so unchanged/small images pay nothing; small modules
still answer via the linear fallback until the first query builds the table.

### Why this scheme

| Scheme | Query | Append during discovery | Sorted input required | Memory / complexity | Decision |
|---|---:|---:|---:|---|---|
| Original linear scan | `O(nfunc)` | trivial (append) | no | 0 extra | rejected: quadratic on Chromium |
| Direct page array indexed by absolute page | `O(1 + chain)` | trivial | no | impossible for sparse 64-bit DSO addresses (`2^52` page slots) | rejected |
| **Hash map page -> chain + exact re-check** | **`O(1)` avg + page chain** | **`O(pages touched)` per append via `lf_hold_put`** | **no** | one 8 B node per touched page; bounded 4.19M nodes; open-addressing keys/heads | **chosen** |
| Sorted intervals + prefix-max end | `O(log n + overlapping)` | requires insert/rebuild when synthesized entries are appended at arbitrary addresses | yes | compact static arrays, but dynamic append is the problem | rejected for dynamic discovery |
| Augmented interval tree / centered tree | `O(log n + k)` | `O(log n)` rotations/allocations | no | node allocation + min-index augmentation; more c6 code | rejected as unnecessary |

The exact Chromium workload appends synthesized entries at arbitrary addresses
while queries interleave with discovery; a sorted structure would need either
a full re-sort after appends or a balanced tree.  The page hash keeps append
incremental, does not care about address order, and naturally supports the
overlap/tie rule by scanning a short per-page chain and taking the minimum
fixture index.

### Measured comparison

#### End-to-end Chromium discovery (real workload)

- Baseline (linear `lf_func_holding`): `discover.stripped_pointers =
  1,017,889.6 ms`; discovery did not finish by the 3600 s timeout
  (`/media/winger/_dde_data/xl-out/chrome-disc.log`).
- Final (page index + the other indexes below): `discover.stripped_pointers =
  16,606.1 ms` (61x faster pointer pass); total discovery `305,376.2 ms`
  (305.4 s) and `finish_funcs 9,753.6 ms` in the final bounded run.

#### Synthetic query microbenchmark

A standalone C++ query-only microbenchmark (`build/tmp/index_bench.cpp`, not
part of the repo) used 150,000 functions (8..256 byte bodies, 5% nested
entries), 92,400 queries (10% of Chromium's ~924k; half hits, half arbitrary
addresses), and verified an identical result checksum for all four structures.
Build time is excluded from the timings; the linear row is the baseline for
query cost only.

| Structure | Total (92,400 queries) | ns / query | Relative to linear |
|---|---:|---:|---:|
| linear scan | 14,656.56 ms | 158,620.8 | 1x |
| page hash (chosen) | 24.37 ms | 263.7 | ~601x faster |
| sorted intervals + prefix max | 16.86 ms | 182.4 | ~870x faster |
| centered interval tree | 39.02 ms | 422.2 | ~376x faster |

Sorted-prefix is slightly faster on a frozen table in this microbenchmark, but
cannot absorb interleaved arbitrary-address appends without rebuilding; the
interval tree is slower than the page hash here and needs per-node dynamic
allocation.  The page hash's 24 ms for 92k queries is already far below the
remaining discovery work.

## 4. Other linear scans that were exposed after fixing `lf_func_holding`

The first fix moved the bottleneck to other `O(queries * table)` loops.  They
were replaced with lazy indexes that preserve the original first-match /
original-order semantics and fall back to the original scan on allocation
failure:

1. **`src/x64/elf.c6`: exact-symbol `find_func` index**
   - hash `(type == STT_FUNC, value)` with open addressing, first sized entry
     preferred over a zero-size duplicate, preserving the original linear scan
     semantics;
   - threshold `EF_FIDX_MIN = 64`; lazy build; freed by `Elf.release`.
2. **`src/x64/elf.c6`: relocation offset index**
   - `reloc_init_at` (first `offset == vaddr && type in {1,8}`) and
     `reloc_plt_at` (first `offset == slot && type in {6,7,37}`), open-addressed
     hash with linear fallback; `lf_reloc_at` / `lf_plt_reloc` now call them.
3. **`src/x64/lift/fixups.c6`: sorted code-relocation slice**
   - `lf_prepare_code_relocs` collects `lf_code_type` rows into
     `(abs, original_idx)` sorted by `(abs, idx)`; `lf_fill_fixups` binary
     searches the function's `[addr, addr+size)` slice, then `qsort`s the
     selected original indices to restore the relocation table's original
     application order.  `crel` is built once per module before prescan and
     shared read-only by prescan/emit workers; freed in `lf_finish_funcs` and
     `lf_free_func_tables`.  This removed the prescan `lf_fill_fixups`
     full-reloc-table scan per function.
4. **`src/x64/lift/discover.c6`: `xblocks` extra-block set**
   - open-addressing hash for `lf_has_extra_block` / `lf_add_extra_block` with
     the original linear fallback; freed with the lift plan (`defer free(...)`
     in `dispatch.c6`).
5. **`src/x64/machine.c6`: `find_func_at`**
   - after `lf_finish_funcs` sorts `funcs[]`, binary search (lower-bound and
     first equal element, preserving duplicate first-match) for
     `nfunc >= 32`; linear scan below 32.
6. **`src/x64/link/deps.c6`: `lk_find_global` symbol-name hash**
   - FNV-1a name -> winning definition (first strong else first weak, same
     filters as the original linear scan), epoch-invalidated when inputs or the
     link scope change; `link_release` frees the slots.  This eliminated the
     48.4% `strcmp` prescan hotspot and also reduced discovery's `ifuncs`
     phase from ~52 s to 0.2 s and the scan phase from ~718 s to ~269 s.

All indexes are lazy, semantic-preserving, and fall back to the original loops
if allocation fails.

## 5. Correctness / regression verification

### Busybox negative control

Final binary: `build/x64lang` (rebuilt from the worktree).

12-case matrix (`off` = without `--recover-entries`, `on` = with
`--recover-entries`; `--lift-jobs` 1/4/8; two repetitions each), all with
`/tmp/guest-build/busybox-lift-input --backend=direct --soft-mmu --lift-all
--skip-undecodable -o ... --stats`:

- all 12 exit `0`, artifact size `11,255,904` bytes;
- all 12 sha256 =
  `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303`;
- all 12 identical `stats` lines:
  `funcs=1508 blocks=23003 instructions=84714 syscalls=191 bytes=11255904 ...`;
- wall (jobs 1) ~1.16 s vs old baseline `x64lang-final2` ~1.477 s, no
  regression; jobs 4/8 wall ~0.51–0.64 s.

### Five acceptance gates

Run on the final `build/x64lang`:

| Gate | Result | `ok:` count |
|---|---:|---:|
| `tests/insns.sh` | PASS | 549 |
| `tests/program_module.sh` | PASS | 56 |
| `tests/split_proto.sh` | PASS | 52 |
| `tests/m4_table_dispatch.sh` | PASS | 31 |
| `tests/d5_slim.sh` | PASS | 33 |

(`tests/insns.sh` invoked without an outer inherited flock, matching the
baseline invocation, prints 549; running it inside an outer
`flock /tmp/x64lang-verify.lock` adds one harness `ok` line for the lock.)

### Full `tests/run.sh`

Exit `1` (same pre-existing baseline failures), `1070 ok, 1 skip`, 17
`FAIL:` lines.  The sorted FAIL set is byte-for-byte identical to
`/media/winger/_dde_data/xl-out/base-fails.txt` (17 lines), and the raw order
is identical to `base-run.log`:

```
FAIL: unit tests: link: c6c -test failed
FAIL: SSE2 饱和加减八条: ... paddsw xmm8 -> xmm1
FAIL: "整数乘加八条: ... pmullw xmm8 -> xmm1
FAIL: unit tests: decode: c6c -test failed
FAIL: unit tests: machine: c6c -test failed
FAIL: unit tests: lower: c6c -test failed
FAIL: unit tests: lift: c6c -test failed
FAIL: wasm/module unit tests missing or failing: ...
FAIL: hello.wasm 9792 bytes > budget 8192 bytes
FAIL: m3 budget
FAIL: tests/budget.mjs failed (exit 1)
FAIL: m3 wasm cache
FAIL: L29 tests/m3_wasm_cache.sh failed (...)
FAIL: hello.wasm 9792 bytes > budget 8192 bytes
FAIL: m3 budget
FAIL: L30 tests/budget.mjs failed or lost its PASS line
FAIL: x64lang M4
```

No new failure was introduced.

## 6. Chrome bounded run

Command executed (the target command plus `-o` because x64lang requires an
output path; no `--lift-jobs`, so default jobs=1; `X64LANG_TIMING=1` for the
phase timings):

```
timeout 1800 /tmp/xl-fh/build/x64lang /usr/lib/chromium/chromium \
  --backend=direct --soft-mmu --lift-all --skip-undecodable \
  --recover-entries \
  --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --stats -o /media/winger/_dde_data/xl-out/chrome-final.wasm
```

Result of the final run (`build/tmp/chrome-final.log` / `.run`):

- **Did not finish**; exited with code **1** (not timeout).  The 1800 s
  timeout was not reached.
- wall **393.0 s**, user **389.9 s**, sys **3.0 s**, max RSS
  **1,000,176 KiB** (~977 MiB).
- discovery completed: `timing lift.discover=305376.2` ms (305.4 s),
  `timing lift.finish_funcs=9753.6` ms (9.8 s).
- discovery phases: `entry_at=315.0 n=217660`, `entry_inside=648.1 n=217660`,
  `synth=42220.3 n=217264`, `scan=269432.3 n=529730`;
  `discover.init_seeds=18241.7`, `discover.ifuncs=217.9`,
  `discover.stripped_pointers=16606.1` (ms).
- partial stats printed before refusal:
  - `funcs=529730`
  - `blocks=8388608` (hit the hard cap)
  - `skipped=9067` (`seeds=9008: undecodable=5580 unbounded=9
    cpu-feature=3418 synth-no-image=1 body-no-image=0; plt-stub=59`)
  - `synth_refused=321684 synth_seeds=812613 synth_midboundary=24`
  - `synth_oob=1 synth_oob_funcs=1 body_oob=0 body_oob_funcs=0`
- `instructions`: unavailable (discovery/prescan never reached plan).
- `artifact_bytes`: **0**; no output wasm file was created, therefore artifact
  sha256 and `node -e 'new WebAssembly.Module(...)'` / `wasm-tools validate`
  are not applicable (there is no artifact to validate).
- Final refusal line:
  `x64lang: /usr/lib/chromium/chromium: more block-level entries than
  LF_MAX_BLOCK_ENTRIES`
  at `/tmp/xl-fh/build/x64lang` after `partial: --skip-undecodable reached
  funcs=529730 blocks=8388608 skipped=9067 ... before the refusal`.

Rate / progress / ETA:

- discovery rate: `529,730 / 305.4 s` ~= **1,735 funcs/s**; discovery now
  completes in ~305 s, well inside the 1800 s budget.
- prescan rate to the 8M cap: `8,388,608 blocks / (~77.9 s)` ~= **107.7k
  blocks/s** (wall 393.0 - 305.4 - 9.8 = ~77.8 s).
- ETA to the current hard cap: 393 s (already reached within 1800 s); full
  stats ETA is unknown until the next blockers are addressed.

### Diagnostic run with a temporarily raised block cap

To learn what lies past `LF_MAX_BLOCK_ENTRIES`, a temporary build with
`LF_MAX_BLOCK_ENTRIES = 16,777,216` (and matching `WB_MAX_BLOCKS`) was run
under `timeout 3600`; the cap change was then reverted so the final tree keeps
the original bounds/semantics (`build/tmp/chrome-bigcap.log/.run`):

- exit `1`, wall **423.1 s**, user 419.9 s, sys 3.1 s, max RSS 1,334,912 KiB;
- discovery 295.3 s, finish_funcs 9.7 s; prescan reached
  `blocks=14,275,631` (so Chromium's true block count is >14.28M) before the
  next hard error, at:
  ```
  x64lang: /usr/lib/chromium/chromium: conditional branch has no fall-through inside this function at 0x0000000050fadac3 [0f 82 b7 4d 07 00]
  ```
  (a `jb rel32` at the end of a lifted function whose fall-through address is
  not a lifted entry/padding entry); the diagnostic prescan rate was
  `14,275,631 / ~118 s` ~= **121k blocks/s**.
- This diagnostic run also produced no artifact (`artifact_bytes=0`,
  instructions unavailable).

## 7. Remaining blockers

1. **Block-table hard cap**: `LF_MAX_BLOCK_ENTRIES = 8,388,608` in
   `src/x64/lift/driver.c6` (and `WB_MAX_BLOCKS` in
   `src/x64/wasm/blocks.c6`) is reached during prescan.  Chromium exceeds it
   (diagnostic observed 14,275,631 blocks before another refusal).  Raising the
   bound was deliberately not kept because it changes the hard-limit behavior
   and still does not reach stats.
2. **Conditional fall-through hard error**: after raising the cap temporarily,
   prescan stops at `0x0000000050fadac3` (`0f 82 b7 4d 07 00`) with
   "conditional branch has no fall-through inside this function".  This is a
   pre-existing semantic check in `lf_mark_leaders` (`scan.c6` around lines
   675-700); `--recover-entries` currently covers the taken-edge check and
   entry-target recovery, but not this fall-through check.  Changing it would
   be a semantic change outside the requested index work.
3. **No final stats/artifact**: because plan/emit are never reached after the
   prescan refusal, `instructions`, `artifact_bytes`, artifact sha256 and wasm
   validation remain unavailable.  Once (1) and (2) are addressed, the full
   `--stats` run can proceed; at the measured ~108–121k blocks/s prescan rate,
   the remaining prescan/emit cost is not yet bounded by these measurements.

## 8. Reproduction artifacts

- Worktree: `/tmp/xl-fh` (x64lang branch based on `b33c23e`, with
  `/media/winger/_dde_data/xl-out/recover.patch` applied and left uncommitted).
- Final build: `/tmp/xl-fh/build/x64lang`.
- Busybox logs: `/tmp/xl-fh/build/tmp/final2/bb-off.log` and matrix under
  `/tmp/xl-fh/build/tmp/det-final/` (pre-cleanup rebuild matrix) — both final
  binary and matrix have the same sha above.
- Gates: `/tmp/xl-fh/build/tmp/final2/{insns,program_module,split_proto,m4_table_dispatch,d5_slim}.log`.
- Full suite: `/tmp/xl-fh/build/tmp/final2/run.log`, FAIL list `final2/fails.txt`.
- Final Chrome: `/tmp/xl-fh/build/tmp/chrome-final.log`,
  `/tmp/xl-fh/build/tmp/chrome-final.run`.
- Diagnostic 16M-cap Chrome: `/tmp/xl-fh/build/tmp/chrome-bigcap.log/.run`.
- Synthetic index microbenchmark: `/tmp/xl-fh/build/tmp/index_bench.cpp`.
- Baseline logs: `/media/winger/_dde_data/xl-out/chrome-disc.log`,
  `base-fails.txt`, `base-*.log`.
