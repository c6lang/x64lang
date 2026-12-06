# D2/ALU — the integer ALU and the lazy-flag state for the wasm backend

This unit is the half of the D2 lowering that turns decoded x86 integer
operations into wasm32: the ALU family, shifts and rotates, the
multiply/divide family, and the flag state machine every branch, `setcc`,
`cmovcc` and `pushf`/`popf` reads. It is a *library*: nothing in
`src/x64/wasm/lower.c6` calls it yet, so the D2 integrator wires it in where
`lower.c6` reaches an ALU instruction.

* `src/x64/wasm/flags.c6` — the state machine: one `i64` local (`fw`) plus one
  value local (`fa`) stand in for `%rflags`, with CF/OF stored eagerly and
  ZF/SF/PF derived from `fa` on demand.
* `src/x64/wasm/alu.c6` — every operation, the condition codes, the H-class
  helper calls and the `#DE` trap text.
* `tests/fixtures/alu.c` + `tests/alu_emit.c6` + `tests/alu.sh` — the
  differential: 704 records of (inputs, outputs, flags) produced once by a real
  x86-64 CPU and once by this lowering, compared byte for byte.

Build and test:

```sh
./build.sh                      # both files are already in the build glob
./tests/alu.sh                  # PASS: alu differential
c6c -I src -test src/x64/wasm/flags.c6    # 9 test(s), 0 failure(s)
c6c -I src -test src/x64/wasm/alu.c6     # 23 test(s), 0 failure(s)
```

## 1. The state, and why it is not just a word

`%rflags` lives in memory at `%x64.state + 136`. Writing it after every
producer and reading it back for every consumer is correct but slow, so the
lazy form keeps three things in wasm locals between sync points (the SPEC §3.2
local map: `wa_ctx_spec_v1` returns exactly that layout):

| local | type | role |
|------|------|------|
| `st` | i32 | address of `%x64.state` (`rflags` at `st + 136`) |
| `t32` | i32 | flag scratch (an `i32` the emitters need on the stack) |
| `gpr` | i64 | `gpr[0..15]`, x86 encoding order, so `gpr + 0` is RAX |
| `fa` | i64 | the last arithmetic result, sign-extended to 64 bits |
| `fb` | i64 | the second operand (or the high half of a product) |
| `fw` | i64 | the flag word: the literal bits, or a code |
| `t1` | i64 | general scratch |

`fw` holds CF, PF, ZF, SF, OF (and AF/DF if a literal `popf` put them there).
CF and OF are always exact, because they cannot be derived from a value. ZF,
SF and PF *can* be derived from `fa`, so a producer only records "the word is
not literal any more" by masking `fw` with `WA_FW_CLEAR_CF_OF_LIT` (which
clears bit 5, `WA_FW_LIT`, the reserved `rflags` bit this backend keeps as the
"the modelled bits in this word came from memory" marker) and sets `fa`. A
consumer then reads ZF from `fa == 0`, SF from `fa < 0`, PF from the parity of
`fa`'s low byte — or, when bit 5 is set, from the stored bits, which is what a
`popf`/entry literal needs.

Everything the D2 lowering has to do is then:

```c
WaCtx c = {0};
wa_ctx_spec_v1(&c);            /* the SPEC §3.2 locals; movable afterwards */
wa_init(&m, &c);               /* entry: the word is dead, no producer ran */
   ... wa_alu/wa_shift/wa_muldiv per instruction ...
wa_flush(&m, &c);              /* at a call, a block boundary, pushf */
```

`wa_init`, `wa_flush` and `wa_reload` are the only sync points:

* **`wa_flush`** (SPEC §3.2 points 2 and 4): derive ZF/SF/PF into the word, mask
  off the marker and DF's reserved company, store it at `st + 136`. A call
  boundary, a block boundary, `pushf` and a cross-function read all need it.
* **`wa_reload`**: take the callee's `%st.rflags` back as a *literal* state
  (bit 5 set), so a consumer reads the callee's bits instead of deriving them
  from a stale `fa`. A call that may have changed the flags needs it.
* `wa_init` at function entry, when no producer has run yet.

## 2. The API

Constructors, all by value and cheap:

```c
WaOperand src = wa_reg(c.gpr + WA_RBX);   /* a gpr local */
WaOperand src = wa_imm(0x1000);           /* a decoded immediate */
WaCount   k   = wa_count_imm(1);          /* shl $1 */
WaCount   k   = wa_count_cl(c.gpr + WA_RCX);  /* shl %cl */
```

The operations:

```c
void!error wa_alu(WModule *m, WaCtx *c, u8 op, u32 dst, WaOperand src, u8 width);
void!error wa_shift(WModule *m, WaCtx *c, u8 op, u32 dst, u8 width, WaCount k);
void!error wa_muldiv(WModule *m, WaCtx *c, WaHelpers *h, u8 op, u32 dst,
                     u32 src, i64 aux, u8 width);
```

* `width` is the operand size in **bytes**: 1, 2, 4 or 8.
* `dst` is the *local number* of the destination GPR (`c.gpr + reg`). Writing
  a narrower width zero-extends the upper half, which is what x86 does for the
  32-bit forms and what the 8/16-bit forms require of the model.
* `wa_alu` covers the ops in `WaAluOp`: add, adc, sub, sbb, and, or, xor, cmp,
  test, inc, dec, neg, not.
* `wa_muldiv` covers `WaMulDivOp`: imul 2-operand (`dst` is also an input),
  imul 3-operand (`aux` is the immediate), mul/imul 1-operand (implicit
  RDX:RAX), div/idiv (implicit RDX:RAX), and cwd/cdq/cqo plus cbw/cwde/cdqe
  (`WaCDQ`/`WaCDQE`, where the source width is `width / 2`).
* `WaHelpers` carries the four outline functions the caller links. Leave them
  at `wa_helpers_none(&h)` and an H-class form or a division is a compile
  error naming the missing helper — never a wrong answer.

Conditions and consumers, all with the 16 standard codes (`0` O … `15` G):

```c
void!error wa_cond(m, c, cc);            /* push the predicate, i32 0/1 */
void!error wa_jcc(m, c, label, cc);      /* br_if to a block/loop label */
void!error wa_setcc(m, c, dst, cc);      /* dst = 0/1, upper bits cleared */
void!error wa_setcc_merge(m, c, dst, cc);/* only the low byte changes */
void!error wa_cmovcc(m, c, dst, src, cc);/* dst = cc ? src : dst */
```

`wa_cond`/`wa_setcc`/`wa_cmovcc` never change the state, so a compare can feed
as many consumers as the block needs.

Lower-level pieces a lowering may need directly:

```c
void!error wa_gpr_flush(m, c);      /* gpr[] -> %st, before a helper call */
void!error wa_gpr_reload(m, c);     /* %st -> gpr[], after it */
void!error wa_push_masked(m, local, width);   /* push (local & mask(width)) */
void!error wa_write_from(m, dst, from, width);/* dst = from, width-truncated */
u32 wa_trap_text(char *buf, u32 cap, u64 where, i64 reason);
```

## 3. A worked example

A block that does `addl %ebx, %eax; cmpl $1, %eax; jne L`:

```c
import x64.wasm.encode;
import x64.wasm.flags;
import x64.wasm.alu;

WaCtx c = {0};
WaHelpers h = {0};
wa_ctx_spec_v1(&c);            /* the locals; SPEC §3.2 numbers */
wa_helpers_none(&h);
wa_init(&m, &c);

/* addl %ebx, %eax */
wa_alu(&m, &c, alu.WA_ADD, c.gpr + alu.WA_RAX,
       wa_reg(c.gpr + alu.WA_RBX), 4);

/* cmpl $1, %eax: a compare writes no register */
wa_alu(&m, &c, alu.WA_CMP, c.gpr + alu.WA_RAX, wa_imm(1), 4);

/* jne L (condition code 5): the block is the caller's */
w_op_block(&m, encode.WT_VOID);
wa_jcc(&m, &c, 0, 5);
    /* ... the taken arm ... */
w_op_end(&m);

/* and at the next call or block boundary */
wa_flush(&m, &c);
```

and for `imulq` (an H-class form, because wasm has no 128-bit integer):

```c
h.mul128 = my_mul128_fn;   /* (i32 st) -> (): rdx:rax = rax * src */
wa_muldiv(&m, &c, &h, alu.WA_IMUL2, c.gpr + alu.WA_RAX,
          c.gpr + alu.WA_RBX, 0, 8);
```

## 4. Covered instructions and their exact effects

`width` is the operand size. `SMIN`/`SMAX` are the signed bounds of the width,
`mask` its all-ones value, `signbit` its MSB. "derived" means ZF/SF/PF come
from `fa` (the result) rather than from stored bits.

| family | ops | CF | OF | ZF/SF/PF | fa |
|---|---|---|---|---|---|
| add, adc | `WA_ADD/WA_ADC` | `r <u a` (adc: `r < a \|\| (r == a && b == mask && CF)`) | `((a^r)&(b^r)) < 0` | derived | `r` |
| sub, sbb, cmp | `WA_SUB/WA_SBB/WA_CMP` | `a <u b` (sbb: `a < b \|\| a - b <u CF`) | `((a^b)&(a^r)) < 0` | derived | `r` |
| and, or, xor, test | `WA_AND/WA_OR/WA_XOR/WA_TEST` | 0 | 0 | derived | `r` |
| inc | `WA_INC` | **unchanged** | `r == SMIN` | derived | `r` |
| dec | `WA_DEC` | **unchanged** | `a == SMIN` | derived | `r` |
| neg | `WA_NEG` | `a != 0` | `a == SMIN` | derived | `r` |
| not | `WA_NOT` | **unchanged** | **unchanged** | **unchanged** | **unchanged** |
| shl, shr, sar | `WA_SHL/SHR/SAR` | the last bit shifted out | count 1 only: shl `MSB(r)^CF`, shr `MSB(a)`, sar `0` | derived | `r` |
| rol, ror | `WA_ROL/ROR` | `r & 1` / `MSB(r)` | count 1 only: rol `MSB(r)^CF`, ror `MSB(r)^bit(W-2)` | **unchanged** | **unchanged** |
| imul 2/3, mul, imul 1 | `WA_IMUL2/IMUL3/MUL1/IMUL1` | CF=OF = "the high half is not just the sign extension" | same | **unchanged** | **unchanged** |
| div, idiv | `WA_DIV/IDIV` | **undefined** (state is dropped) | same | undefined | — |
| cwd/cdq/cqo | `WA_CDQ` | **unchanged** | **unchanged** | unchanged | unchanged |
| cbw/cwde/cdqe | `WA_CDQE` | **unchanged** | **unchanged** | unchanged | unchanged |

Details that are easy to get wrong and are pinned by the differential:

* **Count masking.** Shifts use `count & 0x3f` at width 8 and `count & 0x1f`
  below; rotates wrap with `count & (W-1)` *for the rotation* but still use the
  5/6-bit mask to decide whether the instruction is a no-op (`rolb $8` masks to
  8, so it rewrites CF even though the rotation is empty).
* **Count 0.** No flag changes at all, but the destination is still written (at
  width 4 that clears the upper half). Shifts and rotates guard the whole flag
  commit with `if (count != 0)`.
* **Rotates leave SF/ZF/PF alone.** They only move CF and OF, so they must not
  re-base `fa`.
* **AF is not modelled.** `src/x64/types.c6` has no AF bit and
  `flags_commit` masks with `~2246`, so `wa_alu` inherits AF from a literal
  word instead of computing it. A `lahf` on a value this unit produced will see
  a stale AF; that is a property of the tree, not of this lowering.
* **`div`/`idiv` drop the flag state.** Intel leaves every arithmetic flag
  undefined; the model keeps nothing and the differential compares only the
  quotient and the remainder.
* **Shifts and rotates beyond count 1 leave OF undefined**, so both the fixture
  and the emitter mask OF out of those records. That rule is written twice, in
  `tests/fixtures/alu.c` and in `tests/alu_emit.c6`, next to each other.

## 5. Multiply, divide and the H-class helpers

Wasm has no 128-bit integer, so the four forms whose answer does not fit one
`i64` — 64-bit `mul`, 64-bit `imul` (1-operand), 64-bit `div`, 64-bit `idiv` —
are the H-class (helper) family of the spec: the lowering

```
wa_gpr_flush -> local.get st -> call helper -> wa_gpr_reload
```

with `wf_reload` after `mul`/`imul` because the helper commits CF/OF. The
caller supplies the bodies in `WaHelpers`. Everything at 32 bits and below is
inline, including both `#DE` causes:

1. a zero divisor;
2. a quotient that does not fit the destination (for `idiv`, computed by
   comparing the quotient with its own sign extension).

The `idiv` divisor is sign-extended first: `-1` has to divide as `-1`, not as
`0xffffffff`, or the "fits" check can never fail.

## 6. Traps

Both `#DE` paths call `WaHelpers.trap` with `WA_TRAP_DIVIDE` (2) and then
`unreachable`. `wa_trap_text(buf, cap, where, reason)` formats the report the
runtime prints:

```
x64lang: guest trap at 0x<16 hex digits> reason 2 (divide error)
```

with a trailing newline (66 bytes at `where = 0`). `tests/alu.sh` runs a
trapping module through the D1 host and requires exit 132 and exactly that
text; the unit tests pin the bytes.

## 7. Errors

The modules return `T!error` with `Error`: `OK` (0), `SHAPE` (1, wrong operand
kind or a bad class), `RANGE` (2, a width or an op number out of range),
`UNSUPPORTED` (3, an H-class form whose helper is `WA_NO_HELPER`), `STATE` (4,
a state-machine misuse). The message names the missing helper or the argument.

## 8. What the tests are

`tests/alu.sh` builds `tests/fixtures/alu.c` as a static x86-64 ELF and runs
it. The program is an instruction probe: for every (operation, width, vector)
it executes exactly one x86 instruction on pseudo-random operands and writes a
64-byte record — the two inputs, the two output registers and the five flags
this tree models. `tests/alu_emit.c6` emits the same sweep as a wasm module,
lowering each of those instructions through `wa_alu`/`wa_shift`/`wa_muldiv`/
`wa_setcc`/`wa_cmovcc`/`wa_jcc`, and the D1 host executes it. The two streams
must be byte-identical: 704 records, plus two trap legs.

The 34 operations are: add, adc, sub, sbb, and, or, xor, cmp, test, inc, dec,
neg, not, shl/shr/sar/rol/ror with an immediate count and with CL, imul 2- and
3-operand, mul, imul 1-operand, div, idiv, cwd/cdq/cqo, cbw/cwde/cdqe, setcc ×16,
cmovcc ×16 and jcc ×16, each at every width the encoding has.