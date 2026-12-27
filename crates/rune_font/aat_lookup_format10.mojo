# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded lookup for AAT SFNT format 10 trimmed arrays."""

def aat_lookup_format10_u16(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 8 or ((UInt16(data[0]) << 8) | UInt16(data[1])) != 10:
        return Optional[UInt16]()
    var unit = Int((UInt16(data[2]) << 8) | UInt16(data[3]))
    if unit != 1 and unit != 2 and unit != 4:
        return Optional[UInt16]()
    var first = (UInt16(data[4]) << 8) | UInt16(data[5])
    var count = (UInt16(data[6]) << 8) | UInt16(data[7])
    if gid < first:
        return Optional[UInt16]()
    var index = Int(gid - first)
    if index >= Int(count):
        return Optional[UInt16]()
    var offset = 8 + index * unit
    if offset + unit > len(data):
        return Optional[UInt16]()
    var value: UInt32 = 0
    for byte_index in range(unit):
        value = (value << 8) | UInt32(data[offset + byte_index])
    return UInt16(value & 0xFFFF)
