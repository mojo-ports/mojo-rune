# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenType-to-AAT selector mapping with feat-table exclusivity override."""

from rune_font.aat_feature import aat_feature_selector, AatFeatureSelector
from rune_font.aat_feat_table import feat_table_status, feat_is_exclusive


def aat_feature_selector_with_feat(
    tag: String, value: UInt32, feat_data: Span[UInt8, _],
) -> Optional[AatFeatureSelector]:
    var mapped=aat_feature_selector(tag,value)
    if not mapped:
        return Optional[AatFeatureSelector]()
    var selector=mapped.value()
    if feat_table_status(feat_data)==0:
        selector.is_exclusive=feat_is_exclusive(feat_data,selector.feature_type)
    return selector
