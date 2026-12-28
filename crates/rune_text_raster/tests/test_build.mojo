# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for outline/build (record layout, bounded builder budgets and error codes). The
Rust-vs-Mojo golden lives in golden/outline/build_golden.mojo; these tests pin its anchors."""
from std.testing import TestSuite, assert_equal, assert_true
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_CLOSE
from rune_shape.shape_diagram import PathBudget, FB_NONE, FB_OPEN_CONTOUR, FB_SELF_INTERSECTING
from rune_text_raster.outline.build.mod import build_into
from rune_text_raster.outline.build.bounded import build_bounded_closed


def _cmd(kind: Int, x: Float32, y: Float32) -> Command:
    return Command(kind, Point(x, y), Point(0.0, 0.0), Point(0.0, 0.0))


def _polygon(xs: List[Float32], ys: List[Float32], close: Bool) -> List[Command]:
    var out: List[Command] = []
    out.append(_cmd(CMD_MOVE_TO, xs[0], ys[0]))
    for i in range(1, len(xs)):
        out.append(_cmd(CMD_LINE_TO, xs[i], ys[i]))
    if close:
        out.append(_cmd(CMD_CLOSE, 0.0, 0.0))
    return out^


def _square() -> List[Command]:
    var xs: List[Float32] = [0.0, 100.0, 100.0, 0.0]
    var ys: List[Float32] = [0.0, 0.0, 100.0, 100.0]
    return _polygon(xs, ys, True)


def test_square_record_layout() raises:
    var built = build_into(_square(), 1.0, 0.0)
    assert_true(Bool(built))
    var b = built.take()
    assert_equal(b.bbox[2], 100.0)
    assert_equal(b.bbox[3], 100.0)
    # Header: band base 1, one band, y0 bits, inverse height 0 (single band).
    assert_equal(Int(b.texels[0][0]), 1)
    assert_equal(Int(b.texels[0][1]), 1)
    assert_equal(Int(b.texels[0][3]), 0)
    # One band of 6 texels: the left and right sides plus their dilation bevels.
    assert_equal(Int(b.texels[1][1]), 6)
    assert_equal(len(b.texels), 14)


def test_empty_commands_have_no_record() raises:
    var none: List[Command] = []
    assert_true(not build_into(none, 1.0, 0.0))


def test_bounded_square_is_accepted() raises:
    var o = build_bounded_closed(_square(), 0.1, 1.0, PathBudget.default())
    assert_equal(o.reason, FB_NONE)
    assert_equal(o.band_count, 1)
    assert_equal(o.total_curves, 2)
    assert_equal(o.texel_count, len(o.built.texels))


def test_bounded_rejects_open_contour() raises:
    var xs: List[Float32] = [0.0, 100.0, 100.0]
    var ys: List[Float32] = [0.0, 0.0, 100.0]
    var o = build_bounded_closed(_polygon(xs, ys, False), 0.1, 1.0, PathBudget.default())
    assert_equal(o.reason, FB_OPEN_CONTOUR)


def test_bounded_rejects_crossing_edges() raises:
    var xs: List[Float32] = [0.0, 100.0, 100.0, 0.0]
    var ys: List[Float32] = [0.0, 100.0, 0.0, 100.0]
    var o = build_bounded_closed(_polygon(xs, ys, True), 0.1, 1.0, PathBudget.default())
    assert_equal(o.reason, FB_SELF_INTERSECTING)


def test_bounded_band_budget_is_enforced() raises:
    # Two curves in one band with a budget of one curve per band.
    var tight = PathBudget(1, 256, 512.0 * 512.0, 4096, 0)
    var o = build_bounded_closed(_square(), 0.1, 1.0, tight)
    assert_equal(o.reason, 11)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
