# Golden driver: prints the same admit_icon_svg results as golden/svg_sanitize_validate/probe.rs.
from std.memory import bitcast
from rune_core.svg_sanitize.mod import admit_icon_svg
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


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


def _cases() -> List[String]:
    return [
        """<svg viewBox="0 0 24 24"><path d="M0 0L24 24"/></svg>""",
        """<svg viewBox="0 0 16 16" fill="#ff0000"><circle cx="8" cy="8" r="4"/></svg>""",
        """<svg width="16" height="16"><rect width="8" height="8"/></svg>""",
        """<svg width="16px" height="16px" viewBox="0 0 16 16"><path d="M1 1h2v2H1z"/></svg>""",
        """<svg viewBox="0 0 16 8"><path d="M0 0"/></svg>""",
        """<svg viewBox="2 3 10 10"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><animate attributeName="opacity" from="0" to="1" dur="1s"/></svg>""",
        """<svg viewBox="0 0 16 16"><script>x</script></svg>""",
        """<svg viewBox="0 0 16 16" onload="x()"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" fill="url(#g)"/></svg>""",
        """<svg viewBox="0 0 16 16"><image href="a.png"/></svg>""",
        """<svg viewBox="0 0 16 16" style="fill: red"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16" style="behavior: url(x)"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0 L 1e400 2"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0 Q1 1"/></svg>""",
        """<svg viewBox="0 0 16 16"><g transform="rotate(45)"><path d="M0 0"/></g></svg>""",
        """<svg viewBox="0 0 16 16"><g transform="scale(1e9)"><path d="M0 0"/></g></svg>""",
        """<svg viewBox="0 0 16 16"><title>t</title><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><metadata>m</metadata><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><defs><path id="a" d="M0 0"/></defs></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" stroke-dasharray="1 2 3"/></svg>""",
        """<svg viewBox="0 0 16 16"><polyline points="0,0 1,1 2"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" preserveAspectRatio="xMidYMid meet"/></svg>""",
        """<svg viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" fill="none"/><set attributeName="fill" to="red" begin="0s"/></svg>""",
        """<svg viewBox="0 0 16 16"><foreignObject/></svg>""",
        """<svg viewBox="0 0 16 16"><use href="#a"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" stroke="#abc" stroke-width="2"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" opacity="0.5" fill-rule="evenodd"/></svg>""",
        """<svg viewBox="0 0 16 16"><path d="M0 0" class="x"/></svg>""",
        """<svg viewBox="0 0 16 16"><g><g><g><path d="M0 0"/></g></g></g></svg>""",
        """<svg viewBox="0 0 -1 16"><path d="M0 0"/></svg>""",
        """<svg width="abc"><path d="M0 0"/></svg>""",
        """<svg viewBox="0 0 16 16" width="16" height="8"><path d="M0 0"/></svg>""",
        """<path d="M0 0"/>""",
        """<svg></svg>""",
    ]


def _err_line(i: Int, e: SvgDiagnostic) -> String:
    var element = String("-")
    if e.element:
        element = _dash(e.element.value())
    var attribute = String("-")
    if e.attribute:
        attribute = _dash(e.attribute.value())
    return "d" + String(i) + " err|" + _kind(e.kind) + "|" + element + "|" + attribute + "|" + _dash(e.message)


def _lcg_next(mut s: UInt64) -> Int:
    s = (s * 1103515245 + 12345) & 0x7FFFFFFF
    return Int(s >> 8)


def _pick(mut s: UInt64, list: List[String]) -> String:
    return list[_lcg_next(s) % len(list)]


def _generated_cases() -> List[String]:
    # Same generator as generated_cases() in probe.rs: 1000 structured SVG documents.
    var viewboxes: List[String] = [
        "0 0 16 16", "0 0 24 24", "0 0 -1 16", "2 3 10 10", "0 0 16 8", "abc", "0 0 1e400 2", "0 0",
    ]
    var sizes: List[String] = ["", "16", "16px", "8", "1e9", "abc"]
    var extras: List[String] = [
        "", "fill='#ff0000'", "onload='x()'", "style='fill: red'", "style='behavior: url(x)'",
        "xmlns='http://www.w3.org/2000/svg'", "class='x'", "stroke='#abc'", "opacity='0.5'",
        "preserveAspectRatio='xMidYMid meet'",
    ]
    var kids: List[String] = [
        "<path d='M0 0'/>", "<path d='M0 0L24 24'/>", "<path d='M0 0 Q1 1'/>",
        "<path d='M0 0' fill='url(#g)'/>", "<path d='M0 0 L 1e400 2'/>",
        "<circle cx='8' cy='8' r='4'/>", "<rect width='8' height='8'/>", "<script>x</script>",
        "<image href='a.png'/>", "<use href='#a'/>", "<title>t</title>",
        "<animate attributeName='opacity' from='0' to='1' dur='1s'/>",
        "<polyline points='0,0 1,1 2'/>", "<foreignObject/>", "<defs><path id='a' d='M0 0'/></defs>",
        "<g transform='rotate(45)'><path d='M0 0'/></g>",
        "<g transform='scale(1e9)'><path d='M0 0'/></g>", "<metadata>m</metadata>",
    ]
    var out = List[String]()
    var s = UInt64(1)
    for _ in range(1000):
        var doc = String("<svg viewBox='") + _pick(s, viewboxes) + "'"
        var w = _pick(s, sizes)
        if len(w.as_bytes()) > 0:
            doc += " width='" + w + "'"
        var h = _pick(s, sizes)
        if len(h.as_bytes()) > 0:
            doc += " height='" + h + "'"
        var extra = _pick(s, extras)
        if len(extra.as_bytes()) > 0:
            doc += " " + extra
        doc += ">"
        var n = 1 + _lcg_next(s) % 3
        for _ in range(n):
            doc += _pick(s, kids)
        doc += "</svg>"
        out.append(doc)
    return out^


def _emit(i: Int, doc: String):
    var r = admit_icon_svg(doc)
    if r[0]:
        ref out = r[0].value()
        print(
            "d" + String(i) + " ok|" + _bits32(out.view) + "|" + _bool(out.animated) + "|"
            + _bool(out.is_color) + "|" + _dash(out.body)
        )
    else:
        print(_err_line(i, r[1].value()))


def main():
    var cases = _cases()
    for i in range(len(cases)):
        _emit(i, cases[i])
    var gen = _generated_cases()
    for j in range(len(gen)):
        _emit(len(cases) + j, gen[j])
