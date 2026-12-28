# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with --fp-mode contract=off -I font -I text_raster from project root."""
from std.testing import TestSuite, assert_equal, assert_true
from rune_font.glyf import GlyphScratch
from rune_text_raster.windfoil.build import extract
from rune_text_raster.windfoil.mask import windfoil_mask
from rune_text_raster.windfoil.place import place, quantisation_steps
from rune_text_raster.outline.mod import V2
from rune_text_fonts.windfoil.default_fonts import load_inter, inter_weight
from rune_text_raster.windfoil.fill import byte


def test_bundled_inter() raises:
    assert_equal(inter_weight(400.1), 500)
    assert_equal(inter_weight(501), 600)
    # Position-weighted R8 sums from Rust outline::fill_mask at 17 px.
    var expected: List[Int] = [
        1357305, 1360412, 1363821, 1236504,
        1591156, 1594810, 1597671, 1448371,
        1824648, 1829398, 1833367, 1995867,
    ]
    for i in range(3):
        var font = load_inter(Float32(400 + 100 * i))
        var scratch = GlyphScratch()
        var g = extract(font, 100, scratch)
        assert_true(Bool(g))
        for phase in range(4):
            var m = windfoil_mask(g.value(), 17, phase * 15)
            assert_equal(m.top, -17)
            assert_equal(m.height, 19)
            var total = 0
            for j in range(len(m.pixels)):
                total += Int(m.pixels[j]) * (j + 1)
            assert_equal(total, expected[4 * i + phase])


def test_quantisation_steps_follow_coregraphics_boundaries() raises:
    var sizes: List[Float32] = [6, 8.25, 8.5, 11, 11.25, 16.5, 16.75, 33.25, 33.5, 80]
    for i in range(10):
        assert_equal(quantisation_steps(sizes[i]), Float32(5 - i // 2))


def test_negative_placement_and_glide() raises:
    var p = place(-0.25, -0.5, 17, V2(-0.25, -0.25))
    assert_equal(p.x, Float32(-1))
    assert_equal(p.y, Float32(-2))
    assert_equal(p.subpx, 30)
    assert_equal(p.subpy, 3)


def test_r8_rounding() raises:
    assert_equal(byte(0.5), UInt8(128))
    assert_equal(byte(-1.5), UInt8(255))
    assert_equal(byte(0.5 / 255), UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
