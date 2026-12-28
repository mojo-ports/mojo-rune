"""Focused tests for whole-chain morx feature and subtable decisions."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.otl import FeatureSetting
from rune_font.aat_morx_chain_selection import aat_morx_select_chain

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def make_chain() -> List[UInt8]:
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 52); pu32(chain, 1); pu32(chain, 2)
    pu16(chain, 1); pu16(chain, 2); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    pu32(chain, 12); pu32(chain, 1); pu32(chain, 2)
    pu32(chain, 12); pu32(chain, 0x40000002); pu32(chain, 4)
    return chain^

def test_feature_settings_select_subtables_per_chain() raises:
    var chain = make_chain()
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), 1))
    var empty_feat = List[UInt8]()
    var result = aat_morx_select_chain(Span(chain), Span(features), Span(empty_feat), False, False)
    assert_true(result)
    assert_equal(Int(result.value().active_flags), 3)
    assert_equal(len(result.value().subtables), 2)
    assert_true(result.value().subtables[0].eligible)
    assert_false(result.value().subtables[1].eligible)
    assert_equal(Int(result.value().subtables[1].subtable_type), 2)
    assert_true(result.value().subtables[1].reverse_glyphs)

def test_feat_exclusivity_override_changes_chain_mask() raises:
    var chain = List[UInt8]()
    pu32(chain, 0xFF); pu32(chain, 52); pu32(chain, 2); pu32(chain, 1)
    pu16(chain, 6); pu16(chain, 0); pu32(chain, 4); pu32(chain, 0xFFFFFFFB)
    pu16(chain, 6); pu16(chain, 1); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    pu32(chain, 12); pu32(chain, 6); pu32(chain, 4)
    var features = List[FeatureSetting](); features.append(FeatureSetting(Tag.new("tnum"), 1))
    var feat = List[UInt8]()
    pu32(feat, 0x00010000); pu16(feat, 1); pu16(feat, 0); pu32(feat, 0)
    pu16(feat, 6); pu16(feat, 0); pu32(feat, 0); pu16(feat, 0); pu16(feat, 0)
    var result = aat_morx_select_chain(Span(chain), Span(features), Span(feat), False, False)
    assert_true(result)
    assert_equal(Int(result.value().active_flags), 255)
    assert_true(result.value().subtables[0].eligible)

def test_malformed_subtable_boundary_rejected() raises:
    var chain = make_chain()
    chain[40] = 0; chain[41] = 0; chain[42] = 0; chain[43] = 8
    var features = List[FeatureSetting]()
    var feat = List[UInt8]()
    var result = aat_morx_select_chain(Span(chain), Span(features), Span(feat), False, False)
    assert_false(result)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
