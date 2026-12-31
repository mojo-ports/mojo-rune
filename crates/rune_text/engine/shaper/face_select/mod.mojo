# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded first-face cache used by the shaper and span-metric finalization."""

from std.collections import List
from rune_text_fonts.collection import (
    FamilyId,
    FontCollection,
    MatchedFace,
    sanitize_attributes,
)
from rune_text_types.tt_locale import Attributes
from rune_text.engine.shaper.face_select.cold import face_covers_ascii

comptime FIRST_FACE_CACHE_SLOTS: Int = 16
comptime FIRST_FACE_MAX_PREFIX: Int = 4


def _collection_identity(collection: FontCollection) -> Tuple[UInt64, UInt64]:
    """Uses the collection's stable owned blob-list address plus its mutation epoch.
    """
    return (
        UInt64(Int(collection.blob_ids.unsafe_ptr())),
        collection.mutation_epoch,
    )


def collection_identity(collection: FontCollection) -> Tuple[UInt64, UInt64]:
    return _collection_identity(collection)


def _attrs_equal(a: Attributes, b: Attributes) -> Bool:
    return (
        a.width.ratio() == b.width.ratio()
        and a.style == b.style
        and a.weight.value() == b.weight.value()
    )


@fieldwise_init
struct FirstFaceEntry(Movable):
    var attrs: Attributes
    var prefix: List[FamilyId]
    var matched: Optional[MatchedFace]
    var stamp: UInt64


struct StyleMetricsHint(Movable):
    var entries: List[UInt32]
    var identity: Tuple[UInt64, UInt64]
    var styles_len: Int
    var metrics_len: Int
    var runs_len: Int
    var faces_len: Int
    var text_len: UInt32
    var first_blob_id: UInt64

    def __init__(out self):
        self.entries = List[UInt32]()
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.styles_len = 0
        self.metrics_len = 0
        self.runs_len = 0
        self.faces_len = 0
        self.text_len = 0
        self.first_blob_id = 0

    def clear(mut self):
        self.entries.clear()
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.styles_len = 0
        self.metrics_len = 0
        self.runs_len = 0
        self.faces_len = 0
        self.text_len = 0
        self.first_blob_id = 0

    def take(
        mut self,
        identity: Tuple[UInt64, UInt64],
        styles_len: Int,
        metrics_len: Int,
        runs_len: Int,
        faces_len: Int,
        text_len: UInt32,
        first_blob_id: UInt64,
    ) -> Optional[List[UInt32]]:
        var valid = (
            self.identity == identity
            and self.styles_len == styles_len
            and len(self.entries) == styles_len
            and self.metrics_len == metrics_len
            and self.runs_len == runs_len
            and self.faces_len == faces_len
            and self.text_len == text_len
            and self.first_blob_id == first_blob_id
        )
        var out = Optional[List[UInt32]]()
        if valid:
            out = Optional[List[UInt32]](self.entries.copy())
        self.clear()
        return out^

    def commit(
        mut self,
        identity: Tuple[UInt64, UInt64],
        var entries: List[UInt32],
        metrics_len: Int,
        runs_len: Int,
        faces_len: Int,
        text_len: UInt32,
        first_blob_id: UInt64,
    ):
        self.entries = entries^
        self.identity = identity
        self.styles_len = len(self.entries)
        self.metrics_len = metrics_len
        self.runs_len = runs_len
        self.faces_len = faces_len
        self.text_len = text_len
        self.first_blob_id = first_blob_id


struct FirstFaceCache(Movable):
    var entries: List[FirstFaceEntry]
    var tick: UInt64
    var evictions: UInt64
    var last: Int
    var identity: Tuple[UInt64, UInt64]
    var misses_count: UInt64
    var style_metrics: StyleMetricsHint

    def __init__(out self):
        self.entries = List[FirstFaceEntry]()
        self.tick = 0
        self.evictions = 0
        self.last = 0
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.misses_count = 0
        self.style_metrics = StyleMetricsHint()

    def clear(mut self):
        if len(self.entries) > 0:
            self.evictions += 1
        self.entries = List[FirstFaceEntry]()
        self.tick = 0
        self.last = 0
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.style_metrics.clear()

    def sync_identity(mut self, identity: Tuple[UInt64, UInt64]):
        if self.identity != identity:
            self.clear()
            self.identity = identity

    def _next_tick(mut self) -> UInt64:
        self.tick += 1
        if self.tick == 0:
            for i in range(len(self.entries)):
                self.entries[i].stamp = 0
            self.tick = 1
        return self.tick

    def _matches(
        self, entry: FirstFaceEntry, families: List[FamilyId], attrs: Attributes
    ) -> Bool:
        if not _attrs_equal(entry.attrs, attrs):
            return False
        var prefix_len = len(entry.prefix)
        if entry.matched:
            if len(families) < prefix_len:
                return False
        elif len(families) != prefix_len:
            return False
        for i in range(prefix_len):
            if entry.prefix[i] != families[i]:
                return False
        return True

    def get_or_insert(
        mut self,
        collection: FontCollection,
        families: List[FamilyId],
        var attrs: Attributes,
        pin: Optional[Int] = None,
    ) -> Optional[MatchedFace]:
        if len(families) == 0:
            return None
        var identity = _collection_identity(collection)
        self.sync_identity(identity)
        attrs = sanitize_attributes(attrs)

        if len(self.entries) > 0:
            if self.last < len(self.entries) and self._matches(
                self.entries[self.last], families, attrs
            ):
                if self.entries[self.last].matched:
                    return self.entries[self.last].matched.value().copy()
                return None
            for i in range(len(self.entries)):
                if i != self.last and self._matches(
                    self.entries[i], families, attrs
                ):
                    self.entries[i].stamp = self._next_tick()
                    self.last = i
                    if self.entries[i].matched:
                        return self.entries[i].matched.value().copy()
                    return None

        self.misses_count += 1
        var matched = collection.first_matching_face(families, attrs)
        var prefix_len = 0
        var result = Optional[MatchedFace]()
        if matched:
            result = Optional[MatchedFace](matched.value().copy())
            for i in range(len(families)):
                if families[i] == matched.value().family:
                    prefix_len = i + 1
                    break
            if prefix_len == 0 or prefix_len > FIRST_FACE_MAX_PREFIX:
                return result^
        elif len(families) > FIRST_FACE_MAX_PREFIX:
            return None
        else:
            prefix_len = len(families)

        var prefix = List[FamilyId]()
        for i in range(prefix_len):
            prefix.append(families[i])
        var stamp = self._next_tick()
        if len(self.entries) < FIRST_FACE_CACHE_SLOTS:
            var slot = len(self.entries)
            self.entries.append(FirstFaceEntry(attrs, prefix^, matched^, stamp))
            self.last = slot
        else:
            var slot = 0
            for i in range(1, len(self.entries)):
                if pin and i == pin.value():
                    continue
                if self.entries[i].stamp < self.entries[slot].stamp or (
                    pin and slot == pin.value()
                ):
                    slot = i
            self.entries[slot] = FirstFaceEntry(attrs, prefix^, matched^, stamp)
            self.evictions += 1
            self.last = slot
        return result^

    def len(self) -> Int:
        return len(self.entries)

    def misses(self) -> UInt64:
        return self.misses_count
