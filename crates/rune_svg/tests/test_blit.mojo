# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/tests.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import nan, inf
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.pixmap import Pixmap, Rgba
from rune_svg.css_color import RGBA, display_p3_to_srgb, parse_color


def assert_rgb(got: Tuple[UInt8, UInt8, UInt8], r: UInt8, g: UInt8, b: UInt8) raises:
    assert_equal(got[0], r)
    assert_equal(got[1], g)
    assert_equal(got[2], b)


def assert_none_color(raw: String) raises:
    var got = parse_color(raw, RGBA(0, 0, 0, 0))
    assert_true(not got)


def assert_rgba(got: Rgba, r: UInt8, g: UInt8, b: UInt8, a: UInt8) raises:
    assert_equal(got[0], r)
    assert_equal(got[1], g)
    assert_equal(got[2], b)
    assert_equal(got[3], a)


def make_two_pixel_pixmap() raises -> Pixmap:
    var data = List[UInt8]()
    for v in [10, 20, 30, 255, 100, 120, 140, 255]:
        data.append(UInt8(v))
    var opt = Pixmap.from_premul_vec(UInt32(2), UInt32(1), data^)
    if not opt:
        raise Error("bad pixmap")
    return opt.take()


def test_sample_bilinear_guards_non_finite_and_extreme_coords() raises:
    var pm = make_two_pixel_pixmap()
    var bads = List[Float32]()
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    for i in range(len(bads)):
        var bad = bads[i]
        assert_rgba(pm.sample_bilinear(bad, 0.5), 0, 0, 0, 0)
        assert_rgba(pm.sample_bilinear(0.5, bad), 0, 0, 0, 0)
    var fmin = Float32(-3.4028234663852886e38)
    var fmax = Float32(3.4028234663852886e38)
    assert_rgba(pm.sample_bilinear(fmin, fmin), 10, 20, 30, 255)
    assert_rgba(pm.sample_bilinear(-1e30, 0.5), 10, 20, 30, 255)
    assert_rgba(pm.sample_bilinear(fmax, fmax), 100, 120, 140, 255)
    assert_rgba(pm.sample_bilinear(1e30, 0.5), 100, 120, 140, 255)


def test_display_p3_and_hue_guard_extreme_and_non_finite_inputs() raises:
    assert_rgb(display_p3_to_srgb(1e200, 1e200, 0.0), 255, 255, 0)
    assert_rgb(display_p3_to_srgb(inf[DType.float64](), inf[DType.float64](), 0.0), 255, 255, 0)
    assert_rgb(display_p3_to_srgb(nan[DType.float64](), 1.0, 0.0), 0, 255, 0)
    assert_none_color("hsl(1e308turn, 100%, 50%)")
    assert_none_color("hsl(-1e308turn, 100%, 50%)")
    assert_none_color("hsl(1e308rad, 100%, 50%)")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
