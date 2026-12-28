from std.testing import assert_equal, TestSuite

from rune_font.indic_category import IndicScript, CONSONANT, HALANT, MATRA_PRE, RA
from rune_font.indic_layout import indic_script_for_tag, indic_initial_reorder
from rune_font.indic_stage import indic_gsub_feature_stage
from rune_font.otl import GlyphInfo


def test_indic_feature_stage_and_script_aliases() raises:
    var script = indic_script_for_tag("dev3")
    assert_equal(Bool(script), True)
    assert_equal(script.value() == IndicScript.Devanagari, True)
    var pref = indic_gsub_feature_stage("pref")
    assert_equal(Bool(pref), True)
    assert_equal(Int(pref.value().stage), 5)


def test_initial_reorder_places_prebase_matra_and_assigns_feature_masks() raises:
    var glyphs = List[GlyphInfo]()
    var base = GlyphInfo(51, 10)
    base.codepoint = 0x0915
    base.indic_cat = CONSONANT
    base.syllable = 1
    var halant = GlyphInfo(90, 11)
    halant.codepoint = 0x094D
    halant.indic_cat = HALANT
    halant.syllable = 1
    var matra = GlyphInfo(28, 12)
    matra.codepoint = 0x093F
    matra.indic_cat = MATRA_PRE
    matra.syllable = 1
    glyphs.append(base)
    glyphs.append(halant)
    glyphs.append(matra)
    indic_initial_reorder(glyphs, IndicScript.Devanagari, False)
    assert_equal(Int(glyphs[0].gid), 28)
    assert_equal(Int(glyphs[0].indic_pos), 2)
    assert_equal(Int(glyphs[1].gid), 51)
    assert_equal(Int(glyphs[1].indic_pos), 4)
    assert_equal(Int(glyphs[2].gid), 90)
    assert_equal(Int(glyphs[2].indic_pos), 5)
    assert_equal(glyphs[1].mask & (1 << 21), UInt32(1 << 21))


def test_reph_candidate_receives_rphf_mask() raises:
    var glyphs = List[GlyphInfo]()
    for item in [(UInt16(60), UInt32(0x0930), RA), (UInt16(61), UInt32(0x094D), HALANT), (UInt16(62), UInt32(0x0915), CONSONANT)]:
        var glyph = GlyphInfo(item[0], 0)
        glyph.codepoint = item[1]
        glyph.indic_cat = item[2]
        glyph.syllable = 1
        glyphs.append(glyph)
    indic_initial_reorder(glyphs, IndicScript.Devanagari, False)
    assert_equal(Int(glyphs[0].indic_pos), 1)
    assert_equal(glyphs[0].mask & (1 << 12), UInt32(1 << 12))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
