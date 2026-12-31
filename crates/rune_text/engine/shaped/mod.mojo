# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaped.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact Stage-1 shaped paragraph records shared by the breaker and view layer.

Mojo stores these records in owned Lists rather than Rust Vec/Arc. The packed cluster and run
fields, overflow tables, logical-item ordering, and paragraph queries retain the upstream values.
"""

from std.collections import List
from std.math import abs
from std.sys import size_of
from rune_text.analyze_core import CharInfo
from rune_text.engine.spans import (
    SPAN_FLAG_OVERFLOW_WRAP,
    SPAN_FLAG_PRESERVE_WS,
    SPAN_FLAG_TEXT_WRAP,
    SpanStyleMetrics,
)
from rune_text.engine.unicode import Whitespace
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_fonts.collection import FamilyId
from rune_text_types.engine_types import (
    AlignmentBaseline,
    BaselineShift,
    BidiLevel,
    FontMetrics,
    InlineBox,
)
from rune_text_types.tt_locale import Synthesis
from rune_unicode.utf8 import utf8_len


comptime L1_ENTRY_X9_BIT: UInt32 = 0x8000_0000
comptime L1_ENTRY_INDEX_MASK: UInt32 = 0x7FFF_FFFF
comptime RUN_FLAG_HAS_MULTI_SPAN: UInt16 = 1
comptime RUN_FLAG_IS_EMOJI: UInt16 = 2
comptime RUN_FLAG_IS_CJK: UInt16 = 4
comptime RUN_FLAG_HAS_MARK_POS: UInt16 = 8
comptime CF_WS_MASK: UInt16 = 0b0000_0111
comptime CF_INLINE_GLYPH: UInt16 = 1 << 3
comptime CF_SOFT_WRAP_BEFORE: UInt16 = 1 << 4
comptime CF_WORD_BOUNDARY: UInt16 = 1 << 5
comptime CF_LIGATURE_CONT: UInt16 = 1 << 6
comptime CF_GRAPHEME_START: UInt16 = 1 << 7
comptime CF_GLYPH_LEN_SHIFT: Int = 8


@fieldwise_init
struct Glyph(Copyable, Equatable, ImplicitlyCopyable):
    var id: UInt32
    var x: Float32
    var y: Float32
    var advance: Float32


@fieldwise_init
struct ShapedCluster(Copyable, ImplicitlyCopyable):
    var byte_start: UInt32
    var advance: Float32
    var glyph_data: UInt32
    var flags: UInt16
    var byte_len: UInt16

    @staticmethod
    def new(
        byte_start: UInt32,
        byte_len: UInt16,
        advance: Float32,
        glyph_data: UInt32,
        glyph_len: UInt8,
        inline_glyph: Bool,
        whitespace: Whitespace,
        soft_wrap_before: Bool,
        word_boundary: Bool,
        ligature_cont: Bool,
        grapheme_start: Bool,
    ) -> ShapedCluster:
        var flags = UInt16(whitespace.to_bits())
        if inline_glyph:
            flags |= CF_INLINE_GLYPH
        if soft_wrap_before:
            flags |= CF_SOFT_WRAP_BEFORE
        if word_boundary:
            flags |= CF_WORD_BOUNDARY
        if ligature_cont:
            flags |= CF_LIGATURE_CONT
        if grapheme_start:
            flags |= CF_GRAPHEME_START
        flags |= UInt16(glyph_len) << UInt16(CF_GLYPH_LEN_SHIFT)
        return ShapedCluster(byte_start, advance, glyph_data, flags, byte_len)

    def whitespace(self) -> Whitespace:
        return Whitespace.from_bits(UInt8(self.flags & CF_WS_MASK))

    def is_inline_glyph(self) -> Bool:
        return (self.flags & CF_INLINE_GLYPH) != 0

    def is_soft_wrap_before(self) -> Bool:
        return (self.flags & CF_SOFT_WRAP_BEFORE) != 0

    def is_word_boundary(self) -> Bool:
        return (self.flags & CF_WORD_BOUNDARY) != 0

    def is_ligature_cont(self) -> Bool:
        return (self.flags & CF_LIGATURE_CONT) != 0

    def is_grapheme_start(self) -> Bool:
        return (self.flags & CF_GRAPHEME_START) != 0

    def glyph_len(self) -> Int:
        return Int(self.flags >> UInt16(CF_GLYPH_LEN_SHIFT))

    def is_hard_line_break(self) -> Bool:
        return self.whitespace() == Whitespace.Newline

    def is_space_or_nbsp(self) -> Bool:
        return self.whitespace().is_space_or_nbsp()


@fieldwise_init
struct ShapedFace(Movable):
    var blob: FontBlob
    var index: UInt32
    var synthesis: Synthesis
    var family: Optional[FamilyId]


enum L1Class(Copyable, Equatable, ImplicitlyCopyable):
    case Other
    case Resettable
    case X9Transparent


@fieldwise_init
struct ShapedRun(Copyable, ImplicitlyCopyable):
    var byte_start: UInt32
    var byte_end: UInt32
    var cluster_start: UInt32
    var cluster_end: UInt32
    var glyph_start: UInt32
    var glyph_end: UInt32
    var face_id: UInt32
    var span_id: UInt32
    var font_size: Float32
    var advance: Float32
    var mono_shift_px: Float32
    var metrics_index: UInt32
    var coords_start: UInt16
    var coords_len: UInt16
    var bidi_level: BidiLevel
    var synth_bold: Bool
    var flags: UInt16

    def byte_range(self) -> Tuple[UInt32, UInt32]:
        return (self.byte_start, self.byte_end)

    def cluster_range(self) -> Tuple[UInt32, UInt32]:
        return (self.cluster_start, self.cluster_end)

    def is_rtl(self) -> Bool:
        return self.bidi_level.is_rtl()

    def has_multi_span(self) -> Bool:
        return (self.flags & RUN_FLAG_HAS_MULTI_SPAN) != 0

    def is_emoji(self) -> Bool:
        return (self.flags & RUN_FLAG_IS_EMOJI) != 0

    def is_cjk(self) -> Bool:
        return (self.flags & RUN_FLAG_IS_CJK) != 0

    def has_mark_pos(self) -> Bool:
        return (self.flags & RUN_FLAG_HAS_MARK_POS) != 0


@fieldwise_init
struct ShapedInlineBox(Copyable, ImplicitlyCopyable):
    var inline_box: InlineBox
    var bidi_level: BidiLevel
    var span_id: UInt32
    var ascent: Float32
    var descent: Float32
    var baseline_offset: Float32


union LogicalItem(Copyable, ImplicitlyCopyable):
    case TextRun(UInt32)
    case InlineBox(UInt32)


struct ShapedRare(Movable):
    var cluster_style_indices: List[UInt32]
    var ligature_advances: List[Tuple[UInt32, Float32]]
    var large_cluster_byte_lens: List[Tuple[UInt32, UInt32]]
    var large_cluster_glyph_lens: List[Tuple[UInt32, UInt32]]
    var large_run_coords: List[Tuple[UInt32, UInt32, UInt32]]
    var logical_items: List[LogicalItem]

    def __init__(out self):
        self.cluster_style_indices = List[UInt32]()
        self.ligature_advances = List[Tuple[UInt32, Float32]]()
        self.large_cluster_byte_lens = List[Tuple[UInt32, UInt32]]()
        self.large_cluster_glyph_lens = List[Tuple[UInt32, UInt32]]()
        self.large_run_coords = List[Tuple[UInt32, UInt32, UInt32]]()
        self.logical_items = List[LogicalItem]()

    def is_empty(self) -> Bool:
        return (
            len(self.cluster_style_indices) == 0
            and len(self.ligature_advances) == 0
            and len(self.large_cluster_byte_lens) == 0
            and len(self.large_cluster_glyph_lens) == 0
            and len(self.large_run_coords) == 0
            and len(self.logical_items) == 0
        )

    def clear(mut self):
        self.cluster_style_indices.clear()
        self.ligature_advances.clear()
        self.large_cluster_byte_lens.clear()
        self.large_cluster_glyph_lens.clear()
        self.large_run_coords.clear()
        self.logical_items.clear()

    def has_storage(self) -> Bool:
        return (
            self.cluster_style_indices.capacity() > 0
            or self.ligature_advances.capacity() > 0
            or self.large_cluster_byte_lens.capacity() > 0
            or self.large_cluster_glyph_lens.capacity() > 0
            or self.large_run_coords.capacity() > 0
            or self.logical_items.capacity() > 0
        )

    def take_reuse_lists(
        mut self,
        mut cluster_style_indices: List[UInt32],
        mut ligature_advances: List[Tuple[UInt32, Float32]],
        mut large_cluster_byte_lens: List[Tuple[UInt32, UInt32]],
        mut large_cluster_glyph_lens: List[Tuple[UInt32, UInt32]],
        mut large_run_coords: List[Tuple[UInt32, UInt32, UInt32]],
        mut logical_items: List[LogicalItem],
    ):
        """Transfer rare-list storage into empty builder lists and leave this value valid."""
        cluster_style_indices = self.cluster_style_indices^
        self.cluster_style_indices = List[UInt32]()
        ligature_advances = self.ligature_advances^
        self.ligature_advances = List[Tuple[UInt32, Float32]]()
        large_cluster_byte_lens = self.large_cluster_byte_lens^
        self.large_cluster_byte_lens = List[Tuple[UInt32, UInt32]]()
        large_cluster_glyph_lens = self.large_cluster_glyph_lens^
        self.large_cluster_glyph_lens = List[Tuple[UInt32, UInt32]]()
        large_run_coords = self.large_run_coords^
        self.large_run_coords = List[Tuple[UInt32, UInt32, UInt32]]()
        logical_items = self.logical_items^
        self.logical_items = List[LogicalItem]()

    def heap_bytes(self) -> Int:
        var total = self.cluster_style_indices.capacity() * size_of[UInt32]()
        total += self.ligature_advances.capacity() * size_of[Tuple[UInt32, Float32]]()
        total += self.large_cluster_byte_lens.capacity() * size_of[Tuple[UInt32, UInt32]]()
        total += self.large_cluster_glyph_lens.capacity() * size_of[Tuple[UInt32, UInt32]]()
        total += self.large_run_coords.capacity() * size_of[Tuple[UInt32, UInt32, UInt32]]()
        total += self.logical_items.capacity() * size_of[LogicalItem]()
        return total


struct ShapedParagraph(Movable):
    var text_len: UInt32
    var base_level: BidiLevel
    var quantize: Bool
    var has_notdef: Bool
    var runs: List[ShapedRun]
    var clusters: List[ShapedCluster]
    var glyphs: List[Glyph]
    var faces: List[ShapedFace]
    var font_metrics: List[FontMetrics]
    var normalized_coords: List[Int16]
    var span_metrics: List[SpanStyleMetrics]
    var span_flags: List[UInt8]
    var style_span_ids: List[UInt32]
    var run_style_indices: List[UInt32]
    var para_base_levels: List[Tuple[UInt32, BidiLevel]]
    var isolate_events: List[Tuple[UInt32, Int8]]
    var inline_boxes: List[ShapedInlineBox]
    var l1_resettable_clusters: List[UInt32]
    var rare: Optional[ShapedRare]

    def __init__(
        out self, text_len: UInt32 = 0, base_level: BidiLevel = BidiLevel(0), quantize: Bool = False
    ):
        self.text_len = text_len
        self.base_level = base_level
        self.quantize = quantize
        self.has_notdef = False
        self.runs = List[ShapedRun]()
        self.clusters = List[ShapedCluster]()
        self.glyphs = List[Glyph]()
        self.faces = List[ShapedFace]()
        self.font_metrics = List[FontMetrics]()
        self.normalized_coords = List[Int16]()
        self.span_metrics = List[SpanStyleMetrics]()
        self.span_flags = List[UInt8]()
        self.style_span_ids = List[UInt32]()
        self.run_style_indices = List[UInt32]()
        self.para_base_levels = List[Tuple[UInt32, BidiLevel]]()
        self.isolate_events = List[Tuple[UInt32, Int8]]()
        self.inline_boxes = List[ShapedInlineBox]()
        self.l1_resettable_clusters = List[UInt32]()
        self.rare = None

    @staticmethod
    def empty() -> ShapedParagraph:
        return ShapedParagraph()

    def clear(mut self):
        self.text_len = 0
        self.base_level = BidiLevel(0)
        self.quantize = False
        self.has_notdef = False
        self.runs.clear()
        self.clusters.clear()
        self.glyphs.clear()
        self.faces.clear()
        self.font_metrics.clear()
        self.normalized_coords.clear()
        self.span_metrics.clear()
        self.span_flags.clear()
        self.style_span_ids.clear()
        self.run_style_indices.clear()
        self.para_base_levels.clear()
        self.isolate_events.clear()
        self.inline_boxes.clear()
        self.l1_resettable_clusters.clear()
        if self.rare:
            self.rare.value().clear()

    def logical_item_count(self) -> Int:
        if self.rare and len(self.rare.value().logical_items) != 0:
            return len(self.rare.value().logical_items)
        if len(self.inline_boxes) == 0:
            return len(self.runs)
        return 0

    def logical_item(self, idx: Int) -> LogicalItem:
        if self.rare and len(self.rare.value().logical_items) != 0:
            return self.rare.value().logical_items[idx]
        return LogicalItem.TextRun(UInt32(idx))

    def cluster_style_index(self, run_idx: Int, cluster_idx: Int) -> UInt32:
        if self.rare and len(self.rare.value().cluster_style_indices) != 0:
            return self.rare.value().cluster_style_indices[cluster_idx]
        if run_idx < len(self.run_style_indices):
            return self.run_style_indices[run_idx]
        return 0

    def caller_span_id(self, style_index: UInt32) -> UInt32:
        if Int(style_index) < len(self.style_span_ids):
            return self.style_span_ids[Int(style_index)]
        return style_index

    def cluster_byte_len(self, cluster_idx: Int) -> Int:
        var raw = Int(self.clusters[cluster_idx].byte_len)
        if raw < 0xFFFF or not self.rare:
            return raw
        for item in self.rare.value().large_cluster_byte_lens:
            if Int(item[0]) == cluster_idx:
                return Int(item[1])
        return raw

    def cluster_byte_range(self, cluster_idx: Int) -> Tuple[UInt32, UInt32]:
        var start = self.clusters[cluster_idx].byte_start
        return (start, start + UInt32(self.cluster_byte_len(cluster_idx)))

    def cluster_glyph_len(self, cluster_idx: Int) -> Int:
        var cluster = self.clusters[cluster_idx]
        if cluster.is_inline_glyph():
            return 1
        var raw = cluster.glyph_len()
        if raw < 0xFF or not self.rare:
            return raw
        for item in self.rare.value().large_cluster_glyph_lens:
            if Int(item[0]) == cluster_idx:
                return Int(item[1])
        return raw

    def run_coords(self, run_idx: Int) -> List[Int16]:
        var run = self.runs[run_idx]
        var start = Int(run.coords_start)
        var count = Int(run.coords_len)
        if run.coords_start == 0xFFFF and self.rare:
            for item in self.rare.value().large_run_coords:
                if Int(item[0]) == run_idx:
                    start = Int(item[1])
                    count = Int(item[2])
                    break
        var coords = List[Int16]()
        for i in range(start, min(start + count, len(self.normalized_coords))):
            coords.append(self.normalized_coords[i])
        return coords^

    def paragraph_level_at_byte(self, byte_offset: UInt32) -> BidiLevel:
        var level = self.base_level
        for item in self.para_base_levels:
            if item[0] > byte_offset:
                break
            level = item[1]
        return level

    def l1_class(self, cluster_idx: Int) -> L1Class:
        var ws = self.clusters[cluster_idx].whitespace()
        if (
            ws == Whitespace.Space
            or ws == Whitespace.IdeographicSpace
            or ws == Whitespace.Tab
            or ws == Whitespace.Newline
            or ws == Whitespace.ControlWhitespace
        ):
            return L1Class.Resettable
        if ws == Whitespace.NoBreakSpace:
            return L1Class.Other
        if len(self.l1_resettable_clusters) == 0:
            return L1Class.Other
        for entry in self.l1_resettable_clusters:
            if (entry & L1_ENTRY_INDEX_MASK) == UInt32(cluster_idx):
                if (entry & L1_ENTRY_X9_BIT) != 0:
                    return L1Class.X9Transparent
                return L1Class.Resettable
        return L1Class.Other

    def is_l1_resettable(self, cluster_idx: Int) -> Bool:
        return self.l1_class(cluster_idx) == L1Class.Resettable

    def atom_raw_advance(self, start: Int, end: Int) -> Float32:
        if end - start == 1:
            return self.clusters[start].advance
        if self.rare:
            for item in self.rare.value().ligature_advances:
                if Int(item[0]) == start:
                    return item[1]
        var cluster = self.clusters[start]
        if cluster.is_inline_glyph():
            return cluster.advance
        var glyph_end = Int(cluster.glyph_data) + self.cluster_glyph_len(start)
        var total = Float32(0.0)
        for i in range(Int(cluster.glyph_data), min(glyph_end, len(self.glyphs))):
            total += self.glyphs[i].advance
        return total

    def span_text_wrap(self, style_idx: UInt32) -> Bool:
        if Int(style_idx) >= len(self.span_flags):
            return True
        return (self.span_flags[Int(style_idx)] & SPAN_FLAG_TEXT_WRAP) != 0

    def span_overflow_wrap(self, style_idx: UInt32) -> Bool:
        if Int(style_idx) >= len(self.span_flags):
            return False
        return (self.span_flags[Int(style_idx)] & SPAN_FLAG_OVERFLOW_WRAP) != 0

    def span_preserve_ws(self, style_idx: UInt32) -> Bool:
        if Int(style_idx) >= len(self.span_flags):
            return True
        return (self.span_flags[Int(style_idx)] & SPAN_FLAG_PRESERVE_WS) != 0

    def heap_bytes(self) -> Int:
        var total = self.runs.capacity() * size_of[ShapedRun]()
        total += self.clusters.capacity() * size_of[ShapedCluster]()
        total += self.glyphs.capacity() * size_of[Glyph]()
        total += self.faces.capacity() * size_of[ShapedFace]()
        total += self.font_metrics.capacity() * size_of[FontMetrics]()
        total += self.normalized_coords.capacity() * size_of[Int16]()
        total += self.span_metrics.capacity() * size_of[SpanStyleMetrics]()
        total += self.span_flags.capacity() * size_of[UInt8]()
        total += self.style_span_ids.capacity() * size_of[UInt32]()
        total += self.run_style_indices.capacity() * size_of[UInt32]()
        total += self.para_base_levels.capacity() * size_of[Tuple[UInt32, BidiLevel]]()
        total += self.isolate_events.capacity() * size_of[Tuple[UInt32, Int8]]()
        total += self.inline_boxes.capacity() * size_of[ShapedInlineBox]()
        total += self.l1_resettable_clusters.capacity() * size_of[UInt32]()
        if self.rare:
            total += self.rare.value().heap_bytes()
        return total


struct ShapedParagraphBuilder(Movable):
    """Mutable Stage-1 arrays finalized into one shaped paragraph."""

    var text_len: UInt32
    var base_level: BidiLevel
    var quantize: Bool
    var has_notdef: Bool
    var runs: List[ShapedRun]
    var run_style_indices: List[UInt32]
    var clusters: List[ShapedCluster]
    var glyphs: List[Glyph]
    var faces: List[ShapedFace]
    var font_metrics: List[FontMetrics]
    var normalized_coords: List[Int16]
    var span_metrics: List[SpanStyleMetrics]
    var span_flags: List[UInt8]
    var style_span_ids: List[UInt32]
    var cluster_style_indices: List[UInt32]
    var has_multi_span_cluster: Bool
    var expected_clusters: UInt32
    var ligature_advances: List[Tuple[UInt32, Float32]]
    var large_cluster_byte_lens: List[Tuple[UInt32, UInt32]]
    var large_cluster_glyph_lens: List[Tuple[UInt32, UInt32]]
    var large_run_coords: List[Tuple[UInt32, UInt32, UInt32]]
    var para_base_levels: List[Tuple[UInt32, BidiLevel]]
    var l1_resettable_clusters: List[UInt32]
    var isolate_events: List[Tuple[UInt32, Int8]]
    var recycled_inline_boxes: List[ShapedInlineBox]
    var recycled_logical_items: List[LogicalItem]

    def __init__(out self, text_len: UInt32, base_level: BidiLevel, quantize: Bool):
        self.text_len = text_len
        self.base_level = base_level
        self.quantize = quantize
        self.has_notdef = False
        self.runs = List[ShapedRun]()
        self.run_style_indices = List[UInt32]()
        self.clusters = List[ShapedCluster]()
        self.glyphs = List[Glyph]()
        self.faces = List[ShapedFace]()
        self.font_metrics = List[FontMetrics]()
        self.normalized_coords = List[Int16]()
        self.span_metrics = List[SpanStyleMetrics]()
        self.span_flags = List[UInt8]()
        self.style_span_ids = List[UInt32]()
        self.cluster_style_indices = List[UInt32]()
        self.has_multi_span_cluster = False
        self.expected_clusters = 0
        self.ligature_advances = List[Tuple[UInt32, Float32]]()
        self.large_cluster_byte_lens = List[Tuple[UInt32, UInt32]]()
        self.large_cluster_glyph_lens = List[Tuple[UInt32, UInt32]]()
        self.large_run_coords = List[Tuple[UInt32, UInt32, UInt32]]()
        self.para_base_levels = List[Tuple[UInt32, BidiLevel]]()
        self.l1_resettable_clusters = List[UInt32]()
        self.isolate_events = List[Tuple[UInt32, Int8]]()
        self.recycled_inline_boxes = List[ShapedInlineBox]()
        self.recycled_logical_items = List[LogicalItem]()

    @staticmethod
    def new(text_len: UInt32, base_level: BidiLevel, quantize: Bool) -> ShapedParagraphBuilder:
        return ShapedParagraphBuilder(text_len, base_level, quantize)

    @staticmethod
    def reuse(
        var paragraph: ShapedParagraph,
        text_len: UInt32,
        base_level: BidiLevel,
        quantize: Bool,
    ) -> ShapedParagraphBuilder:
        """Reset an owned paragraph and transfer its list storage into a new builder."""
        paragraph.clear()
        var recycled_rare = paragraph.rare^
        paragraph.rare = None
        var builder = ShapedParagraphBuilder(text_len, base_level, quantize)
        builder.runs = paragraph.runs^
        paragraph.runs = List[ShapedRun]()
        builder.run_style_indices = paragraph.run_style_indices^
        paragraph.run_style_indices = List[UInt32]()
        builder.clusters = paragraph.clusters^
        paragraph.clusters = List[ShapedCluster]()
        builder.glyphs = paragraph.glyphs^
        paragraph.glyphs = List[Glyph]()
        builder.faces = paragraph.faces^
        paragraph.faces = List[ShapedFace]()
        builder.font_metrics = paragraph.font_metrics^
        paragraph.font_metrics = List[FontMetrics]()
        builder.normalized_coords = paragraph.normalized_coords^
        paragraph.normalized_coords = List[Int16]()
        builder.span_metrics = paragraph.span_metrics^
        paragraph.span_metrics = List[SpanStyleMetrics]()
        builder.span_flags = paragraph.span_flags^
        paragraph.span_flags = List[UInt8]()
        builder.style_span_ids = paragraph.style_span_ids^
        paragraph.style_span_ids = List[UInt32]()
        builder.para_base_levels = paragraph.para_base_levels^
        paragraph.para_base_levels = List[Tuple[UInt32, BidiLevel]]()
        builder.isolate_events = paragraph.isolate_events^
        paragraph.isolate_events = List[Tuple[UInt32, Int8]]()
        builder.l1_resettable_clusters = paragraph.l1_resettable_clusters^
        paragraph.l1_resettable_clusters = List[UInt32]()
        if recycled_rare:
            recycled_rare.value().take_reuse_lists(
                builder.cluster_style_indices,
                builder.ligature_advances,
                builder.large_cluster_byte_lens,
                builder.large_cluster_glyph_lens,
                builder.large_run_coords,
                builder.recycled_logical_items,
            )
        builder.recycled_inline_boxes = paragraph.inline_boxes^
        paragraph.inline_boxes = List[ShapedInlineBox]()
        return builder^

    def push_cluster_style(
        mut self,
        track_styles: Bool,
        cluster_idx: Int,
        run_style_idx: UInt32,
        cluster_style_idx: UInt32,
        mut run_multi_span: Bool,
    ):
        if cluster_style_idx != run_style_idx:
            run_multi_span = True
            if not self.has_multi_span_cluster:
                if track_styles:
                    self.enable_cluster_styles(cluster_idx, run_style_idx)
                else:
                    self.has_multi_span_cluster = True
        if track_styles and self.has_multi_span_cluster:
            self.cluster_style_indices.append(cluster_style_idx)

    def enable_cluster_styles(mut self, cur_clusters: Int, cur_run_style: UInt32):
        """Backfill completed runs and the active run before recording per-cluster styles."""
        for ri in range(len(self.runs)):
            var end = Int(self.runs[ri].cluster_end)
            var style = UInt32(0)
            if ri < len(self.run_style_indices):
                style = self.run_style_indices[ri]
            while len(self.cluster_style_indices) < end:
                self.cluster_style_indices.append(style)
        while len(self.cluster_style_indices) < cur_clusters:
            self.cluster_style_indices.append(cur_run_style)
        self.has_multi_span_cluster = True

    def _cluster_byte_len(self, cluster_idx: Int) -> Int:
        var raw = Int(self.clusters[cluster_idx].byte_len)
        if raw < 0xFFFF:
            return raw
        for item in self.large_cluster_byte_lens:
            if Int(item[0]) == cluster_idx:
                return Int(item[1])
        return raw

    def _snap_box_index(self, raw: Int) -> Int:
        var index = max(0, min(raw, Int(self.text_len)))
        if index == 0 or index == Int(self.text_len) or len(self.clusters) == 0:
            return index
        var cluster_idx = -1
        for i in range(len(self.clusters)):
            if Int(self.clusters[i].byte_start) > index:
                break
            cluster_idx = i
        if cluster_idx < 0:
            return 0
        var cluster = self.clusters[cluster_idx]
        var end = Int(cluster.byte_start) + self._cluster_byte_len(cluster_idx)
        if index >= end:
            return end
        while cluster_idx > 0 and not self.clusters[cluster_idx].is_grapheme_start():
            cluster_idx -= 1
        return Int(self.clusters[cluster_idx].byte_start)

    def intern_face(mut self, var face: ShapedFace) -> UInt32:
        for i in range(len(self.faces)):
            if (
                self.faces[i].blob.id() == face.blob.id()
                and self.faces[i].index == face.index
                and self.faces[i].synthesis.var0.tag == face.synthesis.var0.tag
                and self.faces[i].synthesis.var0.value == face.synthesis.var0.value
                and self.faces[i].synthesis.var1.tag == face.synthesis.var1.tag
                and self.faces[i].synthesis.var1.value == face.synthesis.var1.value
                and self.faces[i].synthesis.var2.tag == face.synthesis.var2.tag
                and self.faces[i].synthesis.var2.value == face.synthesis.var2.value
                and self.faces[i].synthesis.len == face.synthesis.len
                and self.faces[i].synthesis._embolden == face.synthesis._embolden
                and self.faces[i].synthesis._skew == face.synthesis._skew
            ):
                return UInt32(i)
        var id = UInt32(len(self.faces))
        self.faces.append(face^)
        return id

    def intern_metrics(mut self, metrics: FontMetrics) -> UInt32:
        for i in range(len(self.font_metrics)):
            var old = self.font_metrics[i]
            if (
                old.ascent == metrics.ascent
                and old.descent == metrics.descent
                and old.leading == metrics.leading
                and old.underline_offset == metrics.underline_offset
                and old.underline_size == metrics.underline_size
                and old.strikethrough_offset == metrics.strikethrough_offset
                and old.strikethrough_size == metrics.strikethrough_size
                and old.cap_height == metrics.cap_height
                and old.x_height == metrics.x_height
            ):
                return UInt32(i)
        var id = UInt32(len(self.font_metrics))
        self.font_metrics.append(metrics)
        return id

    def push_coords(mut self, run_idx: UInt32, coords: Span[Int16, _]) -> Tuple[UInt16, UInt16]:
        var start = len(self.normalized_coords)
        var n = len(coords)
        for coord in coords:
            self.normalized_coords.append(coord)
        if start < 0xFFFF and n <= 0xFFFF:
            return (UInt16(start), UInt16(n))
        self.large_run_coords.append((run_idx, UInt32(start), UInt32(n)))
        return (UInt16(0xFFFF), UInt16(0))

    def finish(mut self, boxes: Span[InlineBox, _]) -> ShapedParagraph:
        var ordered_boxes = List[InlineBox]()
        for box in boxes:
            var snapped = box
            snapped.index = self._snap_box_index(box.index)
            var insert_at = len(ordered_boxes)
            while insert_at > 0 and ordered_boxes[insert_at - 1].index > snapped.index:
                insert_at -= 1
            ordered_boxes.append(snapped)
            for i in range(len(ordered_boxes) - 1, insert_at, -1):
                ordered_boxes[i] = ordered_boxes[i - 1]
            ordered_boxes[insert_at] = snapped

        return self._finish_ordered(ordered_boxes)

    def _finish_ordered(
        mut self, ordered_boxes: List[InlineBox]
    ) -> ShapedParagraph:
        var out = ShapedParagraph(self.text_len, self.base_level, self.quantize)
        out.has_notdef = self.has_notdef
        out.runs = self.runs^
        self.runs = List[ShapedRun]()
        out.run_style_indices = self.run_style_indices^
        self.run_style_indices = List[UInt32]()
        out.clusters = self.clusters^
        self.clusters = List[ShapedCluster]()
        out.glyphs = self.glyphs^
        self.glyphs = List[Glyph]()
        out.faces = self.faces^
        self.faces = List[ShapedFace]()
        out.font_metrics = self.font_metrics^
        self.font_metrics = List[FontMetrics]()
        out.normalized_coords = self.normalized_coords^
        self.normalized_coords = List[Int16]()
        out.span_metrics = self.span_metrics^
        self.span_metrics = List[SpanStyleMetrics]()
        out.span_flags = self.span_flags^
        self.span_flags = List[UInt8]()
        out.style_span_ids = self.style_span_ids^
        self.style_span_ids = List[UInt32]()
        out.para_base_levels = self.para_base_levels^
        self.para_base_levels = List[Tuple[UInt32, BidiLevel]]()
        out.isolate_events = self.isolate_events^
        self.isolate_events = List[Tuple[UInt32, Int8]]()
        out.l1_resettable_clusters = self.l1_resettable_clusters^
        self.l1_resettable_clusters = List[UInt32]()
        var rare = ShapedRare()
        rare.cluster_style_indices = self.cluster_style_indices^
        self.cluster_style_indices = List[UInt32]()
        rare.ligature_advances = self.ligature_advances^
        self.ligature_advances = List[Tuple[UInt32, Float32]]()
        rare.large_cluster_byte_lens = self.large_cluster_byte_lens^
        self.large_cluster_byte_lens = List[Tuple[UInt32, UInt32]]()
        rare.large_cluster_glyph_lens = self.large_cluster_glyph_lens^
        self.large_cluster_glyph_lens = List[Tuple[UInt32, UInt32]]()
        rare.large_run_coords = self.large_run_coords^
        self.large_run_coords = List[Tuple[UInt32, UInt32, UInt32]]()
        rare.logical_items = self.recycled_logical_items^
        self.recycled_logical_items = List[LogicalItem]()
        out.inline_boxes = self.recycled_inline_boxes^
        self.recycled_inline_boxes = List[ShapedInlineBox]()
        if len(ordered_boxes) == 0 and rare.is_empty() and not rare.has_storage():
            out.rare = None
        else:
            var bi = 0
            for ri in range(len(out.runs)):
                var previous_level = out.base_level
                if ri > 0:
                    previous_level = out.runs[ri - 1].bidi_level
                var byte_at = out.runs[ri].byte_start
                while bi < len(ordered_boxes) and UInt32(ordered_boxes[bi].index) <= byte_at:
                    out.inline_boxes.append(
                        _place_inline_box(
                            ordered_boxes[bi], previous_level, out.span_metrics, out.quantize
                        )
                    )
                    if not ordered_boxes[bi].is_transparent_overlay():
                        rare.logical_items.append(LogicalItem.InlineBox(UInt32(bi)))
                    bi += 1
                rare.logical_items.append(LogicalItem.TextRun(UInt32(ri)))
            var last_level = out.base_level
            if len(out.runs) > 0:
                last_level = out.runs[len(out.runs) - 1].bidi_level
            while bi < len(ordered_boxes):
                out.inline_boxes.append(
                    _place_inline_box(ordered_boxes[bi], last_level, out.span_metrics, out.quantize)
                )
                if len(out.runs) == 0 or not ordered_boxes[bi].is_transparent_overlay():
                    rare.logical_items.append(LogicalItem.InlineBox(UInt32(bi)))
                bi += 1
            out.rare = Optional[ShapedRare](rare^)
        return out^

    def finish_with_graphemes(
        mut self,
        text: String,
        infos: Span[CharInfo, _],
        boxes: Span[InlineBox, _],
    ) -> ShapedParagraph:
        """Snap box offsets to UAX #29 grapheme starts before stable byte-order interleave."""
        assert self.text_len == UInt32(text.byte_length())
        var text_bytes = text.as_bytes()
        var scalar_count = 0
        var scan_byte = 0
        while scan_byte < len(text_bytes):
            scan_byte += utf8_len(text_bytes[scan_byte])
            scalar_count += 1
        assert scalar_count == len(infos)
        var order = List[Tuple[Int, Int]]()
        var snapped_offsets = List[Int]()
        for box_idx in range(len(boxes)):
            snapped_offsets.append(0)
            var offset = max(0, min(boxes[box_idx].index, len(text_bytes)))
            var insert_at = len(order)
            while insert_at > 0 and order[insert_at - 1][0] > offset:
                insert_at -= 1
            order.append((offset, box_idx))
            for i in range(len(order) - 1, insert_at, -1):
                order[i] = order[i - 1]
            order[insert_at] = (offset, box_idx)

        var order_idx = 0
        var byte_at = 0
        var info_idx = 0
        var grapheme_start = 0
        while byte_at < len(text_bytes):
            while order_idx < len(order) and order[order_idx][0] < byte_at:
                snapped_offsets[order[order_idx][1]] = grapheme_start
                order_idx += 1
            if info_idx == 0 or infos[info_idx].is_grapheme_start():
                grapheme_start = byte_at
            while order_idx < len(order) and order[order_idx][0] == byte_at:
                snapped_offsets[order[order_idx][1]] = grapheme_start
                order_idx += 1
            byte_at += utf8_len(text_bytes[byte_at])
            info_idx += 1
        while order_idx < len(order):
            var raw = order[order_idx][0]
            if raw >= len(text_bytes):
                snapped_offsets[order[order_idx][1]] = len(text_bytes)
            else:
                snapped_offsets[order[order_idx][1]] = grapheme_start
            order_idx += 1

        var ordered_boxes = List[InlineBox]()
        for box_idx in range(len(boxes)):
            var copy = boxes[box_idx]
            copy.index = snapped_offsets[box_idx]
            var insert_at = len(ordered_boxes)
            while insert_at > 0 and ordered_boxes[insert_at - 1].index > copy.index:
                insert_at -= 1
            ordered_boxes.append(copy)
            for i in range(len(ordered_boxes) - 1, insert_at, -1):
                ordered_boxes[i] = ordered_boxes[i - 1]
            ordered_boxes[insert_at] = copy
        return self._finish_ordered(ordered_boxes)


def _round_away(x: Float32) -> Float32:
    if x != x or abs(x) >= Float32(2147483648.0):
        return x
    if x == 0.0:
        return x
    var magnitude = abs(x)
    var rounded = Float32(Int(magnitude))
    if magnitude - rounded >= 0.5:
        rounded += 1.0
    if x < 0.0:
        return -rounded
    return rounded


def _place_inline_box(
    box: InlineBox,
    bidi_level: BidiLevel,
    span_metrics: List[SpanStyleMetrics],
    quantize: Bool,
) -> ShapedInlineBox:
    var ascent = box.height
    if box.baseline:
        ascent = box.baseline.value()
    var descent = box.height - ascent
    var parent = SpanStyleMetrics.default()
    if len(span_metrics) > 0:
        parent = span_metrics[0]
    var align_shift = Float32(0.0)
    match box.vertical_align.alignment:
        case AlignmentBaseline.TextTop:
            align_shift = parent.ascent - ascent
        case AlignmentBaseline.TextBottom:
            align_shift = descent - parent.descent
        case AlignmentBaseline.Middle:
            align_shift = (parent.ascent * 0.56) / 2.0 - (ascent - descent) / 2.0
        case _:
            pass
    var base_shift = Float32(0.0)
    match box.vertical_align.shift:
        case BaselineShift.Length(length):
            base_shift = length
        case BaselineShift.Sub():
            base_shift = -(parent.ascent / 4.0)
        case BaselineShift.Super():
            base_shift = parent.ascent / 2.5
        case _:
            pass
    var baseline_offset = parent.baseline_offset + align_shift + base_shift
    if quantize:
        baseline_offset = _round_away(baseline_offset)
    return ShapedInlineBox(box, bidi_level, 0, ascent, descent, baseline_offset)
