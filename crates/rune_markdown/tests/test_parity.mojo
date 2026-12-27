# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/tests/parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of every test in upstream `tests/parity.rs`.

`Cow::Borrowed` vs `Cow::Owned` identity assertions have no Mojo equivalent (every payload is an
owned String); the value and range parts of those assertions are kept.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_parser import insert_reference, parse_ext, root_table_rows
from rune_markdown.md_testutil import (
    all_text,
    checked,
    count_kind,
    count_start,
    expect_list,
    has_start,
    has_text,
    link_dests,
    parse,
    rep,
    slice_of,
    texts,
    u,
)
from rune_markdown.md_types import (
    ENABLE_AUTOLINKS,
    ENABLE_MATH,
    ENABLE_SMART_PUNCTUATION,
    ENABLE_TABLES,
    ENABLE_TASKLISTS,
    TABLES_INTERRUPT_PARAGRAPH,
    ALL_BITS,
    Event,
    EventKind,
    LinkType,
    MAX_NESTING_DEPTH,
    Options,
    TagKind,
)


def body_rows(src: String) -> List[List[String]]:
    var rows = List[List[String]]()
    var in_row = False
    var in_cell = False
    var cur_row = List[String]()
    var cur_cell = String()
    var ev = parse(src, ENABLE_TABLES).events.copy()
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.TableRow:
            in_row = True
            cur_row = List[String]()
        elif e.kind == EventKind.End and e.tag == TagKind.TableRow:
            in_row = False
            rows.append(cur_row.copy())
            cur_row = List[String]()
        elif e.kind == EventKind.Start and e.tag == TagKind.TableCell and in_row:
            in_cell = True
            cur_cell = String()
        elif e.kind == EventKind.End and e.tag == TagKind.TableCell and in_row:
            in_cell = False
            cur_row.append(cur_cell)
            cur_cell = String()
        elif (e.kind == EventKind.Text or e.kind == EventKind.Code) and in_cell:
            cur_cell += e.text
    if in_cell:
        pass
    return rows^


def test_table_autocomplete_cap_counts_only_padded_cells() raises:
    comptime COLS = 1024
    comptime FULL_ROWS = 257
    comptime MAX_AUTO = 1 << 18
    var header = rep("|a", COLS) + "|\n"
    var delim = rep("|-", COLS) + "|\n"
    var empty_row = rep("|", COLS + 1) + "\n"
    var tail_row = rep("|", COLS) + "tail|\n"
    var src = header + delim
    for _ in range(FULL_ROWS - 1):
        src += empty_row
    src += tail_row
    src += "|last|\n"

    var ev = parse(src, ENABLE_TABLES).events.copy()
    var cells = 0
    var depth = 0
    var saw_tail = False
    var saw_last = False
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.TableCell:
            cells += 1
            depth += 1
        elif e.kind == EventKind.End and e.tag == TagKind.TableCell:
            depth -= 1
        elif e.kind == EventKind.Text and e.text == "tail":
            saw_tail = True
        elif e.kind == EventKind.Text and e.text == "last":
            saw_last = True
    assert_equal(depth, 0)
    assert_true(saw_tail, "actual cell past 262,144 real cells must not be dropped")
    assert_true(saw_last, "actual cell in trailing short row must not be dropped")
    assert_equal(cells, (1 + FULL_ROWS + 1) * COLS)

    comptime SHORT_ROWS = 300
    var short_src = header + delim
    for _ in range(SHORT_ROWS):
        short_src += "|x|\n"
    var sev = parse(short_src, ENABLE_TABLES).events.copy()
    var short_cells = 0
    var real_x = 0
    var short_depth = 0
    for i in range(len(sev)):
        ref e = sev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.TableCell:
            short_cells += 1
            short_depth += 1
        elif e.kind == EventKind.End and e.tag == TagKind.TableCell:
            short_depth -= 1
        elif e.kind == EventKind.Text and e.text == "x":
            real_x += 1
    assert_equal(short_depth, 0)
    assert_equal(real_x, SHORT_ROWS)
    assert_equal(short_cells, COLS + SHORT_ROWS + MAX_AUTO)


def test_empty_task_list_markers_at_eol_and_eof() raises:
    var basic = parse("- [x]\n- [ ]", ENABLE_TASKLISTS).events.copy()
    var marks = List[Bool]()
    for i in range(len(basic)):
        if basic[i].kind == EventKind.TaskListMarker:
            marks.append(basic[i].flag)
    assert_equal(len(marks), 2)
    assert_true(marks[0])
    assert_false(marks[1])

    var src = "- [x]\n- [ ]\n- [X]\r\n- [x]   \n- [ ]"
    var ev = parse(src, ENABLE_TASKLISTS).events.copy()
    var got = List[String]()
    var want: List[String] = ["1[x]", "0[ ]", "1[X]", "1[x]", "0[ ]"]
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.TaskListMarker:
            got.append(String("1" if e.flag else "0") + slice_of(src, e.start, e.end))
        assert_false(e.kind == EventKind.Text, "unexpected text event in empty task list")
    expect_list(got, want)

    var non_tasks = "- [x]text\n- [~]\n- [x][ref]\n\n[ref]: /u\n"
    assert_equal(count_kind(parse(non_tasks, ENABLE_TASKLISTS).events, EventKind.TaskListMarker), 0)

    var cont = parse("- [x]\n  body\n", ENABLE_TASKLISTS).events.copy()
    var saw_marker = False
    for i in range(len(cont)):
        if cont[i].kind == EventKind.TaskListMarker and cont[i].flag:
            saw_marker = True
    assert_true(saw_marker)
    assert_true(has_text(cont, EventKind.Text, "body"))


def test_table_double_backslash_before_pipe_matches_pulldown_cmark() raises:
    var r1 = body_rows("| A | B |\n| - | - |\n| a \\\\| b | c |\n")
    assert_equal(len(r1), 1)
    expect_list(r1[0], ["a | b", "c"])

    var code_src = "| A | B |\n| - | - |\n| `a\\\\|b` | `c\\|d` |\n"
    var ev = parse(code_src, ENABLE_TABLES).events.copy()
    expect_list(texts(ev, EventKind.Code), ["a\\|b", "c|d"])

    var r2 = body_rows("| A |\n| - |\n| a \\\\|\n")
    assert_equal(len(r2), 1)
    expect_list(r2[0], ["a |"])

    var r3 = body_rows("| H \\\\| 1 | H2 |\n| - | - |\n| x | y |\n")
    assert_equal(len(r3), 1)
    expect_list(r3[0], ["x", "y"])

    var r4 = body_rows("| A | B |\n| - | - |\n| `a\\\\|b |\n")
    assert_equal(len(r4), 1)
    expect_list(r4[0], ["`a|b", ""])


def test_reference_labels_use_unicode_full_case_folding() raises:
    var src = String()
    src += "[" + u(0x3A3) + "] [" + u(0x3C3) + "] [" + u(0x3C2) + "] "
    src += "[" + u(0x1E9E) + "] [" + u(0xDF) + "] [SS] "
    src += "[" + u(0xFB01) + "] [FI] "
    src += "[" + u(0x130) + "] [i" + u(0x307) + "] [I" + u(0x307) + "] "
    src += "[" + u(0x17F) + "] [S] "
    src += "[" + u(0xB5) + "] [" + u(0x39C) + "] "
    src += "[" + u(0x212A) + "] [k] "
    src += "[" + u(0x1FB2) + "] [" + u(0x1FBA) + u(0x399) + "] "
    src += "[" + u(0xFB03) + "] [FFI] "
    src += "[" + u(0x13A0) + "] [" + u(0xAB70) + "] "
    src += "[" + u(0x1F88) + "] [" + u(0x1F80) + "]\n\n"
    src += "[" + u(0x3C2) + "]: /sigma\n"
    src += "[ss]: /sharp\n"
    src += "[fi]: /lig-fi\n"
    src += "[i" + u(0x307) + "]: /dotted-i\n"
    src += "[s]: /long-s\n"
    src += "[" + u(0x3BC) + "]: /mu\n"
    src += "[K]: /kelvin\n"
    src += "[" + u(0x1F70) + u(0x3B9) + "]: /greek-iota\n"
    src += "[ffi]: /lig-ffi\n"
    src += "[" + u(0x13A0) + "]: /cherokee\n"
    src += "[" + u(0x1F00) + u(0x3B9) + "]: /greek-alpha-iota\n"

    var r = parse(src, 0)
    var a = r.refdefs.get(u(0x3A3))
    assert_true(Bool(a))
    assert_equal(r.refdefs.defs[a.value()].dest, "/sigma")
    var b = r.refdefs.get(u(0x1E9E))
    assert_true(Bool(b))
    assert_equal(r.refdefs.defs[b.value()].dest, "/sharp")

    var want: List[String] = [
        "/sigma", "/sigma", "/sigma",
        "/sharp", "/sharp", "/sharp",
        "/lig-fi", "/lig-fi",
        "/dotted-i", "/dotted-i", "/dotted-i",
        "/long-s", "/long-s",
        "/mu", "/mu",
        "/kelvin", "/kelvin",
        "/greek-iota", "/greek-iota",
        "/lig-ffi", "/lig-ffi",
        "/cherokee", "/cherokee",
        "/greek-alpha-iota", "/greek-alpha-iota",
    ]
    var got = List[String]()
    for i in range(len(r.events)):
        ref e = r.events[i]
        if e.kind == EventKind.Start and e.tag == TagKind.Link:
            got.append(e.text)
    expect_list(got, want)


def test_new_ext_with_max_block_depth_overrides_default_cap() raises:
    var src = rep("> ", 600) + "leaf"
    assert_equal(count_start(parse(src, 0).events, TagKind.BlockQuote), MAX_NESTING_DEPTH)
    assert_equal(count_start(parse(src, 0, 1024).events, TagKind.BlockQuote), 600)


def list_starts(src: String, bits: Int) -> List[String]:
    """One entry per `Start(List)`: the start number, or `-` for an unordered list."""
    var out = List[String]()
    var ev = parse(src, bits).events.copy()
    for i in range(len(ev)):
        if ev[i].kind == EventKind.Start and ev[i].tag == TagKind.List:
            out.append(String(ev[i].level) if ev[i].flag else String("-"))
    return out^


def test_list_boundary_interruption_matches_commonmark_and_pulldown_cmark() raises:
    var quoted = "> - one\n> - [x] two\n>   - nested\n> 3. third\n"
    expect_list(list_starts(quoted, ENABLE_TASKLISTS), ["-", "-", "3"])

    var ev = parse(quoted, ENABLE_TASKLISTS).events.copy()
    var list_depth = 0
    var third_depth = -1
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.List:
            list_depth += 1
        elif e.kind == EventKind.End and e.tag == TagKind.List:
            list_depth -= 1
        elif e.kind == EventKind.Text and e.text == "third":
            third_depth = list_depth
    assert_equal(third_depth, 1)

    expect_list(list_starts("1. foo\n2. bar\n3) baz\n", 0), ["1", "3"])
    assert_equal(count_start(parse("1. first\n   2) not nested\n", 0).events, TagKind.List), 1)


def inline_html_pairs(src: String) -> List[Event]:
    return parse(src, 0).events.copy()


def test_crlf_inline_and_block_html_ranges_match_pulldown_cmark() raises:
    var inl_src = "hello <span\r\nclass=\"a\">x</span>"
    var ev = parse(inl_src, 0).events.copy()
    var tags = List[Int]()
    for i in range(len(ev)):
        if ev[i].kind == EventKind.InlineHtml:
            tags.append(i)
    assert_equal(len(tags), 2)
    assert_equal(ev[tags[0]].text, "<span\r\nclass=\"a\">")
    assert_equal(ev[tags[0]].start, 6)
    assert_equal(ev[tags[0]].end, 23)
    assert_equal(slice_of(inl_src, 6, 23), "<span\r\nclass=\"a\">")

    var q_src = "> hello <span\r\n> class=\"a\">x</span>"
    var qev = parse(q_src, 0).events.copy()
    var q_open = String()
    var found = False
    for i in range(len(qev)):
        if not found and qev[i].kind == EventKind.InlineHtml and qev[i].text.startswith("<span"):
            q_open = qev[i].text
            found = True
    assert_true(found, "expected inline html open tag")
    assert_equal(q_open, "<span\nclass=\"a\">")

    var blk_src = "<div>\r\nhello\r\n</div>\r\n"
    var bev = parse(blk_src, 0).events.copy()
    var htmls = List[Event]()
    for i in range(len(bev)):
        if bev[i].kind == EventKind.Html:
            htmls.append(bev[i].copy())
    var want_t: List[String] = ["<div>", "\n", "hello", "\n", "</div>", "\n"]
    var want_s: List[Int] = [0, 6, 7, 13, 14, 21]
    var want_e: List[Int] = [5, 7, 12, 14, 20, 22]
    assert_equal(len(htmls), 6)
    for i in range(6):
        assert_equal(htmls[i].text, want_t[i])
        assert_equal(htmls[i].start, want_s[i])
        assert_equal(htmls[i].end, want_e[i])


def test_table_cell_ranges_preserve_raw_pipe_delimited_slices() raises:
    var src = "| a | b |\n|---|---|\n| $x$ | $y$ |\n|z|\n"
    var ev = parse(src, ENABLE_TABLES).events.copy()
    var cells = List[Event]()
    var text_ranges = List[Event]()
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.TableCell:
            cells.append(e.copy())
        elif e.kind == EventKind.Text and e.text == "$x$":
            text_ranges.append(e.copy())
    assert_equal(slice_of(src, cells[2].start, cells[2].end), " $x$ ")
    assert_equal(slice_of(src, cells[3].start, cells[3].end), " $y$ ")
    assert_equal(len(text_ranges), 1)
    assert_true(cells[2].start < text_ranges[0].start)
    assert_true(text_ranges[0].end < cells[2].end)
    assert_equal(slice_of(src, cells[4].start, cells[4].end), "z")
    assert_equal(cells[5].start, cells[5].end)

    var open_end = "a | b  \n---|---\nx | y\t \r\n| p | q |  \n"
    var oev = parse(open_end, ENABLE_TABLES).events.copy()
    var got = List[String]()
    for i in range(len(oev)):
        if oev[i].kind == EventKind.Start and oev[i].tag == TagKind.TableCell:
            got.append(slice_of(open_end, oev[i].start, oev[i].end))
    expect_list(got, ["a ", " b  ", "x ", " y\t ", " p ", " q "])


def collect_autolinks(src: String, bits: Int) -> List[String]:
    return link_dests(parse(src, bits).events, LinkType.Autolink)


def collect_text(src: String, bits: Int) -> String:
    return all_text(parse(src, bits).events)


def test_bare_autolinks_coalesce_unmatched_delimiters_and_brackets() raises:
    var src = "visit (https://en.wikipedia.org/wiki/Rust_(lang)), https://ex.org/a_b_(c) and https://ex.org/p[0]."
    expect_list(
        collect_autolinks(src, ENABLE_AUTOLINKS),
        ["https://en.wikipedia.org/wiki/Rust_(lang)", "https://ex.org/a_b_(c)", "https://ex.org/p[0]"],
    )
    var bracketed = "[https://example.com] [https://example.com/path] https://example.com/a[0] [https://example.com/a[0]]"
    expect_list(
        collect_autolinks(bracketed, ENABLE_AUTOLINKS),
        [
            "https://example.com",
            "https://example.com/path",
            "https://example.com/a[0]",
            "https://example.com/a[0]",
        ],
    )


def html_events(src: String) -> List[String]:
    return texts(parse(src, 0).events, EventKind.InlineHtml)


def test_inline_html_comments_allow_double_hyphens_and_close_short_forms() raises:
    expect_list(html_events("x <!-- foo -- bar --> y"), ["<!-- foo -- bar -->"])
    expect_list(html_events("x <!-- a --- b --> y"), ["<!-- a --- b -->"])
    expect_list(html_events("x <!-- a ---> y"), ["<!-- a --->"])
    expect_list(html_events("x <!----> y"), ["<!---->"])
    expect_list(html_events("x <!-----> y"), ["<!----->"])

    expect_list(html_events("x <!--> foo -->"), ["<!-->"])
    assert_equal(collect_text("x <!--> foo -->", 0), "x  foo -->")
    expect_list(html_events("x <!---> foo -->"), ["<!--->"])
    assert_equal(collect_text("x <!---> foo -->", 0), "x  foo -->")
    expect_list(html_events("x <!-- a <!-- b -->"), ["<!-- a <!-- b -->"])
    expect_list(html_events("x <!-- a <!-- b --> c -->"), ["<!-- a <!-- b -->"])
    assert_equal(collect_text("x <!-- a <!-- b --> c -->", 0), "x  c -->")
    expect_list(html_events("x <!--<!--> y"), ["<!--<!-->"])

    assert_equal(len(html_events("x <!-- a -- b")), 0)
    assert_equal(len(html_events("x <!-- a <!-- b")), 0)
    assert_equal(len(html_events("x <!-- " + rep("--", 5000))), 0)


def test_bare_url_cache_keeps_invalid_tokens_linear_and_recovers_valid_urls() raises:
    var o = ENABLE_AUTOLINKS
    expect_list(collect_autolinks("(https://x/(https://good.example)", o), ["https://good.example"])
    expect_list(collect_autolinks("http://(http://(https://ok.example", o), ["https://ok.example"])
    expect_list(collect_autolinks("(https://bad),(https://good.example)", o), ["https://good.example"])
    expect_list(collect_autolinks("_www.a..b_www.good.example", o), ["http://www.good.example"])
    expect_list(collect_autolinks("_www.a_b_https://good.example", o), ["https://good.example"])
    expect_list(
        collect_autolinks(rep("_www.a_b", 5000) + "((https://tail.example", o), ["https://tail.example"]
    )
    expect_list(
        collect_autolinks(rep("(http://", 5000) + " https://after.example", o), ["https://after.example"]
    )


def test_smart_punctuation_preserves_urls_and_handles_dash_runs() raises:
    var opts = ENABLE_SMART_PUNCTUATION | ENABLE_AUTOLINKS
    var src = "a--b https://example.com/a--b---c...d www.example.com/x--y ... <https://angle.example/p--q> https://example.com/foo's"
    expect_list(
        collect_autolinks(src, opts),
        [
            "https://example.com/a--b---c...d",
            "http://www.example.com/x--y",
            "https://angle.example/p--q",
            "https://example.com/foo's",
        ],
    )
    var en = u(0x2013)
    var em = u(0x2014)
    var el = u(0x2026)
    assert_equal(
        collect_text(src, opts),
        "a" + en + "b https://example.com/a--b---c...d www.example.com/x--y " + el
        + " https://angle.example/p--q https://example.com/foo's",
    )
    expect_list(
        collect_autolinks("(https://example.com/a--b) [https://example.com/c---d]", opts),
        ["https://example.com/a--b", "https://example.com/c---d"],
    )
    expect_list(collect_autolinks("https://example.com/a--b...", opts), ["https://example.com/a--b"])
    assert_equal(collect_text("https://example.com/a--b...", opts), "https://example.com/a--b" + el)
    assert_equal(collect_text("\\-- -\\- \\... ..\\.", opts), "-- -- ... ...")
    assert_equal(
        collect_text("<https://angle.example/a--b>", ENABLE_SMART_PUNCTUATION), "https://angle.example/a--b"
    )

    var expected: List[String] = ["-", en, em, en + en, em + en, em + em, em + en + en, en + en + en + en, em + em + em, en + en + en + en + en]
    for count in range(1, 11):
        var line = "x " + rep("-", count) + " y"
        assert_equal(collect_text(line, ENABLE_SMART_PUNCTUATION), "x " + expected[count - 1] + " y")

    var ev = parse("x ---- y", ENABLE_SMART_PUNCTUATION).events.copy()
    var spans = List[Int]()
    for i in range(len(ev)):
        if ev[i].kind == EventKind.Text and ev[i].text == en:
            spans.append(ev[i].start)
            spans.append(ev[i].end)
    assert_equal(len(spans), 4)
    assert_equal(spans[0], 2)
    assert_equal(spans[1], 4)
    assert_equal(spans[2], 4)
    assert_equal(spans[3], 6)


def check_math(src: String, want_inline: List[String], want_display: List[String]) raises:
    var ev = parse(src, ENABLE_MATH).events.copy()
    expect_list(texts(ev, EventKind.InlineMath), want_inline, src)
    expect_list(texts(ev, EventKind.DisplayMath), want_display, src)


def test_math_rejects_unescaped_inner_dollar_and_preserves_escapes() raises:
    var none = List[String]()
    check_math("$$ $ $$", none, none)
    check_math("$$ 1 $ 2 $$", none, none)
    check_math("$$a $ b$$", none, none)
    check_math("$$a $ $$b$$", none, ["b"])
    check_math("$$a \\$ b$$", none, ["a \\$ b"])
    check_math("$$a \\\\ $ b$$", none, none)
    check_math("$$a\\\\$ b$$", ["a\\\\"], none)
    check_math("$a $ b$", none, none)
    check_math("$a \\$ b$", ["a \\$ b"], none)
    check_math("$5 and $x$", ["x"], none)
    check_math("$a$$b$", ["a", "b"], none)
    check_math("$$$$", none, [""])


def codes(src: String) -> List[String]:
    return texts(parse(src, 0).events, EventKind.Code)


def test_backtick_index_handles_inline_and_overflow_run_lengths() raises:
    var t32 = rep("`", 32)
    var t33 = rep("`", 33)
    var mixed = "p `a` `` `b` `` " + t32 + " c " + t32 + " " + t33 + " d " + t33
    expect_list(codes(mixed), ["a", "`b`", "c", "d"])
    expect_list(codes("p " + t33 + " x " + t32 + " mid " + t32 + " y"), ["mid"])
    assert_equal(len(codes("p " + t33 + " x " + t32 + " y")), 0)
    expect_list(codes("p `` a `b` c"), ["b"])
    var unclosed_small = String("p ")
    for k in range(1, 33):
        unclosed_small += rep("`", k) + " "
    unclosed_small += rep("x", 5000)
    assert_equal(len(codes(unclosed_small)), 0)


def test_table_autocomplete_cap_applies_across_multiple_tables_in_one_document() raises:
    comptime COLS = 1024
    comptime TABLES = 4
    comptime ROWS_PER_TABLE = 100
    comptime MAX_AUTO = 1 << 18
    var header = rep("|a", COLS) + "|\n"
    var delim = rep("|-", COLS) + "|\n"
    var src = String()
    for _ in range(TABLES):
        src += header + delim
        for _ in range(ROWS_PER_TABLE):
            src += "|x|\n"
        src += "\n"
    src += "|h1|h2|\n|-|-|\n|p|\n|r|s|\n"

    var ev = parse(src, ENABLE_TABLES).events.copy()
    var tables = 0
    var cells = 0
    var cur = 0
    var last = 0
    var depth = 0
    var real_x = 0
    var tail = List[String]()
    for i in range(len(ev)):
        ref e = ev[i]
        if e.kind == EventKind.Start and e.tag == TagKind.Table:
            tables += 1
            cur = 0
        elif e.kind == EventKind.End and e.tag == TagKind.Table:
            last = cur
        elif e.kind == EventKind.Start and e.tag == TagKind.TableCell:
            cells += 1
            cur += 1
            depth += 1
        elif e.kind == EventKind.End and e.tag == TagKind.TableCell:
            depth -= 1
        elif e.kind == EventKind.Text and e.text == "x":
            real_x += 1
        elif e.kind == EventKind.Text and (e.text == "p" or e.text == "r" or e.text == "s"):
            tail.append(e.text)
    assert_equal(tables, TABLES + 1)
    assert_equal(depth, 0)
    assert_equal(real_x, TABLES * ROWS_PER_TABLE)
    expect_list(tail, ["p", "r", "s"])
    assert_equal(last, 5)
    assert_equal(cells, TABLES * (COLS + ROWS_PER_TABLE) + 5 + MAX_AUTO)


def inline_links(src: String) -> List[String]:
    return link_dests(parse(src, 0).events, LinkType.Inline)


def test_unclosed_html_tag_with_quoted_gt_does_not_suppress_inner_tags_autolinks_or_angle_dests() raises:
    var dq = '<a title="<b>ok</b> <https://ex.com/a> [l](<https://ex.com/b>)"'
    expect_list(html_events(dq), ["<b>", "</b>"])
    expect_list(collect_autolinks(dq, 0), ["https://ex.com/a"])
    expect_list(inline_links(dq), ["https://ex.com/b"])

    var sq = "<a title='<em>ok</em> <https://ex.com/c> [l](<https://ex.com/d>)' data-x="
    expect_list(html_events(sq), ["<em>", "</em>"])
    expect_list(collect_autolinks(sq, 0), ["https://ex.com/c"])
    expect_list(inline_links(sq), ["https://ex.com/d"])

    expect_list(html_events('<a title="<i>1</i>" class="plain" '), ["<i>", "</i>"])

    var no_gt = '<a title="<b <https://ex.com/x [l](<https://ex.com/y)" data-x='
    assert_equal(len(html_events(no_gt)), 0)
    assert_equal(len(collect_autolinks(no_gt, 0)), 0)
    assert_equal(len(inline_links(no_gt)), 0)
    assert_equal(len(html_events('<a title="<b <https://ex.com/x"')), 0)

    var adv = '<a x="' + rep('<b y="', 4000) + '>"'
    expect_list(html_events(adv), ['<b y="<b y=">'])


def test_failed_angle_link_with_escaped_gt_does_not_suppress_autolinks_or_inline_html() raises:
    expect_list(collect_autolinks("[x](<https://example.com/\\>", 0), ["https://example.com/\\"])
    expect_list(collect_autolinks("[x](<https://example.com/\\> )", 0), ["https://example.com/\\"])
    expect_list(collect_autolinks("[x](<https://example.com/\\\\\\>", 0), ["https://example.com/\\\\\\"])
    expect_list(html_events("[x](<a href=foo\\>"), ["<a href=foo\\>"])
    expect_list(html_events("[x](<a href=foo\\> )"), ["<a href=foo\\>"])
    expect_list(html_events("[x](<!DECL\\>"), ["<!DECL\\>"])
    expect_list(html_events("[x](<!DECL\\> )"), ["<!DECL\\>"])

    assert_equal(len(collect_autolinks("[x](<https://example.com/", 0)), 0)
    assert_equal(len(html_events("[x](<a href=foo")), 0)
    assert_equal(len(inline_links("[x](<https://example.com/")), 0)

    var rep_escaped = rep("[a](<x\\>", 4000)
    assert_equal(len(inline_links(rep_escaped)), 0)
    assert_equal(len(html_events(rep_escaped)), 0)
    assert_equal(len(collect_autolinks(rep_escaped, 0)), 0)
    var long_escaped = "[a](<" + rep("x\\>", 4000)
    assert_equal(len(inline_links(long_escaped)), 0)
    expect_list(inline_links("[x](<https://example.com/\\\\>)"), ["https://example.com/\\"])


def test_multiline_next_line_refdef_title_with_table_delimiter_lines_preserves_title() raises:
    var src = String("[a]: https://example.com\n\"line1\n")
    for _ in range(200):
        src += "| - |\n\\\"\n| - | - |\n"
    src += "end\"\nH1 | H2\n| - | - |\n"
    var r = parse(src, ENABLE_TABLES)
    var idx = r.refdefs.get("a")
    assert_true(Bool(idx), "next-line multi-line refdef")
    ref d = r.refdefs.defs[idx.value()]
    assert_equal(d.dest, "https://example.com")
    assert_true(d.has_title, "title preserved across table delimiter rows")
    assert_true(d.title.startswith("line1\n| - |\n\"\n| - | - |\n"))
    assert_true(d.title.endswith("\nend"))
    assert_equal(len(d.title.split("| - | - |")) - 1, 200)
    var saw_table2 = False
    for i in range(len(r.events)):
        if r.events[i].kind == EventKind.Start and r.events[i].tag == TagKind.Table and len(r.events[i].aligns) == 2:
            saw_table2 = True
    assert_true(saw_table2)

    var opens: List[String] = ["'", "("]
    var closes: List[String] = ["'", ")"]
    var labels: List[String] = ["sq", "paren"]
    for k in range(2):
        var doc = "[" + labels[k] + "]: /" + labels[k] + "\n" + opens[k] + "first\n| - |\nlast" + closes[k] + "\n"
        var p = parse(doc, ENABLE_TABLES)
        var di = p.refdefs.get(labels[k])
        assert_true(Bool(di), "refdef")
        assert_equal(p.refdefs.defs[di.value()].dest, "/" + labels[k])
        assert_true(p.refdefs.defs[di.value()].has_title)
        assert_equal(p.refdefs.defs[di.value()].title, "first\n| - |\nlast")
        assert_false(has_start(p.events, TagKind.Table))

    var eof_unclosed = String("[eof]: /fallback\n\"never closed\n")
    for _ in range(4000):
        eof_unclosed += "| - |\n"
    var ep = parse(eof_unclosed, ENABLE_TABLES)
    var ei = ep.refdefs.get("eof")
    assert_true(Bool(ei), "EOF fallback refdef")
    assert_equal(ep.refdefs.defs[ei.value()].dest, "/fallback")
    assert_false(ep.refdefs.defs[ei.value()].has_title)
    assert_true(has_start(ep.events, TagKind.Paragraph))
    assert_false(has_start(ep.events, TagKind.Table))

    var bp = parse("[blk]: /blank\n\"still open\n| - |\n\nafter\n", ENABLE_TABLES)
    var bi = bp.refdefs.get("blk")
    assert_true(Bool(bi), "blank-line fallback refdef")
    assert_equal(bp.refdefs.defs[bi.value()].dest, "/blank")
    assert_false(bp.refdefs.defs[bi.value()].has_title)

    var dp = parse("[ok]: /1\n[b]: /2\n\"open\n| - |\n", ENABLE_TABLES)
    var oi = dp.refdefs.get("ok")
    assert_true(Bool(oi))
    assert_equal(dp.refdefs.defs[oi.value()].dest, "/1")
    var ddi = dp.refdefs.get("b")
    assert_true(Bool(ddi), "drained EOF fallback refdef")
    assert_equal(dp.refdefs.defs[ddi.value()].dest, "/2")
    assert_false(dp.refdefs.defs[ddi.value()].has_title)

    var sp = parse("[stx]: /setext\n\"still open\n| - |\n===\n", ENABLE_TABLES)
    var si = sp.refdefs.get("stx")
    assert_true(Bool(si), "setext fallback refdef")
    assert_equal(sp.refdefs.defs[si.value()].dest, "/setext")
    assert_false(sp.refdefs.defs[si.value()].has_title)
    var saw_h1 = False
    for i in range(len(sp.events)):
        if sp.events[i].kind == EventKind.Start and sp.events[i].tag == TagKind.Heading and sp.events[i].level == 1:
            saw_h1 = True
    assert_true(saw_h1)

    var ip = parse("[inv]: /inv\n\"open\n| - |\nclose\" trailing\n| - |\n", ENABLE_TABLES)
    var ii = ip.refdefs.get("inv")
    assert_true(Bool(ii), "invalid title fallback refdef")
    assert_equal(ip.refdefs.defs[ii.value()].dest, "/inv")
    assert_false(ip.refdefs.defs[ii.value()].has_title)
    assert_false(has_start(ip.events, TagKind.Table))


def test_single_line_open_refdef_title_does_not_upgrade_to_table_while_waiting() raises:
    var p = parse("[a]: /u \"open\n| - |\nclose\"", ENABLE_TABLES)
    var i = p.refdefs.get("a")
    assert_true(Bool(i), "same-line multi-line refdef")
    assert_equal(p.refdefs.defs[i.value()].dest, "/u")
    assert_equal(p.refdefs.defs[i.value()].title, "open\n| - |\nclose")
    assert_false(has_start(p.events, TagKind.Table))

    var q = parse("[b]: /v \"open | x\n| - | - |\nclose\"", ENABLE_TABLES)
    var j = q.refdefs.get("b")
    assert_true(Bool(j), "piped same-line refdef")
    assert_equal(q.refdefs.defs[j.value()].dest, "/v")
    assert_equal(q.refdefs.defs[j.value()].title, "open | x\n| - | - |\nclose")
    assert_false(has_start(q.events, TagKind.Table))

    var c = parse("[c]: /w \"open\n| - |\n", ENABLE_TABLES)
    assert_false(Bool(c.refdefs.get("c")))
    assert_false(has_start(c.events, TagKind.Table))


def has_table_events(events: List[Event]) -> Bool:
    return has_start(events, TagKind.Table)


def test_tables_interrupt_paragraph_is_opt_in_and_preserves_refdefs() raises:
    var src = "Intro\n| a | b |\n|---|---|\n| 1 | 2 |\n"
    var opt = ENABLE_TABLES | TABLES_INTERRUPT_PARAGRAPH
    var stricts: List[Int] = [ENABLE_TABLES, ALL_BITS, TABLES_INTERRUPT_PARAGRAPH]
    for k in range(3):
        assert_false(has_table_events(parse(src, stricts[k]).events))
        assert_equal(len(root_table_rows(src, Options(stricts[k]), MAX_NESTING_DEPTH)), 0)

    var pairs = parse(src, opt).events.copy()
    var p_start = False
    var p_end = False
    var t_start = False
    for i in range(len(pairs)):
        ref e = pairs[i]
        if e.tag == TagKind.Paragraph and e.start == 0 and e.end == 5:
            if e.kind == EventKind.Start:
                p_start = True
            elif e.kind == EventKind.End:
                p_end = True
        if (
            e.kind == EventKind.Start
            and e.tag == TagKind.Table
            and len(e.aligns) == 2
            and e.start == 6
            and e.end == 36
        ):
            t_start = True
    assert_true(p_start and p_end and t_start)
    var rows = root_table_rows(src, Options(opt), MAX_NESTING_DEPTH)
    assert_equal(len(rows), 1)
    assert_equal(rows[0][0], 26)
    assert_equal(rows[0][1], 35)

    assert_false(has_table_events(parse("Intro\nNot a header\n|---|\n", opt).events))

    var p_ref = parse("[a]: /u\n| a | b |\n|---|---|\n", opt)
    var ri = p_ref.refdefs.get("a")
    assert_true(Bool(ri))
    assert_equal(p_ref.refdefs.defs[ri.value()].dest, "/u")
    assert_true((not has_start(p_ref.events, TagKind.Paragraph)) and has_table_events(p_ref.events))

    var p_both = parse("[a]: /u\nIntro\n| a | b |\n|---|---|\n", opt)
    var bi = p_both.refdefs.get("a")
    assert_true(Bool(bi))
    assert_equal(p_both.refdefs.defs[bi.value()].dest, "/u")
    assert_true(has_start(p_both.events, TagKind.Paragraph) and has_table_events(p_both.events))

    var p_open = parse("[a]: /u\n\"open\n| a | b |\n|---|---|\nclose\"", opt)
    var oi = p_open.refdefs.get("a")
    assert_true(Bool(oi))
    assert_equal(p_open.refdefs.defs[oi.value()].title, "open\n| a | b |\n|---|---|\nclose")
    assert_false(has_table_events(p_open.events))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
