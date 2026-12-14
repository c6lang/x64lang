# x64 instruction-gap census

Answers one question, repeatedly: **which x86-64 encodings occur in a real ELF
corpus, and does the x64lang decoder at this commit accept them?**

Nothing here is an opcode table copied from a manual. The "supported set" comes
out of the decoder itself, and the "what actually occurs" comes out of
`objdump -d` on real binaries. Both sides are machine-generated.

## Files

| file | role |
|---|---|
| `oracle.c6` | harness around `x64.decode`: hex bytes on stdin, one `OK`/`ERR` verdict per line |
| `census.py` | streaming objdump histogram — key = (mnemonic, operand-shape, prefix, opcode-signature) |
| `run_census.py` | finds executable sections, slices them 16-byte-aligned, runs objdump+census in parallel, merges |
| `classify.py` | feeds every distinct raw encoding sample to the oracle, tags each census key `supported` / `gap` / `mixed` |
| `enumerate_space.py` | walks the whole opcode space (1-byte, `0f`, `0f38`, `0f3a` x prefix groups x ModRM forms, plus a VEX sweep) through the oracle and emits the **accepted** rows only: one JSON line per (map, prefix, opcode) with the resolved `Mnem`/`SseOp` ids and names — that is the machine-readable supported set |
| `report.py` | the ranked gap tables + cumulative coverage curve |

## Prereqs

```sh
X64LANG=/path/to/x64lang            # must contain src/x64/decode*.c6
C6C=/path/to/superc/c6c/build/c6c   # the c6 compiler
REPO=/path/to/this/repo
cd $REPO/scripts/x64-census
```

## 1. Build the decode oracle

```sh
mkdir -p bin
$C6C -I $X64LANG/src -o bin/decprobe oracle.c6 \
     $X64LANG/src/x64/types.c6 $X64LANG/src/x64/diag.c6 $X64LANG/src/x64/decode.c6
printf '9c\n9d\nc4 e2 7d dc c1\n0f 01 ee\n66 0f f5 c0\n' | ./bin/decprobe
# ERR unsupported opcode ... [9c]                    <- pushf is a gap, per the decoder
# ERR unsupported opcode ... [9d]                    <- popf likewise
# ERR VEX unknown-vex-0f38: is not in the lifted VEX subset ... [c4 e2 7d dc]   <- vaesenc
# OK 3 132 ...                                       <- 0f 01 ee = rdpkru, supported
# ERR unsupported two-byte opcode 0x0f f5 ...        <- pmaddwd
```

Each `OK` line is `OK <len> <mnem> <sse_op> <x87_op> <vlen> <vex> <locked> <rep>
<seg> <addr32>`, with the numbers resolved against the enums in
`src/x64/decode.c6`. Every verdict line is the decoder's own error string. That
is the point: when a later commit adds an instruction, this binary changes its
answer and the whole census follows, with no table to keep in sync.

## 2. Census + classify one chain

```sh
# ELF list, one path per line:
ldd /usr/lib/chromium/chromium | awk '/=> \//{print $3}' > /tmp/chrome-chain.txt
echo /usr/lib/chromium/chromium >> /tmp/chrome-chain.txt

python3 run_census.py --list /tmp/chrome-chain.txt --outdir out/chrome \
                      --jobs 16 --chunk-mb 12
python3 classify.py  out/chrome/merged.jsonl --out out/chrome-classified.json \
                      --probe ./bin/decprobe
python3 report.py    --chrome out/chrome-classified.json --tls out/tls-classified.json
```

## 3. Re-run after touching the decoder

Only steps 1 and 2's classify/report are cheap; the objdump pass is the slow one
and its output is commit-independent, so keep `out/*/part-*.jsonl`:

```sh
$C6C -I $X64LANG/src -o bin/decprobe oracle.c6 \
     $X64LANG/src/x64/types.c6 $X64LANG/src/x64/diag.c6 $X64LANG/src/x64/decode.c6
python3 classify.py out/chrome/merged.jsonl --out out/chrome-classified.json --probe ./bin/decprobe
python3 report.py --chrome out/chrome-classified.json --tls out/tls-classified.json
```

~2 min for the Chrome chain, versus ~25 min for the full objdump pass.

## What the numbers mean (and two traps)

* **Denominator** = instructions objdump disassembled out of executable sections
  by linear sweep. `classify.py` reports `insns`, `supported`, `gap`.
* **`kind: "undis"`** rows — objdump's own `.byte 0x83` / `(bad)` / bare
  `rex.W` lines — are excluded from the denominator. They are data the
  disassembler gave up on, not encodings the decoder rejected.
* **Linear sweep misreads data as code.** Chromium has only ~4.6k CFI FDEs for a
  231 MB `.text`, so there is no function-boundary oracle here; the census is
  deliberately "everything objdump would emit", which matches how a decoder that
  walks bytes sees the section. Treat small per-library counts in the tail of the
  table with suspicion (an 8-byte `cli`/`sti` cluster inside a jump table is data).
* A census key is **(mnemonic, operand-shape, prefix-signature, opcode-signature)**,
  not just a mnemonic: `66 0f d9` (psubusw) and the x87 `0f d9` block share an
  opcode byte, and `lock` / `data16` / stray `rex` prefixes are folded into the
  signature so they do not split families.
