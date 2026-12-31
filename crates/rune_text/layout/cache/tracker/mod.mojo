# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text/src/layout/cache/tracker.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-threaded layout byte accounting shared by cache owners.

The Mojo cache stores explicit stable tokens for tracked layouts. Detached entries are pruned
from the caller's current live-token set, because Mojo has no weak pointer type equivalent to
Rust's `Weak`.
"""

from std.collections import Dict, List, Optional
from std.memory import ArcPointer
from std.sys import size_of

from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.shared_types_47_1 import (
    ParagraphLayout,
    layout_heap_bytes as shared_layout_heap_bytes,
)


def _sat_add_u64(a: UInt64, b: UInt64) -> UInt64:
    if UInt64.max - a < b:
        return UInt64.max
    return a + b


def apply_cost_delta(cost: UInt32, delta: Int64) -> Tuple[UInt32, UInt64, Bool]:
    """Apply a signed byte adjustment and return `(new_cost, applied, grew)`."""
    if delta > 0:
        var add = min(UInt64(delta), UInt64(UInt32.max))
        var next = min(UInt64(cost) + add, UInt64(UInt32.max))
        return (UInt32(next), next - UInt64(cost), True)
    if delta == 0:
        return (cost, 0, False)
    var subtract = UInt64(-(delta + 1)) + 1
    subtract = min(subtract, UInt64(UInt32.max))
    var next = UInt64(cost) - min(UInt64(cost), subtract)
    return (UInt32(next), UInt64(cost) - next, False)


def stage2_heap_bytes(layout: BrokenParagraph) -> UInt:
    """Bytes owned by a broken layout's stage-2 buffers, including list headers.
    """
    return UInt(layout.heap_bytes()) + UInt(2 * size_of[UInt]())


def shaped_heap_bytes(shaped: ShapedParagraph) -> UInt:
    """Bytes owned by a shaped paragraph's backing buffers, including list headers.
    """
    return UInt(shaped.heap_bytes()) + UInt(2 * size_of[UInt]())


def layout_heap_bytes(layout: BrokenParagraph) -> UInt:
    """Total retained layout bytes using the shared 47.1 accounting predicate."""
    return UInt(shared_layout_heap_bytes(layout))


@fieldwise_init
struct ActiveEntry(Copyable, ImplicitlyCopyable):
    var active_refs: UInt32
    var cost: UInt32
    var paragraph: Bool


@fieldwise_init
struct DetachedEntry(Copyable, ImplicitlyCopyable):
    var cost: UInt32
    var paragraph: Bool


struct LayoutTracker(Movable):
    """Deduplicated active/detached byte costs keyed by stable layout tokens."""

    var active: Dict[UInt, ActiveEntry]
    var active_bytes: UInt64
    var detached: Dict[UInt, DetachedEntry]
    var detached_bytes: UInt64
    var enabled: Bool

    def __init__(out self, enabled: Bool = True):
        self.active = Dict[UInt, ActiveEntry]()
        self.active_bytes = 0
        self.detached = Dict[UInt, DetachedEntry]()
        self.detached_bytes = 0
        self.enabled = enabled

    def detached_cost(self, addr: UInt) -> Optional[UInt32]:
        var value = self.detached.get(addr)
        if value:
            return Optional[UInt32](value.value().cost)
        return None

    def active_refs(self, addr: UInt) -> UInt32:
        var value = self.active.get(addr)
        if value:
            return value.value().active_refs
        return 0

    def is_tracked(self, addr: UInt) -> Bool:
        return addr in self.active or addr in self.detached

    def remove_active_exact(mut self, addr: UInt) raises -> UInt32:
        if addr not in self.active:
            return 0
        var old = self.active.pop(addr)
        var cost = old.cost
        self.active_bytes -= min(self.active_bytes, UInt64(cost))
        return cost

    def release_active_for_retire(mut self, addr: UInt) raises -> UInt32:
        if not self.enabled:
            return 0
        var current = self.active.get(addr)
        if not current:
            return 0
        var value = current.value()
        if value.active_refs > 1:
            value.active_refs -= 1
            self.active[addr] = value
            return 0
        return self.remove_active_exact(addr)

    def shrink_active_paragraph(
        mut self, addr: UInt, old_meta: UInt32, new_meta: UInt32, is_whole: Bool
    ):
        if not self.enabled or new_meta >= old_meta:
            return
        var current = self.active.get(addr)
        if not current:
            return
        var value = current.value()
        var delta = old_meta - new_meta
        var new_cost: UInt32
        if is_whole:
            new_cost = max(
                value.cost - min(value.cost, delta), min(value.cost, new_meta)
            )
        else:
            new_cost = min(value.cost, new_meta)
        if new_cost < value.cost:
            self.active_bytes -= min(
                self.active_bytes, UInt64(value.cost - new_cost)
            )
            value.cost = new_cost
            self.active[addr] = value

    def take_detached_paragraph(
        mut self, addr: UInt
    ) raises -> Optional[UInt32]:
        var current = self.detached.get(addr)
        if not current or not current.value().paragraph:
            return None
        var old = self.detached.pop(addr)
        self.detached_bytes -= min(self.detached_bytes, UInt64(old.cost))
        return Optional[UInt32](old.cost)

    def restore_detached_paragraph(mut self, addr: UInt, cost: UInt32) raises:
        if not self.enabled or cost == 0:
            return
        self.track_detached(addr, cost, True)

    def adjust_ptr(mut self, addr: UInt, delta: Int64):
        if not self.enabled or delta == 0:
            return
        var current = self.active.get(addr)
        if current:
            var value = current.value()
            var adjusted = apply_cost_delta(value.cost, delta)
            if adjusted[1] != 0:
                if adjusted[2]:
                    self.active_bytes = _sat_add_u64(
                        self.active_bytes, adjusted[1]
                    )
                else:
                    self.active_bytes -= min(self.active_bytes, adjusted[1])
                value.cost = adjusted[0]
                self.active[addr] = value
            return
        var detached = self.detached.get(addr)
        if detached:
            var value = detached.value()
            var adjusted = apply_cost_delta(value.cost, delta)
            if adjusted[1] != 0:
                if adjusted[2]:
                    self.detached_bytes = _sat_add_u64(
                        self.detached_bytes, adjusted[1]
                    )
                else:
                    self.detached_bytes -= min(self.detached_bytes, adjusted[1])
                value.cost = adjusted[0]
                self.detached[addr] = value

    def acquire_ptr(
        mut self, addr: UInt, cost: UInt32, paragraph: Bool = False
    ) raises:
        if not self.enabled or cost == 0:
            return
        var is_paragraph = paragraph
        if addr in self.detached:
            var previous = self.detached.pop(addr)
            is_paragraph = is_paragraph or previous.paragraph
            self.detached_bytes -= min(
                self.detached_bytes, UInt64(previous.cost)
            )
        var current = self.active.get(addr)
        if current:
            var value = current.value()
            if value.active_refs < UInt32.max:
                value.active_refs += 1
            value.paragraph = value.paragraph or is_paragraph
            if cost > value.cost:
                self.active_bytes = _sat_add_u64(
                    self.active_bytes, UInt64(cost - value.cost)
                )
                value.cost = cost
            self.active[addr] = value
        else:
            self.active[addr] = ActiveEntry(1, cost, is_paragraph)
            self.active_bytes = _sat_add_u64(self.active_bytes, UInt64(cost))

    def release_ptr(mut self, addr: UInt, externally_pinned: Bool) raises:
        if not self.enabled:
            return
        var current = self.active.get(addr)
        if not current:
            return
        var value = current.value()
        if value.active_refs > 1:
            value.active_refs -= 1
            self.active[addr] = value
            return
        _ = self.remove_active_exact(addr)
        if externally_pinned:
            self.track_detached(addr, value.cost, value.paragraph)

    def track_detached(
        mut self, addr: UInt, cost: UInt32, paragraph: Bool = False
    ) raises:
        if not self.enabled or cost == 0:
            return
        var is_paragraph = paragraph
        if addr in self.detached:
            var previous = self.detached.pop(addr)
            is_paragraph = is_paragraph or previous.paragraph
            self.detached_bytes -= min(
                self.detached_bytes, UInt64(previous.cost)
            )
        self.detached[addr] = DetachedEntry(cost, is_paragraph)
        self.detached_bytes = _sat_add_u64(self.detached_bytes, UInt64(cost))

    def prune_detached(mut self, live_tokens: List[UInt]) raises:
        if not self.enabled or len(self.detached) == 0:
            return
        var live = Dict[UInt, Bool]()
        for token in live_tokens:
            live[token] = True
        var dead = List[UInt]()
        for addr in self.detached:
            if addr not in live:
                dead.append(addr)
        for addr in dead:
            if addr in self.detached:
                var old = self.detached.pop(addr)
                self.detached_bytes -= min(
                    self.detached_bytes, UInt64(old.cost)
                )


struct LayoutTrackerHandle(Copyable, ImplicitlyCopyable):
    """Reference-counted handle for caches sharing one single-threaded tracker.
    """

    var inner: ArcPointer[LayoutTracker]

    def __init__(out self):
        self.inner = ArcPointer[LayoutTracker](LayoutTracker())

    @staticmethod
    def shared() -> LayoutTrackerHandle:
        return LayoutTrackerHandle()

    def active_bytes(self) -> UInt64:
        return self.inner[].active_bytes

    def detached_bytes(self) -> UInt64:
        return self.inner[].detached_bytes

    def acquire_ptr(mut self, addr: UInt, cost: UInt32) raises:
        self.inner[].acquire_ptr(addr, cost)

    def release_ptr(mut self, addr: UInt, externally_pinned: Bool) raises:
        self.inner[].release_ptr(addr, externally_pinned)

    def adjust_ptr(mut self, addr: UInt, delta: Int64):
        self.inner[].adjust_ptr(addr, delta)

    def prune_detached(mut self, live_tokens: List[UInt]) raises:
        self.inner[].prune_detached(live_tokens)
