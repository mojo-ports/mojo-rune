# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/khmer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default OpenType feature stages and glyph masks for Khmer."""

from rune_font.khmer_reorder import (
    KHMER_ABVF_MASK,
    KHMER_BLWF_MASK,
    KHMER_CFAR_MASK,
    KHMER_PREF_MASK,
    KHMER_PSTF_MASK,
)

# Clear syllable tags before this GSUB stage so lookups can cross their boundaries.
comptime KHMER_CLEAR_STAGE: UInt8 = 1


@fieldwise_init
struct KhmerFeatureStage(Copyable, ImplicitlyCopyable):
    var stage: UInt8
    var mask: UInt32


def khmer_gsub_feature_stage(tag: String) -> Optional[KhmerFeatureStage]:
    match tag:
        case "locl" | "ccmp":
            return KhmerFeatureStage(0, 0)
        case "pref":
            return KhmerFeatureStage(0, KHMER_PREF_MASK)
        case "blwf":
            return KhmerFeatureStage(0, KHMER_BLWF_MASK)
        case "abvf":
            return KhmerFeatureStage(0, KHMER_ABVF_MASK)
        case "pstf":
            return KhmerFeatureStage(0, KHMER_PSTF_MASK)
        case "cfar":
            return KhmerFeatureStage(0, KHMER_CFAR_MASK)
        case "pres" | "abvs" | "blws" | "psts" | "rlig" | "rclt" | "calt" | "clig":
            return KhmerFeatureStage(KHMER_CLEAR_STAGE, 0)
        case _:
            return Optional[KhmerFeatureStage]()


def khmer_gpos_feature_stage(tag: String) -> Optional[KhmerFeatureStage]:
    match tag:
        case "dist" | "abvm" | "blwm" | "kern" | "mark" | "mkmk":
            return KhmerFeatureStage(0, 0)
        case _:
            return Optional[KhmerFeatureStage]()
