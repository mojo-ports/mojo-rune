# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/selector/inner.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Evaluation state machine and validation for one cached selector value (single-threaded port).

Upstream's `SelectorInner<T>` keeps `EvalState` in a `RefCell`, runs user closures unborrowed,
pushes a thread-local `ACTIVE_STACK` for cycle messages and unwinds through `ActiveGuard`. This
port keeps the same transitions with explicit state:

- `active` marks `EvalState::Active`; re-entry raises ("Selector cycle detected"). The chain text
  of upstream's `ACTIVE_STACK` is not kept (a raised error, not a panic message).
- `entry` is `EvalState::Valid`; `entry` empty and `active` false is `EvalState::Empty`.
- `ActiveGuard` is not needed: nothing unwinds here (compute and eq do not raise).
- The compute closure takes the `TrackedState` (upstream reads thread-locals): a `DynFnMut1`.
- Values are shared as `Arc[T]` (upstream `Rc<T>`); `Arc` is `Copyable`, so a cache hit hands out
  a second handle to the same allocation.
- Reads are keys only: `Reads.deps` (pull-validated selector edges) is not ported here. Those edges
  need the `DepStore` that the Selector owner (57.23) keeps, so the inline `try_validated_rev_inline`
  is left to that part. With no edges the upstream dependency loop is empty, so the keys-only path
  matches upstream exactly.
- `eq` is `Equatable` on `T` plus a per-call flag (upstream passes an `fn` pointer).
- Epochs are `(local, global)` pairs from `TrackedState`. Single-threaded writes bump the local
  epoch only, as upstream does for a thread-exclusive cell.

Not ported (named in State): cycle panics with the full chain, the `ActiveGuard` unwind restore,
the dependency-edge validation, and thread-local `ACTIVE_STACK` (thread rule).
"""

from rune_core.tracked.mod import TrackedState, Reads
from rune_port_rt.arc import Arc
from rune_port_rt.dyn_fn import DynFnMut1


def _same_epoch(a: Tuple[UInt64, UInt64], b: Tuple[UInt64, UInt64]) -> Bool:
    return a[0] == b[0] and a[1] == b[1]


struct Entry[T: Copyable & Deinitable](Movable):
    """A cached value with the key it was computed under and the reads it observed."""

    var key: UInt64
    var reads: Reads
    var value: Arc[Self.T]

    def __init__(out self, key: UInt64, var reads: Reads, var value: Arc[Self.T]):
        self.key = key
        self.reads = reads^
        self.value = value^


struct SelectorInner[T: Copyable & Deinitable & Equatable](Movable):
    """Cached output plus the counters upstream reports (`SelectorMeta`, `EvalState`)."""

    var id: UInt64
    var has_eq: Bool
    var compute: Optional[DynFnMut1[TrackedState, Self.T]]
    var dirty: Bool
    var active: Bool
    var entry: Optional[Entry[Self.T]]
    var verified_epoch: Tuple[UInt64, UInt64]
    var output_rev: UInt64
    var evaluations: UInt64
    var validations: UInt64
    var cutoffs: UInt64

    def __init__(
        out self,
        id: UInt64,
        var compute: Optional[DynFnMut1[TrackedState, Self.T]],
        has_eq: Bool,
    ):
        self.id = id
        self.has_eq = has_eq
        self.compute = compute^
        self.dirty = False
        self.active = False
        self.entry = None
        self.verified_epoch = (0, 0)
        self.output_rev = 0
        self.evaluations = 0
        self.validations = 0
        self.cutoffs = 0

    def is_computed(self) -> Bool:
        return Bool(self.compute)

    def state_label(self) -> String:
        """`empty`, `active` or `valid`, as upstream's Debug output names them."""
        if self.active:
            return "active"
        if self.entry:
            return "valid"
        return "empty"

    def _is_verified_at(self, now: Tuple[UInt64, UInt64]) -> Bool:
        return not self.dirty and now[0] != 0 and _same_epoch(self.verified_epoch, now)

    def _stamp(mut self, epoch_at_start: Tuple[UInt64, UInt64], reads_ok: Bool, st: TrackedState):
        """Records the epoch as verified when nothing moved since it was taken (upstream
        `stamp_verified`; `reads_ok` is `Reads.all_verified_at()` computed by the caller)."""
        if not self.dirty and epoch_at_start[0] != 0 and _same_epoch(st.current_epoch(), epoch_at_start) and reads_ok:
            self.verified_epoch = epoch_at_start
        else:
            self.verified_epoch = (0, 0)

    def _advance_rev(mut self):
        self.output_rev += 1

    def invalidate(mut self, mut st: TrackedState):
        """Marks the value stale: the next read recomputes it (upstream `invalidate`)."""
        self.dirty = True
        self.verified_epoch = (0, 0)
        st.bump_epoch()

    def clear(mut self, mut st: TrackedState):
        """Drops the cached value (upstream `finish_clear`): invalidate, and bump the revision
        when a value was there."""
        var had = Bool(self.entry)
        self.entry = None
        self.invalidate(st)
        if had:
            self._advance_rev()

    def _validate_reads(mut self, st: TrackedState, now: Tuple[UInt64, UInt64]) -> Bool:
        """Upstream `validate_reads` on the cached entry: unchanged reads stamp the epoch."""
        self.validations += 1
        var changed = self.entry.value().reads.changed(st)
        if not changed:
            var ok = self.entry.value().reads.all_verified_at()
            self._stamp(now, ok, st)
            return True
        return False

    def _recompute(
        mut self,
        mut st: TrackedState,
        key: UInt64,
        mut compute: DynFnMut1[TrackedState, Self.T],
        eq: Bool,
    ) -> Tuple[Arc[Self.T], Bool]:
        """Upstream `recompute_with_guard` and `run_recompute`: run `compute` under a read scope,
        compare with the previous value when `eq` applies, and commit the new entry.

        The caller has set `active`; this clears it on every path."""
        var had_prev = Bool(self.entry)
        var prev_key_changed = False
        if had_prev:
            prev_key_changed = self.entry.value().key != key
        var has_eq = eq and had_prev

        # Clear `dirty` before running `compute` so an explicit invalidation requested during the
        # computation stays set for the next pull.
        self.dirty = False
        if prev_key_changed:
            st.bump_epoch()
        var epoch_at_start = st.current_epoch()
        st.begin()
        var pending = compute(st)
        self.evaluations += 1

        var same = False
        var checked_eq = False
        var before = (UInt64(0), UInt64(0))
        if has_eq:
            before = st.current_epoch()
            checked_eq = True
            var rec = st.pause()
            same = self.entry.value().value.get() == pending
            st.resume(rec)

        var reads = Reads()
        st.end_frame_into(reads)
        if checked_eq and not _same_epoch(st.current_epoch(), before):
            # A reactive input changed during `eq`: the snapshot may pair an old value with a new
            # version, so the next pull recomputes.
            self.dirty = True

        if same and had_prev:
            var prev = self.entry.take()
            var key_changed = prev.key != key
            var reads_ok = reads.all_verified_at()
            if key_changed:
                # Switching keys changes the dependency contract even when output compares equal.
                self._advance_rev()
            else:
                self.cutoffs += 1
            self._stamp(epoch_at_start, reads_ok, st)
            prev.key = key
            prev.reads = reads^
            var kept = prev.value.copy()
            self.entry = Optional[Entry[Self.T]](prev^)
            self.active = False
            return (kept^, key_changed)

        var out = Arc[Self.T](pending^)
        var reads_ok = reads.all_verified_at()
        self._advance_rev()
        self._stamp(epoch_at_start, reads_ok, st)
        self.entry = Optional[Entry[Self.T]](Entry[Self.T](key, reads^, out.copy()))
        self.active = False
        return (out^, True)

    def _eval_with(
        mut self,
        mut st: TrackedState,
        key: UInt64,
        mut compute: DynFnMut1[TrackedState, Self.T],
        eq: Bool,
    ) raises -> Tuple[Arc[Self.T], Bool]:
        """Upstream `eval_with`: serve the cache when it still holds, else recompute.

        Returns the value and whether the output revision moved (`true` for a new value or a key
        switch; `false` for a cache hit or an equal-output cutoff on the same key)."""
        if self.active:
            raise Error("Selector cycle detected")
        var now = st.current_epoch()
        if not self.dirty and self.entry and self.entry.value().key == key:
            if self._is_verified_at(now):
                return (self.entry.value().value.copy(), False)
            # Inline check: keys unchanged and no dependency edges to pull.
            if not self.entry.value().reads.keys_changed(st):
                self.validations += 1
                var ok = self.entry.value().reads.all_verified_at()
                self._stamp(now, ok, st)
                return (self.entry.value().value.copy(), False)

        self.active = True
        if not self.dirty and self.entry and self.entry.value().key == key:
            if self._validate_reads(st, now):
                var kept = self.entry.value().value.copy()
                self.active = False
                return (kept^, False)
        return self._recompute(st, key, compute, eq)

    def eval_adhoc(
        mut self,
        mut st: TrackedState,
        key: UInt64,
        mut compute: DynFnMut1[TrackedState, Self.T],
        eq: Bool,
    ) raises -> Tuple[Arc[Self.T], Bool]:
        """Ad-hoc read with a caller-supplied closure (upstream `eval_with` from `get*`)."""
        return self._eval_with(st, key, compute, eq)

    def read_computed(mut self, mut st: TrackedState) raises -> Tuple[Arc[Self.T], Bool]:
        """Owned repeatable selector read (upstream `eval_computed`, key 0)."""
        if not self.compute:
            raise Error("Selector::read requires Selector::computed*")
        var f = self.compute.take()
        var out = self._eval_with(st, 0, f, self.has_eq)
        self.compute = Optional[DynFnMut1[TrackedState, Self.T]](f^)
        return out^

    def validated_rev(mut self, mut st: TrackedState) raises -> Optional[UInt64]:
        """Upstream `PullDep::validated_rev`: the revision after making the cache valid, or
        `None` when there is nothing to report (no entry, or an ad-hoc selector that cannot
        recompute without its closure)."""
        var now = st.current_epoch()
        if self._is_verified_at(now):
            if self.entry:
                return Optional[UInt64](self.output_rev)
            return None
        if self.active:
            raise Error("Selector cycle detected")
        if not self.entry:
            return None
        self.active = True
        if not self.dirty and self._validate_reads(st, now):
            var rev = self.output_rev
            self.active = False
            return Optional[UInt64](rev)
        if self.is_computed():
            var f = self.compute.take()
            var eq = self.has_eq
            var _out = self._recompute(st, 0, f, eq)
            self.compute = Optional[DynFnMut1[TrackedState, Self.T]](f^)
            return Optional[UInt64](self.output_rev)
        # Ad-hoc: keep the prior entry so the next `get` can reuse it, and report nothing.
        self.active = False
        return None
