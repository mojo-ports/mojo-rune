# Corpus for the layout_layered_along golden: 1200 random cluster-free layered graphs (`G`
# lines), with more edges and longer chains than the layout_layered corpus, so the along
# positions pass has many ranks and dummy nodes to place. Floats are f32 bit patterns in hex.
# Run: python3 -I gen_graphs.py <out>.
import random
import struct
import sys

out_path = sys.argv[1]
rng = random.Random(152601)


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
    return " ".join(parts)


lines = [graph_line() for _ in range(1200)]
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
