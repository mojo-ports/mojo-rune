# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/var_meta.rs (MVAR)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`MVAR` (metrics variations) table reader."""
from rune_font.be import *
from rune_font.hvar import ItemVariationStore

comptime MVAR_TAG = Tag(0x4D564152)
comptime HASC = Tag(0x68617363)
comptime HDSC = Tag(0x68647363)
comptime HLGP = Tag(0x686C6770)
comptime XHGT = Tag(0x78686774)
comptime CPHT = Tag(0x63706874)
comptime STRS = Tag(0x73747273)
comptime STRO = Tag(0x7374726F)
comptime UNDO = Tag(0x756E646F)
comptime UNDS = Tag(0x756E6473)


struct Mvar(Copyable):
    var data: List[UInt8]
    var store: Optional[ItemVariationStore]
    var record_size: Int
    var record_count: Int

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 12:
            raise invalid_table(MVAR_TAG)
        if u16_at(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var record_size = Int(u16_at(data, 6).value())
        var record_count = Int(u16_at(data, 8).value())
        var ivs_off = Int(u16_at(data, 10).value())
        if record_count > 0 and record_size < 8:
            raise invalid_table(MVAR_TAG)
        if not slice_at(data, 12, record_count * record_size):
            raise invalid_table(MVAR_TAG)
        self.store = None
        if ivs_off != 0:
            var t = tail_at(data, ivs_off)
            if not t:
                raise invalid_table(MVAR_TAG)
            self.store = Optional[ItemVariationStore](ItemVariationStore(t.take(), MVAR_TAG))
        elif record_count != 0:
            raise invalid_table(MVAR_TAG)
        self.record_size = record_size
        self.record_count = record_count
        self.data = data^

    def delta(self, tag: Tag, coords: List[Int16]) -> Optional[Float32]:
        if not self.store:
            return None
        var needle = tag.to_u32()
        var lo = 0
        var hi = self.record_count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var base = 12 + mid * self.record_size
            var rec_tag = u32_at(self.data, base)
            if not rec_tag:
                return None
            if rec_tag.value() < needle:
                lo = mid + 1
            elif rec_tag.value() > needle:
                hi = mid
            else:
                var outer = u16_at(self.data, base + 4)
                var inner = u16_at(self.data, base + 6)
                if not outer or not inner:
                    return None
                return Optional[Float32](self.store.value().compute_delta(outer.value(), inner.value(), coords))
        return None
