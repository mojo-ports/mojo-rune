# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact tabular-mask keys and bounded template-state cache.

The TextSystem shaping/verification adapter and atlas-backed `ProbeSnapshot` extraction belong to
50.1. This per-owner mutable cache has no shared state or locks, matching the upstream single-thread
TextSystem ownership rule. The state core uses an explicit `held` marker and a bounded `List` while
the runtime lacks the source `Rc` strong-count and hash-map capacity accounting APIs.
"""

from std.collections import List, Optional
from std.math import isfinite
from std.memory import bitcast
from std.sys import size_of

from rune_core.tok import Family, OpticalSize, TextStyle


comptime MAX_TABULAR_LEN: Int = 64
comptime MAX_TABULAR_TEMPLATES: Int = 128
comptime MAX_TABULAR_BYTES: UInt = UInt(1) << UInt(20)
comptime DE_BRUIJN_DIGITS: String = "009989796959493929190887868584838281807767574737271706656463626160554535251504434241403323130221201100"


def canon_bits(value: Float32) -> UInt32:
    if value == 0.0:
        return UInt32(0)
    return bitcast[DType.uint32](value)


def _family_key(family: Family) -> String:
    match family:
        case Family.Sans():
            return String("sans")
        case Family.Mono():
            return String("mono")
        case Family.SystemMono():
            return String("system-mono")
        case Family.Named(var name):
            return String("named:", name.byte_length(), ":", name)


@fieldwise_init
struct OpticalSizeKey(Copyable, Equatable, ImplicitlyCopyable):
    var kind: UInt8
    var bits: UInt32

    @staticmethod
    def from_optical_size(value: OpticalSize) -> Optional[OpticalSizeKey]:
        match value:
            case OpticalSize.Auto():
                return Optional[OpticalSizeKey](OpticalSizeKey(0, 0))
            case OpticalSize.FontDefault():
                return Optional[OpticalSizeKey](OpticalSizeKey(1, 0))
            case OpticalSize.Fixed(var fixed):
                if not isfinite(fixed) or fixed <= 0.0:
                    return None
                return Optional[OpticalSizeKey](OpticalSizeKey(2, canon_bits(fixed)))


@fieldwise_init
struct TabularKey(Copyable, Equatable, ImplicitlyCopyable):
    var mask: String
    var len: UInt8
    var size_bits: UInt32
    var weight_bits: UInt32
    var family: String
    var line_height_bits: UInt32
    var tracking_bits: UInt32
    var variations: String
    var features: String
    var optical_size: OpticalSizeKey
    var italic: Bool
    var scale_bits: UInt32
    var family_features_hash: UInt64

    @staticmethod
    def from_text(
        text: String,
        style: TextStyle,
        scale: Float32,
        family_features_hash: UInt64,
    ) -> Optional[TabularKey]:
        var bytes = text.as_bytes()
        var length = len(bytes)
        if (
            length == 0
            or length > MAX_TABULAR_LEN
            or not isfinite(scale)
            or scale <= 0.0
            or not isfinite(style.size)
            or style.size <= 0.0
            or not isfinite(style.weight)
            or not isfinite(style.line_height)
            or not isfinite(style.tracking)
        ):
            return None
        var optical = OpticalSizeKey.from_optical_size(style.optical_size)
        if not optical:
            return None
        var mask_bytes = List[UInt8](capacity=length)
        var has_digit = False
        for byte in bytes:
            if byte < UInt8(0x20) or byte > UInt8(0x7E):
                return None
            if byte >= UInt8(0x30) and byte <= UInt8(0x39):
                mask_bytes.append(UInt8(0x30))
                has_digit = True
            else:
                mask_bytes.append(byte)
        if not has_digit:
            return None
        return Optional[TabularKey](
            TabularKey(
                String(unsafe_from_utf8=mask_bytes),
                UInt8(length),
                canon_bits(style.size),
                canon_bits(style.weight),
                _family_key(style.family),
                canon_bits(style.line_height),
                canon_bits(style.tracking),
                style.variations,
                style.features,
                optical.value(),
                style.italic,
                canon_bits(scale),
                family_features_hash,
            )
        )


union TabularEntryState[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    case Observed(UInt32, String)
    case Verified(Self.T, UInt)
    case Ineligible()

    def payload_bytes(self) -> UInt:
        match self:
            case Self.Verified(_, bytes):
                return bytes
            case _:
                return 0

    def is_observed(self) -> Bool:
        match self:
            case Self.Observed(_, _):
                return True
            case _:
                return False

    def is_verified(self) -> Bool:
        match self:
            case Self.Verified(_, _):
                return True
            case _:
                return False


@fieldwise_init
struct TabularCacheEntry[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var key: TabularKey
    var state: TabularEntryState[Self.T]
    var used: UInt64
    var held: Bool


struct TabularCache[T: ImplicitlyCopyable & Deinitable](Movable):
    var entries: List[TabularCacheEntry[Self.T]]
    var payload_bytes: UInt
    var tick: UInt64

    def __init__(out self):
        self.entries = List[TabularCacheEntry[Self.T]]()
        self.payload_bytes = 0
        self.tick = 0

    def len(self) -> Int:
        return len(self.entries)

    def map_bytes(self) -> UInt:
        return UInt(self.entries.capacity()) * UInt(size_of[TabularCacheEntry[Self.T]]())

    def bytes(self) -> UInt:
        return self.payload_bytes + self.map_bytes()

    def _next_tick(mut self) -> UInt64:
        if self.tick == UInt64.max:
            self.tick = 0
        else:
            self.tick += UInt64(1)
        return self.tick

    def _find(self, key: TabularKey) -> Int:
        for i in range(len(self.entries)):
            if self.entries[i].key == key:
                return i
        return -1

    def lookup(mut self, key: TabularKey) -> Optional[TabularEntryState[Self.T]]:
        var index = self._find(key)
        if index < 0:
            return None
        var entry = self.entries[index]
        entry.used = self._next_tick()
        self.entries[index] = entry
        return Optional[TabularEntryState[Self.T]](entry.state)

    def insert(
        mut self,
        key: TabularKey,
        state: TabularEntryState[Self.T],
        held: Bool = False,
    ):
        var used = self._next_tick()
        var index = self._find(key)
        if index >= 0:
            var previous = self.entries[index]
            self.payload_bytes -= min(self.payload_bytes, previous.state.payload_bytes())
            self.entries[index] = TabularCacheEntry[Self.T](key, state, used, held)
        else:
            self.entries.append(TabularCacheEntry[Self.T](key, state, used, held))
        self.payload_bytes += state.payload_bytes()
        self._evict_if_over()

    def mark_held(mut self, key: TabularKey, held: Bool):
        var index = self._find(key)
        if index < 0:
            return
        var entry = self.entries[index]
        entry.held = held
        self.entries[index] = entry

    def _drop_index(mut self, index: Int):
        var removed = self.entries.pop(index)
        self.payload_bytes -= min(self.payload_bytes, removed.state.payload_bytes())

    def _evict_if_over(mut self):
        while len(self.entries) > MAX_TABULAR_TEMPLATES or self.bytes() > MAX_TABULAR_BYTES:
            if len(self.entries) == 0:
                break
            var oldest = 0
            for i in range(1, len(self.entries)):
                if self.entries[i].used < self.entries[oldest].used:
                    oldest = i
            self._drop_index(oldest)
        if len(self.entries) == 0:
            self.entries = List[TabularCacheEntry[Self.T]]()
            self.payload_bytes = 0

    def clear(mut self):
        self.release()

    def release(mut self):
        self.entries = List[TabularCacheEntry[Self.T]]()
        self.payload_bytes = 0

    def trim(mut self, keep_held: Bool):
        if not keep_held:
            var index = 0
            while index < len(self.entries):
                if not self.entries[index].held:
                    self._drop_index(index)
                else:
                    index += 1
        if len(self.entries) == 0:
            self.release()
            return
        var floor = 16 if keep_held else 8
        var target = max(len(self.entries) + (len(self.entries) >> 2), floor)
        if self.entries.capacity() > target:
            var smaller = List[TabularCacheEntry[Self.T]](capacity=target)
            for entry in self.entries:
                smaller.append(entry)
            self.entries = smaller^
