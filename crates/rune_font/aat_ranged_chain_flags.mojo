# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-cluster AAT chain-flag resolution for ordered ranged selectors."""

from rune_font.aat_chain_flags import AatFeatureSelection, aat_resolve_chain_flags


@fieldwise_init
struct AatRangedSelection(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var end: UInt32
    var selection: AatFeatureSelection


def aat_resolve_ranged_chain_flags(
    default_flags: UInt32, feat_entries: Span[UInt8, _],
    selections: Span[AatRangedSelection, _], cluster: UInt32,
) -> UInt32:
    var flags=default_flags
    var one=List[AatFeatureSelection]()
    for item in selections:
        if item.start <= cluster and cluster < item.end:
            one.clear()
            one.append(item.selection)
            flags=aat_resolve_chain_flags(flags,feat_entries,Span(one))
    return flags
