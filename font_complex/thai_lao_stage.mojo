# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/thai_lao.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default feature stages for OpenType Thai and Lao."""

# The default features apply without a per-glyph filter.
comptime THAI_LAO_FEATURE_MASK: UInt32 = 0


def thai_lao_gsub_feature_stage(tag: String) -> Optional[UInt8]:
    match tag:
        case "ccmp" | "locl":
            return UInt8(0)
        case "rlig" | "rclt" | "calt" | "liga" | "clig":
            return UInt8(1)
        case _:
            return Optional[UInt8]()


def thai_lao_gpos_feature_stage(tag: String) -> Optional[UInt8]:
    match tag:
        case "kern" | "mark" | "mkmk":
            return UInt8(0)
        case _:
            return Optional[UInt8]()
