# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/mask_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks stable mask keys and the empty per-text-system snapshot state."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_raster.atlas.mask_cache.mod import MaskCache, Masks, StableKey
from rune_text_raster.shared.glyph_key import GlyphKey
from rune_text_types.tt_icon import Icon


def test_stable_keys_distinguish_font_and_colour_identity() raises:
    var key = GlyphKey.new(
        UInt64(3), UInt32(2), UInt32(65), UInt32(18), UInt64(9), UInt8(1), UInt8(2),
        UInt32(0), UInt8(0), UInt8(0), False,
    )
    var first = StableKey.of(key, UInt64(100))
    var same = StableKey.of(key, UInt64(100))
    var other = StableKey.of(key, UInt64(101))
    var color = StableKey.color(key, UInt64(100))
    assert_true(first == same)
    assert_false(first == other)
    assert_false(first == color)


def test_icon_keys_and_empty_mask_state() raises:
    var a = Icon.svg("outline-test", "<svg viewBox='0 0 16 16'><path d='M0 0h1'/></svg>")
    var b = Icon.svg("outline-test", "<svg viewBox='0 0 16 16'><path d='M0 0h1'/></svg>")
    var first = StableKey.icon(a, UInt32(18), UInt16(256))
    var same = StableKey.icon(b, UInt32(18), UInt16(256))
    assert_true(first == same)
    var cache = MaskCache()
    var masks = Masks()
    assert_true(cache.is_empty())
    assert_equal(cache.len(), 0)
    assert_false(Bool(masks.offered))
    masks.trim(True)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
