# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_true

from rune_text_raster.outline.mod import Hinting, Outline, V2, V4


def test_hinting_key_round_trips_and_separates_mono() raises:
    var cases: List[Hinting] = [
        Hinting.None_(),
        Hinting.TrueType(13.0),
        Hinting.Auto(13.0),
        Hinting.Vertical(13.0),
        Hinting.Mono(13.0),
        Hinting.Mono(12.5),
        Hinting.Mono(24.0),
    ]
    for i in range(len(cases)):
        var key = cases[i].key()
        assert_equal(Hinting.from_key(key).key(), key)
        for j in range(i):
            assert_true(key != cases[j].key())
    assert_equal(Hinting.from_key((UInt64(99) << 32) | 1).key(), UInt64(0))


def test_rect_accounts_for_hint_reach() raises:
    var outline = Outline(V2(3.0, 10.0), 0.5, 2.0, 15, 0, 0.25, 1)
    var bounds = V4(-2.0, -3.0, 8.0, 11.0)
    assert_true(outline.rect(bounds) == V4(-1.5, -4.0, 15.0, 19.0))
    outline.hint = 1
    assert_true(outline.rect(bounds) == V4(-1.5, -7.0, 15.0, 25.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
