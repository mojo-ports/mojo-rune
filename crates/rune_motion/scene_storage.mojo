# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/storage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hot and cold track storage: the cold-track key, the dense `HotTrackSlab`, and the node track helpers.

Deviations:
- `Option<TrackId>` is `Optional[TrackRef]`. `TrackRef` is `(index, generation)` as plain UInt32s.
- `HotTrackSlab` keeps its `[Option<TrackId>; 4]` entries flattened in one list, `cells[4 * slot + h]`.
  The Rust `Vec` capacity is observable through `estimated_bytes`, so the slab tracks it in
  `slots_cap` and `free_cap` with the same growth rule as `scene_storage_slab.mojo`.
- Upstream's `Scene` owns `nodes`, `hot_tracks` and `cold_tracks`. Here the node fields the helpers
  touch (`hot_slot`, `track_mask`, `alive`) are parallel lists, and the cold map is a `Dict`, so the
  file does not import `Scene`. The helpers take those lists as arguments.
- The `FxMap` of upstream is a `Dict[UInt64, TrackRef]`. Only lookups, inserts and removes happen on it,
  so the iteration order does not change any value.
- Not in this file yet: `LastPose`, `PresentedExtra`, `PrevPaintPose`, `same_paint_pose_compact`,
  `same_paint_pose_plain`, `store_last_pose*`, `presented_slot`, `snapshot_anchor_before_change`. They
  need `Presented` and the `Scene` accessors, so they wait for the storage wiring (N4).
"""
from std.collections import Dict

comptime HOT_TRACK_COUNT = 4
comptime HOT_TRACK_MASK: UInt16 = 0x0407  # bits 0 (OPACITY), 1 (FRAME), 2 (OFFSET), 10 (PRESENCE)
comptime ALL_BUILTIN_MASK: UInt16 = 0x0FFF  # B = 12
comptime COLD_TRACK_MASK: UInt16 = 0x0BF8  # ALL_BUILTIN_MASK & ~HOT_TRACK_MASK
comptime NO_SLOT: UInt32 = 0xFFFFFFFF
comptime HOT_SLOT_BYTES = 32  # [Option<TrackId>; 4] at 8 bytes each
comptime FREE_SLOT_BYTES = 4
comptime MIN_NON_ZERO_CAP = 4


@fieldwise_init
struct TrackRef(Copyable, ImplicitlyCopyable, Equatable):
    """A track handle. Upstream `TrackId` is `{ index: u32, generation: NonZeroU32 }`."""
    var index: UInt32
    var generation: UInt32

    def __eq__(self, other: Self) -> Bool:
        return self.index == other.index and self.generation == other.generation


def hot_track_index(p: Int) -> Int:
    """Index into a hot slot's four cells, or -1 when `p` is not a hot built-in."""
    if p == 0:
        return 0
    if p == 1:
        return 1
    if p == 2:
        return 2
    if p == 10:
        return 3
    return -1


def cold_track_key(slot: UInt32, p: Int) -> UInt64:
    return (UInt64(slot) << 4) | UInt64(p)


def split_cold_track_key(key: UInt64) -> Tuple[UInt32, Int]:
    return (UInt32(key >> 4), Int(key & 0xF))


def _grown_cap(cap: Int, needed: Int) -> Int:
    """Rust `Vec` growth when a push finds `len == cap`."""
    var c = cap * 2
    if c < needed:
        c = needed
    if c < MIN_NON_ZERO_CAP:
        c = MIN_NON_ZERO_CAP
    return c


struct HotTrackSlab(Movable):
    """Dense recycled slab of four `Optional[TrackRef]` cells per node with a hot track."""
    var cells: List[Optional[TrackRef]]
    var free: List[UInt32]
    var slots_cap: Int
    var free_cap: Int

    def __init__(out self):
        self.cells = List[Optional[TrackRef]]()
        self.free = List[UInt32]()
        self.slots_cap = 0
        self.free_cap = 0

    def slot_count(self) -> Int:
        return len(self.cells) // HOT_TRACK_COUNT

    def get(self, slot: UInt32, h: Int) -> Optional[TrackRef]:
        return self.cells[Int(slot) * HOT_TRACK_COUNT + h]

    def set_cell(mut self, slot: UInt32, h: Int, id: TrackRef):
        self.cells[Int(slot) * HOT_TRACK_COUNT + h] = Optional[TrackRef](id)

    def clear_cell(mut self, slot: UInt32, h: Int):
        self.cells[Int(slot) * HOT_TRACK_COUNT + h] = Optional[TrackRef]()

    def _reset_slot(mut self, idx: UInt32):
        for h in range(HOT_TRACK_COUNT):
            self.cells[Int(idx) * HOT_TRACK_COUNT + h] = Optional[TrackRef]()

    def alloc(mut self) -> UInt32:
        if len(self.free) > 0:
            var idx = self.free.pop()
            self._reset_slot(idx)
            return idx
        var idx = UInt32(self.slot_count())
        if self.slot_count() == self.slots_cap:
            self.slots_cap = _grown_cap(self.slots_cap, self.slot_count() + 1)
        for _ in range(HOT_TRACK_COUNT):
            self.cells.append(Optional[TrackRef]())
        return idx

    def free_slot(mut self, idx: UInt32):
        debug_assert(Int(idx) < self.slot_count(), "HotTrackSlab.free out-of-bounds idx")
        debug_assert(len(self.free) < self.slot_count(), "HotTrackSlab.free exceeds allocated slots")
        self._reset_slot(idx)
        if len(self.free) == self.free_cap:
            self.free_cap = _grown_cap(self.free_cap, len(self.free) + 1)
        self.free.append(idx)

    def live_len(self) -> Int:
        var n = self.slot_count() - len(self.free)
        return n if n > 0 else 0

    def compact(mut self, mut hot_slot: List[UInt32], alive: List[Bool]):
        var live = self.live_len()
        if live == 0:
            if self.slots_cap > 0:
                self.cells = List[Optional[TrackRef]]()
                self.slots_cap = 0
            if self.free_cap > 0:
                self.free = List[UInt32]()
                self.free_cap = 0
            return
        var floor = max(live * 2, 16)
        var sparse = self.slots_cap > floor or self.free_cap > 16 or (
            len(self.free) > 0 and self.slot_count() > floor
        )
        if not sparse:
            return
        var next = List[Optional[TrackRef]]()
        for i in range(len(alive)):
            if not alive[i] or hot_slot[i] == NO_SLOT:
                continue
            var old = Int(hot_slot[i]) * HOT_TRACK_COUNT
            var new_idx = UInt32(len(next) // HOT_TRACK_COUNT)
            for h in range(HOT_TRACK_COUNT):
                next.append(self.cells[old + h])
            hot_slot[i] = new_idx
        self.cells = next^
        self.slots_cap = live
        self.free = List[UInt32]()
        self.free_cap = 0

    def estimated_bytes(self) -> Int:
        return self.slots_cap * HOT_SLOT_BYTES + self.free_cap * FREE_SLOT_BYTES


def node_track_parts(
    hot_slot: List[UInt32],
    track_mask: List[UInt16],
    hot: HotTrackSlab,
    cold: Dict[UInt64, TrackRef],
    i: Int,
    p: Int,
) -> Optional[TrackRef]:
    var h = hot_track_index(p)
    if h >= 0:
        var slot = hot_slot[i]
        if slot == NO_SLOT:
            return Optional[TrackRef]()
        return hot.get(slot, h)
    if p < 12 and (track_mask[i] & (UInt16(1) << UInt16(p))) != 0:
        return cold.get(cold_track_key(UInt32(i), p))
    return Optional[TrackRef]()


def set_node_track_parts(
    mut hot_slot: List[UInt32],
    mut track_mask: List[UInt16],
    mut hot: HotTrackSlab,
    mut cold: Dict[UInt64, TrackRef],
    i: Int,
    p: Int,
    id: TrackRef,
):
    var h = hot_track_index(p)
    if h >= 0:
        if hot_slot[i] == NO_SLOT:
            hot_slot[i] = hot.alloc()
        hot.set_cell(hot_slot[i], h, id)
        track_mask[i] = track_mask[i] | (UInt16(1) << UInt16(p))
    elif p < 12:
        track_mask[i] = track_mask[i] | (UInt16(1) << UInt16(p))
        cold[cold_track_key(UInt32(i), p)] = id


def clear_node_track(
    mut hot_slot: List[UInt32],
    mut track_mask: List[UInt16],
    mut hot: HotTrackSlab,
    mut cold: Dict[UInt64, TrackRef],
    i: Int,
    p: Int,
):
    var h = hot_track_index(p)
    if h >= 0:
        var slot = hot_slot[i]
        if slot != NO_SLOT:
            hot.clear_cell(slot, h)
            track_mask[i] = track_mask[i] & ~(UInt16(1) << UInt16(p))
            if (track_mask[i] & HOT_TRACK_MASK) == 0:
                hot.free_slot(slot)
                hot_slot[i] = NO_SLOT
    elif p < 12 and (track_mask[i] & (UInt16(1) << UInt16(p))) != 0:
        track_mask[i] = track_mask[i] & ~(UInt16(1) << UInt16(p))
        _ = cold.pop(cold_track_key(UInt32(i), p), TrackRef(0, 0))


def clear_all_node_tracks(
    mut hot_slot: List[UInt32],
    mut track_mask: List[UInt16],
    mut hot: HotTrackSlab,
    mut cold: Dict[UInt64, TrackRef],
    i: Int,
):
    var cold_bits = track_mask[i] & COLD_TRACK_MASK
    for k in range(12):
        if (cold_bits & (UInt16(1) << UInt16(k))) != 0:
            _ = cold.pop(cold_track_key(UInt32(i), k), TrackRef(0, 0))
    var slot = hot_slot[i]
    if slot != NO_SLOT:
        hot.free_slot(slot)
        hot_slot[i] = NO_SLOT
    track_mask[i] = 0
