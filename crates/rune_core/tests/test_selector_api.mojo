"""Focused coverage for the public explicit-runtime Selector API (Step 57.23)."""

from std.collections import Optional
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.mod import Selector
from rune_core.tracked.mod import Tracked
from rune_port_rt.arc import Arc
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Raises


@fieldwise_init
struct OpaqueValue(Copyable):
    var value: Int


def opaque_equal(a: OpaqueValue, b: OpaqueValue) -> Bool:
    return a.value == b.value


def test_computed_clone_read_revalidate_and_clear() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](4, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var selector = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )
    var clone = selector.clone()
    assert_true(selector.ptr_eq(clone))
    assert_equal(selector.read(runtime).get(), 4)
    assert_false(selector.revalidate(runtime))
    assert_equal(selector.evaluations(), 1)

    source.touch(runtime.tracked)
    assert_false(selector.revalidate(runtime))
    assert_equal(selector.cutoffs(), 1)
    assert_equal(selector.revision(), 1)

    selector.clear(runtime)
    assert_equal(selector.revision(), 2)
    assert_true(selector.is_dirty(runtime))


def test_computed_always_advances_after_equal_recompute() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](6, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var selector = Selector[Int].computed_always(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )
    assert_equal(selector.read(runtime).get(), 6)
    selector.invalidate(runtime)
    assert_equal(selector.read(runtime).get(), 6)
    assert_equal(selector.evaluations(), 2)
    assert_equal(selector.revision(), 2)
    assert_equal(selector.cutoffs(), 0)


def test_ad_hoc_keys_hash_cache_and_equal_cutoff() raises:
    var runtime = SelectorRuntime()
    var selector = Selector[Int].new(runtime)
    var calls = Int(0)
    var calls_ptr = Pointer(to=calls)

    def compute(unit: NoneType, mut ctx: SelectorRuntime) {var calls_ptr} -> Int:
        calls_ptr[] += 1
        return 9

    var first = selector.get_or_compute_eq(
        runtime,
        "same-key",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
    )
    var second = selector.get_or_compute_eq(
        runtime,
        "same-key",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
    )
    assert_equal(first.get(), 9)
    assert_true(first.ptr_eq(second))
    assert_equal(calls_ptr[], 1)
    assert_equal(selector.revision(), 1)

    var switched = selector.get_or_compute_eq(
        runtime,
        "different-key",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
    )
    assert_equal(switched.get(), 9)
    assert_true(first.ptr_eq(switched))
    assert_equal(calls_ptr[], 2)
    assert_equal(selector.revision(), 2)


def test_custom_comparator_supports_non_equatable_output() raises:
    var runtime = SelectorRuntime()
    var selector = Selector[OpaqueValue].new(runtime)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) -> OpaqueValue:
        return OpaqueValue(3)

    var compare = DynFn2Raises[OpaqueValue, OpaqueValue, Bool](opaque_equal)
    var first = selector.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue](compute),
        compare^,
    )
    selector.invalidate(runtime)
    var second = selector.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue](compute),
        DynFn2Raises[OpaqueValue, OpaqueValue, Bool](opaque_equal),
    )
    assert_equal(first.get().value, 3)
    assert_true(first.ptr_eq(second))
    assert_equal(selector.revision(), 1)
    assert_equal(selector.cutoffs(), 1)


def test_raising_comparator_restores_runtime_frames() raises:
    var runtime = SelectorRuntime()
    def compute(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 8

    def compare_raises(a: Int, b: Int) raises -> Bool:
        raise Error("compare failed")

    var selector = Selector[Int].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
        DynFn2Raises[Int, Int, Bool](compare_raises),
    )
    var _ = selector.read(runtime)
    selector.invalidate(runtime)

    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_equal(len(runtime.active_selector_ids), 0)
    assert_equal(selector.revision(), 1)
    assert_equal(selector.peek().value().get(), 8)
    selector.clear(runtime)
    assert_equal(selector.read(runtime).get(), 8)


def test_named_selector_and_weak_invalidator() raises:
    var runtime = SelectorRuntime()
    def compute(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 12

    var selector = Selector[Int].computed_named(
        runtime,
        "twelve",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
    )
    assert_equal(selector.label().value(), "twelve")
    var _ = selector.read(runtime)
    var invalidator = selector.invalidator()
    assert_equal(invalidator.id(), selector.id())
    assert_true(invalidator.is_alive(runtime))
    assert_true(invalidator.invalidate(runtime))
    assert_true(selector.is_dirty(runtime))
    assert_true(invalidator.is_alive(runtime))
    selector.release(runtime)
    assert_false(invalidator.is_alive(runtime))
    assert_false(invalidator.invalidate(runtime))


def test_revalidate_does_not_record_parent_dependency() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](5, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def child_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var child = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](child_compute)
    )
    var child_ptr = Pointer(to=child)

    def parent_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var child_ptr} -> Int:
        var _ = child_ptr[].revalidate(ctx)
        return 99

    var parent = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](parent_compute)
    )
    assert_equal(parent.read(runtime).get(), 99)
    assert_equal(parent.dep_count(), 0)
    assert_true(source.set(7, runtime.tracked))
    assert_false(parent.revalidate(runtime))
    assert_equal(child.revision(), 1)
    assert_equal(child.read(runtime).get(), 7)
    assert_equal(child.revision(), 2)
    assert_equal(parent.evaluations(), 1)


def test_nested_public_read_pulls_and_cuts_off_equal_child() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](5, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def child_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var child = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](child_compute)
    )
    var child_ptr = Pointer(to=child)
    var parent_calls = Int(0)
    var parent_calls_ptr = Pointer(to=parent_calls)

    def parent_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var child_ptr, var parent_calls_ptr} -> Int:
        parent_calls_ptr[] += 1
        var result = child_ptr[].read(ctx)
        return result.get()

    var parent = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](parent_compute)
    )
    assert_equal(parent.read(runtime).get(), 5)
    assert_equal(parent.dep_count(), 1)
    assert_equal(parent.evaluations(), 1)

    source.touch(runtime.tracked)
    assert_false(parent.revalidate(runtime))
    assert_equal(child.revision(), 1)
    assert_equal(child.cutoffs(), 1)
    assert_equal(parent.evaluations(), 1)

    assert_true(source.set(7, runtime.tracked))
    assert_true(parent.revalidate(runtime))
    assert_equal(parent.read(runtime).get(), 7)
    assert_equal(child.revision(), 2)
    assert_equal(parent.evaluations(), 2)
    assert_equal(parent_calls_ptr[], 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
