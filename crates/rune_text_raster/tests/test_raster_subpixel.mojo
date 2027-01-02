# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/subpixel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_raster import FontSmoothing, SubpixelOrder
from rune_text_raster.raster.subpixel import (
    FC_RGBA_BGR,
    FC_RGBA_NONE,
    SubpixelState,
    from_dwrite_pixel_geometry,
    from_fontconfig_rgba,
    from_windows_font_smoothing,
    from_windows_orientation,
    from_windows_smoothing,
    parse_rgba_name,
    parse_xft_rgba,
    parse_xsettings_rgba,
    swap_lcd_bgr,
)
from rune_text_raster.raster.mod import synthetic_bold_stroke


def test_subpixel_state_respects_override_and_user_preference() raises:
    var state = SubpixelState.Explicit(SubpixelOrder.Bgr)
    assert_true(state.current(False) == SubpixelOrder.Bgr)
    var detected = SubpixelState.Detected(SubpixelOrder.Bgr)
    assert_true(detected.current(False) == SubpixelOrder.Rgb)
    assert_true(detected.resolve(True) == SubpixelOrder.Bgr)
    var automatic = SubpixelState.Auto()
    assert_true(automatic.resolve(True) == SubpixelOrder.Rgb)
    assert_true(automatic.current(True) == SubpixelOrder.Rgb)


def test_platform_geometry_mappings() raises:
    assert_true(from_dwrite_pixel_geometry(1) == SubpixelOrder.Rgb)
    assert_true(from_dwrite_pixel_geometry(2) == SubpixelOrder.Bgr)
    assert_true(from_dwrite_pixel_geometry(0) == SubpixelOrder.Flat)
    assert_true(from_windows_orientation(0).value() == SubpixelOrder.Bgr)
    assert_true(from_windows_font_smoothing(True, 2) == FontSmoothing.ClearType)
    assert_true(
        from_windows_font_smoothing(False, 2) == FontSmoothing.DirectWrite
    )
    assert_true(from_windows_smoothing(False, 2, 1) == SubpixelOrder.Flat)
    assert_true(from_windows_smoothing(True, 2, 9) == SubpixelOrder.Rgb)
    assert_true(from_fontconfig_rgba(FC_RGBA_BGR).value() == SubpixelOrder.Bgr)
    assert_true(
        from_fontconfig_rgba(FC_RGBA_NONE).value() == SubpixelOrder.Flat
    )
    assert_false(Bool(from_fontconfig_rgba(0)))


def test_rgba_names_and_xft_precedence() raises:
    assert_true(parse_rgba_name(" BGR \n").value() == SubpixelOrder.Bgr)
    assert_true(parse_rgba_name("VrGb").value() == SubpixelOrder.Flat)
    assert_false(Bool(parse_rgba_name("unknown")))
    assert_true(
        parse_xft_rgba(
            "Xft.rgba: rgb\n  Xft.rgba: invalid\nXft.rgba: BGR\n"
        ).value()
        == SubpixelOrder.Bgr
    )
    assert_false(Bool(parse_xft_rgba("Xft.rgba: invalid\n")))


def test_xsettings_reads_little_and_big_endian_string_values() raises:
    var little: List[UInt8] = [
        0x6C,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        0,
        8,
        0,
        88,
        102,
        116,
        47,
        82,
        71,
        66,
        65,
        0,
        0,
        0,
        0,
        3,
        0,
        0,
        0,
        98,
        103,
        114,
        0,
    ]
    assert_true(parse_xsettings_rgba(little).value() == SubpixelOrder.Bgr)
    var big: List[UInt8] = [
        0x42,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        1,
        0,
        0,
        8,
        88,
        102,
        116,
        47,
        82,
        71,
        66,
        65,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        3,
        114,
        103,
        98,
        0,
    ]
    assert_true(parse_xsettings_rgba(big).value() == SubpixelOrder.Rgb)
    var malformed: List[UInt8] = [0x6C, 0, 0]
    assert_false(Bool(parse_xsettings_rgba(malformed)))


def test_bgr_swap_preserves_center_and_trailing_bytes() raises:
    var mask: List[UInt8] = [1, 2, 3, 4, 5]
    swap_lcd_bgr(mask)
    var expected: List[UInt8] = [3, 2, 1, 4, 5]
    assert_equal(mask, expected)


def test_raster_module_reexports_new_subpixel_and_bold_helpers() raises:
    assert_true(synthetic_bold_stroke(9.0) > 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
