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
- `LastPose` keeps the 28-byte fields, `from_presented` and the accessors that the pose comparisons
  read. `same_paint_pose_compact` and `same_paint_pose_plain` take the rest pose as `RestPose`, a copy
  of `scene.mojo`'s `Rest` fields, so this file does not import `scene.mojo` (that would be a cycle
  once N4 wires it in).
- Not in this file yet: `LastPose.NONE`, `from_presented_resting`, the intent-bit accessors,
  `presented_slot`, `capture_prev_paint_pose`, `store_last_pose*` and `snapshot_anchor_before_change`.
  They read `Scene` nodes, so they wait for the storage wiring (N4).
"""
from std.collections import Dict
from rune_motion.scene_types import Presented, Phase, Mask
from rune_motion.value import Color, Corners, Rect, Vec2
from rune_motion.snap import snap_rect
from rune_motion.trace import flags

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


# Last presented pose. Upstream packs it into 28 bytes: `bits` holds the phase tag, the in-flow flag and
# the has-extra flag, and `cascaded_intent` holds the cascaded intent bits.
comptime LAST_PHASE_MASK: UInt8 = 0b11
comptime LAST_PHASE_NONE: UInt8 = 0
comptime LAST_PHASE_PRESENT: UInt8 = 1
comptime LAST_PHASE_ENTERING: UInt8 = 2
comptime LAST_PHASE_EXITING: UInt8 = 3
comptime LAST_IN_FLOW: UInt8 = 1 << 2
comptime LAST_HAS_EXTRA: UInt8 = 1 << 3
comptime ANIM_MASK: UInt32 = flags.ANIMATED | flags.ANCESTOR_ANIMATED


@fieldwise_init
struct LastPose(Copyable, ImplicitlyCopyable):
    var opacity: Float32
    var scale: Float32
    var rotate: Float32
    var blur: Float32
    var draw: Float32
    var flags: UInt32
    var bits: UInt8
    var cascaded_intent: UInt8

    def phase_tag(self) -> UInt8:
        return self.bits & LAST_PHASE_MASK

    def in_flow(self) -> Bool:
        return (self.bits & LAST_IN_FLOW) != 0

    def has_extra(self) -> Bool:
        return (self.bits & LAST_HAS_EXTRA) != 0

    @staticmethod
    def from_presented(p: Presented, has_extra: Bool, cascaded_intent: UInt8) -> LastPose:
        var bits = LAST_PHASE_PRESENT
        if p.phase.is_entering():
            bits = LAST_PHASE_ENTERING
        elif p.phase.is_exiting():
            bits = LAST_PHASE_EXITING
        if p.in_flow:
            bits = bits | LAST_IN_FLOW
        if has_extra:
            bits = bits | LAST_HAS_EXTRA
        return LastPose(
            p.opacity, p.transform.scale.x, p.transform.rotate, p.blur, p.draw, p.flags, bits, cascaded_intent,
        )


@fieldwise_init
struct PresentedExtra(Copyable, ImplicitlyCopyable):
    """Sparse side entry: the last presented radius, fill, mask, anchor and exiting generation."""
    var radius: Corners
    var fill: Color
    var mask: Mask
    var anchor: Vec2
    var exiting_gen: UInt32


@fieldwise_init
struct RestPose(Copyable, ImplicitlyCopyable):
    """Same fields as `scene.mojo`'s `Rest`; N4 converts one to the other."""
    var origin_x: Float64
    var origin_y: Float64
    var rest_x: Float64
    var rest_y: Float64
    var w: Float32
    var h: Float32
    var moving: Bool


@fieldwise_init
struct PrevPaintPose(Copyable):
    """Compact previous paint pose, captured before a compute so unchanged descendants are detected."""
    var last: LastPose
    var extra: Optional[PresentedExtra]
    var world: Rect
    var origin: Vec2
    var rest: RestPose
    var scale: Float32


def _bits32(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _bits64(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def rect_bits_eq(a: Rect, b: Rect) -> Bool:
    return _bits32(a.x) == _bits32(b.x) and _bits32(a.y) == _bits32(b.y) and _bits32(a.w) == _bits32(b.w) and _bits32(a.h) == _bits32(b.h)


def vec2_bits_eq(a: Vec2, b: Vec2) -> Bool:
    return _bits32(a.x) == _bits32(b.x) and _bits32(a.y) == _bits32(b.y)


def arr4_bits_eq(a: SIMD[DType.float32, 4], b: SIMD[DType.float32, 4]) -> Bool:
    for k in range(4):
        if _bits32(a[k]) != _bits32(b[k]):
            return False
    return True


def color_bits_eq(a: Color, b: Color) -> Bool:
    return _bits32(a.r) == _bits32(b.r) and _bits32(a.g) == _bits32(b.g) and _bits32(a.b) == _bits32(b.b) and _bits32(a.a) == _bits32(b.a)


def mask_is_zero_bits(m: Mask) -> Bool:
    for k in range(4):
        if _bits32(m.inset.v[k]) != 0 or _bits32(m.feather.v[k]) != 0:
            return False
    return True


def same_paint_pose_compact(
    prev: PrevPaintPose,
    cur: Presented,
    cw: Rect,
    co: Vec2,
    cr: RestPose,
    cur_scale: Float32,
    base_radius: Corners,
    base_fill: Color,
    node_anchor: Vec2,
    exiting_gen_fallback: UInt32,
    cur_matches_base: Bool,
) -> Bool:
    """Bit-exact check that a node's paint-visible pose equals its previous presented pose
    (upstream `same_paint_pose_compact`). `base_radius` and `base_fill` are the node's base visuals."""
    var pl = prev.last
    var pr = prev.rest
    if not (
        rect_bits_eq(prev.world, cw)
        and vec2_bits_eq(prev.origin, co)
        and _bits64(pr.origin_x) == _bits64(cr.origin_x)
        and _bits64(pr.origin_y) == _bits64(cr.origin_y)
        and pr.moving == cr.moving
        and (
            not cr.moving
            or (
                _bits32(pr.w) == _bits32(cr.w)
                and _bits32(pr.h) == _bits32(cr.h)
                and _bits64(pr.rest_x) == _bits64(cr.rest_x)
                and _bits64(pr.rest_y) == _bits64(cr.rest_y)
                and ((pl.flags & ANIM_MASK) != 0) == ((cur.flags & ANIM_MASK) != 0)
            )
        )
        and _bits32(pl.opacity) == _bits32(cur.opacity)
        and _bits32(cur.transform.translate.x) == 0
        and _bits32(cur.transform.translate.y) == 0
        and _bits32(pl.scale) == _bits32(cur.transform.scale.x)
        and _bits32(pl.scale) == _bits32(cur.transform.scale.y)
        and _bits32(pl.rotate) == _bits32(cur.transform.rotate)
        and _bits32(pl.blur) == _bits32(cur.blur)
        and pl.in_flow() == cur.in_flow
        and _bits32(pl.draw) == _bits32(cur.draw)
    ):
        return False
    var phase_eq = False
    var tag = pl.phase_tag()
    if tag == LAST_PHASE_PRESENT:
        phase_eq = cur.phase.is_present()
    elif tag == LAST_PHASE_ENTERING:
        phase_eq = cur.phase.is_entering()
    elif tag == LAST_PHASE_EXITING and cur.phase.is_exiting():
        var gen = exiting_gen_fallback
        if prev.extra:
            gen = prev.extra.value().exiting_gen
        phase_eq = cur.phase.generation() == gen
    if not phase_eq:
        return False
    if cur_scale != prev.scale and not rect_bits_eq(
        snap_rect(Rect(prev.origin.x, prev.origin.y, prev.world.w, prev.world.h), prev.scale), cur.rect
    ):
        return False
    if prev.extra:
        var e = prev.extra.value()
        return (
            vec2_bits_eq(e.anchor, cur.anchor)
            and arr4_bits_eq(e.radius.v, cur.radius.v)
            and color_bits_eq(e.fill, cur.fill)
            and arr4_bits_eq(e.mask.inset.v, cur.mask.inset.v)
            and arr4_bits_eq(e.mask.feather.v, cur.mask.feather.v)
        )
    if cur_matches_base:
        return True
    var base_anchor = Vec2(prev.origin.x + node_anchor.x * prev.world.w, prev.origin.y + node_anchor.y * prev.world.h)
    return (
        vec2_bits_eq(base_anchor, cur.anchor)
        and arr4_bits_eq(base_radius.v, cur.radius.v)
        and color_bits_eq(base_fill, cur.fill)
        and mask_is_zero_bits(cur.mask)
    )


def same_paint_pose_plain(
    prev: PrevPaintPose,
    cw: Rect,
    co: Vec2,
    cr: RestPose,
    opacity: Float32,
    fl: UInt32,
) -> Bool:
    """Specialization of `same_paint_pose_compact` for a plain active node. Only valid when
    `prev.extra` is None and the scale is unchanged."""
    var pl = prev.last
    var pr = prev.rest
    return (
        rect_bits_eq(prev.world, cw)
        and vec2_bits_eq(prev.origin, co)
        and _bits64(pr.origin_x) == _bits64(cr.origin_x)
        and _bits64(pr.origin_y) == _bits64(cr.origin_y)
        and pr.moving == cr.moving
        and (
            not cr.moving
            or (
                _bits32(pr.w) == _bits32(cr.w)
                and _bits32(pr.h) == _bits32(cr.h)
                and _bits64(pr.rest_x) == _bits64(cr.rest_x)
                and _bits64(pr.rest_y) == _bits64(cr.rest_y)
                and ((pl.flags & ANIM_MASK) != 0) == ((fl & ANIM_MASK) != 0)
            )
        )
        and _bits32(pl.opacity) == _bits32(opacity)
        and _bits32(pl.scale) == _bits32(1.0)
        and _bits32(pl.rotate) == 0
        and _bits32(pl.blur) == 0
        and pl.in_flow()
        and _bits32(pl.draw) == _bits32(1.0)
        and pl.phase_tag() == LAST_PHASE_PRESENT
    )
