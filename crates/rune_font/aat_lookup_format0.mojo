# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded lookup for AAT SFNT lookup format 0 (flat u16 glyph array)."""

def aat_lookup_format0_u16(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 2 or ((UInt16(data[0]) << 8) | UInt16(data[1])) != 0:
        return Optional[UInt16]()
    var offset = 2 + Int(gid) * 2
    if offset + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
