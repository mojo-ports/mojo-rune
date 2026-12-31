# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cache.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core keyed layout cache and compact prepared-entry state.

The cache owns all mutable state, so instances remain single-threaded and require no lock. Tracker
and recycle-pool state are attached here; retirement and eviction hooks belong to later parts.
"""
from std.collections import Optional
from std.memory import ArcPointer, Pointer, bitcast
from std.math import isfinite

from rune_text.layout.cache.fast import KeyMap
from rune_text.layout.cache.prob_ring import ProbRing, PROB_MAX_AGE_COMMITS
from rune_text.layout.cache.pool import (
    len_slots,
    new_broken_paragraph_pool,
    push_rc_deferred,
    recycled_bytes as pool_recycled_bytes,
    remember_owned_cap as pool_remember_owned_cap,
    take_broken_nearest,
    take_owned_cap as pool_take_owned_cap,
)
from rune_text.layout.cache.tracker.mod import LayoutTrackerHandle
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import get
from rune_text.shared_types_47_1 import BrokenParagraphPool, Keep, PlainHitL0


comptime UNCONSTRAINED_BIT: UInt32 = UInt32(1) << 31
comptime REPEAT_PROBE_BIT: UInt32 = UInt32(1) << 30
comptime PROMOTED_BIT: UInt32 = UInt32(1) << 29
comptime TRACKED_WHOLE_BIT: UInt32 = UInt32(1) << 28
comptime ENTRY_FLAGS_MASK: UInt32 = UNCONSTRAINED_BIT | REPEAT_PROBE_BIT | PROMOTED_BIT | TRACKED_WHOLE_BIT
comptime PREPARED_MASK: UInt32 = ~ENTRY_FLAGS_MASK
comptime SINGLE_LINE_MARGIN: Float32 = 1.0 / 64.0


def _nan32() -> Float32:
    return bitcast[DType.float32](UInt32(0x7FC00000))


def single_line_advance(
    mut layout: BrokenParagraph, text: String, eligible: Bool
) -> Float32:
    """Reusable device-pixel advance, or NaN when the shape depends on the requested width.
    """
    if (
        not eligible
        or layout.shaped.base_level.is_rtl()
        or len(layout.lines) != 1
    ):
        return _nan32()
    var bytes = text.as_bytes()
    for byte in bytes:
        if byte == UInt8(10) or byte == UInt8(13):
            return _nan32()
    var line = get(layout, 0)
    if not line:
        return _nan32()
    var view = line.value()
    var metrics = view.metrics()
    if (
        view.text_range() != (0, len(bytes))
        or metrics.offset != 0.0
        or metrics.indent != 0.0
        or metrics.hanging_advance > 0.0
    ):
        return _nan32()
    var advance = max(max(layout.full_width, layout.width), metrics.advance)
    if isfinite(advance) and advance >= 0.0:
        return advance
    return _nan32()


def _generation_delta(newer: UInt32, older: UInt32) -> UInt32:
    if newer >= older:
        return newer - older
    return UInt32(UInt64(newer) + UInt64(0x100000000) - UInt64(older))


struct Entry[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    """Cached value, byte cost, shape key and the packed generation flags from `cache.rs`.
    """

    var value: Self.T
    var used: UInt32
    var cost: UInt32
    var shape: UInt64
    var prepared: UInt32
    var single_line_adv: Float32
    var tracker_token: UInt
    var pinned: Bool

    def __init__(
        out self, value: Self.T, used: UInt32, cost: UInt32, shape: UInt64
    ):
        self.value = value
        self.used = used
        self.cost = cost
        self.shape = shape
        self.prepared = 0
        self.single_line_adv = _nan32()
        self.tracker_token = 0
        self.pinned = False

    def with_min_cost(self, min_cost: UInt64) -> Self:
        var out = self.copy()
        if min_cost > UInt64(out.cost):
            out.cost = UInt32(min(min_cost, UInt64(UInt32.max)))
        return out^

    def shape_key(self) -> UInt64:
        return self.shape

    def with_tracker_token(self, token: UInt) -> Self:
        var out = self.copy()
        out.tracker_token = token
        return out^

    def with_pinned(self, pinned: Bool) -> Self:
        var out = self.copy()
        out.pinned = pinned
        return out^

    def is_pinned(self) -> Bool:
        return self.pinned

    def with_tracked_whole(self) -> Self:
        var out = self.copy()
        out.prepared |= TRACKED_WHOLE_BIT
        return out^

    def is_tracked_whole(self) -> Bool:
        return (self.prepared & TRACKED_WHOLE_BIT) != 0

    def with_single_line_adv(self, advance: Float32) -> Self:
        var out = self.copy()
        out.single_line_adv = advance
        return out^

    def with_unconstrained(self, value: Bool) -> Self:
        var out = self.copy()
        if value:
            out.prepared |= UNCONSTRAINED_BIT
        else:
            out.prepared &= ~UNCONSTRAINED_BIT
        return out^

    def clear_unconstrained(mut self):
        self.prepared &= ~UNCONSTRAINED_BIT

    def is_unconstrained(self) -> Bool:
        return (self.prepared & UNCONSTRAINED_BIT) != 0

    def is_repeat_probe(self) -> Bool:
        return (self.prepared & REPEAT_PROBE_BIT) != 0

    def set_repeat_probe(mut self):
        self.prepared |= REPEAT_PROBE_BIT

    def touch(mut self, generation: UInt32):
        if self.used != generation:
            self.used = generation
            self.prepared |= PROMOTED_BIT

    def is_promoted(self) -> Bool:
        return (self.prepared & PROMOTED_BIT) != 0

    def with_promoted(self, value: Bool) -> Self:
        var out = self.copy()
        if value:
            out.prepared |= PROMOTED_BIT
        else:
            out.prepared &= ~PROMOTED_BIT
        return out^

    def promote(mut self) -> Bool:
        if self.is_promoted():
            return False
        self.prepared |= PROMOTED_BIT
        return True

    def demote(mut self):
        self.prepared &= ~PROMOTED_BIT

    def prepared_pass(self) -> UInt32:
        return self.prepared & PREPARED_MASK

    def set_prepared_pass(mut self, value: UInt32):
        self.prepared = (self.prepared & ENTRY_FLAGS_MASK) | (
            value & PREPARED_MASK
        )

    def fits_single_line(self, max_width: Optional[Float32]) -> Bool:
        if not isfinite(self.single_line_adv):
            return False
        if (
            max_width
            and max_width.value() < self.single_line_adv + SINGLE_LINE_MARGIN
        ):
            return False
        return True


@fieldwise_init
struct CachedElision(Copyable, ImplicitlyCopyable):
    """A cached elision range that shares its BrokenParagraph layout owner."""

    var layout: ArcPointer[BrokenParagraph]
    var head: UInt
    var tail: UInt

    def layout_token(self) -> UInt:
        return UInt(Int(Pointer(to=self.layout[])))


struct Cache[T: ImplicitlyCopyable & Deinitable](Movable):
    """Single-threaded cache core with owned tracker and optional recycle pool.
    """

    var map: KeyMap[Entry[Self.T]]
    var bytes: UInt64
    var used_gen: UInt32
    var used_gen_bytes: UInt64
    var oldest_prob_gen: UInt32
    var prob_bytes_: UInt64
    var has_probationary_: Bool
    var tracker: LayoutTrackerHandle
    var recycle: Optional[BrokenParagraphPool]
    var prob_ring: Optional[ProbRing]
    var prob_ring_overflow_: Bool

    def __init__(out self):
        self.map = KeyMap[Entry[Self.T]]()
        self.bytes = 0
        self.used_gen = 0
        self.used_gen_bytes = 0
        self.oldest_prob_gen = 0
        self.prob_bytes_ = 0
        self.has_probationary_ = False
        self.tracker = LayoutTrackerHandle.shared()
        self.recycle = None
        self.prob_ring = None
        self.prob_ring_overflow_ = False

    def len(self) -> Int:
        return len(self.map)

    def total_bytes(self) -> UInt64:
        return self.bytes

    def map_bytes(self) -> UInt64:
        # Mojo Dict does not expose bucket capacity; report payload accounting only.
        return 0

    def heap_bytes(self) -> UInt64:
        var map = self.map_bytes()
        if UInt64.max - self.bytes < map:
            return UInt64.max
        return self.bytes + map

    def tracked_active_bytes(self) -> UInt64:
        return self.tracker.active_bytes()

    def use_tracker(mut self, tracker: LayoutTrackerHandle):
        """Use a tracker shared with sibling caches owned by one text system."""
        self.tracker = tracker

    def recycled_bytes(self) -> UInt:
        if self.recycle:
            return pool_recycled_bytes(self.recycle.value())
        return 0

    def tracked_layout_acquire(mut self, addr: UInt, cost: UInt32) raises:
        self.tracker.acquire_ptr(addr, cost)

    def tracked_layout_release(
        mut self, addr: UInt, externally_pinned: Bool
    ) raises:
        self.tracker.release_ptr(addr, externally_pinned)

    def tracked_layout_adjust(mut self, addr: UInt, delta: Int64):
        self.tracker.adjust_ptr(addr, delta)

    def recycle_owned_layout(
        mut self, var layout: ArcPointer[BrokenParagraph]
    ) raises:
        if not self.recycle:
            var tracker_ptr = self.tracker.inner.ptr()
            var gauge = Pointer[UInt8, MutUntrackedOrigin](
                unsafe_from_address=Int(tracker_ptr)
            )
            self.recycle = Optional[BrokenParagraphPool](
                new_broken_paragraph_pool(gauge)
            )
        ref pool = self.recycle.value()
        var retained = pool_take_owned_cap(pool, layout)
        _ = push_rc_deferred(pool, layout^, retained)

    def remember_owned_cap(
        mut self,
        layout: ArcPointer[BrokenParagraph],
        text_len: UInt,
        cap: UInt,
    ):
        if not self.recycle:
            var tracker_ptr = self.tracker.inner.ptr()
            var gauge = Pointer[UInt8, MutUntrackedOrigin](
                unsafe_from_address=Int(tracker_ptr)
            )
            self.recycle = Optional[BrokenParagraphPool](
                new_broken_paragraph_pool(gauge)
            )
        pool_remember_owned_cap(self.recycle.value(), layout, text_len, cap)

    def take_owned_cap(
        mut self, layout: ArcPointer[BrokenParagraph]
    ) raises -> UInt:
        if not self.recycle:
            return 0
        return pool_take_owned_cap(self.recycle.value(), layout)

    def take_recycled_layout(
        mut self, want: UInt
    ) raises -> Optional[ArcPointer[BrokenParagraph]]:
        if not self.recycle or len_slots(self.recycle.value()) == 0:
            return None
        return Optional[ArcPointer[BrokenParagraph]](
            take_broken_nearest(self.recycle.value(), want)
        )

    def contains_key(self, key: UInt64) -> Bool:
        return key in self.map

    def get(self, key: UInt64) -> Optional[Entry[Self.T]]:
        return self.map.get(key)

    def keys(self) -> List[UInt64]:
        var out = List[UInt64]()
        for key in self.map:
            out.append(key)
        return out^

    def replace_entry(mut self, key: UInt64, entry: Entry[Self.T]) raises:
        if key not in self.map:
            return
        self.map[key] = entry
        self._rescan_probationary()
        if not entry.is_promoted():
            self._push_prob_ring(key, entry.used)

    def prob_ring_overflow(self) -> Bool:
        return self.prob_ring_overflow_

    def prob_ring_len(self) -> Int:
        if self.prob_ring:
            return self.prob_ring.value().len()
        return 0

    def take_expired_prob_ring(
        mut self, generation: UInt32
    ) -> List[Tuple[UInt64, UInt32]]:
        if self.prob_ring_overflow_ or not self.prob_ring:
            return List[Tuple[UInt64, UInt32]]()
        return self.prob_ring.value().take_expired(generation)

    def mark_prob_ring_overflow(mut self):
        self.prob_ring = None
        self.prob_ring_overflow_ = True

    def rebuild_prob_ring(mut self, generation: UInt32) raises:
        var ring = ProbRing()
        var has_expired = False
        for key in self.map:
            var entry = self.map[key]
            if entry.is_promoted():
                continue
            if (
                _generation_delta(generation, entry.used)
                > PROB_MAX_AGE_COMMITS
                or not ring.push(key, entry.used)
            ):
                has_expired = True
                break
        if has_expired:
            self.mark_prob_ring_overflow()
        else:
            self.prob_ring = Optional[ProbRing](ring^)
            self.prob_ring_overflow_ = False

    def insert(mut self, key: UInt64, entry: Entry[Self.T]) raises:
        var replacing = key in self.map
        var rescan_prob = False
        if entry.tracker_token != 0:
            self.tracker.acquire_ptr(entry.tracker_token, entry.cost)
        if key in self.map:
            var previous = self.map[key]
            if previous.tracker_token != 0:
                self.tracker.release_ptr(previous.tracker_token, False)
            self.bytes -= min(self.bytes, UInt64(previous.cost))
            if previous.used == self.used_gen:
                self.used_gen_bytes -= min(
                    self.used_gen_bytes, UInt64(previous.cost)
                )
            if not previous.is_promoted():
                self.prob_bytes_ -= min(self.prob_bytes_, UInt64(previous.cost))
                rescan_prob = (
                    self.has_probationary_
                    and previous.used == self.oldest_prob_gen
                )
        self.map[key] = entry
        self.bytes += UInt64(entry.cost)
        if len(self.map) == 1 or (
            not replacing and entry.used == self.used_gen
        ):
            if len(self.map) == 1:
                self.used_gen = entry.used
                self.used_gen_bytes = UInt64(entry.cost)
            else:
                self.used_gen_bytes += UInt64(entry.cost)
        elif entry.used == self.used_gen:
            self.used_gen_bytes += UInt64(entry.cost)
        elif _generation_delta(entry.used, self.used_gen) < UInt32(0x80000000):
            self.used_gen = entry.used
            self.used_gen_bytes = UInt64(entry.cost)
        if not entry.is_promoted():
            if not self.has_probationary_:
                self.has_probationary_ = True
                self.oldest_prob_gen = entry.used
                self.prob_bytes_ = UInt64(entry.cost)
            else:
                var old_diff = _generation_delta(
                    self.oldest_prob_gen, entry.used
                )
                if old_diff != 0 and old_diff < UInt32(0x80000000):
                    self.oldest_prob_gen = entry.used
                self.prob_bytes_ += UInt64(entry.cost)
        elif not self.has_probationary_:
            self.prob_bytes_ = 0
        if self.prob_bytes_ == 0:
            self.has_probationary_ = False
        if not entry.is_promoted():
            self._push_prob_ring(key, entry.used)
        if rescan_prob:
            self._rescan_probationary()

    def remove(
        mut self, key: UInt64, externally_pinned: Bool = True
    ) raises -> Optional[Entry[Self.T]]:
        if key not in self.map:
            return None
        var entry = self.map.pop(key)
        if entry.tracker_token != 0:
            self.tracker.release_ptr(entry.tracker_token, externally_pinned)
        self.bytes -= min(self.bytes, UInt64(entry.cost))
        if entry.used == self.used_gen:
            self.used_gen_bytes -= min(self.used_gen_bytes, UInt64(entry.cost))
        if not entry.is_promoted():
            self.prob_bytes_ -= min(self.prob_bytes_, UInt64(entry.cost))
        if not self.has_probationary_:
            self.prob_bytes_ = 0
        elif entry.used == self.oldest_prob_gen and not entry.is_promoted():
            self._rescan_probationary()
        if len(self.map) == 0:
            self.prob_ring = None
            self.prob_ring_overflow_ = False
        return Optional[Entry[Self.T]](entry)

    def note_used_touch(
        mut self, generation: UInt32, cost: UInt32, was_promoted: Bool
    ):
        if self.used_gen == generation:
            self.used_gen_bytes += UInt64(cost)
        elif _generation_delta(generation, self.used_gen) < UInt32(0x80000000):
            self.used_gen = generation
            self.used_gen_bytes = UInt64(cost)
        if not was_promoted:
            self.prob_bytes_ -= min(self.prob_bytes_, UInt64(cost))
            if self.prob_bytes_ == 0:
                self.has_probationary_ = False

    def has_probationary(self) -> Bool:
        return self.has_probationary_

    def oldest_prob_gen_value(self) -> UInt32:
        return self.oldest_prob_gen

    def prob_bytes(self) -> UInt64:
        return self.prob_bytes_ if self.has_probationary_ else 0

    def note_prob_entry(mut self, key: UInt64, used: UInt32, cost: UInt32):
        if not self.has_probationary_:
            self.has_probationary_ = True
            self.oldest_prob_gen = used
            self.prob_bytes_ = UInt64(cost)
        else:
            var diff = _generation_delta(self.oldest_prob_gen, used)
            if diff != 0 and diff < UInt32(0x80000000):
                self.oldest_prob_gen = used
            self.prob_bytes_ += UInt64(cost)

    def sync_prob_scan(mut self, has_prob: Bool, oldest: UInt32, bytes: UInt64):
        self.has_probationary_ = has_prob
        self.oldest_prob_gen = oldest
        self.prob_bytes_ = bytes if has_prob else 0

    def get_mut_touch(
        mut self, key: UInt64, generation: UInt32
    ) raises -> Optional[Entry[Self.T]]:
        if key not in self.map:
            return None
        var entry = self.map[key]
        var was_used = entry.used
        var was_promoted = entry.is_promoted()
        entry.touch(generation)
        if was_used != generation:
            self.note_used_touch(generation, entry.cost, was_promoted)
        self.map[key] = entry
        if (
            was_used != generation
            and not was_promoted
            and self.has_probationary_
        ):
            self._rescan_probationary()
        return Optional[Entry[Self.T]](entry)

    def _rescan_probationary(mut self) raises:
        self.has_probationary_ = False
        self.prob_bytes_ = 0
        for key in self.map:
            var entry = self.map[key]
            if entry.is_promoted():
                continue
            if not self.has_probationary_:
                self.has_probationary_ = True
                self.oldest_prob_gen = entry.used
            else:
                var diff = _generation_delta(self.oldest_prob_gen, entry.used)
                if diff != 0 and diff < UInt32(0x80000000):
                    self.oldest_prob_gen = entry.used
            self.prob_bytes_ += UInt64(entry.cost)

    def _push_prob_ring(mut self, key: UInt64, used: UInt32):
        if self.prob_ring_overflow_:
            return
        if not self.prob_ring:
            self.prob_ring = Optional[ProbRing](ProbRing())
        if not self.prob_ring.value().push(key, used):
            self.mark_prob_ring_overflow()

    def used_gen_bytes_at(self, generation: UInt32) -> UInt64:
        return self.used_gen_bytes if self.used_gen == generation else 0
