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


def main():
    var cases = _cases()
    for i in range(len(cases)):
        _run_doc(i, cases[i][0], cases[i][1])
