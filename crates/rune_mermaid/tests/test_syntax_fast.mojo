# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/syntax_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The five syntax fast-path tests. `capacity()` assertions have no Mojo counterpart and are
dropped; the rest compare against the same reference implementations as the Rust tests."""
from std.testing import TestSuite, assert_true, assert_equal
from rune_mermaid.syntax import (
    clean,
    clean_quoted,
    ends_with_entity,
    eq_byte,
    find_clean_trigger,
    parse_title_rest,
    statements,
    trim_ws,
    _bytes,
    _slice,
    _sub,
    _str,
)


def _ref_replace_quote(s: String) -> String:
    """Rust `s.replace("\\\"", "\"")`."""
    var b = _bytes(s)
    var out = List[UInt8]()
    var k = 0
    while k < len(b):
        if k + 1 < len(b) and b[k] == 92 and b[k + 1] == 34:
            out.append(34)
            k += 2
        else:
            out.append(b[k])
            k += 1
    return _str(out)


def _ref_clean(s0: String) -> String:
    var s = trim_ws(s0)
    var sb = _bytes(s)
    var lo = 0
    var hi = len(sb)
    if hi >= 2 and sb[0] == 96 and sb[hi - 1] == 96:
        var has_inner = False
        for k in range(1, hi - 1):
            if sb[k] == 96:
                has_inner = True
        if not has_inner:
            lo = 1
            hi -= 1
    var r = _sub(sb, lo, hi)
    var n = len(r)
    var out = List[UInt8]()
    var i = 0
    while i < n:
        var c = Int(r[i])
        if c != 60 and c != 35 and c != 38 and c != 92:
            out.append(r[i])
            i += 1
            continue
        var rep: String
        var ln: Int
        var tail = _sub(r, i, n)
        var tl = len(tail)
        if tl >= 4 and tail[0] == 60 and (tail[1] | 32) == 98 and (tail[2] | 32) == 114 and tail[3] == 62:
            rep = "\n"
            ln = 4
        elif tl >= 5 and tail[0] == 60 and (tail[1] | 32) == 98 and (tail[2] | 32) == 114 and tail[3] == 47 and tail[4] == 62:
            rep = "\n"
            ln = 5
        elif tl >= 6 and tail[0] == 60 and (tail[1] | 32) == 98 and (tail[2] | 32) == 114 and tail[3] == 32 and tail[4] == 47 and tail[5] == 62:
            rep = "\n"
            ln = 6
        elif tl >= 2 and tail[0] == 92 and tail[1] == 110:
            rep = "\n"
            ln = 2
        elif _starts(tail, "#quot;") or _starts(tail, "&quot;"):
            rep = "\""
            ln = 6
        elif _starts(tail, "#59;"):
            rep = ";"
            ln = 4
        elif _starts(tail, "#35;"):
            rep = "#"
            ln = 4
        elif _starts(tail, "&amp;"):
            rep = "&"
            ln = 5
        elif _starts(tail, "&lt;"):
            rep = "<"
            ln = 4
        elif _starts(tail, "&gt;"):
            rep = ">"
            ln = 4
        elif _starts(tail, "&apos;") or _starts(tail, "#apos;"):
            rep = "'"
            ln = 6
        else:
            rep = _str(List[UInt8](tail[0:1]))
            ln = 1
        for b in _bytes(rep):
            out.append(b)
        i += ln
    # Rust `out.lines()` (each piece's `\n` terminator dropped), then trim every line, join with `\n`.
    var pieces = List[String]()
    var start = 0
    for k in range(len(out)):
        if out[k] == 10:
            pieces.append(_str(_sub(out, start, k)))
            start = k + 1
    if start < len(out):
        pieces.append(_str(_sub(out, start, len(out))))
    var joined = String("")
    for idx in range(len(pieces)):
        if idx > 0:
            joined += "\n"
        joined += trim_ws(pieces[idx])
    return joined


def _starts(tail: List[UInt8], pat: String) -> Bool:
    var p = _bytes(pat)
    if len(tail) < len(p):
        return False
    for k in range(len(p)):
        if tail[k] != p[k]:
            return False
    return True


def _ref_clean_quoted(s: String) -> String:
    var t = trim_ws(s)
    var tb = _bytes(t)
    if len(tb) >= 2 and tb[0] == 34 and tb[len(tb) - 1] == 34:
        return _ref_clean(_ref_replace_quote(_slice(tb, 1, len(tb) - 1)))
    return _ref_clean(t)


def _ref_statements(line: String) -> List[String]:
    var b = _bytes(line)
    var n = len(b)
    var frags = List[String]()
    var start = 0
    var quoted = False
    var escaped = False
    var brackets = 0
    for i in range(n):
        var c = b[i]
        if escaped:
            escaped = False
            continue
        if quoted:
            if c == 92:
                escaped = True
            elif c == 34:
                quoted = False
            continue
        if c == 34:
            quoted = True
        elif c == 91 or c == 40 or c == 123:
            brackets += 1
        elif c == 93 or c == 41 or c == 125:
            if brackets > 0:
                brackets -= 1
        elif c == 59 and brackets == 0 and not ends_with_entity(_slice(b, start, i)):
            frags.append(_slice(b, start, i))
            start = i + 1
    frags.append(_slice(b, start, n))
    var out = List[String]()
    for f in frags:
        var t = trim_ws(f)
        if len(t.as_bytes()) > 0 and not (len(t.as_bytes()) >= 2 and t.as_bytes()[0] == 37 and t.as_bytes()[1] == 37):
            out.append(t)
    return out^


def _assert_strings_eq(got: List[String], want: List[String], ctx: String) raises:
    assert_equal(len(got), len(want), ctx + " count")
    for k in range(len(got)):
        assert_equal(got[k], want[k], ctx + " item")


def _le64(bs: List[UInt8]) -> UInt64:
    var v: UInt64 = 0
    for k in range(8):
        v |= UInt64(bs[k]) << UInt64(8 * k)
    return v


def _ctrl(cp: Int) -> String:
    return chr(cp)


def test_eq_byte_is_carry_free_across_all_bytes_and_lanes() raises:
    var neighbors: List[UInt8] = [0x00, 0x01, 0x7E, 0x7F, 0x80, 0x81, 0xFE, 0xFF]
    for needle in range(256):
        for fill in neighbors:
            var base = List[UInt8]()
            for _ in range(8):
                base.append(fill)
            var want_base: UInt64 = 0
            if UInt8(needle) == fill:
                want_base = 0x8080_8080_8080_8080
            assert_equal(eq_byte(_le64(base), UInt8(needle)), want_base)
            for lane in range(8):
                var arr = base.copy()
                arr[lane] = UInt8(needle)
                var want = want_base | (UInt64(0x80) << UInt64(lane * 8))
                assert_equal(eq_byte(_le64(arr), UInt8(needle)), want)


def test_find_clean_trigger_matches_scalar_across_alignments() raises:
    var triggers: List[UInt8] = [60, 35, 38, 92, 10]
    for ln in range(25):
        var plain = List[UInt8]()
        for _ in range(ln):
            plain.append(97)
        assert_equal(find_clean_trigger(plain), -1)
        for trig in triggers:
            for pos in range(ln):
                var buf = List[UInt8]()
                for _ in range(ln):
                    buf.append(97)
                buf[pos] = trig
                if pos > 0:
                    buf[pos - 1] = trig + 1
                if pos + 1 < ln:
                    buf[pos + 1] = 0xFF
                assert_equal(find_clean_trigger(buf), pos)


def test_clean_and_clean_quoted_edge_cases_match_reference() raises:
    var cases = List[String]()
    cases.append("")
    cases.append(" ")
    cases.append("   \t\r\n  ")
    cases.append("plain")
    cases.append("plain label longer than sixteen bytes")
    cases.append("café ≈ Cappuccino 🚀")
    cases.append("\"")
    cases.append("\"\"")
    cases.append("\"   \"")
    cases.append("\"plain quoted\"")
    cases.append("\"a\\\"b\"")
    cases.append("\"a\\\\\\\"b\"")
    cases.append("\"a\\\\\\\"\\\"b\"")
    cases.append("\"\\\"")
    cases.append("\"\\\\\"")
    cases.append("\"trailing \\")
    cases.append("trailing \\")
    cases.append("`")
    cases.append("``")
    cases.append("```")
    cases.append("`plain`")
    cases.append("`  padded  `")
    cases.append("`\n`")
    cases.append("` \n `")
    cases.append("`\n  a  <br/>  b  \n`")
    cases.append("`a\n `")
    cases.append("`a\r\n`")
    cases.append("`a\n\r`")
    cases.append("`a\r`")
    cases.append("`a\r<br>`")
    cases.append("`  &amp;  `")
    cases.append("`inner ` backtick`")
    cases.append("  \"  `  a  <br/>  \\\"b\\\"  `  \"  ")
    cases.append("a<br>b<br/>c<br />d<BR>e<Br/>f<bR />g")
    cases.append("a<br >b<br/ >c<br")
    cases.append("<br>")
    cases.append("<br><br>")
    cases.append("<br>a")
    cases.append("a<br>")
    cases.append("a<br><br>")
    cases.append("a   <br>   <br>")
    cases.append("a   <br>   b")
    cases.append("a\r<br>b")
    cases.append("a\r\rb")
    cases.append("a \r\n b")
    cases.append("a \r\n\r\n b")
    cases.append("a\r\n\rb")
    cases.append("a\r\r\nb")
    cases.append("a\\nb")
    cases.append("a\\\\nb")
    cases.append("a\\\\\\nb")
    cases.append("a\\<br>b")
    cases.append("a\\\\<br>b")
    cases.append("a\\\"b")
    cases.append("a\\x")
    cases.append("&amp;&lt;&gt;&quot;&apos;#quot;#apos;#59;#35;")
    cases.append("&amp;lt; &amp;#59; #35;59; &lt;br>")
    cases.append("&AMP; &LT; &GT; &QUOT; &APOS; #QUOT; #APOS;")
    cases.append("&#35; &#x35; &unknown; #unknown; & # <")
    cases.append("a  " + _ctrl(0xA0) + "  <br>  " + _ctrl(0x2003) + "  b")
    cases.append("a" + _ctrl(11) + "b" + _ctrl(12) + "c" + _ctrl(0x85) + "d")
    cases.append("\"`a\\\"b`\"")
    cases.append("\"`a\\nb`\"")
    cases.append("\"\\n\"")
    cases.append("\"\\\\n\"")
    cases.append("\"a\\nb\\r\\n\"")
    cases.append("\"\\\"n\"")
    cases.append("\"\\n\\\"\"")
    cases.append("\"<b\\\"r>\"")
    for s in cases:
        var got = clean(s)
        var want = _ref_clean(s)
        assert_equal(got, want, "clean(" + s + ")")
        var got_q = clean_quoted(s)
        var want_q = _ref_clean_quoted(s)
        assert_equal(got_q, want_q, "clean_quoted(" + s + ")")
    assert_equal(clean(""), "")
    assert_equal(clean("   "), "")
    assert_equal(clean_quoted("\"\""), "")
    var none = parse_title_rest("title   ")
    assert_true(not none)
    var hello = parse_title_rest("title \"Hello \\\"World\\\"\"")
    assert_true(hello)
    assert_equal(hello.value(), "Hello \"World\"")


def test_statements_edge_cases_match_reference() raises:
    var cases = List[String]()
    cases.append("")
    cases.append("   \t\r\n  ")
    cases.append("%% only comment")
    cases.append("  %% indented comment  ")
    cases.append("A --> B")
    cases.append("A --> B\r\n")
    cases.append(";")
    cases.append(";;;")
    cases.append("  ;  ;  ")
    cases.append(" ; %% comment ; ")
    cases.append("A; B; C")
    cases.append("A; ; B;;")
    cases.append("A; %% hidden; B")
    cases.append("A; %% \"quoted; not split\"; B")
    cases.append("%% foo \"bar; baz\"; qux")
    cases.append("A \"%%\"; B")
    cases.append("\"a;b\"; c")
    cases.append("\"a\\\";b\"; c")
    cases.append("\"a\\\\\"; b")
    cases.append("\"a\\\\\\\";b\"; c")
    cases.append("\"unclosed; b")
    cases.append("\"unclosed\\")
    cases.append("\"unclosed;\\")
    cases.append("\"\\é\"; b")
    cases.append("\"\\🚀;still\"; b")
    cases.append("a[b;c]; d")
    cases.append("a(b;c); d")
    cases.append("a{b;c}; d")
    cases.append("a([b;{c}]); d")
    cases.append("a]; b")
    cases.append("a))); b")
    cases.append("a[b; \"c];d\"]; e")
    cases.append("A &amp; B; C")
    cases.append("A &AMP; B; C")
    cases.append("A &lt; B &gt; C &quot; D &apos; E #quot; F #apos; G #59; H #35; I; J")
    cases.append("café; #123456; #1234567; #;")
    cases.append("style A fill:#333; A --> B")
    cases.append("CLASSDEF c fill:#123456; A --> B")
    cases.append("linkStyle 0 stroke:#222; A --> B")
    cases.append("background-color: #1234; A --> B")
    cases.append("style A&amp;B fill:#333; A --> B")
    cases.append("mycolor:#333; ok")
    cases.append("cafécolor:#333; ok")
    cases.append("a\r\n;\r\nb")
    cases.append(_ctrl(0xA0) + ";" + _ctrl(0xA0))
    for line in cases:
        _assert_strings_eq(statements(line), _ref_statements(line), "statements(" + line + ")")


def test_fuzz_clean_and_statements_match_reference() raises:
    var label_tokens = List[String]()
    for tok in [
        "a", "bc", " ", "  ", "\t", "\r", "\n", "\r\n", _ctrl(0xA0), "é", "🚀", "`",
        "\"", "\\", "\\\\", "\\\"", "\\n", "\\\\n", "<", "<br>", "<br/>", "<br />", "<BR>",
        "<Br/>", "<bR />", "<br >", "<br", "#", "#quot;", "#apos;", "#59;", "#35;", "#999;", "&",
        "&amp;", "&lt;", "&gt;", "&quot;", "&apos;", "&amp;lt;", "&amp;#59;", "#35;59;", "&lt;br>",
        "&AMP;", ";",
    ]:
        label_tokens.append(tok)
    var stmt_tokens = List[String]()
    for tok in [
        "A", " --> ", "B", " ", "\t", "\r", "\n", _ctrl(0xA0), "é", ";", ";;", "%%", "\"",
        "\\", "\\\\", "\\\"", "[", "]", "(", ")", "{", "}", "&amp;", "&AMP;", "#quot;", "#59;",
        "#333;", "#123456;", "#1234567;", "#;", "style ", "classDef ", "linkStyle ", "fill:",
        "color:", "background-color: ",
    ]:
        stmt_tokens.append(tok)
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    for _ in range(2000):
        var buf = String("")
        var count = Int(_next_u64(seed) % 18)
        for _ in range(count):
            var idx = Int(_next_u64(seed) % UInt64(len(label_tokens)))
            buf += label_tokens[idx]
        assert_equal(clean(buf), _ref_clean(buf), "fuzz clean(" + buf + ")")
        assert_equal(clean_quoted(buf), _ref_clean_quoted(buf), "fuzz clean_quoted(" + buf + ")")
    for _ in range(1500):
        var buf = String("")
        var count = Int(_next_u64(seed) % 20)
        for _ in range(count):
            var idx = Int(_next_u64(seed) % UInt64(len(stmt_tokens)))
            buf += stmt_tokens[idx]
        _assert_strings_eq(statements(buf), _ref_statements(buf), "fuzz statements(" + buf + ")")


def _next_u64(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
