# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/tests/commonmark.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the upstream `commonmark.rs` integration tests (behavioural assertions)."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_util import push_cp, sub, to_bytes
from rune_markdown.md_parser import parse_ext, parse_inline_only
from rune_markdown.md_types import (
    ENABLE_AUTOLINKS,
    ENABLE_FOOTNOTES,
    ENABLE_GFM,
    ENABLE_HEADING_ATTRIBUTES,
    ENABLE_MATH,
    ENABLE_STRIKETHROUGH,
    ENABLE_TABLES,
    ENABLE_TASKLISTS,
    Alignment,
    Event,
    EventKind,
    LinkType,
    Options,
    TagKind,
)


def evs(src: String, bits: Int) raises -> List[Event]:
    var r = parse_ext(src, Options(bits))
    # structural validity: ranges in bounds and tags balanced
    var stack = List[TagKind]()
    for i in range(len(r.events)):
        ref e = r.events[i]
        assert_true(e.start <= e.end and e.end <= src.byte_length())
        if e.kind == EventKind.Start:
            stack.append(e.tag)
        elif e.kind == EventKind.End:
            assert_true(len(stack) > 0 and stack.pop() == e.tag)
    assert_equal(len(stack), 0)
    return r.events.copy()


def count_start(events: List[Event], tag: TagKind) -> Int:
    var n = 0
    for i in range(len(events)):
        if events[i].kind == EventKind.Start and events[i].tag == tag:
            n += 1
    return n


def has_event(events: List[Event], kind: EventKind, text: String) -> Bool:
    for i in range(len(events)):
        if events[i].kind == kind and events[i].text == text:
            return True
    return False


def plain_text(events: List[Event]) -> String:
    var s = String()
    for i in range(len(events)):
        var k = events[i].kind
        if k == EventKind.Text or k == EventKind.Code:
            s += events[i].text
        elif k == EventKind.SoftBreak:
            s += " "
        elif k == EventKind.HardBreak:
            s += "\n"
    return s^


comptime KIT = ENABLE_STRIKETHROUGH | ENABLE_TABLES | ENABLE_TASKLISTS


def test_atx_and_setext_headings() raises:
    var e = evs("# One\n## Two ##\n### Three###\n#### Four\n##### Five\n###### Six\n####### Not\n", 0)
    var levels = List[Int]()
    for i in range(len(e)):
        if e[i].kind == EventKind.Start and e[i].tag == TagKind.Heading:
            levels.append(e[i].level)
    assert_equal(len(levels), 6)
    for i in range(6):
        assert_equal(levels[i], i + 1)
    assert_true(has_event(e, EventKind.Text, "Two"))
    assert_true(has_event(e, EventKind.Text, "Three###"))
    assert_true(has_event(e, EventKind.Text, "####### Not"))
    var s = evs("Title\n=====\n\nSub\n---\n", 0)
    assert_equal(len(s), 6)
    assert_equal(s[0].level, 1)
    assert_equal(s[1].text, "Title")
    assert_equal(s[3].level, 2)
    assert_equal(s[4].text, "Sub")
    var a = evs('# Intro {#intro .lead data-k="v"}\n', ENABLE_HEADING_ATTRIBUTES)
    assert_true(a[0].flag)
    assert_equal(a[0].text, "intro")
    assert_equal(len(a[0].classes), 1)
    assert_equal(a[0].classes[0], "lead")
    assert_equal(len(a[0].attr_keys), 1)
    assert_equal(a[0].attr_keys[0], "data-k")
    assert_equal(a[0].attr_vals[0], "v")


def test_fenced_and_indented_code_blocks() raises:
    var src = "```rust,ignore\nfn main() {}\n```\n\n~~~\ntilde\n~~~\n\n    ind1\n    ind2\n\n"
    var e = evs(src, 0)
    assert_true(e[0].flag)
    assert_equal(e[0].text, "rust,ignore")
    var unclosed = evs("```python\nprint(1)", 0)
    assert_equal(unclosed[1].text, "print(1)")
    assert_equal(unclosed[0].end, 18)
    var lines = List[String]()
    for i in range(len(e)):
        if e[i].kind == EventKind.Text and e[i].text.startswith("ind"):
            lines.append(e[i].text)
    assert_equal(len(lines), 2)
    assert_equal(lines[0], "ind1\n")
    assert_equal(lines[1], "ind2\n")


def test_lists_tight_loose_nested_and_interrupts() raises:
    assert_equal(count_start(evs("- a\n- b\n", 0), TagKind.Paragraph), 0)
    assert_equal(count_start(evs("- a\n\n- b\n", 0), TagKind.Paragraph), 2)
    var ordered = evs("3. third\n4. fourth\n", 0)
    assert_true(ordered[0].flag)
    assert_equal(ordered[0].level, 3)
    assert_true(ordered[len(ordered) - 1].flag)
    assert_equal(count_start(evs("Heading\n4. item\n", 0), TagKind.List), 0)
    var yes = evs("Heading\n1. item\n", 0)
    assert_equal(count_start(yes, TagKind.List), 1)
    assert_equal(count_start(evs("- a\n* b\n", 0), TagKind.List), 2)
    assert_equal(count_start(evs("- a\n  - b\n\n  - c\n- d\n", 0), TagKind.List), 2)


def test_blockquotes_lazy_and_alerts() raises:
    var lazy = evs("> line one\nlazy two\n", 0)
    assert_equal(plain_text(lazy), "line one lazy two")
    assert_equal(count_start(lazy, TagKind.BlockQuote), 1)
    var alert = evs("> [!WARNING]\n> watch out\n", ENABLE_GFM)
    assert_equal(alert[0].bq, 4)
    assert_equal(plain_text(alert), "watch out")
    assert_equal(evs("> [!WARNING]\n> plain\n", 0)[0].bq, 0)


def test_gfm_tables_strikethrough_tasklists_and_autolinks() raises:
    var tbl = "| L | C | R | N |\n| :--- | :---: | ---: | --- |\n| 1 | `a\\|b` |\n| x | y | z | w | extra |\n"
    var e = evs(tbl, KIT)
    assert_equal(len(e[0].aligns), 4)
    assert_true(e[0].aligns[0] == Alignment.Left)
    assert_true(e[0].aligns[1] == Alignment.Center)
    assert_true(e[0].aligns[2] == Alignment.Right)
    assert_true(e[0].aligns[3] == Alignment.Unset)
    assert_equal(count_start(e, TagKind.TableCell), 12)
    assert_true(has_event(e, EventKind.Code, "a|b"))
    assert_false(has_event(e, EventKind.Text, "extra"))
    var strike = evs("~~gone~~ and ~one~ and ~~~raw~~~", ENABLE_STRIKETHROUGH)
    assert_equal(count_start(strike, TagKind.Strikethrough), 2)
    var tsrc = "- [ ] todo\n- [x] done\n- [X] upper\n- [~] active\n"
    var tasks = evs(tsrc, KIT)
    var marks = List[String]()
    var checked = List[Bool]()
    for i in range(len(tasks)):
        if tasks[i].kind == EventKind.TaskListMarker:
            marks.append(sub(to_bytes(tsrc), tasks[i].start, tasks[i].end))
            checked.append(tasks[i].flag)
    assert_equal(len(marks), 3)
    assert_equal(marks[0], "[ ]")
    assert_equal(marks[1], "[x]")
    assert_equal(marks[2], "[X]")
    assert_false(checked[0])
    assert_true(checked[1])
    assert_true(checked[2])
    assert_equal(count_start(evs("see https://example.com today", KIT), TagKind.Link), 0)
    var bare = evs("see (https://en.wikipedia.org/wiki/Rust_(lang)), and www.example.org!", ENABLE_AUTOLINKS)
    var urls = List[String]()
    for i in range(len(bare)):
        if bare[i].kind == EventKind.Start and bare[i].tag == TagKind.Link and bare[i].link_type == LinkType.Autolink:
            urls.append(bare[i].text)
    assert_equal(len(urls), 2)
    assert_equal(urls[0], "https://en.wikipedia.org/wiki/Rust_(lang)")
    assert_equal(urls[1], "http://www.example.org")


def test_links_images_refdefs_and_autolinks() raises:
    var src = String(
        '[first]: https://a.example "Title A"\n[FIRST]: https://ignored.example\n\n'
        "[inline](https://i.example/a_(b) 'hi'), [full][first], [first][], [FIRST], "
        '![alt](img.png "pic"), <https://auto.example>, <user@example.com>\n'
    )
    var r = parse_ext(src, Options(0))
    assert_equal(r.refdefs.len(), 1)
    var idx = r.refdefs.get("First").value()
    assert_equal(r.refdefs.defs[idx].dest, "https://a.example")
    assert_equal(r.refdefs.defs[idx].title, "Title A")
    var types = List[LinkType]()
    var dests = List[String]()
    var titles = List[String]()
    var has_img = False
    for i in range(len(r.events)):
        ref e = r.events[i]
        if e.kind == EventKind.Start and e.tag == TagKind.Link:
            types.append(e.link_type)
            dests.append(e.text)
            titles.append(e.title)
        if e.kind == EventKind.Start and e.tag == TagKind.Image and e.text == "img.png" and e.title == "pic":
            has_img = True
    assert_true(has_img)
    assert_equal(len(types), 6)
    assert_true(types[0] == LinkType.Inline)
    assert_true(types[1] == LinkType.Reference)
    assert_true(types[2] == LinkType.Collapsed)
    assert_true(types[3] == LinkType.Shortcut)
    assert_true(types[4] == LinkType.Autolink)
    assert_true(types[5] == LinkType.Email)
    assert_equal(dests[0], "https://i.example/a_(b)")
    assert_equal(titles[0], "hi")
    assert_equal(dests[5], "user@example.com")
    var ref_hr = evs("[x]: /u\n---\n", 0)
    assert_equal(len(ref_hr), 1)
    assert_true(ref_hr[0].kind == EventKind.Rule)


def test_emphasis_nesting_and_intraword_rules() raises:
    var e = evs("***both*** and *a **b*** and foo_bar_baz and foo*bar*baz", 0)
    assert_true(e[1].tag == TagKind.Emphasis)
    assert_true(e[2].tag == TagKind.Strong)
    assert_equal(e[3].text, "both")
    assert_equal(count_start(e, TagKind.Emphasis), 3)
    assert_equal(count_start(e, TagKind.Strong), 2)
    var nested = evs("[outer [inner](https://b.example)](https://a.example)", 0)
    var urls = List[String]()
    for i in range(len(nested)):
        if nested[i].kind == EventKind.Start and nested[i].tag == TagKind.Link:
            urls.append(nested[i].text)
    assert_equal(len(urls), 1)
    assert_equal(urls[0], "https://b.example")


def test_autolinks_inside_links_do_not_nest() raises:
    var uri = evs("[foo <https://example.com>](/url)", 0)
    assert_equal(count_start(uri, TagKind.Link), 1)
    assert_true(has_event(uri, EventKind.Text, "https://example.com"))
    var email = evs("[foo <a@b.com>](/url)", 0)
    assert_equal(count_start(email, TagKind.Link), 1)
    var img = evs("![alt <https://example.com>](/img.png)", 0)
    assert_equal(count_start(img, TagKind.Image), 1)
    assert_equal(count_start(img, TagKind.Link), 1)
    var wrapped = evs("[foo ![bar <https://example.com>](/img.png)](/url)", 0)
    assert_equal(count_start(wrapped, TagKind.Link), 1)
    assert_equal(count_start(wrapped, TagKind.Image), 1)


def test_entities_escapes_breaks_code_spans_and_math() raises:
    var src = "&amp; &lt; &gt; &quot; &copy; &mdash; &#123; &#x1F600; &#0; &#xD800; &nope;"
    var want = String('& < > " \u00A9 \u2014 { ')
    push_cp(want, 0x1F600)
    want += " \uFFFD \uFFFD &nope;"
    assert_equal(plain_text(evs(src, 0)), want)
    var esc = evs("a \\* b", 0)
    assert_equal(esc[1].text, "a ")
    assert_equal(esc[1].end, 2)
    assert_equal(esc[2].text, "*")
    assert_equal(esc[2].start, 3)
    assert_equal(esc[2].end, 4)
    var brk = evs("a  \nb\\\nc\n`` `x` ``", 0)
    var hard = 0
    var soft = 0
    for i in range(len(brk)):
        if brk[i].kind == EventKind.HardBreak:
            hard += 1
        if brk[i].kind == EventKind.SoftBreak:
            soft += 1
    assert_equal(hard, 2)
    assert_equal(soft, 1)
    assert_true(has_event(brk, EventKind.Code, "`x`"))
    var off = evs("$x$ and $$y^2$$", 0)
    assert_false(has_event(off, EventKind.InlineMath, "x"))
    var on = evs("$x$ and $$y^2$$", ENABLE_MATH)
    assert_true(has_event(on, EventKind.InlineMath, "x"))
    assert_true(has_event(on, EventKind.DisplayMath, "y^2"))


def test_footnotes_html_utf8_and_crlf_offsets() raises:
    var fe = evs("Body[^1].\n\n[^1]: Note line 1.\n\n    Note line 2.\n", ENABLE_FOOTNOTES)
    assert_true(has_event(fe, EventKind.FootnoteReference, "1"))
    var found_def = False
    for i in range(len(fe)):
        if fe[i].kind == EventKind.Start and fe[i].tag == TagKind.FootnoteDefinition and fe[i].text == "1":
            found_def = True
    assert_true(found_def)
    var he = evs("<div>\nblock\n</div>\n\nHello <span>world</span> <!-- c -->.\n", 0)
    assert_equal(count_start(he, TagKind.HtmlBlock), 1)
    assert_true(has_event(he, EventKind.InlineHtml, "<span>"))
    var ue = evs("> caf\u00e9 **\u65e5\u672c\u8a9e**\r\n> h\u00e9llo `\u00a4` \u2014 [\u03bb](https://example.org/\u00e9)\r\n", 0x1FFE)
    assert_true(len(ue) > 0)


def test_inline_only_parser() raises:
    var e = parse_inline_only("a *b* [c](d)\ne", Options(0))
    assert_equal(count_start(e, TagKind.Emphasis), 1)
    assert_equal(count_start(e, TagKind.Link), 1)
    assert_equal(count_start(e, TagKind.Paragraph), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
