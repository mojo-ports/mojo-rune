# Corpus for the layout_layered golden: 1200 random layered graphs (`G` lines) and 300 random
# curve cases (`C` lines). Floats are written as f32 bit patterns in hex so both printers read
# identical values. Run: python3 -I gen_graphs.py <out>.
import random
import struct
import sys

out_path = sys.argv[1]
rng = random.Random(152501)


def f32(v):
    return struct.unpack("<f", struct.pack("<f", v))[0]


def hx(v):
    return "%08x" % struct.unpack("<I", struct.pack("<f", v))[0]


def pick(lo, hi):
    return f32(rng.uniform(lo, hi))


def graph_line():
    n = rng.randint(1, 14) if rng.random() < 0.8 else rng.randint(15, 30)
    k = rng.randint(0, 3)
    parts = ["G", str(n), str(rng.randint(0, 1)), str(rng.randint(0, 1)), str(rng.randint(0, 1))]
    for _ in range(n):
        parts += [hx(pick(10, 120)), hx(pick(10, 60)), str(rng.randint(-1, k - 1))]
    parts.append(str(k))
    for c in range(k):
        parent = rng.randint(-1, c - 1) if c > 0 else -1
        lead = [0.0, 0.0] if rng.random() < 0.4 else [pick(0, 30), pick(0, 30)]
        mins = [0.0, 0.0] if rng.random() < 0.5 else [pick(0, 80), pick(0, 80)]
        parts += [str(parent), hx(lead[0]), hx(lead[1]), hx(mins[0]), hx(mins[1])]
    parts += [hx(pick(10, 30)), hx(pick(20, 60)), hx(pick(5, 20))]
    m = rng.randint(0, 2 * n + 2)
    parts.append(str(m))
    for _ in range(m):
        a = rng.randrange(n)
        b = rng.randrange(n) if rng.random() < 0.85 else a
        has_label = 1 if rng.random() < 0.3 else 0
        lw = pick(10, 60) if has_label else 0.0
        lh = pick(10, 30) if has_label else 0.0
        minlen = rng.randint(1, 3)
        invisible = 1 if rng.random() < 0.1 else 0
        parts += [str(a), str(b), str(has_label), hx(lw), hx(lh), str(minlen), str(invisible),
                  str(rng.randint(0, 1)), str(rng.randint(0, 1))]
    return " ".join(parts)


def curve_line():
    k = rng.randint(2, 6)
    parts = ["C", str(k)]
    for _ in range(k):
        parts += [hx(pick(-50, 50)), hx(pick(-50, 50))]
    parts.append(hx(pick(-60, 60)))
    for _ in range(8):
        parts.append(hx(pick(-40, 40)))
    for _ in range(6):
        parts.append(hx(pick(-40, 40)))
    m0 = 0.0 if rng.random() < 0.3 else pick(-2, 2)
    m1 = 0.0 if rng.random() < 0.3 else pick(-2, 2)
    parts += [hx(m0), hx(m1)]
    return " ".join(parts)


lines = [graph_line() for _ in range(1200)]
lines += [curve_line() for _ in range(300)]
with open(out_path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
