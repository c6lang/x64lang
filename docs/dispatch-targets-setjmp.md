# The reason-4 traps were a re-entry-table overwrite, not a missing target

`reason 4 (unknown control-flow target)` on the c6os `/2` boot was observed at
two classes of address:

| address | instruction/meaning | dispatcher path |
| --- | --- | --- |
| `0x10049e51`, `0x1004c7c7` | the instruction after `call *setjmp` (the continuation a guest `longjmp` returns to) | `wb_jmp_ind` -> `wl_dispatch_miss` -> `__w_resume` |
| `0x100071ba` | `call *(%rax,%rbx,8)`, the BusyBox applet table at `0xc4850` | `wl_call_via_tmp2` -> `wl_slot_of_target` |
| `0x10049f1e` | `call *0x8(%rax)` in the same applet/exit path | `wl_call_via_tmp2` |

The initial hypothesis was that discovery never named these targets. **It did.**
The actual defect is that the emitted interior re-entry table was placed in the
exact linear-memory bytes the c6os direct-module adapter grows its stack window
into when it rewrites the baked process image for the runtime's argv/envp. The
first delta rows were overwritten by the trailing zeros of that image, so every
`__w_resume` lookup except the first missed. This document records the
evidence, the opt-in fix, the negative control and the end-to-end result.

## 1. The targets are registered

Base: x64lang `b33c23e`. Input: Alpine 3.22 `busybox` 1.37.0
(`sha256 6dcd5f01…`) + `/lib/ld-musl-x86_64.so.1`
(`sha256 6600020a…`), direct artifact before `wasm-opt`:
133,227,107 B; `-Oz`: 107,700,755 B
(`sha256 c054fdf3b46dc9c7889be74cf8786212627c8a0b85a5824854c73ce5ee268ba8`).

- Plan dump (`lift_plan` in `src/x64/lift/dispatch.c6`) reports
  `0x10049e51` with `named=1` in `fn=0x10049dfa`, and `0x1004c7c7` with
  `named=1` in `fn=0x1004beb4`/`0x1004bf77`/`0x1004c66e`.
  `lf_prescan_one` (`src/x64/lift/fixups.c6:321`) sets
  `named = lf_has_extra_block || lf_is_setjmp_cont`; `lf_is_setjmp_cont`
  (`src/x64/lift/scan.c6:524`) answers for both continuation addresses.
- The emitted table has 1362 rows (8,172 B). Decoding the fixed artifact's
  parallel arrays (u32 deltas, then u16 slots) gives:

  | guest address | slot | row |
  | --- | --- | --- |
  | `0x1000aa90` | 173 | 1 |
  | `0x1000abad` | 173 | 2 |
  | `0x10019d16` | 391 | 160 |
  | `0x10049e51` | 1081 | 542 |
  | `0x1004c7c7` | 1099 | 546 |

  Those first three are applet-table entries that are *interior* blocks of a
  containing lifted function rather than function entries, so they need the
  resume table. `0x1007d957` is an ordinary function entry (slot 1643) and is
  answered by `__w_slot`.
- `lf_seed_relative_addends` (`src/x64/lift/discover.c6:3072`) classified all
  305 RELR rows in the busybox applet table range `0xc4850..0xc5420`; the
  three addresses above were already recorded as interior extra blocks (the
  seeding pass is idempotent), and every other row resolved to a function
  entry already in the slot table. There is no missing indirect-call target
  in this image.
- The exported `__w_resume` on the unmodified `-Oz` artifact returns
  `1081` for `0x10049e51` and `1099` for `0x1004c7c7` when the table is
  intact, and `__w_slot` returns the owning entry slots. The table is
  semantically complete.

`lf_begin_setjmp_cont`/`wf_live_setjmp_cont` clearing per function (the
`b33c23e` change) does not lose these continuations: at plan time both named
blocks are still present with the owning functions above. The two continuations
that trap are `wb_jmp_ind` targets of a `longjmp`, which always require the
resume half, not a `__w_slot` entry.

## 2. The table is overwritten by the process image

The c6os adapter rebuilds a direct module's initial process image for the actual
argv/envp at `_applyDirectProcessImage` (`web/x64-alpine/web/adapter.mjs:11209`):

- `directProcessImage` (`adapter.mjs:568`) puts the strings in the scratch row
  and builds the pointer block `[argc][argv…][NULL][envp…][NULL][auxv…]` at
  the entry `rsp`;
- `directStackRowGrowth` (`adapter.mjs:685`) knows the emitter reserved only
  `DIRECT_STACK_BIAS = 0x100` bytes above `rsp` and grows the stack row by
  `imageBytes - 0x100`, then the adapter writes the image at `rsp`.

The x64lang emitter placed the interior table at
`wm_page_up(mem.win_end)` (`src/x64/wasm/module.c6:4694` before this change),
which is the byte immediately above the stack row's declared end. Instrumenting
`_directDiagnostic` in the c6os `/2` boot with the 107,700,755 B artifact showed
the stack row had already grown and the table had lost its prefix:

```
pid=1  stackSize=801008 winEnd=1e8e008 tableAt=1e8e000
       table=[00 00 00 00 00 00 00 00 1d 01 00 00 6c 02 00 00 …]
       __w_resume(0x10049f1e)=4155 (miss), pending=0
pid=6  stackSize=801010 winEnd=1e8e010 tableAt=1e8e000
       table=[00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 …]
       __w_resume(0x100071ba)=4155 (miss), pending=0
```

The table begins with delta `0x1000a8c1` (`c1 a8 00 10 …`) when intact. The
default worker envp (6 entries) makes a 264-byte image, i.e. 8 bytes over the
bias; 8 entries make 16 bytes over; the process image's last auxv pair is
`(0, 0)`, so the extra bytes are zero. Zeroing delta[0] breaks the cursor for
every later row; `__w_resume` then returns `nfn=4155`, `wl_dispatch_miss`
sets `WL_RIP = WL_TMP2` and traps reason 4. This explains all observed traps
and why commands whose applet target is an exact function entry (answered by
`__w_slot`) still worked while applet entries in the first three resume rows,
and every `longjmp`, did not.

## 3. Fix: `--direct-stack-guard`

`--direct-stack-guard` (direct backend + `--soft-mmu`) reserves
`W_STACK_IMAGE_GUARD = 0x10000` bytes between `wm_page_up(mem.win_end)` and the
interior table:

- `src/main.c6`: `Cli.direct_stack_guard` (comment at :168, parse at :806),
  validation at :2750 (refused without `--backend=direct --soft-mmu`), plumbed
  into `WSoft` at :2101.
- `src/x64/wasm/module.c6`: the constant and its bound at :231, the `WSoft`
  field at :265, and the placement at :4692-4700. The table's memory size and
  `res_table_host` follow the same expression, so the wrapper and
  `wl_emit_resume_table` stay in agreement.

The guard bound: `directProcessImage` keeps strings in the scratch row and
caps the string tail at `W_XMM_BASE` (`directProcessImage` throws above it), so
its word vector is at most ~24 KiB; 64 KiB covers that with room and is one
wasm page, so the common artifact's declared memory grows by at most that page.
The adapter still updates the stack row's size and still writes the image at
`rsp`; it simply cannot reach the table. The resume table is not guest
addressable (it is above every soft-MMU window), so the guard does not enlarge
the guest's visible address space.

The flag is **off by default**. With it off every existing artifact keeps its
bytes, including the negative control. With it on, any direct + soft-MMU
artifact with `named_total != 0` moves the table by 64 KiB; that is the
intended, necessary byte change.

## 4. Negative control and determinism

Input `/tmp/guest-build/busybox-lift-input` (1,469,168 B,
`sha256 d8fafc46…`) with
`--backend=direct --soft-mmu --lift-all`:

| run | bytes | sha256 |
| --- | --- | --- |
| flag off | 11,255,904 | `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303` |
| flag on | 11,255,904 | `0b0b0c6f5a67f31b4f18890271842e6529e7381f606208e07cd54a383b1c59d3` |

The flag-off artifact is byte-for-byte the pinned negative control. The
flag-on artifacts are identical for `--lift-jobs 1/4/8` and two repeats each
(6/6), with the same stats and diagnostics. The `insns`, `program_module`,
`split_proto`, `m4_table_dispatch` and `d5_slim` gates all pass. The
`--direct-stack-guard` refusal message (without `--soft-mmu`) is covered by
the flag validation; no default test invokes the flag.

## 5. End-to-end result

Lift command used for the `/2` fallback guest:

```
build/x64lang /tmp/gsig/img/busybox \
  --backend=direct --soft-mmu --lift-all --host-signals \
  --direct-stack-guard --lift-jobs 8 \
  --lib /tmp/gsig/img/ld-musl-x86_64.so.1 \
  -o busybox-direct.wasm
wasm-opt --all-features -Oz busybox-direct.wasm -o busybox-oz.wasm
```

The fixed direct artifact is 133,227,107 B
(`sha256 09d9741d8df0208cf6da1de72d190c7d112356da09977c2b6bb0a474e9efe725`);
after optimisation it is 107,719,954 B
(`sha256 8f3d149dcd396fcfd1d041afcb422b603483973852fc38c249bdf9670bc7c019`;
the 19,199 B growth over the old `-Oz` bytes is the moved table/data host and
its LEB encodings, not new guest code). Decoding the table at `0x1e9e000`
gives the same 1362 rows and the addresses/slots above; the first row is
`c1 a8 00 10 cf 01 00 00` again.

`node web/x64-alpine/tests/check-single-file-boot-node.mjs` on the c6os
worktree's `/2` path: **9 failing checks, 294 ok, 0 reason-4 traps**, against
**22 failing checks and all 10 trap events** for the unguarded `c054fdf3`
artifact in the same test (page 1: `0x10049f1e`; shell 8: `0x100071ba`×6,
`0x1004c7c7`×1, `0x10049e51`×1; warm 1: `0x10049e51`). Both boots reach the
shell and exit 0:

- `page boot: the guest ran to exit 0` — pass;
- `second boot: the guest ran to exit 0` (warm OPFS path) — pass.

The remaining 9 are: the substituted guest's `/bin/busybox` size row (the
container image's zero-size manifest entry), the v1.38 `dmesg`/`ps -h`
three-line block (three checks), the v1.38 `yes` capability pin (one), and the
pre-existing `/tty` TUI rows (three, all empty `""`). They are content
expectations pinned to the old substituted image, not traps; there is no
`unknown control-flow target` and no exit 132 in the log.

`tests/run.sh`: **1070 ok, 1 skip, 17 FAIL lines**, identical to the pre-change
baseline set. The sixteen failing legs are the seven external-c6c unit-test
legs (`link`, `decode`, `machine`, `lower`, `lift`, plus two SSE2 decoder
vectors), the wasm/module `-test` compilation (the test harness sees no
`x64.lift` namespace), and eight budget/wasm-cache legs (`hello.wasm` 9792 B
> 8192 B, repeated by L29/L30); the seventeenth line is the final
`FAIL: x64lang M4`. None of them lifts a direct `--soft-mmu` artifact and none
invokes `--direct-stack-guard`; the flag-off path remains byte-identical.

## 6. Remaining gaps

1. The c6os adapter still has no way to read the module's table host. The guard
   is a size bound, not a structural guarantee: a host that builds a process
   image larger than 64 KiB could reach the table again. The current
   `directProcessImage` string budget bounds it at ~24 KiB; a future adapter
   change (or a different host) should either export the table address and
   avoid the region, or stop growing the stack row past the emitter's declared
   end.
2. Unresolved targets still trap reason 4 by design (`wl_dispatch_miss`); the
   change does not hide a genuinely absent body. It only keeps the table that
   registers the resolvable ones alive. A runtime table-corruption check would
   make this class diagnosable in the guest instead of relying on the host
   diagnostic.
3. `--resume-chain` has no linear table and is unaffected; the guard is only
   reserved when the delta table exists.
