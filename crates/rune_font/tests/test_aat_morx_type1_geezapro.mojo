from std.testing import TestSuite, assert_equal

from rune_font.aat_morx_type1_table import aat_morx_apply_type1_table
from rune_font.be import Tag
from rune_font.otl import GlyphInfo
from rune_font.sfnt import FontRef


def _u32(data: List[UInt8], off: Int) -> UInt32:
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def _pu32(mut out: List[UInt8], value: UInt32):
    out.append(UInt8(value >> 24))
    out.append(UInt8((value >> 16) & 0xFF))
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def _isolated_geeza_type1(mut morx: List[UInt8]) raises -> List[UInt8]:
    assert_equal(Int(_u32(morx, 0)), 0x00020000)
    assert_equal(Int(_u32(morx, 4)), 1)
    var chain = 8
    var feature_count = Int(_u32(morx, chain + 8))
    var subtable_count = Int(_u32(morx, chain + 12))
    var offset = chain + 16 + feature_count * 12
    var selected = List[UInt8]()
    for index in range(subtable_count):
        var length = Int(_u32(morx, offset))
        if index == 2:
            assert_equal(Int(_u32(morx, offset + 4) & 0xFF), 1)
            assert_equal(Int(_u32(morx, offset + 8)), 4)
            for i in range(length):
                selected.append(morx[offset + i])
        offset += length
    assert_equal(len(selected) > 12, True)

    var isolated = List[UInt8]()
    _pu32(isolated, 0x00020000)
    _pu32(isolated, 1)
    _pu32(isolated, 4)
    _pu32(isolated, UInt32(16 + len(selected)))
    _pu32(isolated, 0)
    _pu32(isolated, 1)
    for byte in selected:
        isolated.append(byte)
    return isolated^


def _shape_type1(font: FontRef) raises -> List[GlyphInfo]:
    var morx_option = font.table_data(Tag.new("morx"))
    if not morx_option:
        raise Error("Geeza Pro morx table missing")
    var source_morx = morx_option.value().copy()
    var morx = _isolated_geeza_type1(source_morx)
    var cmap = font.cmap()
    var glyphs = List[GlyphInfo]()
    for index, cp in enumerate([0x0637, 0x0631, 0x064A, 0x0642]):
        var slot = GlyphInfo(cmap.map_codepoint(UInt32(cp)).value(), UInt32(index * 2))
        slot.codepoint = UInt32(cp)
        glyphs.append(slot)
    var budget = UInt32(1000)
    var supported = aat_morx_apply_type1_table(Span(morx), True, glyphs, budget)
    if not supported:
        raise Error("isolated Geeza Pro morx type-1 table was rejected")
    return glyphs^


def test_geezapro_isolated_morx_type1_contextual_subtable_matches_rust() raises:
    # Rust ShapePlan on the featureless isolated chain yields these gids at
    # byte clusters 0, 2, 4, 6.
    var font = FontRef(open("/System/Library/Fonts/GeezaPro.ttc", "r").read_bytes())
    var glyphs = _shape_type1(font)
    assert_equal(len(glyphs), 4)
    for i, expected_gid in enumerate([293, 273, 363, 335]):
        assert_equal(Int(glyphs[i].gid), expected_gid)
        assert_equal(Int(glyphs[i].cluster), i * 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
