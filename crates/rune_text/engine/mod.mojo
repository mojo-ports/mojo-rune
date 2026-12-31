# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Engine-owned reusable analysis, shaping, and line-breaking state."""

from std.collections import List
from std.bit import pop_count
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
from rune_text.engine.spans import (
    FlattenedSpans,
    SpanInput,
    SpanScratch,
    flatten_spans,
)
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BidiLevel, BaseDirection, InlineBox


def count_level_transitions[origin: ImmOrigin](
    levels: Span[BidiLevel, origin]
) -> Int:
    """Counts adjacent bidi-level changes using eight-byte SWAR blocks."""
    if len(levels) <= 1:
        return 0
    comptime LO7F: UInt64 = 0x7F7F7F7F7F7F7F7F
    comptime HI: UInt64 = 0x8080808080808080
    var count = 0
    var previous = levels[0].to_u8()
    var i = 1
    while i + 8 <= len(levels):
        var current: UInt64 = 0
        for lane in range(8):
            current = current | (
                UInt64(levels[i + lane].to_u8()) << UInt64(lane * 8)
            )
        var diff = current ^ ((current << 8) | UInt64(previous))
        var nonzero = ((diff & LO7F) + LO7F) | diff
        count += Int(pop_count(nonzero & HI))
        previous = levels[i + 7].to_u8()
        i += 8
    while i < len(levels):
        var level = levels[i].to_u8()
        if level != previous:
            count += 1
        previous = level
        i += 1
    return count


def _same_variations(left: SpanInput, right: SpanInput) -> Bool:
    if len(left.variations) != len(right.variations):
        return False
    for i in range(len(left.variations)):
        if (
            left.variations[i].tag != right.variations[i].tag
            or left.variations[i].value.to_bits()
            != right.variations[i].value.to_bits()
        ):
            return False
    return True


def _same_shaping_style(left: SpanInput, right: SpanInput) -> Bool:
    if (
        left.font_size.to_bits() != right.font_size.to_bits()
        or left.locale != right.locale
        or left.letter_spacing.to_bits() != right.letter_spacing.to_bits()
        or left.word_spacing.to_bits() != right.word_spacing.to_bits()
        or left.mono_shift_px.to_bits() != right.mono_shift_px.to_bits()
        or left.synth_bold != right.synth_bold
        or len(left.features) != len(right.features)
        or len(left.variations) != len(right.variations)
    ):
        return False
    for i in range(len(left.features)):
        if (
            left.features[i].tag != right.features[i].tag
            or left.features[i].value != right.features[i].value
        ):
            return False
    return _same_variations(left, right)


def estimate_face_and_metric_counts(flattened: FlattenedSpans) -> Tuple[Int, Int]:
    """Bounds first-face and metric reservation from at most eight active styles."""
    var seen = List[Int]()
    var faces = 0
    var metrics = 0
    for run_idx in range(len(flattened.runs)):
        ref run = flattened.runs[run_idx]
        if run.char_start >= run.char_end:
            continue
        var style_idx = Int(run.style_index)
        var already_seen = False
        for prior in seen:
            if prior == style_idx:
                already_seen = True
                break
        if already_seen or style_idx < 0 or style_idx >= len(flattened.styles):
            continue
        ref style = flattened.styles[style_idx]
        var same_face = False
        var same_metrics = False
        for prior in seen:
            ref previous = flattened.styles[prior]
            if previous.same_font_query_as(style):
                same_face = True
                if (
                    previous.font_size.to_bits() == style.font_size.to_bits()
                    and _same_variations(previous, style)
                ):
                    same_metrics = True
                    break
        if not same_face:
            faces += 1
        if not same_metrics:
            metrics += 1
            if len(seen) < 8:
                seen.append(style_idx)
            else:
                break
    return (min(faces, 8), min(metrics, 8))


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
        var builder = ShapedParagraphBuilder(
            UInt32(text.byte_length()), self.analysis.paragraph_level, quantize
        )
        return self._shape_analyzed_paragraph_with_builder(
            text,
            default_span,
            override_spans,
            inline_boxes,
            quantize,
            collection,
            builder^,
        )

    def shape_analyzed_paragraph_reusing(
        mut self,
        var recycled: ShapedParagraph,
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
        var builder = ShapedParagraphBuilder.reuse(
            recycled^,
            UInt32(text.byte_length()),
            self.analysis.paragraph_level,
            quantize,
        )
        return self._shape_analyzed_paragraph_with_builder(
            text,
            default_span,
            override_spans,
            inline_boxes,
            quantize,
            collection,
            builder^,
        )

    def _shape_analyzed_paragraph_with_builder(
        mut self,
        text: String,
        default_span: SpanInput,
        override_spans: List[SpanInput],
        inline_boxes: List[InlineBox],
        quantize: Bool,
        collection: FontCollection,
        var builder: ShapedParagraphBuilder,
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
        var char_count = self.analysis.char_len()
        if char_count > 0:
            builder.clusters.reserve(char_count)
        var estimated_runs = 0
        if (
            not flattened.has_multiple_styles
            and len(self.analysis.levels) == 0
            and len(inline_boxes) == 0
        ):
            if (
                len(flattened.runs) > 0
                and flattened.runs[0].char_start < flattened.runs[0].char_end
            ):
                estimated_runs = 1
        else:
            var has_previous = False
            var previous_style_index = UInt32(0)
            var previous_level = self.analysis.paragraph_level
            for run_idx in range(len(flattened.runs)):
                ref run = flattened.runs[run_idx]
                if run.char_start >= run.char_end:
                    continue
                var style_index = Int(run.style_index)
                ref style = flattened.styles[style_index]
                var first_level = self.analysis.paragraph_level
                var last_level = self.analysis.paragraph_level
                if len(self.analysis.levels) >= run.char_end:
                    first_level = self.analysis.levels[run.char_start]
                    var run_levels = Span(self.analysis.levels)[
                        run.char_start:run.char_end
                    ]
                    estimated_runs += count_level_transitions(run_levels)
                    last_level = self.analysis.levels[run.char_end - 1]
                if not has_previous:
                    estimated_runs += 1
                elif previous_level != first_level:
                    estimated_runs += 1
                elif previous_style_index != run.style_index:
                    ref previous_style = flattened.styles[Int(previous_style_index)]
                    if (
                        not _same_shaping_style(previous_style, style)
                        or not previous_style.same_font_query_as(style)
                    ):
                        estimated_runs += 1
                has_previous = True
                previous_style_index = run.style_index
                previous_level = last_level
            for box_idx in range(len(inline_boxes)):
                ref box = inline_boxes[box_idx]
                if (
                    not box.is_transparent_overlay()
                    and box.index > 0
                    and box.index < text.byte_length()
                ):
                    estimated_runs += 1
        if estimated_runs > 0:
            builder.runs.reserve(estimated_runs)
            builder.run_style_indices.reserve(estimated_runs)
        if self.analysis.l1_count > 0:
            builder.l1_resettable_clusters.reserve(Int(self.analysis.l1_count))
        if self.analysis.isolate_count > 0:
            builder.isolate_events.reserve(Int(self.analysis.isolate_count))
        if flattened.has_multiple_styles:
            var estimates = estimate_face_and_metric_counts(flattened)
            if estimates[0] > 0:
                builder.faces.reserve(estimates[0])
            if estimates[1] > 0:
                builder.font_metrics.reserve(estimates[1])
        elif char_count > 0:
            builder.faces.reserve(1)
            builder.font_metrics.reserve(1)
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

    def shape_paragraph_reusing(
        mut self,
        var recycled: ShapedParagraph,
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
        return self.shape_analyzed_paragraph_reusing(
            recycled^,
            text,
            default_span,
            override_spans,
            inline_boxes,
            quantize,
            collection,
        )

    def break_paragraph(
        mut self, var shaped: ShapedParagraph, params: BreakParams
    ) -> BrokenParagraph:
        var broken = BrokenParagraph.empty()
        broken.rebreak_into(shaped^, params, self.breaker_scratch)
        return broken^

    def rebreak_into(
        mut self,
        mut target: BrokenParagraph,
        var shaped: ShapedParagraph,
        params: BreakParams,
    ):
        target.rebreak_into(shaped^, params, self.breaker_scratch)

    def clear_caches(mut self):
        self.shaper.clear_caches()
        self.analysis = Analysis()
        self.span_scratch.clear_and_shrink()
        self.breaker_scratch.clear_and_shrink()
