#!/usr/bin/env python3
"""enumerate_space.py -- ask the real 4b85f15 decoder what it accepts.

Runs bin/decprobe (the x64.decode module compiled from the 4b85f15 snapshot) over
the whole one-byte / 0f / 0f38 / 0f3a opcode maps crossed with the interesting
legacy/REX prefix combinations and all 64 ModRM classes, plus a coarse sweep of
the VEX/EVEX space.  Output is the support table itself, so the gap list never
has to rely on anyone's memory of an opcode map.

  python3 enumerate_space.py --names out/names.json --legacy out/legacy.jsonl \
          --vex out/vex.jsonl
"""
import argparse
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "src", "x64", "decode.c6")
ORACLE = os.path.join(HERE, "bin", "decprobe")

# (label, bytes) prefix runs worth trying: mandatory-prefix families, REX.W/B,
# address size and lock.  Order matters for nothing here: x64lang consumes the
# whole run.
PREFIXES = ["", "66", "f2", "f3", "48", "67", "f0", "4c",
            "66 48", "f2 48", "f3 48", "66 4c", "f3 67", "48 f0", "66 f0"]

FILLER = " 11 22 33 44 55 66 77 88 99 aa bb cc"


def parse_enums():
    """id -> name and id -> doc-comment, straight from decode.c6."""
    txt = open(SRC, encoding="utf-8").read()
    names, docs, lines = {}, {}, {}
    for enum, tag in (("Mnem", "M_"), ("SseOp", "SS_"), ("X87Op", "X87_")):
        m = re.search(r"enum %s \{(.*?)\n\};" % enum, txt, re.S)
        if not m:
            continue
        body = m.group(1)
        base = txt[:m.start()].count("\n") + 1
        off = 0
        for ln in body.split("\n"):
            off += 1
            mm = re.match(r"\s*([A-Z0-9_]+)\s*=\s*(\d+)\s*,?\s*(?:/\*(.*?)\*/)?", ln)
            if mm and mm.group(1).startswith(tag):
                ident, val, cmt = mm.group(1), int(mm.group(2)), mm.group(3) or ""
                names.setdefault(enum, {})[val] = ident
                docs.setdefault(enum, {})[ident] = cmt.strip()
                lines.setdefault(enum, {})[ident] = "%s:%d" % ("src/x64/decode.c6",
                                                               base + off)
    return names, docs, lines


def legacy_cases():
    maps = {"1byte": [], "0f": [], "0f38": [], "0f3a": []}
    for op in range(256):
        maps["1byte"].append("%02x" % op)
        maps["0f"].append("0f %02x" % op)
        maps["0f38"].append("0f 38 %02x" % op)
        maps["0f3a"].append("0f 3a %02x" % op)
    for fam, ops in maps.items():
        for pfx in PREFIXES:
            for op in ops:
                for mod in range(4):
                    for reg in range(8):
                        for rm in range(8):
                            yield (fam, pfx, op, mod, reg, rm)


def vex_cases():
    """Coarse VEX/EVEX sweep: one row per (prefix-bytes, map, opcode)."""
    for pfx in ("c5", "c4"):
        for pp in (0x00, 0x01, 0x02, 0x03):        # none / 66 / f3 / f2
            for L in (0, 1):
                for W in (0, 1):
                    for mapsel in (1, 2, 3):        # 0f / 0f38 / 0f3a
                        for op in range(256):
                            if pfx == "c5" and (W or mapsel != 1):
                                continue            # 2-byte VEX: W=0, map=0f only
                            yield (pfx, pp, L, W, mapsel, op)


def run_oracle(lines):
    p = subprocess.run([ORACLE], input="\n".join(lines) + "\n",
                       capture_output=True, text=True)
    return p.stdout.splitlines()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--names", default="out/names.json")
    ap.add_argument("--legacy", default="out/legacy.jsonl")
    ap.add_argument("--vex", default="out/vex.jsonl")
    ap.add_argument("--no-vex", action="store_true")
    args = ap.parse_args()

    names, docs, lines = parse_enums()
    json.dump({"names": {k: {str(i): n for i, n in v.items()} for k, v in names.items()},
               "docs": docs, "src": lines},
              open(args.names, "w"), indent=1, sort_keys=True)
    sys.stderr.write("names: Mnem=%d SseOp=%d X87Op=%d\n" %
                     (len(names.get("Mnem", {})), len(names.get("SseOp", {})),
                      len(names.get("X87Op", {}))))

    # ---- legacy maps: collapse to one row per (pfx, opcode) ----------------
    accepted = {}
    batch, meta = [], []
    nmod = {}

    def flush():
        if not batch:
            return
        outs = run_oracle(batch)
        for m, o in zip(meta, outs):
            key, kind = m
            if o.startswith("OK"):
                f = o.split()
                acc = (key, int(f[2]), int(f[3]) if len(f) > 3 else 0,
                       int(f[4]) if len(f) > 4 else 0)
                accepted.setdefault(key, []).append((kind, acc[1], acc[2], acc[3]))
        batch.clear()
        meta.clear()

    total = 0
    with open(args.legacy, "w") as fh:
        for fam, pfx, op, mod, reg, rm in legacy_cases():
            modrm = (mod << 6) | (reg << 3) | rm
            b = (pfx + " " if pfx else "") + op + " %02x" % modrm
            if rm == 4:
                b += " 24"                      # SIB: no base, no index
            if rm == 5 and mod != 3:
                b += " 00 00 00 00"             # disp32
            b += FILLER
            key = (fam, pfx, op)
            meta.append((key, (mod, reg, rm)))
            batch.append(b)
            total += 1
            if len(batch) >= 20000:
                flush()
        flush()
    with open(args.legacy, "w") as fh:
      for key, rows in sorted(accepted.items()):
        mnems = sorted({r[1] for r in rows})
        fh.write(json.dumps({"fam": key[0], "pfx": key[1], "op": key[2],
                             "n_modrm": len(rows), "mnems": mnems,
                             "sse_ops": sorted({r[2] for r in rows if r[1] == 75}),
                             "x87_ops": sorted({r[3] for r in rows if r[1] == 91}),
                             "names": [names["Mnem"].get(x, str(x)) for x in mnems]}) + "\n")
    sys.stderr.write("legacy: %d cases, %d accepted (pfx,opcode) rows -> %s\n" %
                     (total, len(accepted), args.legacy))

    # ---- VEX space ---------------------------------------------------------
    if not args.no_vex:
        rows = []
        batch, meta = [], []

        def flush_vex():
            outs = run_oracle(batch)
            for m, o in zip(meta, outs):
                if o.startswith("OK"):
                    f = o.split()
                    rows.append((m, int(f[2]), int(f[3])))
            batch.clear()
            meta.clear()

        for pfx, pp, L, W, mapsel, op in vex_cases():
            if pfx == "c5":
                b = "c5 %02x %02x c0" % ((1 << 7) | (pp << 1) | (L << 2), op)
            else:
                b = "c4 %02x %02x %02x c0" % (0xE0 | (W << 7) | (mapsel << 5) | pp,
                                              (1 << 7) | (L << 2), op)
            b += FILLER
            meta.append((pfx, pp, L, W, mapsel, op))
            batch.append(b)
            if len(batch) >= 20000:
                flush_vex()
        flush_vex()
        with open(args.vex, "w") as fh:
            for m, mnem, sse in rows:
                fh.write(json.dumps({"pfx": m[0], "pp": m[1], "L": m[2], "W": m[3],
                                     "map": m[4], "op": "0x%02x" % m[5],
                                     "mnem": names["Mnem"].get(mnem, str(mnem)),
                                     "mnem_id": mnem,
                                     "sse_op": names["SseOp"].get(sse, str(sse))}) + "\n")
        sys.stderr.write("vex: %d accepted rows -> %s\n" % (len(rows), args.vex))


if __name__ == "__main__":
    main()
