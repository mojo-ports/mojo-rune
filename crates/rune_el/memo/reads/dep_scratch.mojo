# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/memo/reads/dep_scratch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scratch buffer for pull-validating selector dependencies.

Deviations from the Rust module:
- The thread-local `DEP_SCRATCH_POOL` is an explicit `DepScratchPool` the caller owns (thread
  rule: no thread-local storage). The pool limits (at most 4 buffers, each at most 64 entries)
  are kept.
- The Rust `Drop` impl is an explicit `release` step, and unwinding is not ported.
- `DepScratch::Inline` (a fixed `[Option<_>; 8]` on the stack) becomes a `List` capped at 8
  entries. The variant is still tracked (`Empty`, `Inline`, `Heap`) so the spill rules match.
- `find_missed` takes the `DepStore` explicitly, because `RecordedDep::holds` needs it.
"""

from rune_core.tracked.deps import DepStore, RecordedDep


comptime INLINE_DEP_CAP: Int = 8
comptime POOLED_DEP_CAP: Int = 64
comptime MAX_POOLED_DEP_VECS: Int = 4

comptime SCRATCH_EMPTY: UInt8 = 0
comptime SCRATCH_INLINE: UInt8 = 1
comptime SCRATCH_HEAP: UInt8 = 2


struct DepScratchPool(Movable):
    """The explicit replacement for the thread-local pool of overflow buffers."""

    var vecs: List[List[RecordedDep]]

    def __init__(out self):
        self.vecs = List[List[RecordedDep]]()

    def trim(mut self):
        """`trim_dep_scratch_pool`: drops every pooled buffer."""
        self.vecs = List[List[RecordedDep]]()


def take_pooled_dep_vec(mut pool: DepScratchPool, needed: Int) -> List[RecordedDep]:
    """Pops a pooled buffer (or a new one) and makes room for `needed` entries."""
    var vec = List[RecordedDep]()
    if len(pool.vecs) > 0:
        vec = pool.vecs.pop()
    vec.clear()
    if vec.capacity() < needed:
        vec.reserve(needed)
    return vec^


struct DepScratch(Movable):
    """Zero-allocation scratch for pull-validating dependencies, in first-read order."""

    var kind: UInt8
    var items: List[RecordedDep]

    def __init__(out self):
        self.kind = SCRATCH_EMPTY
        self.items = List[RecordedDep]()

    def extend_from_slice(mut self, mut pool: DepScratchPool, slice: List[RecordedDep]):
        """Appends `slice`, spilling from inline storage to a pooled buffer when it no longer fits."""
        if len(slice) == 0:
            return
        if self.kind == SCRATCH_EMPTY and len(slice) <= INLINE_DEP_CAP:
            self.items = slice.copy()
            self.kind = SCRATCH_INLINE
        elif self.kind == SCRATCH_EMPTY:
            var vec = take_pooled_dep_vec(pool, len(slice))
            for dep in slice:
                vec.append(dep)
            self.items = vec^
            self.kind = SCRATCH_HEAP
        elif self.kind == SCRATCH_INLINE and len(self.items) + len(slice) <= INLINE_DEP_CAP:
            for dep in slice:
                self.items.append(dep)
        elif self.kind == SCRATCH_INLINE:
            var needed = len(self.items) + len(slice)
            var vec = take_pooled_dep_vec(pool, needed)
            for dep in self.items:
                vec.append(dep)
            for dep in slice:
                vec.append(dep)
            self.items = vec^
            self.kind = SCRATCH_HEAP
        else:
            for dep in slice:
                self.items.append(dep)

    def find_missed(self, store: DepStore) -> Optional[Tuple[UInt64, UInt64]]:
        """First dependency that no longer holds, as `(selector_id, recorded_rev)`."""
        for dep in self.items:
            if not dep.holds(store):
                return Optional[Tuple[UInt64, UInt64]]((dep.id(), dep.rev()))
        return None

    def release(mut self, mut pool: DepScratchPool):
        """The `Drop` of `DepScratch`: a heap buffer of at most 64 entries goes back to the pool."""
        if self.kind == SCRATCH_HEAP:
            self.items.clear()
            var cap = self.items.capacity()
            if cap > 0 and cap <= POOLED_DEP_CAP and len(pool.vecs) < MAX_POOLED_DEP_VECS:
                var recycled = self.items^
                pool.vecs.append(recycled^)
            self.items = List[RecordedDep]()
        else:
            self.items.clear()
        self.kind = SCRATCH_EMPTY
