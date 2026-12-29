# Corpus for the layout_layered_held golden: 800 random cluster-free layered graphs, each
# preceded by an `H` line holding a memo from an earlier streaming build (`H 0` for none).
# The held branches (ranking floors, depth floors, along floors, order holds) are exercised
# with memos of random shape, so the Rust and Mojo paths must agree on every one.
# Floats are f32 bit patterns in hex. Run: python3 -I gen_held.py <out>.
import random
import struct
import sys

out_path = sys.argv[1]
rng = random.Random(152602)


def f32(v):
    return struct.unpack("<f", struct.pack("<f", v))[0]


def hx(v):
    return "%08x" % struct.unpack("<I", struct.pack("<f", v))[0]


def pick(lo, hi):
    return f32(rng.uniform(lo, hi))


def graph_line():
    n = rng.randint(3, 18) if rng.random() < 0.8 else rng.randint(19, 40)
    parts = ["G", str(n), str(rng.randint(0, 1)), str(rng.randint(0, 1)), str(rng.randint(0, 1))]
    for _ in range(n):
        parts += [hx(pick(8, 140)), hx(pick(8, 70)), "-1"]
    parts.append("0")
    parts += [hx(pick(8, 30)), hx(pick(15, 70)), hx(pick(4, 20))]
    m = rng.randint(n - 1, 2 * n + 4)
    edges = []
    for _ in range(m):
        a = rng.randrange(n)
        b = rng.randrange(n)
        if a == b:
            b = (a + 1) % n
        edges.append((a, b))
    parts.append(str(len(edges)))
    for a, b in edges:
        has_label = 1 if rng.random() < 0.25 else 0
        lw = pick(10, 60) if has_label else 0.0
        lh = pick(8, 26) if has_label else 0.0
        minlen = rng.randint(1, 4)
        invisible = 1 if rng.random() < 0.05 else 0
        parts += [str(a), str(b), str(has_label), hx(lw), hx(lh), str(minlen), str(invisible),
                  str(rng.randint(0, 1)), str(rng.randint(0, 1))]
    return n, " ".join(parts)


def held_line(n):
    if rng.random() < 0.2:
        return "H 0"
    parts = ["H", "1", str(n)]
    for _ in range(n):
        parts.append(str(rng.randint(0, 2 * n)))
    parts.append(str(n))
    for _ in range(n):
        if rng.random() < 0.7:
            parts += ["1", hx(pick(0, 400))]
        else:
            parts += ["0", hx(0.0)]
    nd = rng.randint(0, n + 2)
    parts.append(str(nd))
    for _ in range(nd):
        parts.append(hx(pick(0, 500)))
    return " ".join(parts)


lines = []
for _ in range(800):
    n, g = graph_line()
    lines.append(held_line(n))
    lines.append(g)
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
