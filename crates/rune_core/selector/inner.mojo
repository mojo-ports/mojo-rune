# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/selector/inner.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Evaluation state machine and validation for one cached selector value (single-threaded port).

Upstream's SelectorInner<T> keeps EvalState in a RefCell, runs user closures unborrowed, pushes a
thread-local ACTIVE_STACK for cycle messages and unwinds through ActiveGuard. This port keeps the
same transitions with explicit state:

- active marks EvalState::Active; re-entry raises ("Selector cycle detected"). The chain text of
  upstream's ACTIVE_STACK is not kept (a raised error, not a panic message).
- entry is EvalState::Valid; entry empty and active false is EvalState::Empty.
- A try/except path restores the prior entry and closes explicit read frames when a compute raises,
  matching the state restoration provided by upstream ActiveGuard.
- The compute closure takes SelectorRuntime (upstream reads thread-locals): a dynamic call.
- SelectorRuntime owns selector read frames alongside tracked key frames. Each captured edge stores
  the 57.21 id/revision record and an erased weak validation hook; this keeps dynamic edges and the
  inline/pull distinction while making TLS explicit.
- Values are shared as Arc[T] (upstream Rc<T>); Arc is Copyable, so a cache hit hands out a second
  handle to the same allocation.
- Equality is an optional type-erased callback (upstream stores an optional function pointer); custom
  comparators work for Copyable outputs without Equatable.
- Epochs are (local, global) pairs from TrackedState. Single-threaded writes bump the local epoch
  only, as upstream does for a thread-exclusive cell.

Not ported (named in State): cycle panics with the full chain and thread-local ACTIVE_STACK (thread
rule). SelectorRuntime is explicitly single-threaded, and the Arc backend requires Copyable +
Deinitable output values.
"""

from std.collections import List
from std.memory import ArcPointer
from rune_core.tracked.deps import (
    DepStore,
    MAX_INLINE_DEPTH,
    InlineHold,
    InlineRev,
    RecordedDep,
)
from rune_core.tracked.mod import TrackedState, Reads
from rune_core.tracked.mod import MAX_POOLED_FRAME_CAP, CellKey
from rune_port_rt.arc import Arc, Weak
from rune_port_rt.dyn_fn import (
    DynFn1Mut1Raises,
    DynFn2Mut1Raises,
    RcDynFn2Mut1Raises,
    RcDynFn2Raises,
)


struct PullDep(Copyable):
    """A weak selector edge: the 57.21 id/revision record plus a caller-owned pull hook.

    The hook is erased and keeps an ArcPointer to the child's inner state, not its selector token.
    Explicit `release(runtime)` marks the id dead before a retained inner state can be observed.
    This preserves weak handle semantics while keeping the callback target stable through moves.
    """

    var snapshot: RecordedDep
    var validate: RcDynFn2Mut1Raises[UInt64, UInt8, SelectorRuntime, InlineRev]

    def __init__(
        out self,
        snapshot: RecordedDep,
        var validate: DynFn2Mut1Raises[UInt64, UInt8, SelectorRuntime, InlineRev],
    ):
        self.snapshot = snapshot
        self.validate = RcDynFn2Mut1Raises[UInt64, UInt8, SelectorRuntime, InlineRev](validate^)

    def id(self) -> UInt64:
        return self.snapshot.id()

    def revision(self) -> UInt64:
        return self.snapshot.rev()

    def set_revision(mut self, revision: UInt64):
        self.snapshot.rev_value = revision

    def try_holds_inline(
        self, mut runtime: SelectorRuntime, now: Tuple[UInt64, UInt64], depth: Int
    ) raises -> InlineHold:
        if runtime.is_released(self.id()):
            return InlineHold.Missed
        if depth <= 0:
            return InlineHold.NeedsPull
        match self.validate(self.id(), UInt8(depth - 1), runtime):
            case InlineRev.Rev(revision):
                return InlineHold.Holds if revision == self.revision() else InlineHold.Missed
            case InlineRev.Empty():
                return InlineHold.Missed
            case InlineRev.NeedsPull():
                return InlineHold.NeedsPull

    def holds(self, mut runtime: SelectorRuntime) raises -> Bool:
        if runtime.is_released(self.id()):
            return False
        match self.validate(self.id(), UInt8(255), runtime):
            case InlineRev.Rev(revision):
                return revision == self.revision()
            case InlineRev.Empty():
                return False
            case InlineRev.NeedsPull():
                return False


struct SelectorRuntime(Movable):
    """Explicit single-thread owner for selector epochs and tracked read scopes.

    Upstream stores these in TLS. Mojo calls carry this value through the selector graph so
    nested reads share one tracked frame stack and epoch pair.
    """

    var tracked: TrackedState
    var dep_store: DepStore
    var dependency_frames: List[List[PullDep]]
    var released_ids: List[UInt64]
    var active_selector_ids: List[UInt64]
    var next_selector_id: UInt64

    def __init__(out self):
        self.tracked = TrackedState()
        self.dep_store = DepStore()
        self.dependency_frames = List[List[PullDep]]()
        self.released_ids = List[UInt64]()
        self.active_selector_ids = List[UInt64]()
        self.next_selector_id = 1

    def allocate_selector_id(mut self) -> UInt64:
        var result = self.next_selector_id
        self.next_selector_id += 1
        if self.next_selector_id == 0:
            self.next_selector_id = 1
        return result

    def current_epoch(self) -> Tuple[UInt64, UInt64]:
        return self.tracked.current_epoch()

    def bump_epoch(mut self):
        self.tracked.bump_epoch()

    def begin(mut self):
        self.tracked.begin()

    def end_frame_into(mut self, mut reads: Reads):
        self.tracked.end_frame_into(reads)

    def pause(mut self) -> UInt32:
        return self.tracked.pause()

    def resume(mut self, recording: UInt32):
        self.tracked.resume(recording)

    def reads_changed(self, reads: Reads) -> Bool:
        return reads.changed(self.tracked)

    def reads_keys_changed(self, reads: Reads) -> Bool:
        return reads.keys_changed(self.tracked)

    def reads_all_verified(self, reads: Reads) -> Bool:
        return reads.all_verified_at()

    def read_into_parent(mut self, reads: Reads):
        reads.read(self.tracked)

    def begin_selector_reads(mut self):
        self.tracked.begin()
        self.dependency_frames.append(List[PullDep]())

    def finish_selector_reads(mut self, mut reads: Reads) -> List[PullDep]:
        self.tracked.end_frame_into(reads)
        return self.dependency_frames.pop()

    def record_dependency(mut self, var dep: PullDep):
        if len(self.dependency_frames) == 0:
            return
        var frame = len(self.dependency_frames) - 1
        for i in range(len(self.dependency_frames[frame])):
            if self.dependency_frames[frame][i].id() == dep.id():
                self.dependency_frames[frame][i].set_revision(dep.revision())
                return
        self.dependency_frames[frame].append(dep^)

    def dependencies_hold(
        mut self,
        deps: List[PullDep],
        now: Tuple[UInt64, UInt64],
        depth: Int,
        pull: Bool,
    ) raises -> Bool:
        for i in range(len(deps)):
            if pull:
                if not deps[i].holds(self):
                    return False
                continue
            match deps[i].try_holds_inline(self, now, depth):
                case InlineHold.Holds:
                    pass
                case InlineHold.Missed:
                    return False
                case InlineHold.NeedsPull:
                    return False
        return True

    def publish_dependencies(mut self, id: UInt64, deps: List[PullDep]):
        var recorded = List[Tuple[UInt64, UInt64]]()
        for i in range(len(deps)):
            recorded.append((deps[i].id(), deps[i].revision()))
        self.dep_store.set_dependencies(id, recorded)

    def release_selector(mut self, id: UInt64):
        """Explicit Drop bridge: Mojo destructors cannot mutate the owning runtime."""
        if self.is_released(id):
            return
        self.dep_store.release(id)
        self.tracked.bump_epoch()
        self.released_ids.append(id)

    def is_released(self, id: UInt64) -> Bool:
        for released in self.released_ids:
            if released == id:
                return True
        return False

    def is_selector_active(self, id: UInt64) -> Bool:
        for active in self.active_selector_ids:
            if active == id:
                return True
        return False

    def enter_selector(mut self, id: UInt64):
        self.active_selector_ids.append(id)

    def leave_selector(mut self):
        if len(self.active_selector_ids) > 0:
            var _ = self.active_selector_ids.pop()


def _same_epoch(a: Tuple[UInt64, UInt64], b: Tuple[UInt64, UInt64]) -> Bool:
    return a[0] == b[0] and a[1] == b[1]


struct Entry[T: Copyable & Deinitable](Movable):
    """A cached value with the key it was computed under and the reads it observed."""

    var key: UInt64
    var reads: Reads
    var dependencies: List[PullDep]
    var value: Arc[Self.T]

    def __init__(
        out self,
        key: UInt64,
        var reads: Reads,
        var dependencies: List[PullDep],
        var value: Arc[Self.T],
    ):
        self.key = key
        self.reads = reads^
        self.dependencies = dependencies^
        self.value = value^


def _reuse_entry_buffers[T: Copyable & Deinitable](
    mut entry: Entry[T], reads: Reads, mut dependencies: List[PullDep]
):
    """Keeps the prior entry's read/dependency allocations across a successful recompute."""
    entry.reads.keys.clear()
    if entry.reads.keys.capacity() > MAX_POOLED_FRAME_CAP:
        entry.reads.keys = List[Tuple[CellKey, UInt64]]()
    for item in reads.keys:
        entry.reads.keys.append(item)
    entry.dependencies.clear()
    if entry.dependencies.capacity() > MAX_POOLED_FRAME_CAP:
        entry.dependencies = List[PullDep]()
    while len(dependencies) > 0:
        var dep = dependencies.pop()
        entry.dependencies.insert(0, dep^)


struct SelectorInner[T: Copyable & Deinitable](Movable):
    """Cached output plus the counters upstream reports (`SelectorMeta`, `EvalState`)."""

    var id: UInt64
    var label: Optional[String]
    var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]]
    var compute: Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]]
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
        var compute: Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
        var label: Optional[String] = None,
    ):
        self.id = id
        self.label = label^
        self.eq = eq^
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

    def check_verified_fast(self, now: Tuple[UInt64, UInt64]) raises -> Optional[Bool]:
        if not self._is_verified_at(now):
            return None
        if self.active:
            raise Error("Selector cycle detected")
        return Optional[Bool](Bool(self.entry))

    def revision(self) -> UInt64:
        return self.output_rev

    def dep_count(self) -> Int:
        if not self.entry:
            return 0
        return len(self.entry.value().reads.keys) + len(self.entry.value().dependencies)

    def peek(self) -> Optional[Arc[Self.T]]:
        if not self.entry:
            return None
        var value = Arc[Self.T](copy=self.entry.value().value)
        return Optional[Arc[Self.T]](value^)

    def is_dirty(mut self, mut st: SelectorRuntime) raises -> Bool:
        var now = st.current_epoch()
        var fast = self.check_verified_fast(now)
        if fast:
            return not fast.value()
        if self.active:
            raise Error("Selector cycle detected")
        if not self.entry:
            return True
        if self.dirty:
            return True
        self.active = True
        try:
            var valid = self._validate_reads(st, now)
            self.active = False
            return not valid
        except e:
            self.active = False
            raise e^

    def _is_verified_at(self, now: Tuple[UInt64, UInt64]) -> Bool:
        return not self.dirty and now[0] != 0 and _same_epoch(self.verified_epoch, now)

    def _stamp(
        mut self,
        epoch_at_start: Tuple[UInt64, UInt64],
        reads_ok: Bool,
        mut st: SelectorRuntime,
    ):
        """Records the epoch as verified when nothing moved since it was taken (upstream
        `stamp_verified`; `reads_ok` is `Reads.all_verified_at()` computed by the caller)."""
        if not self.dirty and epoch_at_start[0] != 0 and _same_epoch(st.current_epoch(), epoch_at_start) and reads_ok:
            self.verified_epoch = epoch_at_start
            st.dep_store.set_revision(self.id, self.output_rev)
            st.dep_store.mark_verified_at(self.id, epoch_at_start)
        else:
            self.verified_epoch = (0, 0)
            st.dep_store.mark_needs_pull(self.id)

    def _advance_rev(mut self) raises:
        if self.output_rev == 0xFFFF_FFFF_FFFF_FFFF:
            raise Error("Selector output revision counter exhausted")
        self.output_rev += 1

    def invalidate(mut self, mut st: SelectorRuntime):
        """Marks the value stale: the next read recomputes it (upstream `invalidate`)."""
        self.dirty = True
        self.verified_epoch = (0, 0)
        st.bump_epoch()
        st.dep_store.mark_needs_pull(self.id)

    def clear(mut self, mut st: SelectorRuntime) raises:
        """Drops the cached value (upstream `finish_clear`): invalidate, and bump the revision
        when a value was there. Re-entrant clear is rejected like upstream's clear panic."""
        if self.active:
            raise Error("Selector cannot be cleared while evaluating")
        var had = Bool(self.entry)
        var old: Optional[Entry[Self.T]] = None
        if had:
            old = Optional[Entry[Self.T]](self.entry.take())
        self.entry = None
        self.invalidate(st)
        st.dep_store.clear(self.id)
        if had:
            self._advance_rev()
        var _ = old

    def _validate_reads(
        mut self, mut st: SelectorRuntime, now: Tuple[UInt64, UInt64]
    ) raises -> Bool:
        """Upstream `validate_reads` on the cached entry: unchanged reads stamp the epoch."""
        self.validations += 1
        var changed = st.reads_changed(self.entry.value().reads)
        if not changed and st.dependencies_hold(
            self.entry.value().dependencies, now, MAX_INLINE_DEPTH, True
        ):
            var ok = st.reads_all_verified(self.entry.value().reads)
            self._stamp(now, ok, st)
            return True
        return False

    def _recompute(
        mut self,
        mut st: SelectorRuntime,
        key: UInt64,
        mut compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
    ) raises -> Tuple[Arc[Self.T], Bool]:
        """Upstream `recompute_with_guard` and `run_recompute`: run `compute` under a read scope,
        compare with the previous value when `eq` applies, and commit the new entry.

        The caller has set `active`; this clears it on every path."""
        var had_prev = Bool(self.entry)
        var prev_key_changed = False
        if had_prev:
            prev_key_changed = self.entry.value().key != key
        var has_eq = Bool(eq) and had_prev

        # Clear `dirty` before running `compute` so an explicit invalidation requested during the
        # computation stays set for the next pull.
        var was_dirty = self.dirty
        self.dirty = False
        if prev_key_changed:
            st.bump_epoch()
        var epoch_at_start = st.current_epoch()
        st.begin_selector_reads()
        var pending: Self.T
        try:
            pending = compute(NoneType(), st)
        except e:
            var discarded = Reads()
            var _ = st.finish_selector_reads(discarded)
            # Preserve invalidation requested before or during the failed evaluation.
            self.dirty = self.dirty or was_dirty
            self.active = False
            raise e^
        self.evaluations += 1

        var same = False
        var checked_eq = False
        var before = (UInt64(0), UInt64(0))
        if has_eq:
            before = st.current_epoch()
            checked_eq = True
            var rec = st.pause()
            var previous = self.entry.value().value.get()
            try:
                same = eq.value()(previous, pending)
                st.resume(rec)
            except e:
                st.resume(rec)
                var discarded = Reads()
                var _ = st.finish_selector_reads(discarded)
                self.dirty = self.dirty or was_dirty
                self.active = False
                raise e^

        var reads = Reads()
        var dependencies = st.finish_selector_reads(reads)
        if checked_eq and not _same_epoch(st.current_epoch(), before):
            # A reactive input changed during `eq`: the snapshot may pair an old value with a new
            # version, so the next pull recomputes.
            self.dirty = True

        if same and had_prev:
            var reads_ok = st.reads_all_verified(reads) and st.dependencies_hold(
                dependencies, st.current_epoch(), MAX_INLINE_DEPTH, False
            )
            var key_changed = self.entry.value().key != key
            if key_changed:
                # Switching keys changes the dependency contract even when output compares equal.
                self._advance_rev()
            else:
                self.cutoffs += 1
            var prev = self.entry.take()
            self._stamp(epoch_at_start, reads_ok, st)
            prev.key = key
            _reuse_entry_buffers(prev, reads, dependencies)
            st.publish_dependencies(self.id, prev.dependencies)
            var kept = prev.value.copy()
            self.entry = Optional[Entry[Self.T]](prev^)
            self.active = False
            return (kept^, key_changed)

        var out = Arc[Self.T](pending^)
        var reads_ok = st.reads_all_verified(reads) and st.dependencies_hold(
            dependencies, st.current_epoch(), MAX_INLINE_DEPTH, False
        )
        self._advance_rev()
        self._stamp(epoch_at_start, reads_ok, st)
        if had_prev:
            var prev = self.entry.take()
            prev.key = key
            prev.value = out.copy()
            _reuse_entry_buffers(prev, reads, dependencies)
            self.entry = Optional[Entry[Self.T]](prev^)
        else:
            self.entry = Optional[Entry[Self.T]](
                Entry[Self.T](key, reads^, dependencies^, out.copy())
            )
        st.publish_dependencies(self.id, self.entry.value().dependencies)
        self.active = False
        return (out^, True)

    def _eval_with(
        mut self,
        mut st: SelectorRuntime,
        key: UInt64,
        mut compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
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
            # Inline validation checks direct tracked reads plus each weak selector edge.
            if not st.reads_keys_changed(self.entry.value().reads) and st.dependencies_hold(
                self.entry.value().dependencies, now, MAX_INLINE_DEPTH, False
            ):
                self.validations += 1
                var ok = st.reads_all_verified(self.entry.value().reads)
                self._stamp(now, ok, st)
                return (self.entry.value().value.copy(), False)

        var was_dirty = self.dirty
        self.active = True
        try:
            if not self.dirty and self.entry and self.entry.value().key == key:
                if self._validate_reads(st, now):
                    var kept = self.entry.value().value.copy()
                    self.active = False
                    return (kept^, False)
            return self._recompute(st, key, compute, eq^)
        except e:
            self.active = False
            self.dirty = self.dirty or was_dirty
            raise e^

    def try_validated_rev_inline(
        mut self, mut st: SelectorRuntime, now: Tuple[UInt64, UInt64], depth: Int
    ) raises -> InlineRev:
        """Upstream `PullDep::try_validated_rev_inline`, including tracked and selector reads."""
        if self.active:
            return InlineRev.NeedsPull()
        if self._is_verified_at(now):
            if self.entry:
                return InlineRev.Rev(self.output_rev)
            return InlineRev.Empty()
        if not self.entry:
            return InlineRev.Empty()
        if self.dirty:
            return InlineRev.NeedsPull() if self.is_computed() else InlineRev.Empty()
        if depth <= 0:
            return InlineRev.NeedsPull()
        if st.reads_keys_changed(self.entry.value().reads):
            return InlineRev.NeedsPull() if self.is_computed() else InlineRev.Empty()
        for i in range(len(self.entry.value().dependencies)):
            match self.entry.value().dependencies[i].try_holds_inline(st, now, depth):
                case InlineHold.Holds:
                    pass
                case InlineHold.Missed:
                    return InlineRev.NeedsPull() if self.is_computed() else InlineRev.Empty()
                case InlineHold.NeedsPull:
                    return InlineRev.NeedsPull()
        self.validations += 1
        self._stamp(now, st.reads_all_verified(self.entry.value().reads), st)
        return InlineRev.Rev(self.output_rev)

    def eval_adhoc(
        mut self,
        mut st: SelectorRuntime,
        key: UInt64,
        mut compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
    ) raises -> Tuple[Arc[Self.T], Bool]:
        """Ad-hoc read with a caller-supplied closure (upstream `eval_with` from `get*`)."""
        return self._eval_with(st, key, compute, eq^)

    def read_computed(mut self, mut st: SelectorRuntime) raises -> Tuple[Arc[Self.T], Bool]:
        """Owned repeatable selector read (upstream `eval_computed`, key 0)."""
        if not self.compute:
            raise Error("Selector::read requires Selector::computed*")
        var f = self.compute.take()
        try:
            var out = self._eval_with(st, 0, f, self.eq.copy())
            self.compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](f^)
            return out^
        except e:
            self.compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](f^)
            raise e^

    def pull_validated_rev(mut self, mut st: SelectorRuntime) raises -> InlineRev:
        """Pull validation for a weak edge, restoring active/dirty state on error."""
        var now = st.current_epoch()
        if self._is_verified_at(now):
            if self.entry:
                return InlineRev.Rev(self.output_rev)
            return InlineRev.Empty()
        if self.active:
            return InlineRev.NeedsPull()
        if not self.entry:
            return InlineRev.Empty()
        var was_dirty = self.dirty
        self.active = True
        try:
            if not self.dirty and self._validate_reads(st, now):
                var rev = self.output_rev
                self.active = False
                return InlineRev.Rev(rev)
            if self.is_computed():
                var f = self.compute.take()
                var eq = self.eq.copy()
                try:
                    var _out = self._recompute(st, 0, f, eq^)
                    self.compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](f^)
                    return InlineRev.Rev(self.output_rev)
                except e:
                    self.compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T]](f^)
                    raise e^
            # Ad-hoc: keep the prior entry so the next get can reuse it, and report nothing.
            self.active = False
            return InlineRev.Empty()
        except e:
            self.active = False
            self.dirty = self.dirty or was_dirty
            raise e^

    def validated_rev(mut self, mut st: SelectorRuntime) raises -> Optional[UInt64]:
        """Upstream `PullDep::validated_rev`: pull the node and return its current revision."""
        match self.pull_validated_rev(st):
            case InlineRev.Rev(revision):
                return Optional[UInt64](revision)
            case InlineRev.Empty():
                return None
            case InlineRev.NeedsPull():
                raise Error("Selector cycle detected")


@fieldwise_init
struct SelectorToken[T: Copyable & Deinitable](Copyable):
    """Strong selector handle token. Pull callbacks keep only a weak token."""

    var id: UInt64
    var inner: ArcPointer[SelectorInner[Self.T]]


struct SelectorHandle[T: Copyable & Deinitable](Movable):
    """Explicit-runtime owner handle used by the public Selector wrapper in 57.23."""

    var strong: Arc[SelectorToken[Self.T]]
    var weak: Weak[SelectorToken[Self.T]]

    def __init__(
        out self,
        var strong: Arc[SelectorToken[Self.T]],
        var weak: Weak[SelectorToken[Self.T]],
    ):
        self.strong = strong^
        self.weak = weak^

    def id(self) -> UInt64:
        return self.strong.get().id

    def label(self) -> Optional[String]:
        var token = self.strong.get()
        if token.inner[].label:
            return Optional[String](token.inner[].label.value().copy())
        return None

    def is_computed(self) -> Bool:
        return Bool(self.strong.get().inner[].compute)

    def revision(self) -> UInt64:
        return self.strong.get().inner[].output_rev

    def evaluations(self) -> UInt64:
        return self.strong.get().inner[].evaluations

    def validations(self) -> UInt64:
        return self.strong.get().inner[].validations

    def cutoffs(self) -> UInt64:
        return self.strong.get().inner[].cutoffs

    def dep_count(self) -> Int:
        return self.strong.get().inner[].dep_count()

    def peek(self) -> Optional[Arc[Self.T]]:
        return self.strong.get().inner[].peek()

    def is_dirty(mut self, mut runtime: SelectorRuntime) raises -> Bool:
        var token = self.strong.get()
        if runtime.is_selector_active(token.id):
            raise Error("Selector cycle detected")
        runtime.enter_selector(token.id)
        try:
            var dirty = token.inner[].is_dirty(runtime)
            runtime.leave_selector()
            return dirty
        except e:
            runtime.leave_selector()
            raise e^

    def revalidate(mut self, mut runtime: SelectorRuntime) raises -> Bool:
        var token = self.strong.get()
        if runtime.is_selector_active(token.id):
            raise Error("Selector cycle detected")
        runtime.enter_selector(token.id)
        try:
            var result = token.inner[].read_computed(runtime)
            runtime.leave_selector()
            return result[1]
        except e:
            runtime.leave_selector()
            raise e^

    def ptr_eq(ref self, other: Self) -> Bool:
        return self.strong.ptr_eq(other.strong)

    def clone(mut self) -> SelectorHandle[Self.T]:
        return SelectorHandle[Self.T](
            Arc[SelectorToken[Self.T]](copy=self.strong), self.weak.copy()
        )

    def _make_dependency(self, id: UInt64, revision: UInt64) -> PullDep:
        var token = self.strong.get()
        var inner = token.inner.copy()
        def validate_dependency(
            selector_id: UInt64, depth: UInt8, mut runtime: SelectorRuntime
        ) raises {var inner^} -> InlineRev:
            if inner[].id != selector_id or runtime.is_released(selector_id):
                return InlineRev.Empty()
            if runtime.is_selector_active(selector_id):
                return InlineRev.NeedsPull()
            runtime.enter_selector(selector_id)
            try:
                if depth == 255:
                    var result = inner[].pull_validated_rev(runtime)
                    runtime.leave_selector()
                    return result^
                var result = inner[].try_validated_rev_inline(
                    runtime, runtime.current_epoch(), Int(depth)
                )
                runtime.leave_selector()
                return result^
            except e:
                runtime.leave_selector()
                raise e^

        var validator = DynFn2Mut1Raises[UInt64, UInt8, SelectorRuntime, InlineRev](
            validate_dependency^
        )
        return PullDep(RecordedDep(id, revision), validator^)

    def read_computed(
        mut self, mut runtime: SelectorRuntime
    ) raises -> Tuple[Arc[Self.T], Bool]:
        var token = self.strong.get()
        if runtime.is_selector_active(token.id):
            raise Error("Selector cycle detected")
        runtime.enter_selector(token.id)
        try:
            var result = token.inner[].read_computed(runtime)
            runtime.leave_selector()
            runtime.record_dependency(self._make_dependency(token.id, token.inner[].output_rev))
            return result^
        except e:
            runtime.leave_selector()
            raise e^

    def eval_adhoc(
        mut self,
        mut runtime: SelectorRuntime,
        key: UInt64,
        mut compute: DynFn1Mut1Raises[NoneType, SelectorRuntime, Self.T],
        var eq: Optional[RcDynFn2Raises[Self.T, Self.T, Bool]],
    ) raises -> Tuple[Arc[Self.T], Bool]:
        var token = self.strong.get()
        if runtime.is_selector_active(token.id):
            raise Error("Selector cycle detected")
        runtime.enter_selector(token.id)
        try:
            var result = token.inner[].eval_adhoc(runtime, key, compute, eq^)
            runtime.leave_selector()
            runtime.record_dependency(self._make_dependency(token.id, token.inner[].output_rev))
            return result^
        except e:
            runtime.leave_selector()
            raise e^

    def validated_rev(mut self, mut runtime: SelectorRuntime) raises -> Optional[UInt64]:
        var token = self.strong.get()
        if runtime.is_selector_active(token.id):
            raise Error("Selector cycle detected")
        runtime.enter_selector(token.id)
        try:
            var result = token.inner[].validated_rev(runtime)
            runtime.leave_selector()
            return result^
        except e:
            runtime.leave_selector()
            raise e^

    def invalidate(mut self, mut runtime: SelectorRuntime):
        var token = self.strong.get()
        token.inner[].invalidate(runtime)

    def clear(mut self, mut runtime: SelectorRuntime) raises:
        var token = self.strong.get()
        token.inner[].clear(runtime)

    def release(mut self, mut runtime: SelectorRuntime):
        """Explicit final-handle drop notification; call on each owner as it is disposed.

        Only the last strong handle marks the selector released. This bridges upstream Drop because
        Mojo destructors cannot mutate the explicit runtime.
        """
        if self.strong.strong_count() == 1:
            runtime.release_selector(self.id())


def new_selector[T: Copyable & Deinitable](
    mut runtime: SelectorRuntime,
    var compute: Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, T]],
    var eq: Optional[RcDynFn2Raises[T, T, Bool]],
    var label: Optional[String] = None,
) -> SelectorHandle[T]:
    var id = runtime.allocate_selector_id()
    var inner = ArcPointer[SelectorInner[T]](
        SelectorInner[T](id, compute^, eq^, label^)
    )
    var strong = Arc[SelectorToken[T]](SelectorToken[T](id, inner^))
    var weak = strong.downgrade()
    runtime.dep_store.register(id, 0)
    return SelectorHandle[T](strong^, weak^)
