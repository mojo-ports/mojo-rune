# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hvar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`ItemVariationStore`, `DeltaSetIndexMap` and `HVAR`. Rust slices become owned byte lists."""
from rune_font.be import *

comptime LONG_WORDS: UInt16 = 0x8000
comptime WORD_DELTA_COUNT_MASK: UInt16 = 0x7FFF


struct DeltaSetIndexMap(Copyable):
    var data: List[UInt8]
    var entries_off: Int
    var map_count: UInt32
    var entry_size: Int
    var inner_bits: UInt32
    var inner_mask: UInt32

    def __init__(out self, var data: List[UInt8], tag: Tag = HVAR) raises:
        var format = u8_at(data, 0)
        var entry_format = u8_at(data, 1)
        if not format or not entry_format:
            raise invalid_table(tag)
        var map_count: UInt32
        var header_len: Int
        if format.value() == 0:
            var c = u16_at(data, 2)
            if not c:
                raise invalid_table(tag)
            map_count = UInt32(c.value())
            header_len = 4
        elif format.value() == 1:
            var c = u32_at(data, 2)
            if not c:
                raise invalid_table(tag)
            map_count = c.value()
            header_len = 6
        else:
            raise Error(ERR_UNSUPPORTED)
        var ef = entry_format.value()
        var inner_bits = UInt32((ef & 0x0F) + 1)
        var entry_size = Int(((ef >> 4) & 0x03) + 1)
        var entries_len = Int(map_count) * entry_size
        if header_len + entries_len > len(data):
            raise invalid_table(tag)
        self.entries_off = header_len
        self.map_count = map_count
        self.entry_size = entry_size
        self.inner_bits = inner_bits
        self.inner_mask = (UInt32(1) << inner_bits) - 1
        self.data = data^

    def is_empty(self) -> Bool:
        return self.map_count == 0

    def get(self, index: UInt32) -> Tuple[UInt16, UInt16]:
        if self.map_count == 0:
            return (UInt16(0), UInt16(0))
        var clamped = Int(index if index < self.map_count - 1 else self.map_count - 1)
        var base = self.entries_off + clamped * self.entry_size
        var raw = UInt32(0)
        for i in range(self.entry_size):
            raw = (raw << 8) | UInt32(self.data[base + i])
        return (UInt16(raw >> self.inner_bits), UInt16(raw & self.inner_mask))


struct ItemVariationStore(Copyable):
    var data: List[UInt8]
    var axis_count: UInt16
    var region_count: UInt16
    var regions_off: Int
    var regions_len: Int
    var data_count: UInt16

    def __init__(out self, var data: List[UInt8], tag: Tag = HVAR) raises:
        if len(data) < 8:
            raise invalid_table(tag)
        var format = u16_at(data, 0).value()
        if format != 1:
            raise Error(ERR_UNSUPPORTED)
        var region_list_off = Int(u32_at(data, 2).value())
        var data_count = u16_at(data, 6).value()
        if 8 + Int(data_count) * 4 > len(data):
            raise invalid_table(tag)
        if region_list_off > len(data):
            raise invalid_table(tag)
        var axis_count = u16_at(data, region_list_off)
        var region_count = u16_at(data, region_list_off + 2)
        if not axis_count or not region_count:
            raise invalid_table(tag)
        var regions_len = Int(axis_count.value()) * Int(region_count.value()) * 6
        if region_list_off + 4 + regions_len > len(data):
            raise invalid_table(tag)
        self.axis_count = axis_count.value()
        self.region_count = region_count.value()
        self.regions_off = region_list_off + 4
        self.regions_len = regions_len
        self.data_count = data_count
        self.data = data^

    def _f2(self, off: Int) -> Float32:
        return f2dot14_to_f32(i16_at(self.data, off).value())

    def region_scalar(self, region_index: UInt16, coords: List[Int16]) -> Float32:
        if region_index >= self.region_count:
            return 0.0
        var scalar: Float32 = 1.0
        var region_stride = Int(self.axis_count) * 6
        var base = self.regions_off + Int(region_index) * region_stride
        for axis in range(Int(self.axis_count)):
            var off = base + axis * 6
            var start = self._f2(off)
            var peak = self._f2(off + 2)
            var end = self._f2(off + 4)
            if peak == 0.0 or start > peak or peak > end or (start < 0.0 and end > 0.0):
                continue
            var coord: Float32 = 0.0
            if axis < len(coords):
                coord = f2dot14_to_f32(coords[axis])
            if coord == peak:
                continue
            if coord < peak:
                if coord <= start:
                    return 0.0
                scalar = (scalar * (coord - start)) / (peak - start)
            else:
                if coord >= end:
                    return 0.0
                scalar = (scalar * (end - coord)) / (end - peak)
        return scalar

    def region_scalars(self, outer: UInt16, coords: List[Int16], mut out: List[Float32]) -> Optional[Int]:
        """Fills `out` with one scalar per region of `outer`; None when out of range."""
        out.clear()
        if outer >= self.data_count:
            return None
        var so = u32_at(self.data, 8 + Int(outer) * 4)
        if not so:
            return None
        var sub_off = Int(so.value())
        if sub_off == 0:
            return Optional[Int](0)
        if sub_off > len(self.data):
            return None
        var cnt = u16_at(self.data, sub_off + 4)
        if not cnt:
            return None
        var count = Int(cnt.value())
        if sub_off + 6 + count * 2 > len(self.data):
            return None
        for r in range(count):
            var region_idx = u16_at(self.data, sub_off + 6 + r * 2).or_else(0xFFFF)
            if len(coords) == 0:
                out.append(0.0)
            else:
                out.append(self.region_scalar(region_idx, coords))
        return Optional[Int](count)

    def compute_delta(self, outer: UInt16, inner: UInt16, coords: List[Int16]) -> Float32:
        return Float32(self.compute_delta_f64(outer, inner, coords))

    def compute_delta_f64(self, outer: UInt16, inner: UInt16, coords: List[Int16]) -> Float64:
        if outer >= self.data_count or len(coords) == 0:
            return 0.0
        var so = u32_at(self.data, 8 + Int(outer) * 4)
        if not so:
            return 0.0
        var sub = Int(so.value())
        if sub == 0 or sub > len(self.data):
            return 0.0
        var item_count = u16_at(self.data, sub)
        var word_delta_raw = u16_at(self.data, sub + 2)
        var ric = u16_at(self.data, sub + 4)
        if not item_count or not word_delta_raw or not ric:
            return 0.0
        var region_idx_count = Int(ric.value())
        if inner >= item_count.value():
            return 0.0
        var is_long = (word_delta_raw.value() & LONG_WORDS) != 0
        var word_count = Int(word_delta_raw.value() & WORD_DELTA_COUNT_MASK)
        if word_count > region_idx_count:
            return 0.0
        var short_count = region_idx_count - word_count
        var wide_size = 4 if is_long else 2
        var narrow_size = 2 if is_long else 1
        var row_size = word_count * wide_size + short_count * narrow_size
        var sets_off = 6 + region_idx_count * 2
        var row_off = sets_off + Int(inner) * row_size
        # slice_at(sub, row_off, row_size)
        var row_abs = sub + row_off
        if row_abs + row_size > len(self.data):
            return 0.0
        var total: Float64 = 0.0
        var pos = 0
        for r in range(region_idx_count):
            var delta: Int32
            if r < word_count:
                if is_long:
                    delta = i32_at(self.data, row_abs + pos).or_else(0)
                else:
                    delta = Int32(i16_at(self.data, row_abs + pos).or_else(0))
                pos += wide_size
            else:
                if is_long:
                    delta = Int32(i16_at(self.data, row_abs + pos).or_else(0))
                else:
                    var b = Int32(u8_at(self.data, row_abs + pos).or_else(0))
                    delta = b - 256 if b >= 128 else b
                pos += narrow_size
            if delta == 0:
                continue
            var ridx = u16_at(self.data, sub + 6 + r * 2)
            if not ridx:
                return 0.0
            var scalar = self.region_scalar(ridx.value(), coords)
            total += Float64(delta) * Float64(scalar)
        return total


struct Hvar(Copyable):
    var store: ItemVariationStore
    var advance_map: Optional[DeltaSetIndexMap]
    var lsb_map: Optional[DeltaSetIndexMap]

    def __init__(out self, data: List[UInt8]) raises:
        if len(data) < 20:
            raise invalid_table(HVAR)
        var major = u16_at(data, 0).value()
        if major != 1:
            raise Error(ERR_UNSUPPORTED)
        var ivs_off = Int(u32_at(data, 4).value())
        var adv_off = Int(u32_at(data, 8).value())
        var lsb_off = Int(u32_at(data, 12).value())
        var t = tail_at(data, ivs_off)
        if not t:
            raise invalid_table(HVAR)
        self.store = ItemVariationStore(t.take())
        self.advance_map = None
        self.lsb_map = None
        if adv_off != 0:
            var a = tail_at(data, adv_off)
            if not a:
                raise invalid_table(HVAR)
            self.advance_map = Optional[DeltaSetIndexMap](DeltaSetIndexMap(a.take()))
        if lsb_off != 0:
            var l = tail_at(data, lsb_off)
            if not l:
                raise invalid_table(HVAR)
            self.lsb_map = Optional[DeltaSetIndexMap](DeltaSetIndexMap(l.take()))

    def advance_delta(self, gid: UInt16, coords: List[Int16]) -> Float32:
        var outer: UInt16 = 0
        var inner: UInt16 = gid
        if self.advance_map:
            var p = self.advance_map.value().get(UInt32(gid))
            outer = p[0]
            inner = p[1]
        return self.store.compute_delta(outer, inner, coords)

    def lsb_delta(self, gid: UInt16, coords: List[Int16]) -> Optional[Float32]:
        if not self.lsb_map:
            return None
        var p = self.lsb_map.value().get(UInt32(gid))
        return Optional[Float32](self.store.compute_delta(p[0], p[1], coords))
