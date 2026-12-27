# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT feature-selector application to morx chain flags."""

@fieldwise_init
struct AatFeatureSelection(Copyable, ImplicitlyCopyable):
    var feature_type: UInt16
    var selector: UInt16
    var is_exclusive: Bool


def _chain_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _chain_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_resolve_chain_flags(
    default_flags: UInt32, feat_entries: Span[UInt8, _],
    selectors: Span[AatFeatureSelection, _],
) -> UInt32:
    if len(selectors) == 0:
        return default_flags
    var flags = default_flags
    var count = len(feat_entries) // 12
    for selector in selectors:
        if selector.is_exclusive:
            for index in range(count):
                var base = index * 12
                if _chain_u16(feat_entries, base) == selector.feature_type:
                    flags = flags & _chain_u32(feat_entries, base + 8)
        for index in range(count):
            var base = index * 12
            var feature_type = _chain_u16(feat_entries, base)
            var setting = _chain_u16(feat_entries, base + 2)
            if feature_type == 0 and setting == 1:
                break
            if feature_type == selector.feature_type and setting == selector.selector:
                flags = (flags & _chain_u32(feat_entries, base + 8)) | _chain_u32(feat_entries, base + 4)
    return flags
