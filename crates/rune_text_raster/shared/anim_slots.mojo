# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/slot.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Slot keys and records for the animated icon atlas cache.

The Rust maps own non-Copyable plans and slots. Mojo `Dict` cannot iterate non-Copyable values, so
`PlanTable` and `SlotTable` keep movable values in lists and use a `Dict` of integer indexes.
Capacity shrinking is omitted under the layout rule; entries and output behavior are preserved.
"""

from std.hash import Hasher
from std.math import floor
from std.memory import bitcast
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_paint.atlas import ATLAS_SIZE
from rune_text_raster.atlas.mod import AtlasGlyph
from rune_text_raster.outline.mod import Outline
from rune_text_raster.shared.atlas_quad import GlyphQuad
from rune_text_raster.shared.anim_parse_types import CompiledAnim
from rune_text_raster.shared.anim_types import AnimState
from rune_text_types.tt_icon import Facing
from rune_text_types.tt_icon_data import IconCacheKey


@fieldwise_init
struct PlanEntry(Movable):
    var plan: CompiledAnim
    var last_use: UInt64


@fieldwise_init
struct SlotKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var icon_key: IconCacheKey
    var px_packed: UInt32
    var stroke_scale: UInt16
    var rate_bits: UInt32
    var scope: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.icon_key == other.icon_key
            and self.px_packed == other.px_packed
            and self.stroke_scale == other.stroke_scale
            and self.rate_bits == other.rate_bits
            and self.scope == other.scope
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        self.icon_key.__hash__(hasher)
        self.px_packed.__hash__(hasher)
        self.stroke_scale.__hash__(hasher)
        self.rate_bits.__hash__(hasher)
        self.scope.__hash__(hasher)


@fieldwise_init
struct ProbedFrame(Movable):
    var t: Float64
    var sample_t: Float64
    var hold_end: Bool
    var raw_state: AnimState
    var cov: List[UInt8]


@fieldwise_init
struct ProbedMeta(Copyable, ImplicitlyCopyable):
    var t: Float64
    var sample_t: Float64
    var hold_end: Bool
    var raw_state: AnimState


@fieldwise_init
struct EvalResult(Movable):
    var state: AnimState
    var probed: Optional[ProbedMeta]
    var changes_every_tick: Bool


@fieldwise_init
struct SlotPair(Copyable, ImplicitlyCopyable):
    """The two fixed atlas glyph slots in one animated entry."""
    var first: Optional[Tuple[AtlasGlyph, UInt64]]
    var second: Optional[Tuple[AtlasGlyph, UInt64]]


@fieldwise_init
struct SlotEntry(Movable):
    var slots: SlotPair
    var cur: UInt8
    var last_write_gen: UInt64
    var last_cov: List[UInt8]
    var last_t: Float64
    var last_sample_t: Float64
    var last_hold_end: Bool
    var last_playback: AnimPlayback
    var last_state: AnimState
    var next: Optional[ProbedFrame]
    var changes_every_tick: Bool
    var last_use: UInt64
    var used: Bool

    def decoded_bytes(self) -> Int:
        var total = len(self.last_cov)
        if self.next:
            total += len(self.next.value().cov)
        return total

    def pending_upload(self, upload_gen: UInt64) -> Bool:
        return upload_gen > 0 and self.last_write_gen == upload_gen

    def matches_next(
        self,
        t: Float64,
        sample_t: Float64,
        hold_end: Bool,
        playback: AnimPlayback,
        needed: Int,
    ) -> Bool:
        if self.last_playback != playback or not self.next:
            return False
        ref n = self.next.value()
        return (
            abs(n.t - t) <= 1e-9
            and abs(n.sample_t - sample_t) <= 1e-9
            and n.hold_end == hold_end
            and len(n.cov) == needed
        )

    def can_reuse(
        self, t: Float64, sample_t: Float64, playback: AnimPlayback, hold_end: Bool
    ) -> Bool:
        if self.last_playback != playback or self.last_hold_end != hold_end:
            return False
        var same_ts = abs(self.last_sample_t - sample_t) <= 1e-9 and abs(self.last_t - t) <= 1e-9
        var still_waiting = False
        if t >= self.last_t:
            match self.last_state:
                case AnimState.Finished():
                    still_waiting = playback.is_auto() or abs(self.last_sample_t - sample_t) <= 1e-9
                case AnimState.WaitingUntil(wake):
                    still_waiting = t + 1e-6 < wake
                case AnimState.Moving():
                    still_waiting = False
        return same_ts or still_waiting


struct PlanTable(Movable):
    """Move-aware map for non-Copyable compiled animation plans."""
    var keys: List[IconCacheKey]
    var entries: List[PlanEntry]
    var index: Dict[IconCacheKey, Int]

    def __init__(out self):
        self.keys = List[IconCacheKey]()
        self.entries = List[PlanEntry]()
        self.index = Dict[IconCacheKey, Int]()

    def len(self) -> Int:
        return len(self.keys)

    def contains(self, key: IconCacheKey) -> Bool:
        return key in self.index

    def key_list(self) -> List[IconCacheKey]:
        return self.keys.copy()

    def last_use(self, key: IconCacheKey) raises -> UInt64:
        if key not in self.index:
            return UInt64(0)
        return self.entries[self.index[key]].last_use

    def estimated_bytes(self, key: IconCacheKey) raises -> Int:
        if key not in self.index:
            return 0
        return self.entries[self.index[key]].plan.estimated_bytes()

    def insert(mut self, key: IconCacheKey, var entry: PlanEntry) raises:
        if key in self.index:
            self.entries[self.index[key]] = entry^
        else:
            self.keys.append(key)
            self.entries.append(entry^)
            self.index[key] = len(self.keys) - 1

    def remove(mut self, key: IconCacheKey) raises -> Optional[PlanEntry]:
        if key not in self.index:
            return None
        var idx = self.index[key]
        var removed = self.entries.pop(idx)
        _ = self.keys.pop(idx)
        _ = self.index.pop(key, -1)
        for i in range(idx, len(self.keys)):
            self.index[self.keys[i]] = i
        return Optional[PlanEntry](removed^)


struct SlotTable(Movable):
    """Move-aware map for animated atlas slots, whose entries own coverage buffers."""
    var keys: List[SlotKey]
    var entries: List[SlotEntry]
    var index: Dict[SlotKey, Int]

    def __init__(out self):
        self.keys = List[SlotKey]()
        self.entries = List[SlotEntry]()
        self.index = Dict[SlotKey, Int]()

    def len(self) -> Int:
        return len(self.keys)

    def key_list(self) -> List[SlotKey]:
        return self.keys.copy()

    def is_used(self, key: SlotKey) raises -> Bool:
        if key not in self.index:
            return False
        return self.entries[self.index[key]].used

    def decoded_bytes(self, key: SlotKey) raises -> Int:
        if key not in self.index:
            return 0
        return self.entries[self.index[key]].decoded_bytes()

    def clear_next(mut self, key: SlotKey) raises:
        if key in self.index:
            self.entries[self.index[key]].next = None

    def insert(mut self, key: SlotKey, var entry: SlotEntry) raises:
        if key in self.index:
            self.entries[self.index[key]] = entry^
        else:
            self.keys.append(key)
            self.entries.append(entry^)
            self.index[key] = len(self.keys) - 1

    def remove(mut self, key: SlotKey) raises -> Optional[SlotEntry]:
        if key not in self.index:
            return None
        var idx = self.index[key]
        var removed = self.entries.pop(idx)
        _ = self.keys.pop(idx)
        _ = self.index.pop(key, -1)
        for i in range(idx, len(self.keys)):
            self.index[self.keys[i]] = i
        return Optional[SlotEntry](removed^)


def slot_key(
    icon_key: IconCacheKey,
    px: UInt32,
    size: Float32,
    facing: Facing,
    stroke_scale: UInt16,
    rate: AnimRate,
    is_indefinite: Bool,
    playback: AnimPlayback,
    scope_id: UInt64,
) -> SlotKey:
    var delta = (Float32(px) - size) * 64.0
    var short: UInt32 = 0
    if delta >= 63.0:
        short = 63
    elif delta > 0.0:
        short = UInt32(floor(delta + 0.5))
    var px_packed = px | (short << 24)
    if facing == Facing.Mirrored:
        px_packed |= UInt32(1) << 31
    var scope = UInt64(0) if playback.is_auto() and is_indefinite else scope_id
    return SlotKey(
        icon_key,
        px_packed,
        stroke_scale,
        bitcast[DType.uint32](rate.fps()),
        scope,
    )


def _dynamic(key: IconCacheKey) -> Bool:
    match key:
        case IconCacheKey.Dynamic(_):
            return True
        case IconCacheKey.Static(_):
            return False


def _drop_slots_for(
    key: IconCacheKey,
    mut slots: SlotTable,
    mut cov_bytes: Int,
) raises:
    var remove = List[SlotKey]()
    for slot_key_to_check in slots.key_list():
        if slot_key_to_check.icon_key == key:
            cov_bytes = max(0, cov_bytes - slots.decoded_bytes(slot_key_to_check))
            remove.append(slot_key_to_check)
    for slot_key_to_remove in remove:
        _ = slots.remove(slot_key_to_remove)


def evict_dynamic_entry(
    id: UInt64,
    mut plans: PlanTable,
    mut plan_bytes: Int,
    mut slots: SlotTable,
    mut cov_bytes: Int,
) raises -> Bool:
    var key = IconCacheKey.Dynamic(id)
    var changed = False
    var plan = plans.remove(key)
    if plan:
        plan_bytes = max(0, plan_bytes - plan.value().plan.estimated_bytes())
        changed = True
    var before = slots.len()
    _drop_slots_for(key, slots, cov_bytes)
    return changed or slots.len() != before


def evict_dynamic_plans_for(
    mut plans: PlanTable,
    mut plan_bytes: Int,
    mut slots: SlotTable,
    mut cov_bytes: Int,
    exclude: IconCacheKey,
    adding_entry: Bool,
    old_bytes: Int,
    new_bytes: Int,
    max_plans: Int,
    plan_budget: Int,
) raises:
    var extra = 1 if adding_entry else 0
    var old_clamped = min(plan_bytes, old_bytes)
    while plans.len() + extra > max_plans or plan_bytes - old_clamped + new_bytes > plan_budget:
        var victim = Optional[IconCacheKey]()
        var oldest = UInt64.max
        for key in plans.key_list():
            if not _dynamic(key) or key == exclude:
                continue
            var used = False
            for slot_key_to_check in slots.key_list():
                if slot_key_to_check.icon_key == key and slots.is_used(slot_key_to_check):
                    used = True
                    break
            if not used and plans.last_use(key) < oldest:
                victim = Optional[IconCacheKey](key)
                oldest = plans.last_use(key)
        if not victim:
            break
        var key = victim.value()
        var plan = plans.remove(key)
        if plan:
            plan_bytes = max(0, plan_bytes - plan.value().plan.estimated_bytes())
        _drop_slots_for(key, slots, cov_bytes)
        old_clamped = min(plan_bytes, old_bytes)


def trim_slots(mut slots: SlotTable, keep_held: Bool) raises -> Int:
    var remove = List[SlotKey]()
    for key in slots.key_list():
        if not slots.is_used(key):
            remove.append(key)
    for key in remove:
        _ = slots.remove(key)
    var cov_bytes = 0
    for key in slots.key_list():
        if not keep_held:
            slots.clear_next(key)
        cov_bytes += slots.decoded_bytes(key)
    return cov_bytes


def make_quad(a: AtlasGlyph, origin: SIMD[DType.float32, 2], px: UInt32) -> GlyphQuad:
    var rect = SIMD[DType.float32, 4](origin[0], origin[1], Float32(px), Float32(px))
    var uv = SIMD[DType.float32, 2](
        Float32(UInt32(a.x) + 1),
        Float32(UInt32(a.page) * ATLAS_SIZE + UInt32(a.y) + 1),
    )
    return GlyphQuad(rect, uv, 0, 0, 0, Optional[Outline](), False)
