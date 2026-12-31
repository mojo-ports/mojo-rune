# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cache/fast.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-threaded fast cache indexes for already-mixed 64-bit layout keys.

Mojo's `Dict` owns its hasher and does not expose bucket capacity. The key APIs and cache
invalidation behavior are retained; physical bucket sizing and weak `Rc` handles are represented
with owned dictionaries and caller-provided stable handle tokens.
"""
from std.collections import Dict, List, Optional

from rune_text.shared_types_47_1 import PlainHitL0


comptime L1_SLOTS: Int = 64
comptime L1_MASK: Int = L1_SLOTS - 1


def _generation_delta(newer: UInt32, older: UInt32) -> UInt32:
    if newer >= older:
        return newer - older
    return UInt32(UInt64(newer) + UInt64(0x100000000) - UInt64(older))


@fieldwise_init
struct NoHash64Hasher(Copyable, ImplicitlyCopyable):
    """Identity hashing for 64-bit keys that already passed through the layout key mixer.
    """

    var value: UInt64

    def finish(self) -> UInt64:
        return self.value

    def write_u64(mut self, value: UInt64):
        self.value = value


@fieldwise_init
struct NoHash64(Copyable, ImplicitlyCopyable):
    def build_hasher(self) -> NoHash64Hasher:
        return NoHash64Hasher(0)


comptime KeyMap[V: Copyable & Deinitable] = Dict[UInt64, V]


@fieldwise_init
struct L1Slot(Copyable, ImplicitlyCopyable):
    var key: UInt64
    var used_gen: UInt32
    var epoch: UInt32
    var handle: UInt64
    var valid: Bool


struct L1Cache(Movable):
    """64-slot direct-mapped hit table. `handle` is a stable owner token; the owner retains the value.
    """

    var epoch: UInt32
    var slots: List[L1Slot]

    def __init__(out self):
        self.epoch = 1
        self.slots = List[L1Slot]()
        for _ in range(L1_SLOTS):
            self.slots.append(L1Slot(0, 0, 0, 0, False))

    def len(self) -> Int:
        return L1_SLOTS

    def get(self, key: UInt64, generation: UInt32) -> Optional[UInt64]:
        var slot = self.slots[Int(key & UInt64(L1_MASK))]
        if (
            slot.valid
            and slot.key == key
            and slot.used_gen == generation
            and slot.epoch == self.epoch
        ):
            return Optional[UInt64](slot.handle)
        return None

    def put(mut self, key: UInt64, generation: UInt32, handle: UInt64):
        var index = Int(key & UInt64(L1_MASK))
        self.slots[index] = L1Slot(key, generation, self.epoch, handle, True)

    def evict_slot(mut self, key: UInt64):
        var index = Int(key & UInt64(L1_MASK))
        var slot = self.slots[index]
        if slot.valid and slot.key == key and slot.epoch == self.epoch:
            slot.epoch = 0
            slot.handle = 0
            slot.valid = False
            self.slots[index] = slot

    def invalidate_all(mut self):
        for i in range(L1_SLOTS):
            var slot = self.slots[i]
            slot.epoch = 0
            slot.handle = 0
            slot.valid = False
            self.slots[i] = slot
        self.epoch += 1
        if self.epoch == 0:
            self.epoch = 1


union KeptTouchState(Copyable, ImplicitlyCopyable):
    case Untouched()
    case Fresh(UInt32)
    case Deferred(UInt32, UInt32)


struct ShapeIndex(Movable):
    """`shape_key -> layout_key` index with removal debt and deferred-touch bookkeeping.
    """

    var map: Dict[UInt64, UInt64]
    var evict_debt_: Int
    var untracked: Bool
    var kept_touch: KeptTouchState

    def __init__(out self):
        self.map = Dict[UInt64, UInt64]()
        self.evict_debt_ = 0
        self.untracked = False
        self.kept_touch = KeptTouchState.Untouched()

    def len(self) -> Int:
        return len(self.map)

    def get(self, shape: UInt64) -> Optional[UInt64]:
        return self.map.get(shape)

    def insert(mut self, shape: UInt64, layout: UInt64) -> Optional[UInt64]:
        var previous = self.map.get(shape)
        self.map[shape] = layout
        return previous

    def insert_if_absent(mut self, shape: UInt64, layout: UInt64):
        if shape not in self.map:
            self.map[shape] = layout

    def remove(mut self, shape: UInt64) raises -> Optional[UInt64]:
        if shape not in self.map:
            return None
        var previous = self.map.pop(shape)
        self.evict_debt_ += 1
        return previous

    def note_evicted(mut self, shape: UInt64, layout: UInt64) raises:
        var current = self.map.get(shape)
        if current and current.value() == layout:
            _ = self.map.pop(shape)
        self.evict_debt_ += 1

    def evict_debt(self) -> Int:
        return self.evict_debt_

    def mark_untracked(mut self):
        self.untracked = True

    def is_untracked(self) -> Bool:
        return self.untracked

    def is_exact(self, layout_count: Int) -> Bool:
        return not self.untracked and len(self.map) == layout_count

    def clear(mut self):
        self.map.clear()
        self.evict_debt_ = 0
        self.untracked = False
        self.kept_touch = KeptTouchState.Untouched()

    def try_defer_kept_touch(
        mut self, generation: UInt32, max_commits: UInt32
    ) -> Bool:
        match self.kept_touch:
            case KeptTouchState.Fresh(var last):
                if _generation_delta(generation, last) < max_commits:
                    self.kept_touch = KeptTouchState.Deferred(last, generation)
                    return True
            case KeptTouchState.Deferred(var last, _):
                if _generation_delta(generation, last) < max_commits:
                    self.kept_touch = KeptTouchState.Deferred(last, generation)
                    return True
            case _:
                pass
        return False

    def mark_kept_touch_fresh(mut self, generation: UInt32):
        self.kept_touch = KeptTouchState.Fresh(generation)

    def pending_kept_touch_gen(self) -> Optional[UInt32]:
        match self.kept_touch:
            case KeptTouchState.Deferred(_, var pending):
                return Optional[UInt32](pending)
            case _:
                return None

    def take_pending_kept_touch(mut self) -> Optional[Tuple[UInt32, UInt32]]:
        match self.kept_touch:
            case KeptTouchState.Deferred(var last, var pending):
                self.kept_touch = KeptTouchState.Fresh(pending)
                return Optional[Tuple[UInt32, UInt32]]((last, pending))
            case _:
                return None

    def reset_kept_touch(mut self):
        self.kept_touch = KeptTouchState.Untouched()
