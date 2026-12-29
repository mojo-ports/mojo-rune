# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/span_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded 64-entry LRU cache for closed minimal-context ASCII dirty spans, keyed by
(table_id, font_size_bits, bytes). Zeroization on drop is not modelled (no Drop semantics
needed in Mojo); clear_zeroize resets entries."""
from std.sys import size_of
from rune_font.shape_buffer import GlyphInfo, GlyphPosition
from rune_text.engine.ascii_table.mod import AsciiShapeTable, ASCII_START
from rune_text.engine.ascii_table.segment import MAX_CLOSED_SPAN_LEN

comptime SPAN_CACHE_CAP: Int = 64


struct CachedSpanCopy(Copyable):
    """Owned copy of a cached closed-span result."""
    var glyphs: List[GlyphInfo]
    var positions: List[GlyphPosition]

    def __init__(out self):
        self.glyphs = List[GlyphInfo]()
        self.positions = List[GlyphPosition]()


struct ShapedSpan(Copyable):
    """Cached copy or freshly shaped output; both expose the same slices (Fresh keeps lists)."""
    var is_cached: Bool
    var glyphs: List[GlyphInfo]
    var positions: List[GlyphPosition]

    def __init__(out self, var c: CachedSpanCopy):
        self.is_cached = True
        self.glyphs = c.glyphs.copy()
        self.positions = c.positions.copy()

    def __init__(out self, var glyphs: List[GlyphInfo], var positions: List[GlyphPosition]):
        self.is_cached = False
        self.glyphs = glyphs^
        self.positions = positions^


@fieldwise_init
struct CachedEntry(Copyable):
    var table_id: UInt64
    var font_size_bits: UInt32
    var stamp: UInt64
    var bytes: List[UInt8]
    var glyphs: List[GlyphInfo]
    var positions: List[GlyphPosition]

    def matches(self, table_id: UInt64, font_size_bits: UInt32, span_bytes: Span[UInt8, _]) -> Bool:
        if self.table_id != table_id or self.font_size_bits != font_size_bits:
            return False
        if len(self.bytes) != len(span_bytes):
            return False
        for i in range(len(span_bytes)):
            if self.bytes[i] != span_bytes[i]:
                return False
        return True


struct DirtySpanCache(Copyable):
    var entries: List[CachedEntry]
    var tick: UInt64

    def __init__(out self):
        self.entries = List[CachedEntry]()
        self.tick = 0

    def retained_bytes(self) -> Int:
        return self.entries.capacity() * size_of[CachedEntry]()

    def clear_zeroize(mut self):
        self.entries.clear()
        self.tick = 0

    def clear_and_shrink(mut self):
        self.entries = List[CachedEntry]()
        self.tick = 0

    def _next_tick(mut self) -> UInt64:
        self.tick += 1
        if self.tick == 0:
            for i in range(len(self.entries)):
                self.entries[i].stamp = 0
            self.tick = 1
        return self.tick

    def get(mut self, table_id: UInt64, font_size_bits: UInt32, span_bytes: Span[UInt8, _]) -> Optional[CachedSpanCopy]:
        var n = len(span_bytes)
        if n == 0 or n > MAX_CLOSED_SPAN_LEN:
            return None
        for i in range(len(self.entries)):
            if self.entries[i].matches(table_id, font_size_bits, span_bytes):
                var stamp = self._next_tick()
                self.entries[i].stamp = stamp
                var c = CachedSpanCopy()
                c.glyphs = self.entries[i].glyphs.copy()
                c.positions = self.entries[i].positions.copy()
                return c^
        return None

    def insert(
        mut self,
        table_id: UInt64,
        font_size_bits: UInt32,
        span_bytes: Span[UInt8, _],
        infos: List[GlyphInfo],
        positions: List[GlyphPosition],
    ):
        var n = len(span_bytes)
        var g = len(infos)
        if n == 0 or n > MAX_CLOSED_SPAN_LEN or g == 0 or g > MAX_CLOSED_SPAN_LEN or g != len(positions):
            return
        var stamp = self._next_tick()
        var bytes = List[UInt8]()
        for i in range(n):
            bytes.append(span_bytes[i])
        var entry = CachedEntry(table_id, font_size_bits, stamp, bytes^, infos.copy(), positions.copy())
        for i in range(len(self.entries)):
            if self.entries[i].matches(table_id, font_size_bits, span_bytes):
                self.entries[i] = entry^
                return
        if len(self.entries) < SPAN_CACHE_CAP:
            self.entries.append(entry^)
            return
        var victim = 0
        for i in range(1, len(self.entries)):
            if self.entries[i].stamp < self.entries[victim].stamp:
                victim = i
        self.entries[victim] = entry^


def verify_closed_span_guards(
    infos: List[GlyphInfo],
    positions: List[GlyphPosition],
    span_bytes: Span[UInt8, _],
    table: AsciiShapeTable,
) -> Bool:
    """Verifies both 1-byte guard endpoints of a closed minimal-context span."""
    var d_len = len(span_bytes)
    var g_len = len(infos)
    if d_len < 3 or g_len < 2 or g_len != len(positions):
        return False
    var b_l = span_bytes[0]
    var b_r = span_bytes[d_len - 1]
    if b_l < ASCII_START or b_r < ASCII_START:
        return False
    var il = infos[0]
    var pl = positions[0]
    var ir = infos[g_len - 1]
    var pr = positions[g_len - 1]
    return (
        il.cluster == 0
        and il.glyph_id == UInt32(table.glyph_id(b_l))
        and pl.x_offset == 0
        and pl.y_offset == 0
        and pl.y_advance == 0
        and ir.cluster == UInt32(d_len - 1)
        and ir.glyph_id == UInt32(table.glyph_id(b_r))
        and pr.x_offset == 0
        and pr.y_offset == 0
        and pr.y_advance == 0
        and pr.x_advance == table.base_x_advance(b_r)
    )
