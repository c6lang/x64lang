#!/usr/bin/env python3
"""report.py -- final gap tables from the classified census.

Aggregates the per-(mnemonic, shape, prefix, opcode-signature) rows into one row
per instruction family, because that is what an implementer writes: the legacy
`66 0f f5` and its VEX/EVEX spellings share one SseOp and one lowering.

  python3 report.py --chrome out/chrome-classified.json --tls out/tls-classified.json
"""
import argparse
import collections
import json
import re

MAPNAME = {
    "0f": "0F", "0f38": "0F38", "0f3a": "0F3A",
}


def decode_sig(op):
    """('VEX', '0F', 'f5', {...}) -- which escape map and opcode byte."""
    if op.startswith("c5:") or op.startswith("c4:") or op.startswith("62:"):
        kind = "EVEX" if op.startswith("62:") else "VEX"
        m = re.search(r"m(\d+)", op)
        mm = int(m.group(1)) if m else 1
        mapn = {1: "0F", 2: "0F38", 3: "0F3A"}.get(mm, "?%d" % mm)
        o = re.search(r"op([0-9a-f]{2})", op)
        extra = {}
        for k in ("pp", "L", "W", "LL", "b", "z", "aaa"):
            mm2 = re.search(r":%s(\d+)" % k, op)
            if mm2:
                extra[k] = int(mm2.group(1))
        return kind, mapn, (o.group(1) if o else "?"), extra
    if op.startswith("0f38"):
        return "SSE", "0F38", op[4:], {}
    if op.startswith("0f3a"):
        return "SSE", "0F3A", op[4:], {}
    if op.startswith("0f"):
        return "SSE", "0F", op[2:], {}
    return "BASE", "-", op, {}


def enc_bytes(op, pfx):
    """A human-readable spelling of the encoding, from the bytes themselves."""
    kind, mapn, o, ex = decode_sig(op)
    if kind == "BASE":
        return (pfx + " " + op).strip()
    pre = {"SSE": "", "VEX": "VEX", "EVEX": "EVEX"}[kind]
    if kind == "SSE":
        pp = {"66": "66 ", "f2": "f2 ", "f3": "f3 "}.get(pfx, "")
        return ("%s 0f%s %s" % (pp, "" if mapn == "0F" else " " + mapn[2:], o)).strip()
    pp = {0: "none", 1: "128/66", 2: "F3", 3: "F2"}
    bits = "pp=%s" % ({0: "none", 1: "66", 2: "f3", 3: "f2"}.get(ex.get("pp", 0), "?"))
    if "L" in ex and kind == "VEX":
        bits += ",L=%d" % ex["L"]
    if "W" in ex and kind == "VEX":
        bits += ",W=%d" % ex["W"]
    if kind == "EVEX":
        bits += ",LL=%d,b=%d,aaa=%d" % (ex.get("LL", 0), ex.get("b", 0), ex.get("aaa", 0))
    return "%s.%s.%s %s" % (pre, mapn, bits, o)


def base_rows(keys):
    """One entry per (objdump mnemonic, escape map + opcode byte)."""
    agg = {}
    for r in keys:
        if r["status"] == "supported":
            continue
        kind, mapn, o, ex = decode_sig(r["op"])
        fam = (r["mnem"], mapn if kind != "BASE" else "base", o)
        e = agg.setdefault(fam, {"n": 0, "labels": collections.Counter(),
                                 "rows": [], "kinds": collections.Counter()})
        e["n"] += r["n"]
        e["labels"].update(r["by_label"])
        e["rows"].append(r)
        e["kinds"][kind] += r["n"]
    return agg


def libs_top(labels, n=3):
    return ", ".join("%s(%d)" % (l.split("@")[0], c)
                     for l, c in labels.most_common(n))


def curve(entries, total, marks=(1, 2, 3, 5, 8, 10, 15, 20, 30, 50, 100, 200, 300)):
    rows = sorted(entries, key=lambda e: -e["n"])
    gap_total = sum(e["n"] for e in rows)
    print("| 补齐前 k 条 | 剩余未支持指令 | 未支持占比 | 解码器可吃下的 .text 指令 |")
    print("|---|---|---|---|")
    for k in marks:
        if k > len(rows):
            break
        cum = sum(e["n"] for e in rows[:k])
        print("| %d | %s | %.4f%% | **%.4f%%** |" %
              (k, f"{gap_total - cum:,}", 100.0 * (gap_total - cum) / total,
               100.0 * (total - gap_total + cum) / total))
    print("| all %d | 0 | 0.0000%% | **%.4f%%** |" %
          (len(rows), 100.0 * (total - gap_total + gap_total) / total))
    return rows


TOTAL = [0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--chrome", required=True)
    ap.add_argument("--tls", required=True)
    ap.add_argument("--top", type=int, default=30)
    args = ap.parse_args()

    ch = json.load(open(args.chrome))["keys"]
    tl = json.load(open(args.tls))["keys"]
    for name, keys in (("CHROME", ch), ("TLS", tl)):
        total = sum(r["n"] for r in keys)
        globals()['TOTAL'][0] = total
        agg = base_rows(keys)
        gapn = sum(e["n"] for e in agg.values())
        print("\n" + "=" * 78)
        print("=== %s chain: %s instructions, %s gap (%.4f%%), %d families ===" %
              (name, f"{total:,}", f"{gapn:,}", 100.0 * gapn / total, len(agg)))
        print("encoding map split:",
              dict(collections.Counter(
                  decode_sig(r["op"])[0] for r in keys if r["status"] != "supported")))
        rows = sorted(agg.items(), key=lambda kv: -kv[1]["n"])
        print("\n| # | objdump 助记符 | 编码 | 次数 | 占比 | 累计 | 主要库 | x64lang 当前行为 |")
        print("|---|---|---|---|---|---|---|---|")
        cum = 0
        for i, ((mn, mapn, o), e) in enumerate(rows[:args.top], 1):
            cum += e["n"]
            big = max(e["rows"], key=lambda r: r["n"])
            kinds = "/".join(sorted(e["kinds"]))
            print("| %d | `%s` | `%s` [%s] | %s | %.4f%% | %.4f%% | %s | %s |" %
                  (i, mn, enc_bytes(big["rows"][0]["op"], big["rows"][0]["pfx"])
                   if False else "%s %s%s" % (mapn, o, "" if mapn == "base" else ""),
                   kinds, f"{e['n']:,}", 100.0 * e["n"] / total, 100.0 * cum / total,
                   libs_top(e["labels"]), big["msg"][:64]))
        print("\n--- cumulative curve (%s) ---" % name)
        curve([v for _, v in rows], total)
        # the tail: how much is left beyond the top 30
        tail = sum(e["n"] for _, e in rows[args.top:])
        print("beyond top %d: %s instructions in %d families (%.4f%% of total)" %
              (args.top, f"{tail:,}", len(rows) - args.top, 100.0 * tail / total))

    # ---- explicit pushf/popf + VEX accounting for TLS ----------------------
    print("\n=== TLS: pushf/popf 与 VEX/EVEX 的精确账目 ===")
    total = sum(r["n"] for r in tl)
    for pat, label in ((("9c", "9d"), "pushf/popf (0x9c/0x9d)"),):
        sel = [r for r in tl if r["op"] in pat]
        print("%s: %d 条, %s insns, %.4f%%" %
              (label, len(sel), sum(r["n"] for r in sel),
               100.0 * sum(r["n"] for r in sel) / total))
        for r in sel:
            print("   ", r["mnem"], r["op"], r["n"], r["status"],
                  sorted(r["by_label"].items(), key=lambda x: -x[1])[:5])
    vex = [r for r in tl if decode_sig(r["op"])[0] in ("VEX", "EVEX")
           and r["status"] != "supported"]
    print("VEX/EVEX gaps: %d insns (%.4f%%), families=%d" %
          (sum(r["n"] for r in vex), 100.0 * sum(r["n"] for r in vex) / total,
           len({(r["mnem"]) for r in vex})))
    vsum = collections.Counter()
    for r in vex:
        vsum[r["mnem"]] += r["n"]
    print("   top:", vsum.most_common(20))
    onebyte = [r for r in tl if decode_sig(r["op"])[0] == "BASE"
               and r["status"] != "supported"]
    print("one-byte-map gaps: %s insns" % sum(r["n"] for r in onebyte))
    for r in sorted(onebyte, key=lambda r: -r["n"])[:12]:
        print("   %-14s op=%-4s n=%-6d %s | %s" %
              (r["mnem"], r["op"], r["n"], libs_top(r["by_label"], 2), r["msg"][:52]))


if __name__ == "__main__":
    main()
