# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/batch/recycle.rs
# and src/host_hooks/defaults.rs (`ensure_runtime_tooling_hooks`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of part 90.2: recycled batch buffers and the geometry-only patch.

Local stand-ins, because the rune_a11y crate has no `AkNode` or tree transaction yet:
`BatchGeomPatch` carries a `UInt64` node id, a `LocalRect` and a `LocalAffine` instead of
`rune_a11y`'s `NodeId`, `Rect` and `Affine`. `RecycledBatchBufs` is generic over the node
element type, so part 90.15's `BatchNode` plugs in without a change here.
"""


comptime MAX_RECYCLED_BATCH_CAP: Int = 512


struct LocalRect(Copyable, ImplicitlyCopyable, Movable):
    """Axis-aligned rect `x, y, w, h` in a node's own points."""

    var x: Float64
    var y: Float64
    var w: Float64
    var h: Float64

    def __init__(out self, x: Float64, y: Float64, w: Float64, h: Float64):
        self.x = x
        self.y = y
        self.w = w
        self.h = h


struct LocalAffine(Copyable, ImplicitlyCopyable, Movable):
    """Affine transform `a, b, c, d, e, f` as the accessibility tree stores it (`x' = a*x + c*y + e`)."""

    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64
    var e: Float64
    var f: Float64

    def __init__(out self, a: Float64, b: Float64, c: Float64, d: Float64, e: Float64, f: Float64):
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.e = e
        self.f = f


struct BatchGeomPatch(Copyable, ImplicitlyCopyable, Movable):
    """Compact in-place geometry patch for a slot proven bounds/transform-only on the UI thread.

    Avoids constructing and cloning a whole node. `has_bounds` / `has_transform` say which of
    `bounds` / `transform` are set.
    """

    var id: UInt64
    var print: UInt64
    var has_bounds: Bool
    var bounds: LocalRect
    var has_transform: Bool
    var transform: LocalAffine

    def __init__(
        out self,
        id: UInt64,
        print: UInt64,
        has_bounds: Bool,
        bounds: LocalRect,
        has_transform: Bool,
        transform: LocalAffine,
    ):
        self.id = id
        self.print = print
        self.has_bounds = has_bounds
        self.bounds = bounds
        self.has_transform = has_transform
        self.transform = transform


struct RecycledBatchBufs[N: Copyable & Deinitable](Copyable, Movable, Defaultable):
    """Single-slot reusable node and geometry-patch buffers handed back from the off-thread worker.

    Steady-state incremental updates then stop allocating on the UI thread. Capacity above
    `MAX_RECYCLED_BATCH_CAP` is dropped rather than kept warm.
    """

    var nodes: List[Self.N]
    var geom_patches: List[BatchGeomPatch]

    def __init__(out self):
        self.nodes = List[Self.N]()
        self.geom_patches = List[BatchGeomPatch]()

    def is_empty(self) -> Bool:
        """True when neither recycled slot holds heap capacity."""
        return self.nodes.capacity() == 0 and self.geom_patches.capacity() == 0

    def trim_oversized(mut self):
        """Clears both vectors and drops any allocation above `MAX_RECYCLED_BATCH_CAP`."""
        self.nodes.clear()
        if self.nodes.capacity() > MAX_RECYCLED_BATCH_CAP:
            self.nodes = List[Self.N]()
        self.geom_patches.clear()
        if self.geom_patches.capacity() > MAX_RECYCLED_BATCH_CAP:
            self.geom_patches = List[BatchGeomPatch]()

    def push(mut self, var nodes: List[Self.N], var geom_patches: List[BatchGeomPatch]):
        """Clears both inputs and keeps whichever buffer has the larger capacity within the cap.

        Oversized spikes are dropped and warm slots stay in place.
        """
        nodes.clear()
        if nodes.capacity() > self.nodes.capacity() and nodes.capacity() <= MAX_RECYCLED_BATCH_CAP:
            self.nodes = nodes^
        geom_patches.clear()
        if (
            geom_patches.capacity() > self.geom_patches.capacity()
            and geom_patches.capacity() <= MAX_RECYCLED_BATCH_CAP
        ):
            self.geom_patches = geom_patches^

    def merge(mut self, var other: RecycledBatchBufs[Self.N]):
        """Merges `other` into `self` through `push`."""
        self.push(other.nodes^, other.geom_patches^)

    def take_nodes(mut self, min_len: Int) -> List[Self.N]:
        """Takes the recycled node vector and reserves at least `min_len`.

        Returns an empty, unallocated list (leaving any warm buffer in `self`) when `min_len == 0`.
        """
        if min_len == 0:
            return List[Self.N]()
        var v = List[Self.N]()
        swap(v, self.nodes)
        v.clear()
        v.reserve(min_len)
        return v^


def ensure_runtime_tooling_hooks():
    """Runs the registered runtime-tooling bootstrap, if one was registered.

    No registration exists in the Mojo port yet, so this is a no-op. It stays as the call site
    that the host-hook bootstrap will fill in.
    """
    pass
