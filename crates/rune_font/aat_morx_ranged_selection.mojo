# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve one morx chain's feature masks and subtable choices for a glyph cluster."""

from rune_font.otl import FeatureSetting
from rune_font.shape_ranged import Feature
from rune_font.aat_chain_flags import aat_resolve_chain_flags
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors
from rune_font.aat_morx_chain_header import parse_aat_morx_chain_header
from rune_font.aat_morx_chain_selection import AatMorxSubtableSelection, aat_morx_select_chain


@fieldwise_init
struct AatMorxClusterSelection:
    var cluster: UInt32
    var active_flags: UInt32
    var subtables: List[AatMorxSubtableSelection]


def aat_morx_select_chain_for_cluster(
    chain: Span[UInt8, _], features: Span[Feature, _], feat_data: Span[UInt8, _],
    cluster: UInt32, is_rtl: Bool,
) -> Optional[AatMorxClusterSelection]:
    """Replay all matching global/ranged OpenType features and compute cluster subtable masks."""
    var empty_settings = List[FeatureSetting]()
    var structure = aat_morx_select_chain(chain, Span(empty_settings), feat_data, True, is_rtl)
    if not structure:
        return Optional[AatMorxClusterSelection]()
    var header = parse_aat_morx_chain_header(chain, 0)
    if not header:
        return Optional[AatMorxClusterSelection]()
    var ch = header.value()
    var feature_end = UInt64(16) + UInt64(ch.feature_count) * UInt64(12)
    if feature_end > UInt64(ch.chain_length) or feature_end > UInt64(len(chain)):
        return Optional[AatMorxClusterSelection]()
    var entries = chain[16:Int(feature_end)]
    var active_flags = ch.default_flags
    for feature in features:
        if not feature.contains_cluster(Int(cluster)):
            continue
        var one = List[FeatureSetting]()
        one.append(FeatureSetting(feature.tag, feature.value))
        var selectors = aat_feature_settings_to_aat_selectors(Span(one), feat_data)
        if len(selectors) != 0:
            active_flags = aat_resolve_chain_flags(active_flags, Span(entries), Span(selectors))
    var subtables = List[AatMorxSubtableSelection]()
    for sub in structure.value().subtables:
        var eligible = sub.eligible and (sub.flags & active_flags) != 0
        subtables.append(AatMorxSubtableSelection(
            sub.subtable_type, sub.coverage, sub.flags, eligible, sub.reverse_glyphs,
        ))
    return AatMorxClusterSelection(cluster, active_flags, subtables^)
