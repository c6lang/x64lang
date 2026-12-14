#!/usr/bin/env python3
"""classify.py -- join the objdump census with the real x64.decode oracle.

Reads one or more merged.jsonl census files, deduplicates every raw encoding
sample, runs them through bin/decprobe (the decoder compiled from 4b85f15), and
writes a per-key verdict table:

  supported | gap | mixed  +  the decoder's own refusal message  +  counts per label

The verdict is always the decoder's answer for the bytes objdump actually
printed, never an opcode table read from memory.
"""
import argparse
import collections
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = os.path.join(HERE, "bin", "decprobe")


def load(paths, max_samples):
    keys = {}
    for p in paths:
        with open(p) as fh:
            for line in fh:
                r = json.loads(line)
                if r.get("kind", "insn") != "insn":
                    continue          # objdump could not disassemble: not an insn
                k = (r["mnem"], r["shape"], r["pfx"], r.get("op", ""))
                e = keys.get(k)
                if e is None:
                    e = keys[k] = {"n": 0, "by_label": collections.Counter(),
                                   "samples": [], "ev": r["ev"]}
                e["n"] += r["n"]
                e["by_label"][r["label"]] += r["n"]
                if len(e["samples"]) < max_samples:
                    for s in r["samples"]:
                        if s not in e["samples"]:
                            e["samples"].append(s)
                            if len(e["samples"]) >= max_samples:
                                break
    return keys


def oracle(bytes_list):
    """Return {encoding: (status, detail)} using the real decoder."""
    uniq = sorted(set(bytes_list))
    out = {}
    B = 200000
    for i in range(0, len(uniq), B):
        chunk = uniq[i:i + B]
        p = subprocess.run([ORACLE], input="\n".join(chunk) + "\n",
                           capture_output=True, text=True)
        lines = p.stdout.splitlines()
        if len(lines) != len(chunk):
            sys.stderr.write("oracle: %d answers for %d inputs\n" % (len(lines), len(chunk)))
        for b, o in zip(chunk, lines):
            if o.startswith("OK"):
                f = o.split()
                out[b] = ("OK", "len=%s mnem=%s sse=%s x87=%s" % (f[1], f[2], f[3], f[4]))
            else:
                out[b] = ("ERR", o[4:].strip() if o.startswith("ERR") else o)
        sys.stderr.write("oracle: %d/%d\r" % (min(i + B, len(uniq)), len(uniq)))
    sys.stderr.write("\n")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("census", nargs="+")
    ap.add_argument("--out", default="out/classified.json")
    ap.add_argument("--names", default="out/names.json")
    ap.add_argument("--max-samples", type=int, default=96)
    args = ap.parse_args()

    keys = load(args.census, args.max_samples)
    sys.stderr.write("classify: %d keys, %d encodings to probe\n" %
                     (len(keys), sum(len(k["samples"]) for k in keys.values())))
    allb = []
    for k in keys.values():
        allb.extend(k["samples"])
    verd = oracle(allb)

    res = []
    nstats = collections.Counter()
    for (mnem, shape, pfx, op), e in keys.items():
        vs = [verd.get(s, ("MISS", "?")) for s in e["samples"]]
        nok = sum(1 for s, _ in vs if s == "OK")
        nn = sum(1 for s, _ in vs if s == "MISS")
        msgs = collections.Counter(d for s, d in vs if s == "ERR")
        lens = collections.Counter(d.split()[0] for s, d in vs if s == "OK")
        status = ("supported" if nok == len(vs) and vs else
                  "gap" if nok == 0 else "mixed")
        nstats[status] += 1
        res.append({"mnem": mnem, "shape": shape, "pfx": pfx, "op": op, "n": e["n"],
                    "by_label": dict(e["by_label"]), "status": status,
                    "nok": nok, "nsamp": len(vs), "miss": nn,
                    "msg": msgs.most_common(1)[0][0] if msgs else "",
                    "msg_n": msgs.most_common(1)[0][1] if msgs else 0,
                    "ok_len": lens.most_common(1)[0][0] if lens else "",
                    "samples": e["samples"][:6], "ev": e["ev"]})
    res.sort(key=lambda r: -r["n"])
    json.dump({"keys": res, "stats": dict(nstats)}, open(args.out, "w"))
    sys.stderr.write("classify: %s\n" % dict(nstats))
    tot = sum(r["n"] for r in res)
    sup = sum(r["n"] for r in res if r["status"] == "supported")
    mix = sum(r["n"] for r in res if r["status"] == "mixed")
    sys.stderr.write("classify: insns=%d supported=%.4f%% mixed=%.4f%% gap=%.4f%%\n" %
                     (tot, 100.0 * sup / tot, 100.0 * mix / tot,
                      100.0 * (tot - sup - mix) / tot))


if __name__ == "__main__":
    main()
