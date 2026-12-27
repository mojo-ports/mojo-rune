# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/gradient_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import nan, inf
from rune_core.color import Color, V4
from rune_core.gradient import Gradient, MAX_GRADIENT_STOPS, PI_F32, FRAC_PI_2_F32


def red() -> Color:
    return Color(1.0, 0.0, 0.0, 1.0)


def green() -> Color:
    return Color(0.0, 1.0, 0.0, 1.0)


def blue() -> Color:
    return Color(0.0, 0.0, 1.0, 1.0)


def test_normalization_sorts_clamps_caps_and_rejects_invalid() raises:
    var n = nan[DType.float32]()
    assert_true(Gradient.linear(0.0, [], []).is_empty())
    assert_true(Gradient.linear(n, [0.0, 1.0], [red(), blue()]).is_empty())
    assert_true(Gradient.linear(inf[DType.float32](), [0.0, 1.0], [red(), blue()]).is_empty())
    assert_true(Gradient.linear(0.0, [n], [red()]).is_empty())

    var single = Gradient.linear(0.0, [0.3], [red()])
    assert_equal(single.stop_count(), 2)
    assert_true(single.stop_t(0) == 0.0 and single.stop_color(0) == red())
    assert_true(single.stop_t(1) == 1.0 and single.stop_color(1) == red())

    var u = Gradient.linear(0.0, [1.5, -0.2, n, 0.5], [blue(), red(), green(), green()])
    assert_equal(u.stop_count(), 3)
    assert_true(u.stop_t(0) == 0.0 and u.stop_color(0) == red())
    assert_true(u.stop_t(1) == 0.5 and u.stop_color(1) == green())
    assert_true(u.stop_t(2) == 1.0 and u.stop_color(2) == blue())

    var ps = List[Float32]()
    var cs = List[Color]()
    for i in range(24):
        ps.append(Float32(i) / 23.0)
        cs.append(red())
    assert_equal(Gradient.linear(0.0, ps, cs).stop_count(), MAX_GRADIENT_STOPS)


def test_css_angle_conventions() raises:
    var bounds = V4(10.0, 20.0, 100.0, 40.0)
    var to_top = Gradient.linear(0.0, [0.0, 0.5, 1.0], [red(), green(), blue()])
    var bottom = to_top.sample_box(60.0, 60.0, bounds, False)
    var mid = to_top.sample_box(60.0, 40.0, bounds, False)
    var top = to_top.sample_box(60.0, 20.0, bounds, False)
    assert_true(abs(bottom[0] - 1.0) < 1e-4 and abs(bottom[2]) < 1e-4)
    assert_true(abs(mid[1] - 1.0) < 1e-4)
    assert_true(abs(top[2] - 1.0) < 1e-4 and abs(top[0]) < 1e-4)

    var horiz = Gradient.horizontal(red(), blue())
    assert_true(abs(horiz.angle() - FRAC_PI_2_F32) < 1e-6)
    var left = horiz.sample_box(10.0, 40.0, bounds, False)
    var right = horiz.sample_box(110.0, 40.0, bounds, False)
    assert_true(abs(left[0] - 1.0) < 1e-4 and abs(left[2]) < 1e-4)
    assert_true(abs(right[2] - 1.0) < 1e-4 and abs(right[0]) < 1e-4)

    var vert = Gradient.vertical(red(), blue())
    assert_true(abs(vert.angle() - PI_F32) < 1e-6)
    assert_true(abs(vert.sample_box(60.0, 20.0, bounds, False)[0] - 1.0) < 1e-4)
    assert_true(abs(vert.sample_box(60.0, 60.0, bounds, False)[2] - 1.0) < 1e-4)

    var deg = Gradient.linear_deg(90.0, [0.0, 1.0], [red(), blue()])
    assert_true(deg.sample_box(10.0, 40.0, bounds, True) == horiz.sample_box(10.0, 40.0, bounds, True))


def test_mirror_x_and_equality() raises:
    var g = Gradient.horizontal(red(), blue())
    g.mirror_x()
    var bounds = V4(0.0, 0.0, 100.0, 20.0)
    var left = g.sample_box(0.0, 10.0, bounds, False)
    var right = g.sample_box(100.0, 10.0, bounds, False)
    assert_true(abs(left[2] - 1.0) < 1e-4 and abs(left[0]) < 1e-4)
    assert_true(abs(right[0] - 1.0) < 1e-4 and abs(right[2]) < 1e-4)
    var a = Gradient.linear(-0.0, [-0.0, 1.0], [red(), blue()])
    var b = Gradient.linear(0.0, [0.0, 1.0], [red(), blue()])
    assert_true(a == b)


def test_premultiplied_transparent_stop_no_dark_fringe() raises:
    var g = Gradient.horizontal(red(), blue().alpha(0.0))
    var mid = g.sample(0.5, False)
    assert_true(abs(mid[0] - 0.5) < 1e-5)
    assert_true(abs(mid[1]) < 1e-5)
    assert_true(abs(mid[2]) < 1e-5)
    assert_true(abs(mid[3] - 0.5) < 1e-5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
