# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Group adjacent glyph slots with equal ranged morx chain decisions."""

from rune_font.shape_ranged import Feature
from rune_font.aat_morx_chain_selection import AatMorxSubtableSelection
from rune_font.aat_morx_ranged_selection import aat_morx_select_chain_for_cluster


@fieldwise_init
struct AatMorxClusterRange:
    """One half-open glyph-index range sharing a cluster's morx decisions."""
    var glyph_start: UInt32
    var glyph_end: UInt32
    var first_cluster: UInt32
    var last_cluster: UInt32
    var active_flags: UInt32
    var subtables: List[AatMorxSubtableSelection]


@fieldwise_init
struct AatMorxClusterPlan:
    var groups: List[AatMorxClusterRange]


def _same_morx_decision(
    group: AatMorxClusterRange, active_flags: UInt32,
    subtables: List[AatMorxSubtableSelection],
) -> Bool:
    if group.active_flags != active_flags or len(group.subtables) != len(subtables):
        return False
    for i in range(len(subtables)):
        var left = group.subtables[i]
        var right = subtables[i]
        if (
            left.subtable_type != right.subtable_type
            or left.coverage != right.coverage
            or left.flags != right.flags
            or left.eligible != right.eligible
            or left.reverse_glyphs != right.reverse_glyphs
        ):
            return False
    return True


def aat_morx_plan_clusters(
    chain: Span[UInt8, _], features: Span[Feature, _], feat_data: Span[UInt8, _],
    clusters: Span[UInt32, _], is_rtl: Bool,
) -> Optional[AatMorxClusterPlan]:
    """Group adjacent glyph slots whose per-cluster active flags and gates match."""
    var groups = List[AatMorxClusterRange]()
    for index in range(len(clusters)):
        var cluster = clusters[index]
        var selection = aat_morx_select_chain_for_cluster(
            chain, features, feat_data, cluster, is_rtl,
        )
        if not selection:
            return Optional[AatMorxClusterPlan]()
        var active_flags = selection.value().active_flags
        var subtables = selection.value().subtables.copy()
        if len(groups) != 0 and _same_morx_decision(
            groups[len(groups) - 1], active_flags, subtables,
        ):
            groups[len(groups) - 1].glyph_end = UInt32(index + 1)
            groups[len(groups) - 1].last_cluster = cluster
        else:
            var copied = List[AatMorxSubtableSelection]()
            for subtable in subtables:
                copied.append(subtable)
            groups.append(AatMorxClusterRange(
                UInt32(index), UInt32(index + 1), cluster, cluster, active_flags, copied^
            ))
    return AatMorxClusterPlan(groups^)
