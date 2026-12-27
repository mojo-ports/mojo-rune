# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/myanmar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default feature stages for modern mym2 and legacy mymr shaping."""

comptime MYANMAR_REORDER_STAGE: UInt8 = 1
comptime MYANMAR_CLEAR_STAGE: UInt8 = 5
# The default features in both scripts carry no per-glyph filter.
comptime MYANMAR_FEATURE_MASK: UInt32 = 0


def myanmar_gsub_feature_stage(tag: String, is_v2: Bool) -> Optional[UInt8]:
    match tag:
        case "locl" | "ccmp":
            return UInt8(0)
        case "rlig" | "rclt" | "calt" | "liga" | "clig":
            return MYANMAR_CLEAR_STAGE + UInt8(1) if is_v2 else UInt8(1)
        case _:
            pass

    if not is_v2:
        return Optional[UInt8]()
    match tag:
        case "rphf":
            return MYANMAR_REORDER_STAGE
        case "pref":
            return MYANMAR_REORDER_STAGE + UInt8(1)
        case "blwf":
            return MYANMAR_REORDER_STAGE + UInt8(2)
        case "pstf":
            return MYANMAR_REORDER_STAGE + UInt8(3)
        case "pres" | "abvs" | "blws" | "psts":
            return MYANMAR_CLEAR_STAGE
        case _:
            return Optional[UInt8]()


def myanmar_gpos_feature_stage(tag: String, is_v2: Bool) -> Optional[UInt8]:
    match tag:
        case "kern" | "mark" | "mkmk":
            return UInt8(0)
        case "dist" | "abvm" | "blwm":
            if is_v2:
                return UInt8(0)
        case _:
            pass
    return Optional[UInt8]()
