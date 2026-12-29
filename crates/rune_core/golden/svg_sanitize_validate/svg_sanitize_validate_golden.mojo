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


def main():
    var cases = _cases()
    for i in range(len(cases)):
        var r = admit_icon_svg(cases[i])
        if r[0]:
            ref out = r[0].value()
            print(
                "d" + String(i) + " ok|" + _bits32(out.view) + "|" + _bool(out.animated) + "|"
                + _bool(out.is_color) + "|" + _dash(out.body)
            )
        else:
            print(_err_line(i, r[1].value()))
