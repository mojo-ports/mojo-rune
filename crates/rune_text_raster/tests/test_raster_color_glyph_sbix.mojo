# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph/sbix_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true
from rune_text_raster.raster.color_glyph.sbix import (
    foreign_image,
    needs_platform,
)

comptime _PNG: UInt32 = 0x706E6720
comptime _DUPE: UInt32 = 0x64757065
comptime _EMJC: UInt32 = 0x656D6A63
comptime _JPG: UInt32 = 0x6A706720


def _u16(mut out: List[UInt8], value: UInt16):
    out.append(UInt8(value >> 8))
    out.append(UInt8(value & 0xFF))


def _u32(mut out: List[UInt8], value: UInt32):
    out.append(UInt8(value >> 24))
    out.append(UInt8((value >> 16) & 0xFF))
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def _table(tags: List[UInt32], targets: List[UInt16]) -> List[UInt8]:
    var out: List[UInt8] = [0, 1, 0, 1, 0, 0, 0, 1, 0, 0, 0, 12]
    var images = List[UInt8]()
    var offset = 4 + (len(tags) + 1) * 4
    var offsets = List[UInt8]()
    for i in range(len(tags)):
        _u32(offsets, UInt32(offset))
        if tags[i] != 0:
            _u32(images, 0)
            _u32(images, tags[i])
            offset += 8
            if tags[i] == _DUPE:
                var target: UInt16 = 0
                if i < len(targets):
                    target = targets[i]
                _u16(images, target)
                offset += 2
    _u32(offsets, UInt32(offset))
    out.extend([160, 0, 0, 72])
    out.extend(offsets^)
    out.extend(images^)
    return out^


def _font(sbix: List[UInt8]) -> List[UInt8]:
    var out: List[UInt8] = [0, 1, 0, 0, 0, 1, 0, 16, 0, 0, 0, 0]
    out.extend([0x73, 0x62, 0x69, 0x78])
    _u32(out, 0)
    _u32(out, 28)
    _u32(out, UInt32(len(sbix)))
    out.extend(sbix.copy())
    return out^


def test_an_image_that_is_not_a_png_is_foreign() raises:
    var data = _table([0, _EMJC, _PNG, _JPG], [])
    assert_true(foreign_image(data, 1))
    assert_true(not foreign_image(data, 2))
    assert_true(foreign_image(data, 3))


def test_a_glyph_with_no_image_has_none_that_is_foreign() raises:
    var data = _table([0, _EMJC], [])
    assert_true(not foreign_image(data, 0))
    assert_true(not foreign_image(data, 400))
    assert_true(not foreign_image(data, 65535))


def test_a_font_of_pngs_has_no_foreign_image() raises:
    var data = _table([_PNG, _PNG, _PNG, _DUPE, _PNG], [0, 0, 0, 0, 0])
    assert_true(not foreign_image(data, 0))
    assert_true(not foreign_image(data, 1))
    assert_true(not foreign_image(data, 3))


def test_any_foreign_glyph_image_counts() raises:
    var data = _table([_PNG, _PNG, _EMJC], [])
    assert_true(not foreign_image(data, 0))
    assert_true(not foreign_image(data, 1))
    assert_true(foreign_image(data, 2))


def test_a_dupe_is_followed_once_within_its_strike() raises:
    var data = _table(
        [_DUPE, _DUPE, _EMJC, _DUPE, 0, _DUPE, _PNG, _DUPE],
        [2, 0, 0, 4, 0, 6, 0, 5],
    )
    assert_true(foreign_image(data, 0))
    assert_true(foreign_image(data, 1))
    assert_true(not foreign_image(data, 3))
    assert_true(not foreign_image(data, 5))
    assert_true(foreign_image(data, 7))
    assert_true(not foreign_image(data, 8))


def test_a_cut_or_empty_table_has_no_foreign_image() raises:
    var full = _table([_EMJC], [])
    var cut = full.copy()
    while len(cut) > 0:
        _ = cut.pop()
        assert_true(not foreign_image(cut, 0))
    assert_true(foreign_image(full, 0))
    var broken_dupe = _table([_DUPE, _EMJC], [1, 0])
    _ = broken_dupe.pop()
    assert_true(not foreign_image(broken_dupe, 0))


def test_a_font_needs_platform_for_a_foreign_image() raises:
    var data = _font(_table([0, _EMJC, _PNG], []))
    assert_true(needs_platform(data, 0, 1))
    assert_true(not needs_platform(data, 0, 2))
    assert_true(not needs_platform(data, 0, 0))
    assert_true(not needs_platform(data, 3, 1))
    assert_true(not needs_platform([], 0, 1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
