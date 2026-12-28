# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks/has_mark_tests.rs
# (normalize_marks_edge_cases_later_wins_pill_ties_and_hex_color). The direct field assignments in
# the Rust test are replaced by set_blocks and set_marks, which run the same sync.
# test_code_line_strips_every_mark_kind is Mojo-authored (no upstream test); its expectation
# follows normalize.rs, and the 8,000-line golden (golden_rich_marks) covers the same path.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import Mark, MarkRange, MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_UNDERLINE
from rune_edit.rich_document import RichEdit


def link(start: Int, end: Int, url: String) -> MarkRange:
    return MarkRange(start, end, Mark(MARK_LINK, url))


def color(start: Int, end: Int, hex: String) -> MarkRange:
    return MarkRange(start, end, Mark(MARK_COLOR, hex))


def pill(start: Int, end: Int, id: String) -> MarkRange:
    return MarkRange(start, end, Mark(MARK_PILL, id))


def expect_marks(got: RichEdit, want: List[MarkRange]) raises:
    assert_equal(len(got.marks), len(want))
    for i in range(len(want)):
        assert_equal(got.marks[i].start, want[i].start)
        assert_equal(got.marks[i].end, want[i].end)
        assert_equal(got.marks[i].mark.kind, want[i].mark.kind)
        assert_true(got.marks[i].mark.value == want[i].mark.value)


def test_later_link_and_color_overwrite_overlaps_and_hex_is_normalised() raises:
    var edit = RichEdit(String("0123456789")).rich_on()
    edit.allow_color(True)
    var marks = List[MarkRange]()
    marks.append(link(2, 8, String("https://old.test")))
    marks.append(link(0, 5, String("https://new.test")))
    marks.append(color(3, 7, String("#00ff00")))
    marks.append(color(1, 6, String(" #F0A ")))
    marks.append(color(0, 10, String("not-hex")))
    edit.set_marks(marks^)
    var want = List[MarkRange]()
    want.append(link(0, 5, String("https://new.test")))
    want.append(color(1, 6, String("#ff00aa")))
    want.append(link(5, 8, String("https://old.test")))
    want.append(color(6, 7, String("#00ff00")))
    expect_marks(edit, want)


def test_same_span_pills_keep_first_and_drop_multiline() raises:
    var pills = RichEdit(String("ab\ncd ef")).rich_on()
    var marks = List[MarkRange]()
    marks.append(pill(6, 8, String("tail")))
    marks.append(pill(0, 5, String("multiline")))
    marks.append(pill(0, 2, String("first")))
    marks.append(pill(0, 2, String("second")))
    marks.append(pill(1, 2, String("inner")))
    pills.set_marks(marks^)
    var want = List[MarkRange]()
    want.append(pill(0, 2, String("first")))
    want.append(pill(6, 8, String("tail")))
    expect_marks(pills, want)


def test_link_split_by_a_code_line_is_overwritten_on_both_fragments() raises:
    var split = RichEdit(String("aa\ncc\nbb")).rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Paragraph, 0))
    blocks.append(Block(BlockKind.Code, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    split.set_blocks(blocks)
    var marks = List[MarkRange]()
    marks.append(link(0, 8, String("https://old.test")))
    marks.append(link(0, 1, String("https://new.test")))
    marks.append(link(6, 7, String("https://new.test")))
    split.set_marks(marks^)
    var want = List[MarkRange]()
    want.append(link(0, 1, String("https://new.test")))
    want.append(link(1, 3, String("https://old.test")))
    want.append(link(6, 7, String("https://new.test")))
    want.append(link(7, 8, String("https://old.test")))
    expect_marks(split, want)


def test_mid_codepoint_offsets_clamp_down_and_heading_strips_only_bold() raises:
    var utf8 = RichEdit(String("H\u6a19\n\U0001f600x")).rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Heading, 1))
    blocks.append(Block(BlockKind.Paragraph, 0))
    utf8.set_blocks(blocks)
    var marks = List[MarkRange]()
    marks.append(MarkRange(1, 3, Mark(MARK_ITALIC)))
    marks.append(MarkRange(0, 5, Mark(MARK_BOLD)))
    marks.append(MarkRange(0, 5, Mark(MARK_ITALIC)))
    marks.append(MarkRange(6, 10, Mark(MARK_UNDERLINE)))
    utf8.set_marks(marks^)
    var want = List[MarkRange]()
    want.append(MarkRange(0, 5, Mark(MARK_ITALIC)))
    want.append(MarkRange(5, 10, Mark(MARK_UNDERLINE)))
    expect_marks(utf8, want)


def test_code_line_strips_every_mark_kind() raises:
    var code = RichEdit(String("a\nbb")).rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Code, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    code.set_blocks(blocks)
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 4, Mark(MARK_CODE)))
    marks.append(MarkRange(0, 4, Mark(MARK_ITALIC)))
    code.set_marks(marks^)
    var want = List[MarkRange]()
    want.append(MarkRange(2, 4, Mark(MARK_ITALIC)))
    want.append(MarkRange(2, 4, Mark(MARK_CODE)))
    expect_marks(code, want)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
