# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_text/layout.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_text/layout.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from std.os import abort
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.objects import (CFAttributedString)
from rune_objc.cf.sys import (CFRange)
from rune_objc.cf.values import (CFArray, CFDictionary)
from rune_objc.core_graphics.wrappers import (CGContext)
from rune_objc.core_text.sys import (CTLineCreateWithAttributedString, CTLineDraw, CTLineGetBoundsWithOptions, CTLineGetGlyphCount, CTLineGetGlyphRuns, CTLineGetOffsetForStringIndex, CTLineGetPenOffsetForFlush, CTLineGetStringIndexForPosition, CTLineGetStringRange, CTLineGetTypeID, CTLineGetTypographicBounds, CTRunDraw, CTRunGetAdvances, CTRunGetAdvancesPtr, CTRunGetAttributes, CTRunGetGlyphCount, CTRunGetGlyphs, CTRunGetGlyphsPtr, CTRunGetPositions, CTRunGetPositionsPtr, CTRunGetStatus, CTRunGetStringIndices, CTRunGetStringIndicesPtr, CTRunGetStringRange, CTRunGetTextMatrix, CTRunGetTypeID, CTRunGetTypographicBounds, CTTypesetterCreateLine, CTTypesetterCreateLineWithOffset, CTTypesetterCreateWithAttributedString, CTTypesetterCreateWithAttributedStringAndOptions, CTTypesetterGetTypeID, CTTypesetterSuggestClusterBreak, CTTypesetterSuggestClusterBreakWithOffset, CTTypesetterSuggestLineBreak, CTTypesetterSuggestLineBreakWithOffset)
from rune_objc.core_text.types import (CTLineBoundsOptions, CTRunStatus)
from rune_objc.runtime.mod import (CGAffineTransform, CGPoint, CGRect, CGSize, RefType)


@fieldwise_init
struct CTLine(RefType):
    """Upstream `CTLine`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTLineGetTypeID()

    @staticmethod
    def with_attributed_string(attr_string: CFAttributedString) -> Optional[CfRef[CTLine]]:
        return CfRef[CTLine].from_create_rule(CTLineCreateWithAttributedString(attr_string.as_ptr()))

    def glyph_count(self) -> Int:
        return CTLineGetGlyphCount(self.ptr)

    def glyph_runs(self) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_get_rule(CTLineGetGlyphRuns(self.ptr))

    def string_range(self) -> CFRange:
        return CTLineGetStringRange(self.ptr)

    def pen_offset_for_flush(self, flush_factor: Float64, flush_width: Float64) -> Float64:
        return CTLineGetPenOffsetForFlush(self.ptr, flush_factor, flush_width)

    def typographic_bounds(self, ascent: Int = 0, descent: Int = 0, leading: Int = 0) -> Float64:
        """Out-parameters are `CGFloat*` or 0 (upstream `Option<&mut CGFloat>`)."""
        return CTLineGetTypographicBounds(self.ptr, ascent, descent, leading)

    def bounds_with_options(self, options: CTLineBoundsOptions) -> CGRect:
        return CTLineGetBoundsWithOptions(self.ptr, options)

    def string_index_for_position(self, position: CGPoint) -> Int:
        return CTLineGetStringIndexForPosition(self.ptr, position)

    def offset_for_string_index(self, char_index: Int, secondary_offset: Int = 0) -> Float64:
        return CTLineGetOffsetForStringIndex(self.ptr, char_index, secondary_offset)

    def draw(self, context: CGContext):
        CTLineDraw(self.ptr, context.as_ptr())


@fieldwise_init
struct CTRun(RefType):
    """Upstream `CTRun`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTRunGetTypeID()

    def glyph_count(self) -> Int:
        return CTRunGetGlyphCount(self.ptr)

    def attributes(self) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_get_rule(CTRunGetAttributes(self.ptr))

    def status(self) -> CTRunStatus:
        return CTRunGetStatus(self.ptr)

    def glyphs_ptr(self) -> Int:
        return CTRunGetGlyphsPtr(self.ptr)

    def glyphs(self, range: CFRange, mut buffer: List[UInt16]):
        if validate_run_range(self.glyph_count(), range, len(buffer)) == 0:
            return
        CTRunGetGlyphs(self.ptr, range, Int(buffer.unsafe_ptr()))

    def positions_ptr(self) -> Int:
        return CTRunGetPositionsPtr(self.ptr)

    def positions(self, range: CFRange, mut buffer: List[CGPoint]):
        if validate_run_range(self.glyph_count(), range, len(buffer)) == 0:
            return
        CTRunGetPositions(self.ptr, range, Int(buffer.unsafe_ptr()))

    def advances_ptr(self) -> Int:
        return CTRunGetAdvancesPtr(self.ptr)

    def advances(self, range: CFRange, mut buffer: List[CGSize]):
        if validate_run_range(self.glyph_count(), range, len(buffer)) == 0:
            return
        CTRunGetAdvances(self.ptr, range, Int(buffer.unsafe_ptr()))

    def string_indices_ptr(self) -> Int:
        return CTRunGetStringIndicesPtr(self.ptr)

    def string_indices(self, range: CFRange, mut buffer: List[Int]):
        if validate_run_range(self.glyph_count(), range, len(buffer)) == 0:
            return
        CTRunGetStringIndices(self.ptr, range, Int(buffer.unsafe_ptr()))

    def string_range(self) -> CFRange:
        return CTRunGetStringRange(self.ptr)

    def typographic_bounds(self, range: CFRange, ascent: Int = 0, descent: Int = 0, leading: Int = 0) -> Float64:
        _ = validate_run_range(self.glyph_count(), range, Int.max)
        return CTRunGetTypographicBounds(self.ptr, range, ascent, descent, leading)

    def text_matrix(self) -> CGAffineTransform:
        return CTRunGetTextMatrix(self.ptr)

    def draw(self, context: CGContext, range: CFRange):
        _ = validate_run_range(self.glyph_count(), range, Int.max)
        CTRunDraw(self.ptr, context.ptr, range)


@fieldwise_init
struct CTTypesetter(RefType):
    """Upstream `CTTypesetter`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTTypesetterGetTypeID()

    @staticmethod
    def with_attributed_string(string: CFAttributedString) -> Optional[CfRef[CTTypesetter]]:
        return CfRef[CTTypesetter].from_create_rule(CTTypesetterCreateWithAttributedString(string.as_ptr()))

    @staticmethod
    def with_attributed_string_and_options(string: CFAttributedString, options: Int) -> Optional[CfRef[CTTypesetter]]:
        return CfRef[CTTypesetter].from_create_rule(CTTypesetterCreateWithAttributedStringAndOptions(string.as_ptr(), options))

    def line(self, string_range: CFRange) -> Optional[CfRef[CTLine]]:
        return CfRef[CTLine].from_create_rule(CTTypesetterCreateLine(self.ptr, string_range))

    def line_with_offset(self, string_range: CFRange, offset: Float64) -> Optional[CfRef[CTLine]]:
        return CfRef[CTLine].from_create_rule(CTTypesetterCreateLineWithOffset(self.ptr, string_range, offset))

    def suggest_line_break(self, start_index: Int, width: Float64) -> Int:
        return CTTypesetterSuggestLineBreak(self.ptr, start_index, width)

    def suggest_line_break_with_offset(self, start_index: Int, width: Float64, offset: Float64) -> Int:
        return CTTypesetterSuggestLineBreakWithOffset(self.ptr, start_index, width, offset)

    def suggest_cluster_break(self, start_index: Int, width: Float64) -> Int:
        return CTTypesetterSuggestClusterBreak(self.ptr, start_index, width)

    def suggest_cluster_break_with_offset(self, start_index: Int, width: Float64, offset: Float64) -> Int:
        return CTTypesetterSuggestClusterBreakWithOffset(self.ptr, start_index, width, offset)


def validate_run_range(total: Int, range: CFRange, buf_len: Int) -> Int:
    if range.location < 0 or range.length < 0:
        abort("CTRun range must have non-negative location and length")
    var total_n = max(total, 0)
    if range.location > total_n:
        abort("CTRun range location out of bounds")
    var count = total_n - range.location
    if range.length != 0:
        if range.location + range.length > total_n:
            abort("CTRun range exceeds glyph count")
        count = range.length
    if buf_len < count:
        abort("CTRun output buffer is shorter than requested range")
    return count

