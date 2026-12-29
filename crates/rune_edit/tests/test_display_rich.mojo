# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/display_map/tests.rs
# (identity_map_fast_path_has_no_spans, canonicalize_sorts_merges_and_clamps_utf8_boundaries,
# display_map_round_trip_start_middle_end_of_line, display_map_supports_non_empty_replacement_spans,
# and the DisplayMap-only parts of replacement_map_range_styles_replacement_text_and_nearest_snaps_to_edges).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Part 46.8. DisplayState carries the preedit, transform and secure inputs absent from the 46.1
# RichEdit. DisplayMap-only upstream assertions remain on DisplayMap; high-level display assertions
# run against this projection. Caret navigation, TextEdit mutation, undo and map cache assertions
# remain outside this step because they need later composition/history fields.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_edit.display_rich import DisplayMap
from rune_edit.display_rich import DisplayState, RichStyle
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange
from rune_edit.rich_document import RichEdit


def rich(text: String) -> RichEdit:
    var edit = RichEdit(text)
    edit.rich = True
    return edit^


def test_identity_map_has_no_spans_and_maps_one_to_one() raises:
    var map = DisplayMap.identity(10)
    assert_true(map.is_identity())
    assert_equal(len(map.spans), 0)
    assert_equal(map.model_len, 10)
    assert_equal(map.display_len, 10)
    for i in range(11):
        assert_equal(map.model_to_display(i), i)
        assert_equal(map.display_to_model(i), i)


def test_concealed_canonicalize_clamps_sorts_and_merges() raises:
    # "hé🙂**ok**" => h(0..1), é(1..3), 🙂(3..7), **(7..9), ok(9..11), **(11..13)
    var ranges = List[Tuple[Int, Int]]()
    ranges.append((11, 99))  # past end, clamps to 13
    ranges.append((8, 9))
    ranges.append((7, 8))  # merges with 8..9 into 7..9
    ranges.append((5, 5))  # empty, dropped
    ranges.append((6, 2))  # inverted, dropped
    ranges.append((2, 4))  # mid-UTF-8, clamps to 1..3 ("é")
    var map = DisplayMap.from_concealed(String("hé🙂**ok**"), ranges)
    assert_equal(len(map.spans), 3)
    assert_equal(map.spans[0].model_start, 1)
    assert_equal(map.spans[0].model_end, 3)
    assert_equal(map.spans[1].model_start, 7)
    assert_equal(map.spans[1].model_end, 9)
    assert_equal(map.spans[2].model_start, 11)
    assert_equal(map.spans[2].model_end, 13)
    # Visible text is "h🙂ok": 1 + 4 + 2 bytes.
    assert_equal(map.display_len, 7)
    assert_equal(map.model_len, 13)
    for d in range(map.display_len + 1):
        var m_end = map.display_to_model(d)
        var m_start = map.display_to_model_start(d)
        assert_equal(map.model_to_display(m_end), d)
        assert_equal(map.model_to_display(m_start), d)


def test_concealed_round_trip_start_middle_and_end_of_line() raises:
    # "**bold** and ~~strike~~" with the four syntax markers 0..2, 6..8, 13..15, 21..23 hidden.
    var ranges = List[Tuple[Int, Int]]()
    ranges.append((0, 2))
    ranges.append((6, 8))
    ranges.append((13, 15))
    ranges.append((21, 23))
    var map = DisplayMap.from_concealed(String("**bold** and ~~strike~~"), ranges)
    assert_equal(len(map.spans), 4)
    assert_equal(map.display_len, 15)  # "bold and strike"
    # Start of line: trailing edge 2, leading edge 0.
    assert_equal(map.display_to_model(0), 2)
    assert_equal(map.display_to_model_start(0), 0)
    # After "bold": trailing edge 8, leading edge 6.
    assert_equal(map.display_to_model(4), 8)
    assert_equal(map.display_to_model_start(4), 6)
    # End of line: trailing edge 23, leading edge 21.
    assert_equal(map.display_to_model(15), 23)
    assert_equal(map.display_to_model_start(15), 21)
    for d in range(16):
        assert_equal(map.model_to_display(map.display_to_model(d)), d)
        assert_equal(map.model_to_display(map.display_to_model_start(d)), d)


def test_replacement_span_offsets_map_both_ways() raises:
    # Model "a\x00b" (6 bytes) -> display "aNULb" (5 bytes): replacement model 1..5, display 3 bytes.
    var reps = List[Tuple[Int, Int, Int]]()
    reps.append((1, 5, 3))
    var map = DisplayMap.from_replacements(6, reps)
    assert_equal(map.model_len, 6)
    assert_equal(map.display_len, 5)
    assert_equal(map.model_to_display(0), 0)
    assert_equal(map.model_to_display(1), 1)
    assert_equal(map.model_to_display(3), 1)
    assert_equal(map.model_to_display_end(3), 4)
    assert_equal(map.model_to_display(5), 4)
    assert_equal(map.model_to_display(6), 5)
    assert_equal(map.display_to_model(0), 0)
    assert_equal(map.display_to_model(1), 1)
    assert_equal(map.display_to_model(2), 5)
    assert_equal(map.display_to_model_start(2), 1)
    assert_equal(map.display_to_model(4), 5)
    assert_equal(map.display_to_model(5), 6)


def test_replacement_map_range_and_nearest_snap_to_edges() raises:
    var reps = List[Tuple[Int, Int, Int]]()
    reps.append((1, 5, 3))
    var map = DisplayMap.from_replacements(6, reps)
    assert_equal(map.display_len, 5)
    # Styling the replaced model range 1..5 maps to "NUL" (display 1..4).
    var r = map.map_range(1, 5)
    assert_equal(len(r), 1)
    assert_equal(r[0][0], 1)
    assert_equal(r[0][1], 4)
    # Whole string maps continuously to 0..5.
    r = map.map_range(0, 6)
    assert_equal(r[0][0], 0)
    assert_equal(r[0][1], 5)
    # Partial overlap snaps to cover the full replacement.
    r = map.map_range(2, 4)
    assert_equal(r[0][0], 1)
    assert_equal(r[0][1], 4)
    # Adjacent literal ranges stay exact.
    r = map.map_range(0, 1)
    assert_equal(r[0][0], 0)
    assert_equal(r[0][1], 1)
    r = map.map_range(5, 6)
    assert_equal(r[0][0], 4)
    assert_equal(r[0][1], 5)
    # Nearest edge inside "NUL" (display 1..4).
    assert_equal(map.display_to_model_nearest(1), 1)
    assert_equal(map.display_to_model_nearest(2), 1)
    assert_equal(map.display_to_model_nearest(3), 5)
    assert_equal(map.display_to_model_nearest(4), 5)
    assert_equal(map.display_to_model_nearest(5), 6)


def test_replacement_canonicalization_drops_overlap_and_clamps_utf8() raises:
    var reps = List[Tuple[Int, Int, Int]]()
    reps.append((4, 8, 2))
    reps.append((1, 5, 3))
    reps.append((8, 9, 1))
    reps.append((20, 30, 2))
    reps.append((3, 3, 0))
    var map = DisplayMap.from_replacements(9, reps)
    # Sorted first range wins, touching 8..9 stays distinct, and out-of-bounds input clamps.
    assert_equal(len(map.spans), 4)
    assert_equal(map.spans[0].model_start, 1)
    assert_equal(map.spans[0].model_end, 5)
    assert_equal(map.spans[1].model_start, 5)
    assert_equal(map.spans[1].model_end, 8)
    assert_equal(map.spans[2].model_start, 8)
    assert_equal(map.spans[2].model_end, 9)
    assert_equal(map.spans[3].model_start, 9)
    assert_equal(map.spans[3].model_end, 9)


def test_display_state_preedit_splices_selection_and_maps_neighbors() raises:
    var edit = rich(String("abc def"))
    edit.set_selection(1, 4)
    var state = DisplayState(edit^)
    state.set_preedit(String("日"))
    var got = state.display()
    assert_equal(got[0], "a日def")
    assert_true(Bool(got[1]))
    assert_equal(got[1].value()[0], 1)
    assert_equal(got[1].value()[1], 4)
    assert_equal(state.display_preedit_start(), 1)
    var before = state.map_range_to_display(0, 1)
    assert_equal(len(before), 1)
    assert_equal(before[0][0], 0)
    assert_equal(before[0][1], 1)
    var selected = state.map_range_to_display(1, 4)
    assert_equal(len(selected), 0)
    var after = state.map_range_to_display(4, 7)
    assert_equal(len(after), 1)
    assert_equal(after[0][0], 4)
    assert_equal(after[0][1], 7)
    assert_false(state.is_direct_display())
    var map = state.display_map()
    assert_equal(map.display_len, 7)
    assert_equal(map.model_to_display(1), 1)
    assert_equal(map.model_to_display_end(4), 4)


def test_preedit_newlines_remap_blocks_and_lines() raises:
    var edit = rich(String("a\nb\nc"))
    edit.set_blocks([Block(), Block(BlockKind.Code), Block(BlockKind.Quote)])
    edit.set_soft_breaks([1, 2])
    edit.set_selection(1, 1)
    var state = DisplayState(edit^)
    state.set_preedit(String("x\ny"))
    assert_equal(state.display()[0], "ax\ny\nb\nc")
    var blocks = state.display_blocks()
    assert_equal(len(blocks), 4)
    assert_true(blocks[0] == Block())
    assert_true(blocks[1] == Block())
    assert_true(blocks[2] == Block(BlockKind.Code))
    assert_true(blocks[3] == Block(BlockKind.Quote))
    var lines: List[Int] = [10, 20, 30]
    var remapped = state.remap_lines(lines, 99)
    assert_equal(len(remapped), 4)
    assert_equal(remapped[0], 10)
    assert_equal(remapped[1], 10)
    assert_equal(remapped[2], 20)
    assert_equal(remapped[3], 30)


def test_display_state_conceal_replace_pills_and_map() raises:
    var edit = rich(String("alpha SECRET tail"))
    var marks = List[MarkRange]()
    marks.append(MarkRange(13, 17, Mark(MARK_BOLD)))
    marks.append(MarkRange(13, 17, Mark(6, String("tail-id"))))
    edit.set_marks(marks^)
    var state = DisplayState(edit^)
    var hidden = List[Tuple[Int, Int]]()
    hidden.append((6, 12))
    state.set_concealed(hidden)
    var reps = List[Tuple[Int, Int, String]]()
    reps.append((13, 17, String("R")))
    state.set_replacements(reps)
    var got = state.display()
    assert_equal(got[0], "alpha  R")
    var map = state.display_map()
    assert_equal(map.model_len, 17)
    assert_equal(map.display_len, 8)
    var styled = state.map_range_to_display(13, 17)
    assert_equal(len(styled), 1)
    assert_equal(styled[0][0], 7)
    assert_equal(styled[0][1], 8)
    var pills = state.display_pills()
    # A replacement with a different byte length is not a one-to-one pill and is omitted.
    assert_equal(len(pills), 0)


def test_display_pills_keep_identity_when_shifted_by_hidden_text() raises:
    var edit = rich(String("@maya hidden"))
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 5, Mark(MARK_PILL, String("u:maya"))))
    edit.set_marks(marks^)
    var state = DisplayState(edit^)
    var hidden = List[Tuple[Int, Int]]()
    hidden.append((6, 12))
    state.set_concealed(hidden)
    var pills = state.display_pills()
    assert_equal(len(pills), 1)
    assert_equal(pills[0][0], 0)
    assert_equal(pills[0][1], 5)
    assert_equal(pills[0][2], "u:maya")


def test_display_state_preedit_transform_overlap_and_multiline_blocks() raises:
    var edit = rich(String("h1\nhidden\ncode\ntail"))
    var blocks: List[Block] = [
        Block(BlockKind.Heading, 1), Block(), Block(BlockKind.Code), Block(BlockKind.Quote)
    ]
    edit.set_blocks(blocks)
    edit.set_selection(3, 10)
    var state = DisplayState(edit^)
    var hidden = List[Tuple[Int, Int]]()
    hidden.append((3, 10))
    state.set_concealed(hidden)
    state.set_preedit(String("p1\np2"))
    var got = state.display()
    assert_equal(got[0], "h1\np1\np2code\ntail")
    assert_true(Bool(got[1]))
    var display_blocks = state.display_blocks()
    assert_equal(len(display_blocks), 4)
    assert_true(display_blocks[0] == Block(BlockKind.Heading, 1))
    assert_true(display_blocks[1] == Block())
    assert_true(display_blocks[2] == Block())
    assert_true(display_blocks[3] == Block(BlockKind.Quote))


def test_display_state_secure_masks_and_suppresses_specs() raises:
    var edit = rich(String("aé🙂"))
    var state = DisplayState(edit^)
    state.set_secure(True)
    assert_equal(state.display()[0], "•••")
    assert_true(state.display_map().is_identity())
    var base = TextStyle(Float32(14.0), Float32(400.0))
    var spec = state.rich_display_specs(base, RichStyle())
    assert_equal(len(spec[0]), 0)
    assert_equal(len(spec[1]), 0)
    assert_equal(len(spec[2]), 0)
    assert_equal(len(spec[3]), 0)
    state.set_revealed(True)
    assert_equal(state.display()[0], "aé🙂")
    assert_equal(len(state.rich_display_specs(base, RichStyle())[0]), 0)
    state.set_secure(True, True)
    assert_equal(state.display()[0], "••••••••••••")


def test_rich_display_specs_maps_inline_marks_blocks_and_preedit() raises:
    var edit = rich(String("Head\ncode\nbold link"))
    var blocks: List[Block] = [Block(BlockKind.Heading, 1), Block(BlockKind.Code), Block()]
    edit.set_blocks(blocks)
    var marks = List[MarkRange]()
    marks.append(MarkRange(5, 9, Mark(MARK_CODE)))
    marks.append(MarkRange(10, 14, Mark(MARK_BOLD)))
    marks.append(MarkRange(10, 14, Mark(MARK_CODE)))
    marks.append(MarkRange(15, 19, Mark(MARK_LINK, String("https://example.test"))))
    edit.set_marks(marks^)
    var state = DisplayState(edit^)
    var base = TextStyle(Float32(14.0), Float32(400.0))
    var spec = state.rich_display_specs(base, RichStyle())
    assert_equal(len(spec[3]), 3)
    assert_true(spec[3][0] == Block(BlockKind.Heading, 1))
    assert_true(spec[3][1] == Block(BlockKind.Code))
    assert_equal(len(spec[0]), 5)
    assert_equal(spec[0][0].start, UInt32(0))
    assert_equal(spec[0][0].end, UInt32(4))
    assert_equal(spec[0][0].size.value(), Float32(21.0))
    assert_true(spec[0][1].mono)
    assert_true(spec[0][2].weight.value() == Float32(650.0))
    assert_true(spec[0][3].mono and Bool(spec[0][3].bg))
    assert_equal(len(spec[2]), 1)
    assert_equal(spec[2][0].id, "https://example.test")
    var pre = rich(String("abc"))
    pre.set_selection(1, 1)
    var pending = DisplayState(pre^)
    var pending_marks = List[Mark]()
    pending_marks.append(Mark(MARK_ITALIC))
    pending.set_preedit(String("日"))
    pending.set_preedit_marks(pending_marks^)
    var pre_specs = pending.rich_display_specs(base, RichStyle())
    assert_true(pre_specs[0][0].italic)
    assert_equal(pre_specs[0][0].start, UInt32(1))
    assert_equal(pre_specs[0][0].end, UInt32(4))


def test_rich_display_specs_all_inline_marks_and_link_layering() raises:
    var edit = rich(String("abcdefghij"))
    edit.allow_color(True)
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 4, Mark(MARK_COLOR, String("#ff0000"))))
    marks.append(MarkRange(0, 2, Mark(MARK_BOLD)))
    marks.append(MarkRange(2, 4, Mark(MARK_ITALIC)))
    marks.append(MarkRange(4, 6, Mark(MARK_UNDERLINE)))
    marks.append(MarkRange(6, 8, Mark(MARK_STRIKE)))
    marks.append(MarkRange(8, 10, Mark(MARK_CODE)))
    marks.append(MarkRange(1, 9, Mark(MARK_LINK, String("https://a.test"))))
    edit.set_marks(marks^)
    var state = DisplayState(edit^)
    var style = RichStyle()
    var spec = state.rich_display_specs(TextStyle(Float32(14.0), Float32(400.0)), style)
    assert_equal(len(spec[1]), 1)
    assert_equal(spec[1][0][0], UInt32(6))
    assert_equal(spec[1][0][1], UInt32(8))
    assert_false(Bool(spec[1][0][2]))
    assert_equal(len(spec[2]), 1)
    assert_equal(spec[2][0].start, UInt32(1))
    assert_equal(spec[2][0].end, UInt32(9))
    assert_equal(spec[2][0].id, "https://a.test")
    var red = Color.srgb(0xFF0000)
    var found_bold = False
    var found_italic = False
    var found_underline = False
    var found_color = False
    var found_code = False
    var found_link_style = False
    for i in range(len(spec[0])):
        var span = spec[0][i].copy()
        if span.start == 0 and span.end == 2 and span.weight and span.weight.value() == Float32(650.0):
            found_bold = True
        if span.start == 2 and span.end == 4 and span.italic:
            found_italic = True
        if span.start == 4 and span.end == 6 and span.underline:
            found_underline = span.underline.value() == Color.TRANSPARENT()
        if span.start == 0 and span.end == 4 and span.color:
            found_color = span.color.value() == red
        if span.start == 8 and span.end == 10 and span.mono and span.bg:
            found_code = True
        if span.start == 1 and span.end == 9 and span.color:
            found_link_style = span.color.value() == style.link
    assert_true(found_bold and found_italic and found_underline and found_color and found_code and found_link_style)
    var plain = DisplayState(rich(String("plain")))
    var el_specs = plain.rich_display_specs_for_el(
        TextStyle(Float32(14.0), Float32(400.0)), RichStyle()
    )
    assert_equal(len(el_specs[0]), 0)
    assert_equal(len(el_specs[1]), 0)
    assert_equal(len(el_specs[2]), 0)
    assert_equal(len(el_specs[3]), 0)


def test_display_soft_breaks_remap_and_hidden_line_blocks() raises:
    var edit = rich(String("one\ntwo\nthree"))
    edit.set_soft_breaks([1, 2])
    edit.set_blocks([Block(), Block(BlockKind.Heading, 2), Block(BlockKind.Code)])
    var state = DisplayState(edit^)
    var hidden = List[Tuple[Int, Int]]()
    hidden.append((4, 8))
    state.set_concealed(hidden)
    assert_equal(state.display()[0], "one\nthree")
    var soft = state.display_soft_breaks()
    assert_equal(len(soft), 1)
    assert_equal(soft[0], 1)
    var items: List[Int] = [10, 20, 30]
    var remapped = state.remap_lines(items, 99)
    assert_equal(len(remapped), 2)
    assert_equal(remapped[0], 10)
    assert_equal(remapped[1], 30)


def _transform_conc(which: Int) -> List[Tuple[Int, Int]]:
    var out = List[Tuple[Int, Int]]()
    if which == 1:
        out.append((2, 5))
    elif which == 2:
        out.append((0, 2))
        out.append((6, 9))
        out.append((12, 15))
    elif which == 3:
        out.append((1, 3))
        out.append((5, 7))
        out.append((9, 11))
        out.append((13, 15))
    return out^


def _transform_reps(which: Int) -> List[Tuple[Int, Int, String]]:
    var out = List[Tuple[Int, Int, String]]()
    if which == 1:
        out.append((0, 2, String("A")))
        out.append((2, 4, String("B")))
        out.append((4, 6, String("")))
    elif which == 2:
        out.append((1, 8, String("SPAN")))
        out.append((8, 10, String("OK")))
        out.append((10, 12, String("NEXT")))
    elif which == 3:
        out.append((2, 4, String("")))
        out.append((5, 7, String("X")))
        out.append((7, 9, String("")))
        out.append((11, 13, String("Y")))
        out.append((15, 16, String("Z")))
    elif which == 4:
        out.append((0, 1, String("L")))
        out.append((3, 6, String("MID")))
        out.append((6, 12, String("WIDE")))
        out.append((12, 16, String("TAIL")))
    return out^


def _transform_reference(
    concealed: List[Tuple[Int, Int]], reps: List[Tuple[Int, Int, String]]
) -> List[Tuple[Int, Int, String]]:
    # Mirrors the upstream reference: concealed ranges are empty replacements, replacements
    # that overlap a concealed range are dropped, then equal-empty neighbours are merged.
    var raw = List[Tuple[Int, Int, String]]()
    for c in concealed:
        raw.append((c[0], c[1], String("")))
    for r in reps:
        var overlaps = False
        for c in concealed:
            if c[0] < r[1] and r[0] < c[1]:
                overlaps = True
        if not overlaps:
            raw.append((r[0], r[1], r[2]))
    # Insertion sort by (start, end); the sort key is unique for these fixtures.
    for i in range(1, len(raw)):
        var j = i
        while j > 0 and (raw[j][0], raw[j][1]) < (raw[j - 1][0], raw[j - 1][1]):
            var tmp = raw[j]
            raw[j] = raw[j - 1]
            raw[j - 1] = tmp
            j -= 1
    var merged = List[Tuple[Int, Int, String]]()
    for item in raw:
        var n = len(merged)
        if item[2].byte_length() == 0 and n > 0 and merged[n - 1][2].byte_length() == 0 and item[0] <= merged[n - 1][1]:
            var prev = merged[n - 1]
            merged[n - 1] = (prev[0], max(prev[1], item[1]), String(""))
        else:
            merged.append(item)
    return merged^


def test_active_transforms_two_pointer_merge_matches_reference_exhaustively() raises:
    var text = String("0123456789abcdef")
    for ci in range(4):
        for ri in range(5):
            for extra in range(3):
                var reps = _transform_reps(ri)
                if extra == 1:
                    reps.append((4, 11, String("CROSS")))
                elif extra == 2:
                    reps.append((2, 5, String("")))
                var conc = _transform_conc(ci)
                var state = DisplayState(rich(text))
                state.set_concealed(conc)
                state.set_replacements(reps)
                var got = state.active_transforms()
                var want = _transform_reference(state.concealed, state.replacements)
                assert_equal(len(got), len(want))
                for k in range(len(want)):
                    assert_equal(got[k][0], want[k][0])
                    assert_equal(got[k][1], want[k][1])
                    assert_equal(got[k][2], want[k][2])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
