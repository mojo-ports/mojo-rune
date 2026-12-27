# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT glyph-class fetch and end-of-text classification."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


@fieldwise_init
struct AatNextClass(Copyable, ImplicitlyCopyable):
    var is_eot: Bool
    var class_id: UInt16


def _aat_class_of(table: Span[UInt8, _], n_classes: UInt32, gid: UInt16) -> UInt16:
    if gid == 0xFFFF:
        return 2
    if len(table) < 2:
        return 1
    var format_id = (UInt16(table[0]) << 8) | UInt16(table[1])
    var found = Optional[UInt16]()
    if format_id == 0:
        found = aat_lookup_format0_u16(table, gid)
    elif format_id == 2:
        found = aat_lookup_format2_u16(table, gid)
    elif format_id == 4:
        found = aat_lookup_format4_u16(table, gid)
    elif format_id == 6:
        found = aat_lookup_format6_u16(table, gid)
    elif format_id == 8:
        found = aat_lookup_format8_u16(table, gid)
    elif format_id == 10:
        found = aat_lookup_format10_u16(table, gid)
    if found and UInt32(found.value()) < n_classes:
        return found.value()
    return 1


def aat_next_class(
    class_table: Span[UInt8, _], n_classes: UInt32,
    glyph_ids: Span[UInt16, _], index: UInt32, emit_eot: Bool,
) -> Optional[AatNextClass]:
    if index >= UInt32(len(glyph_ids)):
        if emit_eot:
            return AatNextClass(True, 0)
        return Optional[AatNextClass]()
    return AatNextClass(False, _aat_class_of(class_table, n_classes, glyph_ids[Int(index)]))
