"""Focused coverage for Step 57.22's selector pull dependency path."""

from std.collections import Optional
from std.testing import TestSuite, assert_equal, assert_true

from rune_core.selector.inner import SelectorHandle, SelectorRuntime, new_selector
from rune_core.tracked.mod import Tracked
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Raises, RcDynFn2Raises


@fieldwise_init
struct OpaqueValue(Copyable):
    var value: Int


def _int_eq_fn() -> RcDynFn2Raises[Int, Int, Bool]:
    def equal_int(a: Int, b: Int) -> Bool:
        return a == b

    var raw = DynFn2Raises[Int, Int, Bool](equal_int)
    return RcDynFn2Raises[Int, Int, Bool](raw^)


def test_nested_selector_pull_keeps_equal_output_parent_cached() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](1, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def source_value(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var child_compute = DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](source_value)
    var child = new_selector[Int](
        runtime,
        Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](child_compute^),
        Optional[RcDynFn2Raises[Int, Int, Bool]](_int_eq_fn()),
    )
    var child_for_parent = child.clone()

    def parent_value(unit: NoneType, mut ctx: SelectorRuntime) raises {var child_for_parent^} -> Int:
        var value = child_for_parent.read_computed(ctx)
        return value[0].get() + 1

    var parent_compute = DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](parent_value^)
    var parent = new_selector[Int](
        runtime,
        Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](parent_compute^),
        Optional[RcDynFn2Raises[Int, Int, Bool]](_int_eq_fn()),
    )

    var first = parent.read_computed(runtime)
    assert_equal(first[0].get(), 2)
    assert_equal(child.strong.get().inner[].evaluations, 1)
    assert_equal(parent.strong.get().inner[].evaluations, 1)

    source.touch(runtime.tracked)
    var same = parent.read_computed(runtime)
    assert_equal(same[0].get(), 2)
    assert_equal(child.strong.get().inner[].evaluations, 2)
    assert_equal(child.strong.get().inner[].cutoffs, 1)
    assert_equal(parent.strong.get().inner[].evaluations, 1)
    assert_equal(parent.strong.get().inner[].cutoffs, 0)

    assert_true(source.set(2, runtime.tracked))
    var changed = parent.read_computed(runtime)
    assert_equal(changed[0].get(), 3)
    assert_equal(child.strong.get().inner[].evaluations, 3)
    assert_equal(parent.strong.get().inner[].evaluations, 2)
    assert_equal(parent.strong.get().inner[].output_rev, 2)


def test_failed_compute_closes_scope_and_restores_computed_closure() raises:
    var runtime = SelectorRuntime()
    var attempts = Int(0)
    var attempts_ptr = Pointer(to=attempts)

    def sometimes_fails(unit: NoneType, mut ctx: SelectorRuntime) raises {var attempts_ptr} -> Int:
        attempts_ptr[] += 1
        if attempts_ptr[] == 1:
            raise Error("first attempt")
        return 17

    var compute = DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](sometimes_fails)
    var selector = new_selector[Int](
        runtime,
        Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](compute^),
        Optional[RcDynFn2Raises[Int, Int, Bool]](_int_eq_fn()),
    )

    var failed = False
    try:
        var _ = selector.read_computed(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_equal(selector.strong.get().inner[].state_label(), "empty")

    var retried = selector.read_computed(runtime)
    assert_equal(retried[0].get(), 17)
    assert_equal(selector.strong.get().inner[].evaluations, 1)
    assert_equal(attempts_ptr[], 2)


def test_clear_empty_selector_keeps_empty_revision() raises:
    var runtime = SelectorRuntime()
    var selector = new_selector[Int](runtime, None, None)
    selector.clear(runtime)
    assert_equal(selector.strong.get().inner[].state_label(), "empty")
    assert_equal(selector.strong.get().inner[].output_rev, 0)


def test_computed_without_equality_accepts_non_equatable_value() raises:
    var runtime = SelectorRuntime()

    def opaque(unit: NoneType, mut ctx: SelectorRuntime) -> OpaqueValue:
        return OpaqueValue(23)

    var compute = DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue](opaque)
    var selector = new_selector[OpaqueValue](
        runtime,
        Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue]](compute^),
        None,
    )
    var value = selector.read_computed(runtime)
    assert_equal(value[0].get().value, 23)


def test_explicit_release_bumps_runtime_epoch_once() raises:
    var runtime = SelectorRuntime()
    var selector = new_selector[Int](runtime, None, None)
    var before = runtime.current_epoch()
    selector.release(runtime)
    assert_true(runtime.is_released(selector.id()))
    assert_true(runtime.current_epoch()[0] != before[0])
    var after = runtime.current_epoch()
    selector.release(runtime)
    assert_equal(runtime.current_epoch()[0], after[0])


def test_cycle_error_restores_both_selector_states() raises:
    var runtime = SelectorRuntime()
    var left = new_selector[Int](runtime, None, None)
    var right = new_selector[Int](runtime, None, None)
    var left_ptr = Pointer(to=left)
    var right_ptr = Pointer(to=right)

    def read_right(unit: NoneType, mut ctx: SelectorRuntime) raises {var right_ptr} -> Int:
        var result = right_ptr[].read_computed(ctx)
        return result[0].get()

    def read_left(unit: NoneType, mut ctx: SelectorRuntime) raises {var left_ptr} -> Int:
        var result = left_ptr[].read_computed(ctx)
        return result[0].get()

    left.strong.get().inner[].compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](read_right)
    )
    right.strong.get().inner[].compute = Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](read_left)
    )

    var failed = False
    try:
        var _ = left.read_computed(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_equal(len(runtime.active_selector_ids), 0)
    assert_equal(left.strong.get().inner[].state_label(), "empty")
    assert_equal(right.strong.get().inner[].state_label(), "empty")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
