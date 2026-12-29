# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink/scratch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sink scratch buffers (78.3): `recycle_ring` and the `SinkScratch` buffer set.

Ported: `recycle_ring` (returns a ring to the spare list under the upstream caps) and `SinkScratch`
with its `clear_and_cap` (the pool shape, without the thread-local storage).

Deferred (one reason each):
- `SINK_SCRATCH`, `SINK_REST_EPOCH`, `SINK_HOOKS_REGISTERED`, `take_parked`, `park_scratch`,
  `trim_sink_scratch`, `release_sink_scratch`, `register_hooks`: thread-local pool and rest/trim hooks,
  none of which exist in Mojo 1.3. Results do not depend on the pool.
- `SinkScratchGuard` (RAII checkout and return on drop): needs thread-local storage and `Drop` ordering.
  `ShapeSink` (78.12) owns its scratch as a plain `SinkScratch` value instead.
- Retention tests of the pool: deferred with the pool (threads and rest hooks).
"""

from rune_vector.morph.scratch import MAX_POOLED_POINTS, MAX_POOLED_SUBPATHS, V2

comptime MAX_POOLED_RINGS: Int = MAX_POOLED_SUBPATHS
comptime TRIM_POOLED_RINGS: Int = 8
comptime TRIM_POOLED_POINTS: Int = 128


def recycle_ring(var ring: List[V2], mut spare_rings: List[List[V2]]):
    """Keeps `ring` (cleared) in `spare_rings` when its capacity is within `1..=MAX_POOLED_POINTS`
    and `spare_rings` has room below `MAX_POOLED_RINGS`; otherwise drops it."""
    var cap = ring.capacity()
    if cap == 0 or cap > MAX_POOLED_POINTS or len(spare_rings) >= MAX_POOLED_RINGS:
        return
    ring.clear()
    spare_rings.append(ring^)


def _clear_and_cap_points(mut points: List[V2], max_cap: Int):
    """Clears `points`; replaces it with an empty list when its capacity still exceeds `max_cap`.
    Local copy of `clear_and_cap_vec` (morph/scratch.mojo), which does not compile for `List[V2]` at
    the moment: its generic bound lacks `Deinitable`."""
    points.clear()
    if points.capacity() > max_cap:
        points = List[V2]()


struct SinkScratch(Movable):
    """Buffers used by one `ShapeSink`: active clip rings, spare rings, two clip ping-pong buffers, a
    polyline run buffer and a rectangle point buffer."""

    var clips: List[Optional[List[V2]]]
    var spare_rings: List[List[V2]]
    var clip_a: List[V2]
    var clip_b: List[V2]
    var run_scratch: List[V2]
    var rect_pts: List[V2]

    def __init__(out self):
        self.clips = List[Optional[List[V2]]]()
        self.spare_rings = List[List[V2]]()
        self.clip_a = List[V2]()
        self.clip_b = List[V2]()
        self.run_scratch = List[V2]()
        self.rect_pts = List[V2]()

    def clear_and_cap(mut self, max_rings: Int, max_points: Int) -> Bool:
        """Clears all buffers, recycles leftover clip rings into `spare_rings`, and caps retained
        allocations to `(max_rings, max_points)`. Returns `True` if any capacity remains."""
        var leftover = List[List[V2]]()
        for i in range(len(self.clips)):
            if self.clips[i]:
                leftover.append(self.clips[i].value().copy())
        self.clips.clear()
        for i in range(len(leftover)):
            if len(self.spare_rings) < max_rings and leftover[i].capacity() > 0:
                recycle_ring(leftover[i].copy(), self.spare_rings)
        _clear_and_cap_points(self.clip_a, max_points)
        _clear_and_cap_points(self.clip_b, max_points)
        _clear_and_cap_points(self.run_scratch, max_points)
        _clear_and_cap_points(self.rect_pts, max_points)
        if len(self.spare_rings) > max_rings:
            self.spare_rings.shrink(max_rings)
        for i in range(len(self.spare_rings)):
            _clear_and_cap_points(self.spare_rings[i], max_points)
        return (
            len(self.spare_rings) > 0
            or self.clip_a.capacity() > 0
            or self.clip_b.capacity() > 0
            or self.run_scratch.capacity() > 0
            or self.rect_pts.capacity() > 0
        )
