# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenType feature overrides mapped to Apple AAT selector pairs."""

@fieldwise_init
struct AatFeatureSelector(Copyable, ImplicitlyCopyable):
    var feature_type: UInt16
    var selector: UInt16
    var is_exclusive: Bool


def aat_feature_selector(tag: String, value: UInt32) -> Optional[AatFeatureSelector]:
    if tag.byte_length() != 4:
        return Optional[AatFeatureSelector]()
    var b = tag.as_bytes()
    if b[0] == UInt8(ord('s')) and b[1] == UInt8(ord('s')) and b[2] >= UInt8(ord('0')) and b[2] <= UInt8(ord('9')) and b[3] >= UInt8(ord('0')) and b[3] <= UInt8(ord('9')):
        var n = UInt16((b[2] - UInt8(ord('0'))) * 10 + b[3] - UInt8(ord('0')))
        if n >= 1 and n <= 20:
            return AatFeatureSelector(35, n * 2 + UInt16(1 if value == 0 else 0), False)
    var ft: UInt16
    var on: UInt16
    var off: UInt16
    var exclusive = False
    match tag:
        case "rlig": ft = 1; on = 0; off = 1
        case "liga": ft = 1; on = 2; off = 3
        case "dlig": ft = 1; on = 4; off = 5
        case "clig": ft = 1; on = 18; off = 19
        case "hlig": ft = 1; on = 20; off = 21
        case "tnum": ft = 6; on = 0; off = 1; exclusive = True
        case "pnum": ft = 6; on = 1; off = 0; exclusive = True
        case "sups": ft = 10; on = 1; off = 0; exclusive = True
        case "subs": ft = 10; on = 2; off = 0; exclusive = True
        case "ordn": ft = 10; on = 3; off = 0; exclusive = True
        case "afrc": ft = 11; on = 1; off = 0; exclusive = True
        case "frac": ft = 11; on = 2; off = 0; exclusive = True
        case "zero": ft = 14; on = 4; off = 5
        case "trad": ft = 20; on = 0; off = 1; exclusive = True
        case "smpl": ft = 20; on = 1; off = 0; exclusive = True
        case "jp78": ft = 20; on = 2; off = 0; exclusive = True
        case "jp83": ft = 20; on = 3; off = 0; exclusive = True
        case "jp90": ft = 20; on = 4; off = 0; exclusive = True
        case "jp04": ft = 20; on = 11; off = 0; exclusive = True
        case "hojo": ft = 20; on = 12; off = 0; exclusive = True
        case "nlck": ft = 20; on = 13; off = 0; exclusive = True
        case "onum": ft = 21; on = 0; off = 1; exclusive = True
        case "lnum": ft = 21; on = 1; off = 0; exclusive = True
        case "pwid": ft = 22; on = 0; off = 1; exclusive = True
        case "fwid": ft = 22; on = 1; off = 0; exclusive = True
        case "hwid": ft = 22; on = 2; off = 0; exclusive = True
        case "twid": ft = 22; on = 3; off = 0; exclusive = True
        case "qwid": ft = 22; on = 4; off = 0; exclusive = True
        case "ruby": ft = 28; on = 2; off = 3
        case "ital": ft = 32; on = 2; off = 3
        case "calt": ft = 36; on = 0; off = 1
        case "swsh" | "cswh": ft = 36; on = 2; off = 3
        case "smcp": ft = 37; on = 1; off = 0; exclusive = True
        case "c2sc": ft = 38; on = 1; off = 0; exclusive = True
        case _: return Optional[AatFeatureSelector]()
    return AatFeatureSelector(ft, on if value != 0 else off, exclusive)
