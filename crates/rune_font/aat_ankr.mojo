# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded AAT anchor format-0 glyph lookup."""

def _ankr_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    if offset < 0 or offset + 2 > len(data):
        return 0
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _ankr_i16(data: Span[UInt8, _], offset: Int) -> Int16:
    return Int16(_ankr_u16(data, offset))


def _ankr_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    if offset < 0 or offset + 4 > len(data):
        return 0
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_ankr_status(data: Span[UInt8, _]) -> UInt8:
    """0 for a parseable v0 header, 1 for malformed input, 2 for unsupported format."""
    if len(data) < 12:
        return 1
    if _ankr_u16(data, 0) != 0:
        return 2
    if Int(_ankr_u32(data, 4)) > len(data) or Int(_ankr_u32(data, 8)) > len(data):
        return 1
    return 0


def aat_ankr_anchor(data: Span[UInt8, _], gid: UInt16, point_index: UInt16) -> Optional[Tuple[Int16, Int16]]:
    if aat_ankr_status(data) != 0:
        return Optional[Tuple[Int16, Int16]]()
    var lookup_base = Int(_ankr_u32(data, 4))
    var glyph_base = Int(_ankr_u32(data, 8))
    # This bounded helper implements the common AAT lookup format 0 (flat u16 array).
    if lookup_base + 2 > len(data) or _ankr_u16(data, lookup_base) != 0:
        return Optional[Tuple[Int16, Int16]]()
    var offset_at = lookup_base + 2 + Int(gid) * 2
    if offset_at + 2 > len(data):
        return Optional[Tuple[Int16, Int16]]()
    var entry = glyph_base + Int(_ankr_u16(data, offset_at))
    if entry + 4 > len(data):
        return Optional[Tuple[Int16, Int16]]()
    var count = _ankr_u32(data, entry)
    if UInt32(point_index) >= count:
        return Optional[Tuple[Int16, Int16]]()
    var at = entry + 4 + Int(point_index) * 4
    if at + 4 > len(data):
        return Optional[Tuple[Int16, Int16]]()
    return Tuple(_ankr_i16(data, at), _ankr_i16(data, at + 2))
