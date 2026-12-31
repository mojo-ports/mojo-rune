# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded first-face cache used by the shaper and span-metric finalization."""

from std.collections import List
from std.sys import size_of
from rune_text_fonts.collection import (
    FaceInfo,
    FamilyId,
    FontCollection,
    MatchedFace,
    compute_synthesis,
    sanitize_attributes,
)
from rune_text_types.tt_locale import Attributes, Language, Script, Synthesis
from rune_text.bidi_ascii import punct_char, punct_tok
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaper.cluster_map import (
    Coverage,
    GraphemeCluster,
    SelectedFace,
)
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.shaper.face_select.cold import face_covers_ascii

comptime FIRST_FACE_CACHE_SLOTS: Int = 16
comptime FIRST_FACE_MAX_PREFIX: Int = 4
comptime ASCII_COV_CACHE_SLOTS: Int = 16
comptime PUNCT_COUNT: Int = 14
comptime ASCII_PRINTABLE_MASK: UInt128 = 0x7FFFFFFFFFFFFFFFFFFFFFFF00000000


def _punct_usage_mask(used_mask: UInt128) -> UInt16:
    var out = UInt16(0)
    for slot in range(PUNCT_COUNT):
        var token = UInt128(1) << UInt128(punct_tok(slot))
        if used_mask & token != 0:
            out |= UInt16(1) << UInt16(slot)
    return out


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
        self.clear_meta()

    def clear_meta(mut self):
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.styles_len = 0
        self.metrics_len = 0
        self.runs_len = 0
        self.faces_len = 0
        self.text_len = 0
        self.first_blob_id = 0

    def clear_and_shrink(mut self):
        self.entries = List[UInt32]()
        self.clear()

    def prepare(mut self, styles_len: Int):
        self.entries = List[UInt32](length=styles_len, fill=UInt32(0xFFFFFFFF))

    def record(mut self, style_index: UInt32, metrics_index: UInt32):
        var at = Int(style_index)
        if at >= 0 and at < len(self.entries):
            self.entries[at] = metrics_index

    def take(
        mut self,
        identity: Tuple[UInt64, UInt64],
        styles_len: Int,
        builder: ShapedParagraphBuilder,
    ) -> Optional[List[UInt32]]:
        var valid = (
            self.identity == identity
            and self.styles_len == styles_len
            and len(self.entries) == styles_len
            and self.metrics_len == len(builder.font_metrics)
            and self.runs_len == len(builder.runs)
            and self.faces_len == len(builder.faces)
            and self.text_len == builder.text_len
            and self.first_blob_id
            == (builder.faces[0].blob.id() if len(builder.faces) > 0 else 0)
        )
        var out = Optional[List[UInt32]]()
        if valid:
            out = Optional[List[UInt32]](self.entries^)
            self.entries = List[UInt32]()
            self.clear_meta()
        else:
            self.clear()
        return out^

    def restore(mut self, var entries: List[UInt32]):
        entries.clear()
        self.entries = entries^
        self.clear_meta()

    def commit(
        mut self,
        identity: Tuple[UInt64, UInt64],
        styles_len: Int,
        builder: ShapedParagraphBuilder,
    ):
        self.identity = identity
        self.styles_len = styles_len
        self.metrics_len = len(builder.font_metrics)
        self.runs_len = len(builder.runs)
        self.faces_len = len(builder.faces)
        self.text_len = builder.text_len
        self.first_blob_id = (
            builder.faces[0].blob.id() if len(builder.faces) > 0 else 0
        )

    def retained_bytes(self) -> Int:
        return self.entries.capacity() * size_of[UInt32]()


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

    def retained_bytes(self) -> Int:
        var total = self.entries.capacity() * size_of[FirstFaceEntry]()
        for i in range(len(self.entries)):
            total += self.entries[i].prefix.capacity() * size_of[FamilyId]()
        total += self.style_metrics.retained_bytes()
        return total


@fieldwise_init
struct AsciiCovEntry(Copyable, ImplicitlyCopyable):
    var blob_id: UInt64
    var face_index: UInt32
    var mask: UInt128
    var punct_mask: UInt16
    var has_charmap: Bool
    var stamp: UInt64


struct AsciiCoverageCache(Movable):
    var entries: List[AsciiCovEntry]
    var identity: Tuple[UInt64, UInt64]
    var tick: UInt64
    var misses_count: UInt64

    def __init__(out self):
        self.entries = List[AsciiCovEntry]()
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.tick = 0
        self.misses_count = 0

    def clear(mut self):
        self.entries.clear()
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.tick = 0

    def clear_and_shrink(mut self):
        self.entries = List[AsciiCovEntry]()
        self.identity = (0, 0xFFFFFFFFFFFFFFFF)
        self.tick = 0

    def sync_identity(mut self, identity: Tuple[UInt64, UInt64]):
        if self.identity != identity:
            self.entries.clear()
            self.tick = 0
            self.identity = identity

    def _next_tick(mut self) -> UInt64:
        self.tick += 1
        if self.tick == 0:
            for i in range(len(self.entries)):
                self.entries[i].stamp = 0
            self.tick = 1
        return self.tick

    def get_or_insert(
        mut self, collection: FontCollection, face: FaceInfo
    ) -> Optional[UInt128]:
        var blob_id = face.blob_id
        var face_index = face.index
        for i in range(len(self.entries)):
            if (
                self.entries[i].blob_id == blob_id
                and self.entries[i].face_index == face_index
            ):
                self.entries[i].stamp = self._next_tick()
                if self.entries[i].has_charmap:
                    return Optional[UInt128](self.entries[i].mask)
                return None

        self.misses_count += 1
        var has_charmap = face.charmap_slot >= 0
        var mask = UInt128(0)
        var punct_mask = UInt16(0)
        if has_charmap:
            for byte in range(0x20, 0x7F):
                var glyph = collection.glyph_for(face, UInt32(byte))
                if glyph and glyph.value() != 0:
                    mask |= UInt128(1) << UInt128(byte)
            for slot in range(PUNCT_COUNT):
                var format_ignorable = slot >= 11
                var glyph = collection.glyph_for(face, punct_char(slot))
                if format_ignorable or (glyph and glyph.value() != 0):
                    punct_mask |= UInt16(1) << UInt16(slot)
        var entry = AsciiCovEntry(
            blob_id,
            face_index,
            mask,
            punct_mask,
            has_charmap,
            self._next_tick(),
        )
        if len(self.entries) < ASCII_COV_CACHE_SLOTS:
            self.entries.append(entry)
        else:
            var oldest = 0
            for i in range(1, len(self.entries)):
                if self.entries[i].stamp < self.entries[oldest].stamp:
                    oldest = i
            self.entries[oldest] = entry
        if has_charmap:
            return Optional[UInt128](mask)
        return None

    def covers(
        mut self,
        collection: FontCollection,
        identity: Tuple[UInt64, UInt64],
        face: FaceInfo,
        used_mask: UInt128,
    ) -> Bool:
        self.sync_identity(identity)
        var cached = self.get_or_insert(collection, face)
        if not cached:
            return False
        var ascii_missing = (used_mask & ASCII_PRINTABLE_MASK) & ~cached.value()
        var punct_missing = _punct_usage_mask(used_mask) & ~self._punct_mask(
            face
        )
        return ascii_missing == 0 and punct_missing == 0

    def _punct_mask(mut self, face: FaceInfo) -> UInt16:
        for i in range(len(self.entries)):
            if (
                self.entries[i].blob_id == face.blob_id
                and self.entries[i].face_index == face.index
            ):
                return self.entries[i].punct_mask
        return UInt16(0)

    def len(self) -> Int:
        return len(self.entries)

    def misses(self) -> UInt64:
        return self.misses_count

    def retained_bytes(self) -> Int:
        return self.entries.capacity() * size_of[AsciiCovEntry]()


struct FaceBucketCache(Movable):
    var first_face: FirstFaceCache
    var ascii_cov: AsciiCoverageCache

    def __init__(out self):
        self.first_face = FirstFaceCache()
        self.ascii_cov = AsciiCoverageCache()

    def begin_shape(mut self):
        self.first_face.style_metrics.clear()

    def clear(mut self):
        self.first_face.clear()
        self.ascii_cov.clear()

    def clear_and_shrink(mut self):
        self.first_face.clear()
        self.first_face.style_metrics.clear_and_shrink()
        self.ascii_cov.clear_and_shrink()

    def retained_bytes(self) -> Int:
        return (
            self.first_face.retained_bytes() + self.ascii_cov.retained_bytes()
        )

    def select_ascii_face_cached(
        mut self,
        collection: FontCollection,
        families: List[FamilyId],
        attrs: Attributes,
        used_mask: UInt128,
        hint: Optional[Tuple[UInt64, UInt32]] = None,
        pin: Optional[Int] = None,
    ) -> Optional[SelectedFace]:
        var identity = _collection_identity(collection)
        var matched = self.first_face.get_or_insert(
            collection, families, attrs, pin
        )
        if not matched:
            return None
        var found = matched.take()
        var hinted = False
        if hint:
            hinted = (
                found.face.blob_id == hint.value()[0]
                and found.face.index == hint.value()[1]
            )
        hinted = hinted and _punct_usage_mask(used_mask) == 0
        if not hinted and not self.ascii_cov.covers(
            collection, identity, found.face, used_mask
        ):
            return None
        return Optional[SelectedFace](
            SelectedFace(
                Optional[FamilyId](found.family),
                found.face.copy(),
                found.synthesis,
                False,
            )
        )

    def select_face_for_cluster_cached(
        mut self,
        collection: FontCollection,
        style_idx: UInt32,
        families: FamilyStack,
        attrs: Attributes,
        script: Script,
        language: Optional[Language],
        cluster: GraphemeCluster,
        mut family_buf: List[FamilyId],
    ) -> Optional[SelectedFace]:
        _ = style_idx
        var identity = _collection_identity(collection)
        self.ascii_cov.sync_identity(identity)
        var requested = List[FamilyId]()
        for family in families.as_slice():
            requested.append(family)
        var candidates = collection.cluster_candidates(
            requested,
            families.explicit_len(),
            attrs,
            cluster.is_emoji(),
            script,
            language,
        )
        var primary = collection.fill_cluster_families(
            requested,
            families.explicit_len(),
            cluster.is_emoji(),
            script,
            language,
        )
        family_buf.clear()
        for i in range(len(primary)):
            family_buf.append(primary[i])

        var has_ascii = False
        var ascii_bit = UInt128(0)
        if len(cluster.chars) == 1:
            var item = cluster.chars[0]
            has_ascii = (
                not item[1] and item[2] and item[0] >= 0x20 and item[0] <= 0x7E
            )
            if has_ascii:
                ascii_bit = UInt128(1) << UInt128(item[0])

        var found = False
        var best_face = Optional[FaceInfo]()
        var best_family = FamilyId(0)
        var best_synthesis = Synthesis()
        var best_coverage = Coverage.none()
        var current_group = -1
        for i in range(len(candidates)):
            var candidate = candidates[i]
            if current_group >= 0 and candidate.group != current_group:
                if found and (
                    best_coverage.covered > 0 or best_coverage.total == 0
                ):
                    return Optional[SelectedFace](
                        SelectedFace(
                            Optional[FamilyId](best_family),
                            best_face.value().copy(),
                            best_synthesis,
                            cluster.is_emoji(),
                        )
                    )
            current_group = candidate.group
            if (
                Int(candidate.family.raw) >= len(collection.families)
                or candidate.face_index < 0
                or candidate.face_index
                >= len(collection.families[Int(candidate.family.raw)].faces)
            ):
                continue
            var face = (
                collection.families[Int(candidate.family.raw)]
                .faces[candidate.face_index]
                .copy()
            )
            var coverage = cluster.coverage(collection, face)
            if has_ascii:
                var mask = self.ascii_cov.get_or_insert(collection, face)
                coverage = Coverage(
                    UInt8(1 if mask and (mask.value() & ascii_bit) != 0 else 0),
                    1,
                    True,
                )
            if not found or coverage.better_than(best_coverage):
                found = True
                best_face = Optional[FaceInfo](face.copy())
                best_family = candidate.family
                best_synthesis = compute_synthesis(face, attrs)
                best_coverage = coverage
                if coverage.is_complete():
                    return Optional[SelectedFace](
                        SelectedFace(
                            Optional[FamilyId](best_family),
                            best_face.value().copy(),
                            best_synthesis,
                            cluster.is_emoji(),
                        )
                    )
        if found:
            return Optional[SelectedFace](
                SelectedFace(
                    Optional[FamilyId](best_family),
                    best_face.value().copy(),
                    best_synthesis,
                    cluster.is_emoji(),
                )
            )
        return None

    def face_covers_ascii(
        mut self,
        collection: FontCollection,
        face: FaceInfo,
        used_mask: UInt128,
    ) -> Bool:
        return self.ascii_cov.covers(
            collection, _collection_identity(collection), face, used_mask
        )
