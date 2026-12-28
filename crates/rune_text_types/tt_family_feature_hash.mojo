# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic cache hash for normalized family feature maps."""
from rune_text_types.tt_family_features import FamilyFeatures
from rune_text_types.tt_run_hash import KeyHasher


def family_features_map_hash(map: Span[FamilyFeatures, _]) -> UInt64:
    """Hashes a normalized map in family-key order; empty maps hash to zero."""
    if len(map) == 0:
        return UInt64(0)
    var hasher = KeyHasher()
    hasher.write_u64(UInt64(0x6661_6D66_6561_7401))
    for family_index in range(len(map)):
        var name = map[family_index].family.as_bytes()
        hasher.write(name)
        # Rust's Hash implementation for str writes a 0xff terminator.
        hasher.write_u64(UInt64(0xFF))
        hasher.write_u64(UInt64(len(map[family_index].features)))
        for feature_index in range(len(map[family_index].features)):
            hasher.write_u64(UInt64(4))
            var tag_bytes = List[UInt8]()
            for i in range(4):
                tag_bytes.append(map[family_index].features[feature_index].tag[i])
            hasher.write(Span(tag_bytes))
            hasher.write_u64(UInt64(map[family_index].features[feature_index].value))
    var result = hasher.finish()
    return UInt64(1) if result == 0 else result
