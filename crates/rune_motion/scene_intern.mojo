# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/intern.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Interned transition and base visual tables for the scene (no Scene wiring yet).

Deviations:
- Ids are `Int`. `TransitionId` and `VisualId` print as `TransitionId(n)` and `VisualId(n)`, and
  `OVERFLOW_ID` is 65535 (`u16::MAX`), the same as Rust's Debug output.
- Rust's hash maps become `Dict`. Their capacity is modelled by `HashShape` (hashbrown bucket
  arithmetic, no tombstones), and `Vec` capacity by `grow_for_push` (Rust growth, minimum 4).
  The two capacity models decide when `is_sparse` is true, so they must match Rust's output.
  They are exact until a table is nearly full with erased slots. Tombstone effects are not modelled.
- The `alloc_remap` inline/heap split is not ported. The remap is always a `List`, which gives the
  same ids, because a remapped key is deduplicated by the table either way.
- `compact_with_resting(nodes, resting)` becomes `compact_refs(List[InternRef])`. The caller passes
  every node's and every resting node's id, in the same order as Rust (nodes first, then resting).
  Visual compaction skips refs whose id is the default (`Rust: node.visual != VisualId::DEFAULT`).
- `estimated_bytes` is not ported (it uses `size_of`, which is banned). `entries_capacity` and
  `len` / `overflow_len` are the test accessors.
- Not ported here, because they need the Scene: `node_transition`, `set_node_transition`
  and `node_visual` (N4 wires them in).
"""
from std.hash import Hasher

from rune_motion.props import NodeId
from rune_motion.tokens import pair_SETTLE
from rune_motion.transition import Edge, Effect, Reveal, Transition
from rune_motion.value import Color, Corners

comptime LINEAR_SCAN_LIMIT = 32
comptime TABLE_MAX = 65535  # u16::MAX as usize: a table holds at most 65534 custom entries.
comptime OVERFLOW_ID = 65535  # u16::MAX as usize
comptime NO_SLOT = -1


def grow_for_push(cap: Int, length: Int) -> Int:
    """Rust `Vec::push` capacity growth: double, at least len + 1, minimum non-zero cap 4."""
    if length < cap:
        return cap
    return max(max(cap * 2, length + 1), 4)


def bucket_capacity(buckets: Int) -> Int:
    """hashbrown `capacity()` for a table of `buckets` slots (0 for the empty singleton)."""
    if buckets == 0:
        return 0
    var mask = buckets - 1
    if mask < 8:
        return mask
    return (buckets // 8) * 7


def buckets_for(cap: Int) -> Int:
    """hashbrown `capacity_to_buckets`."""
    if cap < 8:
        return 4 if cap < 4 else 8
    var adjusted = cap * 8 // 7
    var p = 1
    while p < adjusted:
        p *= 2
    return p


struct HashShape(Copyable, ImplicitlyCopyable, Defaultable):
    """Bucket count and item count of one hash map, enough to know its `capacity()`.

    Erasures are treated as EMPTY slots (no tombstones), which is exact until a table is crowded.
    """
    var buckets: Int
    var items: Int

    def __init__(out self):
        self.buckets = 0
        self.items = 0

    def cap(self) -> Int:
        return bucket_capacity(self.buckets)

    def _rehash_to(mut self, new_items: Int):
        var full = self.cap()
        if new_items <= full // 2:
            return
        self.buckets = buckets_for(max(new_items, full + 1))

    def reserve(mut self, additional: Int):
        if additional > self.cap() - self.items:
            self._rehash_to(self.items + additional)

    def add(mut self):
        """Accounts for one new key (Rust `insert` of a key that was not present)."""
        self.reserve(1)
        self.items += 1

    def drop_one(mut self):
        self.items -= 1


def edge_code(e: Edge) -> UInt8:
    match e:
        case Edge.Leading:
            return 0
        case Edge.Trailing:
            return 1
        case Edge.Top:
            return 2
        case _:
            return 3


@fieldwise_init
struct EffectKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """Bitwise key of an `Effect` (Rust `EffectKey`): float fields by bit pattern."""
    var opacity: UInt32
    var scale: UInt32
    var anchor_x: UInt32
    var anchor_y: UInt32
    var offset_x: UInt32
    var offset_y: UInt32
    var offset_fraction_x: UInt32
    var offset_fraction_y: UInt32
    var blur: UInt32
    var has_reveal: Bool
    var reveal_edge: UInt8
    var reveal_feather: UInt32
    var small_scale: Bool
    var draw: UInt32
    var opacity_window0: UInt32
    var opacity_window1: UInt32

    def __eq__(self, o: Self) -> Bool:
        return (
            self.opacity == o.opacity
            and self.scale == o.scale
            and self.anchor_x == o.anchor_x
            and self.anchor_y == o.anchor_y
            and self.offset_x == o.offset_x
            and self.offset_y == o.offset_y
            and self.offset_fraction_x == o.offset_fraction_x
            and self.offset_fraction_y == o.offset_fraction_y
            and self.blur == o.blur
            and self.has_reveal == o.has_reveal
            and self.reveal_edge == o.reveal_edge
            and self.reveal_feather == o.reveal_feather
            and self.small_scale == o.small_scale
            and self.draw == o.draw
            and self.opacity_window0 == o.opacity_window0
            and self.opacity_window1 == o.opacity_window1
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        self.opacity.__hash__(hasher)
        self.scale.__hash__(hasher)
        self.anchor_x.__hash__(hasher)
        self.anchor_y.__hash__(hasher)
        self.offset_x.__hash__(hasher)
        self.offset_y.__hash__(hasher)
        self.offset_fraction_x.__hash__(hasher)
        self.offset_fraction_y.__hash__(hasher)
        self.blur.__hash__(hasher)
        self.has_reveal.__hash__(hasher)
        self.reveal_edge.__hash__(hasher)
        self.reveal_feather.__hash__(hasher)
        self.small_scale.__hash__(hasher)
        self.draw.__hash__(hasher)
        self.opacity_window0.__hash__(hasher)
        self.opacity_window1.__hash__(hasher)


def effect_key(e: Effect) -> EffectKey:
    var has = False
    var edge: UInt8 = 0
    var feather: UInt32 = 0
    if e.reveal:
        has = True
        var rv = e.reveal.value()
        edge = edge_code(rv.edge)
        feather = rv.feather.to_bits[DType.uint32]()
    return EffectKey(
        e.opacity.to_bits[DType.uint32](),
        e.scale.to_bits[DType.uint32](),
        e.anchor.x.to_bits[DType.uint32](),
        e.anchor.y.to_bits[DType.uint32](),
        e.offset.x.to_bits[DType.uint32](),
        e.offset.y.to_bits[DType.uint32](),
        e.offset_fraction.x.to_bits[DType.uint32](),
        e.offset_fraction.y.to_bits[DType.uint32](),
        e.blur.to_bits[DType.uint32](),
        has,
        edge,
        feather,
        e.small_scale,
        e.draw.to_bits[DType.uint32](),
        e.opacity_window[0].to_bits[DType.uint32](),
        e.opacity_window[1].to_bits[DType.uint32](),
    )


@fieldwise_init
struct TransitionKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var insertion: EffectKey
    var removal: EffectKey
    var pop_layout: Bool
    var spring0: UInt32
    var spring1: UInt32
    var spring2: UInt32
    var spring3: UInt32

    def __eq__(self, o: Self) -> Bool:
        return (
            self.insertion == o.insertion
            and self.removal == o.removal
            and self.pop_layout == o.pop_layout
            and self.spring0 == o.spring0
            and self.spring1 == o.spring1
            and self.spring2 == o.spring2
            and self.spring3 == o.spring3
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        self.insertion.__hash__(hasher)
        self.removal.__hash__(hasher)
        self.pop_layout.__hash__(hasher)
        self.spring0.__hash__(hasher)
        self.spring1.__hash__(hasher)
        self.spring2.__hash__(hasher)
        self.spring3.__hash__(hasher)


def transition_key(t: Transition) -> TransitionKey:
    return TransitionKey(
        effect_key(t.insertion),
        effect_key(t.removal),
        t.pop_layout,
        t.springs.enter.duration.to_bits[DType.uint32](),
        t.springs.enter.bounce.to_bits[DType.uint32](),
        t.springs.exit.duration.to_bits[DType.uint32](),
        t.springs.exit.bounce.to_bits[DType.uint32](),
    )


def default_effect() -> Effect:
    """`DEFAULT_EFFECT`: `Effect { opacity: 0.0, ..Effect::IDENTITY }`."""
    var e = Effect()
    e.opacity = 0.0
    return e


def default_transition() -> Transition:
    """`DEFAULT_TRANSITION`, the table's pre-seeded `Transition::opacity()` value."""
    return Transition(default_effect(), default_effect(), True, pair_SETTLE())


def default_transition_key() -> TransitionKey:
    return transition_key(default_transition())


@fieldwise_init
struct InternRef(Copyable, ImplicitlyCopyable):
    """One node (or resting node) as the compaction sees it: liveness, node id, and its handle."""
    var alive: Bool
    var node: UInt64
    var id: Int


struct TransitionTable(Movable):
    """Deduplicated `Transition` storage (Rust `TransitionTable`)."""
    var entries: List[Transition]
    var keys: List[TransitionKey]
    var lookup: Dict[TransitionKey, Int]
    var lookup_shape: HashShape
    var overflow: Dict[UInt64, Transition]
    var overflow_shape: HashShape
    var default_slot: Int
    var removed_since_compact: Bool
    var entries_cap: Int
    var keys_cap: Int

    def __init__(out self):
        self.entries = List[Transition]()
        self.keys = List[TransitionKey]()
        self.lookup = Dict[TransitionKey, Int]()
        self.lookup_shape = HashShape()
        self.overflow = Dict[UInt64, Transition]()
        self.overflow_shape = HashShape()
        self.default_slot = NO_SLOT
        self.removed_since_compact = False
        self.entries_cap = 0
        self.keys_cap = 0

    def len(self) -> Int:
        return len(self.entries)

    def overflow_len(self) -> Int:
        return len(self.overflow)

    def _push(mut self, t: Transition, key: TransitionKey) -> Int:
        var idx = len(self.entries)
        self.entries_cap = grow_for_push(self.entries_cap, len(self.entries))
        self.keys_cap = grow_for_push(self.keys_cap, len(self.keys))
        self.entries.append(t)
        self.keys.append(key)
        if key == default_transition_key():
            self.default_slot = idx
        return idx

    def _drop_overflow(mut self, node: UInt64):
        if node in self.overflow:
            _ = self.overflow.pop(node, default_transition())
            self.overflow_shape.drop_one()

    def _overflow_put(mut self, node: UInt64, t: Transition):
        if node not in self.overflow:
            self.overflow_shape.add()
        self.overflow[node] = t

    def _intern_with_key(mut self, node: UInt64, t: Transition, key: TransitionKey) -> Int:
        if key == default_transition_key() and self.default_slot != NO_SLOT:
            self._drop_overflow(node)
            return self.default_slot
        if self.lookup_shape.items > 0:
            if key in self.lookup:
                var hit = self.lookup.get(key).value()
                self._drop_overflow(node)
                return hit
        else:
            for i in range(len(self.keys)):
                if self.keys[i] == key:
                    return i
        if len(self.entries) < TABLE_MAX:
            var idx = self._push(t, key)
            if self.lookup_shape.items > 0:
                self.lookup[key] = idx
                self.lookup_shape.add()
            elif len(self.entries) >= LINEAR_SCAN_LIMIT:
                self.lookup_shape.reserve(len(self.keys))
                for k in range(len(self.keys)):
                    self.lookup[self.keys[k]] = k
                    self.lookup_shape.add()
            self._drop_overflow(node)
            return idx
        self._overflow_put(node, t)
        return OVERFLOW_ID

    def intern_default_fresh(mut self, node: NodeId) -> Int:
        """O(1) path for a brand-new node's `Transition::opacity()` (Rust `intern_default_fresh`)."""
        if self.default_slot != NO_SLOT:
            return self.default_slot
        return self._intern_with_key(node.v, default_transition(), default_transition_key())

    def matches(self, id: Int, node: NodeId, key: TransitionKey) -> Bool:
        if id != OVERFLOW_ID:
            return id < len(self.keys) and self.keys[id] == key
        if node.v in self.overflow:
            return transition_key(self.overflow.get(node.v).value()) == key
        return False

    def intern(mut self, node: NodeId, t: Transition) -> Int:
        return self._intern_with_key(node.v, t, transition_key(t))

    def get(self, id: Int, node: NodeId) -> Transition:
        if id != OVERFLOW_ID:
            if id < len(self.entries):
                return self.entries[id]
            return Transition.opacity()
        if node.v in self.overflow:
            return self.overflow.get(node.v).value()
        return Transition.opacity()

    def release(mut self, id: Int, node: NodeId):
        if id == OVERFLOW_ID:
            self._drop_overflow(node.v)
            self.removed_since_compact = True
        elif len(self.entries) > LINEAR_SCAN_LIMIT:
            self.removed_since_compact = True

    def is_sparse(self) -> Bool:
        return (
            (self.removed_since_compact and len(self.entries) > LINEAR_SCAN_LIMIT)
            or self.entries_cap > max(len(self.entries) * 2, 64)
            or self.keys_cap > max(len(self.keys) * 2, 64)
            or self.lookup_shape.cap() > max(self.lookup_shape.items * 2, 64)
            or self.overflow_shape.cap() > max(self.overflow_shape.items * 2, 16)
        )

    def _remap_one(self, mut fresh: TransitionTable, mut remap: List[Int], id: Int, node: UInt64) -> Int:
        if id != OVERFLOW_ID and id < len(self.entries):
            var mapped = remap[id]
            if mapped != NO_SLOT:
                fresh._drop_overflow(node)
                return mapped
            var next = fresh._intern_with_key(node, self.entries[id], self.keys[id])
            if next != OVERFLOW_ID:
                remap[id] = next
            return next
        var t = self.get(id, NodeId(node))
        return fresh.intern(NodeId(node), t)

    def compact_refs(mut self, mut refs: List[InternRef]):
        """Rebuilds the table around the transitions still used by live refs and rewrites their ids.

        Refs must be passed in Rust order: nodes first, then resting nodes.
        """
        if not self.is_sparse():
            return
        var fresh = TransitionTable()
        var remap = List[Int]()
        for _ in range(len(self.entries)):
            remap.append(NO_SLOT)
        for i in range(len(refs)):
            if refs[i].alive:
                refs[i].id = self._remap_one(fresh, remap, refs[i].id, refs[i].node)
        self = fresh^


@fieldwise_init
struct VisualValue(Copyable, ImplicitlyCopyable):
    var radius: Corners
    var fill: Color


@fieldwise_init
struct VisualKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var r0: UInt32
    var r1: UInt32
    var r2: UInt32
    var r3: UInt32
    var f0: UInt32
    var f1: UInt32
    var f2: UInt32
    var f3: UInt32

    def __eq__(self, o: Self) -> Bool:
        return (
            self.r0 == o.r0
            and self.r1 == o.r1
            and self.r2 == o.r2
            and self.r3 == o.r3
            and self.f0 == o.f0
            and self.f1 == o.f1
            and self.f2 == o.f2
            and self.f3 == o.f3
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        self.r0.__hash__(hasher)
        self.r1.__hash__(hasher)
        self.r2.__hash__(hasher)
        self.r3.__hash__(hasher)
        self.f0.__hash__(hasher)
        self.f1.__hash__(hasher)
        self.f2.__hash__(hasher)
        self.f3.__hash__(hasher)


def visual_key(radius: Corners, fill: Color) -> VisualKey:
    return VisualKey(
        radius.v[0].to_bits[DType.uint32](),
        radius.v[1].to_bits[DType.uint32](),
        radius.v[2].to_bits[DType.uint32](),
        radius.v[3].to_bits[DType.uint32](),
        fill.r.to_bits[DType.uint32](),
        fill.g.to_bits[DType.uint32](),
        fill.b.to_bits[DType.uint32](),
        fill.a.to_bits[DType.uint32](),
    )


def default_visual_key() -> VisualKey:
    return visual_key(Corners(), Color())


struct VisualTable(Movable):
    """Deduplicated base `(Corners, Color)` storage (Rust `VisualTable`). Slot 0 is the default."""
    var entries: List[VisualValue]
    var lookup: Dict[VisualKey, Int]
    var lookup_shape: HashShape
    var overflow: Dict[UInt64, VisualValue]
    var overflow_shape: HashShape
    var removed_since_compact: Bool
    var entries_cap: Int

    def __init__(out self):
        self.entries = List[VisualValue]()
        self.lookup = Dict[VisualKey, Int]()
        self.lookup_shape = HashShape()
        self.overflow = Dict[UInt64, VisualValue]()
        self.overflow_shape = HashShape()
        self.removed_since_compact = False
        self.entries_cap = 0

    def len(self) -> Int:
        return len(self.entries)

    def overflow_len(self) -> Int:
        return len(self.overflow)

    def _push(mut self, radius: Corners, fill: Color):
        self.entries_cap = grow_for_push(self.entries_cap, len(self.entries))
        self.entries.append(VisualValue(radius, fill))

    def _drop_overflow(mut self, node: UInt64):
        if node in self.overflow:
            _ = self.overflow.pop(node, VisualValue(Corners(), Color()))
            self.overflow_shape.drop_one()

    def _overflow_put(mut self, node: UInt64, radius: Corners, fill: Color):
        if node not in self.overflow:
            self.overflow_shape.add()
        self.overflow[node] = VisualValue(radius, fill)

    def _intern_non_default(mut self, node: UInt64, radius: Corners, fill: Color, key: VisualKey) -> Int:
        if self.lookup_shape.items > 0:
            if key in self.lookup:
                var hit = self.lookup.get(key).value()
                self._drop_overflow(node)
                return hit
        else:
            for k in range(1, len(self.entries)):
                var e = self.entries[k]
                if visual_key(e.radius, e.fill) == key:
                    return k
        if len(self.entries) == 0:
            self._push(Corners(), Color())
        if len(self.entries) < TABLE_MAX:
            var idx = len(self.entries)
            self._push(radius, fill)
            if self.lookup_shape.items > 0:
                self.lookup[key] = idx
                self.lookup_shape.add()
            elif len(self.entries) >= LINEAR_SCAN_LIMIT:
                self.lookup_shape.reserve(len(self.entries) - 1)
                for k in range(1, len(self.entries)):
                    var e = self.entries[k]
                    self.lookup[visual_key(e.radius, e.fill)] = k
                    self.lookup_shape.add()
            self._drop_overflow(node)
            return idx
        self._overflow_put(node, radius, fill)
        return OVERFLOW_ID

    def intern_fresh(mut self, node: NodeId, radius: Corners, fill: Color) -> Int:
        """Base visual of a brand-new node: no overflow cleanup (Rust `intern_fresh`)."""
        var key = visual_key(radius, fill)
        if key == default_visual_key():
            return 0
        return self._intern_non_default(node.v, radius, fill, key)

    def intern(mut self, node: NodeId, radius: Corners, fill: Color) -> Int:
        var key = visual_key(radius, fill)
        if key == default_visual_key():
            self._drop_overflow(node.v)
            return 0
        return self._intern_non_default(node.v, radius, fill, key)

    def get(self, id: Int, node: NodeId) -> Tuple[Corners, Color]:
        if id == 0:
            return (Corners(), Color())
        if id != OVERFLOW_ID:
            if id < len(self.entries):
                var e = self.entries[id]
                return (e.radius, e.fill)
            return (Corners(), Color())
        if node.v in self.overflow:
            var e = self.overflow.get(node.v).value()
            return (e.radius, e.fill)
        return (Corners(), Color())

    def release(mut self, id: Int, node: NodeId):
        if id == OVERFLOW_ID:
            self._drop_overflow(node.v)
            self.removed_since_compact = True
        elif id != 0:
            self.removed_since_compact = True

    def is_sparse(self) -> Bool:
        return (
            self.removed_since_compact
            or self.entries_cap > max(len(self.entries) * 2, 64)
            or self.lookup_shape.cap() > max(self.lookup_shape.items * 2, 64)
            or self.overflow_shape.cap() > max(self.overflow_shape.items * 2, 16)
        )

    def _remap_one(self, mut fresh: VisualTable, mut remap: List[Int], id: Int, node: UInt64) -> Int:
        if id != OVERFLOW_ID and id < len(self.entries):
            var mapped = remap[id]
            if mapped != NO_SLOT:
                fresh._drop_overflow(node)
                return mapped
            var e = self.entries[id]
            var next = fresh.intern(NodeId(node), e.radius, e.fill)
            if next != OVERFLOW_ID:
                remap[id] = next
            return next
        var v = self.get(id, NodeId(node))
        return fresh.intern(NodeId(node), v[0], v[1])

    def compact_refs(mut self, mut refs: List[InternRef]):
        """Rebuilds the table around the base visuals still used by live refs and rewrites their ids.

        Refs whose id is the default (0) are skipped, as in Rust. Refs must be in Rust order.
        """
        if not self.is_sparse():
            return
        var fresh = VisualTable()
        var remap = List[Int]()
        for _ in range(len(self.entries)):
            remap.append(NO_SLOT)
        for i in range(len(refs)):
            if refs[i].alive and refs[i].id != 0:
                refs[i].id = self._remap_one(fresh, remap, refs[i].id, refs[i].node)
        self = fresh^
