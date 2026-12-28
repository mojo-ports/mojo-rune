# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT kerx format-6 row/column lookup and signed pair value."""

from rune_font.aat_lookup_u32 import aat_lookup_u32
from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


def _kerx6_read_u16(data: Span[UInt8, _], off: Int) -> Optional[UInt16]:
    if off < 0 or off + 2 > len(data):
        return Optional[UInt16]()
    return (UInt16(data[off]) << 8) | UInt16(data[off + 1])


def _kerx6_read_u32(data: Span[UInt8, _], off: Int) -> Optional[UInt32]:
    if off < 0 or off + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def _kerx6_read_i16(data: Span[UInt8, _], off: Int) -> Optional[Int32]:
    var raw = _kerx6_read_u16(data, off)
    if not raw:
        return Optional[Int32]()
    var value = Int32(raw.value())
    if value >= 32768:
        value -= 65536
    return value


def _kerx6_read_i32(data: Span[UInt8, _], off: Int) -> Optional[Int32]:
    var raw = _kerx6_read_u32(data, off)
    if not raw:
        return Optional[Int32]()
    var value = Int64(raw.value())
    if value >= 2147483648:
        value -= 4294967296
    return Int32(value)


def _kerx6_lookup_u16(table: Span[UInt8, _], gid: UInt16) -> UInt16:
    if len(table) < 2:
        return 0
    var fmt = (UInt16(table[0]) << 8) | UInt16(table[1])
    if fmt == 0:
        var v = aat_lookup_format0_u16(table, gid)
        if v:
            return v.value()
    elif fmt == 2:
        var v = aat_lookup_format2_u16(table, gid)
        if v:
            return v.value()
    elif fmt == 4:
        var v = aat_lookup_format4_u16(table, gid)
        if v:
            return v.value()
    elif fmt == 6:
        var v = aat_lookup_format6_u16(table, gid)
        if v:
            return v.value()
    elif fmt == 8:
        var v = aat_lookup_format8_u16(table, gid)
        if v:
            return v.value()
    elif fmt == 10:
        var v = aat_lookup_format10_u16(table, gid)
        if v:
            return v.value()
    return 0


def _kerx6_lookup_u32(table: Span[UInt8, _], gid: UInt16) -> UInt32:
    var v = aat_lookup_u32(table, gid)
    if v:
        return v.value()
    return 0


def aat_kerx_format6_pair(sub: Span[UInt8, _], tuple_count: UInt32, left: UInt16, right: UInt16) -> Optional[Int32]:
    if len(sub) < 36:
        return Optional[Int32]()
    var flags = _kerx6_read_u32(sub, 12)
    var row_off = _kerx6_read_u32(sub, 20)
    var col_off = _kerx6_read_u32(sub, 24)
    var arr_off = _kerx6_read_u32(sub, 28)
    if not flags or not row_off or not col_off or not arr_off:
        return Optional[Int32]()
    if row_off.value() > UInt32(len(sub)) or col_off.value() > UInt32(len(sub)) or arr_off.value() > UInt32(len(sub)):
        return Optional[Int32]()
    var rows = sub[Int(row_off.value()):]
    var cols = sub[Int(col_off.value()):]
    var arr = sub[Int(arr_off.value()):]
    var raw: Int32
    if (flags.value() & 1) == 0:
        var r = UInt32(_kerx6_lookup_u16(rows, left))
        var c = UInt32(_kerx6_lookup_u16(cols, right))
        var at = (UInt64(r) + UInt64(c)) * 2
        if at + 2 > UInt64(len(arr)):
            return Optional[Int32]()
        var value = _kerx6_read_i16(arr, Int(at))
        if not value:
            return Optional[Int32]()
        raw = value.value()
    else:
        var r = _kerx6_lookup_u32(rows, left)
        var c = _kerx6_lookup_u32(cols, right)
        var at = (UInt64(r) + UInt64(c)) * 4
        if at + 4 > UInt64(len(arr)):
            return Optional[Int32]()
        var value = _kerx6_read_i32(arr, Int(at))
        if not value:
            return Optional[Int32]()
        raw = value.value()
    if tuple_count != 0:
        var vector_off = _kerx6_read_u32(sub, 32)
        if not vector_off or vector_off.value() > UInt32(len(sub)) or raw < 0:
            return Optional[Int32]()
        var byte_off = UInt32(raw) & 0xFFFFFFFE
        var vector = sub[Int(vector_off.value()):]
        var value = _kerx6_read_i16(vector, Int(byte_off))
        if not value:
            return Optional[Int32]()
        return value.value()
    return raw
