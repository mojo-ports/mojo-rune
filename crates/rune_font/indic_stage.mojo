# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/indic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default feature stages and glyph masks for OpenType Indic scripts."""

comptime INDIC_FINAL_STAGE: UInt8 = 12
comptime INDIC_RPHF_MASK: UInt32 = 1 << 12
comptime INDIC_PREF_MASK: UInt32 = 1 << 13
comptime INDIC_BLWF_MASK: UInt32 = 1 << 14
comptime INDIC_ABVF_MASK: UInt32 = 1 << 15
comptime INDIC_HALF_MASK: UInt32 = 1 << 16
comptime INDIC_PSTF_MASK: UInt32 = 1 << 17
comptime INDIC_VATU_MASK: UInt32 = 1 << 18
comptime INDIC_CJCT_MASK: UInt32 = 1 << 19
comptime INDIC_RKRF_MASK: UInt32 = 1 << 20
comptime INDIC_NUKT_MASK: UInt32 = 1 << 21
comptime INDIC_AKHN_MASK: UInt32 = 1 << 22
comptime INDIC_PRES_MASK: UInt32 = 1 << 24
comptime INDIC_ABVS_MASK: UInt32 = 1 << 25
comptime INDIC_BLWS_MASK: UInt32 = 1 << 26
comptime INDIC_PSTS_MASK: UInt32 = 1 << 27
comptime INDIC_HALN_MASK: UInt32 = 1 << 28


@fieldwise_init
struct IndicFeatureStage(Copyable, ImplicitlyCopyable):
    var stage: UInt8
    var mask: UInt32


def indic_gsub_feature_stage(tag: String) -> Optional[IndicFeatureStage]:
    match tag:
        case "locl" | "ccmp":
            return IndicFeatureStage(0, 0)
        case "nukt":
            return IndicFeatureStage(1, INDIC_NUKT_MASK)
        case "akhn":
            return IndicFeatureStage(2, INDIC_AKHN_MASK)
        case "rphf":
            return IndicFeatureStage(3, INDIC_RPHF_MASK)
        case "rkrf":
            return IndicFeatureStage(4, INDIC_RKRF_MASK)
        case "pref":
            return IndicFeatureStage(5, INDIC_PREF_MASK)
        case "blwf":
            return IndicFeatureStage(6, INDIC_BLWF_MASK)
        case "abvf":
            return IndicFeatureStage(7, INDIC_ABVF_MASK)
        case "half":
            return IndicFeatureStage(8, INDIC_HALF_MASK)
        case "pstf":
            return IndicFeatureStage(9, INDIC_PSTF_MASK)
        case "vatu":
            return IndicFeatureStage(10, INDIC_VATU_MASK)
        case "cjct":
            return IndicFeatureStage(11, INDIC_CJCT_MASK)
        case "pres":
            return IndicFeatureStage(INDIC_FINAL_STAGE, INDIC_PRES_MASK)
        case "abvs":
            return IndicFeatureStage(INDIC_FINAL_STAGE, INDIC_ABVS_MASK)
        case "blws":
            return IndicFeatureStage(INDIC_FINAL_STAGE, INDIC_BLWS_MASK)
        case "psts":
            return IndicFeatureStage(INDIC_FINAL_STAGE, INDIC_PSTS_MASK)
        case "haln":
            return IndicFeatureStage(INDIC_FINAL_STAGE, INDIC_HALN_MASK)
        case "calt" | "clig" | "liga" | "rclt" | "rlig":
            return IndicFeatureStage(INDIC_FINAL_STAGE + UInt8(1), 0)
        case _:
            return Optional[IndicFeatureStage]()


def indic_gpos_feature_stage(tag: String) -> Optional[IndicFeatureStage]:
    match tag:
        case "dist" | "abvm" | "blwm" | "kern" | "mark" | "mkmk":
            return IndicFeatureStage(0, 0)
        case _:
            return Optional[IndicFeatureStage]()
