# Corpus for the syntax golden: text lines (labels, statements, titles, styles) and numeric lines
# (decimal literals and float values). Written to <out> as UTF-8, one case per line, no CR, LF,
# or other line separators. Run: python3 -I gen_corpus.py <out>.
import random
import sys

out_path = sys.argv[1]
rng = random.Random(152202)
text_tokens = [
    "a", "bc", " ", "  ", "\t", "`", "\"", "\\", "\\\"", "\\n", "<", "<br>", "<BR/>", "<br />", "<br",
    "#", "#quot;", "#59;", "#35;", "#1234;", "#333;", "#123456;", "&", "&amp;", "&lt;", "&gt;",
    "&apos;", "&AMP;", "&amp;lt;", ";", ";;", "%%", "[", "]", "(", ")", "{", "}", "A", " --> ",
    "B", "title ", "style ", "classDef ", "linkStyle ", "class ", ":::", "fill:", "stroke:",
    "color:", "background-color: ", "stroke-width:2px", "!important", "rgb(", "rgba(", "1,", "2)",
    "\u00e9", "\u00a0", "\u2003", "\u4e2d", "\U0001f680", "caf\u00e9", "cafécolor:",
]
num_tokens = [
    "0", "1", "2", "5", "9", "0.5", ".5", "5.", "-", "+", "e", "E", "1e", "e+3", "e-2", ".", "00",
    "0.1", "0.125", "2.5", "1e22", "1e23", "1e400", "1e-400", "-0", "+0.0", "4503599627370497",
    "9007199254740993", "3.4028235e38", "1.17549435e-38", "1.4e-45", "0.30000000000000004",
    "123456789012345678901234567890", "1.7976931348623157e308", "2.2250738585072014e-308",
    "1e-323", "5e-324", "1.5e+3", "0x1p3", " 7 ", "nan", "inf", "%", "px", "deg",
]
lines = []
for _ in range(3000):
    n = rng.randint(0, 9)
    lines.append("".join(rng.choice(text_tokens) for _ in range(n)))
for _ in range(1500):
    kind = rng.randint(0, 3)
    if kind == 0:
        v = rng.uniform(-1e3, 1e3)
        lines.append(repr(v))
    elif kind == 1:
        v = rng.random() * float(10 ** rng.randint(-300, 300))
        lines.append(repr(v))
    elif kind == 2:
        digits = "".join(rng.choice("0123456789") for _ in range(rng.randint(1, 40)))
        point = rng.randint(0, len(digits))
        s = digits[:point] + "." + digits[point:]
        if rng.random() < 0.5:
            s += "e" + str(rng.randint(-340, 330))
        lines.append(s)
    else:
        n = rng.randint(0, 6)
        lines.append("".join(rng.choice(num_tokens) for _ in range(n)))
with open(out_path, "w", encoding="utf-8", newline="\n") as f:
    for line in lines:
        f.write(line + "\n")
