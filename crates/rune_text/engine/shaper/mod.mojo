# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared shaper hints and engine-owned shaping state."""

from std.collections import List
from rune_text.analyze_core import Analysis
from rune_font.shape_buffer import ShaperData, ShaperInstance
from rune_font.shaper import ShapePlan
from rune_text.engine.shaper.cache import (
    AsciiHotCache,
    AsciiTableState,
    ASCII_CACHE_CAP,
    DATA_CACHE_CAP,
    DataKey,
    INSTANCE_CACHE_CAP,
    InstanceKey,
    METRICS_CACHE_CAP,
    MetricsKey,
    MetricsValue,
    PLAN_CACHE_CAP,
    PlanKey,
    SmallLru,
    ascii_cache_retained_bytes,
    instance_cache_retained_bytes,
    metrics_cache_retained_bytes,
    plan_cache_retained_bytes,
    shaper_data_cache_retained_bytes,
)
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.shaper.face_select.mod import FaceBucketCache
from rune_text.engine.shaper.run import (
    shape_paragraph_runs_with_caches as _shape_paragraph_runs_with_caches,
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
    var data_cache: SmallLru[DataKey, ShaperData]
    var instance_cache: SmallLru[InstanceKey, ShaperInstance]
    var plan_cache: SmallLru[PlanKey, ShapePlan]
    var metrics_cache: SmallLru[MetricsKey, MetricsValue]
    var ascii_cache: SmallLru[PlanKey, AsciiTableState]
    var ascii_hot: AsciiHotCache
    var face_buckets: FaceBucketCache

    def __init__(out self):
        self.ascii_fast_path = True
        self.ascii_font_hint = None
        self.ascii_hits = 0
        self.data_cache = SmallLru[DataKey, ShaperData](DATA_CACHE_CAP)
        self.instance_cache = SmallLru[InstanceKey, ShaperInstance](INSTANCE_CACHE_CAP)
        self.plan_cache = SmallLru[PlanKey, ShapePlan](PLAN_CACHE_CAP)
        self.metrics_cache = SmallLru[MetricsKey, MetricsValue](METRICS_CACHE_CAP)
        self.ascii_cache = SmallLru[PlanKey, AsciiTableState](ASCII_CACHE_CAP)
        self.ascii_hot = AsciiHotCache()
        self.face_buckets = FaceBucketCache()

    @staticmethod
    def new() -> Shaper:
        return Shaper()

    def clear_caches(mut self):
        self.ascii_font_hint = None
        self.data_cache.clear()
        self.instance_cache.clear()
        self.plan_cache.clear()
        self.metrics_cache.clear()
        self.ascii_cache.clear()
        self.ascii_hot.clear()
        self.face_buckets.clear_and_shrink()

    def record_ascii_hit(mut self):
        self.ascii_hits += 1

    def retained_cache_bytes(self) -> Int:
        """Estimated bytes held by this shaper's bounded cache entries."""
        return (
            shaper_data_cache_retained_bytes(self.data_cache)
            + instance_cache_retained_bytes(self.instance_cache)
            + plan_cache_retained_bytes(self.plan_cache)
            + metrics_cache_retained_bytes(self.metrics_cache)
            + ascii_cache_retained_bytes(self.ascii_cache)
            + self.ascii_hot.retained_bytes()
            + self.face_buckets.retained_bytes()
        )

    def shape_paragraph_runs(
        mut self,
        mut builder: ShapedParagraphBuilder,
        collection: FontCollection,
        analysis: Analysis,
        flattened: FlattenedSpans,
        text: String,
        mut char_byte_offsets: List[UInt32],
    ) raises -> Bool:
        return _shape_paragraph_runs_with_caches(
            builder,
            collection,
            analysis,
            flattened,
            text,
            char_byte_offsets,
            self.face_buckets,
            self.data_cache,
            self.instance_cache,
            self.plan_cache,
            self.metrics_cache,
            self.ascii_cache,
            self.ascii_hot,
            self.ascii_hits,
            self.ascii_fast_path,
        )
