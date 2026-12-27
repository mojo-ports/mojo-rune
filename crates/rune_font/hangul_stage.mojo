# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hangul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default feature stages and glyph masks for OpenType Hangul."""

comptime HANGUL_LJMO_MASK: UInt32 = 1 << 8
comptime HANGUL_VJMO_MASK: UInt32 = 1 << 9
comptime HANGUL_TJMO_MASK: UInt32 = 1 << 10
comptime HANGUL_CALT_MASK: UInt32 = 1 << 30


@fieldwise_init
struct HangulFeatureStage(Copyable, ImplicitlyCopyable):
    var stage: UInt8
    var mask: UInt32


def hangul_gsub_feature_stage(tag: String) -> Optional[HangulFeatureStage]:
    match tag:
        case "ccmp" | "locl":
            return HangulFeatureStage(0, 0)
        case "ljmo":
            return HangulFeatureStage(1, HANGUL_LJMO_MASK)
        case "vjmo":
            return HangulFeatureStage(1, HANGUL_VJMO_MASK)
        case "tjmo":
            return HangulFeatureStage(1, HANGUL_TJMO_MASK)
        case "rlig" | "rclt" | "liga" | "clig":
            return HangulFeatureStage(2, 0)
        case "calt":
            return HangulFeatureStage(2, HANGUL_CALT_MASK)
        case _:
            return Optional[HangulFeatureStage]()


def hangul_gpos_feature_stage(tag: String) -> Optional[HangulFeatureStage]:
    match tag:
        case "kern" | "mark" | "mkmk":
            return HangulFeatureStage(0, 0)
        case _:
            return Optional[HangulFeatureStage]()
