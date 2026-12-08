#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Generate a self-contained, deterministic synthetic x86-64 guest for the
C99 backend's big-guest benchmark (tests/c99/big_guest.sh).

The output is one C file meant to be built exactly like the M1/M2 fixtures:

    gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
        -fno-stack-protector -fcf-protection=none -fno-pic big.c -o big.elf

It has an ``_start`` entry that does its own ``write(1, ...)``/``exit`` through
``syscall``, so no libc is needed.  The emitted workload is:

  * ``--functions N`` work functions, each with 40-80 top-level C statements of
    integer ALU/mul/div/shift, memory (a small stack array), loops and a few
    SSE2 vector operations via GCC's ``vector_size(16)`` extension;
  * one direct call per work function: a chain inside each group of 16 plus a
    four-function depth-guarded mutual-call ring for the first function of each
    group, so every function is statically reachable and the call graph is
    non-trivial;
  * a final checksum printed as one line, and an exit status derived from it.

Every random choice is keyed by (seed, function index); the same arguments
produce byte-for-byte identical output, regardless of Python's hash seed.
"""

import argparse
import random
import sys

# The generated guest's own constants.  The checksum initial value is the
# golden-ratio 64-bit constant so an empty program does not print zero.
CHECKSUM_INIT = 0x9E3779B97F4A7C15
GROUP_SIZE = 16


def _u(rng, bits=20):
    """A positive unsigned constant with ``bits`` random bits."""
    return rng.getrandbits(bits) | 1


def _arg_hex(rng):
    return "0x%016xUL" % rng.getrandbits(64)


def _function_rng(seed, index):
    # Keyed by (seed, index), never by the total function count: generating
    # N=400 emits byte-identical prefixes to N=100 for the same seed.
    return random.Random(((seed & 0xFFFFFFFF) << 32) ^ index ^ 0x5A5A5A5A)


def _statements(rng, index):
    """Return one random top-level C statement (some are small blocks)."""
    k = rng.randrange(14)
    c = _u(rng)
    d = _u(rng)
    s = rng.randrange(1, 32)
    s2 = rng.randrange(1, 32)
    if k == 0:
        return "a = a + b * %du + %du;" % (c, d)
    if k == 1:
        return "b = (b ^ (a >> %d)) + %du;" % (s, c)
    if k == 2:
        return "c = (a << %d) | (b & 0x%xUL);" % (s, _u(rng, 24))
    if k == 3:
        return "d = (a * %du) - (c ^ b);" % c
    if k == 4:
        return "e = d + (c >> %d) + (a & 0x%xUL);" % (s, _u(rng, 16))
    if k == 5:
        return ("u = (a ^ b) * %du; a = (a + (u >> %d)) ^ (u << %d);"
                % (c, s, s2))
    if k == 6:
        slot = rng.randrange(8)
        if rng.randrange(2):
            return "buf[%d] = a + b + %du;" % (slot, c)
        return "a ^= buf[%d] + %du;" % (slot, c)
    if k == 7:
        trip = rng.randrange(3, 10)
        return ("for (unsigned i = 0; i < %du; i++) { "
                "a += b ^ (i * %du); b = (b << 1) | (a & 1u); }"
                % (trip, c))
    if k == 8:
        v0 = rng.getrandbits(31) - (1 << 30)
        return ("{ v4si va = { (int)a, (int)b, (int)c, (int)d };\n"
                "      v4si vb = { %d, %d, %d, %d };\n"
                "      va = (va + vb) ^ (va << %d);\n"
                "      a += (unsigned long)(unsigned int)va[0] + "
                "(unsigned long)(unsigned int)va[1];\n"
                "      b ^= (unsigned long)(unsigned int)va[2] + "
                "(unsigned long)(unsigned int)va[3]; }"
                % (v0, v0 + 1, v0 + 2, v0 + 3, rng.randrange(1, 5)))
    if k == 9:
        return "d = (a / %du) + (b %% %du);" % (c, d)
    if k == 10:
        return ("{ unsigned int w = (unsigned int)a + (unsigned int)b * %du; "
                "a = (a & ~0xffffffffUL) | (unsigned long)w; }" % (c & 0xFFFF))
    if k == 11:
        return ("{ unsigned short h = (unsigned short)(a ^ b); "
                "unsigned char q = (unsigned char)(h + %du); "
                "a += h; b ^= q; }" % (c & 0xFF))
    if k == 12:
        return "a ^= (b + %du) >> %d; b = (b * %du) + (a << %d);" % (
            c, s, d, s2)
    return "e = (e ^ (a + b)) + ((c * %du) >> %d);" % (c, s)


def _emit_mutual(lines):
    """A four-function ring, guarded by ``depth`` so it always terminates."""
    lines.append("__attribute__((noinline)) static unsigned long "
                 "big_mut_a(unsigned long x, unsigned long y, int depth);")
    lines.append("__attribute__((noinline)) static unsigned long "
                 "big_mut_b(unsigned long x, unsigned long y, int depth);")
    lines.append("__attribute__((noinline)) static unsigned long "
                 "big_mut_c(unsigned long x, unsigned long y, int depth);")
    lines.append("__attribute__((noinline)) static unsigned long "
                 "big_mut_d(unsigned long x, unsigned long y, int depth);")
    lines.append("")
    bodies = [
        ("big_mut_a", "big_mut_b", 0x9E3779B1),
        ("big_mut_b", "big_mut_c", 0x85EBCA77),
        ("big_mut_c", "big_mut_d", 0xC2B2AE3D),
        ("big_mut_d", "big_mut_a", 0x27D4EB2F),
    ]
    for name, nxt, k in bodies:
        lines.append("__attribute__((noinline)) static unsigned long "
                     "%s(unsigned long x, unsigned long y, int depth)" % name)
        lines.append("{")
        lines.append("    unsigned long a = x ^ 0x%08xUL;" % k)
        lines.append("    unsigned long b = y + 0x%08xUL;" % (k * 3))
        lines.append("    a = (a + b) * 0x9E3779B97F4A7C15UL;")
        lines.append("    b ^= (a >> 17) + (a << 11);")
        lines.append("    if (depth > 0) b += %s(b ^ 3u, a + 5u, depth - 1);"
                     % nxt)
        lines.append("    return (a ^ (b << 7)) + (b >> 13);")
        lines.append("}")
        lines.append("")


def _emit_work_function(lines, index, total):
    rng = _function_rng(SETTINGS_SEED, index)
    budget = rng.randint(40, 80)
    lines.append("__attribute__((noinline)) static unsigned long "
                 "big_fn_%04d(unsigned long x, unsigned long y)" % index)
    lines.append("{")
    lines.append("    unsigned long a = x + %s;" % _arg_hex(rng))
    lines.append("    unsigned long b = y ^ %s;" % _arg_hex(rng))
    lines.append("    unsigned long c = a + b + 0x%xUL;" % _u(rng))
    lines.append("    unsigned long d = (a << 3) ^ (b >> 5);")
    lines.append("    unsigned long e = a * 3u + c;")
    lines.append("    unsigned long u = 0;")
    lines.append("    unsigned long buf[8];")
    lines.append("    for (unsigned i = 0; i < 8u; i++) "
                 "buf[i] = (x + i) * 0x%xUL;" % _u(rng))
    # One direct call per function, placed roughly two thirds down the body.
    # Group leaders call the mutual ring; every other function calls its
    # predecessor, so a group of 16 is a static call chain with depth <= 16.
    call_at = budget // 2 + (index % 7)
    for sidx in range(budget):
        if sidx == call_at:
            if index % GROUP_SIZE == 0:
                lines.append("    a += big_mut_a(b ^ %s, c + %du, 2);"
                             % (_arg_hex(rng), _u(rng, 12)))
            else:
                lines.append("    a += big_fn_%04d(b ^ %s, c + %du);"
                             % (index - 1, _arg_hex(rng), _u(rng, 12)))
        stmt = _statements(rng, index)
        for part in stmt.split("\n"):
            lines.append("    " + part if not part.startswith("    ") else part)
    lines.append("    return (a ^ (b << 7)) + (c * 3u) + (d >> 3) + "
                 "(e ^ u) + buf[(a >> 6) & 7u];")
    lines.append("}")
    lines.append("")


def emit(functions, seed, out):
    global SETTINGS_SEED
    SETTINGS_SEED = seed
    lines = []
    lines.append("/* Generated by tests/c99/bench/gen_big_guest.py"
                 " --functions %d --seed %d. Do not edit. */" % (functions, seed))
    lines.append("")
    lines.append("typedef int v4si __attribute__((vector_size(16)));")
    lines.append("")
    lines.append("#define SYS_write 1")
    lines.append("#define SYS_exit 60")
    lines.append("")
    lines.append("static long big_sys_write(const void *p, unsigned long n)")
    lines.append("{")
    lines.append("    long ret;")
    lines.append("    __asm__ volatile (\"syscall\"")
    lines.append("                      : \"=a\"(ret)")
    lines.append("                      : \"a\"((long)SYS_write), \"D\"(1L),"
                 " \"S\"(p), \"d\"(n)")
    lines.append("                      : \"rcx\", \"r11\", \"memory\");")
    lines.append("    return ret;")
    lines.append("}")
    lines.append("")
    lines.append("static void big_sys_exit(long code)")
    lines.append("{")
    lines.append("    __asm__ volatile (\"syscall\"")
    lines.append("                      :")
    lines.append("                      : \"a\"((long)SYS_exit), \"D\"(code)")
    lines.append("                      : \"rcx\", \"r11\", \"memory\");")
    lines.append("    __builtin_unreachable();")
    lines.append("}")
    lines.append("")
    lines.append("static unsigned long big_checksum(unsigned long h,"
                 " unsigned long v)")
    lines.append("{")
    lines.append("    h ^= v + 0x9E3779B97F4A7C15UL;")
    lines.append("    h = (h << 13) | (h >> 51);")
    lines.append("    h *= 0x100000001B3UL;")
    lines.append("    return h ^ (h >> 29);")
    lines.append("}")
    lines.append("")
    lines.append("static char *big_utoa(char *end, unsigned long v)")
    lines.append("{")
    lines.append("    char *p = end;")
    lines.append("    do {")
    lines.append("        *--p = (char)('0' + (v % 10u));")
    lines.append("        v /= 10u;")
    lines.append("    } while (v != 0);")
    lines.append("    return p;")
    lines.append("}")
    lines.append("")
    _emit_mutual(lines)
    for i in range(functions):
        _emit_work_function(lines, i, functions)
    banner = "BIG_GUEST functions=%d seed=%d checksum=" % (functions, seed)
    lines.append('static const char big_banner[] = "%s";' % banner)
    lines.append("")
    # Entry: one call per group of GROUP_SIZE, each call walks that group's
    # chain, so every work function is exercised and reachable.
    lines.append("__attribute__((force_align_arg_pointer)) void _start(void)")
    lines.append("{")
    lines.append("    unsigned long c = 0x%016xUL;" % CHECKSUM_INIT)
    for start in range(0, functions, GROUP_SIZE):
        last = min(start + GROUP_SIZE, functions) - 1
        lines.append("    c = big_checksum(c, big_fn_%04d(0x%xUL, c));"
                     % (last, 0x1000 + start))
    lines.append("    char line[64];")
    lines.append("    char *end = line + sizeof line;")
    lines.append("    *--end = '\\n';")
    lines.append("    char *p = big_utoa(end, c);")
    lines.append("    (void)big_sys_write(big_banner, sizeof(big_banner) - 1);")
    lines.append("    (void)big_sys_write(p, (unsigned long)(end + 1 - p));")
    lines.append("    big_sys_exit((long)(c & 0x7fu));")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    if out == "-":
        sys.stdout.write(text)
    else:
        with open(out, "w", encoding="ascii", newline="\n") as f:
            f.write(text)
        sys.stderr.write("gen_big_guest: wrote %s (%d work functions, seed %d,"
                         " %d bytes)\n"
                         % (out, functions, seed, len(text.encode("ascii"))))


def main(argv):
    ap = argparse.ArgumentParser(
        description="Generate a deterministic synthetic big guest in C.")
    ap.add_argument("--functions", type=int, default=1200,
                    help="number of work functions (default 1200)")
    ap.add_argument("--seed", type=int, default=1,
                    help="deterministic seed (default 1)")
    ap.add_argument("-o", "--output", default="big.c",
                    help="output C file, '-' for stdout (default big.c)")
    args = ap.parse_args(argv)
    if args.functions < 1:
        ap.error("--functions must be at least 1")
    emit(args.functions, args.seed, args.output)
    return 0


SETTINGS_SEED = 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
