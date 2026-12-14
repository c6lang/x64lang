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
and the artifact bytes are the ones they were: the negative control in
"Measurements" is byte-for-byte.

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
| `env.__x64_host_signal_info(sig, kind)` | kind 0 → handler, 1 → flags, 2 → restorer, 3 → mask |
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
448 bytes at `(rsp - 448) & ~15`:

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

The blocked mask is installed with `rt_sigprocmask(SIG_SETMASK)` before the
handler runs: `newmask = (saved | sa_mask) & ~(SIGKILL | SIGSTOP)`, plus the
signo itself unless `SA_NODEFER`. The interrupted mask comes back wholesale
with the context unless the guest restored itself through `rt_sigreturn`.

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
| `src/x64/wasm/lower.c6:1900` | the frame layout and the flag constants |
| `src/x64/wasm/lower.c6:2040...2705` | `wl_sig_*` primitives and the five helper emitters |
| `src/x64/wasm/lower.c6:6440` | `wl_syscall`, the delivery point |
| `tests/signals-direct/alarm.c` | the fixture |
| `tests/direct_host.mjs` | the host's signal row (take/info/pending/blocked, rt_sigaction, setitimer, rt_sigprocmask) |

The five helpers are appended after `__w_resume`, so no existing function index
moves: a module built with the flag off is byte-identical to one built before
the flag existed.

## Measurements

Negative control — `--host-signals` off, same binary, compared with the
pre-change binary (`18148b8`):

| artifact | before | after (flag off) |
| --- | --- | --- |
| `busybox` direct, `--soft-mmu --lift-all` | `67237c36…b3303` | `67237c36…b3303` (identical, 11,255,904 B) |
| `build/fixtures/aluops` direct | `d5d1b4be8b501a66` | identical |
| `build/fixtures/addrfunc` direct | `f5182d5616e39015` | identical |

Flag on, for the same busybox: 11,434,641 B (+178,737 B, +1.6 %), `funcs`
1508 → 1513 (the five helpers), `unsupported_insns=0`. `WebAssembly.validate`
passes and `WebAssembly.Module.imports` is:

```
linux.syscall
env.__x64_bad_addr
env.__x64_trap
env.__x64_host_signal_take
env.__x64_host_signal_info
env.__x64_host_signal_pending
env.__x64_host_signal_blocked
```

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
* **Not yet proven end-to-end through c6os.** The adapter's contract is
  unchanged and the fixture runs under `tests/direct_host.mjs` with the same
  four services, but a re-lifted busybox under the real adapter has not been
  exercised here: `check-ping-interrupt-node.mjs` is already red in this
  environment for unrelated reasons, and `single-file-boot` too.
