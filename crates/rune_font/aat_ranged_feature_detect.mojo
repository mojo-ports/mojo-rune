# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detect non-global OpenType feature overrides with an AAT selector mapping."""

from rune_font.aat_feature import aat_feature_selector


def aat_has_ranged_feature(tags: List[String], is_global: List[Bool]) -> Bool:
    var count=min(len(tags),len(is_global))
    for index in range(count):
        if not is_global[index] and aat_feature_selector(tags[index],1):
            return True
    return False
