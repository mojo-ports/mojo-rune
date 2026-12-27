# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/script_fallbacks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_font.be import CMAP
from rune_font.cmap import ENC_MAC_ROMAN, NO_OFFSET
from rune_font.sfnt import FontRef
from rune_font.view import View


@fieldwise_init
struct _Range(Copyable, ImplicitlyCopyable):
    var first: Int
    var last: Int


def _cjk_ranges() -> List[_Range]:
    return [
        _Range(0x1100, 0x11FF), _Range(0x2E80, 0x2FDF), _Range(0x2FF0, 0x303F),
        _Range(0x3040, 0x31FF), _Range(0x3200, 0x4DBF), _Range(0x4E00, 0x9FFF),
        _Range(0xA960, 0xA97F), _Range(0xAC00, 0xD7FF), _Range(0xF900, 0xFAFF),
        _Range(0xFE30, 0xFE4F), _Range(0xFF00, 0xFFEF), _Range(0x20000, 0x3FFFF),
    ]


def is_cjk(ch: UInt32) -> Bool:
    for block in _cjk_ranges():
        if block.first <= Int(ch) <= block.last:
            return True
    return False


def _format_4(data: List[UInt8], table: View) -> Optional[Bool]:
    var count_x2 = Int(table.u16(data, 6).or_else(0))
    if count_x2 < 2 or count_x2 % 2 != 0:
        return None
    var end_pos = 14
    var start_pos = end_pos + count_x2 + 2
    var delta_pos = start_pos + count_x2
    var range_pos = delta_pos + count_x2
    if range_pos + count_x2 > table.len():
        return None
    var blocks = _cjk_ranges()
    for i in range(0, count_x2, 2):
        var first = Int(table.u16(data, start_pos + i).value())
        var last = Int(table.u16(data, end_pos + i).value())
        var delta = table.u16(data, delta_pos + i).value()
        var offset_pos = range_pos + i
        var offset = Int(table.u16(data, offset_pos).value())
        for block in blocks:
            var lo = max(first, block.first)
            var hi = min(last, block.last)
            if lo > hi:
                continue
            if offset == 0:
                if hi > lo or UInt16(lo) + delta != 0:
                    return True
                continue
            for cp in range(lo, hi + 1):
                var glyph = table.u16(data, offset_pos + offset + (cp - first) * 2).or_else(0)
                if glyph != 0 and glyph + delta != 0:
                    return True
    return False


def _array_covers_cjk(data: List[UInt8], table: View, first: Int, count: Int, glyph_pos: Int) -> Optional[Bool]:
    if count == 0:
        return False
    var last = first + count - 1
    if last > Int(UInt32.max):
        return None
    for block in _cjk_ranges():
        var lo = max(first, block.first)
        var hi = min(last, block.last)
        for cp in range(lo, hi + 1):
            if table.u16(data, glyph_pos + (cp - first) * 2).or_else(0) != 0:
                return True
    return False


def _groups_cover_cjk(data: List[UInt8], table: View, constant: Bool) -> Optional[Bool]:
    if table.len() < 16:
        return None
    var groups = Int(table.u32(data, 12).value())
    if 16 + groups * 12 > table.len():
        return None
    var blocks = _cjk_ranges()
    for base in range(16, 16 + groups * 12, 12):
        var first = Int(table.u32(data, base).value())
        var last = Int(table.u32(data, base + 4).value())
        var glyph = Int(table.u32(data, base + 8).value())
        for block in blocks:
            var lo = max(first, block.first)
            var hi = min(last, block.last)
            if lo > hi:
                continue
            if constant:
                if 0 < glyph <= Int(UInt16.max):
                    return True
            else:
                var first_glyph = glyph + lo - first
                if 0 < first_glyph <= Int(UInt16.max) or first_glyph == 0 and hi > lo:
                    return True
    return False


def cmap_subtable_covers_cjk(data: List[UInt8], offset: Int = 0) -> Optional[Bool]:
    var tail = View.whole(data).tail(offset)
    if not tail:
        return None
    var sub = tail.value()
    var format = sub.u16(data, 0)
    if not format:
        return None
    var kind = format.value()
    if kind != 4 and kind != 6 and kind != 10 and kind != 12 and kind != 13:
        return False
    var length = sub.u32(data, 4).or_else(0)
    if kind == 4 or kind == 6:
        length = UInt32(sub.u16(data, 2).or_else(0))
    var bounded = sub.slice(0, Int(length))
    if not bounded:
        return None
    var table = bounded.value()
    if kind == 4:
        return _format_4(data, table)
    if kind == 6:
        if table.len() < 10:
            return None
        return _array_covers_cjk(data, table, Int(table.u16(data, 6).value()), Int(table.u16(data, 8).value()), 10)
    if kind == 10:
        if table.len() < 20:
            return None
        return _array_covers_cjk(data, table, Int(table.u32(data, 12).value()), Int(table.u32(data, 16).value()), 20)
    return _groups_cover_cjk(data, table, kind == 13)


def face_covers_cjk(face: FontRef) -> Bool:
    try:
        var cmap = face.cmap()
        var samples: List[UInt32] = [0x4E00, 0x7684, 0x3042, 0xAC00, 0x3105]
        for ch in samples:
            if cmap.map_codepoint(ch).or_else(0) != 0:
                return True
        if cmap.primary_encoding == ENC_MAC_ROMAN or cmap.primary_offset == NO_OFFSET:
            return False
        var record = face.table_record(CMAP)
        if not record:
            return False
        var offset = Int(record.value().offset) + Int(cmap.primary_offset)
        if offset > Int(UInt32.max):
            return False
        return cmap_subtable_covers_cjk(face.data, offset).or_else(False)
    except:
        return False
