# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/color.rs and
# crates/rune-edit/src/substitutions.rs (pure helpers and value types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print colour parser results, named-colour table and substitution helper results for the same
inputs as golden_rich_corpus (src/main.rs). Token pools and the LCG must stay identical to that file.
Diff the two outputs: `diff <(cd golden_rich_corpus && cargo run -q --offline) <(pixi run mojo run ...)`."""

from rune_edit.color import named_color_at, named_color_count, normalize_hex, parse_css_color, parse_font_color
from rune_edit.substitutions import (
    QuoteStyle,
    TextReplacement,
    TextSubstitutions,
    has_period_preceding_char,
    is_opening_quote_context,
    is_replacement_boundary,
    match_text_replacement,
    smart_dash_match,
)


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1664525 + 1013904223) & 0xFFFFFFFF
        return self.state

    def pick(mut self, n: Int) -> Int:
        return (self.next() >> 8) % n


def build(mut rng: Lcg, pool: List[String], max_n: Int) -> String:
    var n = 1 + rng.pick(max_n)
    var s = String("")
    for _ in range(n):
        s += pool[rng.pick(len(pool))]
    return s^


def color_template(mut rng: Lcg) -> String:
    var kind = rng.pick(8)
    var nums = pool_nums()
    var names = pool_names()
    var hexes = pool_hexes()
    var name = names[rng.pick(len(names))]
    if kind == 0:
        return hexes[rng.pick(len(hexes))]
    elif kind == 1:
        var a = nums[rng.pick(len(nums))]
        var b = nums[rng.pick(len(nums))]
        var c = nums[rng.pick(len(nums))]
        return "rgb(" + a + ", " + b + ", " + c + ")"
    elif kind == 2:
        var a = nums[rng.pick(len(nums))]
        var b = nums[rng.pick(len(nums))]
        var c = nums[rng.pick(len(nums))]
        var d = nums[rng.pick(len(nums))]
        return "rgba(" + a + " " + b + " " + c + " / " + d + ")"
    elif kind == 3:
        var a = nums[rng.pick(len(nums))]
        var b = nums[rng.pick(len(nums))]
        var c = nums[rng.pick(len(nums))]
        return "hsl(" + a + ", " + b + ", " + c + ")"
    elif kind == 4:
        return name
    elif kind == 5:
        return name + " !important"
    elif kind == 6:
        var a = nums[rng.pick(len(nums))]
        var b = nums[rng.pick(len(nums))]
        var c = nums[rng.pick(len(nums))]
        var d = nums[rng.pick(len(nums))]
        return "hsla(" + a + " " + b + " " + c + " / " + d + ")"
    var h = hexes[rng.pick(len(hexes))]
    var sp = String(" ") if rng.pick(2) == 0 else String("")
    return h + sp


def opt(s: String) -> String:
    if s.byte_length() == 0:
        return String("-")
    return s


def hex6(v: Int) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 20
    while shift >= 0:
        var d = (v >> shift) & 15
        out += s_slice(digits, d, d + 1)
        shift -= 4
    return out^


def s_slice(s: String, lo: Int, hi: Int) -> String:
    return String(s[byte=lo:hi])


def quad_of(a: String, b: String, c: String, d: String) -> List[String]:
    var out = List[String]()
    out.append(a)
    out.append(b)
    out.append(c)
    out.append(d)
    return out^


def b2s(b: Bool) -> String:
    return String("1") if b else String("0")


def main() raises:
    var table = List[TextReplacement]()
    table.append(TextReplacement.new("omw", "On my way!"))
    table.append(TextReplacement.new("ty", "thank you"))
    table.append(TextReplacement.new("mm", "mm"))
    table.append(TextReplacement.new("\u00e9", "e"))
    table.append(TextReplacement.new("", "z"))
    table.append(TextReplacement.new("a", "bb"))
    table.append(TextReplacement.new("x)", "X"))

    var color_pool = pool_color_tokens()
    var text_pool = pool_text_tokens()

    var rng = Lcg(4242)
    for i in range(3000):
        var s: String
        if i % 2 == 0:
            s = build(rng, color_pool, 6)
        else:
            s = color_template(rng)
        print("C", i, opt(normalize_hex(s)), opt(parse_css_color(s)), opt(parse_font_color(s)))

    for i in range(named_color_count()):
        var entry = named_color_at(i)
        print("N", i, entry[0], hex6(entry[1]))

    var trng = Lcg(777)
    for i in range(1500):
        var text = build(trng, text_pool, 4)
        var before = text
        print("O", i, b2s(is_opening_quote_context(before)))
        var d = smart_dash_match(before, before.byte_length())
        if d[0]:
            print("D", i, d[1], d[2])
        else:
            print("D", i, "-")
        var m = match_text_replacement(before, table)
        if m[0]:
            print("M", i, m[1], m[2])
        else:
            print("M", i, "-")
        var bytes = text.as_bytes()
        for j in range(len(bytes)):
            if bytes[j] == 32:
                print("P", i, j, b2s(has_period_preceding_char(text, j)))
        var k = 0
        for c in text.codepoints():
            print("B", i, k, b2s(is_replacement_boundary(c.to_u32())))
            k += 1

    var quads = List[List[String]]()
    quads.append(quad_of("", "", "", ""))
    quads.append(quad_of("\u00ab", "\u00bb", "\u2039", "\u203a"))
    quads.append(quad_of("<<", "", ">", ""))
    for qi in range(len(quads)):
        var q = quads[qi].copy()
        var style = QuoteStyle.from_quad(q[0], q[1], q[2], q[3])
        print(
            "Q",
            qi,
            '"' + style.double_quote(True) + '"',
            '"' + style.double_quote(False) + '"',
            '"' + style.single_quote(True) + '"',
            '"' + style.single_quote(False) + '"',
        )

    for bits in range(16):
        var sq = (bits & 1) != 0
        var sd = (bits & 2) != 0
        var tr = (bits & 4) != 0
        var sp = (bits & 8) != 0
        var t = TextSubstitutions(sq, sd, tr, sp)
        var built = TextSubstitutions.none().with_smart_quotes(sq).with_smart_dashes(sd).with_text_replacement(tr).with_smart_period(sp)
        print("F", bits, b2s(t.any()), b2s(t == built))
    print("K", "true" if TextSubstitutions.prose() == TextSubstitutions.all() else "false")


def pool_color_tokens() -> List[String]:
    var out = List[String]()
    out.append("#")
    out.append("#abc")
    out.append("#AbC")
    out.append("#123456")
    out.append("#f0a8")
    out.append("#12345")
    out.append("#1234567")
    out.append("!important")
    out.append(" !IMPORTANT")
    out.append("rgb(")
    out.append("rgba(")
    out.append("hsl(")
    out.append("hsla(")
    out.append("RGB(")
    out.append(")")
    out.append("(")
    out.append(",")
    out.append("/")
    out.append(" ")
    out.append("  ")
    out.append("%")
    out.append("0")
    out.append("1")
    out.append("255")
    out.append("128")
    out.append("-10")
    out.append("300")
    out.append("127.6")
    out.append(".5")
    out.append("1.")
    out.append("1e2")
    out.append("e")
    out.append("+")
    out.append("-")
    out.append("NaN")
    out.append("inf")
    out.append("deg")
    out.append("grad")
    out.append("rad")
    out.append("turn")
    out.append("0.5turn")
    out.append("120deg")
    out.append("50%")
    out.append("100%")
    out.append("0%")
    out.append("crimson")
    out.append("red")
    out.append("Navy")
    out.append("transparent")
    out.append("currentColor")
    out.append("var(--x)")
    out.append("caf\U000000e9")
    out.append("ff00aa")
    out.append("F0A")
    out.append("x")
    out.append("navy")
    out.append("rebeccapurple")
    out.append("")
    out.append("\t")
    out.append("0.5")
    out.append("1/2")
    out.append("255 0 128")
    out.append("100% 50%")
    out.append("hsl(")
    out.append("rgb(1,2,3)")
    return out^


def pool_text_tokens() -> List[String]:
    var out = List[String]()
    out.append("")
    out.append("a")
    out.append("omw")
    out.append("omw ")
    out.append("hello")
    out.append(" ")
    out.append("(")
    out.append("\"")
    out.append("'")
    out.append("-")
    out.append("--")
    out.append("\U00002013")
    out.append("\U00002013-")
    out.append("\U0000201c")
    out.append("\U00002014")
    out.append("\U000000e9")
    out.append("\U0001f600")
    out.append("1")
    out.append(".")
    out.append("!")
    out.append("\U00000301")
    out.append("\U0000fffc")
    out.append("\U0001f44d\U0001f3fd")
    out.append("\U0001f1fa\U0001f1f8")
    out.append("1\U000020e3")
    out.append("ty")
    out.append("mm")
    out.append("x)")
    out.append("]")
    out.append("\U00002019")
    out.append("\U0000201d")
    out.append("\U000000e9 ")
    out.append("\U0001f469\U0000200d\U0001f52cx")
    out.append("\U000005e9")
    out.append("a.")
    out.append("\U00002026")
    out.append("x")
    out.append(",")
    out.append("\U000000bb")
    out.append("\U000000a0")
    out.append("\t")
    out.append("\U0000203c")
    out.append("\U00002049")
    out.append("00")
    out.append("m")
    return out^


def pool_nums() -> List[String]:
    var out = List[String]()
    out.append("0")
    out.append("1")
    out.append("12")
    out.append("127.6")
    out.append("-10")
    out.append("255")
    out.append("300")
    out.append("0.5")
    out.append("50%")
    out.append("100%")
    out.append("0%")
    out.append("1e2")
    out.append(".5")
    out.append("1.")
    out.append("NaN")
    out.append("0.25")
    out.append("99")
    out.append("7")
    out.append("128")
    out.append("33%")
    out.append("360")
    out.append("0.5turn")
    out.append("120deg")
    out.append("1rad")
    out.append("200grad")
    return out^


def pool_names() -> List[String]:
    var out = List[String]()
    out.append("red")
    out.append("Navy")
    out.append("crimson")
    out.append("rebeccapurple")
    out.append("darkslategrey")
    out.append("transparent")
    out.append("lightgoldenrodyellow")
    out.append("white")
    out.append("gray")
    return out^


def pool_hexes() -> List[String]:
    var out = List[String]()
    out.append("#abc")
    out.append("#AbC")
    out.append("#123456")
    out.append("#f0a8")
    out.append("#11223380")
    out.append("#11223300")
    out.append("#f0a0")
    out.append("#12345")
    out.append("#ff00aa")
    out.append("#0a0B0c")
    out.append("#FFF")
    return out^
