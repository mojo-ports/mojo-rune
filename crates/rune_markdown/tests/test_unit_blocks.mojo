# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/{tests.rs,html_table_fast_tests.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of upstream's block-level unit tests.

Not portable (they assert Rust representation, not behaviour): `span_lines_transitions_and_slice_access`,
`span_lines_pop_and_drain_prefix` and `single_line_blocks_stay_inline_and_multiline_promote` (the
`SpanLines::{Empty,One,Many}` small-vector enum; the port stores a plain `List[SpanLine]`),
`node_kind_and_span_lines_stay_compact` (`size_of` locks), `type6_packed_pool_invariants` bucket/offset
layout (the port keeps the tag list as one string; its FNV digest, size and lookups are kept) and
`find_quote_close` (fused into `scan_open_tag_cached`; its `TagScan` outcomes are kept). SWAR
alignment loops are kept as plain byte-position checks. `Cow::Borrowed` identity is not checked.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_blocks import root_table_rows, scan_blocks
from rune_markdown.md_html import TagScanKind, TYPE6_TAGS, _contains_type1_close, _is_type6_tag, matches_end, scan_open_tag_cached
from rune_markdown.md_line import split_lines
from rune_markdown.md_parser import parse_ext
from rune_markdown.md_table import MAX_TABLE_COLUMNS, parse_delimiter_row, split_table_row_into
from rune_markdown.md_testutil import expect_list, has_text, rep, sigs, slice_of, u
from rune_markdown.md_tree import NodeKind
from rune_markdown.md_types import (
    ENABLE_GFM,
    ENABLE_HEADING_ATTRIBUTES,
    ENABLE_TABLES,
    ENABLE_TASKLISTS,
    NO_TABLE_CELL_PADDING,
    TABLES_INTERRUPT_PARAGRAPH,
    Alignment,
    EventKind,
    MAX_NESTING_DEPTH,
    Options,
    TableCellSlice,
    TagKind,
)
from rune_markdown.md_util import (
    find_byte,
    find_bytes,
    find_line_ending,
    is_blank_slice,
    push_cp,
    to_bytes,
    unescape_and_decode,
)


def cells_of(s: String, max_cols: Int, mut cells: List[TableCellSlice]) -> Int:
    return split_table_row_into(to_bytes(s), 0, s.byte_length(), max_cols, cells, True)


def test_split_table_row_into_caps_columns_and_matches_count_only() raises:
    var row = "| a | b | c | d |"
    var rb = to_bytes(row)
    var cells = List[TableCellSlice]()
    assert_equal(split_table_row_into(rb, 0, len(rb), 2, cells, True), 3)
    assert_equal(len(cells), 2)
    assert_true(cells[0].raw_start == 1 and cells[0].raw_end == 4 and cells[0].start == 2 and cells[0].end == 3)
    assert_false(cells[0].has_escaped_pipe)
    assert_true(cells[1].raw_start == 5 and cells[1].raw_end == 8 and cells[1].start == 6 and cells[1].end == 7)
    assert_false(cells[1].has_escaped_pipe)
    var none = List[TableCellSlice]()
    assert_equal(split_table_row_into(rb, 0, len(rb), 2, none, False), 3)
    assert_equal(len(none), 0)

    var esc = "x \\| y | z  "
    cells = List[TableCellSlice]()
    assert_equal(cells_of(esc, 2, cells), 2)
    assert_equal(len(cells), 2)
    assert_true(cells[0].has_escaped_pipe)
    assert_equal(slice_of(esc, cells[0].start, cells[0].end), "x \\| y")
    assert_true(cells[1].raw_start == 8 and cells[1].raw_end == esc.byte_length())
    assert_equal(slice_of(esc, cells[1].start, cells[1].end), "z")

    cells = List[TableCellSlice]()
    assert_equal(split_table_row_into(rb, 0, len(rb), 0, cells, True), 1)
    assert_equal(len(cells), 0)
    assert_equal(split_table_row_into(to_bytes("a"), 0, 1, MAX_TABLE_COLUMNS + 10, none, False), 1)


def test_flattened_table_storage_handles_empty_short_exact_and_wide_rows() raises:
    var empty_src = "A | B\n- | -\n"
    var bp_empty = scan_blocks(to_bytes(empty_src), Options(ENABLE_TABLES), MAX_NESTING_DEPTH, True)
    var eid = bp_empty.arena[0].first_child
    assert_true(eid >= 0 and bp_empty.arena[eid].kind == NodeKind.Table, "table node")
    ref et = bp_empty.tables[bp_empty.arena[eid].table]
    assert_equal(et.header_end, 2)
    assert_equal(len(et.cells), 2)
    assert_equal(len(et.rows), 0)

    var src = "A | B | C\n- | - | -\n| 1 |\n| 1 | 2 | 3 |\n| 1 | 2 | 3 | 4 | 5 |\n"
    var bp = scan_blocks(to_bytes(src), Options(ENABLE_TABLES), MAX_NESTING_DEPTH, True)
    var id = bp.arena[0].first_child
    assert_true(id >= 0 and bp.arena[id].kind == NodeKind.Table, "table node")
    ref t = bp.tables[bp.arena[id].table]
    assert_equal(t.header_end, 3)
    assert_equal(len(t.rows), 3)
    assert_equal(t.rows[0].cell_end, 4)
    assert_equal(t.rows[1].cell_end, 7)
    assert_equal(t.rows[2].cell_end, 10)
    assert_equal(len(t.cells), 10)

    var want: List[String] = ["A", "B", "C", "1", "1", "2", "3", "1", "2", "3"]
    var got = List[String]()
    for i in range(len(t.cells)):
        got.append(slice_of(src, t.cells[i].start, t.cells[i].end))
    expect_list(got, want)

    var third = t.cells[9]
    assert_equal(slice_of(src, third.raw_start, third.raw_end), " 3 ")
    assert_equal(Int(to_bytes(src)[third.raw_end]), 124)

    var bp_nc = scan_blocks(to_bytes(src), Options(ENABLE_TABLES), MAX_NESTING_DEPTH, False)
    var id_nc = bp_nc.arena[0].first_child
    ref tn = bp_nc.tables[bp_nc.arena[id_nc].table]
    assert_equal(tn.header_end, 0)
    assert_equal(len(tn.cells), 0)
    assert_equal(len(tn.rows), len(t.rows))
    var expected_rows = List[Tuple[Int, Int]]()
    for i in range(len(tn.rows)):
        assert_equal(tn.rows[i].cell_end, 0)
        assert_equal(tn.rows[i].start, t.rows[i].start)
        assert_equal(tn.rows[i].end, t.rows[i].end)
        expected_rows.append((t.rows[i].start, t.rows[i].end))
    var rtr = root_table_rows(to_bytes(src), Options(ENABLE_TABLES), MAX_NESTING_DEPTH)
    assert_equal(len(rtr), len(expected_rows))
    for i in range(len(rtr)):
        assert_true(rtr[i][0] == expected_rows[i][0] and rtr[i][1] == expected_rows[i][1])


def check_sigs(src: String, bits: Int, want: List[String]) raises:
    var got = sigs(parse_ext(src, Options(bits)).events)
    expect_list(got, want)


def test_table_padding_and_event_offsets_match_spec() raises:
    var src = "A | B\n:-- | --:\n1\n2 | 3 | 4\n"
    var want: List[String] = [
        "Start:Table@0..28", "Start:TableHead@0..5", "Start:TableCell@0..2", "Text:A@0..1",
        "End:TableCell@0..2", "Start:TableCell@3..5", "Text:B@4..5", "End:TableCell@3..5",
        "End:TableHead@0..5", "Start:TableRow@16..17", "Start:TableCell@16..17", "Text:1@16..17",
        "End:TableCell@16..17", "Start:TableCell@17..17", "End:TableCell@17..17", "End:TableRow@16..17",
        "Start:TableRow@18..27", "Start:TableCell@18..20", "Text:2@18..19", "End:TableCell@18..20",
        "Start:TableCell@21..24", "Text:3@22..23", "End:TableCell@21..24", "End:TableRow@18..27",
        "End:Table@0..28",
    ]
    check_sigs(src, ENABLE_TABLES, want)
    var padded = parse_ext(src, Options(ENABLE_TABLES)).events.copy()
    assert_equal(len(padded[0].aligns), 2)
    assert_true(padded[0].aligns[0] == Alignment.Left and padded[0].aligns[1] == Alignment.Right)

    var unpadded = parse_ext(src, Options(ENABLE_TABLES | NO_TABLE_CELL_PADDING)).events.copy()
    var cell_starts = 0
    for i in range(len(unpadded)):
        if unpadded[i].kind == EventKind.Start and unpadded[i].tag == TagKind.TableCell:
            cell_starts += 1
    assert_equal(cell_starts, 5)


def test_inline_span_lines_preserve_heading_attrs_alerts_tasks_and_refdefs() raises:
    var opts = (
        ENABLE_HEADING_ATTRIBUTES | ENABLE_GFM | ENABLE_TASKLISTS | ENABLE_TABLES | TABLES_INTERRUPT_PARAGRAPH
    )
    assert_equal(len(parse_ext("", Options(opts)).events), 0)

    var h = parse_ext("# {#only}\n", Options(opts)).events.copy()
    assert_equal(len(h), 2)
    assert_true(h[0].tag == TagKind.Heading and h[0].level == 1 and h[0].flag and h[0].text == "only")

    var setext = parse_ext("Title\n{.cls}\n===\n", Options(opts)).events.copy()
    assert_true(has_text(setext, EventKind.Text, "Title"))
    for i in range(len(setext)):
        assert_false(setext[i].kind == EventKind.SoftBreak or setext[i].kind == EventKind.HardBreak)

    var alert = parse_ext("> [!NOTE]\n\n> [!TIP]\n> body\n", Options(opts)).events.copy()
    assert_true(alert[0].kind == EventKind.Start and alert[0].bq == 1)
    assert_true(alert[1].kind == EventKind.End and alert[1].bq == 1)
    assert_true(alert[2].kind == EventKind.Start and alert[2].bq == 2)

    var tasks = parse_ext("- [x] ok\n- [ ]\n  next\n", Options(opts)).events.copy()
    var done = False
    var open = False
    for i in range(len(tasks)):
        if tasks[i].kind == EventKind.TaskListMarker:
            if tasks[i].flag:
                done = True
            else:
                open = True
    assert_true(done and open)

    var interrupted = "[r]: https://example.com\nintro\nA | B\n- | -\n1 | 2\n"
    var r = parse_ext(interrupted, Options(opts))
    assert_true(Bool(r.refdefs.get("r")))
    assert_true(has_text(r.events, EventKind.Text, "intro"))
    var rows = root_table_rows(to_bytes(interrupted), Options(opts), MAX_NESTING_DEPTH)
    assert_equal(len(rows), 1)
    assert_equal(rows[0][0], interrupted.byte_length() - 6)
    assert_equal(rows[0][1], interrupted.byte_length() - 1)


def test_swar_line_ending_and_split_lines_cover_offsets_and_alignment() raises:
    assert_equal(find_line_ending(List[UInt8](), 0), 0)
    for length in range(25):
        for align in range(8):
            var buf = List[UInt8]()
            for _ in range(length + 8):
                buf.append(97)
            buf[length] = 10
            var slice = List[UInt8]()
            for k in range(align, align + length):
                slice.append(buf[k])
            var expected = length
            for k in range(length):
                if slice[k] == 10 or slice[k] == 13:
                    expected = k
                    break
            assert_equal(find_line_ending(slice, 0), expected)
    for align in range(8):
        for off in range(17):
            for nl in range(2):
                var buf = List[UInt8]()
                for _ in range(align + off + 1 + 10):
                    buf.append(120)
                buf[align + off] = UInt8(10 if nl == 0 else 13)
                if off >= 2:
                    buf[align] = 0xC2
                    buf[align + 1] = 0xA0
                if off >= 3:
                    buf[align + 2] = 0
                assert_equal(find_line_ending(buf, align) - align, off)

    for off in range(17):
        var s = rep("a", off) + u(0xA0) + u(0x65E5) + u(0x1F980) + "\r\nmid\rtail\r\n\n\r"
        var b = to_bytes(s)
        var got = split_lines(b)
        var pos = 0
        var k = 0
        while pos < len(b):
            var start = pos
            while pos < len(b) and b[pos] != 10 and b[pos] != 13:
                pos += 1
            var content_end = pos
            if pos < len(b):
                if b[pos] == 13 and pos + 1 < len(b) and b[pos + 1] == 10:
                    pos += 2
                else:
                    pos += 1
            assert_true(k < len(got))
            assert_true(got[k].start == start and got[k].content_end == content_end and got[k].end == pos)
            k += 1
        assert_equal(k, len(got))


def blank(b: List[UInt8]) -> Bool:
    return is_blank_slice(b, 0, len(b))


def test_swar_blank_slice_and_unescape_cover_offsets_and_utf8() raises:
    for length in range(33):
        var sp = List[UInt8]()
        var tab = List[UInt8]()
        var mixed = List[UInt8]()
        for i in range(length):
            sp.append(32)
            tab.append(9)
            mixed.append(UInt8(9) if i % 3 == 0 else UInt8(32))
        assert_true(blank(sp) and blank(tab) and blank(mixed))
        for align in range(min(length, 8)):
            assert_true(is_blank_slice(mixed, align, length))
    var bads: List[Int] = [97, 0, 10, 13, 0x0B, 0x0C, 0xC2, 0xA0, 0xFF]
    for length in range(1, 25):
        for pos in range(length):
            for k in range(len(bads)):
                var buf = List[UInt8]()
                for _ in range(length):
                    buf.append(32)
                buf[pos] = UInt8(bads[k])
                assert_false(blank(buf))
                if length >= 2 and pos != 0:
                    buf[0] = 9
                    assert_false(blank(buf))
    for off in range(17):
        var clean = rep("a", off) + u(0xA0) + u(0xE9) + u(0x65E5) + u(0x1F980) + "\r"
        var cb = to_bytes(clean)
        assert_equal(unescape_and_decode(cb, 0, len(cb)), clean)
        var noops: List[String] = ["\\a", "\\", "&nope;"]
        for k in range(3):
            var s = rep("a", off) + noops[k]
            var sb = to_bytes(s)
            assert_equal(unescape_and_decode(sb, 0, len(sb)), s)
        var encoded = rep("a", off) + "\\*" + rep("b", off + 9) + "&amp;" + rep("c", off) + u(0)
        var expected = rep("a", off) + "*" + rep("b", off + 9) + "&" + rep("c", off) + u(0xFFFD)
        var eb = to_bytes(encoded)
        assert_equal(unescape_and_decode(eb, 0, len(eb)), expected)


# ---------------------------------------------------------------- html_table_fast_tests.rs


def fb(b: List[UInt8], needle: UInt8) -> Int:
    return find_byte(b, needle, 0, len(b))


def check_needle[needle: StringLiteral]() raises:
    var nb = needle.as_bytes()
    var nl = len(nb)
    var lead = nb[0]
    for offset in range(32):
        var buf = List[UInt8]()
        for _ in range(offset + nl + 7):
            buf.append(97)
        if nl > 1 and offset >= 3:
            buf[offset - 3] = lead
            buf[offset - 2] = lead
            buf[offset - 1] = 122
        for k in range(nl):
            buf[offset + k] = nb[k]
        assert_equal(find_bytes(buf, 0, len(buf), needle), offset)
        assert_equal(find_bytes(buf, 0, offset + nl, needle), offset)
        buf[offset + nl - 1] = 33
        assert_equal(find_bytes(buf, 0, len(buf), needle), -1)
    var nbl = to_bytes(String(needle))
    assert_equal(find_bytes(nbl, 0, len(nbl), needle), 0)


def fbs(hay: String, needle: StringLiteral) -> Int:
    var b = to_bytes(hay)
    return find_bytes(b, 0, len(b), needle)


def test_find_byte_and_find_bytes_alignments_and_edge_cases() raises:
    assert_equal(fb(List[UInt8](), 120), -1)
    assert_equal(fbs("", ""), -1)
    assert_equal(fbs("abc", ""), -1)
    assert_equal(fbs("", "a"), -1)
    assert_equal(fbs("ab", "abc"), -1)
    assert_equal(fbs("xx--x", "-->"), -1)
    assert_equal(fbs("aaaa", "aaa"), 0)
    assert_equal(fbs("baaaa", "aaa"), 1)
    assert_equal(fbs("aabaaa", "aaa"), 3)
    assert_equal(fbs("--x-->", "-->"), 3)
    assert_equal(fbs("]]x]]>", "]]>"), 3)
    assert_equal(fbs("---------->", "-->"), 8)
    var odd: List[UInt8] = [0x00, 0x80, 0xFF, 0x3E, 0x7F, 0xFE, 0x01, 0x02]
    assert_equal(find_bytes(odd, 0, len(odd), ">"), 3)

    check_needle["x"]()
    check_needle["?>"]()
    check_needle["-->"]()
    check_needle["]]>"]()
    check_needle["</script>"]()

    for offset in range(32):
        var buf = List[UInt8]()
        for _ in range(offset + 9):
            buf.append(0x80)
        buf[offset] = 0x00
        assert_equal(fb(buf, 0x00), offset)
        buf[offset] = 0xFF
        assert_equal(fb(buf, 0xFF), offset)
        assert_equal(fb(buf, 0x00), -1)

    assert_true(matches_end(2, to_bytes("<!-- hi -->"), 0, 11))
    assert_true(matches_end(3, to_bytes("ok ?>"), 0, 5))
    assert_true(matches_end(4, to_bytes("<!DOCTYPE html>"), 0, 15))
    assert_true(matches_end(5, to_bytes("data ]]>"), 0, 8))
    assert_false(matches_end(4, to_bytes("<!DOCTYPE html"), 0, 14))
    assert_false(matches_end(6, to_bytes("-->"), 0, 3))


def is6(s: String) -> Bool:
    return _is_type6_tag(to_bytes(s), 0, s.byte_length())


def test_type6_packed_pool_invariants_and_lookup() raises:
    var tags = String(TYPE6_TAGS).split(" ")
    assert_equal(len(tags), 62)
    var max_len = 0
    var h: UInt64 = 0xCBF29CE484222325
    for k in range(len(tags)):
        var tag = String(tags[k])
        var tb = to_bytes(tag)
        max_len = max(max_len, len(tb))
        for i in range(len(tb)):
            h = (h ^ UInt64(tb[i])) * 0x100000001B3
        h = h * 0x100000001B3
        assert_true(is6(tag), tag)
        var upper = tag.upper()
        assert_true(is6(upper), upper)
        var mixed = String()
        for i in range(len(tb)):
            var c = tb[i]
            if i % 2 == 0 and c >= 97 and c <= 122:
                c -= 32
            push_cp(mixed, UInt32(c))
        assert_true(is6(mixed), mixed)
    assert_equal(max_len, 10)
    assert_true(h == 0x62842C3A193503D1, "TYPE6_TAGS digest changed")

    var miss: List[String] = [
        "", "a", "z", "h0", "h7", "pp", "di", "pre", "span", "divx", "tables", "script", "style",
        "textarea", "abcdefghi", "blockquot", "blockquotf", "figcaptio", "blockquote1", "blockquote12",
        u(0xE9), "p" + u(0xE9), "d" + u(0xEF),
    ]
    for k in range(len(miss)):
        assert_false(is6(miss[k]), "unexpected match for " + miss[k])


def c1(s: String) -> Bool:
    var b = to_bytes(s)
    return _contains_type1_close(b, 0, len(b))


def tscan(s: String, no_single: Bool, no_double: Bool) -> Tuple[TagScanKind, Int, Bool]:
    var b = to_bytes(s)
    var r = scan_open_tag_cached(b, 0, len(b), no_single, no_double)
    return (r.kind, r.length, r.saw_gt_in_quote)


def test_contains_type1_close_and_open_tag_quote_scan() raises:
    var shorts: List[String] = ["", "<", "</", "</p", "</pr", "</pre", "x</pre", "abcdef<xxxx", "</stylex>", "</pre >"]
    for k in range(len(shorts)):
        assert_false(c1(shorts[k]), shorts[k])
    assert_true(c1("</pre>"))
    assert_true(c1("x</pre>"))
    assert_true(c1("<</PRE>"))
    assert_true(c1("</pre </style>"))
    var closers: List[String] = ["</PrE>", "</StYlE>", "</sCrIpT>", "</TeXtArEa>"]
    for k in range(4):
        for pad in range(17):
            assert_true(c1(rep("a", pad) + closers[k] + "aaa"))

    var a = tscan('<a x=">">', False, False)
    assert_true(a[0] == TagScanKind.Matched and a[1] == 9)
    var b = tscan('<a x="a>b" ', False, False)
    assert_true(b[0] == TagScanKind.EofAngle and b[2])
    var c = tscan('<a x="ab" ', False, False)
    assert_true(c[0] == TagScanKind.EofAngle and not c[2])
    var d = tscan('<a x="a>b" y="cd" ', False, False)
    assert_true(d[0] == TagScanKind.EofAngle and d[2])
    var e = tscan("<a x='abcdefgh>ij' ", False, False)
    assert_true(e[0] == TagScanKind.EofAngle and e[2])
    assert_true(tscan('<a x="a>b', False, False)[0] == TagScanKind.EofDoubleQuote)
    assert_true(tscan("<a x='a>b", False, False)[0] == TagScanKind.EofSingleQuote)
    assert_true(tscan('<a x="a">', False, True)[0] == TagScanKind.NoMatch)
    assert_true(tscan("<a x='a'>", True, False)[0] == TagScanKind.NoMatch)

    # Behavioural equivalents of the `find_quote_close` position / `>`-before-quote matrix.
    var quotes: List[String] = ['"', "'"]
    for qi in range(2):
        for q_pos in range(16):
            for gt_pos in range(-1, q_pos):
                var body = String()
                for k in range(q_pos):
                    body += ">" if k == gt_pos else "a"
                var r = tscan("<a x=" + quotes[qi] + body + quotes[qi] + " ", False, False)
                assert_true(r[0] == TagScanKind.EofAngle, body)
                assert_true(r[2] == (gt_pos >= 0), body)


def dr(s: String) -> Tuple[Bool, List[Alignment]]:
    var r = parse_delimiter_row(to_bytes(s), 0, s.byte_length())
    return (r.ok, r.aligns.copy())


def expect_aligns(s: String, want: List[Alignment]) raises:
    var r = dr(s)
    assert_true(r[0], s)
    assert_equal(len(r[1]), len(want))
    for i in range(len(want)):
        assert_true(r[1][i] == want[i], s)


def test_table_delimiter_and_row_split_edge_cases() raises:
    var nones: List[String] = ["", "   \t ", "---", "|", "||", "\\| --- |", "--- \\|", "| \\| |", "|\\|", "--- \\| ---"]
    for k in range(len(nones)):
        assert_false(dr(nones[k])[0], nones[k])
    expect_aligns("| --- |", [Alignment.Unset])
    expect_aligns("  | :---: |  ", [Alignment.Center])
    expect_aligns("|---", [Alignment.Unset])
    expect_aligns("---|", [Alignment.Unset])
    expect_aligns("--- | ---", [Alignment.Unset, Alignment.Unset])
    expect_aligns(" :--- | :---: | ---: ", [Alignment.Left, Alignment.Center, Alignment.Right])

    var exact = String("|") + rep("-|", MAX_TABLE_COLUMNS)
    var er = dr(exact)
    assert_true(er[0])
    assert_equal(len(er[1]), MAX_TABLE_COLUMNS)
    assert_false(dr(exact + "-|")[0])
    assert_false(dr(rep("x", 64))[0])

    var cells = List[TableCellSlice]()
    assert_equal(cells_of("|", 4, cells), 1)
    assert_equal(len(cells), 1)
    cells = List[TableCellSlice]()
    assert_equal(cells_of("||", 4, cells), 1)
    assert_equal(len(cells), 1)

    cells = List[TableCellSlice]()
    var single_bs = "| a \\| b | c |"
    assert_equal(cells_of(single_bs, 8, cells), 2)
    assert_true(cells[0].has_escaped_pipe)
    assert_equal(slice_of(single_bs, cells[0].start, cells[0].end), "a \\| b")
    assert_false(cells[1].has_escaped_pipe)
    assert_equal(slice_of(single_bs, cells[1].start, cells[1].end), "c")

    cells = List[TableCellSlice]()
    var double_bs = "| a \\\\| b | c |"
    assert_equal(cells_of(double_bs, 8, cells), 2)
    assert_equal(len(cells), 2)
    assert_true(cells[0].raw_start == 1 and cells[0].raw_end == 10 and cells[0].start == 2 and cells[0].end == 9)
    assert_true(cells[0].has_escaped_pipe)
    assert_true(cells[1].raw_start == 11 and cells[1].raw_end == 14 and cells[1].start == 12 and cells[1].end == 13)
    assert_false(cells[1].has_escaped_pipe)

    cells = List[TableCellSlice]()
    var trail_esc = "| a \\|  "
    assert_equal(cells_of(trail_esc, 4, cells), 1)
    assert_true(cells[0].raw_start == 1 and cells[0].raw_end == trail_esc.byte_length())
    assert_equal(slice_of(trail_esc, cells[0].start, cells[0].end), "a \\|")
    assert_true(cells[0].has_escaped_pipe)

    for pad in range(21):
        var row = "  | " + rep("x", pad) + " \\| " + rep("y", pad) + " | tail |  "
        cells = List[TableCellSlice]()
        var rb = to_bytes(row)
        assert_equal(split_table_row_into(rb, 2, len(rb) - 2, 4, cells, True), 2)
        assert_true(cells[0].has_escaped_pipe)
        assert_equal(slice_of(row, cells[1].start, cells[1].end), "tail")
        assert_false(cells[1].has_escaped_pipe)
    var none = List[TableCellSlice]()
    assert_equal(split_table_row_into(to_bytes("| a \\| b | c | d |"), 0, 18, 2, none, False), 3)
    assert_equal(split_table_row_into(to_bytes("| a \\| b | c |"), 0, 14, 2, none, False), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
