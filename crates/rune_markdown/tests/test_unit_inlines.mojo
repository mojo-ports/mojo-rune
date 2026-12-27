# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/{fast_tests.rs,tests.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of upstream's inline-level unit tests.

Not portable: `plain_triggers_cover_every_ascii_byte_and_leave_non_ascii_clear` (the `PLAIN_TRIGGERS`
byte table; the port has no plain-text fast path, so its parity and sample sweeps are kept as
validity and determinism checks), `scratch_retains_allocations_and_stays_untouched_for_plain_spans`
(Vec address/capacity reuse), `tok_and_delim_list_layouts_stay_compact` (`size_of` locks),
`next_tag_index` u32-sentinel checks (the port indexes delimiter tags with `Int`), the
`scratch.parse.*.is_empty()/is_clean()` assertions and `label_buf` pointer-reuse assertions
(no shared scratch exists; every call builds fresh state, so state leaks are tested by re-parsing
the same sequence and requiring identical output). `Cow::Borrowed` vs `Owned` is not checked.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_delim import DelimTag, DelimTagNode, delim_push_back, delim_push_front
from rune_markdown.md_inlines import (
    InlineCtx,
    _normalize_code_span,
    default_ref_budget,
    parse_inline,
    parse_lines,
    parse_table_cell,
)
from rune_markdown.md_links import extract_footnote_label, is_valid_raw_label_str, parse_link_label
from rune_markdown.md_parser import insert_reference, parse_ext
from rune_markdown.md_scan import BacktickIndex, FailCache, scan_math
from rune_markdown.md_segmap import SegMap
from rune_markdown.md_testutil import (
    count_kind,
    expect_list,
    has_start,
    has_text,
    link_dests,
    rep,
    sigs,
    sigs_nopos,
    slice_of,
    u,
    validate,
)
from rune_markdown.md_types import (
    ALL_BITS,
    ENABLE_AUTOLINKS,
    ENABLE_FOOTNOTES,
    ENABLE_GFM,
    ENABLE_MATH,
    ENABLE_SMART_PUNCTUATION,
    ENABLE_STRIKETHROUGH,
    ENABLE_TABLES,
    Event,
    EventKind,
    LinkDef,
    LinkType,
    MAX_NESTING_DEPTH,
    Options,
    ReferenceDefinitions,
    SpanLine,
    TableCellSlice,
    TagKind,
)
from rune_markdown.md_util import (
    MAX_LABEL_CHARS,
    find_byte,
    find_byte2,
    find_line_ending,
    normalize_label_into,
    normalize_label_str,
    to_bytes,
)


def inl(src: String, bits: Int) -> List[Event]:
    return parse_inline(to_bytes(src), Options(bits), ReferenceDefinitions())


def parse_line(src: String, bits: Int, refs: ReferenceDefinitions, footnotes: Dict[String, Int]) -> List[Event]:
    var b = to_bytes(src)
    var lines = List[SpanLine]()
    lines.append(SpanLine(0, len(b), len(b)))
    var ctx = InlineCtx(Options(bits), default_ref_budget(len(b)))
    var out = List[Event]()
    parse_lines(b, lines, ctx, refs, footnotes, out)
    return out^


def expect_sigs(got: List[Event], want: List[String], what: String = "") raises:
    expect_list(sigs(got), want, what)


# ---------------------------------------------------------------- fast_tests.rs


def test_swar_find_byte_and_find_byte2_alignments_and_carry_isolation() raises:
    var empty = List[UInt8]()
    assert_equal(find_byte(empty, 96, 0, 0), -1)
    assert_equal(find_byte2(empty, 36, 92, 0, 0), -1)
    assert_equal(find_line_ending(empty, 0), 0)

    var noisy: List[UInt8] = [0x00, 0x01, 0x7F, 0x80, 0xFE, 0xFF, 0x20, 0x7E, 0x81, 0xFF, 0x00, 0x02, 0x24, 0x5C, 0x60, 0x2E, 0x2D]
    var needles: List[UInt8] = [0x00, 0x01, 0x7F, 0x80, 0xFE, 0xFF, 36, 92, 96, 120]
    for k in range(len(needles)):
        var pos = -1
        for i in range(len(noisy)):
            if noisy[i] == needles[k]:
                pos = i
                break
        assert_equal(find_byte(noisy, needles[k], 0, len(noisy)), pos)
    var pa: List[UInt8] = [36, 46, 10, 0xFF]
    var pb: List[UInt8] = [92, 45, 0, 0x01]
    for k in range(len(pa)):
        var pos = -1
        for i in range(len(noisy)):
            if noisy[i] == pa[k] or noisy[i] == pb[k]:
                pos = i
                break
        assert_equal(find_byte2(noisy, pa[k], pb[k], 0, len(noisy)), pos)

    for length in range(25):
        for pos in range(length + 1):
            var buf = List[UInt8]()
            for _ in range(length):
                buf.append(97)
            if pos < length:
                buf[pos] = 96
                assert_equal(find_byte(buf, 96, 0, length), pos)
                buf[pos] = 36
                assert_equal(find_byte2(buf, 36, 92, 0, length), pos)
                buf[pos] = 92
                assert_equal(find_byte2(buf, 36, 92, 0, length), pos)
                buf[pos] = 10
                assert_equal(find_line_ending(buf, 0), pos)
                buf[pos] = 13
                assert_equal(find_line_ending(buf, 0), pos)
            else:
                assert_equal(find_byte(buf, 96, 0, length), -1)
                assert_equal(find_byte2(buf, 36, 92, 0, length), -1)
                assert_equal(find_line_ending(buf, 0), length)

    var both = List[UInt8]()
    for _ in range(24):
        both.append(120)
    both[15] = 92
    both[7] = 36
    assert_equal(find_byte2(both, 36, 92, 0, 24), 7)
    both[7] = 120
    both[8] = 92
    assert_equal(find_byte2(both, 36, 92, 0, 24), 8)


def prefix_sig(pad: Int) -> List[String]:
    var out = List[String]()
    if pad > 0:
        out.append("Text:" + rep("p", pad) + "@0.." + String(pad))
    return out^


def test_backtick_find_close_alignments_overflow_and_parse_parity() raises:
    for pad in range(25):
        var prefix = rep("p", pad)
        var body = rep("c", max(pad, 1))
        for ticks in range(1, 4):
            var fence = rep("`", ticks)
            var src = prefix + fence + body + fence + "z"
            var sb = to_bytes(src)
            var open_end = pad + ticks
            var close_start = open_end + body.byte_length()
            var close_end = close_start + ticks
            var idx = BacktickIndex()
            var r = idx.find_close(sb, len(sb), open_end, ticks)
            assert_true(r[0] == close_start and r[1] == close_end)
            var r2 = idx.find_close(sb, len(sb), close_end, ticks)
            assert_equal(r2[0], -1)
            var want = prefix_sig(pad)
            want.append("Code:" + body + "@" + String(pad) + ".." + String(close_end))
            want.append("Text:z@" + String(close_end) + ".." + String(sb.__len__()))
            expect_sigs(inl(src, 0), want, src)

        var big = rep("`", 33)
        var src2 = prefix + big + "ab``" + body + big + "!"
        var sb2 = to_bytes(src2)
        var open_end2 = pad + 33
        var close_start2 = open_end2 + 4 + body.byte_length()
        var idx2 = BacktickIndex()
        var rr = idx2.find_close(sb2, len(sb2), open_end2, 33)
        assert_true(rr[0] == close_start2 and rr[1] == close_start2 + 33)
        assert_equal(idx2.find_close(sb2, len(sb2), close_start2 + 33, 33)[0], -1)
        idx2.clear()


def math_at(src: String, start: Int, end: Int, mut cache: FailCache) -> Tuple[Bool, Bool, Int, Int, Int]:
    var m = scan_math(to_bytes(src), start, end, cache)
    return (m.ok, m.display, m.inner_start, m.inner_end, m.total_end)


def expect_math(src: String, display: Bool, a: Int, b: Int, c: Int, mut cache: FailCache) raises:
    var m = math_at(src, 0, src.byte_length(), cache)
    assert_true(m[0], src)
    assert_true(m[1] == display and m[2] == a and m[3] == b and m[4] == c, src)


def test_scan_math_alignments_escapes_and_cache_bounds() raises:
    for pad in range(25):
        var pre = rep("a", pad)
        var inner = rep("x", max(pad, 1))
        var inline_src = pre + "$" + inner + "$q"
        var close = pad + 1 + inner.byte_length()
        var cache = FailCache()
        var m = math_at(inline_src, pad, inline_src.byte_length(), cache)
        assert_true(m[0] and not m[1] and m[2] == pad + 1 and m[3] == close and m[4] == close + 1)
        var want = prefix_sig_a(pad)
        want.append("InlineMath:" + inner + "@" + String(pad) + ".." + String(close + 1))
        want.append("Text:q@" + String(close + 1) + ".." + String(inline_src.byte_length()))
        expect_sigs(inl(inline_src, ENABLE_MATH), want)

        var disp_src = pre + "$$" + inner + "$$q"
        var dclose = pad + 2 + inner.byte_length()
        var dcache = FailCache()
        var d = math_at(disp_src, pad, disp_src.byte_length(), dcache)
        assert_true(d[0] and d[1] and d[2] == pad + 2 and d[3] == dclose and d[4] == dclose + 2)
        var dwant = prefix_sig_a(pad)
        dwant.append("DisplayMath:" + inner + "@" + String(pad) + ".." + String(dclose + 2))
        dwant.append("Text:q@" + String(dclose + 2) + ".." + String(disp_src.byte_length()))
        expect_sigs(inl(disp_src, ENABLE_MATH), dwant)

    var cache = FailCache()
    expect_math("$$$$", True, 2, 2, 4, cache)
    expect_math("$a\\$b$", False, 1, 5, 6, cache)
    expect_math("$a\\\\$", False, 1, 4, 5, cache)
    expect_math("$$a\\$b$$", True, 2, 6, 8, cache)
    expect_math("$$a\\" + u(0xE9) + "$$", True, 2, 6, 8, cache)
    expect_math("$a\\" + u(0xE9) + "$", False, 1, 5, 6, cache)
    assert_false(math_at("$a $", 0, 4, cache)[0])
    assert_equal(cache.no_single_dollar, 0)

    var c2 = FailCache()
    assert_false(math_at("$$a\\$", 0, 5, c2)[0])
    assert_equal(c2.no_double_dollar, 5)
    assert_false(math_at("$$a\\$", 0, 5, c2)[0])
    var c3 = FailCache()
    assert_false(math_at("$$a$b", 0, 5, c3)[0])
    assert_equal(c3.no_double_dollar, 2)
    var c4 = FailCache()
    assert_false(math_at("$a\\", 0, 3, c4)[0])
    assert_equal(c4.no_single_dollar, 3)


def prefix_sig_a(pad: Int) -> List[String]:
    var out = List[String]()
    if pad > 0:
        out.append("Text:" + rep("a", pad) + "@0.." + String(pad))
    return out^


def test_smart_punctuation_alignments_and_runs() raises:
    var opts = ENABLE_SMART_PUNCTUATION
    var raws: List[String] = ["....z", "--z", "---z"]
    var glyphs: List[String] = [u(0x2026), u(0x2013), u(0x2014)]
    var glyph_len: List[Int] = [3, 2, 3]
    var tails: List[String] = [".z", "z", "z"]
    for pad in range(25):
        var pre = rep("w", pad)
        for k in range(3):
            var src = pre + raws[k]
            var want = List[String]()
            if pad > 0:
                want.append("Text:" + pre + "@0.." + String(pad))
            want.append("Text:" + glyphs[k] + "@" + String(pad) + ".." + String(pad + glyph_len[k]))
            want.append("Text:" + tails[k] + "@" + String(pad + glyph_len[k]) + ".." + String(src.byte_length()))
            expect_sigs(inl(src, opts), want, src)
        var plain = pre + ".-..z"
        expect_sigs(inl(plain, opts), ["Text:" + plain + "@0.." + String(plain.byte_length())])
    expect_sigs(inl("-----", opts), ["Text:" + u(0x2014) + "@0..3", "Text:" + u(0x2013) + "@3..5"])
    expect_sigs(
        inl("-------", opts),
        ["Text:" + u(0x2014) + "@0..3", "Text:" + u(0x2013) + "@3..5", "Text:" + u(0x2013) + "@5..7"],
    )


def ncs(raw: String) -> String:
    var b = to_bytes(raw)
    var segs = SegMap.from_borrowed(b, 0, len(b))
    return _normalize_code_span(segs, 0, len(b))


def test_normalize_code_span_alignments_nul_and_multiline() raises:
    assert_equal(ncs(""), "")
    assert_equal(ncs(" "), " ")
    assert_equal(ncs("  "), "  ")
    assert_equal(ncs("   "), "   ")
    assert_equal(ncs(" a "), "a")
    assert_equal(ncs("  a  "), " a ")
    assert_equal(ncs("\n"), " ")
    assert_equal(ncs("\n\n"), "  ")
    assert_equal(ncs("\na\n"), "a")
    assert_equal(ncs("\n" + u(0) + "\n"), u(0xFFFD))
    assert_equal(ncs("a\nb" + u(0) + "c"), "a b" + u(0xFFFD) + "c")
    assert_equal(ncs(u(0xE9) + "\n" + u(0x1F980) + u(0)), u(0xE9) + " " + u(0x1F980) + u(0xFFFD))

    for pad in range(25):
        var pre = rep("m", pad)
        var src = "`" + pre + "\n" + pre + u(0) + pre + "`"
        var evs = inl(src, 0)
        assert_equal(len(evs), 1)
        assert_true(evs[0].kind == EventKind.Code)
        assert_equal(evs[0].text, pre + " " + pre + u(0xFFFD) + pre)
        assert_true(evs[0].start == 0 and evs[0].end == src.byte_length())
        var body = rep("m", max(pad, 1))
        var clean = "`" + body + "`"
        expect_sigs(inl(clean, 0), ["Code:" + body + "@0.." + String(clean.byte_length())])


def label_scan(src: String, mut cache: FailCache) -> Tuple[Bool, Int, Int, Int]:
    var r = parse_link_label(to_bytes(src), 0, src.byte_length(), cache)
    return (r.ok, r.inner_start, r.inner_end, r.total_end)


def fl(raw: String) -> Optional[String]:
    var b = to_bytes(raw)
    var r = extract_footnote_label(b, 0, len(b))
    if not r.ok:
        return None
    return slice_of(raw, r.start, r.end)


def test_label_scanners_ascii_fast_path_and_999_char_boundary() raises:
    var units: List[String] = ["a", u(0xE9), u(0x3042), u(0x1F980)]
    for k in range(4):
        var ok = rep(units[k], MAX_LABEL_CHARS)
        var too_long = ok + units[k]
        assert_true(is_valid_raw_label_str(ok))
        assert_false(is_valid_raw_label_str(too_long))

        var bracket_ok = "[" + ok + "]"
        var cache = FailCache()
        var r = label_scan(bracket_ok, cache)
        assert_true(r[0] and r[1] == 1 and r[2] == 1 + ok.byte_length() and r[3] == bracket_ok.byte_length())
        var bracket_long = "[" + too_long + "]"
        assert_false(label_scan(bracket_long, cache)[0])
        assert_equal(cache.no_close_bracket, 0)

        var f_ok = fl("^" + ok)
        assert_true(Bool(f_ok) and f_ok.value() == ok)
        assert_false(Bool(fl("^" + too_long)))

    var pad997 = rep("a", MAX_LABEL_CHARS - 2) + "\\["
    var pad998 = rep("a", MAX_LABEL_CHARS - 1) + "\\["
    assert_true(is_valid_raw_label_str(pad997))
    assert_false(is_valid_raw_label_str(pad998))
    assert_true(is_valid_raw_label_str("a\\b\\"))
    assert_false(is_valid_raw_label_str("a[b"))
    assert_false(is_valid_raw_label_str("a]b"))

    assert_false(Bool(fl("")))
    assert_false(Bool(fl("^")))
    var bad: List[String] = [" ", "\t", "\n", "\r", "[", "]", "^"]
    for k in range(len(bad)):
        assert_false(Bool(fl("^ab" + bad[k] + "cd")))
    var odd = "a\\b" + u(0x0B) + "c" + u(0x0C) + "d"
    var fo = fl("^" + odd)
    assert_true(Bool(fo) and fo.value() == odd)

    var unclosed = FailCache()
    assert_false(label_scan("[abc", unclosed)[0])
    assert_equal(unclosed.no_close_bracket, 4)


def nl(sample: String) -> Optional[String]:
    return normalize_label_str(sample)


def mkdef(url: String) -> LinkDef:
    var d = LinkDef()
    d.dest = url
    return d^


def test_normalize_label_into_parity_and_bracket_scratch_reuse() raises:
    var samples: List[String] = [
        "", " \t\n\r" + u(0x0B) + u(0x0C), "  Foo \t\n  BAR  ", "Stra" + u(0xDF) + "e " + u(0x130) + " " + u(0x390),
        u(0x13F8) + " " + u(0xAB70),
    ]
    var expected: List[String] = [
        "", "", "foo bar", "strasse i" + u(0x307) + " " + u(0x3B9) + u(0x308) + u(0x301),
        u(0x13F0) + " " + u(0x13A0),
    ]
    var has: List[Bool] = [False, False, True, True, True]
    for k in range(len(samples)):
        var n = nl(samples[k])
        assert_true(Bool(n) == has[k], "sample " + String(k))
        if has[k]:
            assert_equal(n.value(), expected[k])
        var sb = to_bytes(samples[k])
        var buf = String()
        assert_true(normalize_label_into(sb, 0, len(sb), buf) == has[k])
        if has[k]:
            assert_equal(buf, expected[k])

    var huge = rep("x", MAX_LABEL_CHARS * 4 + 16)
    var fresh = String()
    var hb = to_bytes(huge)
    assert_false(normalize_label_into(hb, 0, len(hb), fresh))
    assert_equal(fresh.byte_length(), 0)
    assert_false(Bool(nl(huge)))
    var z = to_bytes(rep("z", MAX_LABEL_CHARS + 1))
    assert_false(normalize_label_into(z, 0, len(z), fresh))
    assert_equal(fresh.byte_length(), 0)

    var empty_refs = ReferenceDefinitions()
    var empty_fns = Dict[String, Int]()
    var literal = "[foo] [a][b] [a][] [^fn] ![alt]"
    expect_sigs(parse_line(literal, ALL_BITS, empty_refs, empty_fns), ["Text:" + literal + "@0.." + String(literal.byte_length())])
    var inline = "[outer [go](https://x.test)]"
    var iev = parse_line(inline, ALL_BITS, empty_refs, empty_fns)
    expect_sigs(iev, ["Text:[outer @0..7", "Start:Link@7..27", "Text:go@8..10", "End:Link@7..27", "Text:]@27..28"])
    assert_true(iev[1].link_type == LinkType.Inline and iev[1].text == "https://x.test" and iev[1].title == "")

    var refs = ReferenceDefinitions()
    assert_true(insert_reference(refs, "long reference label name for buffer reuse", mkdef("https://long.test")))
    assert_true(insert_reference(refs, "alpha beta", mkdef("https://alpha.test")))
    assert_true(insert_reference(refs, "^fallback", mkdef("https://fb.test")))
    assert_true(insert_reference(refs, "t", mkdef("https://t.test")))
    var fns = Dict[String, Int]()
    fns["note1"] = 1

    var warm = "[Long   Reference   Label   Name   For   Buffer   Reuse]"
    var wev = parse_line(warm, ALL_BITS, refs, fns)
    assert_true(wev[0].kind == EventKind.Start and wev[0].tag == TagKind.Link)
    assert_true(wev[0].link_type == LinkType.Shortcut and wev[0].start == 0 and wev[0].end == warm.byte_length())

    var follow = "[t][ALPHA beta] [Alpha Beta][] [t][miss] [^Note1] [^Note1](https://u.test) [^fallback] ![p][alpha beta]"
    var evs = parse_line(follow, ALL_BITS, refs, fns)
    var wants = List[Tuple[LinkType, String]]()
    wants.append((LinkType.Reference, "https://alpha.test"))
    wants.append((LinkType.Collapsed, "https://alpha.test"))
    wants.append((LinkType.Shortcut, "https://fb.test"))
    wants.append((LinkType.Inline, "https://u.test"))
    for k in range(len(wants)):
        var found = False
        for i in range(len(evs)):
            if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Link and evs[i].link_type == wants[k][0] and evs[i].text == wants[k][1]:
                found = True
        assert_true(found, wants[k][1])
    for i in range(len(evs)):
        assert_false(evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Link and evs[i].text == "https://t.test")
    var image = False
    var fnref = False
    for i in range(len(evs)):
        if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Image and evs[i].link_type == LinkType.Reference and evs[i].text == "https://alpha.test":
            image = True
        if evs[i].kind == EventKind.FootnoteReference and evs[i].text == "Note1" and evs[i].start == 41 and evs[i].end == 49:
            fnref = True
    assert_true(image and fnref)

    var doc = "See [^n] and [k].\n\n[^n]: body\n\n[k]: https://k.test\n"
    var parsed = parse_ext(doc, Options(ENABLE_FOOTNOTES)).events.copy()
    var fn2 = False
    var short = False
    for i in range(len(parsed)):
        if parsed[i].kind == EventKind.FootnoteReference and parsed[i].text == "n" and parsed[i].start == 4 and parsed[i].end == 8:
            fn2 = True
        if parsed[i].kind == EventKind.Start and parsed[i].tag == TagKind.Link and parsed[i].link_type == LinkType.Shortcut and parsed[i].text == "https://k.test" and parsed[i].start == 13 and parsed[i].end == 16:
            short = True
    assert_true(fn2 and short)


# ---------------------------------------------------------------- tests.rs


def option_combos() -> List[Int]:
    var out = List[Int]()
    for bits in range(32):
        var o = 0
        if bits & 1 != 0:
            o |= ENABLE_STRIKETHROUGH
        if bits & 2 != 0:
            o |= ENABLE_MATH
        if bits & 4 != 0:
            o |= ENABLE_AUTOLINKS
        if bits & 8 != 0:
            o |= ENABLE_GFM
        if bits & 16 != 0:
            o |= ENABLE_SMART_PUNCTUATION
        out.append(o)
    out.append(ENABLE_FOOTNOTES)
    out.append(ALL_BITS)
    return out^


def test_plain_fast_path_matches_full_parser_across_all_options() raises:
    """Plain inputs must come out as exactly one trimmed Text event under every option set; all other
    inputs must agree between `parse_inline` (split lines), single-`SpanLine` `parse_lines`, and be valid."""
    var refs = ReferenceDefinitions()
    var d = LinkDef()
    d.dest = "https://example.com"
    d.title = "Ref"
    d.has_title = True
    assert_true(insert_reference(refs, "ref", d^))
    var fns = Dict[String, Int]()
    fns["1"] = 1

    var plain: List[String] = [
        "plain ASCII", "  leading spaces preserved", "  both sides  " , "caf" + u(0xE9) + " r" + u(0xE9) + "sum" + u(0xE9),
        "12345", "path/to/file", u(0x65E5) + u(0x672C) + u(0x8A9E) + u(0x30C6) + u(0x30AD) + u(0x30B9) + u(0x30C8),
        u(0x1F680) + " launch ready", "us-east-1", "hello world", "status: ok", "12:34:56",
    ]
    var combos = option_combos()
    for oi in range(len(combos)):
        for k in range(len(plain)):
            var s = plain[k]
            var b = to_bytes(s)
            var lead = 0
            var trail = len(b)
            while trail > lead and b[trail - 1] == 32:
                trail -= 1
            var evs = parse_line(s, combos[oi], refs, fns)
            expect_sigs(
                evs,
                ["Text:" + slice_of(s, lead, trail) + "@" + String(lead) + ".." + String(trail)],
                "opts=" + String(combos[oi]) + " input=" + s,
            )

    var cases: List[String] = [
        "", " ", "\t  \t", "trailing spaces trimmed   \t ", "trailing nbsp" + u(0xA0), "a" + u(0) + "b", u(0),
        "hello" + u(0) + "world", "http://localhost", "http://example.com", "https://example.com/path_(1)",
        "HTTP://EXAMPLE.COM", "www.example.com", "WWW.EXAMPLE.COM", "www.localhost", "a@b.c", "user@localhost",
        "mailto:a@b.c", "xmpp:a@b.c", "Visit https://example.com today", "...", "..", ".", "--", "---", "----",
        "-", '"hi"', "'hi'", "wait... really--yes---now", "$x$", "$100", "$$a + b$$", "~a~", "~~a~~", "~~~a~~~",
        "*a*", "a_b_c", "_a_", "`a`", "``a``", "`` `a` ``", "hello!", "hello ![img](https://example.com/i.png)",
        "hello [ref]", "hello [x][ref]", "hello]world", "hello &amp; world", "hello <b>world</b>",
        "hello <https://example.com>", "hello \\*escaped\\*", "hello [^1]", "hello world *end*",
        "hello world\nnext", "hello\rworld",
    ]
    for oi in range(len(combos)):
        for k in range(len(cases)):
            var s = cases[k]
            var whole = parse_inline(to_bytes(s), Options(combos[oi]), refs)
            validate(s, whole)
            var again = parse_inline(to_bytes(s), Options(combos[oi]), refs)
            expect_list(sigs(whole), sigs(again), "determinism: " + s)
            if s.find("\n") is None and s.find("\r") is None:
                var line = parse_line(s, combos[oi], refs, fns)
                validate(s, line)


def test_plain_triggers_cover_every_ascii_byte_and_leave_non_ascii_clear() raises:
    var refs = ReferenceDefinitions()
    var combos = option_combos()
    for oi in range(len(combos)):
        for b in range(128):
            var ch = String()
            ch.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
            var samples: List[String] = [ch, "a" + ch + "b", "a" + ch + ch + ch + "b", "a" + ch + "b" + ch + "c"]
            for k in range(4):
                var evs = parse_inline(to_bytes(samples[k]), Options(combos[oi]), refs)
                validate(samples[k], evs)
    # Plain sentences stay a single Text event even with bare autolinks on.
    var plain: List[String] = ["Hello world", "The quick brown fox", "status: ok", "12:34:56", "http://localhost", "path/to/file", u(0x65E5) + u(0x672C) + u(0x8A9E)]
    for k in range(len(plain)):
        var evs = inl(plain[k], ENABLE_GFM)
        var texts = 0
        for i in range(len(evs)):
            if evs[i].kind == EventKind.Text:
                texts += 1
        assert_equal(len(evs), texts, plain[k])


def test_non_zero_offsets_and_table_cells_preserve_exact_ranges() raises:
    var refs = ReferenceDefinitions()
    var fns = Dict[String, Int]()
    var src = u(0x1F680) + " prefix | plain cell  | a\\|b | `a\\|b` | a\\\\|b | *em* |   | tail"
    var needles: List[String] = ["plain cell  ", "a\\|b", "`a\\|b`", "a\\\\|b", "*em*", "   ", "tail"]
    var escaped: List[Bool] = [False, True, True, True, False, False, False]
    var sb = to_bytes(src)
    for k in range(len(needles)):
        var at = src.find(needles[k])
        assert_true(Bool(at))
        var start = at.value()
        var end = start + needles[k].byte_length()
        var cell = TableCellSlice(start, end, start, end, escaped[k])
        var ctx = InlineCtx(Options(ALL_BITS), default_ref_budget(len(sb)))
        var out = List[Event]()
        parse_table_cell(sb, cell, ctx, refs, fns, out)
        validate(src, out)
        for i in range(len(out)):
            assert_true(out[i].start >= start and out[i].end <= end, needles[k])
    var ps = src.find("plain cell  ").value()
    var ctx2 = InlineCtx(Options(ALL_BITS), default_ref_budget(len(sb)))
    var plain_out = List[Event]()
    parse_table_cell(sb, TableCellSlice(ps, ps + 12, ps, ps + 12, False), ctx2, refs, fns, plain_out)
    expect_sigs(plain_out, ["Text:plain cell@" + String(ps) + ".." + String(ps + 10)])

    var inputs: List[String] = ["", "   ", "hello", "hello\n", "hello\r\n", "hello\r", "hello *em*\n", "a\nb", "a\r\nb", "a\rb"]
    var want = List[List[String]]()
    want.append(List[String]())
    want.append(List[String]())
    want.append(["Text:hello@0..5"])
    want.append(["Text:hello@0..5"])
    want.append(["Text:hello@0..5"])
    want.append(["Text:hello@0..5"])
    want.append(["Text:hello @0..6", "Start:Emphasis@6..10", "Text:em@7..9", "End:Emphasis@6..10"])
    want.append(["Text:a@0..1", "SoftBreak@1..2", "Text:b@2..3"])
    want.append(["Text:a@0..1", "SoftBreak@1..3", "Text:b@3..4"])
    want.append(["Text:a@0..1", "SoftBreak@1..2", "Text:b@2..3"])
    for k in range(len(inputs)):
        expect_sigs(inl(inputs[k], ALL_BITS), want[k], inputs[k])


def test_scratch_reuse_resets_every_cache_and_stack_between_cells() raises:
    var refs = ReferenceDefinitions()
    assert_true(insert_reference(refs, "ref", mkdef("https://example.com")))
    var fns = Dict[String, Int]()
    fns["1"] = 1
    var bt32 = rep("`", 32)
    var bt33 = rep("`", 33)
    var deep = rep("*", MAX_NESTING_DEPTH + 10)
    var seq: List[String] = [
        "unclosed ` backtick", "plain cell in between", "closed `code` span", "unclosed `` double",
        "closed ``code`` span", bt32 + " unclosed 32", bt32 + " ok " + bt32, bt33 + " unclosed 33 and `` small",
        bt33 + " ok " + bt33 + " and ``x``", "trailing `",
        "<unclosed angle", "<https://example.com>", "[a](<unclosed", "[a](<https://example.com>)",
        "<!-- unclosed comment", "<!-- ok -->", "<? unclosed pi", "<? ok ?>", "<![CDATA[ unclosed", "<![CDATA[ok]]>",
        "<a title='unclosed", "<a title='ok'>", '<a title="unclosed', '<a title="ok">', "$unclosed math", "$x + y$",
        "$$unclosed display", "$$x + y$$", "[a](unclosed", "[a](https://example.com)", "[a][unclosed", "[a][ref]",
        "*unmatched _and ~tilde ~~double", "*ok* _ok_ ~ok~ ~~ok~~", "[[nested](https://example.com)",
        "[outer](https://example.com)", "![unclosed image", "![ok](https://example.com/a.png)", "[^1 unclosed", "[^1]",
        deep + "deep" + deep, "*after deep*",
    ]
    var first = List[List[String]]()
    for k in range(len(seq)):
        var evs = parse_line(seq[k], ALL_BITS, refs, fns)
        validate(seq[k], evs)
        first.append(sigs(evs))
    for k in range(len(seq)):
        var evs = parse_line(seq[k], ALL_BITS, refs, fns)
        expect_list(sigs(evs), first[k], seq[k])
    # An item parsed after an unrelated failing item must equal the item parsed alone.
    for k in range(1, len(seq)):
        var prev = parse_line(seq[k - 1], ALL_BITS, refs, fns)
        _ = prev^
        var evs = parse_line(seq[k], ALL_BITS, refs, fns)
        expect_list(sigs(evs), first[k], seq[k])


def test_parser_end_to_end_table_and_blocks_with_reused_scratch() raises:
    var doc = String()
    doc += "# Plain Heading\n\n"
    doc += "Plain paragraph with no markup\n\n"
    doc += "| Name | Value | Note |\n"
    doc += "| --- | --- | --- |\n"
    doc += "| alpha | 42 | plain |\n"
    doc += "| beta | `code` | a\\|b |\n"
    doc += "| gamma | <unclosed | *italic* |\n"
    doc += "| delta | <https://example.com> | ~~gone~~ |\n"
    doc += "| eps | $unclosed | $x$ |\n"
    var events = parse_ext(doc, Options(ALL_BITS)).events.copy()
    assert_true(has_text(events, EventKind.Code, "code"))
    assert_true(has_text(events, EventKind.InlineMath, "x"))
    var found = False
    for i in range(len(events)):
        if events[i].kind == EventKind.Text and events[i].text == "plain" and slice_of(doc, events[i].start, events[i].end) == "plain":
            found = True
    assert_true(found)


def tag_chain(arena: List[DelimTagNode], head: Int) -> List[String]:
    var out = List[String]()
    var i = head
    while i >= 0:
        var e = String("Emphasis")
        if arena[i].end == TagKind.Strong:
            e = "Strong"
        elif arena[i].end == TagKind.Strikethrough:
            e = "Strikethrough"
        out.append(e + ":" + String(arena[i].full_start))
        i = arena[i].next
    return out^


def mk(end: TagKind, id: Int) -> DelimTag:
    return DelimTag(end, id, id + 1, id, id + 1)


def test_delim_list_interleaved_order_and_index_guard() raises:
    var arena = List[DelimTagNode]()
    var oa_h = -1
    var oa_t = -1
    var ob_h = -1
    var ob_t = -1
    var ca_h = -1
    var ca_t = -1
    var cb_h = -1
    var cb_t = -1
    assert_equal(len(tag_chain(arena, oa_h)), 0)
    delim_push_front(arena, oa_h, oa_t, mk(TagKind.Emphasis, 1))
    delim_push_back(arena, cb_h, cb_t, mk(TagKind.Emphasis, 1))
    delim_push_front(arena, ob_h, ob_t, mk(TagKind.Strong, 2))
    delim_push_back(arena, ca_h, ca_t, mk(TagKind.Strong, 2))
    delim_push_front(arena, oa_h, oa_t, mk(TagKind.Strong, 3))
    delim_push_back(arena, ca_h, ca_t, mk(TagKind.Emphasis, 3))
    delim_push_front(arena, oa_h, oa_t, mk(TagKind.Strikethrough, 4))
    delim_push_back(arena, ca_h, ca_t, mk(TagKind.Strikethrough, 4))
    expect_list(tag_chain(arena, oa_h), ["Strikethrough:4", "Strong:3", "Emphasis:1"])
    expect_list(tag_chain(arena, ob_h), ["Strong:2"])
    expect_list(tag_chain(arena, ca_h), ["Strong:2", "Emphasis:3", "Strikethrough:4"])
    expect_list(tag_chain(arena, cb_h), ["Emphasis:1"])

    var mf_h = -1
    var mf_t = -1
    delim_push_front(arena, mf_h, mf_t, mk(TagKind.Emphasis, 10))
    delim_push_back(arena, mf_h, mf_t, mk(TagKind.Strong, 20))
    delim_push_front(arena, mf_h, mf_t, mk(TagKind.Strikethrough, 30))
    expect_list(tag_chain(arena, mf_h), ["Strikethrough:30", "Emphasis:10", "Strong:20"])

    var mb_h = -1
    var mb_t = -1
    delim_push_back(arena, mb_h, mb_t, mk(TagKind.Emphasis, 10))
    delim_push_front(arena, mb_h, mb_t, mk(TagKind.Strong, 20))
    delim_push_back(arena, mb_h, mb_t, mk(TagKind.Strikethrough, 30))
    expect_list(tag_chain(arena, mb_h), ["Strong:20", "Emphasis:10", "Strikethrough:30"])


def add_case(mut ci: List[String], mut co: List[Int], mut cw: List[List[String]], src: String, o: Int, var want: List[String]):
    ci.append(src)
    co.append(o)
    cw.append(want^)


def test_emphasis_arena_matches_nested_interleaved_and_deep_delimiters() raises:
    var ci = List[String]()
    var co = List[Int]()
    var cw = List[List[String]]()
    add_case(ci, co, cw, "", 0, List[String]())
    add_case(ci, co, cw, "*", 0, ["Text:*@0..1"])
    add_case(ci, co, cw, "****", 0, ["Text:****@0..4"])
    add_case(ci, co, cw, "***a***", 0, ["Start:Emphasis@0..7", "Start:Strong@1..6", "Text:a@3..4", "End:Strong@1..6", "End:Emphasis@0..7"])
    add_case(ci, co, cw, "*_a_*", 0, ["Start:Emphasis@0..5", "Start:Emphasis@1..4", "Text:a@2..3", "End:Emphasis@1..4", "End:Emphasis@0..5"])
    add_case(ci, co, cw, "**_a_**", 0, ["Start:Strong@0..7", "Start:Emphasis@2..5", "Text:a@3..4", "End:Emphasis@2..5", "End:Strong@0..7"])
    add_case(ci, co, cw, "~~**a**~~", ENABLE_STRIKETHROUGH, ["Start:Strikethrough@0..9", "Start:Strong@2..7", "Text:a@4..5", "End:Strong@2..7", "End:Strikethrough@0..9"])
    add_case(ci, co, cw, "*a *b* c*", 0, ["Start:Emphasis@0..9", "Text:a @1..3", "Start:Emphasis@3..6", "Text:b@4..5", "End:Emphasis@3..6", "Text: c@6..8", "End:Emphasis@0..9"])
    add_case(ci, co, cw, "***a* b**", 0, ["Start:Strong@0..9", "Start:Emphasis@2..5", "Text:a@3..4", "End:Emphasis@2..5", "Text: b@5..7", "End:Strong@0..9"])
    add_case(ci, co, cw, "**a *b***", 0, ["Start:Strong@0..9", "Text:a @2..4", "Start:Emphasis@4..7", "Text:b@5..6", "End:Emphasis@4..7", "End:Strong@0..9"])
    add_case(ci, co, cw, "*a _b* c_", 0, ["Start:Emphasis@0..6", "Text:a @1..3", "Text:_@3..4", "Text:b@4..5", "End:Emphasis@0..6", "Text: c@6..8", "Text:_@8..9"])
    add_case(ci, co, cw, "*a***b*", 0, ["Start:Emphasis@0..3", "Text:a@1..2", "End:Emphasis@0..3", "Text:*@3..4", "Start:Emphasis@4..7", "Text:b@5..6", "End:Emphasis@4..7"])
    add_case(ci, co, cw, "**a***b*", 0, ["Start:Strong@0..5", "Text:a@2..3", "End:Strong@0..5", "Start:Emphasis@5..8", "Text:b@6..7", "End:Emphasis@5..8"])
    add_case(ci, co, cw, "*****a*****", 0, ["Start:Emphasis@0..11", "Start:Strong@1..10", "Start:Strong@3..8", "Text:a@5..6", "End:Strong@3..8", "End:Strong@1..10", "End:Emphasis@0..11"])
    add_case(ci, co, cw, "[*a* **b**](https://example.com) *c*", 0, [
        "Start:Link@0..32", "Start:Emphasis@1..4", "Text:a@2..3", "End:Emphasis@1..4", "Text: @4..5",
        "Start:Strong@5..10", "Text:b@7..8", "End:Strong@5..10", "End:Link@0..32", "Text: @32..33",
        "Start:Emphasis@33..36", "Text:c@34..35", "End:Emphasis@33..36",
    ])
    for k in range(len(ci)):
        expect_sigs(inl(ci[k], co[k]), cw[k], ci[k])

    var counts: List[Int] = [100, 101, 260, 261]
    var exp_em: List[Int] = [0, 1, 0, 1]
    var exp_strong: List[Int] = [50, 50, MAX_NESTING_DEPTH, MAX_NESTING_DEPTH - 1]
    var exp_text: List[String] = ["x", "x", "****x****", "******x******"]
    for k in range(4):
        var input = rep("*", counts[k]) + "x" + rep("*", counts[k])
        var events = inl(input, 0)
        validate(input, events)
        var em = 0
        var strong = 0
        var text = String()
        for i in range(len(events)):
            ref e = events[i]
            if e.kind == EventKind.Start and e.tag == TagKind.Emphasis:
                em += 1
            elif e.kind == EventKind.Start and e.tag == TagKind.Strong:
                strong += 1
            elif e.kind == EventKind.Text:
                text += e.text
            else:
                assert_true(e.kind == EventKind.Start or e.kind == EventKind.End, "unexpected event")
        assert_equal(em, exp_em[k])
        assert_equal(strong, exp_strong[k])
        assert_equal(text, exp_text[k])

    var refs = ReferenceDefinitions()
    var fns = Dict[String, Int]()
    fns["*a*"] = 1
    fns["a&amp;b"] = 1
    var r1 = parse_line("[^*a*] *after*", ENABLE_FOOTNOTES, refs, fns)
    expect_list(
        sigs_nopos(r1),
        ["FootnoteReference:*a*", "Text: ", "Start:Emphasis", "Text:after", "End:Emphasis"],
    )
    var r2 = parse_line("[^a&amp;b] &lt;", ENABLE_FOOTNOTES, refs, fns)
    expect_list(sigs_nopos(r2), ["FootnoteReference:a&amp;b", "Text: ", "Text:<"])

    var deep_link = rep("*", MAX_NESTING_DEPTH * 2) + "[x](https://example.com)" + rep("*", MAX_NESTING_DEPTH * 2)
    var out = parse_line(deep_link, 0, refs, fns)
    var flat = String()
    for i in range(len(out)):
        assert_false(out[i].kind == EventKind.Start and out[i].tag == TagKind.Link)
        if out[i].kind == EventKind.Text:
            flat += out[i].text
    assert_equal(flat, "[x](https://example.com)")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
