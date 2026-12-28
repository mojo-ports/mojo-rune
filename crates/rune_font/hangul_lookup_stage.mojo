# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hangul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Apply default Hangul feature stage and glyph-mask decisions to lookup records."""

from rune_font.hangul_stage import hangul_gpos_feature_stage, hangul_gsub_feature_stage
from rune_font.otl import LookupEntry


def hangul_gsub_lookup_entry(tag: String, entry: LookupEntry) -> Optional[LookupEntry]:
    var decision = hangul_gsub_feature_stage(tag)
    if not decision:
        return None
    var result = entry
    result.stage = decision.value().stage
    result.mask = decision.value().mask
    return Optional[LookupEntry](result)


def hangul_gpos_lookup_entry(tag: String, entry: LookupEntry) -> Optional[LookupEntry]:
    var decision = hangul_gpos_feature_stage(tag)
    if not decision:
        return None
    var result = entry
    result.stage = decision.value().stage
    result.mask = decision.value().mask
    return Optional[LookupEntry](result)
