# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/scratch_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: fresh scratch allocates nothing, and outline_glyph_into rollback and contour isolation.
# Not ported (skipped): the Send/Sync static check (no Mojo equivalent); the font-backed tests
# (cached face metrics, repeated runs, ShapePlan cache, empty/missing-glyph runs, which need the
# Mojo rune_font shaping API and FontSet); the compile_svg end-to-end checks in them (the compile
# engine does not wire <text> yet).
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.geom import Point
from rune_svg.path_data import PathBuilder, VERB_CLOSE, VERB_LINE, VERB_MOVE
from rune_svg.text.scratch import SvgOutlineSink, TextCompileScratch, outline_glyph_into


def _assert_verbs(pb: PathBuilder, expected: List[Int]) raises:
    assert_equal(len(pb.verbs), len(expected))
    for i in range(len(expected)):
        assert_equal(pb.verbs[i], expected[i])


def _assert_points(pb: PathBuilder, expected: List[Point]) raises:
    assert_equal(len(pb.points), len(expected))
    for i in range(len(expected)):
        assert_equal(pb.points[i].x, expected[i].x)
        assert_equal(pb.points[i].y, expected[i].y)


def _emit_fail_all(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 0.0, 0.0)
    s.line_to(pb, 5.0, 0.0)
    s.quad_to(pb, 6.0, 2.0, 5.0, 5.0)
    s.curve_to(pb, 4.0, 6.0, 1.0, 6.0, 0.0, 5.0)
    return False


def _emit_triangle(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 2.0, 3.0)
    s.line_to(pb, 4.0, 7.0)
    s.line_to(pb, 6.0, 3.0)
    s.close(pb)
    return True


def _emit_fail_mid(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 0.0, 0.0)
    s.line_to(pb, 8.0, 0.0)
    s.close(pb)
    s.move_to(pb, 1.0, 1.0)
    s.line_to(pb, 2.0, 2.0)
    return False


def _emit_move_only(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 9.0, 9.0)
    return True


def _emit_nothing(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    return True


def _emit_small_closed(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 0.0, 0.0)
    s.line_to(pb, 5.0, 0.0)
    s.close(pb)
    return True


def _emit_orphan_fail(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 99.0, -88.0)
    s.line_to(pb, 77.0, -66.0)
    return False


def _emit_orphan_move(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 44.0, -55.0)
    return True


def _emit_open_fail(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 10.0, -20.0)
    s.line_to(pb, 30.0, -40.0)
    s.close(pb)
    return False


def _emit_closed_fail(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.move_to(pb, 10.0, -20.0)
    s.line_to(pb, 30.0, -40.0)
    return False


def _emit_close_then_line(mut s: SvgOutlineSink, mut pb: PathBuilder) -> Bool:
    s.close(pb)
    s.line_to(pb, 5.0, 6.0)
    return True


def test_fresh_scratch_has_empty_layout() raises:
    var scratch = TextCompileScratch.new()
    assert_equal(len(scratch.layout.runs), 0)
    assert_equal(len(scratch.layout.stack), 0)
    assert_equal(scratch.layout.text_arena.byte_length(), 0)


def test_outline_glyph_into_rolls_back_failing_glyph_into_empty_builder() raises:
    var empty = PathBuilder()
    var kept = outline_glyph_into[_emit_fail_all](empty, 10.0, 20.0)
    assert_true(not kept)
    assert_true(empty.is_empty())
    assert_equal(len(empty.points), 0)
    assert_equal(len(empty.weights), 0)
    assert_true(not empty.copy().finish())


def test_outline_glyph_into_restores_prior_triangle_and_appends_later_glyph() raises:
    var pb = PathBuilder()
    assert_true(outline_glyph_into[_emit_triangle](pb, 10.0, 50.0))
    var saved_verbs = pb.verbs.copy()
    var saved_points = pb.points.copy()
    var saved_weights = pb.weights.copy()
    assert_equal(saved_points[0].x, 12.0)
    assert_equal(saved_points[0].y, 47.0)
    assert_equal(saved_points[1].x, 14.0)
    assert_equal(saved_points[1].y, 43.0)

    assert_true(not outline_glyph_into[_emit_fail_mid](pb, 30.0, 50.0))
    _assert_verbs(pb, saved_verbs)
    _assert_points(pb, saved_points)
    assert_equal(len(pb.weights), len(saved_weights))

    # Empty and move-only glyphs also roll back without leaving stray verbs.
    assert_true(not outline_glyph_into[_emit_nothing](pb, 40.0, 50.0))
    assert_true(not outline_glyph_into[_emit_move_only](pb, 40.0, 50.0))
    _assert_verbs(pb, saved_verbs)
    _assert_points(pb, saved_points)

    # A later valid glyph appends with no stray MoveTo/LineTo.
    assert_true(outline_glyph_into[_emit_small_closed](pb, 20.0, 50.0))
    _assert_verbs(
        pb,
        [VERB_MOVE, VERB_LINE, VERB_LINE, VERB_CLOSE, VERB_MOVE, VERB_LINE, VERB_CLOSE],
    )


def test_outline_glyph_into_restores_trailing_orphan_move() raises:
    var orphan = PathBuilder()
    orphan.move_to(1.0, 2.0)
    assert_true(not outline_glyph_into[_emit_orphan_fail](orphan, 0.0, 0.0))
    _assert_verbs(orphan, [VERB_MOVE])
    _assert_points(orphan, [Point(1.0, 2.0)])
    assert_true(not outline_glyph_into[_emit_orphan_move](orphan, 0.0, 0.0))
    _assert_verbs(orphan, [VERB_MOVE])
    _assert_points(orphan, [Point(1.0, 2.0)])


def test_outline_glyph_into_restores_open_contour_state() raises:
    var open = PathBuilder()
    open.move_to(1.0, 2.0)
    open.line_to(3.0, 4.0)
    assert_true(not outline_glyph_into[_emit_open_fail](open, 0.0, 0.0))
    open.line_to(5.0, 6.0)
    _assert_verbs(open, [VERB_MOVE, VERB_LINE, VERB_LINE])


def test_outline_glyph_into_restores_closed_contour_state() raises:
    var closed = PathBuilder()
    closed.move_to(1.0, 2.0)
    closed.line_to(3.0, 4.0)
    closed.close()
    assert_true(not outline_glyph_into[_emit_closed_fail](closed, 0.0, 0.0))
    closed.line_to(5.0, 6.0)
    _assert_verbs(closed, [VERB_MOVE, VERB_LINE, VERB_CLOSE, VERB_MOVE, VERB_LINE])
    _assert_points(closed, [Point(1.0, 2.0), Point(3.0, 4.0), Point(1.0, 2.0), Point(5.0, 6.0)])


def test_outline_glyph_into_isolates_malformed_glyph_after_prior_contour() raises:
    var isolated = PathBuilder()
    isolated.move_to(1.0, 2.0)
    isolated.line_to(3.0, 4.0)
    assert_true(outline_glyph_into[_emit_close_then_line](isolated, 10.0, 20.0))
    _assert_verbs(isolated, [VERB_MOVE, VERB_LINE, VERB_MOVE, VERB_LINE])
    _assert_points(
        isolated,
        [Point(1.0, 2.0), Point(3.0, 4.0), Point(0.0, 0.0), Point(15.0, 14.0)],
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
