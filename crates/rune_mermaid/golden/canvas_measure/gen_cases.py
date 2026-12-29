# Corpus for the canvas_measure golden: one case per line, fields tab-separated:
# size, weight, line_height, max_w (f32 bit patterns, hex), italic (0/1), family (0 Sans, 1 Mono),
# text (no tabs). Run: python3 -I gen_cases.py <out>.
import random
import struct
import sys

out_path = sys.argv[1]
rng = random.Random(152071)

tokens = [
    "fetch()", "a.ts", "x = 1", "`code`", "a::b", "/api/x", "foo_bar", "camelCase", "snake_case",
    "Billing\u202fAPI.ts", "Event", "arrives", "Quiet", "for", "25", "s?", "(3x)", "read", "/", "write",
    "and/or", "e.g.", "v2.5.1", "->", "=>", "...", "{", "}", "[", "]", "(", ")", "=", "<", ">", ":",
    "+", "*", "&", "|", "!", "$", "@", "~", "./rel", "../up", "pkg/core/src", "host.ts", "\u00a0",
    "\u2003", "\u00e9t\u00e9", "\u2605", "\u4e2d\u6587", "tokens.slice(0, i + 1)", "delta", "...rest",
    "'q'", '"dq"', ",", ";", "?", "-", "_", "$x", "x.y.z", "a.b.c.d.e.f.g", "ok.", "end:", "fn()",
    "()", "``", "`a`b`", "a`b", "1.2.3", "README.md", "file.tar.gz", "Self::new", "stream,",
    "realpath)", "(stream", "the quick brown fox jumps over the lazy dog",
]
seps = [" ", " ", " ", "  ", "\u202f", "\u00a0", "", "+", "/"]

sizes = [13.0, 12.0, 0.0, -1.0, float("nan"), float("inf"), 0.25, 0.5, 1.0, 1024.0, 2000.0, 7.0]
weights = [400.0, 0.0, -5.0, float("nan"), 1500.0, 600.0]
line_heights = [0.0, float("nan"), -2.0, float("inf"), 5000.0, 20.0, 16.25]
max_ws = [200.0, 320.0, 0.0, 1.0, float("nan"), 120.0]


def bits(v):
    return struct.unpack(">I", struct.pack(">f", v))[0]


def pick_size():
    return rng.choice(sizes) if rng.random() < 0.6 else rng.uniform(0.1, 40.0)


def pick_lh():
    return rng.choice(line_heights) if rng.random() < 0.6 else rng.uniform(0.0, 40.0)


def pick_max():
    return rng.choice(max_ws) if rng.random() < 0.6 else rng.uniform(0.0, 500.0)


def pick_text():
    kind = rng.random()
    if kind < 0.05:
        return ""
    n = rng.randint(1, 9) if kind < 0.7 else rng.randint(20, 90)
    parts = []
    for _ in range(n):
        parts.append(rng.choice(tokens))
        parts.append(rng.choice(seps))
    return "".join(parts)


with open(out_path, "w", encoding="utf-8") as f:
    for _ in range(2000):
        fields = [
            "%08x" % bits(pick_size()),
            "%08x" % bits(rng.choice(weights)),
            "%08x" % bits(pick_lh()),
            "%08x" % bits(pick_max()),
            "1" if rng.random() < 0.3 else "0",
            "1" if rng.random() < 0.2 else "0",
            pick_text(),
        ]
        f.write("\t".join(fields) + "\n")
