# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded lookup for AAT SFNT lookup format 8 (trimmed u16 glyph array)."""

def aat_lookup_format8_u16(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 6 or ((UInt16(data[0]) << 8) | UInt16(data[1])) != 8:
        return Optional[UInt16]()
    var first = (UInt16(data[2]) << 8) | UInt16(data[3])
    var count = (UInt16(data[4]) << 8) | UInt16(data[5])
    if gid < first:
        return Optional[UInt16]()
    var index = Int(gid - first)
    if index >= Int(count):
        return Optional[UInt16]()
    var offset = 6 + index * 2
    if offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
