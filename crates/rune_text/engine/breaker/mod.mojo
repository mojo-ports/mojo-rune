# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stage-2 line record types and reusable breaker state."""

from std.collections import List
from std.sys import size_of
from rune_text.engine.breaker.glyph_masks import InlineGlyphStorage
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SPAN_FLAG_VA_BOTTOM, SPAN_FLAG_VA_TOP, SpanStyleMetrics
from rune_text_types.engine_types import Alignment, BidiLevel, BreakReason


comptime LF_REASON_MASK: UInt16 = 0b11
comptime LF_HAS_EXTRA: UInt16 = 1 << 2
comptime LF_EXTRA_SHIFT: UInt16 = 3
comptime LF_EXTRA_SENTINEL: UInt16 = 0x1FFF
comptime VI_INLINE_BOX_BIT: UInt32 = 1 << 31
comptime VI_LEVEL_SHIFT: UInt32 = 24
comptime VI_LEVEL_MASK: UInt32 = 0x7F
comptime VI_META_MASK: UInt32 = 0x00FF_FFFF
comptime BC_HAS_CONTENT: UInt32 = 1
comptime BC_TEXT_WRAP: UInt32 = 2
comptime BC_NO_BREAK_AFTER: UInt32 = 4


@fieldwise_init
struct LineRecord(Copyable, ImplicitlyCopyable):
    var item_start: UInt32
    var item_len: UInt16
    var flags: UInt16
    var top: Float32
    var baseline: Float32
    var bottom: Float32
    var advance: Float32
    var byte_start: UInt32
    var byte_end: UInt32

    @staticmethod
    def new(
        item_start: UInt32,
        item_len: UInt16,
        reason: BreakReason,
        top: Float32,
        baseline: Float32,
        bottom: Float32,
        advance: Float32,
    ) -> LineRecord:
        var reason_bits = UInt16(0)
        match reason:
            case BreakReason.Regular:
                reason_bits = 1
            case BreakReason.Explicit:
                reason_bits = 2
            case BreakReason.Emergency:
                reason_bits = 3
            case _:
                pass
        return LineRecord(
            item_start,
            item_len,
            reason_bits & LF_REASON_MASK,
            top,
            baseline,
            bottom,
            advance,
            0,
            0,
        )

    def with_byte_range(self, byte_start: UInt32, byte_end: UInt32) -> LineRecord:
        var result = self
        result.byte_start = byte_start
        result.byte_end = byte_end
        return result

    def break_reason(self) -> BreakReason:
        return BreakReason.from_bits(UInt8(self.flags & LF_REASON_MASK))

    def has_extra(self) -> Bool:
        return (self.flags & LF_HAS_EXTRA) != 0

    def set_extra_index(mut self, idx: Int):
        var hint = LF_EXTRA_SENTINEL
        if idx >= 0 and idx < Int(LF_EXTRA_SENTINEL):
            hint = UInt16(idx)
        self.flags = (self.flags & LF_REASON_MASK) | LF_HAS_EXTRA | (hint << LF_EXTRA_SHIFT)

    def extra_pos(self, line_index: UInt32, extras: List[LineExtra]) -> Optional[Int]:
        if not self.has_extra():
            return None
        var hint = self.flags >> LF_EXTRA_SHIFT
        if hint < LF_EXTRA_SENTINEL:
            return Optional[Int](Int(hint))
        for i in range(len(extras)):
            if extras[i].line_index == line_index:
                return Optional[Int](i)
        return None


@fieldwise_init
struct LineExtra(Copyable, ImplicitlyCopyable):
    var line_index: UInt32
    var offset: Float32
    var indent: Float32
    var hanging_advance: Float32
    var inline_min_coord: Float32
    var inline_max_coord: Float32
    var content_top: Float32
    var content_bottom: Float32
    var line_height: Float32
    var justify_per_gap: Float32
    var justify_end_cluster: UInt32
    var num_justify_gaps: UInt32


@fieldwise_init
struct VisualItem(Copyable, ImplicitlyCopyable):
    var x: Float32
    var advance: Float32
    var index: UInt32
    var kind_and_meta: UInt32

    @staticmethod
    def text_run(
        x: Float32,
        advance: Float32,
        slice_index: UInt32,
        style_index: UInt32,
        bidi_level: BidiLevel,
    ) -> VisualItem:
        return VisualItem(
            x,
            advance,
            slice_index,
            ((UInt32(bidi_level.to_u8()) & VI_LEVEL_MASK) << VI_LEVEL_SHIFT)
            | (style_index & VI_META_MASK),
        )

    @staticmethod
    def inline_box(
        x: Float32,
        advance: Float32,
        box_index: UInt32,
        span_id: UInt32,
        bidi_level: BidiLevel,
    ) -> VisualItem:
        return VisualItem(
            x,
            advance,
            box_index,
            VI_INLINE_BOX_BIT
            | ((UInt32(bidi_level.to_u8()) & VI_LEVEL_MASK) << VI_LEVEL_SHIFT)
            | (span_id & VI_META_MASK),
        )

    def is_inline_box(self) -> Bool:
        return (self.kind_and_meta & VI_INLINE_BOX_BIT) != 0

    def bidi_level(self) -> BidiLevel:
        return BidiLevel(UInt8((self.kind_and_meta >> VI_LEVEL_SHIFT) & VI_LEVEL_MASK))


@fieldwise_init
struct GlyphSliceRecord(Copyable, ImplicitlyCopyable, Equatable):
    var run_index: UInt32
    var cluster_start: UInt32
    var cluster_end: UInt32


struct BreakerCursor(Copyable, ImplicitlyCopyable):
    var item_idx: UInt32
    var cluster_idx: UInt32
    var x: Float32
    var max_over: Float32
    var max_under: Float32
    var content_over: Float32
    var content_under: Float32
    var top_height: Float32
    var bottom_height: Float32
    var num_word_separators: UInt32
    var last_style_idx: UInt32
    var flags: UInt32

    def __init__(out self):
        self.item_idx = 0
        self.cluster_idx = 0
        self.x = 0.0
        self.max_over = 0.0
        self.max_under = 0.0
        self.content_over = 0.0
        self.content_under = 0.0
        self.top_height = 0.0
        self.bottom_height = 0.0
        self.num_word_separators = 0
        self.last_style_idx = 0xFFFF_FFFF
        self.flags = 0

    def has_content(self) -> Bool:
        return (self.flags & BC_HAS_CONTENT) != 0

    def text_wrap(self) -> Bool:
        return (self.flags & BC_TEXT_WRAP) != 0

    def set_text_wrap(mut self, enabled: Bool):
        if enabled:
            self.flags |= BC_TEXT_WRAP
        else:
            self.flags &= ~BC_TEXT_WRAP

    def no_break_after(self) -> Bool:
        return (self.flags & BC_NO_BREAK_AFTER) != 0

    def set_no_break_after(mut self, enabled: Bool):
        if enabled:
            self.flags |= BC_NO_BREAK_AFTER
        else:
            self.flags &= ~BC_NO_BREAK_AFTER

    def reset_for_line(mut self, shaped: ShapedParagraph):
        var root = SpanStyleMetrics.default()
        if len(shaped.span_metrics) > 0:
            root = shaped.span_metrics[0]
        self.x = 0.0
        self.max_over = root.over
        self.max_under = root.under
        self.content_over = root.ascent
        self.content_under = root.descent
        self.top_height = 0.0
        self.bottom_height = 0.0
        self.num_word_separators = 0
        self.last_style_idx = 0xFFFF_FFFF
        self.flags = 0
        if shaped.span_text_wrap(0):
            self.flags |= BC_TEXT_WRAP

    def add_span_box(mut self, shaped: ShapedParagraph, style_idx: UInt32):
        if Int(style_idx) >= len(shaped.span_metrics):
            return
        var metrics = shaped.span_metrics[Int(style_idx)]
        var flags = UInt8(0)
        if Int(style_idx) < len(shaped.span_flags):
            flags = shaped.span_flags[Int(style_idx)]
        if (flags & SPAN_FLAG_VA_TOP) != 0:
            self.top_height = max(self.top_height, metrics.over + metrics.under)
        elif (flags & SPAN_FLAG_VA_BOTTOM) != 0:
            self.bottom_height = max(self.bottom_height, metrics.over + metrics.under)
        else:
            self.max_over = max(self.max_over, metrics.over + metrics.baseline_offset)
            self.max_under = max(self.max_under, metrics.under - metrics.baseline_offset)
            self.content_over = max(self.content_over, metrics.ascent + metrics.baseline_offset)
            self.content_under = max(self.content_under, metrics.descent - metrics.baseline_offset)


union PendingItem(Copyable, ImplicitlyCopyable):
    case Text(UInt32, UInt32, UInt32, BidiLevel)
    case Box(UInt32, UInt32, BidiLevel, Float32)


@fieldwise_init
struct LineConstraint(Copyable, ImplicitlyCopyable):
    var line_x: Float32
    var break_max: Float32
    var align_width: Optional[Float32]
    var indent: Float32
    var char_cap: Optional[UInt32]

    @staticmethod
    def default() -> LineConstraint:
        return LineConstraint(0.0, Float32(3.4028234663852886e38), None, 0.0, None)


struct BreakerScratch(Movable):
    var raw_items: List[PendingItem]
    var sub_slices: List[Tuple[UInt32, UInt32, UInt32]]
    var inline_bytes: List[UInt32]

    def __init__(out self):
        self.raw_items = List[PendingItem]()
        self.sub_slices = List[Tuple[UInt32, UInt32, UInt32]]()
        self.inline_bytes = List[UInt32]()

    def clear_and_shrink(mut self):
        self.raw_items.clear()
        self.sub_slices.clear()
        self.inline_bytes.clear()


struct BrokenParagraph(Movable):
    var shaped: ShapedParagraph
    var lines: List[LineRecord]
    var items: List[VisualItem]
    var glyph_slices: List[GlyphSliceRecord]
    var line_extras: List[LineExtra]
    var large_line_item_lens: List[Tuple[UInt32, UInt32]]
    var inline_glyphs: Optional[InlineGlyphStorage]
    var layout_id: UInt64
    var cache_shape_key: UInt64
    var cache_key: UInt64
    var width: Float32
    var full_width: Float32
    var height: Float32
    var height_f64: Float64
    var alignment: Alignment
    var redacted: Bool
    var inline_glyphs_oversized: Bool
    var max_width: Optional[Float32]

    def __init__(out self):
        self.shaped = ShapedParagraph.empty()
        self.lines = List[LineRecord]()
        self.items = List[VisualItem]()
        self.glyph_slices = List[GlyphSliceRecord]()
        self.line_extras = List[LineExtra]()
        self.large_line_item_lens = List[Tuple[UInt32, UInt32]]()
        self.inline_glyphs = None
        self.layout_id = 0
        self.cache_shape_key = 0
        self.cache_key = 0
        self.width = 0.0
        self.full_width = 0.0
        self.height = 0.0
        self.height_f64 = 0.0
        self.alignment = Alignment.Start
        self.redacted = False
        self.inline_glyphs_oversized = False
        self.max_width = None

    @staticmethod
    def empty() -> BrokenParagraph:
        return BrokenParagraph()

    def clear(mut self):
        self.shaped.clear()
        self.lines.clear()
        self.items.clear()
        self.glyph_slices.clear()
        self.line_extras.clear()
        self.large_line_item_lens.clear()
        self.inline_glyphs = None
        self.layout_id = 0
        self.cache_shape_key = 0
        self.cache_key = 0
        self.width = 0.0
        self.full_width = 0.0
        self.height = 0.0
        self.height_f64 = 0.0
        self.alignment = Alignment.Start
        self.redacted = False
        self.inline_glyphs_oversized = False
        self.max_width = None

    def line_item_range(self, line_idx: Int) -> Tuple[Int, Int]:
        var line = self.lines[line_idx]
        var item_len = Int(line.item_len)
        if item_len == Int(0xFFFF):
            for extra in self.large_line_item_lens:
                if Int(extra[0]) == line_idx:
                    item_len = Int(extra[1])
                    break
        var start = Int(line.item_start)
        return (start, start + item_len)

    def heap_bytes(self) -> Int:
        var total = self.lines.capacity() * size_of[LineRecord]()
        total += self.items.capacity() * size_of[VisualItem]()
        total += self.glyph_slices.capacity() * size_of[GlyphSliceRecord]()
        total += self.line_extras.capacity() * size_of[LineExtra]()
        total += self.large_line_item_lens.capacity() * size_of[Tuple[UInt32, UInt32]]()
        if self.inline_glyphs:
            total += self.inline_glyphs.value().heap_bytes()
        return total

    def has_inline_glyphs(self) -> Bool:
        if self.inline_glyphs:
            return len(self.inline_glyphs.value().broken_glyphs) != 0
        return False

    def inline_glyph_id(self, glyph_idx: Int) -> UInt32:
        if self.inline_glyphs:
            return self.inline_glyphs.value().glyph_id(glyph_idx)
        return 0
