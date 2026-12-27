# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/tibetan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default GSUB and GPOS feature stages for OpenType Tibetan."""

# The default features apply without a per-glyph filter.
comptime TIBETAN_FEATURE_MASK: UInt32 = 0


def tibetan_gsub_feature_stage(tag: String) -> Optional[UInt8]:
    match tag:
        case "ccmp" | "locl":
            return UInt8(0)
        case "abvs" | "blws":
            return UInt8(1)
        case "rlig" | "rclt" | "calt" | "liga" | "clig":
            return UInt8(2)
        case _:
            return Optional[UInt8]()


def tibetan_gpos_feature_stage(tag: String) -> Optional[UInt8]:
    match tag:
        case "dist" | "abvm" | "blwm" | "kern" | "mark" | "mkmk":
            return UInt8(0)
        case _:
            return Optional[UInt8]()
