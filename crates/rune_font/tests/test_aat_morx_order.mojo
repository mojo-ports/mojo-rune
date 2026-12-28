"""Focused tests for coverage-directed reverse/restore of production GlyphInfo records."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.aat_morx_order import aat_morx_begin_subtable_order, aat_morx_restore_subtable_order
from rune_font.otl import GlyphInfo

def make_glyph(gid: UInt16, cluster: UInt32) -> GlyphInfo:
    var g=GlyphInfo(gid,cluster)
    g.codepoint=cluster+10;g.mask=cluster+20;g.feat_mask=UInt64(cluster)+30
    g.x_advance=Float32(cluster)+0.5;g.y_advance=Float32(cluster)+1.5
    g.x_offset=Float32(cluster)+2.5;g.y_offset=Float32(cluster)+3.5
    g.lig_id=UInt16(cluster);g.lig_comp=UInt8(cluster);g.lig_num_comps=UInt8(cluster+1)
    g.syllable=UInt8(cluster+2);g.indic_cat=UInt8(cluster+3);g.indic_pos=UInt8(cluster+4)
    g.allow_rtlm=True;g.substituted=False;g.hidden_ignorable=True
    g.attach_type=UInt8(cluster+5);g.gdef_class=UInt8(cluster+6);g.attach_chain=Int32(cluster)+7
    return g

def test_reverse_restore_preserves_complete_glyph_records() raises:
    var glyphs=List[GlyphInfo]()
    glyphs.append(make_glyph(11,100));glyphs.append(make_glyph(22,200))
    var order=aat_morx_begin_subtable_order(glyphs,0x40000000,False)
    assert_true(order.direction_eligible);assert_true(order.reversed)
    assert_equal(Int(glyphs[0].gid),22);assert_equal(Int(glyphs[0].cluster),200)
    assert_equal(Int(glyphs[0].codepoint),210);assert_equal(Int(glyphs[0].mask),220)
    assert_equal(Int(glyphs[0].feat_mask),230);assert_equal(glyphs[0].x_advance.to_bits(),Float32(200.5).to_bits())
    assert_equal(Int(glyphs[0].lig_id),200);assert_equal(Int(glyphs[0].attach_chain),207)
    aat_morx_restore_subtable_order(glyphs,order)
    assert_equal(Int(glyphs[0].gid),11);assert_equal(Int(glyphs[0].cluster),100)
    assert_equal(Int(glyphs[1].gid),22);assert_equal(Int(glyphs[1].cluster),200)

def test_vertical_only_coverage_skips_without_reversing() raises:
    var glyphs=List[GlyphInfo]()
    glyphs.append(make_glyph(11,100));glyphs.append(make_glyph(22,200))
    var order=aat_morx_begin_subtable_order(glyphs,0x80000000,False)
    assert_false(order.direction_eligible);assert_false(order.reversed)
    assert_equal(Int(glyphs[0].gid),11);assert_equal(Int(glyphs[1].gid),22)
    aat_morx_restore_subtable_order(glyphs,order)
    assert_equal(Int(glyphs[0].gid),11)

def test_all_directions_and_rtl_coverage_rules() raises:
    var glyphs=List[GlyphInfo]();glyphs.append(make_glyph(11,100));glyphs.append(make_glyph(22,200))
    var all_directions=aat_morx_begin_subtable_order(glyphs,0xA0000000,False)
    assert_true(all_directions.direction_eligible);assert_false(all_directions.reversed)
    var rtl=aat_morx_begin_subtable_order(glyphs,0,True)
    assert_true(rtl.direction_eligible);assert_true(rtl.reversed)
    assert_equal(Int(glyphs[0].gid),22)
    aat_morx_restore_subtable_order(glyphs,rtl)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
