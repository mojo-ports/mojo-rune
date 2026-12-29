# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/morph/scratch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared scratch types and buffer helpers for path morphing and trimming.

Upstream pools vertex buffers in thread-local storage and drops them from rest and trim hooks.
This port is single-threaded and has no TLS, so the pool is an explicit `spare` list that the caller
owns and passes in (`mut spare: List[List[V2]]`). The thread-local pool, the rest epoch, the RAII
checkout guard and the hook registration are not ported (no TLS or threads in Mojo 1.3). Results do
not depend on the pool. Deferred with the pool tests in tests/test_morph_fast.mojo.
"""

from rune_shape.path import Path, Subpath, V2

# Pool caps (upstream values).
comptime MAX_POOLED_SUBPATHS: Int = 32
comptime MAX_POOLED_POINTS: Int = 1024
comptime TRIM_POOLED_SUBPATHS: Int = 8
comptime TRIM_POOLED_POINTS: Int = 128


struct AlignedSubpath(Copyable):
    """Two equal-length resampled vertex rings, plus whether the subpath is closed."""

    var from_pts: List[V2]
    var to_pts: List[V2]
    var closed: Bool

    def __init__(out self, var from_pts: List[V2], var to_pts: List[V2], closed: Bool):
        self.from_pts = from_pts^
        self.to_pts = to_pts^
        self.closed = closed


struct TrimScratch(Movable):
    """Reusable buffers for `trim_path_into`: per-subpath lengths, a closed-ring buffer and a spare list."""

    var lengths: List[Float32]
    var ring: List[V2]
    var spare: List[List[V2]]

    def __init__(out self):
        self.lengths = List[Float32]()
        self.ring = List[V2]()
        self.spare = List[List[V2]]()


def recycle_points(var points: List[V2], mut spare: List[List[V2]]):
    """Keeps `points` (cleared) in `spare` when its capacity is within `1..=MAX_POOLED_POINTS` and
    `spare` has room below `MAX_POOLED_SUBPATHS`; otherwise drops it."""
    var cap = points.capacity()
    if cap == 0 or cap > MAX_POOLED_POINTS or len(spare) >= MAX_POOLED_SUBPATHS:
        return
    points.clear()
    spare.append(points^)


def recycle_path(mut path: Path, mut spare: List[List[V2]]):
    """Empties `path.subpaths`, recycling eligible vertex buffers into `spare`."""
    for i in range(len(path.subpaths)):
        recycle_points(path.subpaths[i].points.copy(), spare)
    path.subpaths = List[Subpath]()


def take_points(mut spare: List[List[V2]], min_cap: Int) -> List[V2]:
    """Pops a cleared vertex buffer from `spare` (or allocates one) with capacity `>= min_cap`."""
    var points = List[V2]()
    if len(spare) > 0:
        points = spare.pop()
    points.clear()
    if points.capacity() < min_cap:
        points.reserve(min_cap)
    return points^


def clear_and_cap_vec[T: Copyable & Deinitable](mut vec: List[T], max_cap: Int):
    """Clears `vec`; when its capacity still exceeds `max_cap`, replaces it with an empty list."""
    vec.clear()
    if vec.capacity() > max_cap:
        vec = List[T]()


struct EvalScratchStats(Copyable, Movable):
    """Length and capacity snapshot of the eval scratch buffers (upstream test-only struct)."""

    var geom_len: Int
    var geom_cap: Int
    var stroke_base_len: Int
    var stroke_base_cap: Int
    var trimmed_len: Int
    var trimmed_cap: Int
    var lengths_len: Int
    var lengths_cap: Int
    var ring_len: Int
    var ring_cap: Int
    var spare_len: Int
    var spare_cap: Int
    var spare_min_cap: Int
    var spare_max_cap: Int
    var spare_total_len: Int

    def __init__(out self):
        self.geom_len = 0
        self.geom_cap = 0
        self.stroke_base_len = 0
        self.stroke_base_cap = 0
        self.trimmed_len = 0
        self.trimmed_cap = 0
        self.lengths_len = 0
        self.lengths_cap = 0
        self.ring_len = 0
        self.ring_cap = 0
        self.spare_len = 0
        self.spare_cap = 0
        self.spare_min_cap = 0
        self.spare_max_cap = 0
        self.spare_total_len = 0
