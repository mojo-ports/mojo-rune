# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/arabic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default feature stages for OpenType Arabic and Syriac."""

@fieldwise_init
struct ArabicFeatureStage(Copyable, ImplicitlyCopyable):
    var stage: UInt8
    var mask: UInt32


def arabic_gsub_feature_stage(
    tag: String, syriac: Bool, is_rtl: Bool
) -> Optional[ArabicFeatureStage]:
    match tag:
        case "stch":
            return ArabicFeatureStage(0, 0)
        case "ccmp" | "locl":
            return ArabicFeatureStage(1, 0)
        case "rtla" | "rtlm":
            if is_rtl:
                return ArabicFeatureStage(1, 0)
        case "isol":
            return ArabicFeatureStage(2, 1 << 0)
        case "fina":
            return ArabicFeatureStage(3, 1 << 1)
        case "fin2":
            if syriac:
                return ArabicFeatureStage(4, 1 << 2)
        case "fin3":
            if syriac:
                return ArabicFeatureStage(5, 1 << 3)
        case "medi":
            return ArabicFeatureStage(6, 1 << 4)
        case "med2":
            if syriac:
                return ArabicFeatureStage(7, 1 << 5)
        case "init":
            return ArabicFeatureStage(8, 1 << 6)
        case "rlig":
            return ArabicFeatureStage(9, 0)
        case "rclt" | "calt":
            return ArabicFeatureStage(10, 0)
        case "liga" | "clig":
            return ArabicFeatureStage(11, 0)
        case "mset":
            return ArabicFeatureStage(12, 0)
        case _:
            pass
    return Optional[ArabicFeatureStage]()


def arabic_gpos_feature_stage(tag: String) -> Optional[ArabicFeatureStage]:
    match tag:
        case "curs" | "kern" | "mark" | "mkmk":
            return ArabicFeatureStage(0, 0)
        case _:
            return Optional[ArabicFeatureStage]()
