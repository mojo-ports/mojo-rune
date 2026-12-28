# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/bitmap/sbix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`sbix` (standard bitmap graphics) table reader, version 1.

Deviation: payloads are owned copies (Rust returns zero-copy slices).
"""
from rune_font.be import Tag, invalid_table, ERR_UNSUPPORTED, ERR_COMPOSITE, slice_at, tail_at
from rune_font.view import View

comptime MAX_SBIX_DUPE_DEPTH = 8
comptime TAG_SBIX = Tag(0x73626978)
comptime SBIX_PNG = Tag(0x706E6720)
comptime SBIX_JPG = Tag(0x6A706720)
comptime SBIX_TIFF = Tag(0x74696666)
comptime SBIX_PDF = Tag(0x70646620)
comptime SBIX_MASK = Tag(0x6D61736B)
comptime SBIX_DUPE = Tag(0x64757065)
comptime SBIX_FLIP = Tag(0x666C6970)


struct SbixGlyph(Copyable):
    var origin_offset_x: Int16
    var origin_offset_y: Int16
    var graphic_type: Tag
    var data: List[UInt8]

    def __init__(out self, ox: Int16, oy: Int16, gt: Tag, var data: List[UInt8]):
        self.origin_offset_x = ox
        self.origin_offset_y = oy
        self.graphic_type = gt
        self.data = data^


@fieldwise_init
struct SbixStrike(Copyable):
    var data: List[UInt8]
    var ppem: UInt16
    var resolution: UInt16
    var num_glyphs: UInt16

    def _raw_entry(self, gid: UInt16) -> Optional[Tuple[Tag, List[UInt8]]]:
        if gid >= self.num_glyphs:
            return None
        var v = View.whole(self.data)
        var off_pos = 4 + Int(gid) * 4
        var start_opt = v.u32(self.data, off_pos)
        var end_opt = v.u32(self.data, off_pos + 4)
        if not start_opt or not end_opt:
            return None
        var start = Int(start_opt.value())
        var end = Int(end_opt.value())
        if end <= start:
            return None
        var entry_opt = slice_at(self.data, start, end - start)
        if not entry_opt:
            return None
        var entry = entry_opt.take()
        var ev = View.whole(entry)
        var tag_raw = ev.u32(entry, 4)
        if not tag_raw:
            return None
        var payload = List[UInt8]()
        if len(entry) > 8:
            payload = slice_at(entry, 8, len(entry) - 8).value().copy()
        return Optional[Tuple[Tag, List[UInt8]]]((Tag.from_u32(tag_raw.value()), payload^))

    def glyph(self, gid: UInt16) raises -> Optional[SbixGlyph]:
        var err = invalid_table(TAG_SBIX)
        var current = gid
        var depth = 0
        var v = View.whole(self.data)
        while True:
            if current >= self.num_glyphs:
                return None
            var off_pos = 4 + Int(current) * 4
            var start_opt = v.u32(self.data, off_pos)
            var end_opt = v.u32(self.data, off_pos + 4)
            if not start_opt or not end_opt:
                raise err
            var start = Int(start_opt.value())
            var end = Int(end_opt.value())
            if start == end:
                return None
            if end < start:
                raise err
            var entry_opt = slice_at(self.data, start, end - start)
            if not entry_opt:
                raise err
            var entry = entry_opt.take()
            if len(entry) < 8:
                raise err
            var ev = View.whole(entry)
            var ox = ev.i16(entry, 0)
            var oy = ev.i16(entry, 2)
            var tag_raw = ev.u32(entry, 4)
            if not ox or not oy or not tag_raw:
                raise err
            var graphic_type = Tag.from_u32(tag_raw.value())
            var payload = slice_at(entry, 8, len(entry) - 8).value().copy()
            if graphic_type == SBIX_DUPE:
                if depth >= MAX_SBIX_DUPE_DEPTH:
                    raise Error(ERR_COMPOSITE)
                var pv = View.whole(payload)
                var target = pv.u16(payload, 0)
                if not target:
                    raise err
                current = target.value()
                depth += 1
                continue
            return Optional[SbixGlyph](SbixGlyph(ox.value(), oy.value(), graphic_type, payload^))


@fieldwise_init
struct Sbix(Copyable):
    var data: List[UInt8]
    var flags: UInt16
    var num_strikes: UInt32
    var num_glyphs: UInt16

    @staticmethod
    def parse(var data: List[UInt8], num_glyphs: UInt16) raises -> Sbix:
        var err = invalid_table(TAG_SBIX)
        if len(data) < 8:
            raise err
        var v = View.whole(data)
        var version = v.u16(data, 0)
        if not version:
            raise err
        if version.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var flags = v.u16(data, 2)
        var num_strikes = v.u32(data, 4)
        if not flags or not num_strikes:
            raise err
        var offsets_end = 8 + Int(num_strikes.value()) * 4
        if offsets_end > len(data):
            raise err
        return Sbix(data^, flags.value(), num_strikes.value(), num_glyphs)

    def strike_count(self) -> UInt32:
        return self.num_strikes

    def strike(self, index: UInt32) raises -> Optional[SbixStrike]:
        if index >= self.num_strikes:
            return None
        var err = invalid_table(TAG_SBIX)
        var v = View.whole(self.data)
        var strike_off_opt = v.u32(self.data, 8 + Int(index) * 4)
        if not strike_off_opt:
            raise err
        var strike_data_opt = tail_at(self.data, Int(strike_off_opt.value()))
        if not strike_data_opt:
            raise err
        var strike_data = strike_data_opt.take()
        var sv = View.whole(strike_data)
        var ppem = sv.u16(strike_data, 0)
        var resolution = sv.u16(strike_data, 2)
        if not ppem or not resolution:
            raise err
        var offset_count = Int(self.num_glyphs) + 1
        var header_end = 4 + offset_count * 4
        if header_end > len(strike_data):
            raise err
        return Optional[SbixStrike](
            SbixStrike(strike_data^, ppem.value(), resolution.value(), self.num_glyphs)
        )

    def has_non_png_glyph(self, gid: UInt16) -> Bool:
        for i in range(Int(self.num_strikes)):
            var s: Optional[SbixStrike]
            try:
                s = self.strike(UInt32(i))
            except:
                continue
            if not s:
                continue
            var strike = s.value().copy()
            var raw = strike._raw_entry(gid)
            if not raw:
                continue
            var tag = raw.value()[0]
            var payload = raw.value()[1].copy()
            if tag == SBIX_DUPE:
                var pv = View.whole(payload)
                var other = pv.u16(payload, 0)
                if not other:
                    continue
                var target = strike._raw_entry(other.value())
                if not target:
                    continue
                tag = target.value()[0]
            if tag != SBIX_PNG:
                return True
        return False

    def best_strike(self, target_ppem: UInt16) -> Optional[SbixStrike]:
        var best_ge = Optional[SbixStrike]()
        var best_lt = Optional[SbixStrike]()
        for i in range(Int(self.num_strikes)):
            var s: Optional[SbixStrike]
            try:
                s = self.strike(UInt32(i))
            except:
                continue
            if not s:
                continue
            var strike = s.value().copy()
            if strike.ppem >= target_ppem:
                if not best_ge or strike.ppem < best_ge.value().ppem:
                    best_ge = Optional[SbixStrike](strike^)
            elif not best_lt or strike.ppem > best_lt.value().ppem:
                best_lt = Optional[SbixStrike](strike^)
        if best_ge:
            return best_ge^
        return best_lt^
