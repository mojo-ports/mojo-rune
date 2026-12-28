# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/bitmap/mod.rs and strike_select_tests.rs (subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.bitmap_sbix import Sbix
from rune_font.bitmap_cbdt import EmbeddedBitmaps
from rune_font.bitmap_svg import Svg


def put_u16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def put_u32(mut o: List[UInt8], v: Int):
    put_u16(o, (v >> 16) & 0xFFFF)
    put_u16(o, v & 0xFFFF)


def test_sbix_rejects_wrong_version() raises:
    var data: List[UInt8] = [0, 2, 0, 1, 0, 0, 0, 0]
    var failed = False
    try:
        _ = Sbix.parse(data^, 4)
    except:
        failed = True
    assert_true(failed)


def test_sbix_empty_table_has_no_strikes() raises:
    var data = List[UInt8]()
    put_u16(data, 1)
    put_u16(data, 1)
    put_u32(data, 0)
    var sbix = Sbix.parse(data^, 4)
    assert_equal(Int(sbix.strike_count()), 0)
    assert_false(sbix.has_non_png_glyph(0))
    assert_false(Bool(sbix.best_strike(16)))


def test_cbdt_no_strikes_and_best_is_none() raises:
    var loc = List[UInt8]()
    put_u16(loc, 3)
    put_u16(loc, 0)
    put_u32(loc, 0)
    var dat = List[UInt8]()
    put_u16(dat, 3)
    put_u16(dat, 0)
    var table = EmbeddedBitmaps.parse_color(loc^, dat^)
    assert_equal(Int(table.strike_count()), 0)
    assert_false(Bool(table.best_strike(16)))


def test_cbdt_rejects_wrong_major_version() raises:
    var loc = List[UInt8]()
    put_u16(loc, 2)
    put_u16(loc, 0)
    put_u32(loc, 0)
    var dat = List[UInt8]()
    put_u16(dat, 2)
    put_u16(dat, 0)
    var failed = False
    try:
        _ = EmbeddedBitmaps.parse_color(loc^, dat^)
    except:
        failed = True
    assert_true(failed)


def test_svg_document_lookup() raises:
    # Header: version 0, list at offset 10; list: one entry for glyphs 3..5.
    var data = List[UInt8]()
    put_u16(data, 0)
    put_u32(data, 10)
    put_u32(data, 0)
    put_u16(data, 1)
    put_u16(data, 3)
    put_u16(data, 5)
    put_u32(data, 14)
    put_u32(data, 4)
    data.append(0x3C)
    data.append(0x73)
    data.append(0x76)
    data.append(0x67)
    var svg = Svg.parse(data^)
    assert_equal(Int(svg.document_count()), 1)
    assert_false(Bool(svg.glyph(2)))
    var doc = svg.glyph(4)
    assert_true(Bool(doc))
    assert_equal(len(doc.value().data), 4)
    assert_false(doc.value().is_gzip)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
