# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/storage/slab.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact presence storage: the inline `PresenceSlot` and its dense `PresenceSlab` side table.

Deviations:
- `PresenceSlot` is a struct `(tag, idx)` instead of a Rust enum. Tags: 0 `LandedIdentity`,
  1 `LandedTransition`, 2 `Active(idx)`.
- `compact` takes the node data as two parallel lists, `slots` and `alive`, not `&mut [Node]`. That
  keeps this file free of the `Node` type, so the scene can import it without a cycle. The
  remapping and the order of the walk are the same as upstream.
- Rust `Vec::capacity()` is observable through the `sparse` test in `compact` and through
  `estimated_bytes`, so the slab tracks it in `entries_cap` and `free_cap`. The rule is Rust's
  growth rule: `max(2 * cap, needed, 4)` for a push, and an exact `with_capacity(live)` on compact.
  Element sizes match Rust: `Presence` is 92 B and a free-list `u32` is 4 B.
- The `Scene` accessors and phase steps (`presence_*`, `alloc_presence_slot`, `phase_step`,
  `release_presence_slot`) need `Scene` and `Node`. They are not in this file. The storage
  wiring part (N4) ports them.
- `debug_assert` checks are kept as `debug_assert`, and the double-free check is a real check.
"""
from rune_motion.scene_phase import Presence

comptime PRESENCE_BYTES = 92
comptime FREE_SLOT_BYTES = 4
comptime MIN_NON_ZERO_CAP = 4


@fieldwise_init
struct PresenceSlot(Copyable, ImplicitlyCopyable, Equatable):
    """Compact presence state stored on every node: 8 bytes upstream, a `(tag, idx)` pair here."""
    var tag: UInt8
    var idx: UInt32

    @staticmethod
    def landed_identity() -> PresenceSlot:
        return PresenceSlot(0, 0)

    @staticmethod
    def landed_transition() -> PresenceSlot:
        return PresenceSlot(1, 0)

    @staticmethod
    def active(idx: UInt32) -> PresenceSlot:
        return PresenceSlot(2, idx)

    def is_active(self) -> Bool:
        return self.tag == 2

    def __eq__(self, other: Self) -> Bool:
        return self.tag == other.tag and self.idx == other.idx


def _grown_cap(cap: Int, needed: Int) -> Int:
    """Rust `Vec` growth when a push finds `len == cap`."""
    var c = cap * 2
    if c < needed:
        c = needed
    if c < MIN_NON_ZERO_CAP:
        c = MIN_NON_ZERO_CAP
    return c


struct PresenceSlab(Movable):
    """Dense side slab holding `Presence` pairs for nodes whose slot is `Active`."""
    var entries: List[Presence]
    var free: List[UInt32]
    var entries_cap: Int
    var free_cap: Int

    def __init__(out self):
        self.entries = List[Presence]()
        self.free = List[UInt32]()
        self.entries_cap = 0
        self.free_cap = 0

    def get(self, idx: UInt32) -> Presence:
        return self.entries[Int(idx)]

    def set(mut self, idx: UInt32, p: Presence):
        self.entries[Int(idx)] = p

    def alloc(mut self, p: Presence) -> UInt32:
        if len(self.free) > 0:
            var idx = self.free.pop()
            self.entries[Int(idx)] = p
            return idx
        var idx = UInt32(len(self.entries))
        self._push_entry(p)
        return idx

    def _push_entry(mut self, p: Presence):
        if len(self.entries) == self.entries_cap:
            self.entries_cap = _grown_cap(self.entries_cap, len(self.entries) + 1)
        self.entries.append(p)

    def free_slot(mut self, idx: UInt32):
        debug_assert(Int(idx) < len(self.entries), "PresenceSlab.free out-of-bounds idx")
        for k in range(len(self.free)):
            debug_assert(self.free[k] != idx, "PresenceSlab.free double-free idx")
        self.entries[Int(idx)] = Presence.LANDED()
        if len(self.free) == self.free_cap:
            self.free_cap = _grown_cap(self.free_cap, len(self.free) + 1)
        self.free.append(idx)

    def live_len(self) -> Int:
        var n = len(self.entries) - len(self.free)
        return n if n > 0 else 0

    def compact(mut self, mut slots: List[PresenceSlot], alive: List[Bool]):
        var live = self.live_len()
        if live == 0:
            if self.entries_cap > 0:
                self.entries = List[Presence]()
                self.entries_cap = 0
            if self.free_cap > 0:
                self.free = List[UInt32]()
                self.free_cap = 0
            return
        var floor = max(live * 2, 16)
        var sparse = self.entries_cap > floor or self.free_cap > 16 or (
            len(self.free) > 0 and len(self.entries) > floor
        )
        if not sparse:
            return
        var next = List[Presence]()
        for i in range(len(slots)):
            if not alive[i]:
                continue
            if slots[i].is_active():
                var old_idx = Int(slots[i].idx)
                var new_idx = UInt32(len(next))
                next.append(self.entries[old_idx])
                slots[i] = PresenceSlot.active(new_idx)
        self.entries = next^
        self.entries_cap = live
        self.free = List[UInt32]()
        self.free_cap = 0

    def estimated_bytes(self) -> Int:
        return self.entries_cap * PRESENCE_BYTES + self.free_cap * FREE_SLOT_BYTES

    def entries_capacity(self) -> Int:
        return self.entries_cap
