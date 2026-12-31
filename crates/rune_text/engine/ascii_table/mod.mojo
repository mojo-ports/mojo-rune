# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/ascii_table/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small fail-closed ASCII shaping table for context-free Latin runs.

The table stores per-byte glyph IDs and base advances for printable ASCII. It is only safe to use
when the ShapePlan has no active GSUB, GPOS, AAT, or legacy-kern lookups. Fraction-only lookups
cannot activate for printable ASCII, and variable advances are included through HVAR when present.
Contextual OpenType tables, pair kerning, and UI punctuation tables are not represented here; plans
that can use any of them are rejected so callers keep the HarfBuzz path.
"""

from std.collections import Optional
from std.sys import size_of
from rune_font.be import Tag, round_f32_to_i32
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan

comptime ASCII_START: UInt8 = 0x20
comptime ASCII_COUNT: Int = 95
comptime FRACTION_FEATURE_MASK: UInt64 = 0x7


struct AsciiShapeTable(Copyable):
    var table_id: UInt64
    var glyphs: List[UInt16]
    var advances: List[Int32]
    var context_free: Bool

    def __init__(out self, table_id: UInt64):
        self.table_id = table_id
        self.glyphs = List[UInt16]()
        self.advances = List[Int32]()
        self.context_free = False
        for _ in range(ASCII_COUNT):
            self.glyphs.append(0)
            self.advances.append(0)

    @staticmethod
    def plan_is_context_free_latin(ref plan: ShapePlan) -> Bool:
        """Returns true only when shaping is a direct cmap/hmtx lookup for LTR Latin ASCII."""
        if plan.direction != Direction.Ltr or plan.script != Tag.new("latn"):
            return False
        if len(plan.ranged.ranged_tags) != 0:
            return False
        # Fraction lookups are safe for printable ASCII because their masks are only set when
        # the input contains U+2044, which this table's caller rejects. Any unmasked or non-
        # fraction lookup can alter glyphs or advances and therefore disables this table.
        for i in range(len(plan.gsub_lookups)):
            ref lookup = plan.gsub_lookups[i]
            if (
                lookup.mask != 0
                or lookup.feat_mask == 0
                or (lookup.feat_mask & ~FRACTION_FEATURE_MASK) != 0
            ):
                return False
        for i in range(len(plan.gpos_lookups)):
            ref lookup = plan.gpos_lookups[i]
            if (
                lookup.mask != 0
                or lookup.feat_mask == 0
                or (lookup.feat_mask & ~FRACTION_FEATURE_MASK) != 0
            ):
                return False
        if (
            plan.use_kerx
            or plan.kern_enabled
            or plan.use_legacy_kern
            or plan.use_morx_selected
        ):
            return False
        if plan.varied and plan.has_gvar_outlines and not plan.hvar:
            return False
        return True

    @staticmethod
    def try_build(
        font: FontRef, ref plan: ShapePlan, table_id: UInt64
    ) raises -> Optional[AsciiShapeTable]:
        """Builds exact cmap/hmtx entries only for plans without shaping or positioning lookups."""
        if not AsciiShapeTable.plan_is_context_free_latin(plan):
            return None
        var cmap = font.cmap()
        var hmtx = font.hmtx()
        var table = AsciiShapeTable(table_id)
        for i in range(ASCII_COUNT):
            var codepoint = UInt32(ASCII_START) + UInt32(i)
            var glyph = cmap.map_codepoint(codepoint)
            if not glyph:
                return None
            var advance = hmtx.advance(glyph.value())
            if not advance:
                return None
            var advance_units = Int32(advance.value())
            if plan.hvar:
                advance_units += round_f32_to_i32(
                    plan.hvar.value().advance_delta(glyph.value(), plan.coords)
                )
            table.set_entry(UInt8(codepoint), glyph.value(), advance_units)
        table.context_free = True
        return Optional[AsciiShapeTable](table^)

    def can_shape_plain_ascii(
        self, bytes: Span[UInt8, _], start: Int, end: Int
    ) -> Bool:
        """Admits only a whole printable-ASCII string with a verified context-free table."""
        if not self.context_free:
            return False
        if start < 0 or end > len(bytes) or start > end:
            return False
        for i in range(start, end):
            if bytes[i] < ASCII_START or bytes[i] > 0x7E:
                return False
        return True

    def heap_bytes(self) -> Int:
        """Heap bytes retained by this table's per-byte lookup arrays."""
        return (
            self.glyphs.capacity() * size_of[UInt16]()
            + self.advances.capacity() * size_of[Int32]()
        )

    def set_entry(mut self, b: UInt8, glyph: UInt16, advance: Int32):
        var i = Int(b) - Int(ASCII_START)
        self.glyphs[i] = glyph
        self.advances[i] = advance

    def glyph_id(self, b: UInt8) -> UInt16:
        return self.glyphs[Int(b) - Int(ASCII_START)]

    def base_x_advance(self, b: UInt8) -> Int32:
        return self.advances[Int(b) - Int(ASCII_START)]
