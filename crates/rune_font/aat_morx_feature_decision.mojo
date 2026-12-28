# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve one morx chain's AAT feature masks and a subtable's eligibility."""

from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_chain_flags import AatFeatureSelection, aat_resolve_chain_flags
from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.aat_morx_subtable_eligible import aat_morx_subtable_eligible


@fieldwise_init
struct AatMorxFeatureDecision(Copyable, ImplicitlyCopyable):
    var active_flags: UInt32
    var subtable_eligible: Bool
    var reverse_glyphs: Bool


def aat_morx_chain_feature_decision(
    chain: Span[UInt8, _], selectors: Span[AatFeatureSelection, _],
    coverage: UInt32, subtable_flags: UInt32, ranged_features: Bool, is_rtl: Bool,
) -> Optional[AatMorxFeatureDecision]:
    """Resolve a chain's feature records against selectors, then gate one subtable."""
    var header = parse_aat_morx_chain_header(chain, 0)
    if not header:
        return Optional[AatMorxFeatureDecision]()
    var ch = header.value()
    var feature_bytes = UInt64(ch.feature_count) * UInt64(12)
    var feature_end = UInt64(16) + feature_bytes
    if feature_end > UInt64(ch.chain_length) or feature_end > UInt64(len(chain)):
        return Optional[AatMorxFeatureDecision]()
    var entries = chain[16:Int(feature_end)]
    var active_flags = aat_resolve_chain_flags(ch.default_flags, Span(entries), selectors)
    var direction = aat_morx_coverage(coverage, is_rtl)
    var eligible = not direction.skip_for_direction and aat_morx_subtable_eligible(
        coverage, subtable_flags, active_flags, ranged_features,
    )
    return AatMorxFeatureDecision(active_flags, eligible, direction.reverse_glyphs)
