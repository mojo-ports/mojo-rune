# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/convert/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the Rust convert tests. Run with `pixi run mojo run --Werror -I crates -I port` on this file."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_image.pixels.convert import (
    over_white,
    premultiply,
    to_argb8888_premul,
    to_bgra_premul,
    to_bgrx_on_white,
)


def bytes_of(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def test_premultiplying_scales_colour_by_alpha_and_keeps_alpha() raises:
    var src = bytes_of([255, 128, 0, 128, 10, 20, 30, 255, 40, 50, 60, 0])
    var out = List[UInt8](length=12, fill=UInt8(0))
    premultiply(src, out)
    var want = bytes_of([128, 64, 0, 128, 10, 20, 30, 255, 0, 0, 0, 0])
    for i in range(12):
        assert_equal(Int(out[i]), Int(want[i]))
    var short = List[UInt8](length=8, fill=UInt8(7))
    premultiply(src, short)
    var want_short = bytes_of([128, 64, 0, 128, 10, 20, 30, 255])
    for i in range(8):
        assert_equal(Int(short[i]), Int(want_short[i]))


def test_compositing_onto_white_leaves_opaque_pixels_and_fills_clear_ones() raises:
    var a = over_white(UInt8(10), UInt8(20), UInt8(30), UInt8(255))
    assert_equal(Int(a[0]), 10)
    assert_equal(Int(a[1]), 20)
    assert_equal(Int(a[2]), 30)
    var b = over_white(UInt8(10), UInt8(20), UInt8(30), UInt8(0))
    assert_equal(Int(b[0]), 255)
    assert_equal(Int(b[1]), 255)
    assert_equal(Int(b[2]), 255)
    var c = over_white(UInt8(0), UInt8(0), UInt8(0), UInt8(127))
    assert_equal(Int(c[0]), 128)
    assert_equal(Int(c[1]), 128)
    assert_equal(Int(c[2]), 128)
    var d = over_white(UInt8(255), UInt8(0), UInt8(0), UInt8(128))
    assert_equal(Int(d[0]), 255)
    assert_equal(Int(d[1]), 127)
    assert_equal(Int(d[2]), 127)


def test_platform_orders_are_bgra_argb_words_and_bgrx_on_white() raises:
    var px = bytes_of([10, 20, 30, 200])
    var bgra = to_bgra_premul(px)
    var want = bytes_of([24, 16, 8, 200])
    for i in range(4):
        assert_equal(Int(bgra[i]), Int(want[i]))
    var word = to_argb8888_premul(px)
    var argb = Int(word[0]) | (Int(word[1]) << 8) | (Int(word[2]) << 16) | (Int(word[3]) << 24)
    assert_equal(argb, (200 << 24) | (8 << 16) | (16 << 8) | 24)
    var x1 = to_bgrx_on_white(bytes_of([10, 20, 30, 255]))
    assert_equal(Int(x1[0]), 30)
    assert_equal(Int(x1[1]), 20)
    assert_equal(Int(x1[2]), 10)
    assert_equal(Int(x1[3]), 255)
    var x2 = to_bgrx_on_white(bytes_of([10, 20, 30, 0]))
    assert_equal(Int(x2[0]), 255)
    assert_equal(Int(x2[1]), 255)
    assert_equal(Int(x2[2]), 255)
    assert_equal(Int(x2[3]), 255)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
