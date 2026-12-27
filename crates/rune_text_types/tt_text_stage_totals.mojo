# Adjacent profiling utility for Rune TextStage hooks.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-stage call and elapsed-time totals for a profiling hook owner."""
from rune_text_types.tt_text_stage import TextStage


@fieldwise_init
struct TextStageTotals(Copyable, ImplicitlyCopyable):
    var shape_count: UInt64
    var glyph_atlas_count: UInt64
    var warm_count: UInt64
    var system_fallback_count: UInt64
    var shape_ns: UInt64
    var glyph_atlas_ns: UInt64
    var warm_ns: UInt64
    var system_fallback_ns: UInt64

    @staticmethod
    def default() -> TextStageTotals:
        return TextStageTotals(0, 0, 0, 0, 0, 0, 0, 0)

    def record(mut self, stage: TextStage, elapsed_ns: UInt64):
        match stage:
            case TextStage.Shape:
                self.shape_count = _saturating_add(self.shape_count, UInt64(1))
                self.shape_ns = _saturating_add(self.shape_ns, elapsed_ns)
            case TextStage.GlyphAtlas:
                self.glyph_atlas_count = _saturating_add(self.glyph_atlas_count, UInt64(1))
                self.glyph_atlas_ns = _saturating_add(self.glyph_atlas_ns, elapsed_ns)
            case TextStage.Warm:
                self.warm_count = _saturating_add(self.warm_count, UInt64(1))
                self.warm_ns = _saturating_add(self.warm_ns, elapsed_ns)
            case TextStage.SystemFallback:
                self.system_fallback_count = _saturating_add(self.system_fallback_count, UInt64(1))
                self.system_fallback_ns = _saturating_add(self.system_fallback_ns, elapsed_ns)

    def count(self, stage: TextStage) -> UInt64:
        match stage:
            case TextStage.Shape:
                return self.shape_count
            case TextStage.GlyphAtlas:
                return self.glyph_atlas_count
            case TextStage.Warm:
                return self.warm_count
            case TextStage.SystemFallback:
                return self.system_fallback_count

    def elapsed_ns(self, stage: TextStage) -> UInt64:
        match stage:
            case TextStage.Shape:
                return self.shape_ns
            case TextStage.GlyphAtlas:
                return self.glyph_atlas_ns
            case TextStage.Warm:
                return self.warm_ns
            case TextStage.SystemFallback:
                return self.system_fallback_ns


def _saturating_add(a: UInt64, b: UInt64) -> UInt64:
    var maximum = UInt64.max
    return maximum if b > maximum - a else a + b
