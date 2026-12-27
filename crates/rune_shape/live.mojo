# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/live.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LiveShape`: latest-wins Shape holder with a recycled spare buffer and a revision counter.

Deviations: upstream guards the state with a Mutex and wakes subscribers through rune-core's
`Source`; this port has no threads or wake sources, so `set` only bumps `rev`. `update(f)` takes a
closure upstream; here the caller takes the cleared spare with `take_spare()`, builds into it, and
passes the result to `set`. Equal shapes are not stored (as upstream).
"""
from rune_shape.shape import Shape


def _stash_spare(mut slot: Shape, var recycled: Shape):
    recycled.clear()
    if recycled.retained_bytes() >= slot.retained_bytes():
        slot = recycled^


struct LiveShape(Movable):
    var current: Shape
    var spare: Shape
    var rev: UInt64

    def __init__(out self, var shape: Shape):
        self.current = shape^
        self.spare = Shape()
        self.rev = 0

    def get(self) -> Shape:
        return self.current.copy()

    def retained_bytes(self) -> Int:
        return self.current.retained_bytes() + self.spare.retained_bytes()

    def set(mut self, var shape: Shape) -> Bool:
        """Stores `shape`. Returns False (and bumps nothing) when it equals the current shape."""
        if self.current == shape:
            _stash_spare(self.spare, shape^)
            return False
        var prev = self.current.copy()
        self.current = shape^
        _stash_spare(self.spare, prev^)
        self.rev = self.rev + 1
        return True

    def take_spare(mut self) -> Shape:
        """The spare buffer, cleared, with its capacity kept, for building the next shape."""
        var buf = self.spare.copy()
        self.spare = Shape()
        buf.clear()
        return buf^

    def read_into(self, mut dst: Shape) -> UInt64:
        """Copies the current ops, gradients and view box into `dst`; returns the revision."""
        dst.ops = self.current.ops.copy()
        dst.gradients = self.current.gradients.copy()
        dst.has_view_box = self.current.has_view_box
        dst.view_box_size = self.current.view_box_size
        return self.rev
