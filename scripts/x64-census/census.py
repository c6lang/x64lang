#!/usr/bin/env python3
"""census.py -- streaming objdump -d histogram for the x64lang instruction gap census.

Reads `objdump -d` output on stdin, writes one JSON object per canonical key to
--out.  A key is (mnemonic, operand-shape, leading-prefix-signature); the raw
byte strings are kept as samples (deduped, capped) so the oracle can be asked
about the *actual* encodings later, and the first objdump line seen per key is
kept as citable evidence.

Nothing is decoded here: the ground truth for "what instruction is this" is
objdump's own mnemonic, and the ground truth for "does x64lang accept it" is
bin/decprobe (the real 4b85f15 decoder), run by classify.py.
"""
import argparse
import json
import sys

PREFIX_BYTES = {0x66, 0x67, 0x26, 0x2E, 0x36, 0x3E, 0xF0, 0xF2, 0xF3}
REX_LO, REX_HI = 0x40, 0x4F

# objdump renders bytes it cannot decode as ".byte 0x83" / "(bad)" / a bare
# "rex.W" or "data16". Those are not instructions -- they are data, padding, or
# a chunk boundary -- so they must never enter the coverage denominator.
PSEUDO_TOK = {b"data16", b"data32", b"cs", b"ss", b"ds", b"es", b"notrack",
              b"bnd", b"bndkn", b"bndck"}
LOCK_TOK = {b"lock", b"xacquire", b"xrelease"}
UNDIS = {"(bad)", ".byte", ".word", ".long", ".quad", ".short"}

R64 = {"rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rbp", "rsp", "rip",
       "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"}
R32 = {"eax", "ebx", "ecx", "edx", "esi", "edi", "ebp", "esp",
       "r8d", "r9d", "r10d", "r11d", "r12d", "r13d", "r14d", "r15d"}
R16 = {"ax", "bx", "cx", "dx", "si", "di", "bp", "sp", "ip",
       "r8w", "r9w", "r10w", "r11w", "r12w", "r13w", "r14w", "r15w"}
R8 = {"al", "cl", "dl", "bl", "ah", "ch", "dh", "bh", "spl", "bpl",
      "sil", "dil", "r8b", "r9b", "r10b", "r11b", "r12b", "r13b",
      "r14b", "r15b"}


def reg_class(name):
    if name in R64:
        return "r64"
    if name in R32:
        return "r32"
    if name in R16:
        return "r16"
    if name in R8:
        return "r8"
    if name.startswith("xmm"):
        return "xmm"
    if name.startswith("ymm"):
        return "ymm"
    if name.startswith("zmm"):
        return "zmm"
    if name.startswith("mm"):
        return "mm"
    if name.startswith("st"):
        return "st"
    if name.startswith("cr"):
        return "cr"
    if name.startswith("dr"):
        return "dr"
    if name.startswith("k") and name[1:].isdigit():
        return "k"
    if name in ("fs", "gs", "es", "ds", "cs", "ss"):
        return "seg"
    return "reg?"


def mem_class(op):
    """Classify a memory operand: parenthesised part decides."""
    seg = ""
    if op[:3] in (b"%fs", b"%gs", b"%es", b"%ds", b"%cs", b"%ss"):
        i = op.find(b":")
        seg = ":" + op[1:i].decode()
        op = op[i + 1:]
    inner = op[op.find(b"(") + 1: op.rfind(b")")]
    if b"%rip" in inner or b"%eip" in inner:
        return "rip" + seg
    parts = [p for p in inner.split(b",") if p]
    n = len(parts)
    if n == 1:
        return "m1" + seg
    if n == 2:
        return "m2" + seg
    return "m3" + seg


def split_operands(text):
    """Split at top-level commas only: (%rax,%rbx,4) keeps its commas."""
    out, depth, cur = [], 0, []
    for ch in text:
        if ch == 0x28:  # '('
            depth += 1
            cur.append(ch)
        elif ch == 0x29:  # ')'
            depth -= 1
            cur.append(ch)
        elif ch == 0x2c and depth == 0:  # ','
            out.append(bytes(cur))
            cur = []
        else:
            cur.append(ch)
    if cur:
        out.append(bytes(cur))
    return out


def shape_of(opstr):
    if not opstr:
        return "-"
    cls = []
    for op in split_operands(opstr):
        op = op.strip()
        if not op:
            continue
        if op[:1] == b"$":
            cls.append("imm")
        elif b"(" in op:
            cls.append(mem_class(op))
        elif op[:1] == b"%":
            n = op[1:].decode("ascii", "replace")
            # %fs:0x28 / %gs:0x10 is a memory operand with no parentheses --
            # the TLS accesses every guest binary makes. Classing it as a
            # register would hide it behind an unrelated key.
            if ":" in n:
                seg, rest = n.split(":", 1)
                c2 = "mabs_" + seg
                c2 += "(imm)" if (rest.startswith("0x") or rest.isdigit()) else "(reg)"
                cls.append(c2)
                continue
            cls.append(reg_class(n.split("(")[0]))
        else:
            cls.append("rel")  # branch target / bare absolute number
    return ",".join(cls)


def prefix_sig(bs):
    """Leading legacy-prefix / REX run, sorted unique, as a hex string."""
    seen = set()
    i = 0
    while i < len(bs):
        b = bs[i]
        if b in PREFIX_BYTES or REX_LO <= b <= REX_HI:
            seen.add(b)
            i += 1
        else:
            break
    return "".join("%02x" % x for x in sorted(seen))


def opcode_sig(bs):
    """The opcode identity of an encoding, read off the bytes -- never guessed.

    Legacy maps:  the one-byte opcode, or 0f / 0f 38 / 0f 3a + opcode byte.
    VEX/EVEX:     the prefix byte plus the header bits the decoder dispatches on
                  (map, pp, W, L) plus the opcode byte.  Those four bits are what
                  separate `vpbroadcastw xmm` from `vpbroadcastw ymm` and VEX
                  from EVEX, i.e. exactly the distinctions that decide whether
                  x64lang accepts the form.
    Everything after the opcode (ModRM, SIB, disp, imm) is left out: the
    (mnemonic, shape) part of the key already names the operand form, so adding
    ModRM bytes would only split one instruction into many rows.
    """
    i = 0
    n = len(bs)
    while i < n and (bs[i] in PREFIX_BYTES or REX_LO <= bs[i] <= REX_HI):
        i += 1
    if i >= n:
        return "none"
    b = bs[i]
    if b == 0x0F:
        if i + 1 < n and bs[i + 1] in (0x38, 0x3A):
            return "0f%02x%02x" % (bs[i + 1], bs[i + 2]) if i + 2 < n else "0f%02x?" % bs[i + 1]
        return "0f%02x" % bs[i + 1] if i + 1 < n else "0f?"
    if b in (0xC4, 0xC5):                      # VEX
        if b == 0xC5:                          # 2-byte: R vvvv L pp
            if i + 2 >= n:
                return "c5?"
            return "c5:m1:pp%d:L%d:op%02x" % (bs[i + 1] & 3, (bs[i + 1] >> 2) & 1, bs[i + 2])
        if i + 3 >= n:                         # 3-byte: RXB 111 mmm / W vvvv L pp
            return "c4?"
        return "c4:m%d:pp%d:W%d:L%d:op%02x" % (bs[i + 1] & 7, bs[i + 2] & 3,
                                               (bs[i + 2] >> 7) & 1,
                                               (bs[i + 2] >> 2) & 1, bs[i + 3])
    if b == 0x62:                              # EVEX, fields per decode/vex.c6:406-430
        if i + 4 >= n:
            return "62?"
        p0, p1, p2 = bs[i + 1], bs[i + 2], bs[i + 3]
        return "62:m%d:pp%d:W%d:LL%d:b%d:z%d:aaa%d:op%02x" % (
            p0 & 3, p1 & 3, (p1 >> 7) & 1, (p2 >> 5) & 3, (p2 >> 4) & 1,
            (p2 >> 7) & 1, p2 & 7, bs[i + 4])
    return "%02x" % b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--samples", type=int, default=48)
    ap.add_argument("--label", default="")
    args = ap.parse_args()

    stats = {}
    undis = {}
    total = 0
    skipped = 0
    bad = 0
    cont = 0

    # objdump -d prints at most 7 encoding bytes on the instruction line and
    # spills the rest onto following "addr:\thex " lines.  Those continuations
    # must be merged back, or the oracle would be handed a truncated encoding
    # and answer TRUNCATED for instructions that are perfectly supported.
    pending = None  # (key, full_bytes_str, evidence_line, is_bad)

    def flush(pend):
        nonlocal total, bad
        if pend is None:
            return
        key, s, ev, isbad = pend
        e = stats.get(key)
        if e is None:
            stats[key] = [1, [s], ev]
        else:
            e[0] += 1
            if len(e[1]) < args.samples and s not in e[1]:
                e[1].append(s)
        total += 1
        if isbad:
            bad += 1

    for line in sys.stdin.buffer:
        i = line.find(b":\t")
        if i < 0:
            continue
        # an instruction line starts with whitespace + hex addr
        head = line[:i]
        if not head.strip():
            skipped += 1
            continue
        try:
            addr = int(head, 16)
        except ValueError:
            skipped += 1
            continue
        rest = line[i + 2:]
        f = rest.split(b"\t")
        raw = f[0].strip()
        if not raw or any(len(tok) != 2 for tok in raw.split()):
            skipped += 1
            continue
        if len(f) < 2:
            # continuation of the previous instruction: more encoding bytes
            if pending is not None:
                pending = (pending[0], pending[1] + " " + raw.decode(),
                           pending[2], pending[3])
                cont += 1
            continue
        text = f[1]
        h = text.find(b"#")
        if h >= 0:
            text = text[:h]
        text = text.strip()
        if not text:
            skipped += 1
            continue
        sp = text.find(b" ")
        if sp < 0:
            mnem, ops = text, b""
        else:
            mnem = text[:sp]
            ops = text[sp + 1:].strip()
        # objdump prints an instruction prefix as its own column: "lock addl
        # $0x1,(%rax)", "data16 data16 data16 cs nopw 0x0(%rax,%rax,1)".  Fold
        # them back so one encoding never becomes several census keys, but keep
        # "lock" in the label: a locked RMW is a different instruction for
        # x64lang than its unlocked twin.
        toks = text.split()
        k = 0
        lock = False
        while k < len(toks) and (toks[k] in PSEUDO_TOK or toks[k] in LOCK_TOK
                                 or toks[k].startswith(b"rex.")):
            if toks[k] in LOCK_TOK:
                lock = True
            k += 1
        if k >= len(toks):
            # nothing but prefixes: objdump could not name an instruction here
            undis_key = ("prefix-only", "", prefix_sig([int(x, 16) for x in raw.split()]))
            e = undis.get(undis_key)
            if e is None:
                undis[undis_key] = [1, line[:200].decode("utf-8", "replace").rstrip()]
            else:
                e[0] += 1
            continue
        mn = (("lock " if lock else "") + toks[k].decode("ascii", "replace"))
        ops = b" ".join(toks[k + 1:])
        # objdump's own give-ups (.byte 0x83, "(bad)", a dangling "rex.W") are
        # data, padding or a chunk boundary -- not an instruction, so they must
        # not sit in the denominator and must not be probed as an encoding.
        if mn in UNDIS or mn.startswith("rex.") or mn.startswith("."):
            undis_key = (mn, shape_of(ops), prefix_sig([int(x, 16) for x in raw.split()]))
            e = undis.get(undis_key)
            if e is None:
                undis[undis_key] = [1, line[:200].decode("utf-8", "replace").rstrip()]
            else:
                e[0] += 1
            continue
        bs = [int(x, 16) for x in raw.split()]
        if not bs:
            skipped += 1
            continue
        flush(pending)
        isbad = b"(bad)" in rest
        key = (mn, shape_of(ops), prefix_sig(bs), opcode_sig(bs))
        pending = (key, raw.decode(),
                   line[:200].decode("utf-8", "replace").rstrip(), isbad)

    flush(pending)

    with open(args.out, "w") as fh:
        for (m, s, p, o), e in stats.items():
            fh.write(json.dumps({"label": args.label, "kind": "insn", "mnem": m,
                                 "shape": s, "pfx": p, "op": o, "n": e[0],
                                 "samples": e[1], "ev": e[2]}) + "\n")
        for (m, s, p), e in undis.items():
            fh.write(json.dumps({"label": args.label, "kind": "undis", "mnem": m,
                                 "shape": s, "pfx": p, "op": "", "n": e[0],
                                 "samples": [], "ev": e[1]}) + "\n")
    sys.stderr.write("census %s: insns=%d keys=%d cont=%d undis=%d skipped=%d bad=%d\n" %
                     (args.label, total, len(stats), cont, sum(e[0] for e in undis.values()),
                      skipped, bad))


if __name__ == "__main__":
    main()
