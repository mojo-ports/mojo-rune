# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/tests/commonmark.rs (second half)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the nine `commonmark.rs` tests not covered by `test_markdown.mojo`.

The `Cow::Borrowed` check in `reference_expansion_budget_caps_owned_clones` is replaced by the
port's `LinkDef.dest_owned` accounting being observable only through the same expansion counts.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_testutil import u, all_text, checked, count_kind, count_start, expect_list, has_start, has_text, link_dests, parse, rep, sigs_nopos, texts
from rune_markdown.md_types import (
    ALL_BITS,
    ENABLE_AUTOLINKS,
    ENABLE_MATH,
    ENABLE_TABLES,
    Event,
    EventKind,
    LinkType,
    MAX_NESTING_DEPTH,
    TagKind,
)


def plain_text(events: List[Event]) -> String:
    var out = String()
    for i in range(len(events)):
        var k = events[i].kind
        if k == EventKind.Text or k == EventKind.Code:
            out += events[i].text
        elif k == EventKind.SoftBreak:
            out += " "
        elif k == EventKind.HardBreak:
            out += "\n"
    return out^


def is_block_container(t: TagKind) -> Bool:
    return t == TagKind.BlockQuote or t == TagKind.List or t == TagKind.Item or t == TagKind.FootnoteDefinition


def is_inline_container(t: TagKind) -> Bool:
    return t == TagKind.Emphasis or t == TagKind.Strong or t == TagKind.Strikethrough or t == TagKind.Link or t == TagKind.Image


def check_depths(events: List[Event]) raises:
    var block_depth = 0
    var inline_depth = 0
    for i in range(len(events)):
        ref e = events[i]
        if e.kind == EventKind.Start:
            if is_block_container(e.tag):
                block_depth += 1
                assert_true(block_depth <= MAX_NESTING_DEPTH)
            elif is_inline_container(e.tag):
                inline_depth += 1
                assert_true(inline_depth <= MAX_NESTING_DEPTH)
        elif e.kind == EventKind.End:
            if is_block_container(e.tag):
                block_depth -= 1
            elif is_inline_container(e.tag):
                inline_depth -= 1
    assert_equal(block_depth, 0)
    assert_equal(inline_depth, 0)


def test_hostile_deep_and_pathological_inputs_stay_bounded() raises:
    var inputs = List[String]()
    inputs.append(rep(">", 10000) + " leaf")
    inputs.append(rep("[", 10000))
    inputs.append(rep("*", 10000))
    inputs.append(rep("*a ", 2000) + rep("a*", 2000))
    inputs.append(rep("- ", 2000) + "item")
    inputs.append(rep("`a ", 10000))
    inputs.append("[a](b 'x " + rep("y", 10000))
    inputs.append(rep("<a ", 10000))
    inputs.append(rep("<", 10000) + ">")
    inputs.append(rep("[a](", 10000))
    inputs.append("https://example.com/" + rep(")", 10000))
    for k in range(len(inputs)):
        check_depths(checked(inputs[k], ALL_BITS))

    var after_bad = checked("[a](b 'unclosed [ok](https://ok.example)", 0)
    assert_true(has_text_start_link(after_bad, "https://ok.example"))


def has_text_start_link(events: List[Event], dest: String) -> Bool:
    for i in range(len(events)):
        if events[i].kind == EventKind.Start and events[i].tag == TagKind.Link and events[i].text == dest:
            return True
    return False


def test_interrupted_paragraphs_and_tables_preserve_following_blocks() raises:
    var evs = checked("text\n# Heading\n", 0)
    expect_list(
        sigs_nopos(evs),
        ["Start:Paragraph", "Text:text", "End:Paragraph", "Start:Heading", "Text:Heading", "End:Heading"],
    )
    assert_equal(evs[3].level, 1)

    var quote = checked("before\n> quoted\n", 0)
    var saw_quote = False
    for i in range(len(quote)):
        if quote[i].kind == EventKind.Start and quote[i].tag == TagKind.BlockQuote and quote[i].bq == 0:
            saw_quote = True
    assert_true(saw_quote)
    assert_equal(count_kind(checked("before\n***\n", 0), EventKind.Rule), 1)
    var fence = checked("before\n```rs\nlet x = 1;\n```\n", 0)
    var saw_fence = False
    for i in range(len(fence)):
        if fence[i].kind == EventKind.Start and fence[i].tag == TagKind.CodeBlock and fence[i].flag:
            saw_fence = True
    assert_true(saw_fence)
    assert_true(has_start(checked("before\n<div>\nhi\n</div>\n", 0), TagKind.HtmlBlock))
    var tbl = checked("| a |\n| - |\n| 1 |\n# After\n", ENABLE_TABLES)
    assert_true(has_start(tbl, TagKind.Table))
    var h1 = False
    for i in range(len(tbl)):
        if tbl[i].kind == EventKind.Start and tbl[i].tag == TagKind.Heading and tbl[i].level == 1:
            h1 = True
    assert_true(h1)


def count_lists_items(src: String) raises -> Tuple[Int, Int]:
    var evs = checked(src, 0)
    return (count_start(evs, TagKind.List), count_start(evs, TagKind.Item))


def test_ordered_list_sibling_items_and_interruption_rules() raises:
    var sibs = checked("1. first\n2. second\n3. third\n", 0)
    var lists1 = 0
    for i in range(len(sibs)):
        if sibs[i].kind == EventKind.Start and sibs[i].tag == TagKind.List and sibs[i].flag and sibs[i].level == 1:
            lists1 += 1
    assert_equal(lists1, 1)
    assert_equal(count_start(sibs, TagKind.Item), 3)
    assert_equal(count_start(checked("3. third\n4. fourth\n", 0), TagKind.Item), 2)
    var n = count_lists_items("1. first\n   2. not nested\n")
    assert_true(n[0] == 1 and n[1] == 1)
    var d = count_lists_items("1. first\n2) second\n")
    assert_true(d[0] == 2 and d[1] == 2)


def test_reference_expansion_budget_caps_owned_clones() raises:
    var dest = "https://example.com/" + rep("a", 4000) + "&amp;x"
    var src = "[a]: " + dest + "\n\n" + rep("[a] ", 2000) + "\n"
    var expanded = count_start(checked(src, 0), TagKind.Link)
    assert_true(expanded > 0, "first references must still expand")
    assert_true(expanded < 2000, "budget must halt repeated owned expansions (got " + String(expanded) + ")")

    var raw_dest = "https://example.com/" + rep("b", 4000)
    var raw_src = "[b]: " + raw_dest + "\n\n" + rep("[b] ", 2000) + "\n"
    assert_equal(count_start(checked(raw_src, 0), TagKind.Link), 2000)


def test_comment_bare_url_depth_paren_math_and_html5_entities() raises:
    var comments = "x " + rep("<!-- ", 5000) + "a-->"
    var cev = checked(comments, 0)
    var found = False
    for i in range(len(cev)):
        if cev[i].kind == EventKind.InlineHtml and cev[i].text == String(comments[byte = 2:]):
            found = True
    assert_true(found)
    var unclosed = checked("x " + rep("<!-- ", 5000), 0)
    assert_equal(count_kind(unclosed, EventKind.InlineHtml), 0)

    var bad_urls = rep("(https://x/", 5000) + " https://good.example"
    var uev = checked(bad_urls, ENABLE_AUTOLINKS)
    var urls = List[String]()
    for i in range(len(uev)):
        if uev[i].kind == EventKind.Start and uev[i].tag == TagKind.Link:
            urls.append(uev[i].text)
    expect_list(urls, ["https://good.example"])

    var deep_url = rep("*a ", MAX_NESTING_DEPTH) + "https://example.com" + rep(" a*", MAX_NESTING_DEPTH)
    check_depths(checked(deep_url, ENABLE_AUTOLINKS))

    assert_true(has_text_start_link(checked("[outer]([ok](/x)", 0), "/x"))

    var math = checked("$a$$b$ and $$$$", ENABLE_MATH)
    expect_list(texts(math, EventKind.InlineMath), ["a", "b"])
    assert_true(has_text(math, EventKind.DisplayMath, ""))

    var ent = "&AMP;&LT;&GT;&QUOT;&COPY;&REG;&TRADE;&Dcaron;&ngE;&CounterClockwiseContourIntegral;"
    var want = String('&<>"') + u(0xA9) + u(0xAE) + u(0x2122) + u(0x10E) + u(0x2267) + u(0x338) + u(0x2233)
    assert_equal(plain_text(checked(ent, 0)), want)


def test_adversarial_unclosed_refdef_title_before_delimiter_lines_stays_linear() raises:
    var unclosed = String('[a]: https://example.com "unclosed\n')
    for _ in range(4000):
        unclosed += "| - | - |\n"
    var p = parse(unclosed, ENABLE_TABLES)
    assert_true(p.refdefs.is_empty())
    assert_false(has_start(p.events, TagKind.Table))

    var with_close = String('[a]: https://example.com "line1\n')
    for _ in range(200):
        with_close += '\\"\n| - | - |\n'
    with_close += '"\nH1 | H2\n| - | - |\n'
    var q = parse(with_close, ENABLE_TABLES)
    var qi = q.refdefs.get("a")
    assert_true(Bool(qi), "closed multi-line refdef")
    assert_equal(q.refdefs.defs[qi.value()].dest, "https://example.com")
    assert_true(q.refdefs.defs[qi.value()].has_title)
    assert_true(q.refdefs.defs[qi.value()].title.startswith('line1\n"\n'))
    var table2 = False
    for i in range(len(q.events)):
        if q.events[i].kind == EventKind.Start and q.events[i].tag == TagKind.Table and len(q.events[i].aligns) == 2:
            table2 = True
    assert_true(table2)

    var drained = parse('[ok1]: /1\n[ok2]: /2\n[b]: /3 "open\n| - | - |\n"\n', ENABLE_TABLES)
    var bi = drained.refdefs.get("b")
    assert_true(Bool(bi), "drained follow-up refdef")
    assert_equal(drained.refdefs.defs[bi.value()].dest, "/3")
    assert_true(drained.refdefs.defs[bi.value()].has_title)
    assert_equal(drained.refdefs.defs[bi.value()].title, "open\n| - | - |\n")

    var nl = parse("[a]:\n|---|---|\n", ENABLE_TABLES)
    var ni = nl.refdefs.get("a")
    assert_true(Bool(ni))
    assert_equal(nl.refdefs.defs[ni.value()].dest, "|---|---|")


def list_starts(src: String) raises -> List[String]:
    var out = List[String]()
    var evs = checked(src, 0)
    for i in range(len(evs)):
        if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.List:
            out.append(String(evs[i].level) if evs[i].flag else String("-"))
    return out^


def test_lazy_continuation_rejects_non_one_ordered_and_empty_list_markers() raises:
    var srcs: List[String] = ["> foo\n2. bar\n", "> foo\n-\n"]
    var texts_: List[String] = ["foo 2. bar", "foo -"]
    for k in range(2):
        var evs = checked(srcs[k], 0)
        assert_false(has_start(evs, TagKind.List), srcs[k])
        var quotes = 0
        for i in range(len(evs)):
            if evs[i].kind == EventKind.Start and evs[i].tag == TagKind.BlockQuote and evs[i].bq == 0:
                quotes += 1
        assert_equal(quotes, 1)
        assert_equal(plain_text(evs), texts_[k])

    var nested = checked("> - a\n2. b\n", 0)
    var unordered = 0
    var ordered = 0
    for i in range(len(nested)):
        if nested[i].kind == EventKind.Start and nested[i].tag == TagKind.List:
            if nested[i].flag:
                ordered += 1
            else:
                unordered += 1
    assert_equal(unordered, 1)
    assert_equal(ordered, 0)
    assert_equal(plain_text(nested), "a 2. b")

    expect_list(list_starts("> foo\n1. bar\n"), ["1"])
    expect_list(list_starts("> foo\n- bar\n"), ["-"])
    expect_list(list_starts("- a\n2) b\n"), ["-", "2"])


def has_para(src: String) raises -> Bool:
    return has_start(checked(src, 0), TagKind.Paragraph)


def code_text(src: String) raises -> String:
    var evs = checked(src, 0)
    var in_code = False
    var out = String()
    for i in range(len(evs)):
        ref e = evs[i]
        if e.kind == EventKind.Start and e.tag == TagKind.CodeBlock:
            in_code = True
        elif e.kind == EventKind.End and e.tag == TagKind.CodeBlock:
            in_code = False
        elif e.kind == EventKind.Text and in_code:
            out += e.text
    return out^


def para_count(src: String) raises -> Int:
    return count_start(checked(src, 0), TagKind.Paragraph)


def test_list_tightness_handles_indented_blank_lines_and_removed_refdefs() raises:
    assert_false(has_para("- [ref]: /u\n\n  para\n"))
    assert_true(has_para("- para1\n\n  [ref]: /u\n  para2\n"))
    assert_true(has_para("- para1\n\n  [ref]: /u\n- item2\n"))
    assert_true(has_para("- # h\n  [ref]: /u\n\n  para2\n"))
    assert_false(has_para("- # h\n  [ref]: /u\n  para2\n"))

    assert_true(has_para("- # h\n\n  para\n"))
    assert_false(has_para("- # h\n  para\n"))
    assert_true(has_para("- # h\n\n  [ref]: /u\n  para\n"))
    assert_false(has_para("- # h\n\n  [ref]: /u\n"))
    assert_true(has_para("- h\n  ---\n\n  para\n"))
    assert_true(has_para("- ***\n\n  para\n"))
    assert_true(has_para("- ```\n  x\n  ```\n\n  para\n"))
    assert_true(has_para("- <!-- c -->\n\n  para\n"))
    assert_equal(para_count("- > q\n\n  para\n"), 2)
    assert_equal(para_count("- > q\n  >\n  > r\n- b\n"), 2)

    assert_false(has_para("- ```\n\n  ```\n"))
    assert_false(has_para("- ```\n\n  ```\n  para\n"))
    var depth = 0
    var outer = 0
    var inner = 0
    var evs = checked("- a\n  - b\n\n  - c\n- d\n", 0)
    for i in range(len(evs)):
        ref e = evs[i]
        if e.kind == EventKind.Start and e.tag == TagKind.List:
            depth += 1
        elif e.kind == EventKind.End and e.tag == TagKind.List:
            depth -= 1
        elif e.kind == EventKind.Start and e.tag == TagKind.Paragraph:
            if depth == 1:
                outer += 1
            elif depth == 2:
                inner += 1
    assert_equal(outer, 0)
    assert_equal(inner, 2)

    assert_true(has_para("-     code\n        \n- item2\n"))
    assert_equal(code_text("-     code\n        \n- item2\n"), "code\n")
    assert_equal(code_text(">     code\n>   \t\n"), "code\n")
    assert_equal(code_text("    code\n      \n    more\n"), "code\n  \nmore\n")


def test_table_rejects_columns_past_1024_and_type7_accepts_closing_pre() raises:
    var hdr_1024 = rep("|a", 1024) + "|\n"
    var delim_1024 = rep("|-", 1024) + "|\n"
    var hdr_1025 = rep("|a", 1025) + "|\n"
    var delim_1025 = rep("|-", 1025) + "|\n"
    var delim_bad = rep("|-", 1024) + "|bad|\n"
    var delim_esc = rep("|-", 1024) + "|-\\|-|\n"
    var srcs: List[String] = [
        hdr_1025 + delim_1025, hdr_1025 + delim_1024, hdr_1024 + delim_1025, hdr_1025 + delim_bad, hdr_1025 + delim_esc,
    ]
    for k in range(len(srcs)):
        var evs = checked(srcs[k], ENABLE_TABLES)
        assert_false(has_start(evs, TagKind.Table))
        assert_true(has_start(evs, TagKind.Paragraph))

    var body_1025 = rep("|a", 1023) + "|last|extra|\n"
    var ok = checked(hdr_1024 + delim_1024 + body_1025, ENABLE_TABLES)
    var has1024 = False
    for i in range(len(ok)):
        if ok[i].kind == EventKind.Start and ok[i].tag == TagKind.Table and len(ok[i].aligns) == 1024:
            has1024 = True
    assert_true(has1024)
    assert_true(has_text(ok, EventKind.Text, "last"))
    assert_false(has_text(ok, EventKind.Text, "extra"))

    expect_list(sigs_nopos(checked("</pre>\n", 0)), ["Start:HtmlBlock", "Html:</pre>\n", "End:HtmlBlock"])
    assert_false(has_start(checked("para\n</pre>\n", 0), TagKind.HtmlBlock))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
