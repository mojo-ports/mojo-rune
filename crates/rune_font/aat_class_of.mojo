# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT glyph-to-class mapping with deleted and out-of-bounds sentinel classes."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


def aat_class_of(class_table: Span[UInt8, _], n_classes: UInt32, gid: UInt16) -> UInt16:
    if gid == 0xFFFF:
        return 2
    if len(class_table) < 2:
        return 1
    var fmt = (UInt16(class_table[0]) << 8) | UInt16(class_table[1])
    var found = Optional[UInt16]()
    if fmt == 0:
        found = aat_lookup_format0_u16(class_table, gid)
    elif fmt == 2:
        found = aat_lookup_format2_u16(class_table, gid)
    elif fmt == 4:
        found = aat_lookup_format4_u16(class_table, gid)
    elif fmt == 6:
        found = aat_lookup_format6_u16(class_table, gid)
    elif fmt == 8:
        found = aat_lookup_format8_u16(class_table, gid)
    elif fmt == 10:
        found = aat_lookup_format10_u16(class_table, gid)
    if found and UInt32(found.value()) < n_classes:
        return found.value()
    return 1
