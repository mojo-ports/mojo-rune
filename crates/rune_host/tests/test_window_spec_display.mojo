# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/spec/display.rs
# Upstream has no inline tests; these cover the pure geometry, anchors and open-as transitions.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_host.window.spec.display import (
    ResizeAnchor,
    RunOptions,
    OpenAs,
    OpenAsKind,
    native_bounds_for,
    macos_visible_frame_to_work_area,
    macos_safe_area_insets,
    macos_appkit_rect_to_top_down_points,
)


def test_anchor_pins_and_centres() raises:
    assert_true(ResizeAnchor.BottomRight.pins_right())
    assert_true(ResizeAnchor.BottomRight.pins_bottom())
    assert_false(ResizeAnchor.TopLeft.pins_right())
    assert_true(ResizeAnchor.Center.centers_x())
    assert_true(ResizeAnchor.Center.centers_y())
    assert_equal(ResizeAnchor.Center.vertical_fraction(), 0.5)
    assert_equal(ResizeAnchor.Bottom.vertical_fraction(), 1.0)
    assert_equal(ResizeAnchor.Top.vertical_fraction(), 0.0)


def test_run_options_default_is_not_accessory() raises:
    assert_false(RunOptions().accessory)


def test_native_bounds_divide_wayland_sizes_by_scale() raises:
    var b = native_bounds_for(False, (-10, 20), (300, 200), 2.0)
    assert_equal(b[0], -10.0)
    assert_equal(b[3], 200.0)
    var w = native_bounds_for(True, (-10, 20), (300, 200), 2.0)
    assert_equal(w[2], 150.0)
    assert_equal(w[3], 100.0)


def test_macos_visible_frame_becomes_top_down_pixels() raises:
    var work = macos_visible_frame_to_work_area(900.0, SIMD[DType.float64, 4](0.0, 25.0, 1440.0, 850.0), 2.0)
    assert_equal(work[0][0], 0)
    assert_equal(work[0][1], 50)
    assert_equal(work[1][0], 2880)
    assert_equal(work[1][1], 1700)


def test_macos_safe_area_is_top_right_bottom_left() raises:
    var insets = macos_safe_area_insets(38.0, 0.0, 0.0, 0.0)
    assert_equal(insets[0], 38.0)
    assert_equal(insets[3], 0.0)
    var bad = macos_safe_area_insets(0.0 / 0.0, -3.0, 4.0, 5.0)
    assert_equal(bad[0], 0.0)


def test_appkit_rect_rejects_empty_and_flips_y() raises:
    assert_false(macos_appkit_rect_to_top_down_points(900.0, SIMD[DType.float64, 4](0.0, 0.0, 0.0, 10.0)))
    var r = macos_appkit_rect_to_top_down_points(900.0, SIMD[DType.float64, 4](10.0, 20.0, 100.0, 30.0))
    assert_true(r)
    assert_equal(r.value()[1], 850.0)


def test_open_as_maximized_and_full_screen_transitions() raises:
    var o = OpenAs()
    var max_on = o.set_maximized(True)
    assert_true(max_on.kind == OpenAsKind.Maximized)
    assert_true(max_on.maximizes())
    var full = max_on.set_full_screen(True)
    assert_true(full.full_screens())
    assert_true(full.maximizes())
    var back = full.set_full_screen(False)
    assert_true(back.kind == OpenAsKind.Maximized)
    var normal = OpenAs().set_full_screen(True).set_full_screen(False)
    assert_true(normal.kind == OpenAsKind.Normal)
    assert_false(normal.maximizes())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
