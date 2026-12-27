# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/tests/regressions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_avif_parse.avif_error import ParseLimits
from rune_avif_parse.avif_parse import read_avif, read_avif_with_limits
from rune_avif_parse.avif_props import ALPHA_AUX_URN
from rune_avif_parse.avif_testkit import *


def ftyp_avif() -> List[UInt8]:
    return bmff("ftyp", cat(b("avif"), zeros(4), b("mif1"), b("avif")))


def asm(prefix: List[UInt8], items: List[List[Int]], mdat: List[UInt8]) -> List[UInt8]:
    return assemble(ftyp_avif(), prefix, items, mdat, 8, 0)


def test_meco_mere_secondary_meta_budget() raises:
    var prefix = cat(hdlr(), pitm_v0(1), iinf_v0([infe_v2(1, "av01")]))
    var base = asm(prefix, [[1, 0, 0, 3]], b("AV1"))
    var l = ParseLimits.new()
    l.max_box_count = 7
    expect_err_lim(base, l, "MaxBoxCountExceeded")
    l.max_box_count = 8
    _ = read_avif_with_limits(base, l)
    var mere = full("mere", 0, 0, cat(b("pictpict"), raw(1)))
    assert_equal(len(mere), 21)
    var secondary = full("meta", 0, 0, cat(hdlr(), bmff("free", b("pad"))))
    var with_meco = cat(base, bmff("meco", cat(mere, secondary)))
    l.max_box_count = 12
    expect_err_lim(with_meco, l, "MaxBoxCountExceeded")
    l.max_box_count = 13
    var parsed = read_avif_with_limits(with_meco, l)
    assert_true(eq_bytes(parsed.primary_item, "AV1"))
    var l2 = ParseLimits.new()
    l2.max_box_depth = 2
    expect_err_lim(with_meco, l2, "MaxDepthExceeded")
    l2.max_box_depth = 3
    _ = read_avif_with_limits(with_meco, l2)
    var two = cat(base, bmff("meco", cat(mere, mere, secondary)))
    var l3 = ParseLimits.new()
    l3.max_box_count = 13
    expect_err_lim(two, l3, "MaxBoxCountExceeded")
    l3.max_box_count = 14
    _ = read_avif_with_limits(two, l3)


def build_urn(urn: String, prem: Bool) -> List[UInt8]:
    var iprp = bmff("iprp", cat(bmff("ipco", auxc(urn)), ipma([[2, 1, 1]])))
    var iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01")])
    var iref: List[UInt8]
    if prem:
        iref = full("iref", 0, 0, cat(iref_entry("auxl", 2, [1]), iref_entry("prem", 1, [2])))
    else:
        iref = iref1("auxl", 2, [1])
    var prefix = cat(hdlr(), pitm_v0(1), iinf, iprp, iref)
    return asm(prefix, [[1, 0, 0, 11], [2, 0, 11, 9]], b("PRIMARY_AV1ALPHA_AV1"))


def test_heif_legacy_alpha_auxc_urn() raises:
    var s = read_avif(build_urn("urn:mpeg:hevc:2015:auxid:1", False))
    assert_true(eq_bytes(s.primary_item, "PRIMARY_AV1"))
    assert_true(s.has_alpha_item and eq_bytes(s.alpha_item, "ALPHA_AV1"))
    assert_false(s.premultiplied_alpha)
    var p = read_avif(build_urn("urn:mpeg:hevc:2015:auxid:1", True))
    assert_true(p.has_alpha_item and eq_bytes(p.alpha_item, "ALPHA_AV1"))
    assert_true(p.premultiplied_alpha)
    var d = read_avif(build_urn("urn:mpeg:hevc:2015:auxid:2", True))
    assert_false(d.has_alpha_item)
    assert_false(d.premultiplied_alpha)


def build_exif(assocs: List[List[Int]], include_exif_iloc: Bool) -> List[UInt8]:
    var tiff = raw(0x49, 0x49, 0x2A, 0, 8, 0, 0, 0)
    var exif_block = cat(be32(0), tiff)
    var iprp = bmff("iprp", cat(bmff("ipco", bmff("unkn", b("1234"))), ipma(assocs)))
    var iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "Exif"), infe_v2(3, "Exif")])
    var prefix = cat(hdlr(), pitm_v0(1), iinf, iprp, iref1("cdsc", 2, [1]))
    var mdat = cat(b("OK"), exif_block)
    if include_exif_iloc:
        return asm(prefix, [[1, 0, 0, 2], [2, 0, 2, len(exif_block)]], mdat)
    return asm(prefix, [[1, 0, 0, 2]], mdat)


def build_with_prop(prop: List[UInt8]) -> List[UInt8]:
    var iprp = bmff("iprp", cat(bmff("ipco", prop), ipma([[1, 1, 1]])))
    var prefix = cat(hdlr(), pitm_v0(1), iinf_v0([infe_v2(1, "av01")]), iprp)
    return asm(prefix, [[1, 0, 0, 2]], b("OK"))


def build_grid(flags: Int, wide: Bool) -> List[UInt8]:
    var desc = raw(0, flags, 0, 0)
    if wide:
        app(desc, be32(8))
        app(desc, be32(8))
    else:
        app(desc, be16(8))
        app(desc, be16(8))
    var prefix = cat(hdlr(), pitm_v0(1), iinf_v0([infe_v2(1, "grid"), infe_v2(2, "av01")]), iref1("dimg", 1, [2]), bmff("idat", desc))
    var f = ftyp_avif()
    var place = iloc_v(1, [[1, 1, 0, len(desc)], [2, 0, 0, 2]])
    var off = len(f) + 12 + len(prefix) + len(place) + 8
    return cat(f, full("meta", 0, 0, cat(prefix, iloc_v(1, [[1, 1, 0, len(desc)], [2, 0, off, 2]]))), bmff("mdat", b("T0")))


def test_exif_essential_unknown_and_reserved_bits() raises:
    var ok = read_avif(build_exif([[2, 0, 1], [3, 1, 1]], True))
    assert_true(eq_bytes(ok.primary_item, "OK"))
    assert_true(ok.has_exif and len(ok.exif) == 8 and ok.exif[0] == 0x49)
    expect_err(build_exif([[2, 1, 1]], True), "Unsupported(")
    expect_err(build_exif([[2, 1, 1]], False), "Unsupported(")
    for angle in range(4):
        var p = read_avif(build_with_prop(bmff("irot", raw(angle))))
        assert_true(p.has_irot and p.irot.angle == angle)
    for v in range(4, 256):
        expect_err(build_with_prop(bmff("irot", raw(v))), "InvalidBox(")
    for axis in range(2):
        var p = read_avif(build_with_prop(bmff("imir", raw(axis))))
        assert_true(p.has_imir and p.imir.axis == axis)
    for v in range(2, 256):
        expect_err(build_with_prop(bmff("imir", raw(v))), "InvalidBox(")
    var g16 = read_avif(build_grid(0, False))
    assert_true(g16.has_grid and g16.grid.output_width == 8 and g16.grid.output_height == 8)
    assert_true(len(g16.grid.tiles) == 1 and eq_bytes(g16.grid.tiles[0], "T0"))
    var g32 = read_avif(build_grid(1, True))
    assert_true(g32.has_grid and g32.grid.output_width == 8 and eq_bytes(g32.grid.tiles[0], "T0"))
    for flags in range(2, 256):
        expect_err(build_grid(flags, (flags & 1) != 0), "InvalidBox(")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
