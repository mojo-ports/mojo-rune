# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded AAT morx contextual substitution-table index lookup."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


def aat_morx_subst_lookup(subst_tables: Span[UInt8, _], table_index: UInt16, gid: UInt16) -> Optional[UInt16]:
    var offset_pos = Int(table_index) * 4
    if offset_pos + 4 > len(subst_tables):
        return Optional[UInt16]()
    var table_offset = (UInt32(subst_tables[offset_pos]) << 24) | (UInt32(subst_tables[offset_pos + 1]) << 16) | (UInt32(subst_tables[offset_pos + 2]) << 8) | UInt32(subst_tables[offset_pos + 3])
    if table_offset > UInt32(len(subst_tables)):
        return Optional[UInt16]()
    var lookup = subst_tables[Int(table_offset):]
    if len(lookup) < 2:
        return Optional[UInt16]()
    var format_id = (UInt16(lookup[0]) << 8) | UInt16(lookup[1])
    if format_id == 0:
        return aat_lookup_format0_u16(lookup, gid)
    elif format_id == 2:
        return aat_lookup_format2_u16(lookup, gid)
    elif format_id == 4:
        return aat_lookup_format4_u16(lookup, gid)
    elif format_id == 6:
        return aat_lookup_format6_u16(lookup, gid)
    elif format_id == 8:
        return aat_lookup_format8_u16(lookup, gid)
    elif format_id == 10:
        return aat_lookup_format10_u16(lookup, gid)
    return Optional[UInt16]()
