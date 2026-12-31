# Golden driver: prints the same scan.mojo token stream as golden/svg_sanitize_scan/probe.rs.
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.scratch import RawAttrBuf
from rune_core.svg_sanitize.scan import scanner_next_token
from rune_core.svg_sanitize.shared_types_57_13 import Scanner, Token, TokenKind
from rune_core.svg_sanitize.values import SvgFail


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


def _cases() -> List[Tuple[String, Int]]:
    return [
        ("<svg/>", 4),
        ("<svg a=\"1\" b='two'></svg>", 4),
        ("\ufeff<svg/>", 4),
        ("\ufeff\ufeff<svg/>", 4),
        ("<?xml version=\"1.0\"?><svg/>", 4),
        ("<?xml version='1.0' encoding='UTF-8' standalone='yes'?><svg/>", 4),
        ("<?xml version=\"1.1\" encoding=\"us-ascii\"?><svg/>", 4),
        ("<?xml version=\"2.0\"?><svg/>", 4),
        ("<?xml encoding=\"utf-8\"?><svg/>", 4),
        ("<?xml version=\"1.0\" encoding=\"latin1\"?><svg/>", 4),
        ("<?xml-stylesheet href=\"a.css\"?><svg/>", 4),
        ("<?pi x?><svg/>", 4),
        ("<?xml version=\"1.0\"", 4),
        ("  <?xml version=\"1.0\"?><svg/>", 4),
        ("text<?xml version=\"1.0\"?><svg/>", 4),
        ("<!-- note --><svg/>", 4),
        ("<!-- a -- b --><svg/>", 4),
        ("<!-- x--->", 4),
        ("<!-- unterminated", 4),
        ("<!-- c --><?xml version=\"1.0\"?><svg/>", 4),
        ("<!DOCTYPE svg><svg/>", 4),
        ("<svg><![CDATA[x]]></svg>", 4),
        ("<svg>&amp;&lt;&gt;</svg>", 4),
        ("<svg a=\"&amp;&lt;&quot;&apos;&gt;\"/>", 4),
        ("<svg a=\"&lt;\"/>", 4),
        ("<svg a=\"&foo;\"/>", 4),
        ("<svg a=\"&amp\"/>", 4),
        ("<svg a=\"&#x41;\"/>", 4),
        ("<svg><text>a &amp; b</text></svg>", 4),
        ("<svg a=\"x<y\"/>", 4),
        ("<svg a=x/>", 4),
        ("<svg a/>", 4),
        ("<svg a=\"1\" a=\"2\"/>", 4),
        ("<svg a=\"1\"b=\"2\"/>", 4),
        ("<svg a=\"1\"", 4),
        ("<svg a=\"1>", 4),
        ("<svg/ >", 4),
        ("<svg></ svg>", 4),
        ("</a b>", 4),
        ("</a<b>", 4),
        ("<1svg/>", 4),
        ("<svg:rect a=\"1\"/>", 4),
        ("<svg a=\"1\" b = \"2\" c='3'/>", 4),
        ("<svg a=\"1\"\n b=\"2\"/>", 4),
        ("<svg a=\"\"/>", 4),
        ("<svg>", 4),
        ("<svg>text", 4),
        ("<svg>caf\u00e9 \u65e5</svg>", 4),
        ("<svg a=\"x>y\" b='say \"hi\"'/>", 4),
        ("<path <!-- x --> d=\"M0 0\"/>", 4),
        ("<pa<!-- x -->th/>", 4),
        ("<svg a=\"1\" b=\"2\" c=\"3\"/>", 2),
        ("<svg a=\"1\" b=\"2\"/>", 2),
        ("<svg a=\"1\" b=\"2\" c=\"3\" d=\"4\" e=\"5\"/>", 4),
        ("<a>text &amp; <b/></a>", 4),
        ("<svg><g></g></svg>", 4),
        ("<svg/>\n", 4),
    ]


def _run_doc(i: Int, doc: String, max_attrs: Int):
    var pre = "d" + String(i) + " "
    var sc = Scanner.new(doc, max_attrs)
    var attrs = RawAttrBuf()
    var tok = Token.text(String(""))
    var eof = False
    for _ in range(1000):
        var f = scanner_next_token(sc, attrs, tok, eof)
        if f:
            print(pre + "err|" + _kind(f.kind) + "|" + _dash(f.element) + "|" + _dash(f.attribute) + "|" + f.message)
            return
        if eof:
            print(pre + "eof")
            return
        if tok.kind == TokenKind.Open:
            var line = pre + "open|" + tok.name + "|"
            if tok.self_closing:
                line += "true"
            else:
                line += "false"
            for j in range(len(attrs.names)):
                line += "|" + attrs.names[j] + "=" + attrs.values[j]
            print(line)
        elif tok.kind == TokenKind.Close:
            print(pre + "close|" + tok.name)
        else:
            print(pre + "text|" + tok.name)
    print(pre + "overflow")


def _frags() -> List[String]:
    var f = List[String]()
    f.append("<svg")
    f.append(">")
    f.append("/>")
    f.append("</svg>")
    f.append(" ")
    f.append("a")
    f.append("=")
    f.append(";")
    f.append("1")
    f.append("x")
    f.append("&amp;")
    f.append("&lt;")
    f.append("&foo;")
    f.append("&#x41;")
    f.append("&amp")
    f.append("<!--")
    f.append("-->")
    f.append("<?xml")
    f.append("?>")
    f.append("<![CDATA[")
    f.append("]]>")
    f.append("<!DOCTYPE")
    f.append("<g>")
    f.append("</g>")
    f.append("<path")
    f.append("d=M0")
    f.append("version=1.0")
    f.append("encoding=utf-8")
    f.append("<")
    f.append("</")
    f.append("~")
    f.append("text")
    f.append("xlink:href=#a")
    f.append("style=fill:red")
    f.append("<text>")
    f.append("</text>")
    f.append("b=two")
    f.append("|")
    f.append("<1")
    f.append("/")
    f.append("--")
    f.append("?")
    return f^


def _lcg_next(mut s: UInt64) -> Int:
    s = (s * 1103515245 + 12345) & 0x7FFFFFFF
    return Int(s >> 8)


def _generated_cases() -> List[Tuple[String, Int]]:
    # Same generator as generated_cases() in probe.rs: 1000 documents, 1 to 8 fragments each.
    var frags = _frags()
    var out = List[Tuple[String, Int]]()
    var s = UInt64(1)
    for _ in range(1000):
        var n = 1 + _lcg_next(s) % 8
        var doc = String("")
        for _ in range(n):
            doc += frags[_lcg_next(s) % len(frags)]
        var max_attrs = 4
        if _lcg_next(s) % 2 != 0:
            max_attrs = 2
        out.append((doc, max_attrs))
    return out^


def main():
    var cases = _cases()
    for i in range(len(cases)):
        _run_doc(i, cases[i][0], cases[i][1])
    var gen = _generated_cases()
    for j in range(len(gen)):
        _run_doc(len(cases) + j, gen[j][0], gen[j][1])
