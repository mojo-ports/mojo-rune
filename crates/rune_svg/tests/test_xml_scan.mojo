# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/scan_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported (no Mojo counterpart; the Mojo scanner finds delimiters with _find_stop and has no
# find_byte2 / find_lt_or_amp): the find_byte2_same_word_ordering_and_boundaries and
# scanner_repeated_dtd_entities_stay_forward_only find_byte2/find_lt_or_amp assertions. Rust Cow
# borrow flags are checked as "decoded or not" (Mojo XmlToken.decoded_text / RawAttrEntry.decoded).
# The empty-needle find_bytes assertion is omitted (find_str has no empty-needle contract).
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.limits import CompileBudget
from rune_svg.svg_bytes import find_str
from rune_svg.xml_entity import _find_byte, decode_xml_text, XmlEntityTable, MAX_ENTITY_DEPTH
from rune_svg.xml_mod import XmlDoc
from rune_svg.xml_scan import RawAttrBuf, XML_CLOSE_TAG, XML_OPEN_TAG, XML_TEXT, XmlScanner


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _collect(input: String, max_bytes: UInt) raises -> List[String]:
    """One string per token: 'O prefix local sc |prefix:local=value#b|o ...', 'C prefix local', 'T b|o text'."""
    var out = List[String]()
    var scanner = XmlScanner(input, max_bytes)
    var attrs = RawAttrBuf()
    while True:
        var tok_opt = scanner.next_token_pooled(attrs)
        if not tok_opt:
            break
        var tok = tok_opt.take()
        if tok.kind == XML_OPEN_TAG:
            var s = "O " + tok.prefix.read(input) + " " + tok.local.read(input) + " " + ("1" if tok.self_closing else "0") + " |"
            for e in attrs.entries:
                var value = e.value(input, attrs.decoded)
                s += e.prefix.read(input) + ":" + e.local.read(input) + "=" + value + "#" + ("o" if e.decoded else "b") + "|"
            out.append(s)
        elif tok.kind == XML_CLOSE_TAG:
            out.append("C " + tok.prefix.read(input) + " " + tok.local.read(input))
        elif tok.kind == XML_TEXT:
            var text = tok.text(input)
            out.append("T " + ("o" if tok.decoded_text else "b") + " " + text)
    return out^


def _eq_tokens(got: List[String], want: List[String]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i], "token " + String(i))


def test_find_byte_offsets_and_lanes() raises:
    var empty = _bytes("")
    assert_equal(_find_byte(Span(empty), 0, 38), len(empty))
    var seven = _bytes("abcdefg")
    assert_equal(_find_byte(Span(seven), 0, 38), len(seven))
    var eight = _bytes("abcdefgh")
    assert_equal(_find_byte(Span(eight), 0, 38), len(eight))

    var needles: List[UInt8] = [38, 60, 62, 34, 0, 127, 128, 255]
    for needle in needles:
        for n in range(1, 21):
            for pos in range(n):
                var buf = List[UInt8](length=n, fill=97)
                buf[pos] = needle
                if pos + 2 < n:
                    buf[pos + 2] = needle
                assert_equal(_find_byte(Span(buf), 0, needle), pos)
            var absent = List[UInt8](length=n, fill=97)
            assert_equal(_find_byte(Span(absent), 0, needle), n)

    var edge: List[UInt8] = [0, 1, 127, 128, 254, 255, 0, 128]
    assert_equal(_find_byte(Span(edge), 0, 0), 0)
    assert_equal(_find_byte(Span(edge), 0, 1), 1)
    assert_equal(_find_byte(Span(edge), 0, 127), 2)
    assert_equal(_find_byte(Span(edge), 0, 128), 3)
    assert_equal(_find_byte(Span(edge), 0, 254), 4)
    assert_equal(_find_byte(Span(edge), 0, 255), 5)


def test_find_bytes_needles() raises:
    assert_equal(find_str("01234567--x-->tail", "-->"), 11)
    assert_equal(find_str("abc]]x]]>end", "]]>"), 6)
    assert_equal(find_str("ab?x?>end", "?>"), 4)
    assert_equal(find_str("short", "longer"), -1)


def test_scanner_tokens_decoded_flags_cdata_comments_pi_and_crlf() raises:
    var svg = (
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        + "<!-- leading comment spanning past eight bytes -->"
        + "<!ELEMENT svg ANY>"
        + "<svg viewBox=\"0 0 24 24\">"
        + "<path d=\"M0 0 L12 12 L24 0 Z\" fill='none' data-note=\"line1\r\nline2\"/>"
        + "<![CDATA[a < b & c \"café\"]]>"
        + "<text title=\"a &amp; &#65; &#x42;\">hello 🚀\r\n</text>"
        + "</svg>"
    )
    var toks = _collect(svg, 4096)
    assert_equal(len(toks), 7)
    assert_equal(toks[1], "O  path 1 |:d=M0 0 L12 12 L24 0 Z#b|:fill=none#b|:data-note=line1\r\nline2#b|")
    assert_equal(toks[2], "T b a < b & c \"café\"")
    assert_equal(toks[3], "O  text 0 |:title=a & A B#o|")
    assert_equal(toks[4], "T b hello 🚀\r\n")

    var entities = XmlEntityTable()
    var expanded: UInt = 0
    assert_equal(decode_xml_text("a\r\nb\rc\td", entities, 1024, expanded), "a\r\nb\rc\td")
    assert_equal(expanded, UInt(0))

    var bad: List[String] = [
        "<!-- unterminated", "<![CDATA[unterminated", "<?pi unterminated",
        "<!ELEMENT unterminated", "<svg a=\"unterminated>",
    ]
    for b in bad:
        var raised = False
        try:
            _ = _collect(b, 1024)
        except:
            raised = True
        assert_true(raised, "expected error for " + b)


def test_scanner_dtd_entity_expansion_depth_and_budget() raises:
    var svg = (
        "<!DOCTYPE svg ["
        + "<!ENTITY box \"<rect w='10'/>\">"
        + "<!ENTITY box \"<ignored/>\">"
        + "<!ENTITY label \"café &amp; tea\">"
        + "]><svg title=\"&label;\">&box;pre&amp;mid&label;post</svg>"
    )
    var toks = _collect(svg, 4096)
    _eq_tokens(
        toks,
        [
            "O  svg 0 |:title=café & tea#o|",
            "O  rect 1 |:w=10#b|",
            "T o pre&mid",
            "T o café & tea",
            "T b post",
            "C  svg",
        ],
    )

    var at_limit = String("<!DOCTYPE svg [")
    for i in range(MAX_ENTITY_DEPTH):
        if i + 1 == MAX_ENTITY_DEPTH:
            at_limit += "<!ENTITY e" + String(i) + " \"ok\">"
        else:
            at_limit += "<!ENTITY e" + String(i) + " \"&e" + String(i + 1) + ";\">"
    at_limit += "]><svg>&e0;</svg>"
    var ok_toks = _collect(at_limit, 4096)
    var found_ok = False
    for t in ok_toks:
        if t == "T b ok" or t == "T o ok":
            found_ok = True
    assert_true(found_ok, "exact MAX_ENTITY_DEPTH allowed")

    var over = String("<!DOCTYPE svg [")
    for i in range(MAX_ENTITY_DEPTH + 1):
        if i + 1 == MAX_ENTITY_DEPTH + 1:
            over += "<!ENTITY e" + String(i) + " \"ok\">"
        else:
            over += "<!ENTITY e" + String(i) + " \"&e" + String(i + 1) + ";\">"
    over += "]><svg>&e0;</svg>"
    var depth_raised = False
    try:
        _ = _collect(over, 4096)
    except err:
        depth_raised = True
        assert_true(String(err).find("depth").value() >= 0, "depth message: " + String(err))
    assert_true(depth_raised)

    var over_budget = "<!DOCTYPE svg [<!ENTITY big \"0123456789\">]><svg>&big;&big;</svg>"
    var budget_raised = False
    try:
        _ = _collect(over_budget, 15)
    except err:
        budget_raised = True
        assert_true(String(err).find("budget").value() >= 0, "budget message: " + String(err))
    assert_true(budget_raised)

    var wide = String("<svg")
    for i in range(12):
        wide += " a" + String(i) + "=\"v" + String(i) + "\""
    wide += ">"
    for _ in range(20):
        wide += "<g>"
    for _ in range(20):
        wide += "</g>"
    wide += "</svg>"
    var budget = CompileBudget.root()
    var doc = XmlDoc.parse(wide, budget)
    var a11 = doc.attr(doc.root, "a11")
    assert_true(Bool(a11))
    assert_equal(a11.value(), "v11")


def test_scanner_repeated_dtd_entities_stay_forward_only() raises:
    var sample = "ab&x;&x;<end>"
    assert_equal(find_str(sample, "<"), 8)

    var repeated = String("<!DOCTYPE svg [<!ENTITY x \"a\">]><svg><text>")
    for _ in range(2000):
        repeated += "&x;"
    repeated += "</text></svg>"
    var rep_toks = _collect(repeated, 16384)
    var joined = String("")
    for t in rep_toks:
        if t.startswith("T b ") or t.startswith("T o "):
            joined += t[byte=4:]
    var want = String("")
    for _ in range(2000):
        want += "a"
    assert_equal(joined, want)

    var interleaved = "<!DOCTYPE svg [<!ENTITY x \"ab\">]><svg><text>0&amp;1&x;2&amp;&x;&amp;3</text></svg>"
    var mix = _collect(interleaved, 4096)
    var runs = List[String]()
    for t in mix:
        if t.startswith("T "):
            runs.append(t)
    _eq_tokens(runs, ["T o 0&1", "T b ab", "T o 2&", "T b ab", "T o &3"])

    var no_dtd = _collect("<svg><text>0&amp;1&lt;2</text></svg>", 1024)
    assert_equal(no_dtd[2], "T o 0&1<2")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
