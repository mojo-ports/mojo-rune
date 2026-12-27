# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded layout of a morx chain's feature records and following subtables."""

@fieldwise_init
struct AatMorxChainLayout(Copyable, ImplicitlyCopyable):
    var feature_offset: UInt32
    var feature_length: UInt32
    var first_subtable_offset: UInt32


def aat_morx_chain_layout(chain_length: UInt32, feature_count: UInt32) -> Optional[AatMorxChainLayout]:
    if feature_count > 0xFFFFFFFF // 12:
        return Optional[AatMorxChainLayout]()
    var feature_length = feature_count * 12
    var first_subtable = UInt64(16) + UInt64(feature_length)
    if first_subtable > UInt64(chain_length):
        return Optional[AatMorxChainLayout]()
    return AatMorxChainLayout(16, feature_length, UInt32(first_subtable))
