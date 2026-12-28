# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parse a complete ankr v0 table and resolve an anchor via generic lookup."""

from rune_font.aat_ankr import aat_ankr_status
from rune_font.aat_ankr_generic_anchor import aat_ankr_generic_anchor


def _ankr_table_u32(data: Span[UInt8, _], off: Int) -> Optional[UInt32]:
    if off < 0 or off + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def aat_ankr_generic_table_anchor(data: Span[UInt8, _], gid: UInt16, point_index: UInt16) -> Optional[Tuple[Int16, Int16]]:
    if aat_ankr_status(data) != 0:
        return Optional[Tuple[Int16, Int16]]()
    var lookup_off = _ankr_table_u32(data, 4)
    var glyph_off = _ankr_table_u32(data, 8)
    if not lookup_off or not glyph_off:
        return Optional[Tuple[Int16, Int16]]()
    var lookup = List[UInt8]()
    var glyph_data = List[UInt8]()
    for i in range(Int(lookup_off.value()), len(data)):
        lookup.append(data[i])
    for i in range(Int(glyph_off.value()), len(data)):
        glyph_data.append(data[i])
    return aat_ankr_generic_anchor(Span(lookup), Span(glyph_data), gid, point_index)
