# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded shaper caches and allocation-aware cache keys.

The cache uses small linear tables like the upstream `SmallLru`. Borrowed lookup records compare
against owned keys before the owned form is created, so hits do not allocate key storage. The
single-threaded Mojo implementation keeps cache state with the shaper instead of using thread-local
state.
"""

from std.collections import List, Optional
from std.memory import Pointer, bitcast
from std.sys import size_of
from rune_core.fx import FxHasher
from rune_font.be import Tag
from rune_font.shape_buffer import (
    Feature as FontFeature,
    ShaperData,
    ShaperInstance,
    Variation as FontVariation,
)
from rune_font.metrics import ScaledMetrics
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_text.engine.ascii_table.mod import AsciiShapeTable
from rune_text_types.engine_types import ByteTag, Feature as SpanFeature, FontMetrics, Variation


comptime DATA_CACHE_CAP: Int = 64
comptime INSTANCE_CACHE_CAP: Int = 64
comptime PLAN_CACHE_CAP: Int = 64
comptime METRICS_CACHE_CAP: Int = 128
comptime ASCII_CACHE_CAP: Int = 64
comptime ASCII_WARMUP_RUNS: UInt8 = 4
comptime ASCII_WARMUP_BYTES: Int = 64
comptime ASCII_HOT_SLOTS: Int = 16
comptime ASCII_HOT_MAX_VARS: Int = 4
comptime ASCII_HOT_MAX_FEATURES: Int = 8

# Match the upstream shaper's retained-memory estimate for cached values. Key-owned variable
# storage is counted separately using each key's capacity.
comptime EST_SHAPER_DATA_BYTES: Int = 8192
comptime EST_SHAPE_PLAN_BYTES: Int = 1024
comptime EST_SHAPER_INSTANCE_BYTES: Int = 128
comptime EST_METRICS_BYTES: Int = 96


@fieldwise_init
struct DataKey(Copyable, ImplicitlyCopyable, Equatable):
    var blob_id: UInt64
    var index: UInt32

    def __eq__(self, other: DataKey) -> Bool:
        return self.blob_id == other.blob_id and self.index == other.index


struct InstanceKey(Movable, Equatable):
    var blob_id: UInt64
    var index: UInt32
    var coords: List[Int16]

    def __init__(out self, blob_id: UInt64, index: UInt32, var coords: List[Int16]):
        self.blob_id = blob_id
        self.index = index
        self.coords = coords^

    def __eq__(self, other: Self) -> Bool:
        if self.blob_id != other.blob_id or self.index != other.index:
            return False
        if len(self.coords) != len(other.coords):
            return False
        for i in range(len(self.coords)):
            if self.coords[i] != other.coords[i]:
                return False
        return True

    def heap_bytes(self) -> Int:
        return self.coords.capacity() * size_of[Int16]()


@fieldwise_init
struct InstanceKeyRef[origin: ImmOrigin](Copyable):
    var blob_id: UInt64
    var index: UInt32
    var coords: Span[Int16, Self.origin]

    def matches(self, ref stored: InstanceKey) -> Bool:
        if self.blob_id != stored.blob_id or self.index != stored.index:
            return False
        if len(self.coords) != len(stored.coords):
            return False
        for i in range(len(self.coords)):
            if self.coords[i] != stored.coords[i]:
                return False
        return True

    def to_owned_key(self) -> InstanceKey:
        var coords = List[Int16]()
        for i in range(len(self.coords)):
            coords.append(self.coords[i])
        return InstanceKey(self.blob_id, self.index, coords^)


struct MetricsKey(Movable, Equatable):
    var blob_id: UInt64
    var index: UInt32
    var size_bits: UInt32
    var coords: List[Int16]

    def __init__(
        out self, blob_id: UInt64, index: UInt32, size_bits: UInt32, var coords: List[Int16]
    ):
        self.blob_id = blob_id
        self.index = index
        self.size_bits = size_bits
        self.coords = coords^

    def __eq__(self, other: Self) -> Bool:
        if (
            self.blob_id != other.blob_id or self.index != other.index
            or self.size_bits != other.size_bits or len(self.coords) != len(other.coords)
        ):
            return False
        for i in range(len(self.coords)):
            if self.coords[i] != other.coords[i]:
                return False
        return True

    def heap_bytes(self) -> Int:
        return self.coords.capacity() * size_of[Int16]()


@fieldwise_init
struct MetricsKeyRef[origin: ImmOrigin](Copyable):
    var blob_id: UInt64
    var index: UInt32
    var size_bits: UInt32
    var coords: Span[Int16, Self.origin]

    def matches(self, ref stored: MetricsKey) -> Bool:
        if (
            self.blob_id != stored.blob_id or self.index != stored.index
            or self.size_bits != stored.size_bits or len(self.coords) != len(stored.coords)
        ):
            return False
        for i in range(len(self.coords)):
            if self.coords[i] != stored.coords[i]:
                return False
        return True

    def to_owned_key(self) -> MetricsKey:
        var coords = List[Int16]()
        for i in range(len(self.coords)):
            coords.append(self.coords[i])
        return MetricsKey(self.blob_id, self.index, self.size_bits, coords^)


@fieldwise_init
struct PlanFeature(Copyable, ImplicitlyCopyable, Equatable):
    var tag: UInt32
    var value: UInt32

    def __eq__(self, other: PlanFeature) -> Bool:
        return self.tag == other.tag and self.value == other.value


struct PlanKey(Movable, Equatable):
    var instance: InstanceKey
    var direction: UInt8
    var script: UInt32
    var language: Optional[String]
    var features: List[PlanFeature]

    def __init__(
        out self,
        var instance: InstanceKey,
        direction: UInt8,
        script: UInt32,
        var language: Optional[String],
        var features: List[PlanFeature],
    ):
        self.instance = instance^
        self.direction = direction
        self.script = script
        self.language = language^
        self.features = features^

    def __eq__(self, other: Self) -> Bool:
        if (
            self.instance != other.instance or self.direction != other.direction
            or self.script != other.script or self.language != other.language
            or len(self.features) != len(other.features)
        ):
            return False
        for i in range(len(self.features)):
            if self.features[i] != other.features[i]:
                return False
        return True

    def heap_bytes(self) -> Int:
        var result = self.instance.heap_bytes() + self.features.capacity() * size_of[PlanFeature]()
        if self.language:
            result += self.language.value().byte_length()
        return result


@fieldwise_init
struct PlanKeyRef[coord_origin: ImmOrigin, feature_origin: ImmOrigin](Copyable):
    var instance: InstanceKeyRef[Self.coord_origin]
    var direction: UInt8
    var script: UInt32
    var language: Optional[String]
    var features: Span[FontFeature, Self.feature_origin]

    def matches(self, ref stored: PlanKey) -> Bool:
        if (
            self.direction != stored.direction or self.script != stored.script
            or self.language != stored.language or len(self.features) != len(stored.features)
            or not self.instance.matches(stored.instance)
        ):
            return False
        for i in range(len(self.features)):
            if (
                self.features[i].tag.to_u32() != stored.features[i].tag
                or self.features[i].value != stored.features[i].value
            ):
                return False
        return True

    def to_owned_key(self) -> PlanKey:
        var features = List[PlanFeature]()
        for i in range(len(self.features)):
            features.append(PlanFeature(self.features[i].tag.to_u32(), self.features[i].value))
        return PlanKey(
            self.instance.to_owned_key(), self.direction, self.script,
            self.language, features^
        )


struct LruEntry[K: Equatable & Movable & Deinitable, V: Movable & Deinitable](Movable):
    var key: Self.K
    var value: Self.V
    var stamp: UInt64

    def __init__(out self, var key: Self.K, var value: Self.V, stamp: UInt64):
        self.key = key^
        self.value = value^
        self.stamp = stamp


struct SmallLru[K: Equatable & Movable & Deinitable, V: Movable & Deinitable](Movable):
    var entries: List[LruEntry[Self.K, Self.V]]
    var cap: Int
    var tick: UInt64
    var dirty: Bool

    def __init__(out self, cap: Int):
        self.entries = List[LruEntry[Self.K, Self.V]]()
        self.cap = cap
        self.tick = 0
        self.dirty = False

    def next_tick(mut self) -> UInt64:
        self.tick += 1
        return self.tick

    def mark_dirty(mut self):
        self.dirty = True

    def take_dirty(mut self) -> Bool:
        var dirty = self.dirty
        self.dirty = False
        return dirty

    def touch(mut self, slot: Int):
        self.entries[slot].stamp = self.next_tick()

    def find_slot(self, key: Self.K) -> Optional[Int]:
        for i in range(len(self.entries)):
            if self.entries[i].key == key:
                return Optional[Int](i)
        return None

    def lookup(mut self, key: Self.K) -> Optional[Int]:
        var slot = self.find_slot(key)
        if slot:
            self.touch(slot.value())
        return slot^

    def replace_slot(mut self, slot: Int, var value: Self.V):
        self.entries[slot].value = value^
        self.touch(slot)
        self.dirty = True

    def evict_slot(self) -> Int:
        if len(self.entries) == 0:
            return 0
        var victim = 0
        for i in range(1, len(self.entries)):
            if self.entries[i].stamp < self.entries[victim].stamp:
                victim = i
        return victim

    def insert_owned(mut self, var key: Self.K, var value: Self.V) -> Tuple[Int, Bool]:
        var stamp = self.next_tick()
        self.dirty = True
        if len(self.entries) >= self.cap:
            var slot = self.evict_slot()
            self.entries[slot] = LruEntry[Self.K, Self.V](key^, value^, stamp)
            return (slot, True)
        var slot = len(self.entries)
        self.entries.append(LruEntry[Self.K, Self.V](key^, value^, stamp))
        return (slot, False)

    def insert_or_replace(mut self, var key: Self.K, var value: Self.V) -> Tuple[Int, Bool]:
        """Inserts a key or replaces its existing value, returning slot and replacement/eviction."""
        var existing = self.find_slot(key)
        if existing:
            var slot = existing.value()
            self.replace_slot(slot, value^)
            return (slot, True)
        return self.insert_owned(key^, value^)

    def clear(mut self):
        if len(self.entries) > 0:
            self.dirty = True
        self.entries.clear()
        self.tick = 0


def oldest_slot(stamps: List[UInt64], tick: UInt64, pin: Optional[UInt8]) -> Int:
    if len(stamps) == 0:
        return 0
    var best = Int(0)
    if pin and pin.value() == 0 and len(stamps) > 1:
        best = 1
    var best_age = tick - stamps[best]
    for i in range(1, len(stamps)):
        if not pin or pin.value() != UInt8(i):
            var age = tick - stamps[i]
            if age > best_age:
                best_age = age
                best = i
    return best


def find_instance_slot[origin: ImmOrigin, V: Movable & Deinitable](
    cache: SmallLru[InstanceKey, V], key: InstanceKeyRef[origin]
) -> Optional[Int]:
    for i in range(len(cache.entries)):
        if key.matches(cache.entries[i].key):
            return Optional[Int](i)
    return None


def lookup_instance_slot[origin: ImmOrigin, V: Movable & Deinitable](
    mut cache: SmallLru[InstanceKey, V], key: InstanceKeyRef[origin]
) -> Optional[Int]:
    var slot = find_instance_slot(cache, key)
    if slot:
        cache.touch(slot.value())
    return slot^


def find_metrics_slot[origin: ImmOrigin, V: Movable & Deinitable](
    cache: SmallLru[MetricsKey, V], key: MetricsKeyRef[origin]
) -> Optional[Int]:
    for i in range(len(cache.entries)):
        if key.matches(cache.entries[i].key):
            return Optional[Int](i)
    return None


def lookup_metrics_slot[origin: ImmOrigin, V: Movable & Deinitable](
    mut cache: SmallLru[MetricsKey, V], key: MetricsKeyRef[origin]
) -> Optional[Int]:
    var slot = find_metrics_slot(cache, key)
    if slot:
        cache.touch(slot.value())
    return slot^


def find_plan_slot[coord_origin: ImmOrigin, feature_origin: ImmOrigin, V: Movable & Deinitable](
    cache: SmallLru[PlanKey, V], key: PlanKeyRef[coord_origin, feature_origin]
) -> Optional[Int]:
    for i in range(len(cache.entries)):
        if key.matches(cache.entries[i].key):
            return Optional[Int](i)
    return None


def lookup_plan_slot[coord_origin: ImmOrigin, feature_origin: ImmOrigin, V: Movable & Deinitable](
    mut cache: SmallLru[PlanKey, V], key: PlanKeyRef[coord_origin, feature_origin]
) -> Optional[Int]:
    var slot = find_plan_slot(cache, key)
    if slot:
        cache.touch(slot.value())
    return slot^


struct AsciiTableState(Movable):
    """Cold-run warmup, a ready safe table, or a cached ineligible plan."""

    var state: UInt8
    var cold_runs: UInt8
    var table: Optional[AsciiShapeTable]

    def __init__(out self, cold_runs: UInt8):
        self.state = 0
        self.cold_runs = cold_runs
        self.table = None

    @staticmethod
    def cold(cold_runs: UInt8) -> AsciiTableState:
        return AsciiTableState(cold_runs)

    @staticmethod
    def ready(var table: AsciiShapeTable) -> AsciiTableState:
        var out = AsciiTableState(0)
        out.state = 1
        out.table = Optional[AsciiShapeTable](table^)
        return out^

    @staticmethod
    def ineligible() -> AsciiTableState:
        var out = AsciiTableState(0)
        out.state = 2
        return out^

    def is_cold(self) -> Bool:
        return self.state == 0

    def is_ready(self) -> Bool:
        return self.state == 1 and self.table

    def is_ineligible(self) -> Bool:
        return self.state == 2

    def heap_bytes(self) -> Int:
        if self.table:
            return self.table.value().heap_bytes()
        return 0


struct NormalizedCoords(Movable):
    """Canonical normalized coordinates, empty for static and default instances."""

    var values: List[Int16]

    def __init__(out self):
        self.values = List[Int16]()

    @staticmethod
    def resolve[synth_origin: ImmOrigin, variation_origin: ImmOrigin](
        font: FontRef, synth: Span[Variation, synth_origin], variations: Span[Variation, variation_origin]
    ) -> NormalizedCoords:
        var out = NormalizedCoords()
        if len(synth) + len(variations) == 0:
            return out^
        var settings = List[FontVariation]()
        for item in synth:
            var tag = Tag.from_u32(
                (UInt32(item.tag[0]) << 24) | (UInt32(item.tag[1]) << 16)
                | (UInt32(item.tag[2]) << 8) | UInt32(item.tag[3])
            )
            settings.append(FontVariation(tag, item.value))
        for item in variations:
            var tag = Tag.from_u32(
                (UInt32(item.tag[0]) << 24) | (UInt32(item.tag[1]) << 16)
                | (UInt32(item.tag[2]) << 8) | UInt32(item.tag[3])
            )
            settings.append(FontVariation(tag, item.value))
        var instance = ShaperInstance.from_variations(font, settings)
        var has_nonzero = False
        for coord in instance.coords:
            if coord != 0:
                has_nonzero = True
                break
        if has_nonzero:
            out.values = instance.coords.copy()
        return out^

    def as_span(ref self) -> Span[Int16, origin_of(self)]:
        var data = Pointer[Int16, origin_of(self)](
            unsafe_from_address=Int(self.values.unsafe_ptr())
        )
        return Span(unsafe_ptr=data, length=len(self.values))

    def heap_bytes(self) -> Int:
        return self.values.capacity() * size_of[Int16]()


@fieldwise_init
struct MetricsValue(Copyable, ImplicitlyCopyable):
    var metrics: FontMetrics
    var units_per_em: Float32


def _font_metrics_from_scaled(metrics: ScaledMetrics, font_size: Float32) -> FontMetrics:
    var fallback_size = font_size / 18.0
    var underline_offset = -fallback_size
    var underline_size = fallback_size
    if metrics.underline:
        underline_offset = metrics.underline.value().offset
        underline_size = metrics.underline.value().thickness
    var strike_offset = metrics.ascent / 2.0
    var strike_size = fallback_size
    if metrics.strikeout:
        strike_offset = metrics.strikeout.value().offset
        strike_size = metrics.strikeout.value().thickness
    return FontMetrics(
        metrics.ascent,
        -metrics.descent,
        metrics.leading,
        underline_offset,
        underline_size,
        strike_offset,
        strike_size,
        metrics.cap_height,
        metrics.x_height,
    )


def get_shaper_data(mut cache: SmallLru[DataKey, ShaperData], blob_id: UInt64, index: UInt32, font: FontRef) -> Tuple[Int, Bool]:
    var existing = cache.lookup(DataKey(blob_id, index))
    if existing:
        return (existing.value(), False)
    var data = ShaperData(font)
    return cache.insert_owned(DataKey(blob_id, index), data^)


def get_instance(
    mut cache: SmallLru[InstanceKey, ShaperInstance],
    blob_id: UInt64,
    index: UInt32,
    ref coords: NormalizedCoords,
) -> Tuple[Int, Bool]:
    var key_ref = InstanceKeyRef(blob_id, index, coords.as_span())
    var existing = lookup_instance_slot(cache, key_ref)
    if existing:
        return (existing.value(), False)
    var key = key_ref.to_owned_key()
    var value = ShaperInstance()
    value.coords = coords.values.copy()
    return cache.insert_owned(key^, value^)


def resolve_metrics_in(
    mut cache: SmallLru[MetricsKey, MetricsValue],
    mut ascii_hot: AsciiHotCache,
    blob_id: UInt64,
    index: UInt32,
    font_size: Float32,
    ref coords: NormalizedCoords,
    ref font_bytes: List[UInt8],
) -> Tuple[Int, FontMetrics, Float32, Bool]:
    var key_ref = MetricsKeyRef(blob_id, index, bitcast[DType.uint32](font_size), coords.as_span())
    var existing = lookup_metrics_slot(cache, key_ref)
    if existing:
        var value = cache.entries[existing.value()].value
        return (existing.value(), value.metrics, value.units_per_em, False)
    var value = MetricsValue(FontMetrics.fallback(font_size), 1000.0)
    try:
        var font = FontRef(font_bytes.copy(), index)
        var scaled = font.scaled_metrics(Optional[Float32](font_size), coords.values.copy())
        value = MetricsValue(
            _font_metrics_from_scaled(scaled, font_size), Float32(scaled.units_per_em)
        )
    except:
        pass
    var owned_key = key_ref.to_owned_key()
    var insert_result = cache.insert_owned(owned_key^, value)
    var slot = insert_result[0]
    var evicted = insert_result[1]
    if evicted:
        ascii_hot.clear()
    var out = cache.entries[slot].value
    return (slot, out.metrics, out.units_per_em, True)


@fieldwise_init
struct AsciiHotVar(Copyable, ImplicitlyCopyable, Equatable):
    var tag: UInt32
    var value_bits: UInt32

    def __eq__(self, other: AsciiHotVar) -> Bool:
        return self.tag == other.tag and self.value_bits == other.value_bits


@fieldwise_init
struct AsciiHotFeature(Copyable, ImplicitlyCopyable, Equatable):
    var tag: UInt32
    var value: UInt32

    def __eq__(self, other: AsciiHotFeature) -> Bool:
        return self.tag == other.tag and self.value == other.value


@fieldwise_init
struct AsciiHotKeyRef[synth_origin: ImmOrigin, variation_origin: ImmOrigin, feature_origin: ImmOrigin](Copyable):
    var blob_id: UInt64
    var face_index: UInt32
    var size_bits: UInt32
    var disable_liga: Bool
    var synth: Span[Variation, Self.synth_origin]
    var variations: Span[Variation, Self.variation_origin]
    var features: Span[SpanFeature, Self.feature_origin]
    var hash: UInt64

    @staticmethod
    def try_new[source_origin: ImmOrigin, variation_source_origin: ImmOrigin, feature_source_origin: ImmOrigin](
        blob_id: UInt64,
        face_index: UInt32,
        size_bits: UInt32,
        disable_liga: Bool,
        synth: Span[Variation, source_origin],
        variations: Span[Variation, variation_source_origin],
        features: Span[SpanFeature, feature_source_origin],
    ) -> Optional[AsciiHotKeyRef[source_origin, variation_source_origin, feature_source_origin]]:
        if len(synth) + len(variations) > ASCII_HOT_MAX_VARS:
            return None
        if len(features) > ASCII_HOT_MAX_FEATURES:
            return None
        var h = FxHasher()
        h.write_u64(blob_id)
        h.write_u64((UInt64(face_index) << 32) | UInt64(size_bits))
        h.write_u16(
            (UInt16(1 if disable_liga else 0) << 8)
            | (UInt16(len(synth) + len(variations)) << 4)
            | UInt16(len(features))
        )
        for item in synth:
            var tag = (UInt32(item.tag[0]) << 24) | (UInt32(item.tag[1]) << 16) | (UInt32(item.tag[2]) << 8) | UInt32(item.tag[3])
            h.write_u64((UInt64(tag) << 32) | UInt64(bitcast[DType.uint32](item.value)))
        for item in variations:
            var tag = (UInt32(item.tag[0]) << 24) | (UInt32(item.tag[1]) << 16) | (UInt32(item.tag[2]) << 8) | UInt32(item.tag[3])
            h.write_u64((UInt64(tag) << 32) | UInt64(bitcast[DType.uint32](item.value)))
        for item in features:
            h.write_u64((UInt64(_byte_tag_u32(item.tag)) << 32) | UInt64(item.value))
        return Optional[AsciiHotKeyRef[source_origin, variation_source_origin, feature_source_origin]](
            AsciiHotKeyRef[source_origin, variation_source_origin, feature_source_origin](
                blob_id, face_index, size_bits, disable_liga, synth, variations, features, h.finish()
            )
        )

    def matches(self, ref stored: AsciiHotKey) -> Bool:
        if (
            self.blob_id != stored.blob_id or self.face_index != stored.face_index
            or self.size_bits != stored.size_bits or self.disable_liga != stored.disable_liga
            or len(self.synth) + len(self.variations) != len(stored.vars)
            or len(self.features) != len(stored.features)
        ):
            return False
        var at = 0
        for item in self.synth:
            if stored.vars[at].tag != _byte_tag_u32(item.tag) or stored.vars[at].value_bits != bitcast[DType.uint32](item.value):
                return False
            at += 1
        for item in self.variations:
            if stored.vars[at].tag != _byte_tag_u32(item.tag) or stored.vars[at].value_bits != bitcast[DType.uint32](item.value):
                return False
            at += 1
        for i in range(len(self.features)):
            if (
                stored.features[i].tag != _byte_tag_u32(self.features[i].tag)
                or stored.features[i].value != UInt32(self.features[i].value)
            ):
                return False
        return True

    def to_owned_key(self) -> AsciiHotKey:
        var vars = List[AsciiHotVar]()
        var features = List[AsciiHotFeature]()
        for item in self.synth:
            vars.append(AsciiHotVar(_byte_tag_u32(item.tag), bitcast[DType.uint32](item.value)))
        for item in self.variations:
            vars.append(AsciiHotVar(_byte_tag_u32(item.tag), bitcast[DType.uint32](item.value)))
        for item in self.features:
            features.append(AsciiHotFeature(_byte_tag_u32(item.tag), UInt32(item.value)))
        return AsciiHotKey(
            self.blob_id, self.face_index, self.size_bits, self.disable_liga, vars^, features^
        )


def _byte_tag_u32(tag: ByteTag) -> UInt32:
    return (UInt32(tag[0]) << 24) | (UInt32(tag[1]) << 16) | (UInt32(tag[2]) << 8) | UInt32(tag[3])


struct AsciiHotKey(Movable):
    var blob_id: UInt64
    var face_index: UInt32
    var size_bits: UInt32
    var disable_liga: Bool
    var vars: List[AsciiHotVar]
    var features: List[AsciiHotFeature]

    def __init__(
        out self,
        blob_id: UInt64,
        face_index: UInt32,
        size_bits: UInt32,
        disable_liga: Bool,
        var vars: List[AsciiHotVar],
        var features: List[AsciiHotFeature],
    ):
        self.blob_id = blob_id
        self.face_index = face_index
        self.size_bits = size_bits
        self.disable_liga = disable_liga
        self.vars = vars^
        self.features = features^

    def heap_bytes(self) -> Int:
        return self.vars.capacity() * size_of[AsciiHotVar]() + self.features.capacity() * size_of[AsciiHotFeature]()


struct AsciiHotEntry(Movable):
    var hash: UInt64
    var stamp: UInt64
    var key: AsciiHotKey
    var ascii_slot: UInt8
    var metrics_slot: UInt8

    def __init__(out self, hash: UInt64, stamp: UInt64, var key: AsciiHotKey, ascii_slot: UInt8, metrics_slot: UInt8):
        self.hash = hash
        self.stamp = stamp
        self.key = key^
        self.ascii_slot = ascii_slot
        self.metrics_slot = metrics_slot


struct AsciiHotCache(Movable):
    var entries: List[AsciiHotEntry]
    var tick: UInt64
    var generation: UInt64
    var last: Int

    def __init__(out self):
        self.entries = List[AsciiHotEntry]()
        self.tick = 0
        self.generation = 0
        self.last = 0

    def len(self) -> Int:
        return len(self.entries)

    def retained_bytes(self) -> Int:
        var total = 0
        for i in range(len(self.entries)):
            total += self.entries[i].key.heap_bytes()
        return total

    def clear(mut self):
        self.entries.clear()
        self.last = 0
        self.tick = 0
        self.generation += 1

    def _touch(mut self, slot: Int):
        if self.last != slot:
            self.tick += 1
            self.entries[slot].stamp = self.tick
            self.last = slot

    def get[synth_origin: ImmOrigin, variation_origin: ImmOrigin, feature_origin: ImmOrigin](
        mut self, key: AsciiHotKeyRef[synth_origin, variation_origin, feature_origin]
    ) -> Optional[Tuple[Int, Int]]:
        if len(self.entries) == 0:
            return None
        if self.last >= 0 and self.last < len(self.entries):
            if self.entries[self.last].hash == key.hash and key.matches(self.entries[self.last].key):
                return Optional[Tuple[Int, Int]](
                    (Int(self.entries[self.last].ascii_slot), Int(self.entries[self.last].metrics_slot))
                )
        for i in range(len(self.entries)):
            if i != self.last and self.entries[i].hash == key.hash and key.matches(self.entries[i].key):
                var result = (Int(self.entries[i].ascii_slot), Int(self.entries[i].metrics_slot))
                self._touch(i)
                return Optional[Tuple[Int, Int]](result)
        return None

    def insert[synth_origin: ImmOrigin, variation_origin: ImmOrigin, feature_origin: ImmOrigin](
        mut self,
        key: AsciiHotKeyRef[synth_origin, variation_origin, feature_origin],
        ascii_slot: Int,
        metrics_slot: Int,
    ):
        for i in range(len(self.entries)):
            if self.entries[i].hash == key.hash and key.matches(self.entries[i].key):
                self.entries[i].ascii_slot = UInt8(ascii_slot)
                self.entries[i].metrics_slot = UInt8(metrics_slot)
                self._touch(i)
                return
        var slot = len(self.entries)
        var stamp = self.tick + 1
        self.tick = stamp
        if slot < ASCII_HOT_SLOTS:
            self.entries.append(
                AsciiHotEntry(key.hash, stamp, key.to_owned_key(), UInt8(ascii_slot), UInt8(metrics_slot))
            )
            self.last = slot
            return
        var oldest = 0
        var oldest_age = self.tick - self.entries[0].stamp
        for i in range(1, len(self.entries)):
            var age = self.tick - self.entries[i].stamp
            if age > oldest_age:
                oldest = i
                oldest_age = age
        self.entries[oldest] = AsciiHotEntry(
            key.hash, stamp, key.to_owned_key(), UInt8(ascii_slot), UInt8(metrics_slot)
        )
        self.last = oldest


def shaper_data_cache_retained_bytes(
    cache: SmallLru[DataKey, ShaperData]
) -> Int:
    return len(cache.entries) * EST_SHAPER_DATA_BYTES


def instance_cache_retained_bytes(
    cache: SmallLru[InstanceKey, ShaperInstance]
) -> Int:
    var total = len(cache.entries) * EST_SHAPER_INSTANCE_BYTES
    for i in range(len(cache.entries)):
        total += cache.entries[i].key.heap_bytes()
    return total


def plan_cache_retained_bytes(cache: SmallLru[PlanKey, ShapePlan]) -> Int:
    var total = len(cache.entries) * EST_SHAPE_PLAN_BYTES
    for i in range(len(cache.entries)):
        total += cache.entries[i].key.heap_bytes()
    return total


def metrics_cache_retained_bytes(
    cache: SmallLru[MetricsKey, MetricsValue]
) -> Int:
    var total = len(cache.entries) * EST_METRICS_BYTES
    for i in range(len(cache.entries)):
        total += cache.entries[i].key.heap_bytes()
    return total


def ascii_cache_retained_bytes(
    cache: SmallLru[PlanKey, AsciiTableState]
) -> Int:
    var total = len(cache.entries) * size_of[AsciiTableState]()
    for i in range(len(cache.entries)):
        total += cache.entries[i].key.heap_bytes()
        total += cache.entries[i].value.heap_bytes()
    return total
