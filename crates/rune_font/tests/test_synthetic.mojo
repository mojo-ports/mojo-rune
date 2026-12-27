# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/synthetic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synthetic integration tests that need no external font data (TTC/OS2, cmap/name, GPOS kern)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import *
from rune_font.sfnt import FontRef, face_count
from rune_font.metrics import Os2
from rune_font.cmap import Cmap, map_subtable
from rune_font.name import Name
from rune_font.kern import GposKern


def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pu24(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 16) & 0xFF))
    pu16(o, v & 0xFFFF)


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def tag4(mut o: List[UInt8], s: String):
    for b in s.as_bytes():
        o.append(b)


def build_head(upem: Int) -> List[UInt8]:
    var b = List[UInt8](length=54, fill=0)
    b[2] = 1
    b[12] = 0x5F
    b[13] = 0x0F
    b[14] = 0x3C
    b[15] = 0xF5
    b[18] = UInt8((upem >> 8) & 0xFF)
    b[19] = UInt8(upem & 0xFF)
    b[51] = 1
    return b^


def build_maxp(num_glyphs: Int) -> List[UInt8]:
    var b = List[UInt8](length=32, fill=0)
    b[2] = 1
    b[4] = UInt8((num_glyphs >> 8) & 0xFF)
    b[5] = UInt8(num_glyphs & 0xFF)
    return b^


def test_sfnt_signatures_and_ttc_faces_and_os2_versions() raises:
    var head0 = build_head(1000)
    var head1 = build_head(2048)
    var maxp = build_maxp(1)
    for version in [0x00010000, 0x4F54544F, 0x74727565]:
        var f = List[UInt8]()
        pu32(f, version)
        pu16(f, 1)
        pu16(f, 0)
        pu16(f, 0)
        pu16(f, 0)
        tag4(f, "head")
        pu32(f, 0)
        pu32(f, 12 + 16)
        pu32(f, len(head0))
        f += head0.copy()
        var parsed = FontRef(f.copy(), 0)
        assert_equal(Int(parsed.sfnt_version), version)
        var raised = False
        try:
            _ = FontRef(f.copy(), 1)
        except e:
            raised = String(e) == ERR_FACE_INDEX
        assert_true(raised)

    for is_v2 in [False, True]:
        var ttc = List[UInt8]()
        tag4(ttc, "ttcf")
        pu32(ttc, 0x00020000 if is_v2 else 0x00010000)
        pu32(ttc, 2)
        var hdr_len = 12 + 8 + (12 if is_v2 else 0)
        var f0_off = hdr_len
        var f1_off = f0_off + 12 + 32
        var data_off = f1_off + 12 + 32
        pu32(ttc, f0_off)
        pu32(ttc, f1_off)
        if is_v2:
            for _ in range(12):
                ttc.append(0)
        var h0_off = data_off
        var h1_off = h0_off + 56
        var maxp_off = h1_off + 56
        for hoff in [h0_off, h1_off]:
            pu32(ttc, 0x00010000)
            pu16(ttc, 2)
            pu16(ttc, 0)
            pu16(ttc, 0)
            pu16(ttc, 0)
            tag4(ttc, "head")
            pu32(ttc, 0)
            pu32(ttc, hoff)
            pu32(ttc, len(head0))
            tag4(ttc, "maxp")
            pu32(ttc, 0)
            pu32(ttc, maxp_off)
            pu32(ttc, len(maxp))
        ttc += head0.copy()
        ttc.append(0)
        ttc.append(0)
        ttc += head1.copy()
        ttc.append(0)
        ttc.append(0)
        ttc += maxp.copy()
        assert_equal(Int(face_count(ttc)), 2)
        assert_equal(Int(FontRef(ttc.copy(), 0).head().units_per_em), 1000)
        assert_equal(Int(FontRef(ttc.copy(), 1).head().units_per_em), 2048)
        var raised = False
        try:
            _ = FontRef(ttc.copy(), 2)
        except e:
            raised = String(e) == ERR_FACE_INDEX
        assert_true(raised)

    var os2_v0 = List[UInt8](length=78, fill=0)
    var p0 = Os2(os2_v0)
    assert_equal(Int(p0.version), 0)
    assert_false(Bool(p0.sx_height))
    assert_false(Bool(p0.lower_optical_point_size))
    var os2_v5 = List[UInt8](length=100, fill=0)
    os2_v5[1] = 5
    os2_v5[86] = 0x01
    os2_v5[87] = 0xF4
    os2_v5[88] = 0x02
    os2_v5[89] = 0xBC
    os2_v5[97] = 120
    os2_v5[99] = 240
    var p5 = Os2(os2_v5)
    assert_equal(Int(p5.sx_height.value()), 500)
    assert_equal(Int(p5.s_cap_height.value()), 700)
    assert_equal(Int(p5.lower_optical_point_size.value()), 120)
    assert_equal(Int(p5.upper_optical_point_size.value()), 240)


def test_cmap_formats_and_name_encodings() raises:
    var f0 = List[UInt8](length=262, fill=0)
    f0[2] = 1
    f0[3] = 6
    f0[6 + 65] = 42
    assert_equal(Int(map_subtable(f0, 0, 65).value()), 42)
    assert_false(Bool(map_subtable(f0, 0, 0x100)))

    var f4 = List[UInt8]()
    for v in [4, 36, 0, 4, 2, 0, 2, 66, 0xFFFF, 0, 65, 0xFFFF, 1, 1, 4, 0, 10, 0]:
        pu16(f4, v)
    assert_equal(Int(map_subtable(f4, 0, 65).value()), 11)
    assert_equal(Int(map_subtable(f4, 0, 66).value()), 0)

    var f14 = List[UInt8]()
    pu16(f14, 14)
    pu32(f14, 10 + 11 + 8 + 9)
    pu32(f14, 1)
    pu24(f14, 0xFE0E)
    pu32(f14, 21)
    pu32(f14, 29)
    pu32(f14, 1)
    pu24(f14, 0x0041)
    f14.append(1)
    pu32(f14, 1)
    pu24(f14, 0x0043)
    pu16(f14, 99)

    var cmap_bytes = List[UInt8]()
    pu16(cmap_bytes, 0)
    pu16(cmap_bytes, 2)
    pu16(cmap_bytes, 0)
    pu16(cmap_bytes, 5)
    pu32(cmap_bytes, 20)
    pu16(cmap_bytes, 1)
    pu16(cmap_bytes, 0)
    pu32(cmap_bytes, 20 + len(f14))
    cmap_bytes += f14.copy()
    cmap_bytes += f0.copy()
    var cmap = Cmap(cmap_bytes^)
    assert_equal(Int(cmap.map_codepoint(65).value()), 42)
    var a = cmap.map_variant(65, 0xFE0E)
    assert_true(Bool(a) and a.value().use_default)
    var b = cmap.map_variant(66, 0xFE0E)
    assert_true(Bool(b) and b.value().use_default)
    var c = cmap.map_variant(67, 0xFE0E)
    assert_true(Bool(c) and (not c.value().use_default) and Int(c.value().gid) == 99)
    assert_false(Bool(cmap.map_variant(68, 0xFE0E)))

    var mac_str: List[UInt8] = [99, 97, 102, 0x8E, 0xA9, 0xDB]
    var win_str: List[UInt8] = [0x00, 72, 0x00, 105, 0xD8, 0x00]
    var name = List[UInt8]()
    pu16(name, 1)
    pu16(name, 2)
    pu16(name, 6 + 2 * 12 + 2)
    pu16(name, 1)
    pu16(name, 0)
    pu16(name, 0)
    pu16(name, 1)
    pu16(name, len(mac_str))
    pu16(name, 0)
    pu16(name, 3)
    pu16(name, 1)
    pu16(name, 0x0409)
    pu16(name, 1)
    pu16(name, len(win_str))
    pu16(name, len(mac_str))
    pu16(name, 0)
    name += mac_str^
    name += win_str^
    var parsed = Name(name^)
    assert_equal(Int(parsed.version), 1)
    assert_equal(parsed.get_by_platform(1, 1).value(), "caf\u00e9\u00a9\u20ac")
    assert_equal(parsed.family_name().value(), "Hi\ufffd")


def test_gpos_pair_fmt1_kern_with_duplicate_lookup_index() raises:
    var gpos = List[UInt8]()
    pu16(gpos, 1)
    pu16(gpos, 0)
    pu16(gpos, 10)
    pu16(gpos, 32)
    pu16(gpos, 48)
    pu16(gpos, 1)
    tag4(gpos, "DFLT")
    pu16(gpos, 8)
    pu16(gpos, 4)
    pu16(gpos, 0)
    pu16(gpos, 0)
    pu16(gpos, 0xFFFF)
    pu16(gpos, 1)
    pu16(gpos, 0)
    pu16(gpos, 0)
    pu16(gpos, 1)
    tag4(gpos, "kern")
    pu16(gpos, 8)
    pu16(gpos, 0)
    pu16(gpos, 2)
    pu16(gpos, 0)
    pu16(gpos, 0)
    pu16(gpos, 1)
    pu16(gpos, 4)
    pu16(gpos, 2)
    pu16(gpos, 0)
    pu16(gpos, 1)
    pu16(gpos, 8)
    pu16(gpos, 1)
    pu16(gpos, 12)
    pu16(gpos, 0x0005)
    pu16(gpos, 0)
    pu16(gpos, 1)
    pu16(gpos, 18)
    pu16(gpos, 1)
    pu16(gpos, 1)
    pu16(gpos, 1)
    pu16(gpos, 1)
    pu16(gpos, 2)
    pu16(gpos, 99)
    pu16(gpos, 0x10000 - 75)
    var gk = GposKern(gpos^)
    assert_equal(Int(gk.pair_value(1, 2)), -75)
    assert_equal(Int(gk.pair_value(2, 1)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
