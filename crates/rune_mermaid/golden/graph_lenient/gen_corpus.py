# Corpus for the graph_lenient golden: one case per line, fields separated by chr(31). The first
# field is the item limit (0 for none), then the statements in order. Statements are never empty,
# ASCII only, and contain no CR or LF. Written to <out> as UTF-8.
# Run: python3 -I gen_corpus.py <out>.
import random
import sys

out_path = sys.argv[1]
rng = random.Random(152404)
tokens = [
    "a", "b", "c", "x1", "A", "9z", "!bad", "!", "!also bad", "{", "}", "a {", "x {", "inner {",
    "}}", "y }", "{ }", "a b", " a ", " ", "  ", "\t", "a\tb", "~", "!x {", "!" + "z" * 85,
    "w" * 90,
]
cases = []
for _ in range(3000):
    limit = rng.choice([0, 0, 1, 2, 3, 4, 6])
    n = rng.randint(1, 10)
    stmts = [rng.choice(tokens) for _ in range(n)]
    cases.append(chr(31).join([str(limit)] + stmts))
with open(out_path, "w", encoding="utf-8", newline="\n") as f:
    f.write("\n".join(cases) + "\n")
