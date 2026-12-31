# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Engine-owned reusable analysis, shaping, and line-breaking state."""

from std.collections import List
from rune_text.analyze import analyze as _analyze
from rune_text.analyze_core import (
    Analysis,
    AnalysisMode,
    Analyzer,
    LineBreakConfig,
    NoWrapRange,
)
from rune_text.engine.breaker.mod import BreakParams, BreakerScratch, BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph, ShapedParagraphBuilder
from rune_text.engine.shaper.mod import Shaper
from rune_text.engine.shaper.span_metrics import finalize_span_metrics_cached
from rune_text.engine.spans import SpanInput, SpanScratch, flatten_spans
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox


struct EngineScratch(Movable):
    """Reusable per-engine state for Stage-1 shaping and Stage-2 line breaking."""

    var analyzer: Analyzer
    var analysis: Analysis
    var shaper: Shaper
    var span_scratch: SpanScratch
    var breaker_scratch: BreakerScratch
    var shape_passes: UInt64

    def __init__(out self):
        self.analyzer = Analyzer()
        self.analysis = Analysis()
        self.shaper = Shaper.new()
        self.span_scratch = SpanScratch()
        self.breaker_scratch = BreakerScratch()
        self.shape_passes = 0

    @staticmethod
    def new() -> EngineScratch:
        return EngineScratch()

    def analyze_paragraph(
        mut self,
        text: String,
        no_wrap_ranges: List[NoWrapRange],
        base_direction: BaseDirection,
        mode: AnalysisMode,
        line_break: LineBreakConfig,
    ):
        _analyze(
            self.analyzer,
            text,
            base_direction,
            mode,
            line_break,
            no_wrap_ranges,
            self.analysis,
        )

    def shape_analyzed_paragraph(
        mut self,
        text: String,
        default_span: SpanInput,
        override_spans: List[SpanInput],
        inline_boxes: List[InlineBox],
        quantize: Bool,
        collection: FontCollection,
    ) raises -> ShapedParagraph:
        assert self.analysis.analyzed_text_len and self.analysis.analyzed_text_len.value() == text.byte_length(), (
            "shape_analyzed_paragraph requires analyze_paragraph for the same text"
        )
        var flattened = flatten_spans(
            text,
            default_span.copy(),
            override_spans,
            self.span_scratch,
        )
        var builder = ShapedParagraphBuilder(
            UInt32(text.byte_length()), self.analysis.paragraph_level, quantize
        )
        for i in range(len(self.analysis.para_byte_levels)):
            builder.para_base_levels.append(
                (
                    self.analysis.para_byte_levels[i].start,
                    self.analysis.para_byte_levels[i].level,
                )
            )
        var char_byte_offsets = List[UInt32]()
        if text.byte_length() > 0:
            var ok = self.shaper.shape_paragraph_runs(
                builder,
                collection,
                self.analysis,
                flattened,
                text,
                char_byte_offsets,
            )
            if not ok:
                raise Error("paragraph shaping did not produce a complete run set")
        finalize_span_metrics_cached(
            flattened,
            collection,
            builder,
            quantize,
            self.shaper.face_buckets.first_face,
        )
        self.shape_passes += 1
        return builder.finish_with_graphemes(
            text, Span(self.analysis.info), Span(inline_boxes)
        )

    def shape_paragraph(
        mut self,
        text: String,
        default_span: SpanInput,
        override_spans: List[SpanInput],
        inline_boxes: List[InlineBox],
        no_wrap_ranges: List[NoWrapRange],
        base_direction: BaseDirection,
        mode: AnalysisMode,
        line_break: LineBreakConfig,
        quantize: Bool,
        collection: FontCollection,
    ) raises -> ShapedParagraph:
        self.analyze_paragraph(
            text, no_wrap_ranges, base_direction, mode, line_break
        )
        return self.shape_analyzed_paragraph(
            text, default_span, override_spans, inline_boxes, quantize, collection
        )

    def break_paragraph(
        mut self, var shaped: ShapedParagraph, params: BreakParams
    ) -> BrokenParagraph:
        var broken = BrokenParagraph.empty()
        broken.rebreak_into(shaped^, params, self.breaker_scratch)
        return broken^

    def clear_caches(mut self):
        self.shaper.clear_caches()
        self.analysis.clear()
        self.span_scratch.clear_and_shrink()
        self.breaker_scratch.clear_and_shrink()
