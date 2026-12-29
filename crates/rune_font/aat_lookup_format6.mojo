# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded lookup for AAT SFNT lookup format 6 (sorted glyph/value pairs)."""

def aat_lookup_format6_u16(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 12 or ((UInt16(data[0]) << 8) | UInt16(data[1])) != 6:
        return Optional[UInt16]()
    var unit = Int((UInt16(data[2]) << 8) | UInt16(data[3]))
    var declared = Int((UInt16(data[4]) << 8) | UInt16(data[5]))
    if unit < 4:
        return Optional[UInt16]()
    var available = (len(data) - 12) // unit
    var count = min(declared, available)
    var lo = 0
    var hi = count
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var base = 12 + mid * unit
        var key = (UInt16(data[base]) << 8) | UInt16(data[base + 1])
        if key < gid:
            lo = mid + 1
        elif key > gid:
            hi = mid
        else:
            return (UInt16(data[base + 2]) << 8) | UInt16(data[base + 3])
    return Optional[UInt16]()
