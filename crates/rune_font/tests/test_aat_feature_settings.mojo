"""Focused tests for FeatureSetting to AAT selector conversion."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.be import Tag
from rune_font.otl import FeatureSetting
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def feat_table(mut types: List[Int], mut flags: List[Int], version: Int = 0x00010000) -> List[UInt8]:
    var out = List[UInt8]()
    pu32(out, version); pu16(out, len(types)); pu16(out, 0); pu32(out, 0)
    for i in range(len(types)):
        pu16(out, types[i]); pu16(out, 0); pu32(out, 0); pu16(out, flags[i]); pu16(out, 0)
    return out^

def test_feature_settings_map_and_skip_unknown_tags() raises:
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), 1))
    features.append(FeatureSetting(Tag.new("liga"), 0))
    features.append(FeatureSetting(Tag.new("tnum"), 1))
    features.append(FeatureSetting(Tag.new("zzzz"), 1))
    features.append(FeatureSetting(Tag.new("ss20"), 0))
    features.append(FeatureSetting(Tag.new("ss21"), 1))
    var empty = List[UInt8]()
    var selectors = aat_feature_settings_to_aat_selectors(Span(features), Span(empty))
    assert_equal(len(selectors), 4)
    assert_equal(Int(selectors[0].feature_type), 1); assert_equal(Int(selectors[0].selector), 2)
    assert_equal(Int(selectors[1].selector), 3)
    assert_equal(Int(selectors[2].feature_type), 6); assert_true(selectors[2].is_exclusive)
    assert_equal(Int(selectors[3].feature_type), 35); assert_equal(Int(selectors[3].selector), 41)

def test_valid_feat_table_overrides_default_exclusivity() raises:
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), 1))
    features.append(FeatureSetting(Tag.new("tnum"), 1))
    features.append(FeatureSetting(Tag.new("smcp"), 1))
    var types = List[Int](); var flags = List[Int]()
    types.append(1); flags.append(0x8000)
    types.append(6); flags.append(0)
    types.append(37); flags.append(0x8000)
    var feat = feat_table(types, flags)
    var selectors = aat_feature_settings_to_aat_selectors(Span(features), Span(feat))
    assert_equal(len(selectors), 3)
    assert_true(selectors[0].is_exclusive)
    assert_equal(Int(selectors[1].feature_type), 6); assert_equal(Int(selectors[1].is_exclusive), 0)
    assert_true(selectors[2].is_exclusive)

def test_malformed_feat_uses_mapping_defaults_and_nonbinary_values_enable() raises:
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("tnum"), 0))
    features.append(FeatureSetting(Tag.new("frac"), 7))
    var types = List[Int](); var flags = List[Int]()
    var malformed = feat_table(types, flags, 0x00020000)
    var selectors = aat_feature_settings_to_aat_selectors(Span(features), Span(malformed))
    assert_equal(len(selectors), 2)
    assert_equal(Int(selectors[0].selector), 1); assert_true(selectors[0].is_exclusive)
    assert_equal(Int(selectors[1].selector), 2); assert_true(selectors[1].is_exclusive)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
