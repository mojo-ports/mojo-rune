# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve selectors and eligibility for every subtable in one morx chain."""

from rune_font.otl import FeatureSetting
from rune_font.aat_chain_flags import aat_resolve_chain_flags
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_subtable import aat_morx_chain_subtable
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible

comptime MORX_CHAIN_SELECTION_MAX_SUBTABLES = 256


@fieldwise_init
struct AatMorxSubtableSelection(Copyable, ImplicitlyCopyable):
    var subtable_type: UInt8
    var coverage: UInt32
    var flags: UInt32
    var eligible: Bool
    var reverse_glyphs: Bool


@fieldwise_init
struct AatMorxChainSelection:
    var active_flags: UInt32
    var subtables: List[AatMorxSubtableSelection]


def aat_morx_select_chain(
    chain: Span[UInt8, _], features: Span[FeatureSetting, _], feat_data: Span[UInt8, _],
    ranged_features: Bool, is_rtl: Bool,
) -> Optional[AatMorxChainSelection]:
    """Return a chain mask and per-subtable eligibility after feature selector conversion."""
    var header = parse_aat_morx_chain_header(chain, 0)
    if not header or header.value().subtable_count > MORX_CHAIN_SELECTION_MAX_SUBTABLES:
        return Optional[AatMorxChainSelection]()
    var ch = header.value()
    var feature_bytes = UInt64(ch.feature_count) * UInt64(12)
    var feature_end = UInt64(16) + feature_bytes
    if feature_end > UInt64(ch.chain_length) or feature_end > UInt64(len(chain)):
        return Optional[AatMorxChainSelection]()
    var entries = chain[16:Int(feature_end)]
    var selectors = aat_feature_settings_to_aat_selectors(features, feat_data)
    var active_flags = aat_resolve_chain_flags(ch.default_flags, Span(entries), Span(selectors))
    var subtables = List[AatMorxSubtableSelection]()
    for index in range(Int(ch.subtable_count)):
        var sub = aat_morx_chain_subtable(chain, UInt32(index))
        if not sub:
            return Optional[AatMorxChainSelection]()
        var direction = aat_morx_coverage(sub.value().coverage, is_rtl)
        var eligible = not direction.skip_for_direction and aat_morx_subtable_eligible(
            sub.value().coverage, sub.value().flags, active_flags, ranged_features,
        )
        subtables.append(AatMorxSubtableSelection(
            direction.subtable_type, sub.value().coverage, sub.value().flags,
            eligible, direction.reverse_glyphs,
        ))
    return AatMorxChainSelection(active_flags, subtables^)
