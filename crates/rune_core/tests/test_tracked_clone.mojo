# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked/clone_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.mod import Selector
from rune_core.tracked.mod import Reads, Tracked, TrackedState
from rune_port_rt.dyn_fn import DynFn1Mut1Raises


@fieldwise_init
struct CloneState(Movable):
    var title: Tracked[String]
    var count: Tracked[UInt32]

    def clone(mut self, mut st: TrackedState) -> CloneState:
        var title = self.title.clone(st)
        var count = self.count.clone(st)
        return CloneState(title^, count^)


def test_tracked_clone_records_read_and_returns_independent_cell() raises:
    var st = TrackedState()
    var src = Tracked[String]("alpha", st)
    var unrelated = Tracked[UInt32](0, st)

    st.begin()
    var copy = src.clone(st)
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(copy.untracked(), "alpha")
    assert_true(copy.get_id() != src.get_id())
    assert_equal(copy.version(st), 0)

    var _ = unrelated.set(1, st)
    assert_false(reads.changed(st))

    st.begin()
    var _ = copy.get(st)
    var copy_reads = Reads()
    st.end_frame_into(copy_reads)
    var _ = copy.set("copied", st)
    assert_false(reads.changed(st))
    assert_true(copy_reads.changed(st))

    st.begin()
    var _ = copy.get(st)
    var fresh_copy_reads = Reads()
    st.end_frame_into(fresh_copy_reads)
    var _ = src.set("beta", st)
    assert_true(reads.changed(st))
    assert_false(fresh_copy_reads.changed(st))

    st.begin()
    var dropped_copy = src.clone(st)
    var drop_reads = Reads()
    st.end_frame_into(drop_reads)
    assert_false(drop_reads.changed(st))
    src^.release(st)
    assert_true(drop_reads.changed(st))
    dropped_copy^.release(st)
    copy^.release(st)
    unrelated^.release(st)


def test_tracked_derived_clone_records_reads_for_all_tracked_fields() raises:
    var st = TrackedState()
    var state = CloneState(
        Tracked[String]("first", st), Tracked[UInt32](1, st)
    )

    st.begin()
    var cloned = state.clone(st)
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(cloned.title.untracked(), "first")
    assert_equal(cloned.count.untracked(), 1)

    var _ = cloned.title.set("clone-title", st)
    var _ = cloned.count.set(99, st)
    assert_false(reads.changed(st))

    var _ = state.title.set("second", st)
    assert_true(reads.changed(st))

    st.begin()
    var cloned_again = state.clone(st)
    var count_reads = Reads()
    st.end_frame_into(count_reads)
    assert_equal(cloned_again.count.untracked(), 1)
    assert_false(count_reads.changed(st))
    var _ = state.count.set(2, st)
    assert_true(count_reads.changed(st))

def test_tracked_clone_invalidates_ad_hoc_and_computed_selectors() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[UInt32](10, runtime.tracked)
    var source_ptr = Pointer(to=source)

    # `Selector` stores Arc[T] and currently requires Copyable T, so the tracked clone itself
    # cannot be the cached output. The closure still clones the tracked source and returns its
    # scalar value, verifying that clone's tracked read invalidates both selector modes.
    def clone_value(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> UInt32:
        var copied = source_ptr[].clone(ctx.tracked)
        var value = copied.untracked()
        copied^.release(ctx.tracked)
        return value

    var cache = Selector[UInt32].new(runtime)
    var first = cache.get_or_compute_eq(
        runtime,
        "tracked-clone",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](clone_value),
    )
    assert_equal(first.get(), 10)
    var hit = cache.get_or_compute_eq(
        runtime,
        "tracked-clone",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](clone_value),
    )
    assert_true(first.ptr_eq(hit))

    var computed = Selector[UInt32].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](clone_value)
    )
    assert_equal(computed.read(runtime).get(), 10)
    assert_equal(computed.evaluations(), 1)
    assert_false(computed.is_dirty(runtime))
    assert_equal(computed.read(runtime).get(), 10)
    assert_equal(computed.evaluations(), 1)

    assert_true(source.set(20, runtime.tracked))
    var updated = cache.get_or_compute_eq(
        runtime,
        "tracked-clone",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](clone_value),
    )
    assert_equal(updated.get(), 20)
    assert_false(first.ptr_eq(updated))
    assert_true(computed.is_dirty(runtime))
    assert_equal(computed.read(runtime).get(), 20)
    assert_equal(computed.evaluations(), 2)
    source^.release(runtime.tracked)
    cache.release(runtime)
    computed.release(runtime)


def test_untracked_value_inspection_does_not_record_read() raises:
    var st = TrackedState()
    var cell = Tracked[UInt32](42, st)
    st.begin()
    # The explicit-runtime port has no Rust `Debug::fmt` hook; inspecting via `untracked()` is its
    # equivalent and must leave the active read frame empty.
    var shown = String(cell.untracked())
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(shown, "42")
    assert_equal(reads.len(), 0)
    var _ = cell.set(99, st)
    assert_false(reads.changed(st))
    cell^.release(st)


def test_tracked_clone_outside_recording_scope_returns_fresh_cell() raises:
    var st = TrackedState()
    assert_equal(st.recording, 0)
    var orig = Tracked[UInt32](7, st)
    var _ = orig.set(8, st)
    assert_equal(orig.version(st), 1)

    var cloned = orig.clone(st)
    assert_equal(cloned.untracked(), 8)
    assert_equal(cloned.version(st), 0)
    assert_true(orig.get_id() != cloned.get_id())
    assert_equal(st.recording, 0)
    orig^.release(st)
    cloned^.release(st)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
