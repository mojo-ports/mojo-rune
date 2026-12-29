# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/spans.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-span vertical metrics and line-breaking flags stored on shaped paragraphs."""


@fieldwise_init
struct SpanStyleMetrics(Copyable, ImplicitlyCopyable):
    var ascent: Float32
    var descent: Float32
    var over: Float32
    var under: Float32
    var baseline_offset: Float32
    var letter_spacing: Float32
    var word_spacing: Float32

    @staticmethod
    def default() -> SpanStyleMetrics:
        return SpanStyleMetrics(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)


comptime SPAN_FLAG_TEXT_WRAP: UInt8 = 1
comptime SPAN_FLAG_OVERFLOW_WRAP: UInt8 = 2
comptime SPAN_FLAG_PRESERVE_WS: UInt8 = 4
comptime SPAN_FLAG_VA_TOP: UInt8 = 8
comptime SPAN_FLAG_VA_BOTTOM: UInt8 = 16
