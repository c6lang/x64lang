#!/usr/bin/env python3
"""run_census.py -- parallel instruction census over the executable sections of a
list of ELF files.

  python3 run_census.py --list files.txt --outdir out/all --jobs 20 --chunk-mb 12

For every file it enumerates the SHF_EXECINSTR sections (readelf -SW), cuts each
section into --chunk-mb pieces aligned to 16 bytes, runs

  objdump -d --start-address=.. --stop-address=.. FILE | census.py --out part

concurrently, then merges the parts per file into out/all/<label>.jsonl and a
combined out/all/merged.jsonl (counts summed, samples unioned).

Chunk boundaries can mis-sequence a handful of instructions (a chunk starts
mid-instruction); at 12 MB per chunk that is ~15 lines out of ~4.5 M, which is
why the merged output also records a global `bad`/`cont` tally.
"""
import argparse
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
CENSUS = os.path.join(HERE, "census.py")


def exec_sections(path):
    out = subprocess.run(["readelf", "-SW", path], capture_output=True,
                         text=True).stdout
    secs = []
    for line in out.splitlines():
        j = line.find("]")
        if j < 0 or not line.lstrip().startswith("["):
            continue
        toks = line[j + 1:].split()
        # the Address column is the only bare 16-hex-digit field
        i = next((k for k, t in enumerate(toks)
                  if len(t) == 16 and all(c in "0123456789abcdef" for c in t)), None)
        if i is None or i + 4 >= len(toks) + 1:
            continue
        name = toks[0] if i >= 2 else "?"
        flg = toks[i + 4]
        try:
            addr = int(toks[i], 16)
            size = int(toks[i + 2], 16)
        except ValueError:
            continue
        if not name.startswith(".") or "X" not in flg or size == 0:
            continue
        secs.append((name, addr, size))
    return secs


def label_of(path):
    return os.path.basename(path).replace("/", "_")


def jobs_for(path, chunk):
    lab = label_of(path)
    js = []
    for name, addr, size in exec_sections(path):
        if size == 0:
            continue
        step = max(chunk, 4096)
        a = addr
        end = addr + size
        while a < end:
            stop = min(a + step, end)
            js.append((path, lab, name, a, stop))
            a = (stop + 15) // 16 * 16
    return js


def run_job(job, outdir, idx):
    path, lab, sec, a, stop = job
    out = os.path.join(outdir, "part-%05d.jsonl" % idx)
    err = os.path.join(outdir, "part-%05d.log" % idx)
    with open(out, "wb") as fo, open(err, "wb") as fe:
        p1 = subprocess.Popen(
            ["objdump", "-d", "--start-address=0x%x" % a,
             "--stop-address=0x%x" % stop, path],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        p2 = subprocess.Popen(
            [sys.executable, CENSUS, "--out", out, "--label", "%s%s" % (lab, "@" + sec)],
            stdin=p1.stdout, stderr=fe)
        p1.stdout.close()
        p2.wait()
        p1.wait()
    return out


def merge(paths, out, keep_samples=96):
    table = {}
    for p in paths:
        if not os.path.exists(p):
            continue
        with open(p) as fh:
            for line in fh:
                r = json.loads(line)
                k = (r["label"], r["mnem"], r["shape"], r["pfx"],
                     r.get("op", ""), r.get("kind", "insn"))
                e = table.get(k)
                if e is None:
                    table[k] = [r["n"], r["samples"][:keep_samples], r["ev"]]
                else:
                    e[0] += r["n"]
                    if len(e[1]) < keep_samples:
                        for s in r["samples"]:
                            if s not in e[1]:
                                e[1].append(s)
                                if len(e[1]) >= keep_samples:
                                    break
    with open(out, "w") as fh:
        for (lab, m, s, p, o, kind), e in table.items():
            fh.write(json.dumps({"label": lab, "mnem": m, "shape": s, "pfx": p,
                                 "op": o, "kind": kind, "n": e[0],
                                 "samples": e[1], "ev": e[2]}) + "\n")
    return len(table)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", required=True, help="file with one ELF path per line")
    ap.add_argument("--outdir", default="out/all")
    ap.add_argument("--jobs", type=int, default=20)
    ap.add_argument("--chunk-mb", type=int, default=12)
    ap.add_argument("--limit", type=int, default=0, help="debug: first N jobs only")
    args = ap.parse_args()

    chunk = args.chunk_mb * 1024 * 1024
    os.makedirs(args.outdir, exist_ok=True)
    files = [l.strip() for l in open(args.list) if l.strip() and not l.startswith("#")]
    jobs = []
    for f in files:
        jobs.extend(jobs_for(f, chunk))
    if args.limit:
        jobs = jobs[:args.limit]
    sys.stderr.write("run_census: %d files, %d chunk-jobs, %d jobs\n" %
                     (len(files), len(jobs), args.jobs))
    paths = []
    counter = iter(range(len(jobs)))

    def worker(job):
        return run_job(job, args.outdir, next(counter))

    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        for out in ex.map(worker, jobs):
            paths.append(out)
    per = {}
    for p in paths:
        with open(p) as fh:
            first = fh.readline()
        if first:
            per.setdefault(json.loads(first)["label"], []).append(p)
    for lab, ps in sorted(per.items()):
        out = os.path.join(args.outdir, "census-%s.jsonl" % lab.replace("/", "_").replace("@", "__"))
        n = merge(ps, out)
        sys.stderr.write("  merged %-46s keys=%d -> %s\n" % (lab, n, os.path.basename(out)))
    n = merge(paths, os.path.join(args.outdir, "merged.jsonl"))
    sys.stderr.write("run_census: merged.jsonl keys=%d\n" % n)


if __name__ == "__main__":
    main()
