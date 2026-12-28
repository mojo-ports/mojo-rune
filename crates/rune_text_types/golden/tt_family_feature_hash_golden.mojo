# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_family_features import FamilyFeatures
from rune_text_types.tt_family_feature_hash import family_features_map_hash


def main():
    var empty: List[FamilyFeatures] = []
    print("empty", family_features_map_hash(Span(empty)))
    var alpha_features: List[Feature] = [
        Feature(ByteTag(107, 101, 114, 110), UInt16(1)),
        Feature(ByteTag(108, 105, 103, 97), UInt16(0)),
    ]
    var beta_features: List[Feature] = [
        Feature(ByteTag(115, 109, 99, 112), UInt16(3)),
    ]
    var entries: List[FamilyFeatures] = [
        FamilyFeatures("alpha", alpha_features^),
        FamilyFeatures("βeta", beta_features^),
    ]
    print("map", family_features_map_hash(Span(entries)))
    var singleton_features: List[Feature] = [Feature(ByteTag(107, 101, 114, 110), UInt16(1))]
    var singleton: List[FamilyFeatures] = [FamilyFeatures("alpha", singleton_features^)]
    print("singleton", family_features_map_hash(Span(singleton)))
