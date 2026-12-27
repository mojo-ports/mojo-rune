# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/tests/unicode_and_streaming.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of every test in upstream `tests/unicode_and_streaming.rs`.

Upstream has no incremental parser API; "streaming" in the test names means parsing every
char-boundary prefix of a document and requiring `root_table_rows` to agree with the events.
`Cow::Borrowed`/`Cow::Owned` identity assertions cannot be expressed (payloads are owned
Strings); their values and ranges are checked instead.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_parser import insert_reference, parse_inline_only, parse_inline_with_refs, root_table_rows
from rune_markdown.md_testutil import (
    all_text,
    checked,
    checked_inline,
    count_kind,
    count_start,
    has_start,
    has_text,
    rep,
    slice_of,
    texts,
    u,
)
from rune_markdown.md_types import (
    ALL_BITS,
    ENABLE_AUTOLINKS,
    ENABLE_FOOTNOTES,
    ENABLE_GFM,
    ENABLE_HEADING_ATTRIBUTES,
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
    TagKind,
)
from rune_markdown.md_util import to_bytes, utf8_len_at


def rows_of(src: String, bits: Int) -> List[Tuple[Int, Int]]:
    return root_table_rows(src, Options(bits), MAX_NESTING_DEPTH)


def test_root_table_rows_skip_headers_and_nested_tables() raises:
    var src = String()
    src += "> Fruit | Price\n> --- | ---\n> Pear | 3\n\n"
    src += "| Item | Price |\r\n| --- | --- |\r\n| Caf" + u(0xE9) + " | 4 |\r\nTea | 3\r\n\r\n"
    src += "```\n| Item | Price |\n| --- | --- |\n| Cake | 2 |\n```\n\n"
    src += "Day | Hours\n--- | ---\n| Sat | 9"
    var rows = rows_of(src, ENABLE_TABLES)
    assert_equal(len(rows), 3)
    assert_equal(slice_of(src, rows[0][0], rows[0][1]), "| Caf" + u(0xE9) + " | 4 |")
    assert_equal(slice_of(src, rows[1][0], rows[1][1]), "Tea | 3")
    assert_equal(slice_of(src, rows[2][0], rows[2][1]), "| Sat | 9")
    assert_equal(len(rows_of(src, 0)), 0)


def event_rows(src: String, bits: Int, limit: Int) -> List[Tuple[Int, Int]]:
    var ev = parse_ext_events(src, bits, limit)
    var depth = 0
    var rows = List[Tuple[Int, Int]]()
    for i in range(len(ev)):
        if ev[i].kind == EventKind.Start:
            if depth == 1 and ev[i].tag == TagKind.TableRow:
                rows.append((ev[i].start, ev[i].end))
            depth += 1
        elif ev[i].kind == EventKind.End:
            depth -= 1
    return rows^


def parse_ext_events(src: String, bits: Int, limit: Int) -> List[Event]:
    from rune_markdown.md_parser import parse_ext

    return parse_ext(src, Options(bits), limit).events.copy()


def rows_equal(a: List[Tuple[Int, Int]], b: List[Tuple[Int, Int]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def test_root_table_rows_match_events_while_streaming() raises:
    var src = String()
    src += "Fruit | Price\r\n--- | ---\r\n| " + u(0x1F350) + " | 3 |\r\n|\r\n\r\n"
    src += "- Day | Hours\n  --- | ---\n  | Mon | 9\n\n"
    src += "<div>\nA | B\n--- | ---\n| hidden |\n</div>\n\n"
    src += "[^1]: Item | Quantity\n    --- | ---\n    | Pears | 6\n\n"
    src += "Item | Quantity\r--- | ---\r  | Apples \\| pears | 6"
    var b = to_bytes(src)
    var variants: List[Int] = [ENABLE_TABLES, ENABLE_TABLES | ENABLE_FOOTNOTES]
    for k in range(2):
        var at = 0
        while at <= len(b):
            var prefix = slice_of(src, 0, at)
            assert_true(
                rows_equal(root_table_rows(prefix, Options(variants[k]), MAX_NESTING_DEPTH), event_rows(prefix, variants[k], MAX_NESTING_DEPTH)),
                prefix,
            )
            if at == len(b):
                break
            at += utf8_len_at(b, at)


def test_root_table_rows_respect_the_block_depth_limit() raises:
    var quotes = rep(">", MAX_NESTING_DEPTH + 1)
    var middles: List[String] = ["", "<span>\n---\n"]
    for k in range(2):
        var src = quotes + "\n" + middles[k] + "a|b\n-|-\n|1|2|\n"
        var shallow = event_rows(src, ENABLE_TABLES, MAX_NESTING_DEPTH)
        var deep = event_rows(src, ENABLE_TABLES, 1024)
        assert_false(rows_equal(shallow, deep))
        assert_true(rows_equal(root_table_rows(src, Options(ENABLE_TABLES), MAX_NESTING_DEPTH), shallow))
        assert_true(rows_equal(root_table_rows(src, Options(ENABLE_TABLES), 1024), deep))


def has_emphasis(src: String) raises -> Bool:
    return has_start(checked(src, 0), TagKind.Emphasis)


def has_strong(src: String) raises -> Bool:
    return has_start(checked(src, 0), TagKind.Strong)


def test_unicode_punctuation_and_symbol_flanking() raises:
    var punct: List[Int] = [
        0xA3, 0x20AC, 0xA7, 0xA9, 0x201C, 0x201D, 0x3002, 0x3001, 0x37E, 0x61F,
        0x964, 0xE3F, 0x2295, 0x2FFC, 0x31EF, 0x1F600, 0x1F980,
    ]
    for k in range(len(punct)):
        var ch = u(punct[k])
        assert_true(has_emphasis(ch + "_x_" + ch), "em around " + String(punct[k]))
        assert_true(has_emphasis(ch + "*x*" + ch), "*em* around " + String(punct[k]))
        assert_true(has_strong(ch + "**x**" + ch), "**strong** around " + String(punct[k]))
        assert_true(has_emphasis("*" + ch + "x*"), "leading em")
        assert_true(has_strong("**" + ch + "x**"), "leading strong")
        assert_false(has_emphasis("a*" + ch + "b*"), "intraword left-flanking " + String(punct[k]))
        assert_false(has_emphasis("a*" + ch + "*b"), "open/close between word chars")
        assert_false(has_strong("a**" + ch + "**b"), "strong between word chars")

    assert_true(has_emphasis(u(0x201C) + "*hello*" + u(0x201D)))
    assert_true(has_strong(u(0x201C) + "**hello**" + u(0x201D)))
    assert_true(has_emphasis("a" + u(0x3001) + "*b*" + u(0x3002)))
    assert_false(has_emphasis("a*" + u(0x201C) + "b" + u(0x201D) + "*c"))
    assert_true(has_emphasis("*" + u(0xA3) + "10*"))
    assert_true(has_strong("**" + u(0x20AC) + "20**"))
    assert_false(has_emphasis("a*" + u(0xA3) + "10*"))

    var non_punct: List[Int] = [0xAA, 0xAD, 0xB2, 0xB3, 0xB5, 0xB9, 0xBA, 0xBC, 0x211D, 0x3005]
    for k in range(len(non_punct)):
        var ch = u(non_punct[k])
        assert_false(has_emphasis(ch + "_x_" + ch), "non-punct must not enable intraword _")
        assert_true(has_emphasis("a*" + ch + "b*"), "non-punct must allow intraword *")
        assert_true(has_strong("a**" + ch + "b**"), "non-punct must allow intraword **")


def test_unicode_whitespace_flanking_matches_commonmark_0312() raises:
    var zs: List[Int] = [0xA0, 0x1680, 0x2000, 0x2003, 0x200A, 0x202F, 0x205F, 0x3000]
    for k in range(len(zs)):
        var ws = u(zs[k])
        assert_false(has_emphasis("*" + ws + "x*"), "Zs blocks opening *")
        assert_false(has_strong("**" + ws + "x**"), "Zs blocks opening **")
        assert_true(has_emphasis(ws + "*x*" + ws), "Zs allows flanking *")
        assert_true(has_strong(ws + "**x**" + ws), "Zs allows flanking **")
        assert_true(has_emphasis(ws + "_x_" + ws), "Zs allows flanking _")
    var other: List[Int] = [0x0B, 0x85, 0x2028, 0x2029]
    for k in range(len(other)):
        var ch = u(other[k])
        assert_true(has_emphasis("*" + ch + "x*"), "not CM whitespace")
        assert_false(has_emphasis(ch + "_x_" + ch), "not CM whitespace")


def chunks(events: List[Event], kind: EventKind) -> List[Event]:
    var out = List[Event]()
    for i in range(len(events)):
        if events[i].kind == kind:
            out.append(events[i].copy())
    return out^


def expect_chunk(c: Event, text: String, start: Int, end: Int) raises:
    assert_equal(c.text, text)
    assert_equal(c.start, start)
    assert_equal(c.end, end)


def test_standalone_cr_html_block_and_crlf_code_blocks_borrow_newlines() raises:
    var h = chunks(checked("<div>\rhello\r</div>\r", 0), EventKind.Html)
    assert_equal(len(h), 6)
    expect_chunk(h[0], "<div>", 0, 5)
    expect_chunk(h[1], "\n", 5, 6)
    expect_chunk(h[2], "hello", 6, 11)
    expect_chunk(h[3], "\n", 11, 12)
    expect_chunk(h[4], "</div>", 12, 18)
    expect_chunk(h[5], "\n", 18, 19)

    var p = chunks(checked("<pre>\r\r</pre>\r", 0), EventKind.Html)
    assert_equal(len(p), 5)
    expect_chunk(p[0], "<pre>", 0, 5)
    expect_chunk(p[1], "\n", 5, 6)
    expect_chunk(p[2], "\n", 6, 7)
    expect_chunk(p[3], "</pre>", 7, 13)
    expect_chunk(p[4], "\n", 13, 14)

    var m = chunks(checked("<div>\r\na\rb\nc\n</div>", 0), EventKind.Html)
    var joined = String()
    for i in range(len(m)):
        joined += m[i].text
    assert_equal(joined, "<div>\na\nb\nc\n</div>")

    var c = chunks(checked("```\r\nfoo\r\n\r\nbar\r\n```\r\n", 0), EventKind.Text)
    assert_equal(len(c), 5)
    expect_chunk(c[0], "foo", 5, 8)
    expect_chunk(c[1], "\n", 9, 10)
    expect_chunk(c[2], "\n", 11, 12)
    expect_chunk(c[3], "bar", 12, 15)
    expect_chunk(c[4], "\n", 16, 17)

    var cr = chunks(checked("    alpha\r    beta\r", 0), EventKind.Text)
    assert_equal(len(cr), 4)
    expect_chunk(cr[0], "alpha", 4, 9)
    expect_chunk(cr[1], "\n", 9, 10)
    expect_chunk(cr[2], "beta", 14, 18)
    expect_chunk(cr[3], "\n", 18, 19)

    var nul = chunks(checked("```\r\na" + u(0) + "b\r\n```\r\n", 0), EventKind.Text)
    assert_equal(len(nul), 2)
    assert_equal(nul[0].text, "a" + u(0xFFFD) + "b")
    assert_equal(nul[1].text, "\n")


def test_line_splitting_handles_empty_mixed_and_blank_endings() raises:
    var empties: List[String] = ["", "\n", "\r", "\r\n", "\r\r\n\n\r"]
    for k in range(len(empties)):
        assert_equal(len(checked(empties[k], 0)), 0)

    var evs = checked("one\ntwo\r\nthree\rfour", 0)
    var s = List[Int]()
    for i in range(len(evs)):
        if evs[i].kind == EventKind.SoftBreak:
            s.append(evs[i].start)
            s.append(evs[i].end)
    assert_equal(len(s), 6)
    assert_equal(s[0], 3)
    assert_equal(s[1], 4)
    assert_equal(s[2], 7)
    assert_equal(s[3], 9)
    assert_equal(s[4], 14)
    assert_equal(s[5], 15)

    var splits: List[String] = ["a\r\rb", "a\r\r\nb", "a\n\rb"]
    for k in range(len(splits)):
        assert_equal(count_start(checked(splits[k], 0), TagKind.Paragraph), 2)


def test_segmap_borrows_static_newline_for_crlf_and_cr() raises:
    var nls: List[String] = ["\r\n", "\r"]
    for k in range(2):
        var nl = nls[k]
        var link = "[a](https://example.com \"" + nl + "\")"
        var evs = checked(link, 0)
        var saw = False
        for i in range(len(evs)):
            if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Link and evs[i].title == "\n":
                saw = True
        assert_true(saw, "single-newline title")

        var stars = rep("*", MAX_NESTING_DEPTH * 2)
        var deep = stars + "[a](https://example.com" + nl + "\"t\")" + stars
        var dev = checked(deep, 0)
        var saw_nl = False
        for i in range(len(dev)):
            if dev[i].kind == EventKind.Text and dev[i].text == "\n":
                assert_equal(slice_of(deep, dev[i].start, dev[i].end), nl)
                saw_nl = True
        assert_true(saw_nl, "newline text event")


def test_utf8_footnote_labels_advance_tab_stops_by_char_count() raises:
    var labels: List[String] = ["a", u(0xE9), u(0x65E5), u(0x1F980)]
    for k in range(4):
        var label = labels[k]
        var para = checked("[^" + label + "]:\t foo\n", ENABLE_FOOTNOTES)
        assert_true(has_start(para, TagKind.Paragraph), "paragraph for " + label)
        assert_false(has_start(para, TagKind.CodeBlock), "no code block for " + label)

        var code = checked("[^" + label + "]:\t  foo\n", ENABLE_FOOTNOTES)
        var indented = False
        for i in range(len(code)):
            if code[i].kind == EventKind.Start and code[i].tag == TagKind.CodeBlock and not code[i].flag:
                indented = True
        assert_true(indented, "indented code block for " + label)
        assert_true(has_text(code, EventKind.Text, "foo\n"), "zero leading spaces for " + label)

        var two = checked("[^" + label + "]:\t\tfoo\n", ENABLE_FOOTNOTES)
        assert_true(has_text(two, EventKind.Text, "  foo\n"), "two virtual spaces for " + label)

    var two_scalar: List[String] = ["ab", "a" + u(0xE9)]
    for k in range(2):
        var evs = checked("[^" + two_scalar[k] + "]:\t   bar\n", ENABLE_FOOTNOTES)
        assert_true(has_text(evs, EventKind.Text, "bar\n"), "indented code block")


def test_blockquote_alert_after_stripped_refdefs() raises:
    var single = "> [a]: https://example.com\n>\n> [!NOTE]\n> See [a].\n"
    var evs = checked(single, ENABLE_GFM)
    var last = len(evs) - 1
    assert_true(evs[0].kind == EventKind.Start and evs[0].tag == TagKind.BlockQuote and evs[0].bq == 1)
    assert_true(evs[last].kind == EventKind.End and evs[last].tag == TagKind.BlockQuote and evs[last].bq == 1)
    var linked = False
    for i in range(len(evs)):
        if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Link and evs[i].text == "https://example.com":
            linked = True
    assert_true(linked)

    var multi = checked("> [a]: /1\n>\n> [b]: /2\n>\n> [!TIP]\n> helpful\n", ENABLE_GFM)
    assert_true(multi[0].tag == TagKind.BlockQuote and multi[0].bq == 2)
    assert_true(has_text(multi, EventKind.Text, "helpful"))

    var same = checked("> [a]: /1\n> [!WARNING]\n> watch out\n", ENABLE_GFM)
    assert_true(same[0].tag == TagKind.BlockQuote and same[0].bq == 4)

    var bodyless = checked("> [a]: /1\n>\n> [!CAUTION]\n", ENABLE_GFM)
    assert_equal(len(bodyless), 2)
    assert_true(bodyless[0].kind == EventKind.Start and bodyless[0].tag == TagKind.BlockQuote and bodyless[0].bq == 5)
    assert_true(bodyless[1].kind == EventKind.End and bodyless[1].tag == TagKind.BlockQuote and bodyless[1].bq == 5)

    var blocked = checked("> [a]: /1\n>\n> first\n>\n> [!NOTE]\n> second\n", ENABLE_GFM)
    assert_true(blocked[0].tag == TagKind.BlockQuote and blocked[0].bq == 0)

    var plain = checked(single, 0)
    assert_true(plain[0].tag == TagKind.BlockQuote and plain[0].bq == 0)


def expect_heading_attrs(e: Event, level: Int, id: String) raises:
    assert_true(e.kind == EventKind.Start and e.tag == TagKind.Heading)
    assert_equal(e.level, level)
    assert_true(e.flag)
    assert_equal(e.text, id)


def test_setext_heading_attributes_and_standalone_attr_line() raises:
    var opts = ENABLE_HEADING_ATTRIBUTES
    var srcs: List[String] = [
        "Title {#intro .lead data-k=\"v\"}\n=====\n",
        "Title\n{#intro .lead data-k=\"v\"}\n=====\n",
        "Title\r\n{#intro .lead data-k=\"v\"}\r\n=====\r\n",
        "[r]: /u\nTitle\n{#intro .lead data-k=\"v\"}\n=====\n",
    ]
    for k in range(4):
        var evs = checked(srcs[k], opts)
        assert_equal(len(evs), 3, srcs[k])
        expect_heading_attrs(evs[0], 1, "intro")
        assert_equal(len(evs[0].classes), 1)
        assert_equal(evs[0].classes[0], "lead")
        assert_equal(len(evs[0].attr_keys), 1)
        assert_equal(evs[0].attr_keys[0], "data-k")
        assert_true(evs[0].attr_has[0])
        assert_equal(evs[0].attr_vals[0], "v")
        assert_true(evs[1].kind == EventKind.Text and evs[1].text == "Title")
        assert_true(evs[2].kind == EventKind.End and evs[2].tag == TagKind.Heading and evs[2].level == 1)

    var trailing = checked("Sub  \n{#sub}\n---\n", opts)
    assert_equal(len(trailing), 3)
    expect_heading_attrs(trailing[0], 2, "sub")
    assert_true(trailing[1].kind == EventKind.Text and trailing[1].text == "Sub")

    var two = checked("Line 1\nLine 2 {#two}\n=====\n", opts)
    expect_heading_attrs(two[0], 1, "two")
    assert_equal(count_kind(two, EventKind.SoftBreak), 1)
    assert_true(has_text(two, EventKind.Text, "Line 2"))

    var empty_text = checked("{#empty}\n---\n", opts)
    assert_equal(len(empty_text), 2)
    expect_heading_attrs(empty_text[0], 2, "empty")

    var disabled = checked("Title\n{#off}\n=====\n", 0)
    assert_true(disabled[0].tag == TagKind.Heading and disabled[0].level == 1 and not disabled[0].flag)
    assert_true(has_text(disabled, EventKind.Text, "{#off}"))


def mk_def(dest: String, title: String, has_title: Bool) -> LinkDef:
    var d = LinkDef()
    d.dest = dest
    d.title = title
    d.has_title = has_title
    return d^


def test_inline_only_parser_and_reference_definitions_insert() raises:
    var defs = ReferenceDefinitions()
    assert_false(insert_reference(defs, "   \t\n ", mk_def("https://bad", "", False)))
    assert_false(insert_reference(defs, "a[b", mk_def("https://bad", "", False)))
    assert_false(insert_reference(defs, "a]b", mk_def("https://bad", "", False)))
    assert_false(insert_reference(defs, "a\\\\[b", mk_def("https://bad", "", False)))
    assert_false(insert_reference(defs, rep("a", 1000), mk_def("https://bad", "", False)))
    assert_true(insert_reference(defs, "a\\[b\\]", mk_def("https://example.com/esc", "", False)))
    assert_true(Bool(defs.get("a\\[b\\]")))
    var esc = parse_inline_with_refs("[see][a\\[b\\]]", Options(0), defs)
    var found = False
    for i in range(len(esc)):
        if esc[i].kind == EventKind.Start and esc[i].tag == TagKind.Link and esc[i].text == "https://example.com/esc":
            found = True
    assert_true(found)
    assert_true(insert_reference(defs, "  Foo   BAR ", mk_def("https://example.com/first", "Title", True)))
    assert_false(insert_reference(defs, "foo bar", mk_def("https://example.com/second", "", False)))
    var got = defs.get("FOO bar")
    assert_true(Bool(got))
    assert_equal(defs.defs[got.value()].dest, "https://example.com/first")
    assert_equal(defs.len(), 2)

    var block_srcs: List[String] = ["# hi", "- a", "---", "    code", "[x]: https://example.com", "```\n*em*"]
    for k in range(len(block_srcs)):
        var evs = checked_inline(block_srcs[k], ALL_BITS)
        for i in range(len(evs)):
            ref e = evs[i]
            var is_block = False
            if e.kind == EventKind.Start:
                is_block = (
                    e.tag == TagKind.Paragraph or e.tag == TagKind.Heading or e.tag == TagKind.List
                    or e.tag == TagKind.Item or e.tag == TagKind.CodeBlock or e.tag == TagKind.BlockQuote
                    or e.tag == TagKind.HtmlBlock or e.tag == TagKind.Table
                )
            elif e.kind == EventKind.Html or e.kind == EventKind.Rule:
                is_block = True
            assert_false(is_block, "unexpected block event for " + block_srcs[k])

    var indented = parse_inline_only("    code", Options(0))
    assert_equal(len(indented), 1)
    assert_true(indented[0].kind == EventKind.Text and indented[0].text == "    code")

    var ref_evs = parse_inline_with_refs("<!-- unclosed [Foo bar]", Options(ALL_BITS), defs)
    var shortcut = False
    for i in range(len(ref_evs)):
        ref e = ref_evs[i]
        if (
            e.kind == EventKind.Start
            and e.tag == TagKind.Link
            and e.link_type == LinkType.Shortcut
            and e.text == "https://example.com/first"
            and e.title == "Title"
        ):
            shortcut = True
    assert_true(shortcut)

    assert_equal(count_kind(parse_inline_only("see [^1]", Options(ENABLE_FOOTNOTES)), EventKind.FootnoteReference), 0)

    var crlf = "caf" + u(0xE9) + "\r\nbar"
    var ce = parse_inline_only(crlf, Options(0))
    assert_equal(len(ce), 3)
    expect_chunk(ce[0], "caf" + u(0xE9), 0, 5)
    assert_true(ce[1].kind == EventKind.SoftBreak and ce[1].start == 5 and ce[1].end == 7)
    expect_chunk(ce[2], "bar", 7, 10)

    var cr = parse_inline_only("a  \rb", Options(0))
    assert_equal(len(cr), 3)
    expect_chunk(cr[0], "a", 0, 1)
    assert_true(cr[1].kind == EventKind.HardBreak and cr[1].start == 1 and cr[1].end == 4)
    expect_chunk(cr[2], "b", 4, 5)

    var tr = parse_inline_only("hi\n", Options(0))
    assert_equal(len(tr), 1)
    expect_chunk(tr[0], "hi", 0, 2)
    assert_equal(len(parse_inline_only("hi\r\n", Options(0))), 1)
    assert_equal(len(parse_inline_only("", Options(0))), 0)


def test_cjk_punctuation_allows_closing_emphasis_without_breaking_ascii_flanking() raises:
    var cases = List[List[String]]()
    cases.append(["**这是重点。**后面接文字", "这是重点。", "后面接文字"])
    cases.append(["**（测试）**文字", "（测试）", "文字"])
    cases.append(["**a！**b", "a！", "b"])
    for k in range(3):
        var evs = checked(cases[k][0], 0)
        assert_equal(len(evs), 6)
        assert_true(evs[0].tag == TagKind.Paragraph and evs[1].kind == EventKind.Start and evs[1].tag == TagKind.Strong)
        assert_true(evs[2].kind == EventKind.Text and evs[2].text == cases[k][1])
        assert_true(evs[3].kind == EventKind.End and evs[3].tag == TagKind.Strong)
        assert_true(evs[4].kind == EventKind.Text and evs[4].text == cases[k][2])
        assert_true(evs[5].kind == EventKind.End and evs[5].tag == TagKind.Paragraph)
    var em = checked("*斜体，*继续", 0)
    assert_equal(len(em), 6)
    assert_true(em[1].tag == TagKind.Emphasis and em[2].text == "斜体，" and em[4].text == "继续")

    var strong: List[String] = [
        "**注意：**后面", "**问？**答", "**甲；**乙", "**一、**二", "**《书名》**说明",
        "**「引用」**说明", "**他说“好”**然后", "前面**这是重点。**后面", "**这是重点。** 后面接文字",
    ]
    for k in range(len(strong)):
        assert_true(has_strong(strong[k]), strong[k])

    assert_true(has_start(checked("~~删除。~~继续", ENABLE_STRIKETHROUGH), TagKind.Strikethrough))

    assert_false(has_strong("**foo.**bar"))
    assert_false(has_strong("**foo!**bar"))
    assert_false(has_emphasis("*foo,*bar"))
    assert_false(has_strong("**foo”**bar"))
    assert_false(has_strong("__这是重点。__后面"))
    assert_false(has_strong("a**。**b"))


def single_text(src: String, bits: Int, start: Int, end: Int) raises:
    var evs = parse_inline_only(src, Options(bits))
    assert_equal(len(evs), 1, src)
    assert_true(evs[0].kind == EventKind.Text and evs[0].text == src, src)
    assert_equal(evs[0].start, start)
    assert_equal(evs[0].end, end)


def any_start(src: String, bits: Int, tag: TagKind) -> Bool:
    return has_start(parse_inline_only(src, Options(bits)), tag)


def any_link(src: String, bits: Int, lt: LinkType) -> Bool:
    var evs = parse_inline_only(src, Options(bits))
    for i in range(len(evs)):
        if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.Link and evs[i].link_type == lt:
            return True
    return False


def test_swar_inline_triggers_and_utf8_at_offsets_0_to_15() raises:
    for off in range(16):
        var raw_pad = rep("a", off)
        var sp_pad = String() if off == 0 else rep("a", off - 1) + " "

        var utf8 = raw_pad + "caf" + u(0xE9) + u(0xA0) + u(0x65E5) + u(0x1F980) + "tail"
        single_text(utf8, 0, 0, utf8.byte_length())
        single_text(utf8, ALL_BITS, 0, utf8.byte_length())

        var punct = raw_pad + ",'():#%\"^"
        single_text(punct, ALL_BITS, 0, punct.byte_length())
        assert_true(any_start(punct + " *x*", 0, TagKind.Emphasis))

        var seps: List[String] = ["\n", "\r", "\r\n"]
        for k in range(3):
            var evs = parse_inline_only(raw_pad + seps[k] + "z", Options(0))
            var ok = False
            for i in range(len(evs)):
                if evs[i].kind == EventKind.SoftBreak and evs[i].start == off and evs[i].end == off + seps[k].byte_length():
                    ok = True
            assert_true(ok)

        var disabled: List[String] = ["~~x~~", "$x$", "...", "--"]
        for k in range(4):
            var s = raw_pad + disabled[k]
            single_text(s, 0, 0, s.byte_length())

        var leads: List[String] = ["", "\\! "]
        for k in range(2):
            var raw = leads[k] + raw_pad
            var sp = leads[k] + sp_pad
            var nul = all_text(parse_inline_only(raw + u(0) + "z", Options(0)))
            assert_true(u(0xFFFD) in nul and u(0) not in nul)
            assert_true(any_kind(raw + "\nz", 0, EventKind.SoftBreak))
            assert_true(any_start(raw + "![a](https://a.b)", 0, TagKind.Image))
            assert_true(any_link(raw + "[t](https://a.b)", 0, LinkType.Inline))
            assert_true(any_link(leads[k] + "[" + raw_pad + "]()", 0, LinkType.Inline))
            assert_true(any_link(raw + "<https://a.b>", 0, LinkType.Autolink))
            assert_true(has_text(parse_inline_only(raw + "&amp;z", Options(0)), EventKind.Text, "&"))
            assert_true(has_text(parse_inline_only(raw + "`x`", Options(0)), EventKind.Code, "x"))
            assert_true(any_start(sp + "*x*", 0, TagKind.Emphasis))
            assert_true(any_start(sp + "_x_", 0, TagKind.Emphasis))
            assert_true(any_start(sp + "~~x~~", ENABLE_STRIKETHROUGH, TagKind.Strikethrough))
            assert_true(any_kind(sp + "$x$", ENABLE_MATH, EventKind.InlineMath))
            var esc = parse_inline_only(raw + "\\*z", Options(0))
            assert_false(has_start(esc, TagKind.Emphasis))
            assert_true(has_text(esc, EventKind.Text, "*"))
            assert_true(has_text(parse_inline_only(raw + "...", Options(ENABLE_SMART_PUNCTUATION)), EventKind.Text, u(0x2026)))
            assert_true(has_text(parse_inline_only(raw + "--", Options(ENABLE_SMART_PUNCTUATION)), EventKind.Text, u(0x2013)))


def any_kind(src: String, bits: Int, kind: EventKind) -> Bool:
    return count_kind(parse_inline_only(src, Options(bits)), kind) > 0


def test_swar_bare_url_leads_at_offsets_0_to_15() raises:
    var urls: List[String] = ["http://a.b", "HTTP://a.b", "https://a.b", "HTTPS://a.b", "www.a.b", "WWW.a.b"]
    var dests: List[String] = ["http://a.b", "HTTP://a.b", "https://a.b", "HTTPS://a.b", "http://www.a.b", "http://WWW.a.b"]
    for off in range(16):
        var pfx = String() if off == 0 else rep("a", off - 1) + " "
        for k in range(len(urls)):
            var s = pfx + urls[k]
            var evs = parse_inline_only(s, Options(ENABLE_AUTOLINKS))
            var ok = False
            for i in range(len(evs)):
                ref e = evs[i]
                if (
                    e.kind == EventKind.Start and e.tag == TagKind.Link and e.link_type == LinkType.Autolink
                    and e.text == dests[k] and e.start == off and e.end == off + urls[k].byte_length()
                ):
                    ok = True
            assert_true(ok, s)

        var mixed = rep("a", off) + "hello World " + u(0xA0) + u(0x65E5) + u(0x1F980) + " WWW.ok.example"
        var start = mixed.byte_length() - "WWW.ok.example".byte_length()
        var mev = parse_inline_only(mixed, Options(ENABLE_AUTOLINKS))
        var mok = False
        for i in range(len(mev)):
            ref e = mev[i]
            if (
                e.kind == EventKind.Start and e.tag == TagKind.Link and e.link_type == LinkType.Autolink
                and e.text == "http://WWW.ok.example" and e.start == start and e.end == mixed.byte_length()
            ):
                mok = True
        assert_true(mok)

        assert_false(any_start(rep("a", off) + "v1.2.3", ENABLE_AUTOLINKS, TagKind.Link))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
