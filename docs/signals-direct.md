# Host-delivered signals in the direct backend

`--host-signals` gives the **direct** (`--soft-mmu`) backend the runtime signal
delivery that until now only the IR chain had. Until this change a direct
module imported three things and never asked the host for a signal, so
`guestHasSignalEngine()` in the c6os adapter (`web/x64-alpine/web/worker.js`,
`adapter.mjs`) answered *no* for every direct artifact and SIGALRM/SIGINT/
SIGTERM/SIGPIPE were dropped on the floor. The flag makes the direct module
import the same four services the adapter already serves, and makes every
`linux.syscall` boundary a delivery point — the same semantic the reference
engine (`tools/x64lang/patches/signal-engine.patch`, `X64_SIG_ENGINE`) gives
the IR runtime.

The flag is **off by default**. With it off the emitted module, the stats line
and the artifact bytes are the ones they were — no import, no global, no helper,
not a byte (the negative control in "Measurements" is byte-for-byte on every
input whose lift does not depend on a separate fix in the same round).

```
x64lang app --backend=direct --soft-mmu --lift-all --host-signals -o app.wasm
```

`--host-signals` is a direct-backend option. Asking for it with
`--backend=ir` or `--backend=c99` is refused (`src/main.c6:2705`) instead of
being silently ignored: the IR chain delivers through `x64_runtime.c`'s own
engine and the C99 path has no runtime at all, so the flag would be a lie.

## The host contract

Four imports, all `i64` (a JavaScript host returns `BigInt`). They are the
contract the c6os adapter already implements (`adapter.mjs`
`_signalTake`/`_signalInfo`/`_signalPending`/`_signalBlocked`), so nothing in
`c6os/web/x64-alpine/web/` had to change.

| import | meaning |
| --- | --- |
| `env.__x64_host_signal_take()` | lowest signo that is pending **and** unblocked, `0` for none; the take clears it |
| `env.__x64_host_signal_info(sig, kind)` | kind 0 → handler, 1 → flags, 2 → restorer (the adapter also serves kind 3 → mask, which this backend does not ask for: see "The mask") |
| `env.__x64_host_signal_pending()` | `pending & ~blocked` |
| `env.__x64_host_signal_blocked()` | the blocked mask |

The presence of `env.__x64_host_signal_take` in `WebAssembly.Module.imports` is
what makes an artifact "signal capable" to the adapter; a flag-off artifact has
no such import and the existing engines keep treating it exactly as before.

The signal *engine* (the pending set, the timer that becomes a pending
`SIGALRM`) stays on the host side, which is why the direct backend only needs
these four numbers: ITIMER_REAL already lives in the adapter
(`_fireDueTimers`), so `setitimer(2)` never has to be lifted.

## Delivery

Every lowered `syscall` instruction becomes the delivery point
(`src/x64/wasm/lower.c6:6440`, `wl_syscall`):

1. `__w_sigcall(nr, a1..a6, rip)` runs the call. It probes
   `__x64_host_signal_pending()` **before** an interruptible call (so a signal
   that arrived during the previous one is delivered at this boundary), calls
   `linux.syscall`, then takes and delivers if `__x64_host_signal_take()`
   returned a signo.
2. `__w_sig_deliver(sig, rip)` builds the x86-64 `rt_sigframe` the guest's own
   handler expects and enters it.
3. Delivery is suppressed while a handler is on the stack
   (`g_sig_depth != 0`): a syscall made *inside* a handler does not recurse
   into a second delivery. `X64_SIG_MAX_DEPTH` (8) bounds the nesting.

`rt_sigreturn(15)` is intercepted at the same site while `g_sig_depth != 0`:
`__w_sigreturn()` restores the interrupted context and returns from the
wasm frame, which is what lands control back in `__w_sig_deliver` — exactly
where the handler's `ret` would have gone. Both musl and glibc return through
`rt_sigreturn` in their restorer, so this is the normal path, not an edge case.

### The frame

The layout is the kernel's (`src/x64/wasm/lower.c6:1900`, `enum WSigFrame`),
448 bytes at `((rsp - 448) & ~15) - 8` (the `-8` is the entry parity, next
section):

| offset | field |
| --- | --- |
| 0 | `pretcode` (the guest's restorer, or the trampoline marker) |
| 8 | `ucontext` (`uc_mcontext` at +48, `uc_sigmask` at +304) |
| 112..200 | `sigcontext`: rdi, rsi, rbp, rbx, rdx, rax, rcx, rsp, rip, eflags, cs, ss |
| 312 | `siginfo` (`si_signo`, `si_code = SI_KERNEL (0x80)`) |

Entry state, exactly what the kernel hands a handler: `rsp` at `pretcode`,
`rdi` = signo, `rsi` = `&siginfo`, `rdx` = `&ucontext`. The interrupted XMM
file is saved and restored alongside the GPRs, the flag word is materialised
from the backend's lazy flags, and `xe87` state is left alone (no handler in
this model touches it).

Dispositions follow signal(7): `SIG_IGN` is consumed; `SIG_DFL` terminates with
status `128 + sig`, except `{SIGCHLD, SIGCONT, SIGURG, SIGWINCH}`, which are
ignored by default; `SIGKILL` and `SIGSTOP` bypass the disposition entirely.

### Entry alignment

The frame is placed so that the handler is entered exactly like a `call`:
`%rsp` points at `pretcode` (the word the handler will pop) and
`%rsp % 16 == 8`. That parity is not alignment slack, it is the SysV ABI's
function-entry rule, and a handler that spills SSE registers with `movaps`
faults without it. The first version of this change aligned the frame to 16
instead (`(rsp - 448) & ~15`), which enters the handler at parity 0:
`push %rbp; sub $N,%rsp` then leaves the handler's own `%rsp` at 8 mod 16, and
the first `movaps %xmm0,0x20(%rsp)` in it takes the direct backend's
misaligned-SSE memory trap (host reason 6) and the process exits 132.

Measured, and pinned by `tests/signals-direct/rsp-parity.c` — a freestanding
guest whose SIGALRM handler keeps a 16-byte vector live across a call, which is
what makes `gcc -O1` emit `movaps %xmm0,0x20(%rsp)`:

| compiler | guest output | result |
| --- | --- | --- |
| with the `-8` | `PARITY 0` + `ok` | exit 0, the vector came back (1+2+3+4 = 10) |
| without the `-8` (negative control) | — | `guest trap at 0x40104d reason 6 (misaligned SSE memory operand)`, exit 132 |

`0x40104d` is the `movaps` itself. The real guest shows the same thing through
musl: BusyBox `ping`'s SIGINT handler calls `vfprintf`, whose first SSE spill is
`movaps %xmm0,0x10(%r8)` with `%r8 = %rsp+0x20` — an address that is aligned only
when the entry parity was 8. On the image-lifted Alpine pair that one byte is
worth 24 failing `check-ping-node.mjs` assertions (44 → 20, and the remaining 20
are the pre-existing `setitimer` case, not `ping`), 8 → 1 in
`check-ping-interrupt-node.mjs`, and `ping -c 3` going from trap-per-probe to
3 measured replies with `PRC=0`.

### The mask is virtual

The reference engine (`x64_sig_set_mask`) turns the mask transition a delivery
implies — `newmask = (saved | sa_mask) & ~(SIGKILL | SIGSTOP)`, plus the signo
itself unless `SA_NODEFER`, and the interrupted mask back when the handler
returns — into a forwarded `rt_sigprocmask(2)`, so the kernel really owns the
blocked set the handler runs with. The direct backend must not, and the reason
is the c6os fork model rather than taste.

A direct-module process cannot copy its wasm call stack, so the adapter rebuilds
a child by re-executing `proc.sysLog` — *every* `linux.syscall` the process made
— from `_start` and answering each from the record (`adapter.mjs`
`_directFork`; `recordSyscall` — "a replaying child never records"). A nested
syscall issued by the *runtime* during delivery lands in that history as if the
guest had made it, interleaved between the guest's own calls; the replayed child
executes guest code at that index instead of a delivery, so its next syscall
number does not match the record:

```
[x4d] fork replay pid=4 diverged at 39: recorded nr 14, replayed nr 61
[x4d] fork pid=4 refused: replay-lost (step depth 1, live 1/16, replay lost at 39)
sh: can't fork: Function not implemented
```

and from then on every fork in the tree answers `-ENOSYS` (`directForkRefusal`).
The pair that caused it was `wl_sig_setmask` (as it stood at `720ad61`:
`src/x64/wasm/lower.c6:2052`, `linux.syscall(14, SIG_SETMASK, ...)` at `:2057`,
called at `:2139` for the restore and `:2658` for the install). Measured on the
image-lifted Alpine busybox with `--host-signals`: one SIGCHLD delivery's
install+restore `rt_sigprocmask(14)` pair (indices 33/34 and 46/47 of pid 1's
history) shifted the record by two, the next command's child diverged on the
first of them, and `sort`/`grep`/`ls /proc` all died with "can't fork"
(`check-vfs-fd-node.mjs` E2, exit 2). With the flag off the same history has no
such rows and the same shell forks normally.

So the mask stays virtual: the frame carries the interrupted mask in
`uc_sigmask` (the kernel's own field), the handler runs and returns, and the
kernel's blocked set is never touched by the runtime. That is unobservable for
delivery as this engine is built, because a delivery is suppressed for the whole
duration of a handler (`g_sig_depth != 0` in `__w_sigcall`): the handler's mask
never takes part in a take/pending decision, and `saved` is a subset of the mask
the handler would have run with, so every signal the interrupted mask blocked
stays blocked. The one visible deviation: a handler that *asks* for its own mask
(`rt_sigprocmask` with `oldset`, or `rt_sigsuspend`) sees the interrupted mask
rather than the augmented one.

### EINTR and SA_RESTART

An interruptible call that returns `-EINTR` (`-4`) is the host's way of saying
"a signal arrived"; whether the guest actually sees `-EINTR` is the kernel's
rule set (`x64_sig_interruptible`), reproduced in `__w_sig_wants`:
`read write poll ppoll nanosleep clock_nanosleep wait4 connect accept recvfrom
recvmsg pause rt_sigsuspend futex`. With `SA_RESTART` set on the handler and the
call being one of those, the call is retried — at most 8 times, so a guest that
keeps a signal pending cannot livelock the module.

## Where the code is

| file | what |
| --- | --- |
| `src/main.c6:167,219,779,2072,2705` | the flag: field, usage text, parse, `soft.host_signals`, the non-direct refusal |
| `src/x64/wasm/module.c6:147,151,244,249` | `W_SIG_IMPORTS`, the four import indices, `WSoft.host_signals` |
| `src/x64/wasm/module.c6:4125,4183` | import emission (types + the four `w_import` calls, after `__x64_trap`) and the index re-basing that keeps flag-off numbering untouched |
| `src/x64/wasm/module.c6:4250,4359,4658` | the three engine globals, the five helper declarations, the emission hook |
| `src/x64/wasm/lower.c6:1940` | the frame layout and the flag constants (`enum WSigFrame`, `WSigFlags`) |
| `src/x64/wasm/lower.c6:2039` | "The mask": why the runtime forwards no `rt_sigprocmask` |
| `src/x64/wasm/lower.c6:2137` | `wl_sig_restore_ctx` (the context back; no mask path) |
| `src/x64/wasm/lower.c6:2440` | `wl_emit_sig_deliver` — the `-8` entry parity and the frame |
| `src/x64/wasm/lower.c6:6440` | `wl_syscall`, the delivery point |
| `src/x64/lift/scan.c6:507` | `lf_begin_setjmp_cont` (the per-function continuation set, `docs/parallel-emit.md` §5) |
| `src/x64/lift/fixups.c6:358`, `src/x64/lift/dispatch.c6:821` | its two call sites (pre-scan plan / IR emitter) |
| `src/x64/lift/scan.c6` | `lf_finish_funcs`: partial overlap keeps both ranges |
| `tests/signals-direct/alarm.c` | delivery + rt_sigreturn fixture |
| `tests/signals-direct/rsp-parity.c` | entry-parity fixture (the `-8` negative control) |
| `tests/direct_host.mjs` | the host's signal row (take/info/pending/blocked, rt_sigaction, setitimer, rt_sigprocmask) |

The five helpers are appended after `__w_resume`, so no existing function index
moves: a module built with the flag off is byte-identical to one built before
the flag existed.

## Lifting the guest straight from the image

The artifact this document is about is the *deployed* Alpine busybox, lifted
from the two files the c6os image carries, not from a fixture. The exact
commands (the `--lib` is the image's own musl; `--lift-all` is what makes a
stripped dynamic binary liftable end to end):

```
x64lang img/busybox --lib img/ld-musl-x86_64.so.1 \
        --backend=direct --soft-mmu --lift-all --host-signals \
        --lift-jobs 8 -o busybox.sig.raw.wasm

wasm-opt --all-features -Oz busybox.sig.raw.wasm -o busybox.sig.wasm
```

`--all-features` is required: the backend emits `v128` loads for the XMM file,
and plain `wasm-opt -Oz` refuses the module (`SIMD operations require
--enable-simd`) — `--enable-simd` alone is not enough either, because the
soft-MMU lowering also emits `i64.trunc_sat_f64_s`. The raw module is what the
tests run (the adapter takes either); the `-Oz` step is the size for shipping.

Before this round the same command **could not lift the image at all**: the
lifter refused it with

```
x64lang: img/busybox: function 0x00000000010011170 partially overlaps 0x000000000100104e8
```

— a symbol-bounded body inside another symbol-bounded body (the C library's
`__libc_start_main`-style wrapper, which contains a nested size-0x144f
function). `lf_finish_funcs` (`src/x64/lift/scan.c6`) treated any partial
overlap as a lift failure; it now keeps both, in address order, and only widens
the discovery envelope to the union of the two ranges. That is the fix that
makes "lift straight from the image" possible; the unit test
`部分重叠的发现区间都保留，不当作 lifted 失败` in `src/x64/lift/tests.c6` pins it
(four functions at 0x1000/0x100, 0x1080/0x108, 0x1180/0x10, 0x2000/0x10, all
kept, all ranges intact, the entry func still first).

## Measurements

Before = the flag as it landed (`fecf8ac`, merged into the tip `d38f3da` and
re-lifted into `busybox-sh-uya.wasm`); after = this round, same input, same
commands. All on `img/busybox` + `img/ld-musl-x86_64.so.1`.

| artifact | before | after |
| --- | --- | --- |
| flag on, raw | 133,223,754 B `ee8424d6…` | 133,227,107 B `1888207b…` |
| flag on, `-Oz` | 107,697,913 B `5deb6bda…` | 107,719,954 B `b142ea40…` |
| flag on, `-Oz` gzip -9 -n | 10,542,540 B | 10,487,265 B |
| flag off, raw | — (could not lift: overlap refusal) | 132,726,760 B `3af56758…` |
| flag off, `-Oz` | — | 107,442,343 B `d56b1d18…` |

`WebAssembly.validate` passes, and the flag-on module's imports are still
exactly the flag's four:

```
linux.syscall
env.__x64_bad_addr
env.__x64_trap
env.__x64_host_signal_take
env.__x64_host_signal_info
env.__x64_host_signal_pending
env.__x64_host_signal_blocked
```

`--lift-jobs 1`, `4` and `8` write the same bytes at both flag settings
(`1888207b…` / `3af56758…`) — the emitters are path-independent, which needed
one fix of its own: `docs/parallel-emit.md` §5 (the pre-scan's
`setjmp_cont` table was filled module-wide, overflowed its 32 slots and
silently stopped recording, so `--lift-jobs 1` and a range worker disagreed on
`named` dispatcher rows).

Negative control, `--host-signals` **off** — the emitted module must be the one
the same source produced before the switch existed. Byte-identical against a
pristine `d38f3da`/`720ad61` binary for every input that lifts without the
overlap fix:

| input | flag off, this tree | pristine `720ad61` |
| --- | --- | --- |
| `build/fixtures/alu_rev` | `140e9ca4…` | `140e9ca4…` |
| `build/fixtures/callind` | `4e4bbae5…` | `4e4bbae5…` |
| `build/fixtures/cmpxchg` | `1bb577093…` | `1bb577093…` |
| a 3000-function freestanding guest | `f6d2df26…` (jobs 1 and 8) | `f6d2df26…` |
| `tests/signals-direct/alarm` | `4ac517cd…` | `4ac517cd…` |

One caveat, and it is the pre-scan fix above rather than this flag: on an input
with more than 32 setjmp-family call sites the *old* truncation depended on the
job count, so flag-off bytes there could not have been stable in the first
place (`--lift-jobs 1` vs `4` disagreed). The flag itself adds nothing to a
flag-off module — no import, no global, no helper, no byte.

### The proof

`tests/signals-direct/alarm.c` is a freestanding guest that installs a SIGALRM
handler with `SA_RESTORER` and a musl-shaped restorer (`mov $15, %rax;
syscall`), arms `setitimer(ITIMER_REAL)`, then spins on `getpid` — a syscall
boundary, nothing else. The host owns the timer and turns its expiry into a
pending SIGALRM.

```
$ gcc -O1 -static -nostdlib -ffreestanding -fno-stack-protector -fno-pie \
      -no-pie -Wl,-e,_start -o tests/signals-direct/alarm \
      tests/signals-direct/alarm.c
$ build/x64lang --backend=direct --host-signals tests/signals-direct/alarm \
      -o /tmp/alarm.wasm
$ node tests/direct_host.mjs /tmp/alarm.wasm --expect-exit 0
ok: /tmp/alarm.wasm: exit code 0 matches --expect-exit 0
$ # stdout: "ALARM\nok\n"
```

`tests/signals-direct/rsp-parity.c` is the second leg: the same delivery, but
the handler spills a 16-byte vector with `movaps` (what musl's `vfprintf` does)
and reports the stack parity it ran at. Same build lines, `--expect-exit 0`,
stdout `PARITY 0` + `ok`; built by a compiler without the frame's `-8` the same
fixture takes reason 6 at the `movaps` and exits 132. See "Entry alignment".

The guest handler really ran (it made its own `write` syscall from inside the
handler), the restorer's `rt_sigreturn` really unwound it, and the interrupted
loop resumed and saw `hits != 0` — the three things that make this delivery
rather than a stub. Built without the flag the same fixture prints
`setitimer failed` and exits 5, which is the old behaviour and is what makes
the test meaningful.

## Remaining gaps

* **No altstack.** `sigaltstack(2)` is accepted and ignored, and `SA_ONSTACK`
  is not honoured: the frame always goes on the interrupted stack. Same
  documented deviation as the IR engine.
* **A handler installed without `SA_RESTORER` traps** when it returns: the
  frame's `pretcode` falls back to `X64_SIG_TRAMPOLINE (0x0600f000)`, which is
  not a lifted address in this model, so the `ret` takes the reason-4
  unknown-target trap instead of silently doing something else. musl and glibc
  always set `SA_RESTORER`, so this is a host-guest-shape gap, not a
  libc gap.
* **`SA_RESTART` completeness.** The interruptible set and the retry cap are
  the reference engine's; a guest relying on a restart of a syscall outside
  that set sees `-EINTR` where Linux would have restarted it.
* **No `SIGSTOP` model.** `SIGSTOP` takes the terminating default, the same
  documented deviation the reference engine states; there is no stop/continue
  state machine here.
* **`siginfo` is `SI_KERNEL` only.** `si_code = 0x80` with no `si_pid`/
  `si_addr`/timer fields; a guest that inspects them (rather than just
  `si_signo`) sees zeros.
* **The `setitimer` round-trip is still the open case.** With the image-lifted
  guest under the real adapter, `check-ping-node.mjs` goes from 44 failing
  assertions to 20 and every one of the 20 is the same case:
  `setitimer/getitimer/alarm semantics (direct dispatch)` (`armRc = -14`,
  `fired = 0`, `refused: 3`), i.e. the *repeating*-timer arm and the old-value
  readback, not ICMP and not delivery — `ping -c 3` itself passes
  (`relay saw seq=[0,1,2]`, 3 replies, `PRC=0`) and the `-W 2` timeout case now
  exits 1 with BusyBox's own statistics instead of 132. Those 20 pre-date this
  round (they are in the `fecf8ac` artifact too) and are a `setitimer`/soft-MMU
  pointer issue, not a signal-engine one.
* **`check-ping-interrupt-node.mjs` has one assertion left**: `syscall-free spin
  + Ctrl-C` (8 → 1). It fails on both artifacts; the `^C` cases the alignment
  fix repaired — `ping qq.com`, `ping -c 50`, `sleep 100` — all pass, with the
  guest's own `$?` (0, 1, 130).
* **End-to-end status.** `check-vfs-fd-node.mjs` passes on a re-lifted guest
  (`--guest` either the raw or the `-Oz` module): E2's `sort`/`grep` fork where
  it used to print `sh: can't fork: Function not implemented`, and the fork
  replay reaches its fork point for all five children. The guest still reports
  `sort: out of memory` — a pre-existing guest mmap/window bug the test itself
  notes, unrelated to fds, to signals or to this flag.
* **The handler's red zone is not reserved.** The private save area sits
  immediately below the frame, so a handler that uses the SysV red zone
  (`-8(%rsp)` and below) would overwrite the saved interrupted context. Nothing
  in musl or BusyBox does that in a handler, and the frame's own `-8` parity
  keeps the ABI's *aligned* spills inside the handler's own frame.
