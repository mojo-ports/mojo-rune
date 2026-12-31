# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/morph/scratch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thread-local scratch storage and buffer helpers for path morphing and trimming.

`ThreadKey` provides one scratch slot per pthread. A process-wide registry initializes the key under
a lock; slot state, rest epochs, and reentrant checkouts remain per-thread. Mojo has no panic unwind,
so a caller that catches a `raises` error marks its guard poisoned before it leaves the scope.
Trim and rest are explicit per-thread calls because the port's `RestHooks` registry is host-owned.
"""

from std.memory.alloc import unsafe_alloc
from rune_shape.path import Path, Subpath, V2
from rune_thread.global_state import Global
from rune_thread.key import ThreadKey
from rune_thread.sync import Mutex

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

    def take_from_points(mut self) -> List[V2]:
        self.from_pts.clear()
        var out = self.from_pts^
        self.from_pts = List[V2]()
        return out^

    def take_to_points(mut self) -> List[V2]:
        self.to_pts.clear()
        var out = self.to_pts^
        self.to_pts = List[V2]()
        return out^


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
    _park_cleared_points(points^, spare)


def _park_cleared_points(var points: List[V2], mut spare: List[List[V2]]):
    """Parks a buffer already cleared, subject to the upstream pool caps."""
    var cap = points.capacity()
    if cap == 0 or cap > MAX_POOLED_POINTS or len(spare) >= MAX_POOLED_SUBPATHS:
        return
    spare.append(points^)


def recycle_path(mut path: Path, mut spare: List[List[V2]]):
    """Empties `path.subpaths`, recycling eligible vertex buffers into `spare`."""
    while len(path.subpaths) > 0:
        var sub = path.subpaths.pop()
        sub.points.clear()
        var points = sub.points^
        sub.points = List[V2]()
        _park_cleared_points(points^, spare)


def recycle_aligned(mut aligned: List[AlignedSubpath], mut spare: List[List[V2]]):
    """Drains the aligned pose rings into the reusable point-buffer list."""
    while len(aligned) > 0:
        var sub = aligned.pop()
        _park_cleared_points(sub.take_from_points(), spare)
        _park_cleared_points(sub.take_to_points(), spare)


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


struct MorphScratch(Movable):
    """Reusable working buffers for one path morph, trim, or path generator call."""

    var lengths: List[Float32]
    var seg_dists: List[Float32]
    var ring: List[V2]
    var spare: List[List[V2]]
    var aligned: List[AlignedSubpath]

    def __init__(out self):
        self.lengths = List[Float32]()
        self.seg_dists = List[Float32]()
        self.ring = List[V2]()
        self.spare = List[List[V2]]()
        self.aligned = List[AlignedSubpath]()

    def clear_and_cap(mut self, max_subpaths: Int, max_points: Int) -> Bool:
        """Clears the scratch and drops allocations over the requested caps."""
        var spare_keep = List[List[V2]]()
        for _ in range(len(self.spare)):
            var points = self.spare.pop()
            clear_and_cap_vec[V2](points, max_points)
            if points.capacity() > 0 and len(spare_keep) < max_subpaths:
                spare_keep.append(points^)
        self.spare = spare_keep^

        recycle_aligned(self.aligned, self.spare)

        clear_and_cap_vec[Float32](self.lengths, max_subpaths)
        clear_and_cap_vec[Float32](self.seg_dists, max_points)
        clear_and_cap_vec[V2](self.ring, max_points)
        clear_and_cap_vec[AlignedSubpath](self.aligned, max_subpaths)
        return (
            self.lengths.capacity() > 0
            or self.seg_dists.capacity() > 0
            or self.ring.capacity() > 0
            or self.aligned.capacity() > 0
            or self.spare.capacity() > 0
            or len(self.spare) > 0
        )


struct _MorphScratchSlot(Movable):
    var parked: Optional[MorphScratch]
    var rest_epoch: UInt64
    var active: Int

    def __init__(out self):
        self.parked = None
        self.rest_epoch = 0
        self.active = 0


struct _MorphScratchRegistry(Defaultable, Movable):
    """Lazily creates one pthread key; the key value itself is thread-local."""

    var lock: Mutex
    var key: Optional[ThreadKey[_MorphScratchSlot]]

    def __init__(out self):
        self.lock = Mutex()
        self.key = None

    def __init__(out self, *, deinit move: Self):
        self.lock = move.lock^
        self.key = move.key^

    def get_key(mut self) raises -> Pointer[ThreadKey[_MorphScratchSlot], MutUntrackedOrigin]:
        self.lock.lock()
        if not self.key:
            try:
                var key = ThreadKey[_MorphScratchSlot]()
                self.key = Optional[ThreadKey[_MorphScratchSlot]](key^)
            except e:
                self.lock.unlock()
                raise e^
        var raw_key_ptr = Pointer(to=self.key.value())
        var key_ptr = Pointer[ThreadKey[_MorphScratchSlot], MutUntrackedOrigin](
            unsafe_from_address=Int(raw_key_ptr)
        )
        self.lock.unlock()
        return key_ptr


comptime _MORPH_SCRATCH_REGISTRY = Global[
    "rune_vector.morph.scratch", _MorphScratchRegistry
]


def current_morph_scratch_slot() raises -> Pointer[_MorphScratchSlot, MutUntrackedOrigin]:
    """Current thread's slot, exposed for the focused pool tests."""
    var registry = _MORPH_SCRATCH_REGISTRY.get()
    var key = registry[].get_key()
    if not key[].is_set():
        key[].set(_MorphScratchSlot())
    return key[].get().value()


struct MorphScratchGuard(Movable):
    """RAII checkout from this thread's scratch slot; nested calls use a fresh fallback scratch."""

    var scratch: MorphScratch
    var slot_addr: Int
    var rest_epoch: UInt64
    var counted_active: Bool
    var poisoned: Bool

    def __init__(out self):
        self.scratch = MorphScratch()
        self.slot_addr = 0
        self.rest_epoch = 0
        self.counted_active = False
        self.poisoned = False
        try:
            var slot = current_morph_scratch_slot()
            self.slot_addr = Int(slot)
            self.rest_epoch = slot[].rest_epoch
            self.counted_active = True
            if slot[].active == 0 and slot[].parked:
                self.scratch = slot[].parked.take()
            slot[].active += 1
        except:
            self.slot_addr = 0
            self.counted_active = False

    def __init__(out self, *, deinit move: Self):
        self.scratch = move.scratch^
        self.slot_addr = move.slot_addr
        self.rest_epoch = move.rest_epoch
        self.counted_active = move.counted_active
        self.poisoned = move.poisoned

    def __deinit__(deinit self):
        if self.slot_addr == 0:
            return
        var slot = Pointer[_MorphScratchSlot, MutUntrackedOrigin](unsafe_from_address=self.slot_addr)
        if not self.poisoned and slot[].rest_epoch == self.rest_epoch and not slot[].parked:
            if self.scratch.clear_and_cap(MAX_POOLED_SUBPATHS, MAX_POOLED_POINTS):
                slot[].parked = Optional[MorphScratch](self.scratch^)
        if self.counted_active and slot[].active > 0:
            slot[].active -= 1


def trim_morph_scratch() raises:
    """Per-thread active trim hook: advances the epoch and keeps only small buffers."""
    var slot = current_morph_scratch_slot()
    slot[].rest_epoch += 1
    if slot[].parked:
        var scratch = slot[].parked.take()
        if scratch.clear_and_cap(TRIM_POOLED_SUBPATHS, TRIM_POOLED_POINTS):
            slot[].parked = Optional[MorphScratch](scratch^)


def release_morph_scratch() raises:
    """Per-thread rest hook: invalidates active checkouts and drops the parked scratch."""
    var slot = current_morph_scratch_slot()
    slot[].rest_epoch += 1
    slot[].parked = None
