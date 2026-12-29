# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/ascii_table/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Minimal AsciiShapeTable: only what shaper/span_cache needs (table_id, per-byte glyph id and
unkerned advance for printable ASCII 0x20..0x7E). The full table (kerning, contexts, bounds,
audit) is step 43 and not ported yet."""

comptime ASCII_START: UInt8 = 0x20
comptime ASCII_COUNT: Int = 95


struct AsciiShapeTable(Copyable):
    var table_id: UInt64
    var glyphs: List[UInt16]
    var advances: List[Int32]

    def __init__(out self, table_id: UInt64):
        self.table_id = table_id
        self.glyphs = List[UInt16]()
        self.advances = List[Int32]()
        for _ in range(ASCII_COUNT):
            self.glyphs.append(0)
            self.advances.append(0)

    def set_entry(mut self, b: UInt8, glyph: UInt16, advance: Int32):
        var i = Int(b) - Int(ASCII_START)
        self.glyphs[i] = glyph
        self.advances[i] = advance

    def glyph_id(self, b: UInt8) -> UInt16:
        return self.glyphs[Int(b) - Int(ASCII_START)]

    def base_x_advance(self, b: UInt8) -> Int32:
        return self.advances[Int(b) - Int(ASCII_START)]
