# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Look up an ankr glyph anchor through any supported AAT lookup format."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


def _ankr_generic_lookup(data: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(data) < 2:
        return Optional[UInt16]()
    var fmt = (UInt16(data[0]) << 8) | UInt16(data[1])
    if fmt == 0:
        return aat_lookup_format0_u16(data, gid)
    elif fmt == 2:
        return aat_lookup_format2_u16(data, gid)
    elif fmt == 4:
        return aat_lookup_format4_u16(data, gid)
    elif fmt == 6:
        return aat_lookup_format6_u16(data, gid)
    elif fmt == 8:
        return aat_lookup_format8_u16(data, gid)
    elif fmt == 10:
        return aat_lookup_format10_u16(data, gid)
    return Optional[UInt16]()


def _ankr_generic_i16(data: Span[UInt8, _], offset: Int) -> Optional[Int16]:
    if offset < 0 or offset + 2 > len(data):
        return Optional[Int16]()
    return Int16((UInt16(data[offset]) << 8) | UInt16(data[offset + 1]))


def _ankr_generic_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_ankr_generic_anchor(lookup: Span[UInt8, _], glyph_data: Span[UInt8, _], gid: UInt16, point_index: UInt16) -> Optional[Tuple[Int16, Int16]]:
    var offset = _ankr_generic_lookup(lookup, gid)
    if not offset or Int(offset.value()) > len(glyph_data):
        return Optional[Tuple[Int16, Int16]]()
    var entry = glyph_data[Int(offset.value()):]
    var count = _ankr_generic_u32(entry, 0)
    if not count or UInt32(point_index) >= count.value():
        return Optional[Tuple[Int16, Int16]]()
    var base = 4 + Int(point_index) * 4
    var x = _ankr_generic_i16(entry, base)
    var y = _ankr_generic_i16(entry, base + 2)
    if not x or not y:
        return Optional[Tuple[Int16, Int16]]()
    return Tuple(x.value(), y.value())
