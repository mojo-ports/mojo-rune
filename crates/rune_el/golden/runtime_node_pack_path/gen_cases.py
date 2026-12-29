# Generates cases.txt for the runtime_node_pack_path golden (deterministic, seed 20261229).
# Each line is one case: ops separated by ';', see main.rs for the op list.
import random
import sys

SEED = 20261229
CASES = 1200
rng = random.Random(SEED)

FIXED = ["", "a", "ab", "node/0", "héllo", "日本語", "🙂x", "x" * 7, "x" * 8, "y" * 9,
         "z" * 16, "w" * 17, "node/0/child/leaf/3", "é" * 13]
LONG = ["q" * 300, "p" * 3000, "r" * 5000]
ALPHABET = "abcdefgh/_-0123456789éß日🙂"


def rand_path():
    roll = rng.random()
    if roll < 0.55:
        return rng.choice(FIXED)
    if roll < 0.62:
        return rng.choice(LONG)
    n = rng.randint(1, 40)
    return "".join(rng.choice(ALPHABET) for _ in range(n))


def op_line():
    weights = [("N", 20), ("C", 30), ("D", 14), ("DS", 5), ("Q", 14), ("E", 5),
               ("T", 5), ("R", 3), ("K", 1)]
    total = sum(w for _, w in weights)
    r = rng.uniform(0, total)
    acc = 0
    code = weights[-1][0]
    for c, w in weights:
        acc += w
        if r < acc:
            code = c
            break
    slot = lambda: rng.randrange(8)
    if code == "N":
        return "N %d %s" % (slot(), rand_path().encode("utf-8").hex())
    if code == "C":
        return "C %d %d" % (slot(), slot())
    if code == "D":
        return "D %d" % slot()
    if code == "DS":
        return "DS %d" % slot()
    if code == "Q":
        return "Q %d" % slot()
    if code == "E":
        return "E %d %d" % (slot(), slot())
    return code


def gen_case():
    # Start with a few N ops so that slots hold paths, then a random mix.
    ops = []
    for i in range(rng.randint(2, 8)):
        ops.append("N %d %s" % (i, rand_path().encode("utf-8").hex()))
    for _ in range(rng.randint(10, 120)):
        ops.append(op_line())
    ops.append("T")
    ops.append("R")
    return ";".join(ops)


def gen_churn(kind):
    # Heavy churn: every "C 1 0;D 1" retires one record, so these lines reach the scratch limits
    # (64 KiB of bytes, or 2048 records), then take, recycle and clear.
    ops = ["N 0 %s" % rng.choice(LONG + FIXED).encode("utf-8").hex()]
    if kind == "bytes":
        for _ in range(rng.randint(20, 40)):
            ops.append("C 1 0")
            ops.append("D 1")
            if rng.random() < 0.2:
                ops.append("Q 1")
        ops.append("T")
        ops.append("R")
        ops.append("C 2 0")
        ops.append("D 2")
        ops.append("T")
    elif kind == "count":
        ops.append("N 0 61")
        for _ in range(2100 + rng.randint(0, 5)):
            ops.append("C 1 0")
            ops.append("D 1")
        ops.append("T")
        ops.append("R")
        ops.append("T")
    else:
        for _ in range(rng.randint(5, 30)):
            ops.append(rng.choice(["DS 1", "C 1 0", "D 1", "C 2 1", "E 0 1", "T", "R", "K"]))
            if rng.random() < 0.5:
                ops.append("C 1 0")
        ops.append("DS 1")
        ops.append("T")
    return ";".join(ops)


out = sys.argv[1] if len(sys.argv) > 1 else "cases.txt"
with open(out, "w", encoding="utf-8") as f:
    for _ in range(CASES):
        f.write(gen_case() + "\n")
    for i in range(60):
        f.write(gen_churn(("bytes", "count", "mixed")[i % 3]) + "\n")
