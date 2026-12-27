# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hebrew.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default OpenType feature stages for Hebrew."""

# The default features apply without a per-glyph filter.
comptime HEBREW_FEATURE_MASK: UInt32 = 0


def hebrew_gsub_feature_stage(tag: String, is_rtl: Bool) -> Optional[UInt8]:
    match tag:
        case "ccmp" | "locl":
            return UInt8(0)
        case "rtla" | "rtlm":
            if is_rtl:
                return UInt8(0)
        case "rlig" | "rclt" | "calt" | "liga" | "clig":
            return UInt8(1)
        case _:
            pass
    return Optional[UInt8]()


def hebrew_gpos_feature_stage(tag: String) -> Optional[UInt8]:
    match tag:
        case "kern" | "mark" | "mkmk":
            return UInt8(0)
        case _:
            return Optional[UInt8]()
