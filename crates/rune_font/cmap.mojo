# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/cmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`cmap` formats 0, 4, 6, 10, 12, 13 and 14 with upstream's primary-subtable ranking.

Upstream also builds ASCII fast-path probes; they only accelerate the same lookups, so this port
keeps the plain per-format path (results are identical).
"""
from rune_font.be import *
from rune_font.name import mac_roman_high
from rune_font.indic_matras import IndicMatraCmap

comptime ENCODING_RECORD_LEN = 8
comptime NO_OFFSET: UInt32 = 0xFFFFFFFF

comptime ENC_UNICODE = 0
comptime ENC_WINDOWS_SYMBOL = 1
comptime ENC_MAC_ROMAN = 2


@fieldwise_init
struct CmapRecord(Copyable, ImplicitlyCopyable):
    var platform_id: UInt16
    var encoding_id: UInt16
    var offset: UInt32


# VariationGlyph: UseDefault or Found(gid). Encoded as (kind, gid).
@fieldwise_init
struct VariationGlyph(Copyable, ImplicitlyCopyable):
    var use_default: Bool
    var gid: UInt16


def subtable_rank(platform: UInt16, encoding: UInt16) -> Optional[UInt8]:
    if platform == 3 and encoding == 0:
        return Optional[UInt8](10)
    if platform == 3 and encoding == 10:
        return Optional[UInt8](9)
    if platform == 0 and encoding == 6:
        return Optional[UInt8](8)
    if platform == 0 and encoding == 4:
        return Optional[UInt8](7)
    if platform == 3 and encoding == 1:
        return Optional[UInt8](6)
    if platform == 0 and encoding == 3:
        return Optional[UInt8](5)
    if platform == 0 and encoding == 2:
        return Optional[UInt8](4)
    if platform == 0 and encoding == 1:
        return Optional[UInt8](3)
    if platform == 0 and encoding == 0:
        return Optional[UInt8](2)
    if platform == 1 and encoding == 0:
        return Optional[UInt8](1)
    return None


def unicode_to_mac_roman(codepoint: UInt32) -> Optional[UInt8]:
    if codepoint < 0x80:
        return Optional[UInt8](UInt8(codepoint))
    if codepoint > 0x10FFFF or (codepoint >= 0xD800 and codepoint <= 0xDFFF):
        return None
    var table = mac_roman_high()
    for i in range(128):
        if table[i] == codepoint:
            return Optional[UInt8](UInt8(i + 0x80))
    return None


# ---- bounded reads relative to a subtable window [base, base+length) ------------------------

def _r16(data: List[UInt8], base: Int, length: Int, rel: Int) -> Optional[UInt16]:
    if rel < 0 or rel + 2 > length:
        return None
    return u16_at(data, base + rel)


def _r32(data: List[UInt8], base: Int, length: Int, rel: Int) -> Optional[UInt32]:
    if rel < 0 or rel + 4 > length:
        return None
    return u32_at(data, base + rel)


def _r24(data: List[UInt8], base: Int, length: Int, rel: Int) -> Optional[UInt32]:
    if rel < 0 or rel + 3 > length:
        return None
    return u24_at(data, base + rel)


def _r8(data: List[UInt8], base: Int, length: Int, rel: Int) -> Optional[UInt8]:
    if rel < 0 or rel + 1 > length:
        return None
    return u8_at(data, base + rel)


def map_format_0(data: List[UInt8], base: Int, avail: Int, codepoint: UInt32) -> Optional[UInt16]:
    if codepoint > 0xFF or avail < 262:
        return None
    var length = Int(_r16(data, base, avail, 2).value())
    if length < 262 or length > avail:
        return None
    var g = _r8(data, base, length, 6 + Int(codepoint))
    if not g:
        return None
    return Optional[UInt16](UInt16(g.value()))


def map_format_4(data: List[UInt8], base: Int, avail: Int, codepoint: UInt32) -> Optional[UInt16]:
    if codepoint > 0xFFFF:
        return None
    var l = _r16(data, base, avail, 2)
    if not l or Int(l.value()) > avail:
        return None
    var length = Int(l.value())
    if length < 16:
        return None
    var seg_x2 = Int(_r16(data, base, length, 6).value())
    if seg_x2 < 2 or seg_x2 % 2 != 0:
        return None
    if 16 + seg_x2 * 4 > length:
        return None
    var seg_count = seg_x2 // 2
    var cp = UInt16(codepoint)
    var seg_bytes = seg_count * 2
    # lower bound over endCode[] (offset 14)
    var lo = 0
    var hi = seg_count
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var end_code = _r16(data, base, length, 14 + mid * 2).value()
        if end_code < cp:
            lo = mid + 1
        else:
            hi = mid
    if lo >= seg_count:
        return None
    var byte_idx = lo * 2
    var start_off = 16 + seg_bytes
    var delta_off = start_off + seg_bytes
    var range_pos = delta_off + seg_bytes + byte_idx
    var start = _r16(data, base, length, start_off + byte_idx)
    if not start or cp < start.value():
        return None
    var id_delta = _r16(data, base, length, delta_off + byte_idx)
    var range_off_v = _r16(data, base, length, range_pos)
    if not id_delta or not range_off_v:
        return None
    var range_off = Int(range_off_v.value())
    if range_off == 0:
        return Optional[UInt16](cp + id_delta.value())
    var glyph_pos = range_pos + range_off + Int(cp - start.value()) * 2
    var raw = _r16(data, base, length, glyph_pos)
    if not raw:
        return None
    if raw.value() == 0:
        return Optional[UInt16](UInt16(0))
    return Optional[UInt16](raw.value() + id_delta.value())


def map_format_6(data: List[UInt8], base: Int, avail: Int, codepoint: UInt32) -> Optional[UInt16]:
    if codepoint > 0xFFFF:
        return None
    var l = _r16(data, base, avail, 2)
    if not l:
        return None
    var length = Int(l.value())
    if length > avail or length < 10:
        return None
    var first_code = UInt32(_r16(data, base, length, 6).value())
    var entry_count = UInt32(_r16(data, base, length, 8).value())
    if codepoint < first_code:
        return None
    var delta = codepoint - first_code
    if delta >= entry_count:
        return None
    return _r16(data, base, length, 10 + Int(delta) * 2)


def map_format_10(data: List[UInt8], base: Int, avail: Int, codepoint: UInt32) -> Optional[UInt16]:
    var l = _r32(data, base, avail, 4)
    if not l:
        return None
    var length = Int(l.value())
    if length > avail or length < 20:
        return None
    var start_code = _r32(data, base, length, 12).value()
    var num_chars = _r32(data, base, length, 16).value()
    if codepoint < start_code:
        return None
    var delta = codepoint - start_code
    if delta >= num_chars:
        return None
    return _r16(data, base, length, 20 + Int(delta) * 2)


def map_segmented_32(
    data: List[UInt8], base: Int, avail: Int, codepoint: UInt32, constant_gid: Bool
) -> Optional[UInt16]:
    var l = _r32(data, base, avail, 4)
    if not l or Int(l.value()) > avail:
        return None
    var length = Int(l.value())
    if length < 16:
        return None
    var num_groups = Int(_r32(data, base, length, 12).value())
    if 16 + num_groups * 12 > length:
        return None
    var lo = 0
    var hi = num_groups
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var end_code = _r32(data, base, length, 16 + mid * 12 + 4).value()
        if end_code < codepoint:
            lo = mid + 1
        else:
            hi = mid
    if lo >= num_groups:
        return None
    var g = 16 + lo * 12
    var start_code = _r32(data, base, length, g).value()
    if codepoint < start_code:
        return None
    var start_gid = UInt64(_r32(data, base, length, g + 8).value())
    var gid = start_gid if constant_gid else start_gid + UInt64(codepoint - start_code)
    if gid > 0xFFFF:
        return None
    return Optional[UInt16](UInt16(gid))


def map_format_14(
    data: List[UInt8], base: Int, avail: Int, codepoint: UInt32, vs: UInt32
) -> Optional[VariationGlyph]:
    if codepoint > 0x10FFFF or vs > 0x10FFFF:
        return None
    var l = _r32(data, base, avail, 2)
    if not l:
        return None
    var length = Int(l.value())
    if length > avail or length < 10:
        return None
    var num_records = Int(_r32(data, base, length, 6).value())
    if 10 + num_records * 11 > length:
        return None
    var lo = 0
    var hi = num_records
    var found = -1
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var b = 10 + mid * 11
        var sel = _r24(data, base, length, b)
        if not sel:
            return None
        if sel.value() < vs:
            lo = mid + 1
        elif sel.value() > vs:
            hi = mid
        else:
            found = b
            break
    if found < 0:
        return None
    var default_off = Int(_r32(data, base, length, found + 3).value())
    var non_default_off = Int(_r32(data, base, length, found + 7).value())
    if default_off != 0:
        if default_off <= length:
            var tlen = length - default_off
            var tbase = base + default_off
            var count_v = _r32(data, tbase, tlen, 0)
            if not count_v:
                return None
            var count = Int(count_v.value())
            if 4 + count * 4 <= tlen:
                var rlo = 0
                var rhi = count
                while rlo < rhi:
                    var mid = rlo + (rhi - rlo) // 2
                    var entry = 4 + mid * 4
                    var start = _r24(data, tbase, tlen, entry)
                    var extra = _r8(data, tbase, tlen, entry + 3)
                    if not start or not extra:
                        return None
                    var end = UInt64(start.value()) + UInt64(extra.value())
                    if end > 0xFFFFFFFF:
                        end = 0xFFFFFFFF
                    if end < UInt64(codepoint):
                        rlo = mid + 1
                    else:
                        rhi = mid
                if rlo < count:
                    var entry = 4 + rlo * 4
                    var start = _r24(data, tbase, tlen, entry)
                    var extra = _r8(data, tbase, tlen, entry + 3)
                    if not start or not extra:
                        return None
                    if codepoint >= start.value() and UInt64(codepoint) <= UInt64(start.value()) + UInt64(extra.value()):
                        return Optional[VariationGlyph](VariationGlyph(True, 0))
        else:
            return None
    if non_default_off != 0:
        if non_default_off > length:
            return None
        var tlen = length - non_default_off
        var tbase = base + non_default_off
        var count_v = _r32(data, tbase, tlen, 0)
        if not count_v:
            return None
        var count = Int(count_v.value())
        if 4 + count * 5 <= tlen:
            var mlo = 0
            var mhi = count
            while mlo < mhi:
                var mid = mlo + (mhi - mlo) // 2
                var entry = 4 + mid * 5
                var uv = _r24(data, tbase, tlen, entry)
                if not uv:
                    return None
                if uv.value() < codepoint:
                    mlo = mid + 1
                elif uv.value() > codepoint:
                    mhi = mid
                else:
                    var g = _r16(data, tbase, tlen, entry + 3)
                    if not g:
                        return None
                    return Optional[VariationGlyph](VariationGlyph(False, g.value()))
    return None


def map_subtable(data: List[UInt8], base: Int, codepoint: UInt32) -> Optional[UInt16]:
    """`Cmap::map_subtable`: `base` is the subtable offset, window extends to end of `data`."""
    var avail = len(data) - base
    var fmt = _r16(data, base, avail, 0)
    if not fmt:
        return None
    var f = fmt.value()
    if f == 0:
        return map_format_0(data, base, avail, codepoint)
    if f == 4:
        return map_format_4(data, base, avail, codepoint)
    if f == 6:
        return map_format_6(data, base, avail, codepoint)
    if f == 10:
        return map_format_10(data, base, avail, codepoint)
    if f == 12:
        return map_segmented_32(data, base, avail, codepoint, False)
    if f == 13:
        return map_segmented_32(data, base, avail, codepoint, True)
    return None


struct Cmap(IndicMatraCmap, Copyable):
    var data: List[UInt8]
    var primary_offset: UInt32
    var primary_format: UInt16
    var primary_len: Int
    var uvs_offset: UInt32
    var num_tables: UInt16
    var primary_encoding: Int

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 4:
            raise invalid_table(CMAP)
        var num_tables = u16_at(data, 2).value()
        var dir_end = 4 + Int(num_tables) * ENCODING_RECORD_LEN
        if dir_end > len(data):
            raise invalid_table(CMAP)
        var best_rank = -1
        var best_off: UInt32 = NO_OFFSET
        var best_enc = ENC_UNICODE
        var best_fmt: UInt16 = 0
        var best_len = 0
        var uvs_offset = NO_OFFSET
        for i in range(Int(num_tables)):
            var b = 4 + i * ENCODING_RECORD_LEN
            var platform = u16_at(data, b).value()
            var encoding = u16_at(data, b + 2).value()
            var raw_offset = u32_at(data, b + 4).value()
            if raw_offset == NO_OFFSET:
                continue
            var offset = Int(raw_offset)
            if offset > len(data):
                continue
            var avail = len(data) - offset
            var fmt = _r16(data, offset, avail, 0)
            if not fmt:
                continue
            var f = fmt.value()
            if f == 14 and (uvs_offset == NO_OFFSET or (platform == 0 and encoding == 5)):
                uvs_offset = raw_offset
                continue
            var declared: Optional[Int]
            var min_len: Int
            if f == 0:
                var v = _r16(data, offset, avail, 2)
                declared = Optional[Int](Int(v.value())) if v else Optional[Int]()
                min_len = 262
            elif f == 4:
                var v = _r16(data, offset, avail, 2)
                declared = Optional[Int](Int(v.value())) if v else Optional[Int]()
                min_len = 16
            elif f == 6:
                var v = _r16(data, offset, avail, 2)
                declared = Optional[Int](Int(v.value())) if v else Optional[Int]()
                min_len = 10
            elif f == 10:
                var v = _r32(data, offset, avail, 4)
                declared = Optional[Int](Int(v.value())) if v else Optional[Int]()
                min_len = 20
            elif f == 12 or f == 13:
                var v = _r32(data, offset, avail, 4)
                declared = Optional[Int](Int(v.value())) if v else Optional[Int]()
                min_len = 16
            else:
                continue
            if not declared:
                continue
            var dl = declared.value()
            if dl < min_len or offset + dl > len(data):
                continue
            var rank = subtable_rank(platform, encoding)
            if not rank:
                continue
            var enc = ENC_UNICODE
            if platform == 3 and encoding == 0:
                enc = ENC_WINDOWS_SYMBOL
            elif platform == 1 and encoding == 0:
                enc = ENC_MAC_ROMAN
            if best_rank < 0 or Int(rank.value()) > best_rank:
                best_rank = Int(rank.value())
                best_off = raw_offset
                best_enc = enc
                best_fmt = f
                best_len = dl
        self.primary_offset = best_off
        self.primary_format = best_fmt
        self.primary_len = best_len
        self.primary_encoding = best_enc
        self.uvs_offset = uvs_offset
        self.num_tables = num_tables
        self.data = data^

    def records(self) -> List[CmapRecord]:
        var out = List[CmapRecord]()
        for i in range(Int(self.num_tables)):
            var b = 4 + i * ENCODING_RECORD_LEN
            out.append(
                CmapRecord(
                    u16_at(self.data, b).value(),
                    u16_at(self.data, b + 2).value(),
                    u32_at(self.data, b + 4).value(),
                )
            )
        return out^

    def _map_primary(self, codepoint: UInt32) -> Optional[UInt16]:
        if self.primary_offset == NO_OFFSET:
            return None
        var base = Int(self.primary_offset)
        var avail = self.primary_len
        var f = self.primary_format
        # Primary lookups are validated against the declared length (upstream `build_primary_fast`).
        if f == 0:
            if codepoint > 0xFF:
                return None
            var g = u8_at(self.data, base + 6 + Int(codepoint))
            if not g:
                return None
            return Optional[UInt16](UInt16(g.value()))
        if f == 4:
            return map_format_4(self.data, base, avail, codepoint)
        if f == 6:
            if codepoint > 0xFFFF:
                return None
            var first_code = UInt32(u16_at(self.data, base + 6).value())
            var count = Int(u16_at(self.data, base + 8).value())
            var cap = (avail - 10) // 2
            if count > cap:
                count = cap
            if codepoint < first_code:
                return None
            var delta = Int(codepoint - first_code)
            if delta >= count:
                return None
            return u16_at(self.data, base + 10 + delta * 2)
        if f == 10:
            var start_code = u32_at(self.data, base + 12).value()
            var count = Int(u32_at(self.data, base + 16).value())
            var cap = (avail - 20) // 2
            if count > cap:
                count = cap
            if codepoint < start_code:
                return None
            var delta = Int(codepoint - start_code)
            if delta >= count:
                return None
            return u16_at(self.data, base + 20 + delta * 2)
        if f == 12 or f == 13:
            return map_segmented_32(self.data, base, avail, codepoint, f == 13)
        return None

    def map_codepoint(self, codepoint: UInt32) -> Optional[UInt16]:
        if self.primary_encoding == ENC_UNICODE:
            return self._map_primary(codepoint)
        if self.primary_encoding == ENC_WINDOWS_SYMBOL:
            var direct = self._map_primary(codepoint)
            if (direct and direct.value() != 0) or codepoint > 0xFF:
                return direct
            var alt = self._map_primary(0xF000 + codepoint)
            if alt:
                return alt
            return direct
        var m = unicode_to_mac_roman(codepoint)
        if not m:
            return None
        return self._map_primary(UInt32(m.value()))

    def map(self, codepoint: UInt32) -> Optional[UInt16]:
        """Adapter used by complex-shaping preprocessing helpers."""
        return self.map_codepoint(codepoint)

    def map_variant(self, ch: UInt32, variation_selector: UInt32) -> Optional[VariationGlyph]:
        if self.uvs_offset == NO_OFFSET:
            return None
        var base = Int(self.uvs_offset)
        return map_format_14(self.data, base, len(self.data) - base, ch, variation_selector)
