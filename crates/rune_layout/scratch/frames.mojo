# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/scratch/frames.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed LIFO side-stacks: a generic `LifoStack[T]` (push returns the slot index, pop checks it is the top)
and the `FlexFitMinState` record. Upstream's `FrameStacks` (one stack per container resume state) is not
ported here: its element types (SolveFrame, the *ResumeState records) live in solver modules that are not
ported yet, and the Mojo solver keeps resume state in its own pass-local lists."""
from rune_layout.types import LayoutOutput


@fieldwise_init
struct FlexFitMinState(Copyable):
    """Saved first-pass output for a fit-content flex row running a `MinContent` width probe."""

    var first_out: LayoutOutput
    var avail_w: Float32


def shrink_scratch_vec[T: Copyable & Deinitable](mut vec: List[T], mut peak: Int, active_floor: Int):
    """Clears `vec` and drops its buffer when nothing was used, else keeps about twice the peak (never
    below `active_floor`). Mojo 1.3 `List` has no `shrink_to`, so a kept buffer is not shrunk."""
    vec.clear()
    var keep = 0 if peak == 0 else max(peak * 2, active_floor)
    if keep == 0:
        vec = List[T]()
    peak = 0


struct LifoStack[T: Copyable & Deinitable](Movable):
    """LIFO arena whose slot index is the value `push` returns; `pop_slot` asserts the index is the top."""

    var items: List[Self.T]
    var peak: Int

    def __init__(out self):
        self.items = List[Self.T]()
        self.peak = 0

    def push(mut self, var val: Self.T) -> UInt32:
        var idx = len(self.items)
        self.items.append(val^)
        self.peak = max(self.peak, idx + 1)
        return UInt32(idx)

    def pop_slot(mut self, idx: UInt32):
        debug_assert(len(self.items) == Int(idx) + 1)
        _ = self.items.pop()

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def clear(mut self):
        self.items.clear()

    def trim(mut self, active_floor: Int):
        shrink_scratch_vec(self.items, self.peak, active_floor)
