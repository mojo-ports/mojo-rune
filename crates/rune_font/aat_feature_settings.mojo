# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Convert global OpenType feature settings into ordered AAT morx selectors."""

from rune_font.otl import FeatureSetting
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_feature_override import aat_feature_selector_with_feat


def aat_feature_settings_to_aat_selectors(
    features: Span[FeatureSetting, _], feat_data: Span[UInt8, _],
) -> List[AatFeatureSelection]:
    """Map settings in order, skipping unknown tags and honoring valid feat exclusivity flags."""
    var out = List[AatFeatureSelection]()
    for feature in features:
        var mapped = aat_feature_selector_with_feat(
            feature.tag.to_string(), feature.value, feat_data,
        )
        if mapped:
            var selector = mapped.value()
            out.append(AatFeatureSelection(selector.feature_type, selector.selector, selector.is_exclusive))
    return out^
