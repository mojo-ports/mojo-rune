# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_family_features import FamilyFeatures
from rune_text_types.tt_family_feature_hash import family_features_map_hash


def test_empty_family_feature_map_keeps_zero_key() raises:
    var empty: List[FamilyFeatures] = []
    assert_equal(family_features_map_hash(Span(empty)), UInt64(0))


def test_hash_distinguishes_families_and_feature_values() raises:
    var a_features: List[Feature] = [Feature(ByteTag(107, 101, 114, 110), UInt16(1))]
    var b_features: List[Feature] = [Feature(ByteTag(107, 101, 114, 110), UInt16(0))]
    var a: List[FamilyFeatures] = [FamilyFeatures("alpha", a_features^)]
    var b: List[FamilyFeatures] = [FamilyFeatures("alpha", b_features^)]
    var c_features: List[Feature] = [Feature(ByteTag(107, 101, 114, 110), UInt16(1))]
    var c: List[FamilyFeatures] = [FamilyFeatures("beta", c_features^)]
    assert_equal(family_features_map_hash(Span(a)), family_features_map_hash(Span(a)))
    assert_true(family_features_map_hash(Span(a)) != family_features_map_hash(Span(b)))
    assert_true(family_features_map_hash(Span(a)) != family_features_map_hash(Span(c)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
