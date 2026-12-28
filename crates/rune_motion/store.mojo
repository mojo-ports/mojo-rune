# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store.rs and store/*.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The animation store: every animated property of every node, in flat parallel arrays.

Struct-of-arrays like upstream: lane targets/values/velocities/layers live in parallel `List`s and a
track (one property of one node) is a contiguous run of lanes. Only active tracks are walked by
`tick`. Deviations: the NonZeroU32 generation is a `UInt32 >= 1`; `FxMap` is `Dict`; the typed API is
generic over `Animatable` with `Anim` (not `impl Into<Anim>`) arguments; `Release` is a union over
`Lanes` (build it with `release_spring[T]`, `release_decay`, `release_decay_clamped[T]`); memory
compaction (`compact*`, `shrink_transient`, `estimated_bytes`), the retarget audit and the
node-fingerprint helpers are not ported.
"""
from std.collections import Dict
from std.hash import Hasher
from std.math import isfinite, isnan, inf, nan, log
from std.os import abort
from std.sys import size_of
from rune_motion.curve import Anim, Blend, Curve, Decay, Velocity, layer_start, sanitize_rest_within
from rune_motion.easing import Easing
from rune_motion.layer import Eps, Kind, Layer, proportional_tween
from rune_motion.props import NodeId, Prop, PropClass, PropId, anim_eps_for, anim_reduce_for
from rune_motion.props import prop_RADIUS, prop_MASK, prop_PRESENCE_OPACITY
from rune_motion.spring import Spring
from rune_motion.value import Animatable, Lanes, MAX_LANES
from rune_motion.carry import Carry

comptime NONE = UInt32.max_finite
comptime TOUCH_LOG_CAP = 256
comptime MAX_ADDITIVE = 8

comptime META_ALIVE: UInt8 = 1
comptime META_SCENE_OWNED: UInt8 = 2
comptime META_REFLOW: UInt8 = 4


def is_default_spatial_touch(prop_id: PropId, cls: PropClass) -> Bool:
    var spatial = False
    match cls:
        case PropClass.Spatial | PropClass.Scale | PropClass.Gesture | PropClass.Presence | PropClass.Shape:
            spatial = True
        case _:
            pass
    return (
        spatial and prop_id != prop_RADIUS().id and prop_id != prop_MASK().id
        and prop_id != prop_PRESENCE_OPACITY().id
    )


@fieldwise_init
struct TrackId(Copyable, ImplicitlyCopyable, Equatable):
    """A generational handle to one track (generation starts at 1)."""
    var index: UInt32
    var generation: UInt32

    def __eq__(self, o: Self) -> Bool:
        return self.index == o.index and self.generation == o.generation

    def index_usize(self) -> Int:
        return Int(self.index)


def next_generation(g: UInt32) -> UInt32:
    var n = g + 1  # wraps u32::MAX -> 0
    return UInt32(1) if n == 0 else n


union MotionEvent(Copyable):
    """What happened during a tick."""
    case Settled(TrackId, NodeId, PropId)  # track, node, prop
    case Completed(UInt64, NodeId, PropId, Bool)  # token, node, prop, finished


union Release(Copyable):
    """How a released gesture continues (targets and bounds are encoded lanes)."""
    case Spring(Lanes, Spring)
    case Decay(Decay)
    case DecayClamped(Decay, Lanes, Lanes, Spring)  # decay, min, max, spring


def release_spring[T: Animatable](target: T, spring: Spring) -> Release:
    return Release.Spring(target.write_lanes(), spring)


def release_decay(decay: Decay) -> Release:
    return Release.Decay(decay)


def release_decay_clamped[T: Animatable](decay: Decay, lo: T, hi: T, spring: Spring) -> Release:
    return Release.DecayClamped(decay, lo.write_lanes(), hi.write_lanes(), spring)


@fieldwise_init
struct Extra(Copyable):
    var layer: Layer
    var next: UInt32


@fieldwise_init
struct Pending(Copyable):
    var at: Float64
    var target: Float32
    var velocity: Float32  # NaN: inherit
    var curve: Curve
    var blend: Blend
    var rest_within: Optional[Float32]
    var next: UInt32


@fieldwise_init
struct Meta(Copyable, ImplicitlyCopyable):
    var node: NodeId
    var prop: PropId
    var cls: PropClass
    var generation: UInt32
    var flags: UInt8
    var epoch: UInt32
    var token: UInt64
    var logical_at: Float64
    var node_next: UInt32

    @staticmethod
    def new(node: NodeId, prop: PropId, cls: PropClass, generation: UInt32, node_next: UInt32) -> Meta:
        return Meta(node, prop, cls, generation, META_ALIVE, 0, 0, -inf[DType.float64](), node_next)

    def is_alive(self) -> Bool:
        return (self.flags & META_ALIVE) != 0

    def is_scene_owned(self) -> Bool:
        return (self.flags & META_SCENE_OWNED) != 0


@fieldwise_init
struct SubClock(Copyable, ImplicitlyCopyable):
    var time: Float64
    var scale: Float32
    var nodes: UInt32


@fieldwise_init
struct IndexKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var node: UInt64
    var prop: UInt16

    def __eq__(self, o: Self) -> Bool:
        return self.node == o.node and self.prop == o.prop

    def __hash__[H: Hasher](self, mut hasher: H):
        self.node.__hash__(hasher)
        self.prop.__hash__(hasher)


enum Mode(Copyable, ImplicitlyCopyable):
    """What a track is doing at this frame's time."""
    case Moving
    case Due
    case Waiting
    case Settled
    case Frozen

    def holds(self) -> Bool:
        match self:
            case Mode.Waiting | Mode.Frozen:
                return True
            case _:
                return False


def _remap_track(remap: List[UInt32], old_len: Int, x: UInt32) -> UInt32:
    """Old track index to its compacted index; NONE for NONE, out of range or a dead slot."""
    if x == NONE or Int(x) >= old_len:
        return NONE
    return remap[Int(x)]


def _remap_handles(
    ids: List[TrackId], remap: List[UInt32], old_len: Int, old_meta: List[Meta], new_gen: UInt32
) -> List[TrackId]:
    """Track handles that still name a live track (index and generation match before compaction) moved to
    their new slot and the new generation; stale or dead handles are dropped."""
    var out = List[TrackId]()
    for k in range(len(ids)):
        var i = Int(ids[k].index)
        if i < old_len and old_meta[i].is_alive() and old_meta[i].generation == ids[k].generation:
            out.append(TrackId(remap[i], new_gen))
    return out^


def _decay_reaches(x: Float32, v: Float32, b: Float32, k: Float32, eps: Float32) -> Float64:
    """When a decay from `x` at `v` (rate `k`) reaches `b`, short of where it stops."""
    var settles = log(abs(Float64(v)) / (Float64(k) * Float64(eps))) / Float64(k)
    var arg = Float64(Float32(1.0) - (b - x) * k / v)
    var reaches = inf[DType.float64]()
    if arg > 0.0 and isfinite(arg):
        reaches = -log(arg) / Float64(k)
    var tau = min(reaches, settles)
    if isfinite(tau):
        return max(tau, 0.0)
    return 0.0


def _curve_is_spring(c: Curve, s: Spring) -> Bool:
    match c:
        case Curve.Spring(x):
            return x == s
        case _:
            return False


struct AnimationStore(Movable):
    """All animated properties, sampled together at one presentation time."""
    var _now: Float64
    var _pixel_scale: Float32
    var _reduced_motion: Bool

    var l_target: List[Float32]
    var l_origin: List[Float32]
    var l_value: List[Float32]
    var l_vel: List[Float32]
    var l_layer: List[Layer]
    var l_more: List[UInt32]
    var l_pending: List[UInt32]
    var l_curve: List[Curve]
    var lane_free: List[List[UInt32]]

    var t_lane0: List[UInt32]
    var t_n: List[UInt8]
    var t_settle_at: List[Float64]
    var t_next_due: List[Float64]
    var t_slot: List[UInt32]
    var t_meta: List[Meta]
    var t_clock: List[UInt32]
    var t_held: List[Bool]
    var track_free: List[UInt32]
    var min_generation: UInt32

    var clocks: List[SubClock]
    var clock_free: List[UInt32]
    var node_clock: Dict[UInt64, UInt32]

    var _active: List[UInt32]
    var _touched: List[TrackId]
    var set_touched: List[TrackId]
    var _touch_seq: UInt64
    var _any_touch_seq: UInt64
    var _track_remove_gen: UInt64
    var touch_node: List[NodeId]
    var touch_prop: List[PropId]
    var starts: List[TrackId]
    var ticked_starts: List[TrackId]

    var extra: List[Extra]
    var extra_free: UInt32
    var pending: List[Pending]
    var pending_free: UInt32

    var index: Dict[IndexKey, UInt32]
    var node_head: Dict[UInt64, UInt32]

    var events: Carry[MotionEvent]

    def __init__(out self):
        self._now = 0.0
        self._pixel_scale = 2.0
        self._reduced_motion = False
        self.l_target = List[Float32]()
        self.l_origin = List[Float32]()
        self.l_value = List[Float32]()
        self.l_vel = List[Float32]()
        self.l_layer = List[Layer]()
        self.l_more = List[UInt32]()
        self.l_pending = List[UInt32]()
        self.l_curve = List[Curve]()
        self.lane_free = List[List[UInt32]]()
        for _ in range(MAX_LANES + 1):
            self.lane_free.append(List[UInt32]())
        self.t_lane0 = List[UInt32]()
        self.t_n = List[UInt8]()
        self.t_settle_at = List[Float64]()
        self.t_next_due = List[Float64]()
        self.t_slot = List[UInt32]()
        self.t_meta = List[Meta]()
        self.t_clock = List[UInt32]()
        self.t_held = List[Bool]()
        self.track_free = List[UInt32]()
        self.min_generation = 1
        self.clocks = List[SubClock]()
        self.clock_free = List[UInt32]()
        self.node_clock = Dict[UInt64, UInt32]()
        self._active = List[UInt32]()
        self._touched = List[TrackId]()
        self.set_touched = List[TrackId]()
        self._touch_seq = 0
        self._any_touch_seq = 0
        self._track_remove_gen = 0
        self.touch_node = List[NodeId]()
        self.touch_prop = List[PropId]()
        self.starts = List[TrackId]()
        self.ticked_starts = List[TrackId]()
        self.extra = List[Extra]()
        self.extra_free = NONE
        self.pending = List[Pending]()
        self.pending_free = NONE
        self.index = Dict[IndexKey, UInt32]()
        self.node_head = Dict[UInt64, UInt32]()
        self.events = Carry[MotionEvent]()

    # --------------------------------------------------------------------------------------
    # Time and policy

    def now(self) -> Float64:
        return self._now

    def set_time(mut self, t: Float64):
        """Non-finite timestamps are ignored."""
        if not isfinite(t):
            return
        var dt = t - self._now
        self._now = t
        if len(self.node_clock) == 0:
            return
        for i in range(1, len(self.clocks)):
            if self.clocks[i].nodes > 0 and self.clocks[i].scale != 0.0:
                self.clocks[i].time += dt * Float64(self.clocks[i].scale)

    def tick_at(mut self, t: Float64):
        self.set_time(t)
        self.tick()

    def set_pixel_scale(mut self, scale: Float32):
        if (not isfinite(scale)) or scale <= 0.0:
            return
        self._pixel_scale = max(scale, Float32(1.0))

    def pixel_scale(self) -> Float32:
        return self._pixel_scale

    def set_reduced_motion(mut self, on: Bool):
        self._reduced_motion = on

    def reduced_motion(self) -> Bool:
        return self._reduced_motion

    def has_prop_bucket(self, prop: PropId) -> Bool:
        return len(self.index) > 0

    # --------------------------------------------------------------------------------------
    # The frame

    def record_touch(mut self, node: NodeId, prop_id: PropId, cls: PropClass):
        self._any_touch_seq += 1
        if not is_default_spatial_touch(prop_id, cls):
            return
        var idx = Int(self._touch_seq) & (TOUCH_LOG_CAP - 1)
        if len(self.touch_node) < TOUCH_LOG_CAP:
            self.touch_node.append(node)
            self.touch_prop.append(prop_id)
        else:
            self.touch_node[idx] = node
            self.touch_prop[idx] = prop_id
        self._touch_seq += 1

    def touch_seq(self) -> UInt64:
        return self._touch_seq

    def any_touch_seq(self) -> UInt64:
        return self._any_touch_seq

    def touches_since(self, since: UInt64) -> Optional[List[Tuple[NodeId, PropId]]]:
        """Every `(node, prop)` settled or `set` since `since`; `None` if more than the ring held."""
        var count = self._touch_seq - since
        var out = List[Tuple[NodeId, PropId]]()
        if count == 0:
            return Optional[List[Tuple[NodeId, PropId]]](out^)
        if count > UInt64(TOUCH_LOG_CAP):
            return Optional[List[Tuple[NodeId, PropId]]]()
        var cap = len(self.touch_node)
        var start = Int(since) & (TOUCH_LOG_CAP - 1)
        var n = Int(count)
        if n > cap or start >= cap:
            return Optional[List[Tuple[NodeId, PropId]]]()
        if start + n > cap and cap != TOUCH_LOG_CAP:
            return Optional[List[Tuple[NodeId, PropId]]]()
        for k in range(n):
            var i = (start + k) % TOUCH_LOG_CAP if cap == TOUCH_LOG_CAP else start + k
            out.append((self.touch_node[i], self.touch_prop[i]))
        return Optional[List[Tuple[NodeId, PropId]]](out^)

    def tick(mut self):
        """Samples every active track at its clock's time, applies due delayed animations, settles."""
        self.events.begin()
        self._touched.clear()
        for i in range(len(self.set_touched)):
            var id = self.set_touched[i]
            if Int(id.index) < len(self.t_meta):
                var m = self.t_meta[Int(id.index)]
                if m.is_alive() and m.generation == id.generation:
                    self._touched.append(id)
                    self.record_touch(m.node, m.prop, m.cls)
        self.set_touched.clear()
        var tmp = self.starts^
        self.starts = self.ticked_starts^
        self.ticked_starts = tmp^
        self.starts.clear()
        var clocked = len(self.node_clock) > 0
        var i = 0
        while i < len(self._active):
            var t = Int(self._active[i])
            var now = self.time_of(t) if clocked else self._now
            var mode = self.mode(t)
            if mode.holds() and self.t_held[t]:
                i += 1
                continue
            self._touched.append(TrackId(UInt32(t), self.t_meta[t].generation))
            if self.t_next_due[t] <= now:
                self.apply_due(t, now)
            self.t_held[t] = self.mode(t).holds()
            var l0 = Int(self.t_lane0[t])
            var n = Int(self.t_n[t])
            var stacked = False
            for k in range(n):
                var s = self.l_layer[l0 + k].sample(now)
                self.l_value[l0 + k] = self.l_target[l0 + k] + s[0]
                self.l_vel[l0 + k] = s[1]
                if self.l_more[l0 + k] != NONE:
                    stacked = True
            if stacked:
                for l in range(l0, l0 + n):
                    if self.l_more[l] != NONE:
                        var e2 = self.sample_extra(l, now)
                        self.l_value[l] += e2[0]
                        self.l_vel[l] += e2[1]
            if now >= self.t_settle_at[t] and self.t_next_due[t] == inf[DType.float64]():
                self.settle(t)
                self.deactivate(t, i)
                continue
            i += 1
        self.events.end()

    def event_count(self) -> Int:
        return len(self.events.items)

    def event(self, i: Int) -> MotionEvent:
        return self.events.items[i].copy()

    def seal_events(mut self):
        self.events.end()

    def values_of(self, id: TrackId) -> Optional[Lanes]:
        if not self.contains(id):
            return Optional[Lanes]()
        var t = Int(id.index)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for k in range(Int(self.t_n[t])):
            out[k] = self.l_value[l0 + k]
        return Optional[Lanes](out)

    def targets_of(self, id: TrackId) -> Optional[Lanes]:
        if not self.contains(id):
            return Optional[Lanes]()
        var t = Int(id.index)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for k in range(Int(self.t_n[t])):
            out[k] = self.final_target(l0 + k)
        return Optional[Lanes](out)

    def is_active(self, id: TrackId) -> Bool:
        return self.contains(id) and self.t_slot[Int(id.index)] != NONE

    def sample_exact(self, id: TrackId) -> Optional[Tuple[Lanes, Lanes]]:
        if not self.contains(id):
            return Optional[Tuple[Lanes, Lanes]]()
        var t = Int(id.index)
        var l0 = Int(self.t_lane0[t])
        var now = self.time_of(t)
        var x = Lanes(0)
        var v = Lanes(0)
        for i in range(Int(self.t_n[t])):
            var r = self.sample_lane(l0 + i, now)
            x[i] = r[0]
            v[i] = r[1]
        return Optional[Tuple[Lanes, Lanes]]((x, v))

    def mark_reflow[T: Animatable](mut self, node: NodeId, prop: Prop[T]):
        if len(self._active) == 0:
            return
        var t = self.index.get(IndexKey(node.v, prop.id.v))
        if t and self.t_slot[Int(t.value())] != NONE:
            self.t_meta[Int(t.value())].flags |= META_REFLOW

    def is_reflowing[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Bool:
        if len(self._active) == 0:
            return False
        var t = self.index.get(IndexKey(node.v, prop.id.v))
        return Bool(t) and (self.t_meta[Int(t.value())].flags & META_REFLOW) != 0

    def active_len(self) -> Int:
        return len(self._active)

    def running(self) -> Bool:
        if len(self.node_clock) == 0:
            return len(self._active) > 0
        for i in range(len(self._active)):
            match self.mode(Int(self._active[i])):
                case Mode.Frozen:
                    pass
                case _:
                    return True
        return False

    def track_len(self) -> Int:
        return len(self.index)

    # --------------------------------------------------------------------------------------
    # Tracks: mode, touched, waiting

    def mode(self, t: Int) -> Mode:
        if self.frozen(t):
            return Mode.Frozen
        var now = self.time_of(t)
        var due = self.t_next_due[t]
        if self.t_settle_at[t] > now:
            return Mode.Moving
        if due > now:
            return Mode.Waiting if isfinite(due) else Mode.Settled
        return Mode.Due

    def resample(mut self, t: Int):
        self.t_held[t] = False

    def is_waiting_to_start(self, id: TrackId) -> Bool:
        if not self.contains(id):
            return False
        var t = Int(id.index)
        var now = self.time_of(t)
        return self.t_settle_at[t] <= now and isfinite(self.t_next_due[t])

    def flush_due_track(mut self, id: TrackId):
        if not self.contains(id):
            return
        var t = Int(id.index)
        var now = self.time_of(t)
        if self.t_next_due[t] <= now:
            self.apply_due(t, now)

    def touched(self) -> List[Tuple[NodeId, PropId]]:
        var out = List[Tuple[NodeId, PropId]]()
        for i in range(len(self._touched)):
            if self.contains(self._touched[i]):
                var m = self.t_meta[Int(self._touched[i].index)]
                out.append((m.node, m.prop))
        return out^

    def touched_tracks(self) -> List[Tuple[TrackId, NodeId, PropId]]:
        """Tracks sampled or set this tick, with their owners (upstream `touched_tracks`)."""
        var out = List[Tuple[TrackId, NodeId, PropId]]()
        for i in range(len(self._touched)):
            var id = self._touched[i]
            if self.contains(id):
                var m = self.t_meta[Int(id.index)]
                out.append((id, m.node, m.prop))
        return out^

    def node_tracks(self, node: NodeId) -> List[Tuple[PropId, TrackId]]:
        """Every live track `node` owns (upstream `for_each_node_track`)."""
        var out = List[Tuple[PropId, TrackId]]()
        var t = self.node_head.get(node.v).or_else(NONE)
        while t != NONE:
            var m = self.t_meta[Int(t)]
            if m.is_alive():
                out.append((m.prop, self.id_of(Int(t))))
            t = m.node_next
        return out^

    def active(self) -> List[Tuple[NodeId, PropId]]:
        var out = List[Tuple[NodeId, PropId]]()
        for i in range(len(self._active)):
            var m = self.t_meta[Int(self._active[i])]
            out.append((m.node, m.prop))
        return out^

    def waiting_until(self) -> Optional[Float64]:
        """When everything running only waits for a delayed start: the store time the first starts."""
        var first = inf[DType.float64]()
        for i in range(len(self._active)):
            var t = Int(self._active[i])
            match self.mode(t):
                case Mode.Waiting:
                    var now = self.time_of(t)
                    var k = Float64(self.clock_scale(self.t_clock[t]))
                    first = min(first, self._now + max(self.t_next_due[t] - now, 0.0) / k)
                case Mode.Due:
                    first = min(first, self._now)
                case Mode.Frozen:
                    pass
                case Mode.Moving | Mode.Settled:
                    return Optional[Float64]()
        if isfinite(first):
            return Optional[Float64](first)
        return Optional[Float64]()

    def has_node_tracks(self, node: NodeId) -> Bool:
        var t = self.node_head.get(node.v).or_else(NONE)
        while t != NONE:
            var m = self.t_meta[Int(t)]
            if m.is_alive():
                return True
            t = m.node_next
        return False

    def translate(mut self, t: Int, d: Lanes):
        """Moves track `t`'s lanes by `d` (value, target and anything scheduled)."""
        var l0 = Int(self.t_lane0[t])
        for i in range(Int(self.t_n[t])):
            var dd = d[i]
            if dd == 0.0:
                continue
            var l = l0 + i
            self.l_target[l] += dd
            self.l_origin[l] += dd
            self.l_value[l] += dd
            var p = self.l_pending[l]
            while p != NONE:
                self.pending[Int(p)].target += dd
                p = self.pending[Int(p)].next
        self.mark_set_touched(t)

    # --------------------------------------------------------------------------------------
    # started / delay

    def started(self) -> List[TrackId]:
        return self.ticked_starts.copy()

    def delay(mut self, var ids: List[TrackId], secs: Float64):
        """Moves every time on tracks `ids` `secs` later on their own clock; each track once."""
        if (not isfinite(secs)) or secs <= 0.0:
            return
        for i in range(1, len(ids)):  # insertion sort by index
            var x = ids[i]
            var j = i - 1
            while j >= 0 and x.index < ids[j].index:
                ids[j + 1] = ids[j]
                j -= 1
            ids[j + 1] = x
        var last = NONE
        for i in range(len(ids)):
            var id = ids[i]
            var t = Int(id.index)
            if t >= len(self.t_meta):
                continue
            var m = self.t_meta[t]
            if id.index == last or (not m.is_alive()) or m.generation != id.generation:
                continue
            last = id.index
            self.rebase(t, secs * Float64(self.clock_scale(self.t_clock[t])))

    # --------------------------------------------------------------------------------------
    # Sub-clocks

    def set_node_time_scale(mut self, node: NodeId, scale_in: Float32):
        var scale = max(scale_in, Float32(0.0)) if isfinite(scale_in) else Float32(1.0)
        var old = self.node_clock.get(node.v).or_else(0)
        var old_scale = self.clock_scale(old)
        if old_scale == scale:
            return
        var was_frozen = old_scale == 0.0
        var new = UInt32(0) if scale == 1.0 else self.clock_at(scale)
        var delta = self.clock_time(new) - self.clock_time(old)
        if new == 0:
            if node.v in self.node_clock:
                _ = self.node_clock.pop(node.v, UInt32(0))
        else:
            self.clocks[Int(new)].nodes += 1
            self.node_clock[node.v] = new
        var t = self.node_head.get(node.v).or_else(NONE)
        while t != NONE:
            var idx = Int(t)
            self.rebase(idx, delta)
            self.t_clock[idx] = new
            if was_frozen:
                self.resample(idx)
            t = self.t_meta[idx].node_next
        self.release_clock(old)

    def node_time_scale(self, node: NodeId) -> Float32:
        if len(self.node_clock) == 0:
            return 1.0
        return self.clock_scale(self.node_clock.get(node.v).or_else(0))

    def node_time(self, node: NodeId) -> Float64:
        if len(self.node_clock) == 0:
            return self._now
        return self.clock_time(self.node_clock.get(node.v).or_else(0))

    def clock_at(mut self, scale: Float32) -> UInt32:
        for i in range(1, len(self.clocks)):
            if self.clocks[i].nodes > 0 and self.clocks[i].scale == scale:
                return UInt32(i)
        if len(self.clocks) == 0:
            self.clocks.append(SubClock(0.0, 1.0, 0))
        var clock = SubClock(self._now, scale, 0)
        if len(self.clock_free) > 0:
            var c = self.clock_free.pop()
            self.clocks[Int(c)] = clock
            return c
        self.clocks.append(clock)
        return UInt32(len(self.clocks) - 1)

    def release_clock(mut self, c: UInt32):
        if c == 0:
            return
        self.clocks[Int(c)].nodes -= 1
        if self.clocks[Int(c)].nodes == 0:
            self.clock_free.append(c)

    def clock_scale(self, c: UInt32) -> Float32:
        return Float32(1.0) if c == 0 else self.clocks[Int(c)].scale

    def clock_time(self, c: UInt32) -> Float64:
        return self._now if c == 0 else self.clocks[Int(c)].time

    def time_of(self, t: Int) -> Float64:
        return self.clock_time(self.t_clock[t])

    def frozen(self, t: Int) -> Bool:
        var c = self.t_clock[t]
        return c != 0 and self.clocks[Int(c)].scale == 0.0

    def rebase(mut self, t: Int, delta: Float64):
        """Shifts every absolute time of track `t` by `delta`."""
        if (not isfinite(delta)) or delta == 0.0:
            return
        self.resample(t)
        var l0 = Int(self.t_lane0[t])
        for l in range(l0, l0 + Int(self.t_n[t])):
            self.l_layer[l].t0 += delta
            self.l_layer[l].end += delta
            var m = self.l_more[l]
            while m != NONE:
                self.extra[Int(m)].layer.t0 += delta
                self.extra[Int(m)].layer.end += delta
                m = self.extra[Int(m)].next
            var p = self.l_pending[l]
            while p != NONE:
                self.pending[Int(p)].at += delta
                p = self.pending[Int(p)].next
        self.t_settle_at[t] += delta
        self.t_next_due[t] += delta
        self.t_meta[t].logical_at += delta

    # --------------------------------------------------------------------------------------
    # Lanes: segments, additive stacks, pending queues, settling, lifecycle

    def start_lane(
        mut self, l: Int, at: Float64, target: Float32, curve: Curve, blend: Blend, vel: Optional[Float32], eps: Eps
    ) -> Float32:
        """Starts a new segment on lane `l` from its exact state at `at`; returns its logical duration."""
        var xv = self.sample_lane(l, at)
        var x = xv[0]
        var v = xv[1]
        self.l_curve[l] = curve.copy()
        match curve:
            case Curve.Instant():
                self.free_extra(l)
                self.l_layer[l] = Layer()
                self.l_target[l] = target
                self.l_origin[l] = target
                self.l_value[l] = target
                return 0.0
            case Curve.Decay(d):
                var vv = vel.or_else(v)
                self.free_extra(l)
                self.l_origin[l] = x
                self.l_target[l] = x + vv / d.k()
                self.l_layer[l] = Layer.decay(d.k(), at, vv, eps)
                return Float32(1.0) / d.k()
            case _:
                pass
        var is_prop_tween = False
        match curve:
            case Curve.Tween(_, _):
                is_prop_tween = blend == Blend.Proportional
            case _:
                pass
        if is_prop_tween:
            var duration = Float32(0.0)
            var easing = Easing.Linear()
            match curve:
                case Curve.Tween(d, e):
                    duration = d
                    easing = e.copy()
                case _:
                    pass
            var in_flight = self.lane_in_flight(l, at)
            var old_target = self.l_target[l]
            var pt = proportional_tween(duration, in_flight, self.l_origin[l], old_target, x, target)
            self.free_extra(l)
            self.l_target[l] = target
            self.l_origin[l] = pt[1]
            var layer = Layer.tween(pt[0], easing, at, x - target, vel.or_else(v))
            var effective = Float32(0.0)
            match layer.kind:
                case Kind.Rest:
                    pass
                case _:
                    effective = pt[0]
            self.l_layer[l] = layer^
            return effective
        if blend == Blend.Additive:
            var old = self.l_target[l]
            self.l_origin[l] = old
            self.l_target[l] = target
            var dv = Float32(0.0)
            if vel:
                dv = vel.value() - v
            var layer = layer_start(curve, at, old - target, dv, eps)
            self.push_layer(l, layer^, at, eps)
            return curve.logical_duration()
        self.free_extra(l)
        self.l_origin[l] = x
        self.l_target[l] = target
        self.l_layer[l] = layer_start(curve, at, x - target, vel.or_else(v), eps)
        return curve.logical_duration()

    def lane_in_flight(self, l: Int, at: Float64) -> Bool:
        var rest = False
        match self.l_layer[l].kind:
            case Kind.Rest:
                rest = True
            case _:
                pass
        if (not rest) and self.l_layer[l].end > at:
            return True
        var m = self.l_more[l]
        while m != NONE:
            if self.extra[Int(m)].layer.end > at:
                return True
            m = self.extra[Int(m)].next
        return False

    def push_layer(mut self, l: Int, var layer: Layer, at: Float64, eps: Eps):
        var lrest = False
        match layer.kind:
            case Kind.Rest:
                lrest = True
            case _:
                pass
        if lrest:
            return
        var crest = False
        match self.l_layer[l].kind:
            case Kind.Rest:
                crest = True
            case _:
                pass
        if crest or self.l_layer[l].end <= at:
            self.l_layer[l] = layer^
            return
        var count = 1
        var m = self.l_more[l]
        while m != NONE:
            count += 1
            m = self.extra[Int(m)].next
        if count >= MAX_ADDITIVE:
            var xv = self.sample_lane(l, at)
            var ov = layer.sample(at)
            var x = xv[0] + ov[0]
            var v = xv[1] + ov[1]
            self.free_extra(l)
            var target = self.l_target[l]
            var curve = self.l_curve[l].copy()
            self.l_layer[l] = layer_start(curve, at, x - target, v, eps)
            return
        var idx = self.alloc_extra(Extra(layer^, self.l_more[l]))
        self.l_more[l] = idx

    def sample_lane(self, l: Int, at: Float64) -> Tuple[Float32, Float32]:
        var r = self.l_layer[l].sample(at)
        var o = r[0]
        var v = r[1]
        var m = self.l_more[l]
        while m != NONE:
            var s = self.extra[Int(m)].layer.sample(at)
            o += s[0]
            v += s[1]
            m = self.extra[Int(m)].next
        return (self.l_target[l] + o, v)

    def sample_extra(mut self, l: Int, now: Float64) -> Tuple[Float32, Float32]:
        """Sums extra layers and frees the ones that have ended."""
        var o = Float32(0.0)
        var v = Float32(0.0)
        var prev = NONE
        var m = self.l_more[l]
        while m != NONE:
            var enext = self.extra[Int(m)].next
            if now >= self.extra[Int(m)].layer.end:
                if prev == NONE:
                    self.l_more[l] = enext
                else:
                    self.extra[Int(prev)].next = enext
                self.extra[Int(m)].next = self.extra_free
                self.extra_free = m
            else:
                var s = self.extra[Int(m)].layer.sample(now)
                o += s[0]
                v += s[1]
                prev = m
            m = enext
        return (o, v)

    def final_target(self, l: Int) -> Float32:
        var p = self.l_pending[l]
        var target = self.l_target[l]
        while p != NONE:
            target = self.pending[Int(p)].target
            p = self.pending[Int(p)].next
        return target

    def apply_due(mut self, t: Int, now: Float64):
        var l0 = Int(self.t_lane0[t])
        var n = Int(self.t_n[t])
        var default_eps = self.t_meta[t].cls.eps(self._pixel_scale)
        for l in range(l0, l0 + n):
            while True:
                var p = self.l_pending[l]
                if p == NONE or self.pending[Int(p)].at > now:
                    break
                var ev = self.pending[Int(p)].copy()
                self.l_pending[l] = ev.next
                self.pending[Int(p)].next = self.pending_free
                self.pending_free = p
                var vel = Optional[Float32]()
                if not isnan(ev.velocity):
                    vel = Optional[Float32](ev.velocity)
                var eps = default_eps
                if ev.rest_within:
                    var rw = sanitize_rest_within(ev.rest_within.value())
                    if rw:
                        eps = Eps.from_pos(rw.value())
                _ = self.start_lane(l, ev.at, ev.target, ev.curve, ev.blend, vel, eps)
        self.recompute(t)

    def recompute(mut self, t: Int):
        var l0 = Int(self.t_lane0[t])
        var n = Int(self.t_n[t])
        var due = inf[DType.float64]()
        var settle = -inf[DType.float64]()
        for l in range(l0, l0 + n):
            var p = self.l_pending[l]
            if p != NONE:
                due = min(due, self.pending[Int(p)].at)
            var rest = False
            match self.l_layer[l].kind:
                case Kind.Rest:
                    rest = True
                case _:
                    pass
            if not rest:
                settle = max(settle, self.l_layer[l].end)
            var m = self.l_more[l]
            while m != NONE:
                settle = max(settle, self.extra[Int(m)].layer.end)
                m = self.extra[Int(m)].next
        self.t_next_due[t] = due
        self.t_settle_at[t] = settle
        self.resample(t)

    def settle(mut self, t: Int):
        var l0 = Int(self.t_lane0[t])
        var n = Int(self.t_n[t])
        for l in range(l0, l0 + n):
            self.free_extra(l)
            self.l_layer[l] = Layer()
            self.l_origin[l] = self.l_target[l]
            self.l_value[l] = self.l_target[l]
            self.l_vel[l] = 0.0
        var m = self.t_meta[t]
        self.events.push(MotionEvent.Settled(self.id_of(t), m.node, m.prop))
        self.take_token(t, True)

    def take_token(mut self, t: Int, finished: Bool):
        if self.t_meta[t].token != 0:
            var token = self.t_meta[t].token
            self.t_meta[t].token = 0
            var m = self.t_meta[t]
            self.events.push(MotionEvent.Completed(token, m.node, m.prop, finished))

    def activate(mut self, t: Int):
        if self.t_slot[t] == NONE:
            self.t_slot[t] = UInt32(len(self._active))
            self._active.append(UInt32(t))

    def deactivate(mut self, t: Int, slot: Int):
        var last = self._active.pop()
        if slot < len(self._active):
            self._active[slot] = last
            self.t_slot[Int(last)] = UInt32(slot)
        self.t_slot[t] = NONE
        self.t_meta[t].flags &= ~META_REFLOW
        var m = self.t_meta[t]
        self.record_touch(m.node, m.prop, m.cls)

    def push_pending(mut self, l: Int, var ev: Pending):
        var prev = NONE
        var cur = self.l_pending[l]
        while cur != NONE and self.pending[Int(cur)].at <= ev.at:
            prev = cur
            cur = self.pending[Int(cur)].next
        ev.next = cur
        var idx: UInt32
        if self.pending_free != NONE:
            idx = self.pending_free
            self.pending_free = self.pending[Int(idx)].next
            self.pending[Int(idx)] = ev^
        else:
            self.pending.append(ev^)
            idx = UInt32(len(self.pending) - 1)
        if prev == NONE:
            self.l_pending[l] = idx
        else:
            self.pending[Int(prev)].next = idx

    def schedule(
        mut self, t: Int, lane: Int, at: Float64, target: Float32, curve: Curve, blend: Blend, velocity: Optional[Float32]
    ):
        var l = Int(self.t_lane0[t]) + lane
        self.push_pending(
            l,
            Pending(at, target, velocity.or_else(nan[DType.float32]()), curve.copy(), blend, Optional[Float32](), NONE),
        )

    def cancel_track_pending(mut self, t: Int):
        var l0 = Int(self.t_lane0[t])
        for l in range(l0, l0 + Int(self.t_n[t])):
            self.cancel_pending(l)

    def commit_scheduled(mut self, t: Int, logical_at: Float64, token: UInt64):
        self.take_token(t, False)
        self.t_meta[t].token = token
        self.t_meta[t].logical_at = logical_at
        self.t_meta[t].flags &= ~META_REFLOW
        self.t_meta[t].epoch += 1
        self.recompute(t)
        self.activate(t)
        self.starts.append(self.id_of(t))

    def cancel_pending(mut self, l: Int):
        var p = self.l_pending[l]
        while p != NONE:
            var nx = self.pending[Int(p)].next
            self.pending[Int(p)].next = self.pending_free
            self.pending_free = p
            p = nx
        self.l_pending[l] = NONE

    def alloc_extra(mut self, var e: Extra) -> UInt32:
        if self.extra_free != NONE:
            var i = self.extra_free
            self.extra_free = self.extra[Int(i)].next
            self.extra[Int(i)] = e^
            return i
        self.extra.append(e^)
        return UInt32(len(self.extra) - 1)

    def free_extra(mut self, l: Int):
        var m = self.l_more[l]
        while m != NONE:
            var nx = self.extra[Int(m)].next
            self.extra[Int(m)].next = self.extra_free
            self.extra_free = m
            m = nx
        self.l_more[l] = NONE

    def unlink_node(mut self, node: NodeId, t: UInt32):
        var head = self.node_head.get(node.v).or_else(NONE)
        if head == t:
            var nx = self.t_meta[Int(t)].node_next
            if nx == NONE:
                _ = self.node_head.pop(node.v, NONE)
            else:
                self.node_head[node.v] = nx
            return
        var cur = head
        while cur != NONE:
            var nx = self.t_meta[Int(cur)].node_next
            if nx == t:
                self.t_meta[Int(cur)].node_next = self.t_meta[Int(t)].node_next
                return
            cur = nx

    def free_track(mut self, t: Int):
        if not self.t_meta[t].is_alive():
            return
        self._track_remove_gen += 1
        var l0 = Int(self.t_lane0[t])
        var n = Int(self.t_n[t])
        for l in range(l0, l0 + n):
            self.cancel_pending(l)
            self.free_extra(l)
        if self.t_slot[t] != NONE:
            self.deactivate(t, Int(self.t_slot[t]))
        var m = self.t_meta[t]
        var key = IndexKey(m.node.v, m.prop.v)
        if key in self.index:
            _ = self.index.pop(key, UInt32(0))
        self.lane_free[n].append(UInt32(l0))
        self.take_token(t, False)
        self.t_meta[t].flags &= ~META_ALIVE
        self.track_free.append(UInt32(t))

    def track_remove_gen(self) -> UInt64:
        return self._track_remove_gen

    # --------------------------------------------------------------------------------------
    # Storage size and idle track-slot compaction (upstream store.rs `estimated_bytes`,
    # store/compact.rs `compact_with_remap`, idle branch only)

    def estimated_bytes(self) -> Int:
        """Heap bytes held by this store's lane, track, pool and map lists (capacity times element
        size, Mojo layout). Rust's size_of values do not transfer; only the relative sizes matter."""
        var total = 0
        total += self.l_target.capacity() * size_of[Float32]()
        total += self.l_origin.capacity() * size_of[Float32]()
        total += self.l_value.capacity() * size_of[Float32]()
        total += self.l_vel.capacity() * size_of[Float32]()
        total += self.l_layer.capacity() * size_of[Layer]()
        total += self.l_more.capacity() * size_of[UInt32]()
        total += self.l_pending.capacity() * size_of[UInt32]()
        total += self.l_curve.capacity() * size_of[Curve]()
        total += self.lane_free.capacity() * size_of[List[UInt32]]()
        for i in range(len(self.lane_free)):
            total += self.lane_free[i].capacity() * size_of[UInt32]()
        total += self.t_lane0.capacity() * size_of[UInt32]()
        total += self.t_n.capacity() * size_of[UInt8]()
        total += self.t_settle_at.capacity() * size_of[Float64]()
        total += self.t_next_due.capacity() * size_of[Float64]()
        total += self.t_slot.capacity() * size_of[UInt32]()
        total += self.t_meta.capacity() * size_of[Meta]()
        total += self.t_clock.capacity() * size_of[UInt32]()
        total += self.t_held.capacity() * size_of[Bool]()
        total += self.track_free.capacity() * size_of[UInt32]()
        total += self.clocks.capacity() * size_of[SubClock]()
        total += self.clock_free.capacity() * size_of[UInt32]()
        total += self._active.capacity() * size_of[UInt32]()
        total += self._touched.capacity() * size_of[TrackId]()
        total += self.set_touched.capacity() * size_of[TrackId]()
        total += self.touch_node.capacity() * size_of[NodeId]()
        total += self.touch_prop.capacity() * size_of[PropId]()
        total += self.starts.capacity() * size_of[TrackId]()
        total += self.ticked_starts.capacity() * size_of[TrackId]()
        total += self.extra.capacity() * size_of[Extra]()
        total += self.pending.capacity() * size_of[Pending]()
        total += self.events.items.capacity() * size_of[MotionEvent]()
        # Hash maps: live entries times key plus value size, doubled for the open-addressing slack.
        total += 2 * len(self.index) * (size_of[IndexKey]() + size_of[UInt32]())
        total += 2 * len(self.node_head) * (size_of[UInt64]() + size_of[UInt32]())
        total += 2 * len(self.node_clock) * (size_of[UInt64]() + size_of[UInt32]())
        return total

    def compact_idle_tracks(mut self) -> List[UInt32]:
        """Drops dead track slots and renumbers live tracks densely while the store is idle: no
        active track, no pending lane and no layered extra (queued set_touched and starts are remapped). Lane
        arrays and the pools are rebuilt with exact capacity, so the old buffers are released.

        Returns the old-to-new track index remap (NONE for dead slots), or an empty list when nothing
        was compacted. Relocated tracks get a generation above every old one (and `min_generation`
        moves past it), so stale handles stop matching. Settled events are remapped in place.
        """
        if len(self._active) > 0:
            return List[UInt32]()
        for l in range(len(self.l_pending)):
            if self.l_pending[l] != NONE or self.l_more[l] != NONE:
                return List[UInt32]()
        var old_len = len(self.t_meta)
        var remap = List[UInt32]()
        var live = 0
        var max_gen = self.min_generation
        for t in range(old_len):
            if self.t_meta[t].generation > max_gen:
                max_gen = self.t_meta[t].generation
            if self.t_meta[t].is_alive():
                remap.append(UInt32(live))
                live += 1
            else:
                remap.append(NONE)
        if live == old_len:
            return List[UInt32]()

        var new_gen = next_generation(max_gen)
        var nl_target = List[Float32]()
        var nl_origin = List[Float32]()
        var nl_value = List[Float32]()
        var nl_vel = List[Float32]()
        var nl_layer = List[Layer]()
        var nl_more = List[UInt32]()
        var nl_pending = List[UInt32]()
        var nl_curve = List[Curve]()
        var nt_lane0 = List[UInt32]()
        var nt_n = List[UInt8]()
        var nt_settle_at = List[Float64]()
        var nt_next_due = List[Float64]()
        var nt_slot = List[UInt32]()
        var nt_meta = List[Meta]()
        var nt_clock = List[UInt32]()
        var nt_held = List[Bool]()
        for t in range(old_len):
            if not self.t_meta[t].is_alive():
                continue
            var l0 = Int(self.t_lane0[t])
            var n = Int(self.t_n[t])
            nt_lane0.append(UInt32(len(nl_target)))
            for l in range(l0, l0 + n):
                nl_target.append(self.l_target[l])
                nl_origin.append(self.l_origin[l])
                nl_value.append(self.l_value[l])
                nl_vel.append(self.l_vel[l])
                nl_layer.append(self.l_layer[l].copy())
                nl_more.append(NONE)
                nl_pending.append(NONE)
                nl_curve.append(self.l_curve[l].copy())
            nt_n.append(self.t_n[t])
            nt_settle_at.append(self.t_settle_at[t])
            nt_next_due.append(self.t_next_due[t])
            nt_slot.append(NONE)
            nt_clock.append(self.t_clock[t])
            nt_held.append(self.t_held[t])
            var m = self.t_meta[t].copy()
            m.node_next = _remap_track(remap, old_len, m.node_next)
            m.generation = new_gen
            nt_meta.append(m^)

        var new_touched = _remap_handles(self._touched, remap, old_len, self.t_meta, new_gen)
        var new_starts = _remap_handles(self.starts, remap, old_len, self.t_meta, new_gen)
        var new_ticked = _remap_handles(self.ticked_starts, remap, old_len, self.t_meta, new_gen)
        var new_set = _remap_handles(self.set_touched, remap, old_len, self.t_meta, new_gen)
        self._touched = new_touched^
        self.starts = new_starts^
        self.ticked_starts = new_ticked^
        self.set_touched = new_set^
        self.l_target = nl_target^
        self.l_origin = nl_origin^
        self.l_value = nl_value^
        self.l_vel = nl_vel^
        self.l_layer = nl_layer^
        self.l_more = nl_more^
        self.l_pending = nl_pending^
        self.l_curve = nl_curve^
        self.lane_free = List[List[UInt32]]()
        for _ in range(MAX_LANES + 1):
            self.lane_free.append(List[UInt32]())
        self.t_lane0 = nt_lane0^
        self.t_n = nt_n^
        self.t_settle_at = nt_settle_at^
        self.t_next_due = nt_next_due^
        self.t_slot = nt_slot^
        self.t_meta = nt_meta^
        self.t_clock = nt_clock^
        self.t_held = nt_held^
        self.track_free = List[UInt32]()
        self.min_generation = next_generation(new_gen)
        self.extra = List[Extra]()
        self.extra_free = NONE
        self.pending = List[Pending]()
        self.pending_free = NONE

        var new_index = Dict[IndexKey, UInt32]()
        for k in self.index.keys():
            new_index[k] = _remap_track(remap, old_len, self.index.get(k).or_else(NONE))
        self.index = new_index^
        var new_heads = Dict[UInt64, UInt32]()
        for k in self.node_head.keys():
            new_heads[k] = _remap_track(remap, old_len, self.node_head.get(k).or_else(NONE))
        self.node_head = new_heads^
        for i in range(len(self.events.items)):
            var ev = self.events.items[i].copy()
            match ev:
                case MotionEvent.Settled(tid, node, p):
                    var ni = _remap_track(remap, old_len, tid.index)
                    self.events.items[i] = MotionEvent.Settled(TrackId(ni, tid.generation), node, p)
                case _:
                    pass
        return remap^

    # --------------------------------------------------------------------------------------
    # Raw core

    def ensure(mut self, node: NodeId, prop: PropId, cls: PropClass, init: Lanes, n: Int) -> Tuple[UInt32, Bool]:
        """`(track_index, created)`."""
        var key = IndexKey(node.v, prop.v)
        var ex = self.index.get(key)
        if ex:
            self.check_lanes(Int(ex.value()), n)
            return (ex.value(), False)
        if n <= 0 or n > MAX_LANES:
            abort("lane count out of range")
        var l0: UInt32
        if len(self.lane_free[n]) > 0:
            l0 = self.lane_free[n].pop()
            for i in range(n):
                var l = Int(l0) + i
                self.l_target[l] = init[i]
                self.l_origin[l] = init[i]
                self.l_value[l] = init[i]
                self.l_vel[l] = 0.0
                self.l_layer[l] = Layer()
                self.l_more[l] = NONE
                self.l_pending[l] = NONE
                self.l_curve[l] = Curve.Instant()
        else:
            l0 = UInt32(len(self.l_target))
            for i in range(n):
                self.l_target.append(init[i])
                self.l_origin.append(init[i])
                self.l_value.append(init[i])
                self.l_vel.append(0.0)
                self.l_layer.append(Layer())
                self.l_more.append(NONE)
                self.l_pending.append(NONE)
                self.l_curve.append(Curve.Instant())
        var head = self.node_head.get(node.v).or_else(NONE)
        var clock = UInt32(0)
        if len(self.node_clock) > 0:
            clock = self.node_clock.get(node.v).or_else(0)
        var t: UInt32
        if len(self.track_free) > 0:
            t = self.track_free.pop()
            var ti = Int(t)
            var generation = next_generation(self.t_meta[ti].generation)
            self.t_meta[ti] = Meta.new(node, prop, cls, generation, head)
            self.t_lane0[ti] = l0
            self.t_n[ti] = UInt8(n)
            self.t_settle_at[ti] = -inf[DType.float64]()
            self.t_next_due[ti] = inf[DType.float64]()
            self.t_slot[ti] = NONE
            self.t_clock[ti] = clock
            self.resample(ti)
        else:
            self.t_meta.append(Meta.new(node, prop, cls, self.min_generation, head))
            self.t_lane0.append(l0)
            self.t_n.append(UInt8(n))
            self.t_settle_at.append(-inf[DType.float64]())
            self.t_next_due.append(inf[DType.float64]())
            self.t_slot.append(NONE)
            self.t_clock.append(clock)
            self.t_held.append(False)
            t = UInt32(len(self.t_meta) - 1)
        self.index[key] = t
        self.node_head[node.v] = t
        return (t, True)

    def has_raw(self, node: NodeId, prop: PropId) -> Bool:
        return IndexKey(node.v, prop.v) in self.index

    def set_scene_owned(mut self, id: TrackId, owned: Bool):
        if self.contains(id):
            if owned:
                self.t_meta[Int(id.index)].flags |= META_SCENE_OWNED
            else:
                self.t_meta[Int(id.index)].flags &= ~META_SCENE_OWNED

    def is_scene_owned(self, id: TrackId) -> Bool:
        return self.contains(id) and self.t_meta[Int(id.index)].is_scene_owned()

    def mark_set_touched(mut self, t: Int):
        self.set_touched.append(self.id_of(t))

    def id_of(self, t: Int) -> TrackId:
        return TrackId(UInt32(t), self.t_meta[t].generation)

    def check_lanes(self, t: Int, n: Int):
        if Int(self.t_n[t]) != n:
            abort(
                String("property ") + String(self.t_meta[t].prop.v) + " of node " + String(self.t_meta[t].node.v)
                + " was created with " + String(Int(self.t_n[t])) + " lanes, used with " + String(n)
            )

    def lane_targets_4(self, t: Int) -> SIMD[DType.float32, 4]:
        var l0 = Int(self.t_lane0[t])
        return SIMD[DType.float32, 4](
            self.final_target(l0), self.final_target(l0 + 1), self.final_target(l0 + 2), self.final_target(l0 + 3)
        )

    def is_active_decay(self, t: Int) -> Bool:
        if self.t_slot[t] == NONE:
            return False
        var l0 = Int(self.t_lane0[t])
        for l in range(l0, l0 + Int(self.t_n[t])):
            if self.l_curve[l].is_decay():
                return True
        return False

    def active_token(self, id: TrackId) -> UInt64:
        if self.contains(id) and self.t_slot[Int(id.index)] != NONE:
            return self.t_meta[Int(id.index)].token
        return 0

    def attach_active_token(mut self, id: TrackId, token: UInt64):
        if self.contains(id) and self.t_slot[Int(id.index)] != NONE:
            if self.t_meta[Int(id.index)].token == 0:
                self.t_meta[Int(id.index)].token = token

    def clear_active_token(mut self, id: TrackId):
        if self.contains(id) and self.t_slot[Int(id.index)] != NONE:
            self.t_meta[Int(id.index)].token = 0

    def set_raw(mut self, t: UInt32, values: Lanes, n: Int):
        var ti = Int(t)
        var l0 = Int(self.t_lane0[ti])
        for i in range(n):
            var l = l0 + i
            self.cancel_pending(l)
            self.free_extra(l)
            self.l_layer[l] = Layer()
            self.l_target[l] = values[i]
            self.l_origin[l] = values[i]
            self.l_value[l] = values[i]
            self.l_vel[l] = 0.0
            self.l_curve[l] = Curve.Instant()
        self.t_next_due[ti] = inf[DType.float64]()
        self.t_settle_at[ti] = -inf[DType.float64]()
        self.take_token(ti, False)
        self.t_meta[ti].epoch += 1
        if self.t_slot[ti] != NONE:
            self.deactivate(ti, Int(self.t_slot[ti]))
        self.mark_set_touched(ti)

    def animate_raw(mut self, t: Int, targets: Lanes, n: Int, var anim: Anim, lane_vel: Optional[Lanes]) -> Bool:
        """Animates lanes of track `t` toward `targets`. False when no lane's target changed."""
        var now = self.time_of(t)
        if self.t_next_due[t] <= now:
            self.apply_due(t, now)
        var cls = self.t_meta[t].cls
        if self._reduced_motion:
            anim.curve = anim_reduce_for(anim, cls)
        var rest_within = anim.sanitized_rest_within()
        var eps = anim_eps_for(anim, cls, self._pixel_scale)
        var blend = anim.resolved_blend()
        var delay = max(anim.delay, Float32(0.0)) if isfinite(anim.delay) else Float32(0.0)
        var l0 = Int(self.t_lane0[t])
        var changed = False
        var max_end = now
        var uniform = False
        match anim.velocity:
            case Velocity.Uniform(_):
                uniform = True
            case _:
                pass
        var is_decay = anim.curve.is_decay()
        for i in range(n):
            var l = l0 + i
            var target = targets[i]
            var vel = Optional[Float32]()
            if lane_vel:
                vel = Optional[Float32](lane_vel.value()[i])
            else:
                match anim.velocity:
                    case Velocity.Inherit():
                        pass
                    case Velocity.Zero():
                        vel = Optional[Float32](Float32(0.0))
                    case Velocity.Uniform(u):
                        vel = Optional[Float32](u)
            var impulse = Bool(lane_vel) or uniform
            if (not impulse) and (not is_decay) and self.final_target(l) == target:
                continue
            changed = True
            self.cancel_pending(l)
            if delay > 0.0:
                self.push_pending(
                    l,
                    Pending(
                        now + Float64(delay), target, vel.or_else(nan[DType.float32]()),
                        anim.curve.copy(), blend, rest_within, NONE,
                    ),
                )
                max_end = max(max_end, now + Float64(delay) + Float64(anim.curve.logical_duration()))
            else:
                var dur = self.start_lane(l, now, target, anim.curve, blend, vel, eps)
                max_end = max(max_end, now + Float64(dur))
        if changed:
            self.commit_scheduled(t, max_end, anim.token)
        elif anim.token != 0:
            if self.t_slot[t] == NONE:
                var m = self.t_meta[t]
                self.events.push(MotionEvent.Completed(anim.token, m.node, m.prop, True))
            else:
                self.take_token(t, False)
                self.t_meta[t].token = anim.token
        return changed

    def animate_axes_2(mut self, t: Int, tx: Float32, ty: Float32, ax: Anim, ay: Anim, vx: Float32, vy: Float32):
        """Animates a 2-lane track with independent per-axis curves and velocities."""
        var now = self.time_of(t)
        if self.t_next_due[t] <= now:
            self.apply_due(t, now)
        var cls = self.t_meta[t].cls
        var l0 = Int(self.t_lane0[t])
        var end = now
        for i in range(2):
            var anim = ax.copy() if i == 0 else ay.copy()
            var target = tx if i == 0 else ty
            var vel0 = vx if i == 0 else vy
            if self._reduced_motion:
                anim.curve = anim_reduce_for(anim, cls)
            var vel = vel0
            match anim.velocity:
                case Velocity.Inherit():
                    pass
                case Velocity.Zero():
                    vel = 0.0
                case Velocity.Uniform(u):
                    vel = u
            var rest_within = anim.sanitized_rest_within()
            var eps = anim_eps_for(anim, cls, self._pixel_scale)
            var blend = anim.resolved_blend()
            var l = l0 + i
            var delay = max(anim.delay, Float32(0.0)) if isfinite(anim.delay) else Float32(0.0)
            self.cancel_pending(l)
            if delay > 0.0:
                self.push_pending(
                    l, Pending(now + Float64(delay), target, vel, anim.curve.copy(), blend, rest_within, NONE)
                )
                end = max(end, now + Float64(delay) + Float64(anim.curve.logical_duration()))
            else:
                var dur = self.start_lane(l, now, target, anim.curve, blend, Optional[Float32](vel), eps)
                end = max(end, now + Float64(dur))
        var token = ay.token if ay.token != 0 else ax.token
        self.commit_scheduled(t, end, token)

    # --------------------------------------------------------------------------------------
    # Typed API

    def set[T: Animatable](mut self, node: NodeId, prop: Prop[T], value: T) -> TrackId:
        """Sets a value immediately: direct manipulation, no animation, cancels anything running."""
        var id = self.set_changed_lanes(node, prop.id, prop.cls, value.write_lanes(), T.LANES)[0]
        self.set_scene_owned(id, False)
        return id

    def set_changed_lanes(
        mut self, node: NodeId, prop: PropId, cls: PropClass, v: Lanes, n: Int
    ) -> Tuple[TrackId, Bool]:
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if ex:
            self.check_lanes(Int(ex.value()), n)
            if self.at_rest_on(Int(ex.value()), v, n):
                return (self.id_of(Int(ex.value())), False)
        var tc = self.ensure(node, prop, cls, v, n)
        self.set_raw(tc[0], v, n)
        return (self.id_of(Int(tc[0])), True)

    def at_rest_on(self, t: Int, v: Lanes, n: Int) -> Bool:
        var l0 = Int(self.t_lane0[t])
        if self.t_slot[t] != NONE or self.t_meta[t].token != 0:
            return False
        for i in range(n):
            var l = l0 + i
            var rest = False
            match self.l_layer[l].kind:
                case Kind.Rest:
                    rest = True
                case _:
                    pass
            if not (
                self.l_target[l] == v[i] and self.l_value[l] == v[i] and self.l_vel[l] == 0.0
                and self.l_pending[l] == NONE and self.l_more[l] == NONE and rest
            ):
                return False
        return True

    def is_track_at_rest_on_bits(self, id: TrackId, base: Lanes, n: Int) -> Bool:
        if not self.contains(id):
            return False
        var t = Int(id.index)
        if self.t_slot[t] != NONE or self.t_meta[t].token != 0 or Int(self.t_n[t]) != n:
            return False
        var l0 = Int(self.t_lane0[t])
        for i in range(n):
            var l = l0 + i
            var rest = False
            match self.l_layer[l].kind:
                case Kind.Rest:
                    rest = True
                case _:
                    pass
            if not (
                self.l_target[l].to_bits() == base[i].to_bits() and self.l_value[l].to_bits() == base[i].to_bits()
                and self.l_vel[l] == 0.0 and self.l_pending[l] == NONE and self.l_more[l] == NONE and rest
            ):
                return False
        return True

    def remove_track_id(mut self, id: TrackId):
        if not self.contains(id):
            return
        var node = self.t_meta[Int(id.index)].node
        self.unlink_node(node, id.index)
        self.free_track(Int(id.index))

    def animate[T: Animatable](mut self, node: NodeId, prop: Prop[T], target: T, var anim: Anim) -> TrackId:
        """Animates to `target`, retargeting from the exact position and velocity. The first time a
        property is seen it is set instead. An unchanged target is a no-op."""
        var id = self.animate_changed_lanes(node, prop.id, prop.cls, target.write_lanes(), T.LANES, anim^)[0]
        self.set_scene_owned(id, False)
        return id

    def animate_changed_lanes(
        mut self, node: NodeId, prop: PropId, cls: PropClass, v: Lanes, n: Int, var anim: Anim
    ) -> Tuple[TrackId, Bool]:
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if not ex:
            return self.set_changed_lanes(node, prop, cls, v, n)
        var t = Int(ex.value())
        self.check_lanes(t, n)
        var changed = self.animate_raw(t, v, n, anim^, Optional[Lanes]())
        return (self.id_of(t), changed)

    def pulse[
        T: Animatable
    ](mut self, node: NodeId, prop: Prop[T], active: T, var enter: Anim, rest: T, var leave: Anim) -> TrackId:
        """Pulses a property toward `active` with `enter`, then schedules `rest` with `leave`."""
        self.cancel_pending_for_raw(node, prop.id, T.LANES)
        _ = self.animate_changed_lanes(node, prop.id, prop.cls, active.write_lanes(), T.LANES, enter^)
        var id = self.animate_changed_lanes(node, prop.id, prop.cls, rest.write_lanes(), T.LANES, leave^)[0]
        self.set_scene_owned(id, False)
        return id

    def cancel_pending_for_raw(mut self, node: NodeId, prop: PropId, n: Int):
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if not ex:
            return
        var t = Int(ex.value())
        self.check_lanes(t, n)
        var now = self.time_of(t)
        if self.t_next_due[t] <= now:
            self.apply_due(t, now)
        var l0 = Int(self.t_lane0[t])
        var any_pending = False
        for l in range(l0, l0 + Int(self.t_n[t])):
            if self.l_pending[l] != NONE:
                any_pending = True
        if not any_pending:
            return
        self.cancel_track_pending(t)
        self.take_token(t, False)
        self.t_meta[t].epoch += 1
        self.recompute(t)
        self.t_meta[t].logical_at = max(self.t_settle_at[t], now)

    def animate_with_velocity[
        T: Animatable
    ](mut self, node: NodeId, prop: Prop[T], target: T, velocity: T, var anim: Anim) -> TrackId:
        """Animates with an explicit per-lane starting velocity (gesture handoff)."""
        return self.animate_with_velocity_lanes(
            node, prop.id, prop.cls, target.write_lanes(), velocity.write_lanes(), T.LANES, anim^
        )

    def animate_with_velocity_lanes(
        mut self, node: NodeId, prop: PropId, cls: PropClass, target: Lanes, velocity: Lanes, n: Int, var anim: Anim
    ) -> TrackId:
        var tc = self.ensure(node, prop, cls, target, n)
        var t = Int(tc[0])
        var changed = self.animate_raw(t, target, n, anim^, Optional[Lanes](velocity))
        if tc[1] and not changed:
            self.mark_set_touched(t)
        var id = self.id_of(t)
        self.set_scene_owned(id, False)
        return id

    def release[T: Animatable](mut self, node: NodeId, prop: Prop[T], velocity: T, how: Release) -> TrackId:
        """Hands a released gesture to physics, from its current value and the given velocity."""
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            abort("release: set the value before releasing it")
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var now = self.time_of(t)
        if self.t_next_due[t] <= now:
            self.apply_due(t, now)
        var vel = velocity.write_lanes()
        var cur = Lanes(0)
        var l0 = Int(self.t_lane0[t])
        for i in range(T.LANES):
            cur[i] = self.sample_lane(l0 + i, now)[0]
        return self.finish_release(t, cur, vel, T.LANES, how)

    def finish_release(mut self, t: Int, cur: Lanes, vel: Lanes, n: Int, how: Release) -> TrackId:
        match how:
            case Release.Spring(target, spring):
                _ = self.animate_raw(t, target, n, Anim(Curve.Spring(spring)), Optional[Lanes](vel))
            case Release.Decay(d):
                _ = self.animate_raw(t, cur, n, Anim(Curve.Decay(d)), Optional[Lanes](vel))
            case Release.DecayClamped(decay, mn, mx, spring):
                var now = self.time_of(t)
                var k = decay.k()
                var l0 = Int(self.t_lane0[t])
                var eps = self.t_meta[t].cls.eps(self._pixel_scale)
                var spring_dur = Float64(Curve.Spring(spring).logical_duration())
                var max_end = now
                var infty = inf[DType.float32]()
                for i in range(n):
                    var l = l0 + i
                    var x = cur[i]
                    var v = vel[i] if isfinite(vel[i]) else Float32(0.0)
                    var lo = mn[i] if isfinite(mn[i]) else -infty
                    var hi = mx[i] if isfinite(mx[i]) else infty
                    if not (lo <= hi):
                        var sw = lo
                        lo = hi
                        hi = sw
                    self.cancel_pending(l)
                    if x < lo or x > hi:
                        var bound = min(max(x, lo), hi)
                        var dur = self.start_lane(
                            l, now, bound, Curve.Spring(spring), Blend.Merge, Optional[Float32](v), eps
                        )
                        max_end = max(max_end, now + Float64(dur))
                        continue
                    var proj = x + v / k
                    if not isfinite(proj):
                        var target = x
                        if v > 0.0 and isfinite(hi):
                            target = hi
                        elif v < 0.0 and isfinite(lo):
                            target = lo
                        var dur = self.start_lane(
                            l, now, target, Curve.Spring(spring), Blend.Merge, Optional[Float32](v), eps
                        )
                        max_end = max(max_end, now + Float64(dur))
                        continue
                    var dur = self.start_lane(l, now, x, Curve.Decay(decay), Blend.Merge, Optional[Float32](v), eps)
                    var has_bound = proj > hi or proj < lo
                    if has_bound:
                        var b = hi if proj > hi else lo
                        var tau = _decay_reaches(x, v, b, k, eps.pos)
                        var at = now + tau
                        self.push_pending(
                            l,
                            Pending(at, b, nan[DType.float32](), Curve.Spring(spring), Blend.Merge, Optional[Float32](), NONE),
                        )
                        max_end = max(max_end, at + spring_dur)
                    else:
                        max_end = max(max_end, now + Float64(dur))
                self.commit_scheduled(t, max_end, 0)
        var id = self.id_of(t)
        self.set_scene_owned(id, False)
        return id

    def get_lanes(self, node: NodeId, prop: PropId, n: Int) -> Optional[Lanes]:
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if not ex:
            return Optional[Lanes]()
        var t = Int(ex.value())
        self.check_lanes(t, n)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for i in range(n):
            out[i] = self.l_value[l0 + i]
        return Optional[Lanes](out)

    def get[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        """The value presented at the last `tick` (what is on screen)."""
        var l = self.get_lanes(node, prop.id, T.LANES)
        if l:
            return Optional[T](T.read_lanes(l.value()))
        return Optional[T]()

    def velocity[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for i in range(T.LANES):
            out[i] = self.l_vel[l0 + i]
        return Optional[T](T.read_lanes(out))

    def sample_if_moving_at[T: Animatable](self, node: NodeId, prop: Prop[T], store_now: Float64) -> Optional[T]:
        """Samples at future store time `store_now` without mutating; `None` if not plainly moving."""
        if len(self._active) == 0:
            return Optional[T]()
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        if self.t_slot[t] == NONE or self.frozen(t):
            return Optional[T]()
        var c = self.t_clock[t]
        var next_now = store_now
        if c != 0:
            next_now = self.time_of(t) + (store_now - self._now) * Float64(self.clock_scale(c))
        if (not isfinite(next_now)) or self.t_next_due[t] <= next_now or next_now >= self.t_settle_at[t]:
            return Optional[T]()
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for i in range(T.LANES):
            var l = l0 + i
            var val = self.l_target[l] + self.l_layer[l].sample(next_now)[0]
            var m = self.l_more[l]
            if m != NONE:
                var o2 = Float32(0.0)
                while m != NONE:
                    if next_now < self.extra[Int(m)].layer.end:
                        o2 += self.extra[Int(m)].layer.sample(next_now)[0]
                    m = self.extra[Int(m)].next
                val += o2
            out[i] = val
        return Optional[T](T.read_lanes(out))

    def has_pending_sets(self) -> Bool:
        return len(self.set_touched) > 0

    def has_pending_starts(self) -> Bool:
        return len(self.starts) > 0

    def has_live_pending_sets(self) -> Bool:
        for i in range(len(self.set_touched)):
            if self.contains(self.set_touched[i]):
                return True
        return False

    def push_completed(mut self, node: NodeId, prop: PropId, token: UInt64):
        self.events.push(MotionEvent.Completed(token, node, prop, True))

    def sample[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        """The exact value at the current `now()` (may be between ticks)."""
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var l0 = Int(self.t_lane0[t])
        var now = self.time_of(t)
        var out = Lanes(0)
        for i in range(T.LANES):
            out[i] = self.sample_lane(l0 + i, now)[0]
        return Optional[T](T.read_lanes(out))

    def sample_velocity[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var l0 = Int(self.t_lane0[t])
        var now = self.time_of(t)
        var out = Lanes(0)
        for i in range(T.LANES):
            out[i] = self.sample_lane(l0 + i, now)[1]
        return Optional[T](T.read_lanes(out))

    def origin[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for i in range(T.LANES):
            out[i] = self.l_origin[l0 + i]
        return Optional[T](T.read_lanes(out))

    def target[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[T]:
        """Where the property is going (the latest target, including delayed ones)."""
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return Optional[T]()
        var t = Int(ex.value())
        self.check_lanes(t, T.LANES)
        var l0 = Int(self.t_lane0[t])
        var out = Lanes(0)
        for i in range(T.LANES):
            out[i] = self.final_target(l0 + i)
        return Optional[T](T.read_lanes(out))

    def has[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Bool:
        return IndexKey(node.v, prop.id.v) in self.index

    def is_animating[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Bool:
        if len(self._active) == 0:
            return False
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        return Bool(ex) and self.t_slot[Int(ex.value())] != NONE

    def is_moving[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Bool:
        """Actively moving now (not settled, frozen, or waiting on a delayed start)."""
        if len(self._active) == 0:
            return False
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return False
        var t = Int(ex.value())
        if self.t_slot[t] == NONE:
            return False
        match self.mode(t):
            case Mode.Moving | Mode.Due:
                return True
            case _:
                return False

    def is_lane_animating[T: Animatable](self, node: NodeId, prop: Prop[T], lane: Int) -> Bool:
        if len(self._active) == 0:
            return False
        var ex = self.index.get(IndexKey(node.v, prop.id.v))
        if not ex:
            return False
        var t = Int(ex.value())
        if self.t_slot[t] == NONE or lane >= Int(self.t_n[t]):
            return False
        var l = Int(self.t_lane0[t]) + lane
        if self.l_pending[l] != NONE:
            return True
        var now = self.time_of(t)
        var rest = False
        match self.l_layer[l].kind:
            case Kind.Rest:
                rest = True
            case _:
                pass
        if (not rest) and self.l_layer[l].end > now:
            return True
        var m = self.l_more[l]
        while m != NONE:
            if self.extra[Int(m)].layer.end > now:
                return True
            m = self.extra[Int(m)].next
        return False

    def is_node_animating(self, node: NodeId) -> Bool:
        if len(self._active) == 0:
            return False
        var t = self.node_head.get(node.v).or_else(NONE)
        while t != NONE:
            if self.t_slot[Int(t)] != NONE:
                return True
            t = self.t_meta[Int(t)].node_next
        return False

    def track_id_raw(self, node: NodeId, prop: PropId) -> Optional[TrackId]:
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if ex:
            return Optional[TrackId](self.id_of(Int(ex.value())))
        return Optional[TrackId]()

    def track_id[T: Animatable](self, node: NodeId, prop: Prop[T]) -> Optional[TrackId]:
        return self.track_id_raw(node, prop.id)

    def contains(self, id: TrackId) -> Bool:
        var i = Int(id.index)
        return i < len(self.t_meta) and self.t_meta[i].is_alive() and self.t_meta[i].generation == id.generation

    def is_settled(self, id: TrackId) -> Bool:
        return (not self.contains(id)) or self.t_slot[Int(id.index)] == NONE

    def epoch(self, id: TrackId) -> Optional[UInt32]:
        if self.contains(id):
            return Optional[UInt32](self.t_meta[Int(id.index)].epoch)
        return Optional[UInt32]()

    def logical_end(self, id: TrackId) -> Optional[Float64]:
        """When the track's latest animation logically completes, in the store's time."""
        if not self.contains(id):
            return Optional[Float64]()
        var t = Int(id.index)
        var at = self.t_meta[t].logical_at
        if self.t_clock[t] == 0:
            return Optional[Float64](at)
        var rem = at - self.time_of(t)
        var scale = Float64(self.clocks[Int(self.t_clock[t])].scale)
        if rem <= 0.0:
            return Optional[Float64](self._now + rem)
        if scale == 0.0:
            return Optional[Float64](inf[DType.float64]())
        return Optional[Float64](self._now + rem / scale)

    def owner(self, id: TrackId) -> Optional[Tuple[NodeId, PropId]]:
        if not self.contains(id):
            return Optional[Tuple[NodeId, PropId]]()
        var m = self.t_meta[Int(id.index)]
        return Optional[Tuple[NodeId, PropId]]((m.node, m.prop))

    def remove[T: Animatable](mut self, node: NodeId, prop: Prop[T]):
        self.remove_raw(node, prop.id)

    def remove_raw(mut self, node: NodeId, prop: PropId):
        var ex = self.index.get(IndexKey(node.v, prop.v))
        if ex:
            self.unlink_node(node, ex.value())
            self.free_track(Int(ex.value()))

    def remove_node(mut self, node: NodeId):
        if len(self.node_clock) > 0 and node.v in self.node_clock:
            var c = self.node_clock.pop(node.v, UInt32(0))
            self.release_clock(c)
        if len(self.node_head) == 0 or node.v not in self.node_head:
            return
        var t = self.node_head.pop(node.v, NONE)
        while t != NONE:
            var nx = self.t_meta[Int(t)].node_next
            self.free_track(Int(t))
            t = nx

    def retune(mut self, old: Spring, new: Spring):
        """Live tuning: every lane springing on `old` re-springs on `new` from where it is."""
        for i in range(len(self._active)):
            var t = Int(self._active[i])
            var now = self.time_of(t)
            var l0 = Int(self.t_lane0[t])
            var n = Int(self.t_n[t])
            var eps = self.t_meta[t].cls.eps(self._pixel_scale)
            var hit = False
            for l in range(l0, l0 + n):
                if _curve_is_spring(self.l_curve[l], old):
                    var target = self.l_target[l]
                    _ = self.start_lane(l, now, target, Curve.Spring(new), Blend.Merge, Optional[Float32](), eps)
                    hit = True
            if hit:
                self.recompute(t)
