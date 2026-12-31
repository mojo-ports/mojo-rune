# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene.rs and scene/*.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The presented tree the render thread owns: presence (exits that stay mounted), layout animation by
edges, screen-space travel, matched geometry, and the per-frame `Presented` output.

The value types (`Phase`, `Mount`, `Travel`, `LayoutAnim`, `NodeSpec`, `Mask`, `Presented`, `Handover`)
are in `scene_types.mojo`; the presence state machine is `scene_phase.mojo`.

Deviations from upstream (all of them storage, none changes a presented value):
- Nodes are plain structs in one `List[Node]` arena with per-node `Optional` side data (path, reveal,
  anchor, ride_vertical, last presented snapshot) instead of sparse maps and the 128-byte packed `Node`.
  Storage wired as upstream (step 58.3): the built-in track cache is the `HotTrackSlab` (OPACITY, FRAME,
  OFFSET, PRESENCE; `Node.hot_slot`) plus the `cold_tracks` map keyed by `cold_track_key(arena index,
  prop)`, both gated by `track_mask`; presence is a `PresenceSlot` (landed identity, landed transition, or
  an index into the `PresenceSlab`); transitions and base visuals are `TransitionId` / `VisualId` indices
  into the interned `TransitionTable` / `VisualTable` (`node_transition`, `node_visual`).
- The resting tier is logical (step 58): `insert_lazy_resting` stores a plain static node in the same
  arena with `Node.res` set (no 56-byte `RestingNode`, no `RestingStore`, no `SlotRef` tags beyond
  the `RESTING_BIT` on the returned slot). Everything observable is kept: `resting_len`,
  `materialized_len`, `is_resting`, silent first present (no `changed` entry), queued instant frames
  (`pending_frame`, applied at the next present), promotion exactly where upstream promotes (animate
  to a non-base value, store tracks, rides, matched geometry, remove, trace, a moving parent), and the
  exit order of an unmounted subtree (active children, then resting children, then the node).
  `parent_slot` hints are ignored (the index is always used). Not kept: the memory saving,
  `reserve_resting` (a no-op), `estimated_bytes`.
- External slots (external.rs) are ported as a logical table: `slot_to_scene` (slot -> arena index) and
  `node_ext` (arena index -> slot), kept a bijection; `slot_raw` tags resting nodes with `RESTING_BIT`
  as upstream does. The by-slot queries used by the tests are ported (`contains_by_slot`,
  `is_resting_by_slot`, `phase_by_slot`, `presented_by_slot`, `is_presented_by_slot`, `exact_rect_by_slot`,
  `rest_by_slot`), and so are the mutators and getters `set_frame_by_slot`, `land_frame_by_slot`,
  `set_transition_by_slot`, `get_by_slot`, `is_resting_at_by_slot`, `is_pose_settled_by_slot`,
  `exact_x_f64_by_slot`, `exact_y_f64_by_slot` (each resolves the slot, then runs the NodeId method).
  Ported in step 58 (second run): the parent-origin query family
  (`ancestor_pose`, `presented_with_parent_origin`, `offscreen_rect_with_parent_origin`,
  `rigid_child_pose_with_parent_origin`, `presented_stationary_top_down` and their `_by_slot` forms) and
  `insert_presented_resting_with_slot` / `insert_implicit_resting`. Deviation: the parent-origin, parent-intent
  and parent-moving arguments are not taken; the arena holds every node's pose, so results are read from
  `rests` / `last` (the values upstream gives for consistent inputs). The fast-path internals
  (`LastPose`, `RestingNode` flags, snapped edge caches) have no counterpart. `insert_implicit_resting` restores
  `mutation_gen` and `presence_gen` after the lazy insert (no counter moves). Not ported: the panic tests
  (`set_external_slot(NONE)` aborts instead). Capacity (`shrink_to_live`, `estimated_bytes`,
  zero-capacity checks) has no counterpart.
- Parked subtrees (external.rs park/unpark) are ported: a parked root (`Node.parked`) is unlinked from the
  root/child lists, so the order walk skips its subtree; `parked_active_count` / `parked_resting_count` count
  roots; clocks of an active subtree freeze at 0 (`parked_clocks`), and its exiting nodes move to
  `parked_exiting` until unpark. Resting nodes keep a snapshot (`last`) here, while upstream derives a resting
  pose from its parent chain on each query. So park and unpark recompute the resting snapshot silently
  (`refresh_resting_subtree`), a never-presented node in a parked region is presented silently on the next
  present when its resting chain reaches a parked resting root or a presented active parent
  (`present_parked_silently`), and `presented` / `is_presented` read as unpresented while the nearest active
  ancestor is unpresented (`resting_chain_presented`). Verified by an op-script golden against upstream
  (see the golden_park driver).
- Compaction is `compact.mojo` (`shrink_to_live`). `changed_snapshot_limit` is ported (step 58.4, 2026-12-28: `changed_limit`,
  `changed_ids_`, `changed_truncated`, `push_changed`). Every node is an active node, which is what upstream's
  materialized nodes are; presented values are computed by the same `compute` arithmetic.
- `present` always walks `order` with `dirty` / `paint_dirty` / `cascades` flags (upstream's `dirty_all`
  path) instead of the sparse `dirty_slots` path; both produce the same `changed` list. `force_full_present`
  only disables the clean early exit.
- `frame()` returns a `FrameOutput` value (copies) rather than borrowed slices; typed calls take
  `Anim` (`Anim.from_spring(s)`) and `LayoutAnim` explicitly.
"""
from std.collections import Dict
from std.math import isfinite, isnan, nan, hypot, floor
from std.os import abort
from rune_motion.carry import Carry
from rune_motion.curve import Anim, Blend, Curve, Velocity
from rune_motion.props import NodeId, PropId, PropClass, Prop, BUILTIN_COUNT
from rune_motion.props import prop_OPACITY, prop_FRAME, prop_OFFSET, prop_SCALE, prop_ROTATION, prop_BLUR, prop_RADIUS
from rune_motion.props import prop_FILL, prop_MASK, prop_SCROLL, prop_PRESENCE, prop_TRAVEL, prop_PRESENCE_OPACITY
from rune_motion.scene_phase import *
from rune_motion.scene_types import *
from rune_motion.scene_storage_slab import PresenceSlot, PresenceSlab
from rune_motion.scene_intern import transition_key, TransitionTable, VisualTable
from rune_motion.scene_storage import HotTrackSlab, TrackRef, NO_SLOT, HOT_TRACK_MASK, COLD_TRACK_MASK
from rune_motion.scene_storage import hot_track_index, cold_track_key
from rune_motion.snap import SnapScale, snap_rect
from rune_motion.spring import Spring, SpringPair
from rune_motion.tokens import REFLOW
from rune_motion.store import AnimationStore, MotionEvent, TrackId, NONE
from rune_motion.trace import Intent, IntentRecord, MotionTrace, flags
from rune_motion.transition import Effect, Reveal, Transition, Edge
from rune_motion.value import Animatable, Color, Corners, F32, Rect, Sides, Transform, Vec2, Lanes, MAX_LANES
from rune_motion.value import lanes as value_lanes

comptime B = BUILTIN_COUNT
comptime PI32: Float32 = 3.1415927
comptime RESTING_BIT: UInt32 = UInt32(1) << 31


# ----------------------------------------------------------------------------------------------
# Small helpers

struct D(Copyable, ImplicitlyCopyable):
    """Dual number: value and its time derivative (exact root-space edges and velocities)."""
    var x: Float32
    var v: Float32

    def __init__(out self, x: Float32, v: Float32):
        self.x = x
        self.v = v

    @staticmethod
    def c(x: Float32) -> D:
        return D(x, 0.0)

    def add(self, o: D) -> D:
        return D(self.x + o.x, self.v + o.v)

    def sub(self, o: D) -> D:
        return D(self.x - o.x, self.v - o.v)

    def mul(self, o: D) -> D:
        return D(self.x * o.x, self.v * o.x + self.x * o.v)


def _dbits(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def _bits(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def is_default_anchor(a: Vec2) -> Bool:
    return _bits(a.x) == _bits(0.5) and _bits(a.y) == _bits(0.5)


def resolve_edge_frame(r: Rect) -> Tuple[Rect, Bool]:
    """`Rect::read_lanes(&r.edges())` once, returning `(display_frame, is_edge_frame)`."""
    var l = Lanes(0)
    var e = r.edges()
    for k in range(4):
        l[k] = e[k]
    var rt = Rect.read_lanes(l)
    var exact = _bits(rt.x) == _bits(r.x) and _bits(rt.y) == _bits(r.y) and _bits(rt.w) == _bits(r.w) and _bits(rt.h) == _bits(r.h)
    if exact:
        return (r, False)
    return (rt, True)


def rect_edges_roundtrip_exact(r: Rect) -> Bool:
    return not resolve_edge_frame(r)[1]


def edges_lanes(r: Rect) -> Lanes:
    var l = Lanes(0)
    var e = r.edges()
    for k in range(4):
        l[k] = e[k]
    return l


def shortest_angle_delta_f64(from_: Float64, to: Float64) -> Float64:
    var pi = Float64(PI32)
    var tau = 2.0 * pi
    var x = to - from_
    var d = x - floor(x / tau) * tau  # rem_euclid
    if d < 0.0:
        d += tau
    if d >= tau:
        d -= tau
    if d > pi:
        d -= tau
    return d


def shortest_angle_delta(from_: Float32, to: Float32) -> Float32:
    if not isfinite(from_) or not isfinite(to):
        return 0.0
    var d = Float32(shortest_angle_delta_f64(Float64(from_), Float64(to)))
    if d == -PI32:
        return PI32
    return d


def blend_rotation(from_: Float32, to: Float32, t: Float32) -> Float32:
    var ff = isfinite(from_)
    var tf = isfinite(to)
    if ff and tf:
        if not isfinite(t):
            return from_ if t < 0.0 and not isnan(t) else to
        if from_ == to or t == 1.0:
            return to
        if t == 0.0:
            return from_
        var from64 = Float64(from_)
        var to64 = Float64(to)
        var delta = shortest_angle_delta_f64(from64, to64)
        var out = Float32((to64 - delta) + delta * Float64(t))
        if isfinite(out):
            return out
        return from_ if t < 0.0 else to
    if (not ff) and tf:
        return to
    if ff and (not tf):
        return from_
    return 0.0


def axis_progress_velocity(s0: Float32, s1: Float32, e0: Float32, e1: Float32, v0: Float32, v1: Float32) -> Float32:
    var d0 = e0 - s0
    var d1 = e1 - s1
    var len2 = d0 * d0 + d1 * d1
    if len2 < 1e-6:
        return 0.0
    return (v0 * d0 + v1 * d1) / len2


@fieldwise_init
struct Path(Copyable, ImplicitlyCopyable):
    var start: Rect
    var end_local: Rect
    var origin: Vec2  # its parent's root-space target origin as the last frame drew it
    var start_rotation: Optional[Float32]


@fieldwise_init
struct Rest(Copyable, ImplicitlyCopyable):
    """Where a node comes to rest, accumulated in f64 across ancestors."""
    var origin_x: Float64
    var origin_y: Float64
    var rest_x: Float64
    var rest_y: Float64
    var w: Float32
    var h: Float32
    var moving: Bool

    @staticmethod
    def ZERO() -> Rest:
        return Rest(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, False)

    def rect(self) -> Rect:
        return Rect(Float32(self.rest_x), Float32(self.rest_y), self.w, self.h)


@fieldwise_init
struct AnimPair(Copyable):
    var enter: Anim
    var exit: Anim


struct Node(Copyable):
    var id: NodeId
    var parent: UInt32
    var first_child: UInt32
    var last_child: UInt32
    var next_sibling: UInt32
    var prev_sibling: UInt32
    var frame: Rect
    var opacity: Float32
    var transition: Int  # TransitionId into `Scene.transitions`
    var visual: Int  # VisualId into `Scene.visuals` (base radius and fill)
    var presence: PresenceSlot
    var generation: UInt32
    var track_mask: UInt16
    var hot_slot: UInt32  # index into `Scene.hot_tracks`, or NO_SLOT
    var alive: Bool
    var ride_trailing: Bool
    var dirty: Bool
    var paint_dirty: Bool
    var cascades: Bool
    var retiring: Bool
    var edge_frame: Bool
    var path: Optional[Path]
    var reveal: Optional[Reveal]
    var anchor: Vec2
    var ride_vertical: Float32
    var world: Rect
    var origin: Vec2
    var last: Optional[Presented]
    var cascaded_intent: UInt8
    var res: Bool  # lives in the logical resting tier (step 58)
    var pending_frame: Optional[Rect]  # queued instant frame of a presented resting node
    var parked: Bool  # root of a parked subtree (detached from the child lists; step 58)

    def __init__(
        out self,
        id: NodeId,
        parent: UInt32,
        frame: Rect,
        opacity: Float32,
        transition: Int,
        visual: Int,
        generation: UInt32,
    ):
        self.id = id
        self.parent = parent
        self.first_child = NONE
        self.last_child = NONE
        self.next_sibling = NONE
        self.prev_sibling = NONE
        self.frame = frame
        self.opacity = opacity
        self.transition = transition
        self.visual = visual
        self.presence = PresenceSlot.landed_identity()
        self.generation = generation
        self.track_mask = 0
        self.hot_slot = NO_SLOT
        self.alive = True
        self.ride_trailing = False
        self.dirty = False
        self.paint_dirty = False
        self.cascades = False
        self.retiring = False
        self.edge_frame = False
        self.path = Optional[Path]()
        self.reveal = Optional[Reveal]()
        self.anchor = Vec2(0.5, 0.5)
        self.ride_vertical = 0.0
        self.world = Rect.ZERO()
        self.origin = Vec2.ZERO()
        self.last = Optional[Presented]()
        self.cascaded_intent = 0
        self.res = False
        self.pending_frame = Optional[Rect]()
        self.parked = False

    def is_presented(self) -> Bool:
        return Bool(self.last)

    def has_path(self) -> Bool:
        return Bool(self.path)

    def has_ride_vertical(self) -> Bool:
        return self.ride_vertical != 0.0

    def display_frame(self) -> Rect:
        """Presented local frame when no `prop::FRAME` track is allocated (edge-lane reconstruction)."""
        if self.edge_frame:
            return Rect.read_lanes(edges_lanes(self.frame))
        return self.frame

    def parent_intent_bits(self) -> UInt32:
        if self.last:
            var f = self.last.value().flags
            return ((f >> 8) & 0xFF) | ((f >> 16) & 0xFF)
        return 0


@fieldwise_init
struct AncestorPose(Copyable, ImplicitlyCopyable):
    """resting/query.rs `AncestorPose`: root-space origin and rest in f64, cascaded intent, settled check."""
    var origin_x: Float64
    var origin_y: Float64
    var rest_x: Float64
    var rest_y: Float64
    var anc_moving: Bool
    var anc_intent: UInt32
    var settled_stationary: Bool
    var is_active: Bool
    var parent_id: NodeId


@fieldwise_init
struct OriginPresented(Copyable, ImplicitlyCopyable):
    """`(Presented, [origin_x64, origin_y64], child_anc_intent)`."""
    var presented: Presented
    var origin_x: Float64
    var origin_y: Float64
    var child_intent: UInt32


@fieldwise_init
struct OffscreenRect(Copyable, ImplicitlyCopyable):
    """`([left, top, right, bottom], [origin_x64, origin_y64], child_anc_intent)`."""
    var edges: SIMD[DType.float32, 4]
    var origin_x: Float64
    var origin_y: Float64
    var child_intent: UInt32


@fieldwise_init
struct RigidChildPose(Copyable, ImplicitlyCopyable):
    """resting/query.rs `RigidChildPose`."""
    var rect: Rect
    var anchor: Vec2
    var opacity: Float32
    var radius: Corners
    var fill: Color
    var flags: UInt32
    var has_rest: Bool
    var is_resting: Bool


@fieldwise_init
struct RigidOrigin(Copyable, ImplicitlyCopyable):
    """`(RigidChildPose, [origin_x64, origin_y64], child_anc_intent, child_anc_moving)`."""
    var pose: RigidChildPose
    var origin_x: Float64
    var origin_y: Float64
    var child_intent: UInt32
    var anc_moving: Bool


@fieldwise_init
struct StationaryPose(Copyable, ImplicitlyCopyable):
    """`(Presented, [origin_x64, origin_y64], [w, h])`."""
    var presented: Presented
    var origin_x: Float64
    var origin_y: Float64
    var w: Float32
    var h: Float32


def _same_parent(a: Optional[NodeId], b: Optional[NodeId]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    return a.value().v == b.value().v


@fieldwise_init
struct FrameOutput(Copyable):
    """One frame's output."""
    var changed: List[Presented]  # nodes whose presented values changed, parents before children
    var exited: List[NodeId]  # nodes whose exit settled this frame
    var events: List[MotionEvent]
    var animating: Bool  # anything still moving? If not, the display link can pause


def _take_node_id(mut ids: List[NodeId], id: NodeId) -> Bool:
    """Swap-removes the first `id` from `ids`; False when it is not there (upstream swap_remove)."""
    for k in range(len(ids)):
        if ids[k] == id:
            ids[k] = ids[len(ids) - 1]
            _ = ids.pop()
            return True
    return False


def _is_self_only(p: PropId) -> Bool:
    """A change to `p` shows on its node alone (fill, radius, custom properties)."""
    return p == prop_FILL().id or p == prop_RADIUS().id or p.v >= 64


# ----------------------------------------------------------------------------------------------


struct Scene(Movable):
    """The render thread's animated tree."""
    var store: AnimationStore
    var nodes: List[Node]
    var rests: List[Rest]
    var hot_tracks: HotTrackSlab
    var cold_tracks: Dict[UInt64, TrackId]
    var free: List[UInt32]
    var presences: PresenceSlab
    var transitions: TransitionTable
    var visuals: VisualTable
    var index: Dict[UInt64, UInt32]
    var root_head: UInt32
    var root_tail: UInt32
    var order: List[UInt32]
    var order_pos: List[UInt32]
    var order_dirty: Bool
    var any_dirty: Bool
    var out: List[Presented]
    var paint_changed_: List[NodeId]
    var origin_moved_: List[NodeId]
    var late: List[Presented]
    var exiting_: List[NodeId]
    var exited: Carry[NodeId]
    var to_remove: List[UInt32]
    var travelling: List[UInt32]
    var presented_scale: Float32
    var presented_snap: SnapScale
    var trace: Optional[MotionTrace]
    var intents: List[IntentRecord]
    var handovers: List[Handover]
    var transition_motion: Dict[UInt64, AnimPair]
    var transition_opacity_motion: Dict[UInt64, AnimPair]
    var presence_opacity_tracks: Dict[UInt64, TrackId]
    var keep: Bool
    var mutation_gen_: UInt64
    var presence_gen_: UInt64
    var present_gen_: UInt64
    var store_mut_gen_: UInt64
    var frame_land_gen_: UInt64
    var resting_live: Int
    var pending_slots: List[UInt32]
    var slot_to_scene: List[UInt32]  # external slot -> arena index (NONE if unbound)
    var node_ext: Dict[UInt32, UInt32]  # arena index -> external slot (inverse of slot_to_scene)
    var parked_active_count: Int  # parked roots that were active when parked (upstream parked_active_count)
    var parked_resting_count: Int  # parked roots that were resting when parked
    var parked_clocks: Dict[UInt64, Float32]  # node id -> time scale saved when its clock was frozen
    var parked_exiting: List[NodeId]  # exiting nodes hidden from `exiting()` while parked
    # changed_snapshot_limit (port 2026-12-28, step 58.4): None keeps every snapshot in `out`.
    var changed_limit: Optional[Int]
    var changed_ids_: List[NodeId]  # every emitted id while a limit is set or the frame was truncated
    var changed_truncated: Bool  # a snapshot was omitted from `out` by the limit on this frame
    # frame.rs test hook: walk the whole order even when nothing is dirty (the reference scene of the
    # sparse-versus-full-walk tests).
    var force_full_present: Bool

    def __init__(out self):
        self.store = AnimationStore()
        self.nodes = List[Node]()
        self.rests = List[Rest]()
        self.hot_tracks = HotTrackSlab()
        self.cold_tracks = Dict[UInt64, TrackId]()
        self.free = List[UInt32]()
        self.presences = PresenceSlab()
        self.transitions = TransitionTable()
        self.visuals = VisualTable()
        self.index = Dict[UInt64, UInt32]()
        self.root_head = NONE
        self.root_tail = NONE
        self.order = List[UInt32]()
        self.order_pos = List[UInt32]()
        self.order_dirty = False
        self.any_dirty = False
        self.out = List[Presented]()
        self.paint_changed_ = List[NodeId]()
        self.origin_moved_ = List[NodeId]()
        self.late = List[Presented]()
        self.exiting_ = List[NodeId]()
        self.exited = Carry[NodeId]()
        self.to_remove = List[UInt32]()
        self.travelling = List[UInt32]()
        self.presented_scale = 2.0
        self.presented_snap = SnapScale.new(2.0)
        self.trace = Optional[MotionTrace]()
        self.intents = List[IntentRecord]()
        self.handovers = List[Handover]()
        self.transition_motion = Dict[UInt64, AnimPair]()
        self.transition_opacity_motion = Dict[UInt64, AnimPair]()
        self.presence_opacity_tracks = Dict[UInt64, TrackId]()
        self.keep = False
        self.mutation_gen_ = 0
        self.presence_gen_ = 0
        self.present_gen_ = 0
        self.store_mut_gen_ = 0
        self.frame_land_gen_ = 0
        self.resting_live = 0
        self.pending_slots = List[UInt32]()
        self.slot_to_scene = List[UInt32]()
        self.node_ext = Dict[UInt32, UInt32]()
        self.parked_active_count = 0
        self.parked_resting_count = 0
        self.parked_clocks = Dict[UInt64, Float32]()
        self.parked_exiting = List[NodeId]()
        self.changed_limit = Optional[Int]()
        self.changed_ids_ = List[NodeId]()
        self.changed_truncated = False
        self.force_full_present = False

    # ------------------------------------------------------------------------------------------
    # external.rs: external slots (caller-owned dense indices bound to nodes)

    def slot_raw(self, slot: UInt32) -> UInt32:
        """Raw handle bound to `slot`: the arena index, tagged with `RESTING_BIT` while the node is
        resting, or `NONE` when unbound or out of range."""
        if slot == NONE or Int(slot) >= len(self.slot_to_scene):
            return NONE
        var idx = self.slot_to_scene[Int(slot)]
        if idx == NONE:
            return NONE
        if self.nodes[Int(idx)].res:
            return idx | RESTING_BIT
        return idx

    def external_slot_of(self, id: NodeId) -> Optional[UInt32]:
        """The external slot bound to `id`, or None when `id` is absent or unbound."""
        var s = self.slot(id)
        if not s:
            return Optional[UInt32]()
        var e = self.node_ext.get(UInt32(s.value()))
        if e:
            return Optional[UInt32](e.value())
        return Optional[UInt32]()

    def external_slot_id(self, slot: UInt32) -> Optional[NodeId]:
        """The NodeId bound to `slot`, or None when unbound."""
        var raw = self.slot_raw(slot)
        if raw == NONE:
            return Optional[NodeId]()
        return Optional[NodeId](self.nodes[Int(raw & ~RESTING_BIT)].id)

    def set_external_slot(mut self, id: NodeId, slot: UInt32):
        """Binds `slot` to `id` (replacing any earlier binding of either). An absent `id` clears `slot`.
        Upstream panics on `slot == NONE`; here that aborts."""
        if slot == NONE:
            abort("external slot cannot be SCENE_NONE")
        var s = self.slot(id)
        if not s:
            self.clear_external_slot(slot)
            return
        self.bind_external_slot(UInt32(s.value()), slot)

    def clear_external_slot(mut self, slot: UInt32):
        """Removes any binding at `slot`. No-op for `NONE`, out of range, or unbound slots."""
        if slot == NONE or Int(slot) >= len(self.slot_to_scene):
            return
        var prev = self.slot_to_scene[Int(slot)]
        if prev == NONE:
            return
        self.slot_to_scene[Int(slot)] = NONE
        _ = self.node_ext.pop(prev, NONE)

    def bind_external_slot(mut self, idx: UInt32, slot: UInt32):
        """`bind_raw_external_slot`: unbinds the slot's previous node and the node's previous slot,
        then binds `idx` to `slot`, keeping the two maps a bijection."""
        var ext = Int(slot)
        if ext < len(self.slot_to_scene) and self.slot_to_scene[ext] == idx:
            return
        if ext < len(self.slot_to_scene):
            var prev = self.slot_to_scene[ext]
            if prev != NONE:
                self.slot_to_scene[ext] = NONE
                _ = self.node_ext.pop(prev, NONE)
        var prev_ext = self.node_ext.get(idx)
        if prev_ext:
            var pe = Int(prev_ext.value())
            if pe < len(self.slot_to_scene):
                self.slot_to_scene[pe] = NONE
        if ext >= len(self.slot_to_scene):
            var add = ext + 1 - len(self.slot_to_scene)
            for _ in range(add):
                self.slot_to_scene.append(NONE)
        self.slot_to_scene[ext] = idx
        self.node_ext[idx] = slot

    def clear_node_ext(mut self, idx: UInt32):
        """Called when arena node `idx` is freed: its external binding goes with it."""
        var e = self.node_ext.pop(idx, NONE)
        if e != NONE and Int(e) < len(self.slot_to_scene):
            self.slot_to_scene[Int(e)] = NONE

    def insert_lazy_resting_with_slot(
        mut self,
        ext_slot: UInt32,
        id: NodeId,
        parent: Optional[NodeId],
        parent_slot: Optional[UInt32],
        frame: Rect,
        opacity: Float32,
        radius: Corners,
        fill: Color,
        transition: Optional[Transition],
        ride_trailing: Bool,
        ride_vertical: Float32,
    ) -> UInt32:
        """`insert_lazy_resting`, then binds the new node to `ext_slot`. Upstream panics on `NONE`."""
        if ext_slot == NONE:
            abort("external slot cannot be SCENE_NONE")
        var raw = self.insert_lazy_resting(
            id, parent, parent_slot, frame, opacity, radius, fill, transition, ride_trailing, ride_vertical
        )
        if raw != NONE:
            self.bind_external_slot(raw & ~RESTING_BIT, ext_slot)
        return raw

    def remap_external_slots(mut self, remap: List[UInt32], new_len: Int):
        """`remap_external_slots`: entry `old -> remap[old]` moves each bound slot; entries that are
        `NONE` or `>= new_len` drop their binding (the node stays mounted). Identity and empty maps
        are no-ops when nothing needs to move; with no surviving entry every binding is cleared."""
        var old_len = len(self.slot_to_scene)
        if old_len == 0:
            return
        if len(remap) == 0 and new_len >= old_len:
            return
        var identity = len(remap) >= old_len and new_len >= old_len
        if identity:
            for i in range(old_len):
                if remap[i] != UInt32(i):
                    identity = False
                    break
        if identity:
            return
        var next_len = 0
        if new_len > 0:
            for old in range(old_len):
                if self.slot_to_scene[old] == NONE:
                    continue
                if old < len(remap):
                    var new = remap[old]
                    if new != NONE and Int(new) < new_len:
                        next_len = max(next_len, Int(new) + 1)
        var old_slots = self.slot_to_scene.copy()
        self.slot_to_scene = List[UInt32]()
        if next_len == 0:
            self.node_ext = Dict[UInt32, UInt32]()
            return
        var nxt = List[UInt32]()
        for _ in range(next_len):
            nxt.append(NONE)
        for old in range(old_len):
            var raw = old_slots[old]
            if raw == NONE:
                continue
            var new = NONE
            if old < len(remap):
                new = remap[old]
            if new != NONE and Int(new) < new_len:
                var evicted = nxt[Int(new)]
                if evicted != NONE:
                    _ = self.node_ext.pop(evicted, NONE)
                nxt[Int(new)] = raw
                self.node_ext[raw] = new
            else:
                _ = self.node_ext.pop(raw, NONE)
        self.slot_to_scene = nxt^

    def contains_by_slot(self, slot: UInt32) -> Bool:
        return self.slot_raw(slot) != NONE

    def is_resting_by_slot(self, slot: UInt32) -> Bool:
        var raw = self.slot_raw(slot)
        return raw != NONE and (raw & RESTING_BIT) != 0

    def phase_by_slot(self, slot: UInt32) -> Optional[Phase]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Phase]()
        return self.phase(id.value())

    def presented_by_slot(self, slot: UInt32) -> Optional[Presented]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Presented]()
        return self.presented(id.value())

    def is_presented_by_slot(self, slot: UInt32) -> Bool:
        var p = self.presented_by_slot(slot)
        return Bool(p)

    def exact_rect_by_slot(self, slot: UInt32) -> Optional[Rect]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Rect]()
        return self.exact_rect(id.value())

    def rest_by_slot(self, slot: UInt32) -> Optional[Rect]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Rect]()
        return self.rest(id.value())

    # ------------------------------------------------------------------------------------------
    # external.rs: parked subtrees. A parked root is unlinked from the root/child lists (so the
    # order walk skips its subtree), its clocks are frozen at 0 and its exiting nodes are hidden.

    def has_parked(self) -> Bool:
        return self.parked_active_count != 0 or self.parked_resting_count != 0

    def is_in_parked(self, i: Int) -> Bool:
        """True when arena node `i` is a parked root or descends from one."""
        if not self.has_parked():
            return False
        var k = i
        while True:
            if self.nodes[k].parked:
                return True
            var par = self.nodes[k].parent
            if par == NONE:
                return False
            k = Int(par)

    def is_descendant_or_self(self, a: Int, root: Int) -> Bool:
        """True when `a` is `root` or lies below it (cycle guard for unpark)."""
        var k = a
        while True:
            if k == root:
                return True
            var par = self.nodes[k].parent
            if par == NONE:
                return False
            k = Int(par)

    def is_parked_id(self, id: NodeId) -> Bool:
        var s = self.slot(id)
        return Bool(s) and self.is_in_parked(s.value())

    def is_parked_slot(self, slot: UInt32) -> Bool:
        var raw = self.slot_raw(slot)
        if raw == NONE:
            return False
        return self.is_in_parked(Int(raw & ~RESTING_BIT))

    def unmount_parked_slot(mut self, slot: UInt32) -> Bool:
        """Unmounts the parked node bound to `slot`; False when it is not parked."""
        if not self.is_parked_slot(slot):
            return False
        var id = self.external_slot_id(slot)
        if not id:
            return False
        self.unmount(id.value())
        return True

    def unmount_parked_id(mut self, id: NodeId) -> Bool:
        if not self.is_parked_id(id):
            return False
        self.unmount(id)
        return True

    def freeze_parked_node_clock(mut self, id: NodeId):
        var prev = self.store.node_time_scale(id)
        if prev != 0.0:
            if id.v not in self.parked_clocks:
                self.parked_clocks[id.v] = prev
            self.store.set_node_time_scale(id, 0.0)

    def suspend_active_subtree(mut self, root: Int):
        """Freezes the clocks of `root`'s subtree and moves its exiting nodes to `parked_exiting`."""
        var stack = List[UInt32]()
        stack.append(UInt32(root))
        while len(stack) > 0:
            var i = Int(stack.pop())
            var id = self.nodes[i].id
            if self.store.has_node_tracks(id):
                self.freeze_parked_node_clock(id)
            if len(self.exiting_) > 0 and self.presence_exiting(i):
                if _take_node_id(self.exiting_, id):
                    self.parked_exiting.append(id)
            var c = self.nodes[i].first_child
            while c != NONE:
                stack.append(c)
                c = self.nodes[Int(c)].next_sibling

    def resume_active_subtree(mut self, root: Int, still_parked: Bool):
        """Undoes `suspend_active_subtree` (when not still parked) and re-marks the subtree dirty."""
        var stack = List[UInt32]()
        stack.append(UInt32(root))
        while len(stack) > 0:
            var i = Int(stack.pop())
            var id = self.nodes[i].id
            if not still_parked:
                if id.v in self.parked_clocks:
                    var prev = self.parked_clocks.pop(id.v, Float32(1.0))
                    self.store.set_node_time_scale(id, prev)
                if len(self.parked_exiting) > 0 and self.presence_exiting(i):
                    if _take_node_id(self.parked_exiting, id):
                        self.exiting_.append(id)
            var was_dirty = self.nodes[i].dirty
            var was_paint = self.nodes[i].paint_dirty
            self.nodes[i].dirty = False
            self.nodes[i].paint_dirty = False
            if still_parked:
                if i == root or was_dirty:
                    self.nodes[i].dirty = True
                elif was_paint:
                    self.nodes[i].paint_dirty = True
            else:
                if i == root or was_dirty:
                    self.mark_dirty(i)
                elif was_paint:
                    self.any_dirty = True
                    self.nodes[i].paint_dirty = True
            var c = self.nodes[i].first_child
            while c != NONE:
                stack.append(c)
                c = self.nodes[Int(c)].next_sibling

    def refresh_resting_node(mut self, i: Int, first_present: Bool):
        """Recomputes the placement of resting node `i` (its origin and rest, which its children read).
        The snapshot is replaced when `i` was presented, or when `first_present` is set."""
        var reduced = self.store.reduced_motion()
        var scale = self.store.pixel_scale()
        var was_presented = Bool(self.nodes[i].last)
        var p = self.compute(i, scale, reduced, True, False)
        if was_presented or first_present:
            self.nodes[i].last = Optional[Presented](p^)

    def refresh_resting_subtree(mut self, root: Int, first_present: Bool):
        """Recomputes the presented snapshot of resting node `root` and its resting descendants, silently,
        under their current parents. Upstream derives a resting node's presented pose from its parent
        chain on every query, so attaching or detaching a subtree changes that pose at once. The resting
        ancestors above `root` are placed first, top-down, since the pose reads their origins. A node that
        was never presented is presented only when `first_present` (the silent first present)."""
        var chain = List[UInt32]()
        var k = root
        while True:
            var par = self.nodes[k].parent
            if par == NONE or not self.nodes[Int(par)].res:
                break
            chain.append(par)
            k = Int(par)
        var q = len(chain) - 1
        while q >= 0:
            self.refresh_resting_node(Int(chain[q]), False)
            q -= 1
        var stack = List[UInt32]()
        stack.append(UInt32(root))
        while len(stack) > 0:
            var i = Int(stack.pop())
            if self.nodes[i].res:
                self.refresh_resting_node(i, first_present)
            var c = self.nodes[i].first_child
            while c != NONE:
                stack.append(c)
                c = self.nodes[Int(c)].next_sibling

    def present_parked_silently(mut self):
        """Upstream presents a never-presented resting node on the next frame even while it is parked, silently
        (no `changed` entry), when its resting chain reaches a parked resting root."""
        if not self.has_parked():
            return
        for i in range(len(self.nodes)):
            if not (self.nodes[i].alive and self.nodes[i].res and not self.nodes[i].is_presented()):
                continue
            if not self.is_in_parked(i):
                continue
            var top = i
            while True:
                var par = self.nodes[top].parent
                if par == NONE or not self.nodes[Int(par)].res:
                    break
                top = Int(par)
            # Upstream presents it when the resting chain reaches a parked resting root, or when the active
            # parent above the chain was presented. Below a never-presented parked active root it stays unpresented.
            var par_top = self.nodes[top].parent
            var presents = (self.nodes[top].parked and self.nodes[top].res) or (
                par_top != NONE and not self.nodes[Int(par_top)].res and self.nodes[Int(par_top)].is_presented()
            )
            if presents:
                self.refresh_resting_subtree(top, True)

    def park_subtree(mut self, slot: UInt32) -> Bool:
        """Detaches the subtree rooted at `slot` without unmounting it. False when `slot` is unbound or
        already inside a parked subtree. Active roots freeze their clocks and hide their exiting nodes."""
        var raw = self.slot_raw(slot)
        if raw == NONE:
            return False
        var i = Int(raw & ~RESTING_BIT)
        if not self.nodes[i].alive or self.is_in_parked(i):
            return False
        var was_res = self.nodes[i].res
        self.unlink_active_node(i)
        self.nodes[i].parked = True
        self.order_dirty = True
        if was_res:
            self.parked_resting_count += 1
            self.refresh_resting_subtree(i, False)
        else:
            self.parked_active_count += 1
            if self.store.track_len() > 0 or len(self.exiting_) > 0:
                self.suspend_active_subtree(i)
        return True

    def unpark_subtree(mut self, slot: UInt32, parent_slot: Optional[UInt32]) -> Bool:
        """Re-attaches the parked root at `slot` under `parent_slot` (a scene root when None or unbound).
        A resting parent is promoted first. False when `slot` is unbound, not a parked root, or the new
        parent would make a cycle."""
        var raw = self.slot_raw(slot)
        if raw == NONE:
            return False
        var i = Int(raw & ~RESTING_BIT)
        if not self.nodes[i].alive or not self.nodes[i].parked:
            return False
        var was_res = self.nodes[i].res
        var parent = NONE
        if parent_slot:
            var praw = self.slot_raw(parent_slot.value())
            if praw != NONE:
                var pi = Int(praw & ~RESTING_BIT)
                if not self.nodes[pi].alive or self.is_descendant_or_self(pi, i):
                    return False
                # An active root keeps its active ancestors: a resting parent is promoted first.
                if self.nodes[pi].res and not was_res:
                    self.promote(pi)
                parent = UInt32(pi)
        self.nodes[i].parked = False
        if was_res:
            self.parked_resting_count -= 1
        else:
            self.parked_active_count -= 1
        self.link_active_child(UInt32(i), parent)
        self.order_dirty = True
        if was_res:
            self.refresh_resting_subtree(i, False)
            # A presented resting root keeps its pose until the next present: queue its current frame.
            if self.nodes[i].is_presented() and not self.nodes[i].pending_frame:
                self.nodes[i].pending_frame = Optional[Rect](self.nodes[i].frame)
                self.pending_slots.append(UInt32(i))
        else:
            var still = self.is_in_parked(i)
            self.resume_active_subtree(i, still)
        return True

    # Direct-index mutators and getters (upstream `*_by_slot`): the slot is resolved once, then the
    # NodeId method runs. An unbound or out-of-range slot is a no-op (or None / false).

    def set_frame_by_slot(mut self, slot: UInt32, frame: Rect, anim: LayoutAnim):
        var id = self.external_slot_id(slot)
        if id:
            self.set_frame(id.value(), frame, anim)

    def land_frame_by_slot(mut self, slot: UInt32, frame: Rect):
        var id = self.external_slot_id(slot)
        if id:
            self.land_frame(id.value(), frame)

    def set_transition_by_slot(mut self, slot: UInt32, transition: Transition):
        var id = self.external_slot_id(slot)
        if id:
            self.set_transition(id.value(), transition)

    def get_by_slot[T: Animatable](self, slot: UInt32, prop: Prop[T]) -> Optional[T]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[T]()
        return self.get(id.value(), prop)

    def is_resting_at_by_slot(self, slot: UInt32, frame: Rect) -> Bool:
        var id = self.external_slot_id(slot)
        return Bool(id) and self.is_resting_at(id.value(), frame)

    def is_pose_settled_by_slot(self, slot: UInt32) -> Bool:
        var id = self.external_slot_id(slot)
        return Bool(id) and self.is_pose_settled(id.value())

    def exact_x_f64_by_slot(self, slot: UInt32) -> Optional[Float64]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Float64]()
        return self.exact_x_f64(id.value())

    def exact_y_f64_by_slot(self, slot: UInt32) -> Optional[Float64]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[Float64]()
        return self.exact_y_f64(id.value())

    # ------------------------------------------------------------------------------------------
    # tree.rs: queries

    def contains(self, id: NodeId) -> Bool:
        return id.v in self.index

    def slot(self, id: NodeId) -> Optional[Int]:
        var s = self.index.get(id.v)
        if s:
            return Optional[Int](Int(s.value()))
        return Optional[Int]()

    def phase(self, id: NodeId) -> Optional[Phase]:
        var s = self.slot(id)
        if not s:
            return Optional[Phase]()
        return Optional[Phase](self.presence_public(s.value()))

    def presence_scales(self, id: NodeId) -> Bool:
        """Whether `id`'s presence looks scale the node (false under Reduce Motion)."""
        if self.store.reduced_motion():
            return False
        var s = self.slot(id)
        if not s:
            return False
        var p = self.presence_of(s.value())
        return abs(p.at0[1] - 1.0) > 1e-5 or abs(p.at1[1] - 1.0) > 1e-5

    def active_presence_blur(self, id: NodeId) -> Float32:
        """Maximum blur sigma carried by an entering or exiting presence transition."""
        if self.store.reduced_motion():
            return 0.0
        var s = self.slot(id)
        if not s:
            return 0.0
        var i = s.value()
        var ph = self.presence_public(i)
        if not (ph.is_entering() or ph.is_exiting()):
            return 0.0
        var p = self.presence_of(i)
        return max(max(p.at0[6], p.at1[6]), Float32(0.0))

    def exiting(self) -> List[NodeId]:
        return self.exiting_.copy()

    def resting_chain_presented(self, i: Int) -> Bool:
        """Upstream `resting_is_presented`: a resting node reads as presented only when the nearest active
        ancestor above its resting chain is presented (its own snapshot is kept while hidden)."""
        var k = i
        while True:
            var par = self.nodes[k].parent
            if par == NONE:
                return True
            if not self.nodes[Int(par)].res:
                return self.nodes[Int(par)].is_presented()
            k = Int(par)

    def presented(self, id: NodeId) -> Optional[Presented]:
        var s = self.slot(id)
        if not s:
            return Optional[Presented]()
        if self.nodes[s.value()].res and not self.resting_chain_presented(s.value()):
            return Optional[Presented]()
        return self.nodes[s.value()].last.copy()

    def is_presented(self, id: NodeId) -> Bool:
        var s = self.slot(id)
        if not s:
            return False
        if self.nodes[s.value()].res and not self.resting_chain_presented(s.value()):
            return False
        return self.nodes[s.value()].is_presented()

    def exact_rect(self, id: NodeId) -> Optional[Rect]:
        var s = self.slot(id)
        if not s:
            return Optional[Rect]()
        ref n = self.nodes[s.value()]
        if n.is_presented():
            return Optional[Rect](Rect(n.origin.x, n.origin.y, n.world.w, n.world.h))
        return Optional[Rect]()

    def rest(self, id: NodeId) -> Optional[Rect]:
        """The rect the node comes to rest at once every track reaches its target, snapped like
        `Presented.rect`, while that differs from where it is."""
        var s = self.slot(id)
        if not s:
            return Optional[Rect]()
        var i = s.value()
        var r = self.rests[i]
        if not r.moving:
            return Optional[Rect]()
        ref n = self.nodes[i]
        var shown = Rect(n.origin.x, n.origin.y, n.world.w, n.world.h)
        var target = self.presented_snap.snap_rect(r.rect())
        if target != self.presented_snap.snap_rect(shown):
            return Optional[Rect](target)
        return Optional[Rect]()

    def exact_x_f64(self, id: NodeId) -> Optional[Float64]:
        var s = self.slot(id)
        if s and self.is_presented(id):
            return Optional[Float64](self.rests[s.value()].origin_x)
        return Optional[Float64]()

    def exact_y_f64(self, id: NodeId) -> Optional[Float64]:
        var s = self.slot(id)
        if s and self.is_presented(id):
            return Optional[Float64](self.rests[s.value()].origin_y)
        return Optional[Float64]()

    def exact_rest(self, id: NodeId) -> Optional[Rect]:
        var s = self.slot(id)
        if s and self.rests[s.value()].moving:
            return Optional[Rect](self.rests[s.value()].rect())
        return Optional[Rect]()

    def exact_rest_y_f64(self, id: NodeId) -> Optional[Float64]:
        var s = self.slot(id)
        if s and self.rests[s.value()].moving:
            return Optional[Float64](self.rests[s.value()].rest_y)
        return Optional[Float64]()

    def anchor_frac(self, id: NodeId) -> Optional[Vec2]:
        var s = self.slot(id)
        if s:
            return Optional[Vec2](self.nodes[s.value()].anchor)
        return Optional[Vec2]()

    def world(self, id: NodeId) -> Optional[Rect]:
        """Root-space layout rect this frame (without own offset or presence offset), snapped."""
        var s = self.slot(id)
        if not s:
            return Optional[Rect]()
        return Optional[Rect](snap_rect(self.nodes[s.value()].world, self.store.pixel_scale()))

    def len(self) -> Int:
        return len(self.index)

    def is_empty(self) -> Bool:
        return len(self.index) == 0

    def mutation_gen(self) -> UInt64:
        return self.mutation_gen_

    def presence_gen(self) -> UInt64:
        return self.presence_gen_

    def present_gen(self) -> UInt64:
        return self.present_gen_

    def frame_land_gen(self) -> UInt64:
        return self.frame_land_gen_

    def store_mut_gen(self) -> UInt64:
        return self.store_mut_gen_

    # ------------------------------------------------------------------------------------------
    # dirty propagation

    def mark_dirty(mut self, i: Int):
        if not self.nodes[i].alive:
            return
        self.any_dirty = True
        self.nodes[i].dirty = True

    def mark_changed(mut self, i: Int, p: PropId):
        if not self.nodes[i].alive:
            return
        self.any_dirty = True
        if _is_self_only(p):
            self.nodes[i].paint_dirty = True
        else:
            self.nodes[i].dirty = True

    def mark_all_dirty(mut self, include_resting: Bool = False):
        """Marks every active node dirty. Resting nodes follow only a change of the presented pixel
        scale (`present_dirty`), as upstream's `emit_resting_on_scale_change`."""
        var any = self.any_dirty
        for i in range(len(self.nodes)):
            if self.nodes[i].alive and (include_resting or not self.nodes[i].res):
                self.nodes[i].dirty = True
                any = True
        self.any_dirty = any

    # ------------------------------------------------------------------------------------------
    # presence helpers (storage/slab.rs)

    def presence_of(self, i: Int) -> Presence:
        """Decodes node `i`'s `PresenceSlot` (slab.rs `phase_step_parts` state read)."""
        ref slot = self.nodes[i].presence
        if slot.is_active():
            return self.presences.get(slot.idx)
        if slot == PresenceSlot.landed_identity():
            return Presence.LANDED()
        return Presence(PKind.Present, fx_of(self.node_transition(i).insertion.kit_rules(False)), fx_id())

    def classify_landed_presence(self, state: Presence, i: Int) -> Optional[PresenceSlot]:
        """slab.rs `classify_landed_presence_parts`: the landed slot `state` compacts to, if any."""
        if state.kind != PKind.Present or not fx_bits_eq(state.at1, fx_id()):
            return Optional[PresenceSlot]()
        if fx_bits_eq(state.at0, fx_id()):
            return Optional[PresenceSlot](PresenceSlot.landed_identity())
        var trans_fx = fx_of(self.node_transition(i).insertion.kit_rules(False))
        if fx_bits_eq(state.at0, trans_fx):
            return Optional[PresenceSlot](PresenceSlot.landed_transition())
        # A settled entrance whose mount-time opacity and/or transient blur were suppressed still
        # compacts back to `LandedTransition`.
        var suppressed = trans_fx
        var changed = False
        if state.at0[0] == 1.0 and trans_fx[0] < 1.0:
            suppressed[0] = 1.0
            changed = True
        if state.at0[6] == 0.0 and trans_fx[6] > 0.0:
            suppressed[6] = 0.0
            changed = True
        if changed and fx_bits_eq(state.at0, suppressed):
            return Optional[PresenceSlot](PresenceSlot.landed_transition())
        return Optional[PresenceSlot]()

    def set_presence(mut self, i: Int, state: Presence):
        """slab.rs `set_presence_value_parts`: stores `state` landed inline or in the slab."""
        var landed = self.classify_landed_presence(state, i)
        var cur = self.nodes[i].presence
        if landed:
            if cur.is_active():
                self.presences.free_slot(cur.idx)
            self.nodes[i].presence = landed.value()
        elif cur.is_active():
            self.presences.set(cur.idx, state)
        else:
            self.nodes[i].presence = PresenceSlot.active(self.presences.alloc(state))

    def release_presence_slot(mut self, i: Int):
        var cur = self.nodes[i].presence
        if cur.is_active():
            self.presences.free_slot(cur.idx)
        self.nodes[i].presence = PresenceSlot.landed_identity()

    def presence_entering(self, i: Int) -> Bool:
        ref slot = self.nodes[i].presence
        return slot.is_active() and self.presences.get(slot.idx).entering()

    def presence_exiting(self, i: Int) -> Bool:
        ref slot = self.nodes[i].presence
        return slot.is_active() and self.presences.get(slot.idx).exiting()

    def presence_resting(self, i: Int) -> Bool:
        ref slot = self.nodes[i].presence
        if not slot.is_active():
            return True
        return self.presences.get(slot.idx).resting()

    def presence_public(self, i: Int) -> Phase:
        ref slot = self.nodes[i].presence
        if not slot.is_active():
            return Phase.Present()
        match self.presences.get(slot.idx).kind:
            case PKind.Present:
                return Phase.Present()
            case PKind.Entering:
                return Phase.Entering()
            case PKind.Exiting:
                return Phase.Exiting(self.nodes[i].generation)

    def presence_pair(self, i: Int) -> Tuple[Fx, Fx]:
        var p = self.presence_of(i)
        return (p.at0, p.at1)

    def sample_presence_fx(self, i: Int, p_spatial: Float32, p_fx: Float32, reduced: Bool) -> Fx:
        ref slot = self.nodes[i].presence
        if slot.is_active():
            var p = self.presences.get(slot.idx)
            return sample_fx_split(p.at0, p.at1, p_spatial, p_fx, reduced)
        if slot == PresenceSlot.landed_identity():
            return fx_id()
        if p_spatial == 1.0 and p_fx == 1.0:
            return fx_id()
        var at0 = fx_of(self.node_transition(i).insertion.kit_rules(False))
        return sample_fx_split(at0, fx_id(), p_spatial, p_fx, reduced)

    def phase_step(mut self, i: Int, var event: Event) -> List[Act]:
        """Moves node `i`'s presence one event on and returns the acts to carry out."""
        var state = self.presence_of(i)
        var generation = self.nodes[i].generation
        var was_kind = state.kind
        var was_exiting = state.exiting()
        var acts = step(state, generation, event^)
        self.nodes[i].generation = generation
        if state.kind != was_kind:
            self.presence_gen_ += 1
        var now_exiting = state.exiting()
        var id = self.nodes[i].id
        if (not was_exiting) and now_exiting:
            self.exiting_.append(id)
        elif was_exiting and (not now_exiting):
            for k in range(len(self.exiting_)):
                if self.exiting_[k] == id:
                    self.exiting_[k] = self.exiting_[len(self.exiting_) - 1]
                    _ = self.exiting_.pop()
                    break
        self.set_presence(i, state)
        return acts^

    # ------------------------------------------------------------------------------------------
    # node tracks (storage.rs)

    def node_track(self, i: Int, p: PropId) -> Optional[TrackId]:
        """storage.rs `node_track`: hot props read the node's `HotTrackSlab` slot, cold built-ins the
        `cold_tracks` map (gated by `track_mask`)."""
        if Int(p.v) >= B:
            return Optional[TrackId]()
        var h = hot_track_index(Int(p.v))
        if h >= 0:
            var slot = self.nodes[i].hot_slot
            if slot == NO_SLOT:
                return Optional[TrackId]()
            var r = self.hot_tracks.get(slot, h)
            if r:
                return Optional[TrackId](TrackId(r.value().index, r.value().generation))
            return Optional[TrackId]()
        if (self.nodes[i].track_mask & (UInt16(1) << p.v)) == 0:
            return Optional[TrackId]()
        return self.cold_tracks.get(cold_track_key(UInt32(i), Int(p.v)))

    def set_node_track(mut self, i: Int, p: PropId, id: TrackId):
        if Int(p.v) >= B:
            return
        var h = hot_track_index(Int(p.v))
        if h >= 0:
            if self.nodes[i].hot_slot == NO_SLOT:
                self.nodes[i].hot_slot = self.hot_tracks.alloc()
            self.hot_tracks.set_cell(self.nodes[i].hot_slot, h, TrackRef(id.index, id.generation))
        else:
            self.cold_tracks[cold_track_key(UInt32(i), Int(p.v))] = id
        self.nodes[i].track_mask |= UInt16(1) << p.v

    def clear_node_track(mut self, i: Int, p: PropId):
        if Int(p.v) >= B:
            return
        var bit = UInt16(1) << p.v
        var h = hot_track_index(Int(p.v))
        if h >= 0:
            var slot = self.nodes[i].hot_slot
            if slot != NO_SLOT:
                self.hot_tracks.clear_cell(slot, h)
                self.nodes[i].track_mask &= ~bit
                if (self.nodes[i].track_mask & HOT_TRACK_MASK) == 0:
                    self.hot_tracks.free_slot(slot)
                    self.nodes[i].hot_slot = NO_SLOT
        elif (self.nodes[i].track_mask & bit) != 0:
            self.nodes[i].track_mask &= ~bit
            _ = self.cold_tracks.pop(cold_track_key(UInt32(i), Int(p.v)), TrackId(0, 0))

    def clear_all_node_tracks(mut self, i: Int):
        var cold_bits = self.nodes[i].track_mask & COLD_TRACK_MASK
        if cold_bits != 0:
            for k in range(B):
                if (cold_bits & (UInt16(1) << UInt16(k))) != 0:
                    _ = self.cold_tracks.pop(cold_track_key(UInt32(i), k), TrackId(0, 0))
        var slot = self.nodes[i].hot_slot
        if slot != NO_SLOT:
            self.hot_tracks.free_slot(slot)
            self.nodes[i].hot_slot = NO_SLOT
        self.nodes[i].track_mask = 0

    def presence_opacity_track(self, i: Int) -> Optional[TrackId]:
        if len(self.presence_opacity_tracks) == 0:
            return Optional[TrackId]()
        return self.presence_opacity_tracks.get(self.nodes[i].id.v)

    def values(self, i: Int, p: PropId) -> Optional[Lanes]:
        var t = self.node_track(i, p)
        if t:
            return self.store.values_of(t.value())
        return Optional[Lanes]()

    def targets(self, i: Int, p: PropId) -> Optional[Lanes]:
        var t = self.node_track(i, p)
        if t:
            return self.store.targets_of(t.value())
        return Optional[Lanes]()

    def sample(self, t: TrackId) -> Optional[Tuple[Lanes, Lanes]]:
        return self.store.sample_exact(t)

    def current[T: Animatable](self, i: Int, p: Prop[T]) -> Optional[T]:
        var t = self.node_track(i, p.id)
        if not t:
            return Optional[T]()
        var s = self.sample(t.value())
        if not s:
            return Optional[T]()
        return Optional[T](T.read_lanes(s.value()[0]))

    def presence_opacity_value(self, i: Int, spatial_p: Float32) -> Float32:
        var t = self.presence_opacity_track(i)
        if t:
            var v = self.store.values_of(t.value())
            if v:
                return v.value()[0]
        return spatial_p

    def presence_opacity_now(self, i: Int, spatial_p: Float32) -> Float32:
        var t = self.presence_opacity_track(i)
        if t:
            var s = self.sample(t.value())
            if s:
                return s.value()[0][0]
        return spatial_p

    def presence_now(self, i: Int) -> Float32:
        var t = self.node_track(i, prop_PRESENCE().id)
        if t:
            var s = self.sample(t.value())
            if s:
                return s.value()[0][0]
        return 1.0

    # ------------------------------------------------------------------------------------------
    # control.rs

    def keep_flights(mut self, on: Bool):
        self.keep = on

    def in_flight_to[T: Animatable](self, id: NodeId, prop: Prop[T], value: T) -> Bool:
        if (not self.keep) or (not self.store.is_animating(id, prop)):
            return False
        var to = self.store.target(id, prop)
        if not to:
            return False
        var a = to.value().write_lanes()
        var b = value.write_lanes()
        for k in range(T.LANES):
            if not (abs(a[k] - b[k]) <= 1e-3):
                return False
        return True

    def has_pending_present(self) -> Bool:
        return self.any_dirty or self.has_unparked_pending_resting_frames() or self.store.has_pending_sets() or self.store.has_pending_starts()

    def store_mut(mut self) -> ref[self.store] AnimationStore:
        self.store_mut_gen_ += 1
        return self.store

    def set_time(mut self, t: Float64):
        self.store.set_time(t)

    def set_time_scale(mut self, id: NodeId, scale: Float32):
        self.store.set_node_time_scale(id, scale)

    def now(self) -> Float64:
        return self.store.now()

    def set_pixel_scale(mut self, s: Float32):
        var previous = self.store.pixel_scale()
        self.store.set_pixel_scale(s)
        if self.store.pixel_scale() != previous:
            self.mark_all_dirty()

    def set_reduced_motion(mut self, on: Bool):
        self.store.set_reduced_motion(on)
        self.mark_all_dirty()

    def paint_changed(self) -> List[NodeId]:
        return self.paint_changed_.copy()

    def origin_moved(self) -> List[NodeId]:
        return self.origin_moved_.copy()

    def changed(self) -> List[Presented]:
        return self.out.copy()

    def set_trace(mut self, var trace: Optional[MotionTrace]):
        var enabling = Bool(trace)
        self.trace = trace^
        if enabling:
            self.materialize_all_resting()
        self.mark_all_dirty()

    def tracing(self) -> Bool:
        return Bool(self.trace)

    def trace_mut(mut self) -> ref[self.trace] Optional[MotionTrace]:
        return self.trace

    def trace_name(mut self, id: NodeId, name: Optional[String]):
        if self.trace:
            var changed = self.trace.value().name(id, name)
            var s = self.slot(id)
            if changed and s:
                self.mark_dirty(s.value())

    def trace_namespace(mut self, id: NodeId, namespace: Optional[Tuple[String, String]]):
        if self.trace:
            var changed = self.trace.value().namespace(id, namespace)
            var s = self.slot(id)
            if changed and s:
                self.mark_dirty(s.value())

    def take_trace(mut self) -> Optional[MotionTrace]:
        var t = self.trace^
        self.trace = Optional[MotionTrace]()
        return t^

    def intent(mut self, id: NodeId, bits: UInt32, seconds: Float32):
        if self.trace:
            self.intents.append(IntentRecord(id, bits, seconds))

    # ------------------------------------------------------------------------------------------
    # node alloc / tree linking

    def alloc_node(mut self, var node: Node) -> Int:
        if len(self.free) > 0:
            var i = Int(self.free.pop())
            self.nodes[i] = node^
            self.rests[i] = Rest.ZERO()
            return i
        self.nodes.append(node^)
        self.rests.append(Rest.ZERO())
        return len(self.nodes) - 1

    def link_active_child(mut self, i: UInt32, parent: UInt32):
        var tail = self.root_tail if parent == NONE else self.nodes[Int(parent)].last_child
        self.nodes[Int(i)].parent = parent
        self.nodes[Int(i)].prev_sibling = tail
        self.nodes[Int(i)].next_sibling = NONE
        if tail == NONE:
            if parent == NONE:
                self.root_head = i
            else:
                self.nodes[Int(parent)].first_child = i
        else:
            self.nodes[Int(tail)].next_sibling = i
        if parent == NONE:
            self.root_tail = i
        else:
            self.nodes[Int(parent)].last_child = i

    def unlink_active_node(mut self, i: Int):
        var parent = self.nodes[i].parent
        var next = self.nodes[i].next_sibling
        var prev = self.nodes[i].prev_sibling
        if prev == NONE:
            if parent == NONE:
                self.root_head = next
            else:
                self.nodes[Int(parent)].first_child = next
        else:
            self.nodes[Int(prev)].next_sibling = next
        if next == NONE:
            if parent == NONE:
                self.root_tail = prev
            else:
                self.nodes[Int(parent)].last_child = prev
        else:
            self.nodes[Int(next)].prev_sibling = prev
        self.nodes[i].parent = NONE
        self.nodes[i].prev_sibling = NONE
        self.nodes[i].next_sibling = NONE

    def remove_now(mut self, root: Int):
        """Unmounts a node and its subtree now (no exit), reporting them in `exited`."""
        if self.nodes[root].first_child == NONE:
            self.remove_now_node(root)
            return
        # Post-order iterative traversal: children unmount before their parents.
        var stack_idx = List[UInt32]()
        var stack_visited = List[Bool]()
        stack_idx.append(UInt32(root))
        stack_visited.append(False)
        while len(stack_idx) > 0:
            var idx = stack_idx.pop()
            var visited = stack_visited.pop()
            var i = Int(idx)
            if not visited:
                stack_idx.append(idx)
                stack_visited.append(True)
                # Upstream removes an active node's active children first, then its resting
                # children (kept in a separate list), then the node itself.
                var order_ = List[UInt32]()
                var c = self.nodes[i].first_child
                while c != NONE:
                    if not self.nodes[Int(c)].res:
                        order_.append(c)
                    c = self.nodes[Int(c)].next_sibling
                c = self.nodes[i].first_child
                while c != NONE:
                    if self.nodes[Int(c)].res:
                        order_.append(c)
                    c = self.nodes[Int(c)].next_sibling
                var q = len(order_) - 1
                while q >= 0:
                    stack_idx.append(order_[q])
                    stack_visited.append(False)
                    q -= 1
                continue
            self.remove_now_node(i)

    def remove_now_node(mut self, i: Int):
        self.mutation_gen_ += 1
        self.presence_gen_ += 1
        var id = self.nodes[i].id
        # A parked root is already detached: unlinking it would overwrite root_head / root_tail.
        if self.nodes[i].parked:
            if self.nodes[i].res:
                self.parked_resting_count -= 1
            else:
                self.parked_active_count -= 1
            self.nodes[i].parked = False
        else:
            self.unlink_active_node(i)
        _ = self.parked_clocks.pop(id.v, Float32(1.0))
        if self.presence_exiting(i):
            if not _take_node_id(self.exiting_, id):
                _ = _take_node_id(self.parked_exiting, id)
        if self.nodes[i].has_path():
            var keep = List[UInt32]()
            for k in range(len(self.travelling)):
                if Int(self.travelling[k]) != i:
                    keep.append(self.travelling[k])
            self.travelling = keep^
        self.release_presence_slot(i)
        self.clear_all_node_tracks(i)
        self.transitions.release(self.nodes[i].transition, id)
        self.visuals.release(self.nodes[i].visual, id)
        self.nodes[i].visual = 0
        self.store.remove_node(id)
        if id.v in self.transition_motion:
            _ = self.transition_motion.pop(id.v, AnimPair(Anim.INSTANT(), Anim.INSTANT()))
        if id.v in self.transition_opacity_motion:
            _ = self.transition_opacity_motion.pop(id.v, AnimPair(Anim.INSTANT(), Anim.INSTANT()))
        if id.v in self.presence_opacity_tracks:
            _ = self.presence_opacity_tracks.pop(id.v, TrackId(0, 0))
        _ = self.index.pop(id.v, UInt32(0))
        self.clear_node_ext(UInt32(i))
        if self.nodes[i].res:
            self.nodes[i].res = False
            self.resting_live -= 1
        self.nodes[i].pending_frame = Optional[Rect]()
        self.nodes[i].alive = False
        self.nodes[i].path = Optional[Path]()
        self.nodes[i].reveal = Optional[Reveal]()
        self.nodes[i].anchor = Vec2(0.5, 0.5)
        self.nodes[i].ride_vertical = 0.0
        self.nodes[i].ride_trailing = False
        self.nodes[i].dirty = False
        self.nodes[i].paint_dirty = False
        self.nodes[i].cascades = False
        self.nodes[i].retiring = False
        self.nodes[i].edge_frame = False
        self.nodes[i].first_child = NONE
        self.nodes[i].last_child = NONE
        self.nodes[i].next_sibling = NONE
        self.nodes[i].prev_sibling = NONE
        self.nodes[i].last = Optional[Presented]()
        self.free.append(UInt32(i))
        self.exited.push(id)
        self.order_dirty = True

    def rebuild_order(mut self):
        self.order.clear()
        var r = self.root_head
        while r != NONE:
            self.order.append(r)
            r = self.nodes[Int(r)].next_sibling
        var k = 0
        while k < len(self.order):
            var parent = self.order[k]
            var c = self.nodes[Int(parent)].first_child
            while c != NONE:
                self.order.append(c)
                c = self.nodes[Int(c)].next_sibling
            k += 1
        self.order_pos.clear()
        for _ in range(len(self.nodes)):
            self.order_pos.append(NONE)
        for pos in range(len(self.order)):
            self.order_pos[Int(self.order[pos])] = UInt32(pos)
        self.order_dirty = False

    # ------------------------------------------------------------------------------------------
    # resting tier (resting.rs; logical tier, see the header)

    def resting_len(self) -> Int:
        """Number of plain static nodes currently in the (logical) resting tier."""
        return self.resting_live

    def materialized_len(self) -> Int:
        """Number of nodes outside the resting tier."""
        return max(len(self.index) - self.resting_live, 0)

    def reserve_resting(mut self, additional: Int):
        """Upstream pre-reserves storage; the arena here grows on demand."""
        pass

    def is_resting(self, id: NodeId) -> Bool:
        var s = self.slot(id)
        return Bool(s) and self.nodes[s.value()].res

    def slot_of(self, id: NodeId) -> Optional[UInt32]:
        return self.index.get(id.v)

    def promote(mut self, i: Int):
        """Promotes node `i` and its resting ancestors out of the resting tier (the closed active
        prefix invariant), applying any queued instant frame. No `mutation_gen` bump."""
        var k = i
        while k >= 0 and self.nodes[k].res:
            self.nodes[k].res = False
            self.resting_live -= 1
            if self.nodes[k].parked:
                # A parked resting root becomes a parked active root (upstream promote_resting).
                self.parked_resting_count -= 1
                self.parked_active_count += 1
            var kid = self.nodes[k].id
            if self.parked_active_count > 0 and self.is_in_parked(k) and self.store.has_node_tracks(kid):
                self.freeze_parked_node_clock(kid)
            if self.nodes[k].pending_frame:
                var pf = self.nodes[k].pending_frame.value()
                self.nodes[k].pending_frame = Optional[Rect]()
                self.nodes[k].frame = pf
                self.nodes[k].edge_frame = not rect_edges_roundtrip_exact(pf)
                self.mark_dirty(k)
            var par = self.nodes[k].parent
            if par == NONE:
                break
            k = Int(par)

    def promote_id(mut self, id: NodeId) -> Optional[Int]:
        """`active_or_promote`."""
        var s = self.slot(id)
        if s:
            self.promote(s.value())
        return s

    def materialize_all_resting(mut self):
        if self.resting_live == 0:
            return
        for i in range(len(self.nodes)):
            if self.nodes[i].alive and self.nodes[i].res:
                self.promote(i)

    def presence_is_landed(self, i: Int) -> Bool:
        """Whether node `i`'s presence is a landed slot (no `PresenceSlab` entry)."""
        return not self.nodes[i].presence.is_active()

    def presences_live_len(self) -> Int:
        """Live `PresenceSlab` entries (upstream `presences.live_len()`)."""
        return self.presences.live_len()

    def insert_resting_child(
        mut self,
        id: NodeId,
        parent: Optional[NodeId],
        parent_slot: Optional[UInt32],
        frame: Rect,
        opacity: Float32,
        radius: Corners,
        fill: Color,
        transition: Optional[Transition],
        ride_trailing: Bool,
        ride_vertical: Float32,
    ) -> UInt32:
        """Active-tier mount: `insert(Mount::Initial)` then the ride flags. `parent_slot` is a hint
        upstream validates; here the parent is always found through the index."""
        var spec = NodeSpec(frame).with_opacity(opacity).with_radius(radius).with_fill(fill)
        if parent:
            spec = spec^.with_parent(parent.value())
        if transition:
            spec = spec^.with_transition(transition.value())
        self.insert(id, spec, Mount.Initial)
        self.set_ride_trailing(id, ride_trailing)
        self.set_ride_vertical(id, ride_vertical)
        var s = self.index.get(id.v)
        if s:
            return s.value()
        return NONE

    def insert_lazy_resting(
        mut self,
        id: NodeId,
        parent: Optional[NodeId],
        parent_slot: Optional[UInt32],
        frame: Rect,
        opacity: Float32,
        radius: Corners,
        fill: Color,
        transition: Optional[Transition],
        ride_trailing: Bool,
        ride_vertical: Float32,
    ) -> UInt32:
        """Mounts a brand-new plain static node (`Mount::Initial`, no delay) in the resting tier.
        Returns its slot, tagged with `RESTING_BIT` while it is resting. Falls back to
        `insert_resting_child` for tracing, edge riding, store tracks, a custom anchor/reveal, a
        transition while another presence is live, or an id that is already mounted."""
        var rv = Float32(0.0)
        if isfinite(ride_vertical):
            rv = min(max(ride_vertical, Float32(0.0)), Float32(1.0))
        var fall = (
            Bool(self.trace) or ride_trailing or rv != 0.0 or self.store.has_node_tracks(id)
            or (id.v in self.index)
        )
        if (not fall) and transition:
            var ins = transition.value().insertion.kit_rules(False)
            if (not is_default_anchor(ins.anchor)) or Bool(ins.reveal) or self.presences_live_len() > 0:
                fall = True
        if fall:
            return self.insert_resting_child(
                id, parent, parent_slot, frame, opacity, radius, fill, transition, ride_trailing, ride_vertical
            )
        var spec = NodeSpec(frame).with_opacity(opacity).with_radius(radius).with_fill(fill)
        if parent:
            spec = spec^.with_parent(parent.value())
        if transition:
            spec = spec^.with_transition(transition.value())
        self.insert_delayed_raw(id, spec, Mount.Initial, 0.0)
        var i = Int(self.index.get(id.v).value())
        self.nodes[i].res = True
        self.resting_live += 1
        return UInt32(i) | RESTING_BIT

    def resting_at_base_lanes(self, i: Int, p: PropId, value: Lanes, n: Int) -> Bool:
        if self.store.has_raw(self.nodes[i].id, p):
            return False
        if not self.base_raw(i, p):
            return False
        if p == prop_FRAME().id and self.nodes[i].pending_frame:
            var l = edges_lanes(self.nodes[i].pending_frame.value())
            for k in range(n):
                if l[k] != value[k]:
                    return False
            return True
        return self.is_base_lanes(i, p, value, n)

    def resting_at_base[T: Animatable](self, i: Int, p: Prop[T], value: T) -> Bool:
        """`resting_at_base`: no store track, and `value` is the base lanes (builtin props only)."""
        if self.store.has(self.nodes[i].id, p):
            return False
        var b = self.base_raw(i, p.id)
        if not b:
            return False
        if p.id == prop_FRAME().id and self.nodes[i].pending_frame:
            var l = edges_lanes(self.nodes[i].pending_frame.value())
            var v = value.write_lanes()
            for k in range(T.LANES):
                if l[k] != v[k]:
                    return False
            return True
        return self.is_base_lanes(i, p.id, value.write_lanes(), T.LANES)

    def target_frame(self, i: Int) -> Rect:
        if self.nodes[i].pending_frame:
            return self.nodes[i].pending_frame.value()
        return self.nodes[i].frame

    def queue_resting_frame(mut self, i: Int, frame: Rect):
        """An instant frame on a resting node: queued if it was already presented (its pre-present
        pose stays visible until the next present), else written in place."""
        if self.nodes[i].is_presented():
            if not self.nodes[i].pending_frame:
                self.pending_slots.append(UInt32(i))
            self.nodes[i].pending_frame = Optional[Rect](frame)
        else:
            self.nodes[i].frame = frame
            self.nodes[i].edge_frame = not rect_edges_roundtrip_exact(frame)
        self.frame_land_gen_ += 1

    def apply_pending_resting_frames(mut self):
        """Lands every queued resting frame in place and marks it dirty for the walk."""
        if len(self.pending_slots) == 0:
            return
        # Frames queued on a parked subtree stay queued until it is unparked.
        var keep = List[UInt32]()
        for k in range(len(self.pending_slots)):
            var i = Int(self.pending_slots[k])
            if i < len(self.nodes) and self.nodes[i].alive and self.nodes[i].pending_frame:
                if self.is_in_parked(i):
                    keep.append(UInt32(i))
                    continue
                var pf = self.nodes[i].pending_frame.value()
                self.nodes[i].pending_frame = Optional[Rect]()
                self.nodes[i].frame = pf
                self.nodes[i].edge_frame = not rect_edges_roundtrip_exact(pf)
                self.mark_dirty(i)
        self.pending_slots = keep^

    def has_unparked_pending_resting_frames(self) -> Bool:
        for k in range(len(self.pending_slots)):
            var i = Int(self.pending_slots[k])
            if i < len(self.nodes) and self.nodes[i].alive and self.nodes[i].pending_frame and not self.is_in_parked(i):
                return True
        return False

    def exact_scroll_pose(self, id: NodeId) -> Optional[Tuple[Rect, Float64, Float32]]:
        var s = self.slot(id)
        if s and self.nodes[s.value()].is_presented():
            var i = s.value()
            ref n = self.nodes[i]
            return Optional[Tuple[Rect, Float64, Float32]](
                (Rect(n.origin.x, n.origin.y, n.world.w, n.world.h), self.rests[i].origin_y, n.anchor.y)
            )
        return Optional[Tuple[Rect, Float64, Float32]]()

    # ------------------------------------------------------------------------------------------
    # presence.rs

    # ------------------------------------------------------------------------------------------
    # resting/query.rs: parent-origin family. The arena keeps every node's pose (`rests`, `last`),
    # so the caller's parent origin, intent and moving inputs are accepted for signature parity and
    # ignored: each result is the one upstream gives for consistent inputs (its fallback path for
    # inconsistent ones). Resting nodes read `rests` (the snapshot upstream derives from the chain).

    def nearest_active_index(self, i: Int) -> Int:
        """Arena index of the nearest active ancestor above resting node `i`, or -1 when none."""
        var k = self.nodes[i].parent
        while k != NONE and self.nodes[Int(k)].res:
            k = self.nodes[Int(k)].parent
        if k == NONE:
            return -1
        return Int(k)

    def res_anc_intent(self, i: Int) -> UInt32:
        """Cascaded intent bits of the nearest active ancestor of resting node `i` (0 when none)."""
        var a = self.nearest_active_index(i)
        if a < 0 or not self.nodes[a].is_presented():
            return 0
        return self.nodes[a].parent_intent_bits()

    def res_anc_moving(self, i: Int) -> Bool:
        var a = self.nearest_active_index(i)
        return a >= 0 and self.rests[a].moving

    def ancestor_pose(self, id: NodeId) -> Optional[AncestorPose]:
        var s = self.slot(id)
        if not s or not self.is_presented(id):
            return Optional[AncestorPose]()
        var i = s.value()
        var r = self.rests[i]
        var origin_ok = isfinite(r.origin_x) and isfinite(r.origin_y)
        var same_bits = _dbits(r.origin_x) == _dbits(r.rest_x) and _dbits(r.origin_y) == _dbits(r.rest_y)
        if not self.nodes[i].res:
            var intent = self.nodes[i].parent_intent_bits()
            var settled = self.is_pose_settled(id) and intent == 0 and same_bits and origin_ok
            return Optional[AncestorPose](AncestorPose(
                r.origin_x, r.origin_y, r.rest_x, r.rest_y, r.moving, intent, settled, True, id
            ))
        var anc_moving = self.res_anc_moving(i)
        var intent = self.res_anc_intent(i)
        var settled = (not anc_moving) and intent == 0 and same_bits and origin_ok
        return Optional[AncestorPose](AncestorPose(
            r.origin_x, r.origin_y, r.rest_x, r.rest_y, anc_moving, intent, settled, False, id
        ))

    def ancestor_pose_by_slot(self, slot: UInt32) -> Optional[AncestorPose]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[AncestorPose]()
        return self.ancestor_pose(id.value())

    def presented_with_parent_origin(self, id: NodeId) -> Optional[OriginPresented]:
        var s = self.slot(id)
        if not s:
            return Optional[OriginPresented]()
        var p = self.presented(id)
        if not p:
            return Optional[OriginPresented]()
        var i = s.value()
        var r = self.rests[i]
        var intent = self.nodes[i].parent_intent_bits()
        if self.nodes[i].res:
            intent = self.res_anc_intent(i)
        return Optional[OriginPresented](OriginPresented(p.value(), r.origin_x, r.origin_y, intent))

    def presented_with_parent_origin_by_slot(self, slot: UInt32) -> Optional[OriginPresented]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[OriginPresented]()
        return self.presented_with_parent_origin(id.value())

    def offscreen_rect_with_parent_origin(self, id: NodeId) -> Optional[OffscreenRect]:
        """Raw snapped edges for offscreen culling. Active nodes must be plain (phase present, opacity 1,
        no blur, rotation, scale or mask); resting nodes only need stored opacity 1."""
        var s = self.slot(id)
        if not s:
            return Optional[OffscreenRect]()
        var i = s.value()
        var p = self.presented(id)
        if not p:
            return Optional[OffscreenRect]()
        var r = self.rests[i]
        ref n = self.nodes[i]
        if not n.res:
            var pv = p.value()
            if (
                not pv.phase.is_present() or pv.opacity != 1.0 or pv.blur != 0.0 or pv.transform.rotate != 0.0
                or pv.transform.scale.x != 1.0 or not pv.mask.is_none()
            ):
                return Optional[OffscreenRect]()
            var shown = Rect(n.origin.x, n.origin.y, n.world.w, n.world.h)
            return Optional[OffscreenRect](OffscreenRect(
                self.presented_snap.snap_edges_raw(shown.edges()), r.origin_x, r.origin_y, n.parent_intent_bits()
            ))
        if min(max(n.opacity, Float32(0.0)), Float32(1.0)) != 1.0:
            return Optional[OffscreenRect]()
        var disp = n.display_frame()
        var shown = Rect(Float32(r.origin_x), Float32(r.origin_y), disp.w, disp.h)
        return Optional[OffscreenRect](OffscreenRect(
            self.presented_snap.snap_edges_raw(shown.edges()), r.origin_x, r.origin_y, self.res_anc_intent(i)
        ))

    def offscreen_rect_with_parent_origin_by_slot(self, slot: UInt32) -> Optional[OffscreenRect]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[OffscreenRect]()
        return self.offscreen_rect_with_parent_origin(id.value())

    def rigid_child_pose_with_parent_origin(self, id: NodeId) -> Optional[RigidOrigin]:
        var s = self.slot(id)
        if not s:
            return Optional[RigidOrigin]()
        var i = s.value()
        var p = self.presented(id)
        if not p:
            return Optional[RigidOrigin]()
        var r = self.rests[i]
        ref n = self.nodes[i]
        if not n.res:
            var shown = Rect(n.origin.x, n.origin.y, n.world.w, n.world.h)
            var rect = self.presented_snap.snap_rect(shown)
            var has_rest = r.moving and self.presented_snap.snap_rect(r.rect()) != rect
            var pose = RigidChildPose(rect, Vec2.ZERO(), 0.0, Corners.all(0.0), Color.TRANSPARENT(), 0, has_rest, False)
            return Optional[RigidOrigin](RigidOrigin(pose, r.origin_x, r.origin_y, n.parent_intent_bits(), r.moving))
        var anc_moving = self.res_anc_moving(i)
        var anc_intent = self.res_anc_intent(i)
        var disp = n.display_frame()
        var shown = Rect(Float32(r.origin_x), Float32(r.origin_y), disp.w, disp.h)
        var rect = self.presented_snap.snap_rect(shown)
        var has_rest = False
        if anc_moving:
            var rx = Float32(r.rest_x)
            var ry = Float32(r.rest_y)
            has_rest = (rx != shown.x or ry != shown.y) and self.presented_snap.snap_rect(Rect(rx, ry, disp.w, disp.h)) != rect
        var pv = p.value()
        var pose = RigidChildPose(rect, pv.anchor, pv.opacity, pv.radius, pv.fill, pv.flags, has_rest, True)
        return Optional[RigidOrigin](RigidOrigin(pose, r.origin_x, r.origin_y, anc_intent, anc_moving))

    def rigid_child_pose_with_parent_origin_by_slot(self, slot: UInt32) -> Optional[RigidOrigin]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[RigidOrigin]()
        return self.rigid_child_pose_with_parent_origin(id.value())

    def presented_stationary_top_down(self, id: NodeId, parent_id: Optional[NodeId]) -> Optional[StationaryPose]:
        """Strict top-down pose for stationary nodes: the parent must be the direct scene parent, an active
        parent must be settled with zero intent and origin == rest, and every value must be finite."""
        var s = self.slot(id)
        if not s or not self.is_presented(id):
            return Optional[StationaryPose]()
        var i = s.value()
        var p = self.presented(id)
        ref n = self.nodes[i]
        var r = self.rests[i]
        var pa = n.parent
        if n.res:
            if pa == NONE:
                if parent_id:
                    return Optional[StationaryPose]()
            else:
                if not parent_id or parent_id.value().v != self.nodes[Int(pa)].id.v:
                    return Optional[StationaryPose]()
                if not self.nodes[Int(pa)].res:
                    var ar = self.rests[Int(pa)]
                    if (
                        not self.is_pose_settled(self.nodes[Int(pa)].id)
                        or self.nodes[Int(pa)].parent_intent_bits() != 0
                        or _dbits(ar.origin_x) != _dbits(ar.rest_x) or _dbits(ar.origin_y) != _dbits(ar.rest_y)
                        or not isfinite(ar.origin_x) or not isfinite(ar.origin_y)
                    ):
                        return Optional[StationaryPose]()
            if not isfinite(r.origin_x) or not isfinite(r.origin_y):
                return Optional[StationaryPose]()
            var disp = n.display_frame()
            if not isfinite(disp.w) or not isfinite(disp.h):
                return Optional[StationaryPose]()
            return Optional[StationaryPose](StationaryPose(p.value(), r.origin_x, r.origin_y, disp.w, disp.h))
        if not self.is_pose_settled(id):
            return Optional[StationaryPose]()
        if n.parent_intent_bits() != 0 or _dbits(r.origin_x) != _dbits(r.rest_x) or _dbits(r.origin_y) != _dbits(r.rest_y):
            return Optional[StationaryPose]()
        if not isfinite(r.origin_x) or not isfinite(r.origin_y) or not isfinite(n.world.w) or not isfinite(n.world.h):
            return Optional[StationaryPose]()
        if not _same_parent(p.value().parent, parent_id):
            return Optional[StationaryPose]()
        return Optional[StationaryPose](StationaryPose(p.value(), r.origin_x, r.origin_y, n.world.w, n.world.h))

    def presented_stationary_top_down_by_slot(self, slot: UInt32, parent_id: Optional[NodeId]) -> Optional[StationaryPose]:
        var id = self.external_slot_id(slot)
        if not id:
            return Optional[StationaryPose]()
        return self.presented_stationary_top_down(id.value(), parent_id)

    def insert_implicit_resting(
        mut self,
        ext_slot: Optional[UInt32],
        already_presented: Bool,
        id: NodeId,
        parent: Optional[NodeId],
        parent_slot: Optional[UInt32],
        frame: Rect,
        opacity: Float32,
        radius: Corners,
        fill: Color,
        transition: Optional[Transition],
        ride_trailing: Bool,
        ride_vertical: Float32,
    ) -> UInt32:
        """Quietly mounts a plain static node in the resting tier: no `presence_gen` or `mutation_gen` bump,
        no pending frame. With `already_presented` it is presented at once (its pose is computed now).
        Idempotent when `id` is mounted already. Upstream panics on a `NONE` slot."""
        if ext_slot and ext_slot.value() == NONE:
            abort("external slot cannot be SCENE_NONE")
        var raw: UInt32
        var existing = self.slot(id)
        if existing:
            var ei = existing.value()
            raw = UInt32(ei)
            if self.nodes[ei].res:
                raw = raw | RESTING_BIT
        else:
            var mg = self.mutation_gen_
            var pg = self.presence_gen_
            var was_dirty = self.any_dirty
            raw = self.insert_lazy_resting(
                id, parent, parent_slot, frame, opacity, radius, fill, transition, ride_trailing, ride_vertical
            )
            self.mutation_gen_ = mg
            self.presence_gen_ = pg
            var i = Int(raw & ~RESTING_BIT)
            if already_presented:
                var p = self.compute(i, self.presented_scale, self.store.reduced_motion(), False, False)
                self.nodes[i].last = Optional[Presented](p^)
                self.nodes[i].dirty = False
                self.any_dirty = was_dirty
            # Otherwise the node stays dirty and the next present() adopts its pose silently.
        if raw != NONE and ext_slot:
            self.bind_external_slot(raw & ~RESTING_BIT, ext_slot.value())
        return raw

    def insert_presented_resting_with_slot(
        mut self,
        ext_slot: UInt32,
        id: NodeId,
        parent: Optional[NodeId],
        parent_slot: Optional[UInt32],
        frame: Rect,
        opacity: Float32,
        radius: Corners,
        fill: Color,
        transition: Optional[Transition],
        ride_trailing: Bool,
        ride_vertical: Float32,
    ) -> UInt32:
        if ext_slot == NONE:
            abort("external slot cannot be SCENE_NONE")
        return self.insert_implicit_resting(
            Optional[UInt32](ext_slot), True, id, parent, parent_slot, frame, opacity, radius, fill,
            transition, ride_trailing, ride_vertical,
        )

    def insert(mut self, id: NodeId, spec: NodeSpec, mount: Mount):
        self.insert_delayed(id, spec, mount, 0.0)

    def insert_delayed(mut self, id: NodeId, spec: NodeSpec, mount: Mount, delay: Float32):
        _ = self.promote_id(id)
        if spec.parent and not (id.v in self.index):
            _ = self.promote_id(spec.parent.value())
        self.insert_delayed_raw(id, spec, mount, delay)

    def insert_delayed_raw(mut self, id: NodeId, spec: NodeSpec, mount: Mount, delay: Float32):
        self.mutation_gen_ += 1
        var existing = self.slot(id)
        if existing:
            var i = existing.value()
            self.set_node_transition(i, spec.transition)
            var exiting = self.presence_exiting(i)
            if exiting and mount == Mount.Initial:
                self.present_now(i)
                # Also lands motion toward an unchanged frame and ends screen travel.
                self.set_frame(id, spec.frame, LayoutAnim.INSTANT())
                return
            if exiting:
                if self.exit_waiting(i):
                    self.present_now(i)
                else:
                    self.revive(i)
            if self.nodes[i].frame != spec.frame and not self.nodes[i].has_path():
                self.set_frame(id, spec.frame, LayoutAnim.from_spring(REFLOW()))
            return
        self.presence_gen_ += 1
        # A parent removed since the app asked to insert: the node roots.
        var parent = NONE
        if spec.parent:
            var ps = self.slot(spec.parent.value())
            if ps:
                parent = UInt32(ps.value())
        var base_enter = self.enter_anim_for(id, spec.transition)
        var base_fx_enter = Optional[Anim]()
        var fxm = self.transition_opacity_motion.get(id.v)
        if fxm:
            base_fx_enter = Optional[Anim](fxm.value().enter.copy())
        var base_delay = max(base_enter.delay, Float32(0.0)) if isfinite(base_enter.delay) else Float32(0.0)
        var base_fx_delay = Float32(0.0)
        if base_fx_enter:
            var d = base_fx_enter.value().delay
            base_fx_delay = max(d, Float32(0.0)) if isfinite(d) else Float32(0.0)
        var extra_delay = max(delay, Float32(0.0)) if isfinite(delay) else Float32(0.0)
        var total_delay = base_delay + extra_delay
        var has_delay = total_delay > 0.0 or base_fx_delay > 0.0
        var ins = spec.transition.insertion.kit_rules(False)
        var plain = (
            (not has_delay) and ins.is_opacity_only() and ins.opacity == 0.0
            and ins.opacity_window[0] == 0.0 and ins.opacity_window[1] == 1.0
        )
        var reduced = self.store.reduced_motion()
        var rides_parent = False
        var ancestor_fading = False
        var a = parent
        while a != NONE:
            var ap = self.presence_of(Int(a))
            if ap.kind == PKind.Present:
                a = self.nodes[Int(a)].parent
            elif ap.kind == PKind.Entering:
                var p = self.presence_now(Int(a))
                var p_fx = self.presence_opacity_now(Int(a), p)
                var early = min(p, p_fx) < 0.5
                if plain:
                    rides_parent = early
                    break
                if (
                    early and p_fx < 0.5 and ap.at0[0] < 1.0 and ap.at0[0] <= ins.opacity
                    and sample_fx_split(ap.at0, ap.at1, p, p_fx, reduced)[0] < 0.5
                ):
                    ancestor_fading = True
                a = self.nodes[Int(a)].parent
            else:
                rides_parent = True
                break
        if (
            (not plain) and (not rides_parent) and ancestor_fading and (not has_delay) and (not base_fx_enter)
            and ins.opacity < 1.0 and ins.opacity_window[0] == 0.0 and ins.opacity_window[1] == 1.0
        ):
            ins.opacity = 1.0
            if reduced:
                rides_parent = True
        # An entrance that changes nothing on screen (an identity insertion) has nothing to play.
        var animate = mount == Mount.Animated and (not rides_parent) and (not ins.shows_nothing())
        var entrance = base_enter.copy()
        entrance.delay = total_delay
        if not ins.is_opacity_only():
            entrance.preserve_reduced_easing = False
        var fx_entrance = Optional[Anim]()
        if base_fx_enter:
            var fa = base_fx_enter.value().copy()
            fa.delay = base_fx_delay + extra_delay
            if not ins.is_opacity_only():
                fa.preserve_reduced_easing = False
            fx_entrance = Optional[Anim](fa^)
        var generation: UInt32 = 0
        var presence = Presence.LANDED()
        var acts = step(
            presence, generation, Event.Mount(MountEv(ins, animate, entrance^, fx_entrance^))
        )
        var tid = self.transitions.intern(id, spec.transition)
        var vid = self.visuals.intern(id, spec.radius, spec.fill)
        var node = Node(id, parent, spec.frame, spec.opacity, tid, vid, generation)
        var i = self.alloc_node(node^)
        self.set_presence(i, presence)
        if not is_default_anchor(ins.anchor):
            self.nodes[i].anchor = ins.anchor
        if ins.reveal:
            self.nodes[i].reveal = ins.reveal
        self.link_active_child(UInt32(i), parent)
        self.index[id.v] = UInt32(i)
        self.order_dirty = True
        self.mark_dirty(i)
        self.bind_existing_store_tracks(i)
        self.apply(i, acts^)

    def set_transition(mut self, id: NodeId, transition: Transition):
        var s = self.slot(id)
        if s and not self.presence_exiting(s.value()):
            var i = s.value()
            if self.nodes[i].res and self.nodes[i].presence != PresenceSlot.landed_identity():
                # set_resting_transition: a node that is not a landed identity leaves the tier
                # when its insertion look changes.
                var old_fx = fx_of(self.node_transition(i).insertion.kit_rules(False))
                var new_fx = fx_of(transition.insertion.kit_rules(False))
                if not fx_bits_eq(old_fx, new_fx):
                    self.promote(i)
            self.set_node_transition(i, transition)

    def set_node_transition(mut self, i: Int, transition: Transition):
        """intern.rs `set_node_transition`: swaps node `i`'s transition while keeping its presence look
        bit for bit (a `LandedTransition` slot whose insertion look changes moves to the slab, and a
        slab `Present` entry that now equals the new insertion look folds back to `LandedTransition`)."""
        var id = self.nodes[i].id
        var old = self.nodes[i].transition
        var key = transition_key(transition)
        if self.transitions.matches(old, id, key):
            return
        var slot = self.nodes[i].presence
        # Snapshot the previous insertion look before interning, which overwrites an OVERFLOW entry.
        var old_fx = fx_id()
        if slot == PresenceSlot.landed_transition():
            old_fx = fx_of(self.transitions.get(old, id).insertion.kit_rules(False))
        var next = self.transitions._intern_with_key(id.v, transition, key)
        var new_fx = fx_of(transition.insertion.kit_rules(False))
        if slot == PresenceSlot.landed_transition():
            if not fx_bits_eq(old_fx, new_fx):
                var state = Presence(PKind.Present, old_fx, fx_id())
                self.nodes[i].presence = PresenceSlot.active(self.presences.alloc(state))
        elif slot.is_active():
            var st = self.presences.get(slot.idx)
            if st.kind == PKind.Present and fx_bits_eq(st.at1, fx_id()) and fx_bits_eq(st.at0, new_fx):
                self.presences.free_slot(slot.idx)
                self.nodes[i].presence = PresenceSlot.landed_transition()
        if old != next:
            self.transitions.release(old, id)
            self.nodes[i].transition = next

    def node_transition(self, i: Int) -> Transition:
        """intern.rs `node_transition`: node `i`'s transition from the interned table."""
        return self.transitions.get(self.nodes[i].transition, self.nodes[i].id)

    def node_visual(self, i: Int) -> Tuple[Corners, Color]:
        """intern.rs `node_visual`: node `i`'s base radius and fill from the interned table."""
        return self.visuals.get(self.nodes[i].visual, self.nodes[i].id)

    def set_transition_motion(mut self, id: NodeId, enter: Anim, exit: Anim):
        self.transition_motion[id.v] = AnimPair(enter.copy(), exit.copy())

    def clear_transition_motion(mut self, id: NodeId):
        if id.v in self.transition_motion:
            _ = self.transition_motion.pop(id.v, AnimPair(Anim.INSTANT(), Anim.INSTANT()))

    def set_transition_opacity_motion(mut self, id: NodeId, enter: Anim, exit: Anim):
        self.transition_opacity_motion[id.v] = AnimPair(enter.copy(), exit.copy())

    def clear_transition_opacity_motion(mut self, id: NodeId):
        if id.v in self.transition_opacity_motion:
            _ = self.transition_opacity_motion.pop(id.v, AnimPair(Anim.INSTANT(), Anim.INSTANT()))

    def enter_opacity_anim(self, i: Int) -> Optional[Anim]:
        var m = self.transition_opacity_motion.get(self.nodes[i].id.v)
        if m:
            return Optional[Anim](m.value().enter.copy())
        return Optional[Anim]()

    def exit_opacity_anim(self, i: Int) -> Optional[Anim]:
        var m = self.transition_opacity_motion.get(self.nodes[i].id.v)
        if m:
            return Optional[Anim](m.value().exit.copy())
        return Optional[Anim]()

    def enter_anim_for(self, id: NodeId, t: Transition) -> Anim:
        var m = self.transition_motion.get(id.v)
        if m:
            return m.value().enter.copy()
        return Anim.from_spring(t.springs.enter)

    def enter_anim(self, i: Int) -> Anim:
        return self.enter_anim_for(self.nodes[i].id, self.node_transition(i))

    def exit_anim(self, i: Int) -> Anim:
        var m = self.transition_motion.get(self.nodes[i].id.v)
        if m:
            return m.value().exit.copy()
        return Anim.from_spring(self.node_transition(i).springs.exit)

    def remove(mut self, id: NodeId):
        self.remove_delayed(id, 0.0)

    def remove_delayed(mut self, id: NodeId, delay: Float32):
        var s = self.promote_id(id)
        if not s:
            return
        var i = s.value()
        if self.presence_exiting(i):
            return
        self.mutation_gen_ += 1
        var p = self.presence_now(i)
        var p_fx = self.presence_opacity_now(i, p)
        var rem = self.node_transition(i).removal.kit_rules(True)
        var extra_delay = Float32(0.0)
        if not (self.presence_entering(i) or not isfinite(delay)):
            extra_delay = max(delay, Float32(0.0))
        var exit = self.exit_anim(i)
        var base_delay = max(exit.delay, Float32(0.0)) if isfinite(exit.delay) else Float32(0.0)
        exit.delay = base_delay + extra_delay
        exit.preserve_reduced_easing = False
        var fx_exit = Optional[Anim]()
        var oa = self.exit_opacity_anim(i)
        if oa:
            var a = oa.value().copy()
            var bfd = max(a.delay, Float32(0.0)) if isfinite(a.delay) else Float32(0.0)
            a.delay = bfd + extra_delay
            a.preserve_reduced_easing = False
            fx_exit = Optional[Anim](a^)
        elif self.presence_opacity_track(i):
            fx_exit = Optional[Anim](exit.copy())
        var acts = self.phase_step(i, Event.Exit(ExitEv(p, p_fx, rem, exit^, fx_exit^)))
        self.apply(i, acts^)

    def exit_waiting(self, i: Int) -> Bool:
        var t = self.node_track(i, prop_PRESENCE().id)
        if not t:
            return False
        if not self.store.is_waiting_to_start(t.value()):
            return False
        var fx = self.presence_opacity_track(i)
        if not fx:
            return True
        return self.store.is_waiting_to_start(fx.value())

    def unmount(mut self, id: NodeId):
        var s = self.slot(id)
        if s:
            self.remove_now(s.value())

    def enter_now(mut self, id: NodeId):
        var s = self.slot(id)
        if s and self.presence_entering(s.value()):
            self.present_now(s.value())

    def land_waiting(mut self, id: NodeId):
        var s = self.slot(id)
        if s and self.presence_entering(s.value()):
            var i = s.value()
            var p = self.presence_now(i)
            if p < 1e-3 and self.presence_opacity_now(i, p) < 1e-3:
                self.present_now(i)

    def reenter(mut self, id: NodeId):
        var s = self.promote_id(id)
        if s and self.presence_resting(s.value()):
            var i = s.value()
            self.mutation_gen_ += 1
            self.track_set(i, prop_PRESENCE(), F32(0.0))
            if self.presence_opacity_track(i) or self.enter_opacity_anim(i):
                self.track_set(i, prop_PRESENCE_OPACITY(), F32(0.0))
            self.revive(i)

    def revive(mut self, i: Int):
        var p = self.presence_now(i)
        var p_fx = self.presence_opacity_now(i, p)
        var ins = self.node_transition(i).insertion.kit_rules(False)
        var entrance = self.enter_anim(i)
        if not ins.is_opacity_only():
            entrance.preserve_reduced_easing = False
        var fx_entrance = self.enter_opacity_anim(i)
        if not fx_entrance:
            if self.presence_opacity_track(i):
                fx_entrance = Optional[Anim](entrance.copy())
        if fx_entrance:
            var a = fx_entrance.value().copy()
            if not ins.is_opacity_only():
                a.preserve_reduced_easing = False
            fx_entrance = Optional[Anim](a^)
        var acts = self.phase_step(i, Event.Revive(ReviveEv(p, p_fx, ins, entrance^, fx_entrance^)))
        self.apply(i, acts^)

    def present_now(mut self, i: Int):
        var ins = self.node_transition(i).insertion.kit_rules(False)
        var acts = self.phase_step(i, Event.Land(ins))
        self.apply(i, acts^)

    def apply(mut self, i: Int, var acts: List[Act]):
        var id = self.nodes[i].id
        for k in range(len(acts)):
            match acts[k]:
                case Act.Land(v):
                    self.track_set(i, prop_PRESENCE(), F32(v))
                case Act.LandFx(v):
                    self.track_set(i, prop_PRESENCE_OPACITY(), F32(v))
                case Act.LandFxIfTracked(v):
                    if self.presence_opacity_track(i):
                        self.track_set(i, prop_PRESENCE_OPACITY(), F32(v))
                case Act.LandIfNeeded(v):
                    if not self.at_base(i, prop_PRESENCE(), F32(v)):
                        self.track_set(i, prop_PRESENCE(), F32(v))
                case Act.Ensure():
                    self.ensure_prop(i, prop_PRESENCE())
                case Act.EnsureFx(seed):
                    if not self.has_track(i, prop_PRESENCE_OPACITY()):
                        self.track_set(i, prop_PRESENCE_OPACITY(), F32(seed))
                case Act.Run(r):
                    self.track_animate(i, prop_PRESENCE(), F32(r.target), r.anim.copy())
                case Act.RunFx(r):
                    self.track_animate(i, prop_PRESENCE_OPACITY(), F32(r.target), r.anim.copy())
                case Act.Dirty():
                    self.mark_dirty(i)
                case Act.Anchor(a):
                    self.nodes[i].anchor = a
                case Act.Reveal(r):
                    self.nodes[i].reveal = r
                case Act.Retire():
                    if not self.nodes[i].retiring:
                        self.nodes[i].retiring = True
                        self.to_remove.append(UInt32(i))
                case Act.Unmount():
                    self.remove_now(i)
                case Act.Intent(ia):
                    self.intent(id, ia.bits, ia.seconds)

    # ------------------------------------------------------------------------------------------
    # props.rs

    def animate[T: Animatable](mut self, id: NodeId, prop: Prop[T], target: T, anim: Anim):
        var s = self.slot(id)
        if not s:
            return
        self.animate_slot(id, s.value(), prop.id, prop.cls, target.write_lanes(), T.LANES, anim.copy())

    def animate_slot(
        mut self, id: NodeId, i: Int, prop: PropId, cls: PropClass, target: Lanes, n: Int, var anim: Anim
    ):
        var extra_motion = False
        match anim.velocity:
            case Velocity.Uniform(_):
                extra_motion = True
            case _:
                pass
        match anim.curve:
            case Curve.Decay(_):
                extra_motion = True
            case _:
                pass
        if self.nodes[i].res:
            if extra_motion or self.store.has_raw(id, prop) or not self.resting_at_base_lanes(i, prop, target, n):
                self.promote(i)
        var has_live = Bool(self.sync_node_track_raw(i, prop))
        var needs_track = has_live or (not self.is_base_lanes(i, prop, target, n)) or extra_motion
        var token = anim.token
        var dur = anim.curve.logical_duration()
        if needs_track:
            if not has_live:
                self.ensure_prop_raw(i, prop, cls, n)
            self.track_animate_lanes(i, prop, cls, target, n, anim^)
        elif token != 0:
            self.store.push_completed(id, prop, token)
        self.intent(id, Intent.for_prop(prop), dur)

    def pulse[
        T: Animatable
    ](mut self, id: NodeId, prop: Prop[T], active: T, enter: Anim, rest: T, leave: Anim):
        if not self.slot(id):
            return
        self.store.cancel_pending_for_raw(id, prop.id, T.LANES)
        self.animate(id, prop, active, enter)
        self.animate(id, prop, rest, leave)

    def animate_with_velocity[
        T: Animatable
    ](mut self, id: NodeId, prop: Prop[T], target: T, velocity: T, anim: Anim):
        var s = self.promote_id(id)
        if not s:
            return
        var i = s.value()
        self.ensure_prop_raw(i, prop.id, prop.cls, T.LANES)
        var t = self.store.animate_with_velocity_lanes(
            id, prop.id, prop.cls, target.write_lanes(), velocity.write_lanes(), T.LANES, anim.copy()
        )
        self.record_track(i, prop.id, t, True)
        self.intent(id, Intent.for_prop(prop.id), anim.curve.logical_duration())

    def animate_offset_axes(mut self, id: NodeId, to: Vec2, x: Spring, y: Spring):
        var s = self.promote_id(id)
        if not s:
            return
        var i = s.value()
        var tid: TrackId
        var existing = self.sync_node_track_raw(i, prop_OFFSET().id)
        if existing:
            tid = existing.value()
        else:
            self.track_set(i, prop_OFFSET(), Vec2.ZERO())
            tid = self.node_track(i, prop_OFFSET().id).value()
        self.store.set_scene_owned(tid, True)
        self.store.flush_due_track(tid)
        var v = self.store.sample_velocity(id, prop_OFFSET()).or_else(Vec2.ZERO())
        self.store.animate_axes_2(tid.index_usize(), to.x, to.y, Anim.from_spring(x), Anim.from_spring(y), v.x, v.y)
        self.mark_dirty(i)
        self.intent(id, Intent.POSITION, max(x.duration, y.duration))

    def land_frame(mut self, id: NodeId, frame: Rect):
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        var has_store_frame = self.store.track_len() > 0 and self.store.has(id, prop_FRAME())
        if self.nodes[i].res:
            if self.target_frame(i) == frame and not has_store_frame:
                return
            if not has_store_frame:
                self.queue_resting_frame(i, frame)
                return
            self.promote(i)
        var old = self.nodes[i].frame
        var pending_store_diff = False
        if has_store_frame:
            var g = self.store.get(id, prop_FRAME())
            pending_store_diff = Bool(g) and g.value() != frame
        if (
            old == frame and (not pending_store_diff) and (not self.nodes[i].has_path())
            and (not self.store.is_animating(id, prop_FRAME()))
        ):
            return
        if frame.w != old.w:
            self.rebase_trailing(i, frame.w - old.w)
        if frame.h != old.h:
            self.rebase_vertical(i, frame.h - old.h)
        if self.nodes[i].has_path():
            self.end_path(i)
        self.nodes[i].frame = frame
        self.frame_land_gen_ += 1
        if has_store_frame or self.node_track(i, prop_FRAME().id):
            self.nodes[i].edge_frame = False
            self.track_set(i, prop_FRAME(), frame)
        else:
            self.nodes[i].edge_frame = not rect_edges_roundtrip_exact(frame)
        self.mark_dirty(i)

    def set[T: Animatable](mut self, id: NodeId, prop: Prop[T], value: T):
        if self.in_flight_to(id, prop, value):
            return
        self.snap(id, prop, value)

    def snap[T: Animatable](mut self, id: NodeId, prop: Prop[T], value: T):
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        var v = value.write_lanes()
        if self.nodes[i].res and not self.resting_at_base_lanes(i, prop.id, v, T.LANES):
            self.promote(i)
        var has_live = Bool(self.sync_node_track_raw(i, prop.id))
        if has_live or not self.is_base_lanes(i, prop.id, v, T.LANES):
            self.track_set_lanes(i, prop.id, prop.cls, v, T.LANES)

    def get[T: Animatable](self, id: NodeId, prop: Prop[T]) -> Optional[T]:
        var s = self.slot(id)
        if not s:
            return Optional[T]()
        var g = self.store.get(self.nodes[s.value()].id, prop)
        if g:
            return g
        ref n = self.nodes[s.value()]
        if n.res and n.pending_frame and prop.id == prop_FRAME().id:
            # A queued instant frame on a resting node is what `get` reports until the next present.
            return Optional[T](T.read_lanes(edges_lanes(n.pending_frame.value())))
        return self.base[T](s.value(), prop.id)

    def is_resting_at(self, id: NodeId, frame: Rect) -> Bool:
        var s = self.slot(id)
        if not s:
            return False
        var i = s.value()
        ref n = self.nodes[i]
        if n.res:
            var cur_r = n.display_frame()
            if n.pending_frame:
                cur_r = Rect.read_lanes(edges_lanes(n.pending_frame.value()))
            return cur_r == frame and (self.store.active_len() == 0 or not self.store.is_node_animating(n.id))
        var cur = n.display_frame()
        var v = self.values(i, prop_FRAME().id)
        if v:
            cur = Rect.read_lanes(v.value())
        return (
            self.presence_resting(i) and (not n.has_path()) and cur == frame
            and (self.store.active_len() == 0 or not self.store.is_node_animating(n.id))
        )

    def is_pose_settled(self, id: NodeId) -> Bool:
        var s = self.slot(id)
        if not s:
            return False
        var i = s.value()
        ref n = self.nodes[i]
        if n.res:
            return True
        var r = self.rests[i]
        return (
            n.is_presented() and (not n.dirty) and (not n.retiring) and (not n.has_path())
            and (not n.ride_trailing) and (not n.has_ride_vertical()) and self.presence_resting(i)
            and (not r.moving) and r.origin_x == r.rest_x and r.origin_y == r.rest_y
            and (self.store.active_len() == 0 or not self.store.is_node_animating(id))
        )

    def ensure_prop[T: Animatable](mut self, i: Int, p: Prop[T]):
        self.ensure_prop_raw(i, p.id, p.cls, T.LANES)

    def ensure_prop_raw(mut self, i: Int, p: PropId, cls: PropClass, n: Int):
        if not self.has_track_raw(i, p):
            var base = self.base_raw(i, p)
            if base:
                var b = base.value()
                self.roundtrip_builtin_base(p, b)
                self.track_set_lanes(i, p, cls, b, n)

    def roundtrip_builtin_base(self, p: PropId, mut l: Lanes):
        if p == prop_FRAME().id:
            var e = edges_lanes(Rect.read_lanes(l))
            for k in range(4):
                l[k] = e[k]
        elif p == prop_FILL().id:
            l = Color.read_lanes(l).write_lanes()

    def has_track[T: Animatable](self, i: Int, p: Prop[T]) -> Bool:
        return self.has_track_raw(i, p.id)

    def has_track_raw(self, i: Int, p: PropId) -> Bool:
        var id = self.nodes[i].id
        var nt = self.node_track(i, p)
        if nt:
            var o = self.store.owner(nt.value())
            if o and o.value()[0] == id and o.value()[1] == p:
                return True
        if p == prop_PRESENCE_OPACITY().id and len(self.presence_opacity_tracks) > 0:
            var t = self.presence_opacity_tracks.get(id.v)
            if t:
                var o = self.store.owner(t.value())
                if o and o.value()[0] == id and o.value()[1] == p:
                    return True
        return self.store.has_raw(id, p)

    def sync_node_track[T: Animatable](mut self, i: Int, p: Prop[T]) -> Optional[TrackId]:
        return self.sync_node_track_raw(i, p.id)

    def sync_node_track_raw(mut self, i: Int, p: PropId) -> Optional[TrackId]:
        var id = self.nodes[i].id
        var had_stale_cache = False
        if Int(p.v) < B:
            var nt = self.node_track(i, p)
            if nt:
                var o = self.store.owner(nt.value())
                if o and o.value()[0] == id and o.value()[1] == p:
                    return nt
                self.clear_node_track(i, p)
                had_stale_cache = True
        elif p == prop_PRESENCE_OPACITY().id and len(self.presence_opacity_tracks) > 0:
            var tid = self.presence_opacity_tracks.get(id.v)
            if tid:
                var o = self.store.owner(tid.value())
                if o and o.value()[0] == id and o.value()[1] == p:
                    return tid
                _ = self.presence_opacity_tracks.pop(id.v, TrackId(0, 0))
                had_stale_cache = True
        var found = self.store.track_id_raw(id, p)
        if not found:
            if had_stale_cache:
                self.mark_changed(i, p)
            return Optional[TrackId]()
        if Int(p.v) < B:
            self.set_node_track(i, p, found.value())
        elif p == prop_PRESENCE_OPACITY().id:
            self.presence_opacity_tracks[id.v] = found.value()
        if had_stale_cache:
            self.mark_changed(i, p)
        return found

    def bind_existing_store_tracks(mut self, i: Int):
        var id = self.nodes[i].id
        if not self.store.has_node_tracks(id):
            return
        var tracks = self.store.node_tracks(id)
        for k in range(len(tracks)):
            var p = tracks[k][0]
            var tid = tracks[k][1]
            if Int(p.v) < B:
                self.set_node_track(i, p, tid)
            elif p == prop_PRESENCE_OPACITY().id:
                self.presence_opacity_tracks[id.v] = tid
            self.mark_changed(i, p)

    def is_base_lanes(self, i: Int, p: PropId, value: Lanes, n: Int) -> Bool:
        var base = self.base_raw(i, p)
        if not base:
            return False
        var b = base.value()
        self.roundtrip_builtin_base(p, b)
        for k in range(n):
            if b[k] != value[k]:
                return False
        return True

    def at_base[T: Animatable](self, i: Int, p: Prop[T], value: T) -> Bool:
        return (not self.has_track_raw(i, p.id)) and self.is_base_lanes(i, p.id, value.write_lanes(), T.LANES)

    def base[T: Animatable](self, i: Int, p: PropId) -> Optional[T]:
        var b = self.base_raw(i, p)
        if b:
            return Optional[T](T.read_lanes(b.value()))
        return Optional[T]()

    def base_raw(self, i: Int, p: PropId) -> Optional[Lanes]:
        ref n = self.nodes[i]
        var l = Lanes(0)
        if p == prop_OPACITY().id:
            l[0] = n.opacity
        elif p == prop_SCALE().id or p == prop_PRESENCE().id or p == prop_PRESENCE_OPACITY().id:
            l[0] = 1.0
        elif p == prop_FRAME().id:
            l = edges_lanes(n.frame)
        elif p == prop_RADIUS().id:
            l = self.node_visual(i)[0].write_lanes()
        elif p == prop_FILL().id:
            l = self.node_visual(i)[1].write_lanes()
        elif p == prop_OFFSET().id or p == prop_ROTATION().id or p == prop_BLUR().id or p == prop_MASK().id:
            pass
        else:
            return Optional[Lanes]()
        return Optional[Lanes](l)

    def track_set[T: Animatable](mut self, i: Int, p: Prop[T], value: T):
        self.track_set_lanes(i, p.id, p.cls, value.write_lanes(), T.LANES)

    def track_set_lanes(mut self, i: Int, p: PropId, cls: PropClass, value: Lanes, n: Int):
        var r = self.store.set_changed_lanes(self.nodes[i].id, p, cls, value, n)
        self.record_track(i, p, r[0], r[1])

    def track_animate[T: Animatable](mut self, i: Int, p: Prop[T], target: T, var anim: Anim):
        self.track_animate_lanes(i, p.id, p.cls, target.write_lanes(), T.LANES, anim^)

    def track_animate_lanes(mut self, i: Int, p: PropId, cls: PropClass, target: Lanes, n: Int, var anim: Anim):
        var r = self.store.animate_changed_lanes(self.nodes[i].id, p, cls, target, n, anim^)
        self.record_track(i, p, r[0], r[1])

    def record_track(mut self, i: Int, p: PropId, id: TrackId, changed: Bool):
        self.store.set_scene_owned(id, True)
        if Int(p.v) < B:
            self.set_node_track(i, p, id)
        elif p == prop_PRESENCE_OPACITY().id:
            self.presence_opacity_tracks[self.nodes[i].id.v] = id
        if changed:
            self.mark_changed(i, p)

    # ------------------------------------------------------------------------------------------
    # trailing.rs

    def set_ride_trailing(mut self, id: NodeId, on: Bool):
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        if self.nodes[i].res:
            if not on:
                return
            self.promote(i)
        if self.nodes[i].ride_trailing != on:
            self.nodes[i].ride_trailing = on
            self.mark_dirty(i)

    def rebase_trailing(mut self, i: Int, dw: Float32):
        var c = self.nodes[i].first_child
        while c != NONE:
            var k = Int(c)
            if self.nodes[k].ride_trailing:
                var frame_track = self.sync_node_track(k, prop_FRAME())
                self.nodes[k].frame.x += dw
                if self.nodes[k].path:
                    self.nodes[k].path.value().end_local.x += dw
                if frame_track:
                    self.store.translate(frame_track.value().index_usize(), Lanes(dw, 0.0, dw, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
                self.mark_dirty(k)
            c = self.nodes[k].next_sibling

    def set_ride_vertical(mut self, id: NodeId, factor_in: Float32):
        var factor = min(max(factor_in, Float32(0.0)), Float32(1.0)) if isfinite(factor_in) else Float32(0.0)
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        if self.nodes[i].res:
            if factor == 0.0:
                return
            self.promote(i)
        if self.nodes[i].ride_vertical != factor:
            self.nodes[i].ride_vertical = factor
            self.mark_dirty(i)

    def ride_vertical(self, id: NodeId) -> Float32:
        var s = self.slot(id)
        if s:
            return self.nodes[s.value()].ride_vertical
        return 0.0

    def translate_root_y(mut self, id: NodeId, dy: Float32):
        if dy == 0.0 or not isfinite(dy):
            return
        var s = self.promote_id(id)
        if s:
            var i = s.value()
            var frame_track = self.sync_node_track(i, prop_FRAME())
            self.nodes[i].frame.y += dy
            self.frame_land_gen_ += 1
            if self.nodes[i].path:
                self.nodes[i].path.value().end_local.y += dy
            if frame_track:
                self.store.translate(frame_track.value().index_usize(), Lanes(0.0, dy, 0.0, dy, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
            self.mark_dirty(i)
        for k in range(len(self.travelling)):
            var slot = Int(self.travelling[k])
            if self.nodes[slot].path:
                self.nodes[slot].path.value().start.y += dy
            else:
                continue
            self.mark_dirty(slot)

    def rebase_vertical(mut self, i: Int, dh: Float32):
        var c = self.nodes[i].first_child
        while c != NONE:
            var k = Int(c)
            var factor = self.nodes[k].ride_vertical
            if factor != 0.0:
                var dy = dh * factor
                var frame_track = self.sync_node_track(k, prop_FRAME())
                self.nodes[k].frame.y += dy
                if self.nodes[k].path:
                    self.nodes[k].path.value().end_local.y += dy
                if frame_track:
                    self.store.translate(frame_track.value().index_usize(), Lanes(0.0, dy, 0.0, dy, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
                self.mark_dirty(k)
            c = self.nodes[k].next_sibling

    def trail_dual(self, i: Int) -> D:
        if (not self.nodes[i].ride_trailing) or self.nodes[i].parent == NONE:
            return D.c(0.0)
        var p = Int(self.nodes[i].parent)
        var w = self.world_dual(p)
        return w[2].sub(w[0]).sub(D.c(self.nodes[p].frame.w))

    def trail_y_dual(self, i: Int) -> D:
        if (not self.nodes[i].has_ride_vertical()) or self.nodes[i].parent == NONE:
            return D.c(0.0)
        var p = Int(self.nodes[i].parent)
        var w = self.world_dual(p)
        return w[3].sub(w[1]).sub(D.c(self.nodes[p].frame.h)).mul(D.c(self.nodes[i].ride_vertical))

    # ------------------------------------------------------------------------------------------
    # layout.rs

    def set_frame(mut self, id: NodeId, frame: Rect, anim: LayoutAnim):
        self.set_frame_drawn(id, frame, anim, Vec2.ZERO(), Vec2.ZERO())

    def set_frame_drawn(
        mut self, id: NodeId, frame: Rect, anim: LayoutAnim, drawn_off: Vec2, drawn_vel: Vec2
    ):
        """`drawn` upstream is `[offset, velocity]`: where the node is drawn off its frame, and how fast."""
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        var has_store_frame = self.store.track_len() > 0 and self.store.has(id, prop_FRAME())
        if self.nodes[i].res:
            if self.target_frame(i) == frame and not has_store_frame:
                return
            if anim.eq_instant() and not has_store_frame:
                self.queue_resting_frame(i, frame)
                return
            self.promote(i)
        var old = self.nodes[i].frame
        var pending_store_diff = False
        if has_store_frame:
            var g = self.store.get(id, prop_FRAME())
            pending_store_diff = Bool(g) and g.value() != frame
        if (
            old == frame and (not has_store_frame) and (not self.nodes[i].has_path())
            and not self.node_track(i, prop_FRAME().id)
        ):
            return
        if frame.w != old.w:
            self.rebase_trailing(i, frame.w - old.w)
        if frame.h != old.h:
            self.rebase_vertical(i, frame.h - old.h)
        var had_path = self.nodes[i].has_path()
        var is_inst = anim.eq_instant()
        if is_inst and (not had_path) and self.in_flight_to(id, prop_FRAME(), frame):
            return
        if is_inst and (had_path or pending_store_diff or self.store.is_animating(id, prop_FRAME())):
            if had_path:
                self.end_path(i)
            self.nodes[i].frame = frame
            self.frame_land_gen_ += 1
            if has_store_frame or self.node_track(i, prop_FRAME().id):
                self.nodes[i].edge_frame = False
                self.track_set(i, prop_FRAME(), frame)
            else:
                self.nodes[i].edge_frame = not rect_edges_roundtrip_exact(frame)
            self.mark_dirty(i)
            return
        if old == frame and not had_path:
            var store_target_diff = False
            if has_store_frame:
                var tid = self.store.track_id(id, prop_FRAME())
                if tid:
                    var t = tid.value().index_usize()
                    var skip = self.store.is_scene_owned(tid.value()) and self.store.is_active_decay(t)
                    store_target_diff = (not skip) and self.store.lane_targets_4(t) != frame.edges()
            if not store_target_diff:
                return
        if is_inst and (not has_store_frame) and not self.node_track(i, prop_FRAME().id):
            self.intent(id, Intent.POSITION | Intent.SIZE, 0.0)
            self.nodes[i].frame = frame
            self.frame_land_gen_ += 1
            self.nodes[i].edge_frame = not rect_edges_roundtrip_exact(frame)
            self.mark_dirty(i)
            return
        var ms: Float32
        match anim.x.curve:
            case Curve.Spring(sp):
                ms = sp.duration
            case _:
                ms = anim.x.curve.logical_duration()
        self.intent(id, Intent.POSITION | Intent.SIZE, ms)
        if anim.travel == Travel.Screen and not self.store.reduced_motion():
            var start = SIMD[DType.float32, 4](0)
            var vel = SIMD[DType.float32, 4](0)
            if self.nodes[i].path:
                var pth = self.nodes[i].path.value()
                var e = self.path_dual(i, pth, pth.origin)
                for k in range(4):
                    start[k] = e[k].x
                    vel[k] = e[k].v
            else:
                var e = self.laid_dual(i)
                var off = self.lanes_dual2(i, prop_OFFSET().id, 0.0)
                for k in range(4):
                    var sd = e[k].add(off[k % 2])
                    start[k] = sd.x
                    vel[k] = sd.v
            for k in range(4):
                var offset = drawn_off.x if k % 2 == 0 else drawn_off.y
                var speed = drawn_vel.x if k % 2 == 0 else drawn_vel.y
                start[k] += offset
                vel[k] += speed
            self.nodes[i].frame = frame
            self.frame_land_gen_ += 1
            self.start_path(i, start, vel, anim)
            return
        if had_path:
            # Leave screen travel: continue in parent space from the exact current place.
            var ew = self.exact_world(i)
            var w = ew[0]
            var wv = ew[1]
            var pov = self.parent_origin_exact(i)
            var po = pov[0]
            var pv = pov[1]
            var trail = self.trail_dual(i)
            po.x += trail.x
            pv.x += trail.v
            var trail_y = self.trail_y_dual(i)
            po.y += trail_y.x
            pv.y += trail_y.v
            var off = self.lanes_dual2(i, prop_OFFSET().id, 0.0)
            po.x += off[0].x
            po.y += off[1].x
            pv.x += off[0].v
            pv.y += off[1].v
            var local = Rect.from_edges(w[0] - po.x, w[1] - po.y, w[2] - po.x, w[3] - po.y)
            var lv = Lanes(0)
            lv[0] = wv[0] - pv.x
            lv[1] = wv[1] - pv.y
            lv[2] = wv[2] - pv.x
            lv[3] = wv[3] - pv.y
            self.end_path(i)
            self.track_set(i, prop_FRAME(), local)
            var t = self.node_track(i, prop_FRAME().id).value()
            # Give the lanes their velocity, then retarget per axis.
            _ = self.store.animate_raw(
                t.index_usize(), edges_lanes(local), 4, Anim.from_spring(Spring(0.5, 0.0)), Optional[Lanes](lv)
            )
        else:
            var ft = self.node_track(i, prop_FRAME().id)
            if (not ft) or (not self.store.contains(ft.value())):
                var tid = self.store.track_id(id, prop_FRAME())
                if tid:
                    self.set_node_track(i, prop_FRAME().id, tid.value())
                else:
                    self.track_set(i, prop_FRAME(), old)
        self.nodes[i].frame = frame
        self.frame_land_gen_ += 1
        self.nodes[i].edge_frame = False
        var tid = self.node_track(i, prop_FRAME().id).value()
        self.store.set_scene_owned(tid, True)
        var t = tid.index_usize()
        var cur4 = self.store.lane_targets_4(t)
        var cur = Lanes(0)
        for k in range(4):
            cur[k] = cur4[k]
        var e = edges_lanes(frame)
        var token = anim.y.token if anim.y.token != 0 else anim.x.token
        if anim.lead:
            var lead_anim = anim.lead.value().lead.copy()
            lead_anim.token = 0
            var trail_anim = anim.lead.value().trail.copy()
            trail_anim.token = 0
            for axis in range(2):
                var a = axis
                var b = axis + 2
                var sa: Anim
                var sb: Anim
                if e[a] + e[b] > cur[a] + cur[b]:
                    sa = trail_anim.copy()
                    sb = lead_anim.copy()
                else:
                    sa = lead_anim.copy()
                    sb = trail_anim.copy()
                var tg = cur
                tg[a] = e[a]
                _ = self.store.animate_raw(t, tg, 4, sa^, Optional[Lanes]())
                cur[a] = e[a]
                tg = cur
                tg[b] = e[b]
                if axis == 1:
                    sb.token = token
                _ = self.store.animate_raw(t, tg, 4, sb^, Optional[Lanes]())
                cur[b] = e[b]
        else:
            # X edges on the X curve, Y edges on the Y curve; unchanged lanes are skipped.
            var tgx = cur
            tgx[0] = e[0]
            tgx[2] = e[2]
            var ax = anim.x.copy()
            ax.token = 0
            _ = self.store.animate_raw(t, tgx, 4, ax^, Optional[Lanes]())
            var ay = anim.y.copy()
            ay.token = token
            _ = self.store.animate_raw(t, e, 4, ay^, Optional[Lanes]())
        self.mark_dirty(i)

    def parent_target_origin(self, i: Int) -> Vec2:
        var o = Vec2.ZERO()
        var p = self.nodes[i].parent
        while p != NONE:
            var f = self.nodes[Int(p)].frame
            o.x += f.x
            o.y += f.y
            p = self.nodes[Int(p)].parent
        return o

    def exact_world(self, i: Int) -> Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]:
        var e = self.world_dual(i)
        var x = SIMD[DType.float32, 4](0)
        var v = SIMD[DType.float32, 4](0)
        for k in range(4):
            x[k] = e[k].x
            v[k] = e[k].v
        return (x, v)

    def exact_shown(self, i: Int) -> Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]:
        var w = self.world_dual(i)
        var o = self.origin_dual(i)
        var e = List[D]()
        e.append(o[0])
        e.append(o[1])
        e.append(o[0].add(w[2].sub(w[0])))
        e.append(o[1].add(w[3].sub(w[1])))
        var x = SIMD[DType.float32, 4](0)
        var v = SIMD[DType.float32, 4](0)
        for k in range(4):
            x[k] = e[k].x
            v[k] = e[k].v
        return (x, v)

    def sampling_error(self) -> Tuple[Int, Float32]:
        var count = 0
        var error = Float32(0.0)
        for k in range(len(self.order)):
            var i = Int(self.order[k])
            ref n = self.nodes[i]
            if (not n.alive) or (not n.is_presented()):
                continue
            var shown_rect = self.presented_snap.snap_rect(Rect(n.origin.x, n.origin.y, n.world.w, n.world.h))
            var w = self.world_dual(i)
            var o = self.origin_dual(i)
            var ideal = SIMD[DType.float32, 4](o[0].x, o[1].x, o[0].x + w[2].x - w[0].x, o[1].x + w[3].x - w[1].x)
            var se = shown_rect.edges()
            for j in range(4):
                error = max(error, abs(se[j] - ideal[j]) * self.store.pixel_scale())
                count += 1
        return (count, error)

    def parent_origin_exact(self, i: Int) -> Tuple[Vec2, Vec2]:
        var p = self.nodes[i].parent
        if p == NONE:
            return (Vec2.ZERO(), Vec2.ZERO())
        var o = self.origin_dual(Int(p))
        return (Vec2(o[0].x, o[1].x), Vec2(o[0].v, o[1].v))

    def lanes_dual2(self, i: Int, p: PropId, fill: Float32) -> List[D]:
        """Two-lane `lanes_dual` starting from the constant `fill`."""
        var out = List[D]()
        out.append(D.c(fill))
        out.append(D.c(fill))
        var t = self.node_track(i, p)
        if t:
            var s = self.sample(t.value())
            if s:
                out[0] = D(s.value()[0][0], s.value()[1][0])
                out[1] = D(s.value()[0][1], s.value()[1][1])
        return out^

    def world_dual(self, i: Int) -> List[D]:
        if self.nodes[i].path:
            return self.path_dual(i, self.nodes[i].path.value(), self.parent_target_origin(i))
        return self.laid_dual(i)

    def path_dual(self, i: Int, path: Path, origin: Vec2) -> List[D]:
        var p = self.lanes_dual2(i, prop_TRAVEL().id, 1.0)
        var off = self.lanes_dual2(i, prop_OFFSET().id, 0.0)
        var s = path.start.edges()
        var end = path.end_local.translated(origin).edges()
        var out = List[D]()
        for k in range(4):
            var e = D.c(end[k]).add(off[k % 2])
            out.append(D.c(s[k]).add(e.sub(D.c(s[k])).mul(p[k % 2])))
        return out^

    def origin_dual(self, i: Int) -> List[D]:
        var w = self.world_dual(i)
        var off = List[D]()
        off.append(D.c(0.0))
        off.append(D.c(0.0))
        if not self.nodes[i].has_path():
            off = self.lanes_dual2(i, prop_OFFSET().id, 0.0)
        var p = D.c(1.0)
        var pt = self.node_track(i, prop_PRESENCE().id)
        if pt:
            var s = self.sample(pt.value())
            if s:
                p = D(s.value()[0][0], s.value()[1][0])
        var pair = self.presence_pair(i)
        var at0 = pair[0]
        var at1 = pair[1]
        var size = List[D]()
        size.append(w[2].sub(w[0]))
        size.append(w[3].sub(w[1]))
        var reduced = self.store.reduced_motion()
        var out = List[D]()
        for a in range(2):
            var o = w[a].add(off[a])
            if not reduced:
                var fx2 = D.c(at0[2 + a]).mul(D.c(1.0).sub(p)).add(D.c(at1[2 + a]).mul(p))
                var fx4 = D.c(at0[4 + a]).mul(D.c(1.0).sub(p)).add(D.c(at1[4 + a]).mul(p))
                o = o.add(fx2).add(fx4.mul(size[a]))
            out.append(o)
        return out^

    def laid_dual(self, i: Int) -> List[D]:
        ref n = self.nodes[i]
        var fe = n.frame.edges()
        var local = List[D]()
        for k in range(4):
            local.append(D.c(fe[k]))
        var ft = self.node_track(i, prop_FRAME().id)
        if ft:
            var s = self.sample(ft.value())
            if s:
                for k in range(4):
                    local[k] = D(s.value()[0][k], s.value()[1][k])
        if n.parent == NONE:
            return local^
        var o = self.origin_dual(Int(n.parent))
        o[0] = o[0].add(self.trail_dual(i))
        o[1] = o[1].add(self.trail_y_dual(i))
        var out = List[D]()
        for k in range(4):
            out.append(local[k].add(o[k % 2]))
        return out^

    # ------------------------------------------------------------------------------------------
    # travel.rs

    def match_geometry(mut self, from_: NodeId, to: NodeId, anim: LayoutAnim):
        self.match_geometry_offset(from_, to, Vec2.ZERO(), anim)

    def match_geometry_offset(mut self, from_: NodeId, to: NodeId, offset: Vec2, anim: LayoutAnim):
        self.match_geometry_scaled(from_, to, 1.0, Vec2.ZERO(), Vec2.ZERO(), offset, anim)

    def match_geometry_scaled(
        mut self,
        from_: NodeId,
        to: NodeId,
        scale: Float32,
        anchor: Vec2,
        anchor_to: Vec2,
        offset: Vec2,
        anim: LayoutAnim,
    ):
        var fa = self.promote_id(from_)
        if not fa:
            return
        var sv = self.exact_shown(fa.value())
        var start = sv[0]
        var vel = sv[1]
        for k in range(4):
            var off = offset.x if k % 2 == 0 else offset.y
            var anc = anchor.x if k % 2 == 0 else anchor.y
            var anc_to = anchor_to.x if k % 2 == 0 else anchor_to.y
            start[k] = anc_to + (start[k] + off - anc) * scale
            vel[k] *= scale
        self.finish_match(from_, to, start, vel, scale, anim)

    def match_geometry_from_flight(
        mut self, from_: NodeId, to: NodeId, delta: SIMD[DType.float32, 4], radius_scale: Float32, anim: LayoutAnim
    ):
        var fa = self.promote_id(from_)
        if not fa:
            return
        var a = fa.value()
        var sv = self.exact_shown(a)
        var start = sv[0]
        var vel = sv[1]
        var travel = self.lanes_dual2(a, prop_TRAVEL().id, 1.0)
        for k in range(4):
            start[k] += delta[k] * travel[k % 2].x
            vel[k] += delta[k] * travel[k % 2].v
        self.finish_match(from_, to, start, vel, radius_scale, anim)

    def finish_match(
        mut self,
        from_: NodeId,
        to: NodeId,
        start: SIMD[DType.float32, 4],
        vel: SIMD[DType.float32, 4],
        radius_scale: Float32,
        anim: LayoutAnim,
    ):
        var sa = self.promote_id(from_)
        var sb = self.promote_id(to)
        if (not sa) or (not sb):
            return
        var a = sa.value()
        var b = sb.value()
        if self.store.reduced_motion() and not anim.is_instant():
            self.remove(from_)
            var token = anim.y.token if anim.y.token != 0 else anim.x.token
            var sp_tid = self.store.track_id(to, prop_PRESENCE())
            var fx_tid = self.store.track_id(to, prop_PRESENCE_OPACITY())
            var sp_active = False
            if sp_tid and self.store.is_active(sp_tid.value()):
                var tg = self.store.target(to, prop_PRESENCE())
                sp_active = Bool(tg) and tg.value().v == 1.0
            var fx_active = False
            if fx_tid and self.store.is_active(fx_tid.value()):
                var tg = self.store.target(to, prop_PRESENCE_OPACITY())
                fx_active = Bool(tg) and tg.value().v == 1.0
            if self.presence_entering(b) and (sp_active or fx_active):
                # Keep an already-active entrance fade intact; only strip transient blur.
                var pr = self.presence_of(b)
                if pr.kind == PKind.Entering and (pr.at0[6] != 0.0 or pr.at1[6] != 0.0):
                    pr.at0[6] = 0.0
                    pr.at1[6] = 0.0
                    self.set_presence(b, pr)
                    self.mark_dirty(b)
                self.bind_reduced_match_completion(to, token)
                return
            if (not self.presence_entering(b)) and self.node_transition(b).insertion == Effect.IDENTITY():
                if self.presence_exiting(b):
                    var acts = self.phase_step(b, Event.Appear())
                    self.apply(b, acts^)
                self.bind_reduced_match_completion(to, token)
                return
            var entrance = self.enter_anim(b)
            entrance.preserve_reduced_easing = False
            var fx_entrance = self.enter_opacity_anim(b)
            if not fx_entrance:
                if self.presence_opacity_track(b):
                    var c = entrance.copy()
                    c.token = 0
                    fx_entrance = Optional[Anim](c^)
            if fx_entrance:
                var fa2 = fx_entrance.value().copy()
                fa2.preserve_reduced_easing = False
                fx_entrance = Optional[Anim](fa2^)
            var emit_instant = False
            if token != 0:
                var fx_tok = fx_entrance and fx_entrance.value().token == token
                if entrance.token == token and fx_tok:
                    entrance.token = 0
                elif entrance.token != token and ((not fx_entrance) or fx_entrance.value().token != token):
                    if fx_entrance and fx_entrance.value().token == 0:
                        var fa3 = fx_entrance.value().copy()
                        fa3.token = token
                        fx_entrance = Optional[Anim](fa3^)
                    elif entrance.token == 0:
                        entrance.token = token
                    else:
                        emit_instant = True
            # Reduce Motion's `FadeIn` plays only an opacity fade and strips transient blur.
            var allow_blur = not self.store.reduced_motion()
            var acts = self.phase_step(b, Event.FadeIn(FadeInEv(entrance^, fx_entrance^, allow_blur)))
            self.apply(b, acts^)
            if emit_instant:
                self.track_set(b, prop_TRAVEL(), Vec2.ZERO())
                var ia = Anim.INSTANT()
                ia.token = token
                self.track_animate(b, prop_TRAVEL(), Vec2(1.0, 1.0), ia^)
            return
        var from_vis = self.node_visual(a)
        var from_base_radius = from_vis[0]
        var from_base_fill = from_vis[1]
        var radius = self.current(a, prop_RADIUS()).or_else(from_base_radius)
        if abs(radius_scale - 1.0) > 1e-5:
            radius = Corners(radius.v * radius_scale)
        var fill = self.current(a, prop_FILL()).or_else(from_base_fill)
        var from_rot = self.shown_rotation(a)
        var to_vis = self.node_visual(b)
        var to_radius = to_vis[0]
        var to_fill = to_vis[1]
        # `to` is the one surface from now on: fully present, no presence effect.
        var acts = self.phase_step(b, Event.Appear())
        self.apply(b, acts^)
        self.start_path(b, start, vel, anim)
        if self.nodes[b].path:
            self.nodes[b].path.value().start_rotation = Optional[Float32](from_rot)
        self.track_set(b, prop_RADIUS(), radius)
        var ax = anim.x.copy()
        ax.token = 0
        self.track_animate(b, prop_RADIUS(), to_radius, ax^)
        self.track_set(b, prop_FILL(), fill)
        var ay = anim.y.copy()
        ay.token = 0
        self.track_animate(b, prop_FILL(), to_fill, ay^)
        self.intent(to, Intent.POSITION | Intent.SIZE | Intent.SHAPE, anim.y.curve.logical_duration())
        var start_rect = Rect.from_edges(start[0], start[1], start[2], start[3])
        var own = self.current(b, prop_OFFSET()).or_else(Vec2.ZERO())
        var end_rect = self.nodes[b].frame.translated(self.parent_target_origin(b)).translated(own)
        self.handovers.append(Handover(from_, to, start_rect, end_rect))
        self.remove_now(a)

    def bind_reduced_match_completion(mut self, to: NodeId, token: UInt64):
        if token == 0:
            return
        var sb = self.promote_id(to)
        if not sb:
            return
        var b = sb.value()
        if (not self.presence_entering(b)) and self.node_transition(b).insertion == Effect.IDENTITY():
            self.track_set(b, prop_TRAVEL(), Vec2.ZERO())
            var ia = Anim.INSTANT()
            ia.token = token
            self.track_animate(b, prop_TRAVEL(), Vec2(1.0, 1.0), ia^)
            return
        var sp_tid = self.store.track_id(to, prop_PRESENCE())
        var fx_tid = self.store.track_id(to, prop_PRESENCE_OPACITY())
        var sp_active = False
        if sp_tid and self.store.is_active(sp_tid.value()):
            var tg = self.store.target(to, prop_PRESENCE())
            sp_active = Bool(tg) and tg.value().v == 1.0
        var fx_active = False
        if fx_tid and self.store.is_active(fx_tid.value()):
            var tg = self.store.target(to, prop_PRESENCE_OPACITY())
            fx_active = Bool(tg) and tg.value().v == 1.0
        var sp_tok = self.store.active_token(sp_tid.value()) if (sp_active and sp_tid) else UInt64(0)
        var fx_tok = self.store.active_token(fx_tid.value()) if (fx_active and fx_tid) else UInt64(0)
        if sp_tok == token and fx_tok == token:
            self.store.clear_active_token(sp_tid.value())
            return
        if sp_tok == token or fx_tok == token:
            return
        if fx_active and fx_tok == 0:
            self.store.attach_active_token(fx_tid.value(), token)
        elif sp_active and sp_tok == 0:
            self.store.attach_active_token(sp_tid.value(), token)
        else:
            self.track_set(b, prop_TRAVEL(), Vec2.ZERO())
            var ia = Anim.INSTANT()
            ia.token = token
            self.track_animate(b, prop_TRAVEL(), Vec2(1.0, 1.0), ia^)

    def take_handovers(mut self) -> List[Handover]:
        var h = self.handovers.copy()
        self.handovers.clear()
        return h^

    def path_end(self, id: NodeId) -> Optional[Rect]:
        var s = self.slot(id)
        if not s:
            return Optional[Rect]()
        var i = s.value()
        if not self.nodes[i].path:
            return Optional[Rect]()
        return Optional[Rect](self.nodes[i].path.value().end_local.translated(self.parent_target_origin(i)))

    def launch(mut self, id: NodeId, start: Rect, anim: LayoutAnim):
        var s = self.promote_id(id)
        if not s:
            return
        var i = s.value()
        if self.store.reduced_motion():
            return
        var acts = self.phase_step(i, Event.Appear())
        self.apply(i, acts^)
        self.start_path(i, start.edges(), SIMD[DType.float32, 4](0), anim)
        self.intent(id, Intent.POSITION, anim.y.curve.logical_duration())

    def retarget_drawn(mut self, id: NodeId, frame: Rect, anim: LayoutAnim, offset: Vec2, velocity: Vec2):
        self.set_frame_drawn(id, frame, anim, offset, velocity)

    def path_lead(self, id: NodeId) -> Optional[Tuple[Vec2, Vec2]]:
        var s = self.slot(id)
        if not s:
            return Optional[Tuple[Vec2, Vec2]]()
        var i = s.value()
        if not self.nodes[i].path:
            return Optional[Tuple[Vec2, Vec2]]()
        var path = self.nodes[i].path.value()
        var on = self.path_dual(i, path, path.origin)
        var laid = self.laid_dual(i)
        var off = self.lanes_dual2(i, prop_OFFSET().id, 0.0)
        for k in range(4):
            laid[k] = laid[k].add(off[k % 2])
        # The presented snap step: 1/64 of a device pixel.
        var q = 1.0 / (64.0 * self.store.pixel_scale())
        for k in range(2):
            if abs((on[k + 2].x - on[k].x) - (laid[k + 2].x - laid[k].x)) > q:
                return Optional[Tuple[Vec2, Vec2]]()
        if path.start_rotation:
            var own_rot = self.current(i, prop_ROTATION()).or_else(F32(0.0)).v
            var cur_rot = self.shown_rotation(i)
            var rem = abs(shortest_angle_delta(cur_rot, own_rot))
            var dx = laid[2].x - laid[0].x
            var dy = laid[3].x - laid[1].x
            var radius = 0.5 * hypot(dx, dy)
            if rem * max(radius, Float32(1.0)) > q:
                return Optional[Tuple[Vec2, Vec2]]()
        return Optional[Tuple[Vec2, Vec2]](
            (Vec2(on[0].x - laid[0].x, on[1].x - laid[1].x), Vec2(on[0].v - laid[0].v, on[1].v - laid[1].v))
        )

    def land_path(mut self, id: NodeId):
        var s = self.slot(id)
        if not s:
            return
        var i = s.value()
        if not self.nodes[i].path:
            return
        var path = self.nodes[i].path.value()
        self.end_path(i)
        self.track_set(i, prop_FRAME(), path.end_local)
        self.mark_dirty(i)

    def start_path(mut self, i: Int, start: SIMD[DType.float32, 4], vel: SIMD[DType.float32, 4], anim: LayoutAnim):
        var end_local = self.nodes[i].frame
        var po = self.parent_target_origin(i)
        var own = self.current(i, prop_OFFSET()).or_else(Vec2.ZERO())
        var end = end_local.translated(po).translated(own).edges()
        # Project the current edge velocity onto each axis' path to keep it moving the same way.
        var px = axis_progress_velocity(start[0], start[2], end[0], end[2], vel[0], vel[2])
        var py = axis_progress_velocity(start[1], start[3], end[1], end[3], vel[1], vel[3])
        self.nodes[i].path = Optional[Path](
            Path(Rect.from_edges(start[0], start[1], start[2], start[3]), end_local, po, Optional[Float32]())
        )
        var present = False
        for k in range(len(self.travelling)):
            if Int(self.travelling[k]) == i:
                present = True
        if not present:
            self.travelling.append(UInt32(i))
        self.track_set(i, prop_TRAVEL(), Vec2.ZERO())
        var t = self.node_track(i, prop_TRAVEL().id).value().index_usize()
        self.store.animate_axes_2(t, 1.0, 1.0, anim.x, anim.y, px, py)
        if self.node_track(i, prop_FRAME().id):
            self.track_set(i, prop_FRAME(), end_local)
        self.mark_dirty(i)

    def end_path(mut self, i: Int):
        self.nodes[i].path = Optional[Path]()
        var keep = List[UInt32]()
        for k in range(len(self.travelling)):
            if Int(self.travelling[k]) != i:
                keep.append(self.travelling[k])
        self.travelling = keep^
        var id = self.nodes[i].id
        self.store.remove(id, prop_TRAVEL())
        self.clear_node_track(i, prop_TRAVEL().id)

    def shown_rotation(self, i: Int) -> Float32:
        var own = self.current(i, prop_ROTATION()).or_else(F32(0.0)).v
        if self.nodes[i].path:
            var pth = self.nodes[i].path.value()
            if pth.start_rotation:
                var p = self.current(i, prop_TRAVEL()).or_else(Vec2(1.0, 1.0))
                return blend_rotation(pth.start_rotation.value(), own, 0.5 * (p.x + p.y))
        return own

    # ------------------------------------------------------------------------------------------
    # frame.rs

    def frame_at(mut self, t: Float64) -> FrameOutput:
        """`set_time(t)`, then `frame`."""
        self.set_time(t)
        return self.frame()

    def frame(mut self) -> FrameOutput:
        """Samples every active track at `now()`, finishes exits, and returns the presented values of
        every node that changed. Apply this frame's commits between `set_time` and `frame`."""
        self.store.tick()
        # Keep removals made since the last frame (matched geometry), drop last frame's.
        self.exited.begin()
        for k in range(len(self.to_remove)):
            var i = Int(self.to_remove[k])
            if i < len(self.nodes):
                self.nodes[i].retiring = False
        self.to_remove.clear()
        var presence_id = prop_PRESENCE().id
        var presence_fx_id = prop_PRESENCE_OPACITY().id

        # Presence settles: finish entrances, retire an exit that is still the node's own.
        var evs = List[MotionEvent]()
        for k in range(self.store.event_count()):
            evs.append(self.store.event(k))
        for k in range(len(evs)):
            match evs[k]:
                case MotionEvent.Settled(_, node, p):
                    if p != presence_id and p != presence_fx_id:
                        continue
                    var s = self.index.get(node.v)
                    if not s:
                        continue
                    var idx = Int(s.value())
                    var nt = self.node_track(idx, presence_id)
                    var spatial = (not nt) or self.store.is_settled(nt.value())
                    var fxt = self.presence_opacity_tracks.get(self.nodes[idx].id.v)
                    var fx = (len(self.presence_opacity_tracks) == 0) or (not fxt) or self.store.is_settled(fxt.value())
                    if not (spatial and fx):
                        continue
                    var acts = self.phase_step(idx, Event.Settle())
                    for a in range(len(acts)):
                        match acts[a]:
                            case Act.Retire():
                                if not self.nodes[idx].retiring:
                                    self.nodes[idx].retiring = True
                                    self.to_remove.append(UInt32(idx))
                            case _:
                                pass
                case _:
                    pass
        # An exit nobody can see is over. When a node runs a separate effects track, only that
        # track drives opacity.
        var retire = self.to_remove.copy()
        self.to_remove.clear()
        var touched = self.store.touched_tracks()
        for k in range(len(touched)):
            var t = touched[k][0]
            var node = touched[k][1]
            var p = touched[k][2]
            if p != presence_id and p != presence_fx_id:
                continue
            var s = self.index.get(node.v)
            if not s:
                continue
            var idx = Int(s.value())
            if (not self.presence_exiting(idx)) or self.nodes[idx].retiring:
                continue
            if p == presence_id and len(self.presence_opacity_tracks) > 0 and node.v in self.presence_opacity_tracks:
                continue
            var vv = self.store.values_of(t)
            if not vv:
                continue
            var acts = self.phase_step(idx, Event.Faded(vv.value()[0]))
            for a in range(len(acts)):
                match acts[a]:
                    case Act.Retire():
                        if not self.nodes[idx].retiring:
                            self.nodes[idx].retiring = True
                            retire.append(UInt32(idx))
                    case _:
                        pass
        self.to_remove = retire^
        # Promote any resting node whose tracks were mutated directly via `store_mut()`.
        if self.resting_live > 0:
            for k in range(len(touched)):
                var ts = self.index.get(touched[k][1].v)
                if ts and self.nodes[Int(ts.value())].res:
                    self.promote(Int(ts.value()))
        # Mark what moved; refresh the track cache from the store.
        for k in range(len(touched)):
            var tid = touched[k][0]
            var node = touched[k][1]
            var p = touched[k][2]
            var s = self.index.get(node.v)
            if s:
                var idx = Int(s.value())
                if Int(p.v) < B:
                    self.set_node_track(idx, p, tid)
                elif p == presence_fx_id:
                    self.presence_opacity_tracks[node.v] = tid
                self.mark_changed(idx, p)
        # Screen travel ends once it has arrived and no ancestor is still moving or transitioning.
        var k = 0
        while k < len(self.travelling):
            var i = Int(self.travelling[k])
            var travel = self.node_track(i, prop_TRAVEL().id)
            var arrived = (not travel) or (not self.store.is_active(travel.value()))
            if arrived and not self.ancestor_moving(i):
                var end_local = self.nodes[i].frame
                if self.nodes[i].path:
                    end_local = self.nodes[i].path.value().end_local
                self.end_path(i)
                self.track_set(i, prop_FRAME(), end_local)
                continue
            var po = self.parent_target_origin(i)
            if self.nodes[i].path:
                self.nodes[i].path.value().origin = po
            k += 1
        if self.order_dirty:
            self.rebuild_order()
        self.out.clear()
        self.changed_ids_.clear()
        self.changed_truncated = False
        self.paint_changed_.clear()
        self.origin_moved_.clear()
        # Written first, so this frame's own values for the same nodes win.
        self.drain_late_into_out()
        self.present_dirty()
        for k2 in range(len(self.to_remove)):
            var i = Int(self.to_remove[k2])
            if self.nodes[i].alive:
                self.remove_now(i)
            else:
                self.nodes[i].retiring = False
        self.to_remove.clear()
        self.exited.end()
        self.store.seal_events()
        var animating = self.store.running()
        var events_out = List[MotionEvent]()
        for k2 in range(self.store.event_count()):
            events_out.append(self.store.event(k2))
        if self.trace:
            self.trace.value().frame(self.store.now(), self.out, self.exited.items, events_out, self.intents)
            self.intents.clear()
        return FrameOutput(self.out.copy(), self.exited.items.copy(), events_out^, animating)

    def drain_late_into_out(mut self):
        if len(self.late) == 0:
            return
        for k in range(len(self.late)):
            self.paint_changed_.append(self.late[k].node)
            self.push_changed(self.late[k].copy())
        self.late.clear()

    def set_changed_snapshot_limit(mut self, limit: Optional[Int]):
        # Port of upstream `set_changed_snapshot_limit` (control.rs), step 58.4.
        if not limit:
            if not self.changed_truncated:
                self.changed_ids_.clear()
        elif not self.changed_limit and not self.changed_truncated and len(self.out) > 0:
            self.changed_ids_.clear()
            for k in range(len(self.out)):
                self.changed_ids_.append(self.out[k].node)
        self.changed_limit = limit

    def changed_snapshots_truncated(self) -> Bool:
        return self.changed_truncated

    def changed_ids(self) -> List[NodeId]:
        return self.changed_ids_.copy()

    def push_changed(mut self, var p: Presented):
        # Port of upstream `push_changed_snapshot` (control.rs): with a limit and no trace, snapshots past
        # the limit are dropped and flag the frame as truncated; every id is still recorded in `changed_ids_`.
        if self.changed_limit or self.changed_truncated:
            self.changed_ids_.append(p.node)
        if self.changed_limit and not self.trace:
            if len(self.out) >= self.changed_limit.value():
                self.changed_truncated = True
                return
        self.out.append(p^)

    def present(mut self):
        """Presents what was set or animated since `frame`, without stepping time."""
        if self.order_dirty:
            self.rebuild_order()
        var from_ = len(self.out)
        self.present_dirty()
        if self.trace:
            for k in range(from_, len(self.out)):
                self.late.append(self.out[k].copy())

    def present_dirty(mut self):
        """Recomputes the presented values of dirty nodes into `out`, in one walk down the tree
        (`order` puts each parent before its children)."""
        var next_pg = self.present_gen_ + 1
        self.present_gen_ = 0 if next_pg == UInt64.max_finite else next_pg
        var scale = self.store.pixel_scale()
        var scale_changed = scale != self.presented_scale
        if scale_changed:
            self.mark_all_dirty(True)
        self.apply_pending_resting_frames()
        self.present_parked_silently()
        if not self.any_dirty and not self.force_full_present:
            self.set_presented_scale(scale)
            return
        var reduced = self.store.reduced_motion()
        self.any_dirty = False
        for k in range(len(self.order)):
            var i = Int(self.order[k])
            var parent = self.nodes[i].parent
            var parent_dirty = parent != NONE and self.nodes[Int(parent)].cascades
            var own = self.nodes[i].dirty or self.nodes[i].paint_dirty
            var cascades = self.nodes[i].dirty or parent_dirty
            self.nodes[i].cascades = cascades
            self.nodes[i].dirty = False
            self.nodes[i].paint_dirty = False
            if own or parent_dirty:
                self.present_node(i, scale, reduced, own, parent_dirty, cascades)
        for k in range(len(self.order)):
            self.nodes[Int(self.order[k])].cascades = False
        if self.order_dirty:
            self.rebuild_order()
        self.set_presented_scale(scale)

    def set_presented_scale(mut self, scale: Float32):
        self.presented_scale = scale
        self.presented_snap = SnapScale.new(scale)

    def present_node(
        mut self, i: Int, scale: Float32, reduced: Bool, own: Bool, parent_dirty: Bool, cascades: Bool
    ):
        var prev = self.nodes[i].last.copy()
        var prev_world = self.nodes[i].world
        var prev_origin = self.nodes[i].origin
        var prev_rest = self.rests[i]
        var prev_scale = self.presented_scale
        var silent = self.nodes[i].res and not Bool(prev)
        var plain = self.plain_active_frame(i)
        var p = (
            self.compute_plain(i, plain.value(), scale, own, parent_dirty)
            if Bool(plain)
            else self.compute(i, scale, reduced, own, parent_dirty)
        )
        var id = p.node
        if cascades or not Bool(prev):
            self.nodes[i].cascaded_intent = UInt8(((p.flags >> 8) & 0xFF) | ((p.flags >> 16) & 0xFF))
        var unchanged = False
        if (not own) and prev:
            unchanged = self.same_paint_pose(prev.value(), p, prev_world, prev_origin, prev_rest, prev_scale, scale, i)
        self.nodes[i].last = Optional[Presented](p.copy())
        if silent:
            # A freshly mounted resting node adopts its pose without emitting anything.
            return
        self.push_changed(p^)
        if not unchanged:
            self.paint_changed_.append(id)
        if not self.nodes[i].res and self.nodes[i].first_child != NONE and self.resting_live > 0:
            # A presented parent that moves (or whose presence is not at rest) promotes its resting children.
            var r = self.rests[i]
            var origin_moving = _dbits(r.origin_x) != _dbits(r.rest_x) or _dbits(r.origin_y) != _dbits(r.rest_y)
            var prev_moving = (
                Bool(prev)
                and (_dbits(prev_rest.origin_x) != _dbits(prev_rest.rest_x) or _dbits(prev_rest.origin_y) != _dbits(prev_rest.rest_y))
            )
            if prev_moving or origin_moving or not self.presence_resting(i):
                var c = self.nodes[i].first_child
                while c != NONE:
                    var nx = self.nodes[Int(c)].next_sibling
                    if self.nodes[Int(c)].res:
                        self.promote(Int(c))
                    c = nx

    def same_paint_pose(
        self,
        prev: Presented,
        cur: Presented,
        prev_world: Rect,
        prev_origin: Vec2,
        pr: Rest,
        prev_scale: Float32,
        scale: Float32,
        i: Int,
    ) -> Bool:
        """Whether the node's paint-visible pose is bit-identical to what was last presented
        (`same_paint_pose_compact`)."""
        var cw = self.nodes[i].world
        var co = self.nodes[i].origin
        var cr = self.rests[i]
        var anim_mask = flags.ANIMATED | flags.ANCESTOR_ANIMATED
        if not (
            _bits(prev_world.x) == _bits(cw.x) and _bits(prev_world.y) == _bits(cw.y)
            and _bits(prev_world.w) == _bits(cw.w) and _bits(prev_world.h) == _bits(cw.h)
            and _bits(prev_origin.x) == _bits(co.x) and _bits(prev_origin.y) == _bits(co.y)
            and pr.origin_x.to_bits[DType.uint64]() == cr.origin_x.to_bits[DType.uint64]()
            and pr.origin_y.to_bits[DType.uint64]() == cr.origin_y.to_bits[DType.uint64]()
            and pr.moving == cr.moving
        ):
            return False
        if cr.moving:
            if not (
                _bits(pr.w) == _bits(cr.w) and _bits(pr.h) == _bits(cr.h)
                and pr.rest_x.to_bits[DType.uint64]() == cr.rest_x.to_bits[DType.uint64]()
                and pr.rest_y.to_bits[DType.uint64]() == cr.rest_y.to_bits[DType.uint64]()
                and ((prev.flags & anim_mask) != 0) == ((cur.flags & anim_mask) != 0)
            ):
                return False
        if not (
            _bits(prev.opacity) == _bits(cur.opacity)
            and _bits(cur.transform.translate.x) == 0 and _bits(cur.transform.translate.y) == 0
            and _bits(prev.transform.scale.x) == _bits(cur.transform.scale.x)
            and _bits(prev.transform.scale.y) == _bits(cur.transform.scale.y)
            and _bits(prev.transform.rotate) == _bits(cur.transform.rotate)
            and _bits(prev.blur) == _bits(cur.blur) and prev.in_flow == cur.in_flow
            and _bits(prev.draw) == _bits(cur.draw) and prev.phase == cur.phase
        ):
            return False
        if scale != prev_scale:
            var snapped = snap_rect(Rect(prev_origin.x, prev_origin.y, prev_world.w, prev_world.h), prev_scale)
            if not (
                _bits(snapped.x) == _bits(cur.rect.x) and _bits(snapped.y) == _bits(cur.rect.y)
                and _bits(snapped.w) == _bits(cur.rect.w) and _bits(snapped.h) == _bits(cur.rect.h)
            ):
                return False
        return (
            _bits(prev.anchor.x) == _bits(cur.anchor.x) and _bits(prev.anchor.y) == _bits(cur.anchor.y)
            and prev.radius == cur.radius and prev.fill == cur.fill and prev.mask == cur.mask
        )

    def ancestor_moving(self, i: Int) -> Bool:
        """An ancestor still moving or changing how it draws its subtree."""
        var props = List[PropId]()
        props.append(prop_FRAME().id)
        props.append(prop_TRAVEL().id)
        props.append(prop_OFFSET().id)
        props.append(prop_PRESENCE().id)
        props.append(prop_SCALE().id)
        props.append(prop_OPACITY().id)
        props.append(prop_BLUR().id)
        var p = self.nodes[i].parent
        while p != NONE:
            var pi = Int(p)
            for k in range(len(props)):
                var pid = props[k]
                if (self.nodes[pi].track_mask & (UInt16(1) << pid.v)) != 0:
                    var t = self.node_track(pi, pid)
                    if t and self.store.is_active(t.value()):
                        return True
            var ft = self.presence_opacity_track(pi)
            if ft and self.store.is_active(ft.value()):
                return True
            p = self.nodes[pi].parent
        return False

    def rest_of(self, i: Int, reduced: Bool) -> Tuple[Rect, Float64, Float64]:
        """Where `compute` would put node `i` with every track at its target."""
        ref n = self.nodes[i]
        var parent = n.parent
        var own = Vec2.ZERO()
        var ot = self.targets(i, prop_OFFSET().id)
        if ot:
            own = Vec2.read_lanes(ot.value())
        var world: Rect
        var world_x64: Float64
        var world_y64: Float64
        if n.path:
            var path = n.path.value()
            var pt = self.targets(i, prop_TRAVEL().id)
            var p0 = Float32(1.0)
            var p1 = Float32(1.0)
            if pt:
                p0 = pt.value()[0]
                p1 = pt.value()[1]
            var s = path.start.edges()
            var e = path.end_local.translated(self.parent_target_origin(i)).translated(own).edges()
            var ed = SIMD[DType.float32, 4](0)
            for k in range(4):
                var pk = p0 if k % 2 == 0 else p1
                ed[k] = s[k] + (e[k] - s[k]) * pk
            world = Rect.from_edges(ed[0], ed[1], ed[2], ed[3])
            world_x64 = Float64(world.x)
            world_y64 = Float64(world.y)
        else:
            var origin_x64 = Float64(0.0)
            var origin_y64 = Float64(0.0)
            if parent != NONE:
                origin_x64 = self.rests[Int(parent)].rest_x
                origin_y64 = self.rests[Int(parent)].rest_y
            var local = n.display_frame()
            var ft = self.targets(i, prop_FRAME().id)
            if ft:
                local = Rect.read_lanes(ft.value())
            var wx64 = origin_x64 + Float64(local.x)
            var wy64 = origin_y64 + Float64(local.y)
            world = Rect(Float32(wx64), Float32(wy64), local.w, local.h)
            world_x64 = wx64
            world_y64 = wy64
        var p = Float32(1.0)
        var prt = self.targets(i, prop_PRESENCE().id)
        if prt:
            p = prt.value()[0]
        var s = self.sample_presence_fx(i, p, p, reduced)
        var applied_own = Vec2.ZERO() if n.path else own
        var rest_x64 = world_x64 + Float64(applied_own.x) + Float64(s[2] + s[4] * world.w)
        var rest_y64 = world_y64 + Float64(applied_own.y) + Float64(s[3] + s[5] * world.h)
        return (Rect(Float32(rest_x64), Float32(rest_y64), world.w, world.h), rest_x64, rest_y64)

    def plain_active_frame(self, i: Int) -> Optional[Rect]:
        """frame.rs `plain_active_frame`: the local frame of an active node that has no track, path, reveal,
        custom anchor, ride or presence look, while no node has a presence opacity track. For such a node
        `compute_plain` gives the same presented value as `compute`, without the track and presence reads."""
        ref n = self.nodes[i]
        if (
            n.track_mask != 0 or n.has_path() or Bool(n.reveal) or (not is_default_anchor(n.anchor))
            or n.ride_trailing or n.has_ride_vertical() or n.presence.is_active()
            or len(self.presence_opacity_tracks) > 0
        ):
            return Optional[Rect]()
        var local = n.display_frame()
        if isfinite(local.w) and isfinite(local.h):
            return Optional[Rect](local)
        return Optional[Rect]()

    def update_plain_pose(
        mut self, i: Int, local: Rect, own_dirty: Bool, parent_dirty: Bool
    ) -> Tuple[Rect, UInt32]:
        """Places plain active node `i` (see `plain_active_frame`): writes its world, origin and rest, and
        returns its shown rect and its paint flags (frame.rs `update_plain_pose`)."""
        var parent = self.nodes[i].parent
        var parent_ox64 = Float64(0.0)
        var parent_oy64 = Float64(0.0)
        var parent_rx64 = Float64(0.0)
        var parent_ry64 = Float64(0.0)
        if parent != NONE:
            var pr = self.rests[Int(parent)]
            parent_ox64 = pr.origin_x
            parent_oy64 = pr.origin_y
            parent_rx64 = pr.rest_x
            parent_ry64 = pr.rest_y
        var wx64 = parent_ox64 + Float64(local.x)
        var wy64 = parent_oy64 + Float64(local.y)
        # `compute` adds `+ 0.0` (and `+ 0.0 * w`), which turns -0.0 into +0.0.
        var shown_x64 = wx64 + 0.0
        var shown_y64 = wy64 + 0.0
        var shown = Rect(Float32(shown_x64), Float32(shown_y64), local.w, local.h)
        var fl: UInt32 = 0
        if own_dirty and not parent_dirty:
            fl |= flags.ANIMATED
        if parent_dirty:
            fl |= flags.ANCESTOR_ANIMATED
            fl |= self.nodes[Int(parent)].parent_intent_bits() << 16
        var still = _dbits(parent_rx64) == _dbits(parent_ox64) and _dbits(parent_ry64) == _dbits(parent_oy64)
        var rest_x64: Float64
        var rest_y64: Float64
        var moving: Bool
        if still:
            rest_x64 = shown_x64
            rest_y64 = shown_y64
            moving = isnan(shown.x) or isnan(shown.y)
        else:
            rest_x64 = parent_rx64 + Float64(local.x) + 0.0
            rest_y64 = parent_ry64 + Float64(local.y) + 0.0
            moving = Rect(Float32(rest_x64), Float32(rest_y64), local.w, local.h) != shown
        self.nodes[i].world = Rect(Float32(wx64), Float32(wy64), local.w, local.h)
        self.nodes[i].origin = Vec2(shown.x, shown.y)
        self.rests[i] = Rest(shown_x64, shown_y64, rest_x64, rest_y64, local.w, local.h, moving)
        return (shown, fl)

    def compute_plain(
        mut self, i: Int, local: Rect, scale: Float32, own_dirty: Bool, parent_dirty: Bool
    ) -> Presented:
        """`compute` for a node that `plain_active_frame` accepts (frame.rs `compute_plain`): the same presented
        values, with the track, presence and mask reads dropped (the identity presence look and no tracks)."""
        var placed = self.update_plain_pose(i, local, own_dirty, parent_dirty)
        var shown = placed[0]
        var fl = placed[1]
        var s = fx_id()
        var nid = self.nodes[i].id
        var par = self.nodes[i].parent
        var own_opacity = self.nodes[i].opacity
        var node_anchor = self.nodes[i].anchor
        var parent_id = Optional[NodeId]()
        if par != NONE:
            parent_id = Optional[NodeId](self.nodes[Int(par)].id)
        var vis = self.node_visual(i)
        var sc = max(Float32(1.0) * s[1], Float32(0.0))
        var in_flow = (not self.presence_exiting(i)) or (not self.node_transition(i).pop_layout)
        var anchor = Vec2(shown.x + node_anchor.x * shown.w, shown.y + node_anchor.y * shown.h)
        return Presented(
            nid,
            parent_id,
            snap_rect(shown, scale),
            min(max(own_opacity * s[0], Float32(0.0)), Float32(1.0)),
            Transform(Vec2.ZERO(), Vec2(sc, sc), Float32(0.0)),
            anchor,
            Float32(0.0),
            vis[0],
            vis[1],
            Mask(),
            self.presence_public(i),
            in_flow,
            fl,
            min(max(s[8], Float32(0.0)), Float32(1.0)),
        )

    def compute(
        mut self, i: Int, scale: Float32, reduced: Bool, own_dirty: Bool, parent_dirty: Bool
    ) -> Presented:
        var parent = self.nodes[i].parent
        var parent_origin_x64 = Float64(0.0)
        var parent_origin_y64 = Float64(0.0)
        if parent != NONE:
            parent_origin_x64 = self.rests[Int(parent)].origin_x
            parent_origin_y64 = self.rests[Int(parent)].origin_y
        var has_path = self.nodes[i].has_path()
        var own_offset = Vec2.ZERO()
        var ov = self.values(i, prop_OFFSET().id)
        if ov:
            own_offset = Vec2.read_lanes(ov.value())
        var world: Rect
        var world_x64: Float64
        var world_y64: Float64
        if has_path:
            var path = self.nodes[i].path.value()
            var tv = self.values(i, prop_TRAVEL().id)
            var p0 = Float32(1.0)
            var p1 = Float32(1.0)
            if tv:
                p0 = tv.value()[0]
                p1 = tv.value()[1]
            var s = path.start.edges()
            var e = path.end_local.translated(self.parent_target_origin(i)).translated(own_offset).edges()
            var ed = SIMD[DType.float32, 4](0)
            for k in range(4):
                var pk = p0 if k % 2 == 0 else p1
                ed[k] = s[k] + (e[k] - s[k]) * pk
            world = Rect.from_edges(ed[0], ed[1], ed[2], ed[3])
            world_x64 = Float64(world.x)
            world_y64 = Float64(world.y)
        else:
            var local = self.nodes[i].display_frame()
            var fv = self.values(i, prop_FRAME().id)
            if fv:
                local = Rect.read_lanes(fv.value())
            var wx64 = parent_origin_x64 + Float64(local.x)
            var wy64 = parent_origin_y64 + Float64(local.y)
            if self.nodes[i].ride_trailing and parent != NONE:
                ref pn = self.nodes[Int(parent)]
                wx64 += Float64(pn.world.w) - Float64(pn.frame.w)
            if self.nodes[i].has_ride_vertical() and parent != NONE:
                ref pn = self.nodes[Int(parent)]
                var rv = Float64(self.nodes[i].ride_vertical)
                wy64 = Float64(local.y) + ((parent_origin_y64 + Float64(pn.world.h) * rv) - Float64(pn.frame.h) * rv)
            world = Rect(Float32(wx64), Float32(wy64), local.w, local.h)
            world_x64 = wx64
            world_y64 = wy64
        var p = Float32(1.0)
        var pv = self.values(i, prop_PRESENCE().id)
        if pv:
            p = pv.value()[0]
        var p_fx = self.presence_opacity_value(i, p)
        var s = self.sample_presence_fx(i, p, p_fx, reduced)
        var own_opacity = self.nodes[i].opacity
        var opv = self.values(i, prop_OPACITY().id)
        if opv:
            own_opacity = opv.value()[0]
        var own_scale = Float32(1.0)
        var scv = self.values(i, prop_SCALE().id)
        if scv:
            own_scale = scv.value()[0]
        var own_rotation = Float32(0.0)
        var rtv = self.values(i, prop_ROTATION().id)
        if rtv:
            own_rotation = rtv.value()[0]
        var rotation = own_rotation
        if has_path:
            var pth = self.nodes[i].path.value()
            if pth.start_rotation:
                var tv = self.values(i, prop_TRAVEL().id)
                var p0 = Float32(1.0)
                var p1 = Float32(1.0)
                if tv:
                    p0 = tv.value()[0]
                    p1 = tv.value()[1]
                rotation = blend_rotation(pth.start_rotation.value(), own_rotation, 0.5 * (p0 + p1))
        var own_blur = Float32(0.0)
        var blv = self.values(i, prop_BLUR().id)
        if blv:
            own_blur = blv.value()[0]
        var base_vis = self.node_visual(i)
        var base_radius = base_vis[0]
        var base_fill = base_vis[1]
        var radius = base_radius
        var rdv = self.values(i, prop_RADIUS().id)
        if rdv:
            radius = Corners.read_lanes(rdv.value())
        var fill = base_fill
        var flv = self.values(i, prop_FILL().id)
        if flv:
            fill = Color.read_lanes(flv.value())
        var own_mask = Sides()
        var mkv = self.values(i, prop_MASK().id)
        if mkv:
            own_mask = Sides.read_lanes(mkv.value())

        var applied_own = Vec2.ZERO() if has_path else own_offset
        var shown_x64 = world_x64 + Float64(applied_own.x) + Float64(s[2] + s[4] * world.w)
        var shown_y64 = world_y64 + Float64(applied_own.y) + Float64(s[3] + s[5] * world.h)
        var shown = Rect(Float32(shown_x64), Float32(shown_y64), world.w, world.h)
        var sc = max(own_scale * s[1], Float32(0.0))
        var blur = max(own_blur + s[6], Float32(0.0))
        if blur < 1.0 / 64.0:
            blur = 0.0
        var mask = Mask(own_mask, Sides())
        var rev = self.nodes[i].reveal
        if rev:
            var rv = rev.value()
            var hidden = min(max(s[7], Float32(0.0)), Float32(1.0))
            if hidden > 0.0:
                var side: Int
                var length: Float32
                match rv.edge:
                    case Edge.Leading:
                        side = 0
                        length = shown.w
                    case Edge.Top:
                        side = 1
                        length = shown.h
                    case Edge.Trailing:
                        side = 2
                        length = shown.w
                    case Edge.Bottom:
                        side = 3
                        length = shown.h
                # The content is hidden behind `edge`: the opposite side's inset grows.
                var opposite = (side + 2) % 4
                mask.inset.v[opposite] += hidden * length
                mask.feather.v[opposite] = rv.feather * min(hidden * length / max(rv.feather, Float32(1e-3)), Float32(1.0))
        var node_anchor = self.nodes[i].anchor
        var anchor = Vec2(shown.x + node_anchor.x * shown.w, shown.y + node_anchor.y * shown.h)
        var fl: UInt32 = 0
        var own_bits: UInt32 = 0
        var mask_bits = self.nodes[i].track_mask
        for k in range(B):
            if (mask_bits & (UInt16(1) << UInt16(k))) != 0:
                var t = self.node_track(i, PropId(UInt16(k)))
                if t and self.store.is_active(t.value()):
                    own_bits |= Intent.for_prop(PropId(UInt16(k)))
        var pot = self.presence_opacity_track(i)
        if pot and self.store.is_active(pot.value()):
            own_bits |= Intent.for_prop(prop_PRESENCE_OPACITY().id)
        if has_path:
            own_bits |= Intent.POSITION | Intent.SIZE
        if own_bits != 0 or (own_dirty and not parent_dirty):
            fl |= flags.ANIMATED
        if parent_dirty:
            fl |= flags.ANCESTOR_ANIMATED
            fl |= self.nodes[Int(parent)].parent_intent_bits() << 16
        fl |= own_bits << 8
        if not mask.is_none():
            fl |= flags.CLIPPED
        if blur > 0.0:
            fl |= flags.FILTERED
        var in_flow = (not self.presence_exiting(i)) or (not self.node_transition(i).pop_layout)
        var parent_id = Optional[NodeId]()
        if parent != NONE:
            parent_id = Optional[NodeId](self.nodes[Int(parent)].id)
        var out = Presented(
            self.nodes[i].id,
            parent_id,
            snap_rect(shown, scale),
            min(max(own_opacity * s[0], Float32(0.0)), Float32(1.0)),
            Transform(Vec2.ZERO(), Vec2(sc, sc), rotation),
            anchor,
            blur,
            radius,
            fill,
            mask,
            self.presence_public(i),
            in_flow,
            fl,
            min(max(s[8], Float32(0.0)), Float32(1.0)),
        )
        # Where it is is where it rests while nothing that places it is in flight.
        var still = (not self.nodes[i].ride_trailing) and (not self.nodes[i].has_ride_vertical())
        if still and parent != NONE:
            var pr = self.rests[Int(parent)]
            still = (
                pr.rest_x.to_bits[DType.uint64]() == pr.origin_x.to_bits[DType.uint64]()
                and pr.rest_y.to_bits[DType.uint64]() == pr.origin_y.to_bits[DType.uint64]()
            )
        if still:
            var settle_props = List[PropId]()
            settle_props.append(prop_TRAVEL().id)
            settle_props.append(prop_FRAME().id)
            settle_props.append(prop_PRESENCE().id)
            settle_props.append(prop_OFFSET().id)
            for k in range(len(settle_props)):
                var t = self.node_track(i, settle_props[k])
                if t and not self.store.is_settled(t.value()):
                    still = False
        var rest: Rect
        var rest_x64: Float64
        var rest_y64: Float64
        if still:
            rest = shown
            rest_x64 = shown_x64
            rest_y64 = shown_y64
        else:
            var rr = self.rest_of(i, reduced)
            rest = rr[0]
            rest_x64 = rr[1]
            rest_y64 = rr[2]
        # `(origin, world.w, world.h)` equals unquantized `shown` and backs `exact_rect`.
        self.nodes[i].world = world
        self.nodes[i].origin = Vec2(shown.x, shown.y)
        self.rests[i] = Rest(shown_x64, shown_y64, rest_x64, rest_y64, rest.w, rest.h, rest != shown)
        return out^
