# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_limits import SvgLimits


def test_default_svg_limits_match_icon_admission_budget() raises:
    var limits = SvgLimits.default()
    assert_equal(limits.max_svg_bytes, UInt(32 * 1024))
    assert_equal(limits.max_output_bytes, UInt(64 * 1024))
    assert_equal(limits.max_depth, UInt(16))
    assert_equal(limits.max_elements, UInt(128))
    assert_equal(limits.max_shapes, UInt(64))
    assert_equal(limits.max_layers, UInt(8))
    assert_equal(limits.max_animations, UInt(16))
    assert_equal(limits.max_attrs_per_tag, UInt(32))
    assert_equal(limits.max_path_bytes, UInt(16 * 1024))
    assert_equal(limits.max_path_commands, UInt(1024))
    assert_equal(limits.max_points_numbers, UInt(1024))
    assert_equal(limits.max_keyframes, UInt(64))
    assert_equal(limits.max_dash_entries, UInt(32))
    assert_equal(limits.min_dash_sum, Float32(0.5))
    assert_equal(limits.max_transform_ops, UInt(8))
    assert_equal(limits.min_view_dim, Float32(1.0))
    assert_equal(limits.max_view_dim, Float32(4096.0))
    assert_equal(limits.min_dur_secs, Float32(0.016))
    assert_equal(limits.max_clock_secs, Float32(3600.0))
    assert_equal(limits.max_repeat_count, Float32(10_000.0))
    assert_equal(limits.max_coord, Float32(4096.0))
    assert_equal(limits.max_stroke_width, Float32(256.0))
    assert_equal(limits.max_scale, Float32(64.0))
    assert_equal(limits.max_skew_deg, Float32(85.0))
    assert_equal(limits.min_spline_y, Float32(-4.0))
    assert_equal(limits.max_spline_y, Float32(5.0))


def test_custom_svg_limits_preserve_independent_values() raises:
    var limits = SvgLimits(
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 0.25, 14,
        2.0, 3.0, 0.5, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, -1.0, 1.0,
    )
    assert_equal(limits.max_svg_bytes, UInt(1))
    assert_equal(limits.max_path_bytes, UInt(9))
    assert_equal(limits.min_dash_sum, Float32(0.25))
    assert_equal(limits.max_transform_ops, UInt(14))
    assert_equal(limits.max_scale, Float32(8.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
