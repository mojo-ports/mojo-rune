from std.testing import assert_equal, assert_true, TestSuite
from rune_text_types.engine_types import Alignment
from rune_text.ltr_alignment import layout_aligned
from rune_text.ltr_layout import LtrTextLayouter, TextLayout
from rune_font.sfnt import FontRef
from rune_core.tok import TextStyle


def _inter() raises -> LtrTextLayouter:
    var data = open("upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf", "r").read_bytes()
    return LtrTextLayouter(FontRef(data^))


def _assert_shift(original: TextLayout, aligned: TextLayout, line_index: Int, shift: Float32) raises:
    var line = original.lines[line_index]
    var positioned = aligned.lines[line_index]
    assert_equal(positioned.byte_start, line.byte_start)
    assert_equal(positioned.byte_end, line.byte_end)
    assert_equal(positioned.baseline, line.baseline)
    assert_equal(positioned.advance, line.advance)
    for i in range(line.glyph_start, line.glyph_end):
        assert_equal(aligned.glyphs[i].id, original.glyphs[i].id)
        assert_equal(aligned.glyphs[i].x, original.glyphs[i].x + shift)
        assert_equal(aligned.glyphs[i].y, original.glyphs[i].y)


def test_wrapped_lines_use_hanging_advance() raises:
    var layouter = _inter()
    var style = TextStyle(13, 400)
    var text = String("Hi Hi")
    var width = Optional(Float32(20))
    var original = layouter.layout(text, style, max_width=width)
    var centered = layout_aligned(layouter, text, style, Alignment.Center, max_width=width)
    var ended = layout_aligned(layouter, text, style, Alignment.End, max_width=width)
    assert_equal(len(original.lines), 2)
    assert_true(original.lines[0].hanging_advance > 0)
    for i in range(len(original.lines)):
        var free_space = width.value() - original.lines[i].advance + original.lines[i].hanging_advance
        _assert_shift(original, centered, i, free_space * 0.5)
        _assert_shift(original, ended, i, free_space)
    assert_equal(centered.width, original.width)
    assert_equal(centered.full_width, original.full_width)
    assert_equal(centered.height, original.height)


def test_unbounded_matches_widest_line() raises:
    var layouter = _inter()
    var style = TextStyle(13, 400)
    var text = String("Wide\nI\n")
    var original = layouter.layout(text, style)
    var aligned = layout_aligned(layouter, text, style, Alignment.Right)
    assert_equal(len(aligned.lines), 3)
    _assert_shift(original, aligned, 0, 0)
    _assert_shift(original, aligned, 1, original.width - original.lines[1].advance)
    _assert_shift(original, aligned, 2, original.width)


def test_overflow_is_opt_in() raises:
    var layouter = _inter()
    var style = TextStyle(13, 400)
    var text = String("Wide")
    var width = Optional(Float32(0))
    var original = layouter.layout(text, style, max_width=width)
    var centered = layout_aligned(layouter, text, style, Alignment.Center, max_width=width)
    var overflowing = layout_aligned(
        layouter, text, style, Alignment.Center, max_width=width, align_when_overflowing=True,
    )
    var left = layout_aligned(layouter, text, style, Alignment.Left, max_width=width)
    var start = layout_aligned(layouter, text, style, Alignment.Start, max_width=width)
    _assert_shift(original, centered, 0, 0)
    _assert_shift(original, overflowing, 0, -original.lines[0].advance * 0.5)
    _assert_shift(original, left, 0, 0)
    _assert_shift(original, start, 0, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
