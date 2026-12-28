# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/gasp.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`gasp` (grid-fitting and scan-conversion procedure) table reader.

Deviation: Rust `Gasp<'a>` borrows the table bytes; here it owns a copy (`List[UInt8]`).
Parse errors raise `Error` (the font-layer error); `gasp_behavior` maps them to 0 as Rust does.
"""
from rune_font.be import Tag, u16_at, slice_at
from rune_font.sfnt import FontRef

comptime TAG_GASP = Tag(0x67617370)
comptime GASP_GRIDFIT: UInt16 = 0x0001
comptime GASP_DOGRAY: UInt16 = 0x0002
comptime GASP_SYMMETRIC_GRIDFIT: UInt16 = 0x0004
comptime GASP_SYMMETRIC_SMOOTHING: UInt16 = 0x0008


@fieldwise_init
struct GaspRange(Copyable, ImplicitlyCopyable):
    """Single PPEM-range record: `max_ppem` (inclusive) and `behavior` (GASP_* bits)."""
    var max_ppem: UInt16
    var behavior: UInt16


@fieldwise_init
struct Gasp(Copyable):
    var data: List[UInt8]
    var version: UInt16
    var num_ranges: UInt16

    @staticmethod
    def parse(data: List[UInt8]) raises -> Gasp:
        if len(data) < 4:
            raise Error("invalid gasp table")
        var version = u16_at(data, 0).value()
        if version > 1:
            raise Error("unsupported gasp format")
        var num_ranges = u16_at(data, 2).value()
        var required = Int(num_ranges) * 4 + 4
        if required > len(data):
            raise Error("invalid gasp table")
        return Gasp(data.copy(), version, num_ranges)

    def len(self) -> Int:
        return Int(self.num_ranges)

    def is_empty(self) -> Bool:
        return self.num_ranges == 0

    def get(self, index: Int) -> Optional[GaspRange]:
        if index >= Int(self.num_ranges) or index < 0:
            return None
        var off = 4 + index * 4
        var mp = u16_at(self.data, off)
        var bh = u16_at(self.data, off + 2)
        if not mp or not bh:
            return None
        return Optional[GaspRange](GaspRange(mp.value(), bh.value()))

    def behavior(self, ppem: UInt16) -> UInt16:
        for i in range(Int(self.num_ranges)):
            var r = self.get(i)
            if r:
                if ppem <= r.value().max_ppem:
                    return r.value().behavior
        return 0


def gasp_behavior(font: FontRef, ppem: UInt16) -> UInt16:
    """`gasp` behavior bitmask for `ppem`; 0 when the table is absent or malformed."""
    var data = font.table_data(TAG_GASP)
    if not data:
        return 0
    try:
        var g = Gasp.parse(data.value())
        return g.behavior(ppem)
    except:
        return 0
