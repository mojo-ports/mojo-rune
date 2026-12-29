# Generates the corpus for golden/shared_curves. Floats are written as f32 bit patterns in hex.
# Lines: "E cx cy rx ry" for ellipse, "R ox oy w h r" for rounded_rect.
import random
import struct
import sys

SPECIALS = [
    0.0, -0.0, 0.5, 0.49999997, 0.5000001, 1.0e-3, 9.9e-4, 1.0e-30, 1.0e-45,
    12.0, 10.0, 0.25, 1.0, -1.0, -10.0, 1.0e30, -1.0e30,
    float("inf"), float("-inf"), float("nan"),
]


def bits(v):
    return "%08x" % struct.unpack(">I", struct.pack(">f", v))[0]


def sample(rng):
    k = rng.random()
    if k < 0.05:
        return struct.unpack(">f", struct.pack(">I", rng.getrandbits(32)))[0]
    if k < 0.2:
        return rng.choice(SPECIALS)
    if k < 0.45:
        return float(rng.randint(-20, 200))
    return rng.uniform(-40.0, 260.0)


def line(rng, tag, n):
    vals = [sample(rng) for _ in range(n)]
    return tag + " " + " ".join(bits(v) for v in vals)


def main():
    rng = random.Random(20261229)
    out = []
    for _ in range(1500):
        out.append(line(rng, "E", 4))
    for _ in range(2000):
        out.append(line(rng, "R", 5))
    with open(sys.argv[1], "w") as f:
        f.write("\n".join(out) + "\n")


main()
