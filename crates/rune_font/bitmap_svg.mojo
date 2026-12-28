# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/bitmap/mod.rs (Svg reader)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenType `SVG ` table reader, version 0. Document payloads are owned copies."""
from rune_font.be import Tag, invalid_table, ERR_UNSUPPORTED, slice_at, tail_at
from rune_font.view import View

comptime TAG_SVG = Tag(0x53564720)


struct SvgDocument(Copyable):
    var start_glyph_id: UInt16
    var end_glyph_id: UInt16
    var data: List[UInt8]
    var is_gzip: Bool

    def __init__(out self, start: UInt16, end: UInt16, var data: List[UInt8], is_gzip: Bool):
        self.start_glyph_id = start
        self.end_glyph_id = end
        self.data = data^
        self.is_gzip = is_gzip


@fieldwise_init
struct Svg(Copyable):
    var doc_list: List[UInt8]
    var num_entries: UInt16

    @staticmethod
    def parse(var data: List[UInt8]) raises -> Svg:
        var err = invalid_table(TAG_SVG)
        if len(data) < 10:
            raise err
        var v = View.whole(data)
        var version = v.u16(data, 0)
        if not version:
            raise err
        if version.value() != 0:
            raise Error(ERR_UNSUPPORTED)
        var list_off_opt = v.u32(data, 2)
        if not list_off_opt:
            raise err
        var list_off = Int(list_off_opt.value())
        if list_off == 0:
            raise err
        var tail = tail_at(data, list_off)
        if not tail:
            raise err
        var doc_list = tail.take()
        var num_entries_opt = View.whole(doc_list).u16(doc_list, 0)
        if not num_entries_opt:
            raise err
        var num_entries = num_entries_opt.value().copy()
        var index_len = 2 + Int(num_entries) * 12
        if index_len > len(doc_list):
            raise err
        return Svg(doc_list^, num_entries)

    def document_count(self) -> UInt16:
        return self.num_entries

    def document(self, index: UInt16) -> Optional[SvgDocument]:
        if index >= self.num_entries:
            return None
        var v = View.whole(self.doc_list)
        var base = 2 + Int(index) * 12
        var start = v.u16(self.doc_list, base)
        var end = v.u16(self.doc_list, base + 2)
        if not start or not end:
            return None
        if end.value() < start.value():
            return None
        var off_opt = v.u32(self.doc_list, base + 4)
        var len_opt = v.u32(self.doc_list, base + 8)
        if not off_opt or not len_opt:
            return None
        var off = Int(off_opt.value())
        var ln = Int(len_opt.value())
        if off == 0 or ln == 0:
            return None
        var payload = slice_at(self.doc_list, off, ln)
        if not payload:
            return None
        var data = payload.take()
        var is_gzip = len(data) >= 2 and data[0] == 0x1F and data[1] == 0x8B
        return Optional[SvgDocument](SvgDocument(start.value(), end.value(), data^, is_gzip))

    def glyph(self, gid: UInt16) -> Optional[SvgDocument]:
        var lo = 0
        var hi = Int(self.num_entries)
        var v = View.whole(self.doc_list)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var base = 2 + mid * 12
            var start = v.u16(self.doc_list, base)
            var end = v.u16(self.doc_list, base + 2)
            if not start or not end:
                return None
            if gid < start.value():
                hi = mid
            elif gid > end.value():
                lo = mid + 1
            else:
                return self.document(UInt16(mid))
        return None
