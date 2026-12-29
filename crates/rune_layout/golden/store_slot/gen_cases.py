# Generates cases.txt for store_slot (usage: python3 -I gen_cases.py > cases.txt).
# Fixed seed, so the file is reproducible. Floats and words are written as hex bit patterns.
import random

rng = random.Random(60609)
STYLE_MASK = 0x03C00000
SPECIAL = [0x00000000, 0x80000000, 0x3F800000, 0xBF800000, 0x40000000, 0x7F7FFFFF,
           0xFF7FFFFF, 0x7F800000, 0xFF800000, 0x7FC00000, 0x00000001, 0x7E800000,
           0x42C80000, 0xC2C80000, 0x7F000000]
EXTRA_U8 = list(range(256))


def word():
    return rng.getrandbits(32)


def fbits():
    if rng.random() < 0.4:
        return rng.choice(SPECIAL)
    return rng.getrandbits(32)


def emit(line):
    print(line)


emit("K")
emit("D")
# Meta words with random topology, flags and style masks, then a random mutation sequence.
for _ in range(1000):
    cs = word()
    lf = word() if rng.random() < 0.5 else (word() & ~STYLE_MASK) | (rng.getrandbits(4) << 22)
    ops = []
    for _ in range(rng.randint(0, 5)):
        if rng.random() < 0.6:
            ops.append("S%x" % (rng.getrandbits(4) << 22))
        else:
            ops.append("C")
    emit(" ".join(["M", "%08x" % cs, "%08x" % lf] + ops))
# Every u8 style mask through encode_style_flags.
for n in EXTRA_U8:
    emit("E %d" % n)
# Inset sums: special values crossed with random bit patterns.
for a in SPECIAL:
    for b in SPECIAL:
        emit("I %08x %08x" % (a, b))
for _ in range(400):
    emit("I %08x %08x" % (fbits(), fbits()))
# Bit-exact box comparison: equal boxes, boxes differing in one word (including -0.0 and NaN).
for _ in range(250):
    a = [fbits() for _ in range(8)]
    c = list(a)
    k = rng.random()
    if k < 0.4:
        c[rng.randrange(8)] = fbits()
    elif k < 0.6:
        c[rng.randrange(8)] ^= 0x80000000
    emit("B " + " ".join("%08x" % w for w in a + c))
# Quarter-octave rounding: small values, powers of two and neighbours, random large values.
for n in range(0, 300):
    emit("Q %d" % n)
for e in range(3, 40):
    for d in (-1, 0, 1):
        emit("Q %d" % max(0, (1 << e) + d))
for _ in range(120):
    emit("Q %d" % rng.getrandbits(rng.randint(3, 40)))
