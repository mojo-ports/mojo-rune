import random
import sys

out_path = sys.argv[1]
rng = random.Random(152017)
tokens = [
    "fetch()", "a.ts", "x = 1", "`code`", "a::b", "/api/x", "foo_bar", "camelCase", "snake_case",
    "Billing\u202fAPI.ts", "Event", "arrives", "Quiet", "for", "25", "s?", "(3x)", "read", "/", "write",
    "and/or", "e.g.", "v2.5.1", "->", "=>", "...", "{", "}", "[", "]", "(", ")", "=", "<", ">", ":", "::",
    "+", "*", "&", "|", "!", "$", "@", "~", "./rel", "../up", "pkg/core/src", "host.ts", "\u00a0", "\u2003",
    "\u00e9t\u00e9", "\u2605", "\u4e2d\u6587", "tokens.slice(0, i + 1)", "delta", "...rest", "'q'", '"dq"',
    ",", ";", "?", "-", "_", "$x", "x.y.z", "a.b.c.d.e.f.g", "ok.", "end:", "fn()", "()", "``", "`a`b`",
    "a`b", "1.2.3", "README.md", "file.tar.gz", "Self::new", "stream,", "realpath)", "(stream",
]
seps = [" ", " ", " ", "  ", "\u202f", "\u00a0", "", "+", "/"]
with open(out_path, "w", encoding="utf-8") as f:
    for _ in range(20000):
        n = rng.randint(0, 9)
        parts = []
        for _ in range(n):
            parts.append(rng.choice(tokens))
            parts.append(rng.choice(seps))
        line = "".join(parts)
        f.write(line + "\n")
