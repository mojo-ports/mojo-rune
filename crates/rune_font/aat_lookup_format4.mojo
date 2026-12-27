# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded lookup for AAT SFNT lookup format 4 (segment arrays)."""

def aat_lookup_format4_u16(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 12 or ((UInt16(data[0]) << 8) | UInt16(data[1])) != 4:
        return Optional[UInt16]()
    var unit = Int((UInt16(data[2]) << 8) | UInt16(data[3]))
    var declared = Int((UInt16(data[4]) << 8) | UInt16(data[5]))
    if unit < 6:
        return Optional[UInt16]()
    var count = min(declared, (len(data) - 12) // unit)
    var lo = 0
    var hi = count
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var base = 12 + mid * unit
        var last = (UInt16(data[base]) << 8) | UInt16(data[base + 1])
        if last < gid:
            lo = mid + 1
        else:
            hi = mid
    if lo >= count:
        return Optional[UInt16]()
    var base = 12 + lo * unit
    var last = (UInt16(data[base]) << 8) | UInt16(data[base + 1])
    var first = (UInt16(data[base + 2]) << 8) | UInt16(data[base + 3])
    if gid < first or gid > last:
        return Optional[UInt16]()
    var array_offset = Int((UInt16(data[base + 4]) << 8) | UInt16(data[base + 5]))
    var value_offset = array_offset + (Int(gid - first) * 2)
    if value_offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[value_offset]) << 8) | UInt16(data[value_offset + 1])
