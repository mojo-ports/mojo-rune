# Golden driver: prints the same sanitize_svg results as golden/svg_sanitize/probe.rs for the same
# deterministic 1200-document corpus (linear congruential generator, seed 12345).
from std.memory import bitcast
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize.mod import sanitize_svg
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind

comptime DOCS = 1200


struct Rng(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def below(mut self, n: Int) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return (self.state >> 8) % n


struct Corpus(Movable):
    var elems: List[String]
    var attrs: List[String]
    var good_attrs: List[String]
    var views: List[String]
    var prologs: List[String]

    def __init__(out self):
        self.elems = [
            "path", "circle", "rect", "g", "title", "metadata", "defs", "animate", "script",
            "image", "use", "foo",
        ]
        self.good_attrs = [
            'fill="#ff0000"', 'stroke="#abc"', 'stroke-width="2"', 'opacity="0.5"',
            'fill-rule="evenodd"', 'transform="rotate(45)"', 'stroke-dasharray="1 2 3"',
            'preserveAspectRatio="xMidYMid meet"', 'cx="8"', 'd="M0 0"', 'd="M0 0"', 'd="M0 0"',
            'id="a"', 'width="16"',
        ]
        self.attrs = [
            'fill="#ff0000"', 'fill="url(#g)"', 'stroke="#abc"', 'stroke-width="2"',
            'opacity="0.5"', 'fill-rule="evenodd"', 'class="x"', 'onload="x()"',
            'style="fill: red"', 'style="behavior: url(x)"', 'transform="rotate(45)"',
            'transform="scale(1e9)"', 'stroke-dasharray="1 2 3"',
            'preserveAspectRatio="xMidYMid meet"', 'width="16"', 'width="abc"',
            'd="M0 0 L 1e400 2"', 'd="M0 0 Q1 1"', 'd="M0 0"', 'cx="8"',
            'points="0,0 1,1 2"', 'href="#a"', 'id="a"', 'xmlns="http://www.w3.org/2000/svg"',
        ]
        self.views = [
            "", ' viewBox="0 0 16 16"', ' viewBox="0 0 24 24"', ' viewBox="2 3 10 10"',
            ' viewBox="0 0 16 8"', ' viewBox="0 0 -1 16"', ' viewBox="0 0 abc 16"',
            ' viewBox="0 0 1e400 1"',
        ]
        self.prologs = ['<?xml version="1.0"?>', "<!DOCTYPE svg>", "<!-- c -->"]


def _gen_attrs(mut rng: Rng, c: Corpus, mut s: String):
    var k = rng.below(3)
    for _ in range(k):
        s += " "
        if rng.below(4) != 0:
            s += c.good_attrs[rng.below(len(c.good_attrs))]
        else:
            s += c.attrs[rng.below(len(c.attrs))]



def _gen_node(mut rng: Rng, c: Corpus, mut s: String, depth: Int):
    var name: String
    if rng.below(4) != 0:
        name = c.elems[rng.below(4)]
    else:
        name = c.elems[rng.below(len(c.elems))]
    s += "<"
    s += name
    _gen_attrs(rng, c, s)
    if name == "g" or name == "defs":
        s += ">"
        if depth < 3:
            var n = rng.below(4)
            for _ in range(n):
                _gen_node(rng, c, s, depth + 1)
        s += "</" + name + ">"
    elif name == "title" or name == "metadata" or name == "script":
        s += ">txt</" + name + ">"
    else:
        s += "/>"


def _gen_doc(mut rng: Rng, c: Corpus) -> String:
    var s = String("")
    var roll = rng.below(60)
    if roll == 0:
        return s
    if roll == 1:
        _gen_node(rng, c, s, 0)
        return s
    var p = rng.below(12)
    if p < 3:
        s += c.prologs[p]
    s += "<svg"
    if rng.below(4) != 0:
        s += c.views[rng.below(4)]
    else:
        s += c.views[rng.below(len(c.views))]
    if rng.below(3) == 0:
        s += ' width="16"'
    if rng.below(16) == 0:
        s += ' width="abc"'
    _gen_attrs(rng, c, s)
    s += ">"
    var nest = 0
    if rng.below(40) == 0:
        nest = rng.below(70)
    for _ in range(nest):
        s += "<g>"
    var children = rng.below(5)
    for _ in range(children):
        _gen_node(rng, c, s, 0)
    for _ in range(nest):
        s += "</g>"
    if rng.below(25) != 0:
        s += "</svg>"
    return s^


def _hex(v: UInt64, width: Int) -> String:
    var digits: List[String] = [
        "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
    ]
    var out = String("")
    var x = v
    for _ in range(width):
        var piece = digits[Int(x & 15)]
        piece += out
        out = piece^
        x = x >> 4
    return out


def _bits32(v: Float32) -> String:
    return _hex(UInt64(bitcast[DType.uint32](v)), 8)


def _kind(k: SvgDiagnosticKind) -> String:
    if k == SvgDiagnosticKind.Empty:
        return "Empty"
    if k == SvgDiagnosticKind.LimitExceeded:
        return "LimitExceeded"
    if k == SvgDiagnosticKind.MalformedXml:
        return "MalformedXml"
    if k == SvgDiagnosticKind.DisallowedProlog:
        return "DisallowedProlog"
    if k == SvgDiagnosticKind.DisallowedElement:
        return "DisallowedElement"
    if k == SvgDiagnosticKind.DisallowedAttribute:
        return "DisallowedAttribute"
    if k == SvgDiagnosticKind.DisallowedReference:
        return "DisallowedReference"
    if k == SvgDiagnosticKind.DisallowedEntity:
        return "DisallowedEntity"
    if k == SvgDiagnosticKind.DisallowedCssProperty:
        return "DisallowedCssProperty"
    return "InvalidValue"


def _dash(s: String) -> String:
    if len(s.as_bytes()) == 0:
        return "-"
    return s


def _bool(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def _err_line(i: Int, e: SvgDiagnostic) -> String:
    var element = String("-")
    if e.element:
        element = _dash(e.element.value())
    var attribute = String("-")
    if e.attribute:
        attribute = _dash(e.attribute.value())
    return "d" + String(i) + " err|" + _kind(e.kind) + "|" + element + "|" + attribute + "|" + _dash(e.message)


def main():
    var c = Corpus()
    var rng = Rng(12345)
    for i in range(DOCS):
        var doc = _gen_doc(rng, c)
        var limits = SvgLimits.default()
        if i % 3 == 0:
            limits.max_attrs_per_tag = 4
        var r = sanitize_svg(doc, limits)
        if r[0]:
            ref out = r[0].value()
            print(
                "d" + String(i) + " ok|" + _bits32(out.view) + "|" + _bool(out.animated) + "|"
                + _bool(out.is_color) + "|" + _dash(out.body)
            )
        else:
            print(_err_line(i, r[1].value()))
