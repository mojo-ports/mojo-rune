# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared shaper hints and engine-owned shaping state."""

from std.collections import List
from rune_text.analyze_core import Analysis
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.shaper.face_select.mod import FaceBucketCache
from rune_text.engine.shaper.run import (
    shape_paragraph_runs_cached as _shape_paragraph_runs_cached,
)
from rune_text.engine.spans import FlattenedSpans
from rune_text_fonts.collection import FontCollection


@fieldwise_init
struct AsciiFontHint(Copyable, Equatable, ImplicitlyCopyable):
    """Explicit primary-face identity used to skip repeated ASCII font matching.
    """

    var blob_id: UInt64
    var index: UInt32

    def __eq__(self, other: AsciiFontHint) -> Bool:
        return self.blob_id == other.blob_id and self.index == other.index


struct Shaper(Movable):
    """Per-engine ASCII hints and counters used by the run shaping paths."""

    var ascii_fast_path: Bool
    var ascii_font_hint: Optional[AsciiFontHint]
    var ascii_hits: UInt64
    var face_buckets: FaceBucketCache

    def __init__(out self):
        self.ascii_fast_path = True
        self.ascii_font_hint = None
        self.ascii_hits = 0
        self.face_buckets = FaceBucketCache()

    @staticmethod
    def new() -> Shaper:
        return Shaper()

    def clear_caches(mut self):
        self.ascii_font_hint = None
        self.face_buckets.clear_and_shrink()

    def record_ascii_hit(mut self):
        self.ascii_hits += 1

    def shape_paragraph_runs(
        mut self,
        mut builder: ShapedParagraphBuilder,
        collection: FontCollection,
        analysis: Analysis,
        flattened: FlattenedSpans,
        text: String,
        mut char_byte_offsets: List[UInt32],
    ) raises -> Bool:
        return _shape_paragraph_runs_cached(
            builder,
            collection,
            analysis,
            flattened,
            text,
            char_byte_offsets,
            self.face_buckets,
        )
