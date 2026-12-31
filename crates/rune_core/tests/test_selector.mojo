# Ported from Rune (https://github.com/anomalyco/rune), selector_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List, Optional
from std.memory import ArcPointer
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.mod import Selector
from rune_core.tracked.mod import Tracked
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Raises


@fieldwise_init
struct Opaque(Copyable):
    var value: UInt32


def opaque_mod_equal(a: Opaque, b: Opaque) -> Bool:
    return a.value % 2 == b.value % 2


def sum_at(
    mut runtime: SelectorRuntime,
    nodes_ptr: Pointer[List[ArcPointer[Selector[Int]]], _],
    left_idx: Int,
    right_idx: Int,
) -> Selector[Int]:
    def compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var nodes_ptr, var left_idx, var right_idx} -> Int:
        var left_ptr = nodes_ptr[][left_idx]
        var right_ptr = nodes_ptr[][right_idx]
        var a = left_ptr[].read(ctx)
        var b = right_ptr[].read(ctx)
        return a.get() + b.get()

    return Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )


def test_computed_selector_early_cutoff_and_dynamic_edge_refresh_on_equal_branch() raises:
    var runtime = SelectorRuntime()
    var flag = Tracked[Bool](True, runtime.tracked)
    var left_value = Tracked[Int](10, runtime.tracked)
    var right_value = Tracked[Int](10, runtime.tracked)
    var flag_ptr = Pointer(to=flag)
    var left_ptr = Pointer(to=left_value)
    var right_ptr = Pointer(to=right_value)

    def branch_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var flag_ptr, var left_ptr, var right_ptr} -> Int:
        if flag_ptr[].get(ctx.tracked):
            return left_ptr[].get(ctx.tracked)
        return right_ptr[].get(ctx.tracked)

    var branch = Selector[Int].computed_named(
        runtime,
        "branch",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](branch_compute),
    )
    var branch_ptr = Pointer(to=branch)
    def downstream_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var branch_ptr} -> Int:
        var value = branch_ptr[].read(ctx)
        return value.get() * 10

    var downstream = Selector[Int].computed_named(
        runtime,
        "downstream",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](downstream_compute),
    )
    var first = downstream.read(runtime)
    assert_equal(first.get(), 100)
    assert_equal(branch.revision(), 1)
    assert_equal(branch.evaluations(), 1)
    assert_equal(branch.dep_count(), 2)
    assert_equal(downstream.revision(), 1)
    assert_equal(downstream.evaluations(), 1)

    assert_true(flag.set(False, runtime.tracked))
    var second = downstream.read(runtime)
    assert_true(first.ptr_eq(second))
    assert_equal(branch.evaluations(), 2)
    assert_equal(branch.cutoffs(), 1)
    assert_equal(branch.revision(), 1)
    assert_equal(branch.dep_count(), 2)
    assert_equal(downstream.evaluations(), 1)
    assert_equal(downstream.revision(), 1)

    assert_true(left_value.set(999, runtime.tracked))
    assert_false(branch.is_dirty(runtime))
    assert_equal(downstream.read(runtime).get(), 100)
    assert_equal(branch.evaluations(), 2)

    assert_true(right_value.set(25, runtime.tracked))
    assert_true(branch.is_dirty(runtime))
    assert_equal(downstream.read(runtime).get(), 250)
    assert_equal(branch.evaluations(), 3)
    assert_equal(branch.revision(), 2)
    assert_equal(downstream.evaluations(), 2)
    assert_equal(downstream.revision(), 2)


def test_first_read_order_preserves_short_circuit_guard_even_when_guarded_id_is_lower() raises:
    var runtime = SelectorRuntime()
    var index = Tracked[Int](0, runtime.tracked)
    var index_ptr = Pointer(to=index)

    def item_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var index_ptr} -> Int:
        var i = index_ptr[].get(ctx.tracked)
        if i != 0:
            raise Error("guard failed to short circuit")
        return 100

    var item = Selector[Int].computed_named(
        runtime,
        "item",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](item_compute),
    )
    var item_ptr = Pointer(to=item)

    def valid_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var index_ptr} -> Bool:
        return index_ptr[].get(ctx.tracked) == 0

    var valid = Selector[Bool].computed_named(
        runtime,
        "valid",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](valid_compute),
    )
    assert_true(item.id() < valid.id())
    var valid_ptr = Pointer(to=valid)

    def safe_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var valid_ptr, var item_ptr} -> Int:
        if valid_ptr[].read(ctx).get():
            return item_ptr[].read(ctx).get()
        return -1

    var safe = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](safe_compute)
    )
    assert_equal(safe.read(runtime).get(), 100)
    assert_equal(valid.evaluations(), 1)
    assert_true(index.set(1, runtime.tracked))
    assert_equal(safe.read(runtime).get(), -1)
    assert_equal(valid.evaluations(), 2)
    assert_equal(item.evaluations(), 1)
    assert_true(index.set(0, runtime.tracked))
    assert_equal(safe.read(runtime).get(), 100)
    assert_equal(valid.evaluations(), 3)
    assert_equal(item.evaluations(), 2)


def test_deep_layered_diamond_validates_in_linear_not_exponential_work() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](2, runtime.tracked)
    var source_ptr = Pointer(to=source)
    def root_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked) // 2

    var root = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](root_compute)
    )
    var nodes = List[ArcPointer[Selector[Int]]]()
    nodes.reserve(60)
    nodes.append(ArcPointer[Selector[Int]](root.clone()))
    var nodes_ptr = Pointer(to=nodes)
    var left_idx = Int(0)
    var right_idx = Int(0)
    for _ in range(24):
        var next_left = sum_at(runtime, nodes_ptr, left_idx, right_idx)
        var next_right = sum_at(runtime, nodes_ptr, left_idx, right_idx)
        var next_left_idx = len(nodes)
        var next_right_idx = next_left_idx + 1
        nodes.append(ArcPointer[Selector[Int]](next_left.clone()))
        nodes.append(ArcPointer[Selector[Int]](next_right.clone()))
        left_idx = next_left_idx
        right_idx = next_right_idx
    var leaf = sum_at(runtime, nodes_ptr, left_idx, right_idx)
    var v0 = leaf.read(runtime)
    var base = List[UInt64]()
    for i in range(len(nodes)):
        var node_ptr = nodes[i]
        base.append(node_ptr[].validations())
    assert_true(source.set(3, runtime.tracked))
    var unchanged = leaf.read(runtime)
    assert_equal(unchanged.get(), v0.get())
    assert_equal(root.evaluations(), 2)
    assert_equal(root.cutoffs(), 1)
    for i in range(len(nodes)):
        var node_ptr = nodes[i]
        assert_true(node_ptr[].validations() - base[i] <= 1)

    var base2 = List[UInt64]()
    for i in range(len(nodes)):
        var node_ptr = nodes[i]
        base2.append(node_ptr[].validations())
    assert_true(source.set(4, runtime.tracked))
    var changed = leaf.read(runtime)
    assert_true(changed.get() != v0.get())
    assert_equal(root.evaluations(), 3)
    for i in range(1, len(nodes)):
        var node_ptr = nodes[i]
        assert_equal(node_ptr[].evaluations(), 2)
        assert_true(node_ptr[].validations() - base2[i] <= 1)


def test_explicit_invalidation_revalidate_clear_and_weak_invalidator_lifecycle() raises:
    var runtime = SelectorRuntime()
    var external = Tracked[Int](5, runtime.tracked)
    var external_ptr = Pointer(to=external)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var external_ptr} -> Int:
        return external_ptr[].get(ctx.tracked)

    var selector = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )
    var invalidator = selector.invalidator()
    assert_true(invalidator.is_alive(runtime))
    assert_equal(invalidator.id(), selector.id())
    var first = selector.read(runtime)
    assert_equal(first.get(), 5)
    assert_true(invalidator.invalidate(runtime))
    assert_true(selector.is_dirty(runtime))
    assert_false(selector.revalidate(runtime))
    assert_equal(selector.evaluations(), 2)
    assert_equal(selector.revision(), 1)
    assert_equal(selector.cutoffs(), 1)

    assert_true(external.set(9, runtime.tracked))
    selector.invalidate(runtime)
    assert_true(selector.revalidate(runtime))
    assert_equal(selector.read(runtime).get(), 9)
    assert_equal(selector.revision(), 2)
    selector.clear(runtime)
    assert_false(selector.peek())
    assert_equal(selector.revision(), 3)
    assert_true(selector.is_dirty(runtime))
    selector.release(runtime)
    assert_false(invalidator.is_alive(runtime))
    assert_false(invalidator.invalidate(runtime))


def test_dynamic_cycle_raises_and_recovers() raises:
    var runtime = SelectorRuntime()
    var cycle_on = Tracked[Bool](False, runtime.tracked)
    var cycle_ptr = Pointer(to=cycle_on)
    var self_slot = Optional[Selector[Int]]()
    var self_slot_ptr = Pointer(to=self_slot)
    def compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var cycle_ptr, var self_slot_ptr} -> Int:
        if cycle_ptr[].get(ctx.tracked):
            return self_slot_ptr[].value().read(ctx).get() + 1
        return 1

    var selector = Selector[Int].computed_named(
        runtime,
        "cycle",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
    )
    self_slot = Optional[Selector[Int]](selector.clone())
    assert_true(Bool(self_slot))
    assert_equal(selector.read(runtime).get(), 1)
    assert_true(cycle_on.set(True, runtime.tracked))
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_equal(selector.peek().value().get(), 1)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_equal(len(runtime.active_selector_ids), 0)
    assert_true(cycle_on.set(False, runtime.tracked))
    assert_equal(selector.read(runtime).get(), 1)
    self_slot = None
    assert_false(Bool(self_slot))


def test_compute_or_equality_error_preserves_dirty_flag_and_previous_entry() raises:
    var runtime = SelectorRuntime()
    var mode = Tracked[Int](0, runtime.tracked)
    var mode_ptr = Pointer(to=mode)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var mode_ptr} -> Int:
        if mode_ptr[].get(ctx.tracked) == 1:
            raise Error("compute boom")
        return 1

    var selector = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )
    var first = selector.read(runtime)
    assert_true(mode.set(1, runtime.tracked))
    selector.invalidate(runtime)
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_true(selector.is_dirty(runtime))
    assert_true(first.ptr_eq(selector.peek().value()))
    assert_equal(selector.revision(), 1)


def test_replaced_and_discarded_outputs_leave_previous_arc_available_after_eq_error() raises:
    var runtime = SelectorRuntime()
    var mode = Tracked[Int](0, runtime.tracked)
    var mode_ptr = Pointer(to=mode)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var mode_ptr} -> Int:
        return 7 if mode_ptr[].get(ctx.tracked) == 0 else 8

    def compare(a: Int, b: Int) raises -> Bool:
        if b == 8:
            raise Error("eq boom")
        return a == b

    var selector = Selector[Int].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
        DynFn2Raises[Int, Int, Bool](compare),
    )
    var first = selector.read(runtime)
    assert_true(mode.set(1, runtime.tracked))
    selector.invalidate(runtime)
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_true(first.ptr_eq(selector.peek().value()))
    assert_equal(selector.peek().value().get(), 7)


def test_eq_comparison_pauses_tracked_reads_and_custom_eq_works() raises:
    var runtime = SelectorRuntime()
    var side = Tracked[Int](1, runtime.tracked)
    var trigger = Tracked[Int](0, runtime.tracked)
    var side_ptr = Pointer(to=side)
    var trigger_ptr = Pointer(to=trigger)
    var tracked_ptr = Pointer(to=runtime.tracked)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var trigger_ptr} -> Int:
        var _ = trigger_ptr[].get(ctx.tracked)
        return 1

    def compare(a: Int, b: Int) raises {var side_ptr, var tracked_ptr} -> Bool:
        var _ = side_ptr[].get(tracked_ptr[])
        return a == b

    var selector = Selector[Int].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
        DynFn2Raises[Int, Int, Bool](compare),
    )
    var _ = selector.read(runtime)
    assert_true(trigger.set(1, runtime.tracked))
    var _ = selector.read(runtime)
    assert_equal(selector.dep_count(), 1)
    assert_true(side.set(99, runtime.tracked))
    assert_false(selector.is_dirty(runtime))

    var raw = Tracked[Float32](1.0, runtime.tracked)
    var raw_ptr = Pointer(to=raw)
    def float_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var raw_ptr} -> Float32:
        return raw_ptr[].get(ctx.tracked)

    def float_compare(a: Float32, b: Float32) -> Bool:
        return abs(a - b) < 0.5

    var custom = Selector[Float32].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Float32](float_compute),
        DynFn2Raises[Float32, Float32, Bool](float_compare),
    )
    var _ = custom.read(runtime)
    assert_true(raw.set(1.2, runtime.tracked))
    assert_false(custom.revalidate(runtime))
    assert_equal(custom.revision(), 1)
    assert_true(raw.set(2.0, runtime.tracked))
    assert_true(custom.revalidate(runtime))
    assert_equal(custom.revision(), 2)


def test_adhoc_selector_reading_computed_detects_cycle_and_recovers() raises:
    var runtime = SelectorRuntime()
    var flag = Tracked[Bool](False, runtime.tracked)
    var flag_ptr = Pointer(to=flag)
    var adhoc = Selector[Int].new(runtime)
    var adhoc_ptr = Pointer(to=adhoc)
    var selector = Selector[Int].new(runtime)
    var selector_ptr = Pointer(to=selector)
    def compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var flag_ptr, var adhoc_ptr, var selector_ptr} -> Int:
        if flag_ptr[].get(ctx.tracked):
            def ad_hoc_compute(
                u: NoneType, mut inner_ctx: SelectorRuntime
            ) raises {var selector_ptr} -> Int:
                return selector_ptr[].read(inner_ctx).get()
            return adhoc_ptr[].get(
                ctx,
                DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](ad_hoc_compute),
            ).get() + 1
        return 10
    selector.handle.strong.get().inner[].compute = Optional[
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]
    ](DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute))
    var _ = selector.read(runtime)
    assert_true(flag.set(True, runtime.tracked))
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_true(flag.set(False, runtime.tracked))
    assert_equal(selector.read(runtime).get(), 10)


def test_explicit_runtime_cold_construction_clone_and_inspection() raises:
    var runtime = SelectorRuntime()
    var selector = Selector[Int].new(runtime)
    var clone = selector.clone()
    assert_true(selector.ptr_eq(clone))
    assert_equal(selector.revision(), 0)
    assert_equal(selector.evaluations(), 0)
    assert_equal(selector.validations(), 0)
    assert_equal(selector.cutoffs(), 0)
    assert_equal(selector.dep_count(), 0)
    assert_false(selector.peek())
    assert_true(selector.is_dirty(runtime))
    selector.invalidate(runtime)
    selector.clear(runtime)

    def constant(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 42

    assert_equal(selector.get(runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](constant)).get(), 42)
    assert_equal(clone.get(runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](constant)).get(), 42)


def test_non_equatable_modes_and_call_site_captures() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[UInt32](1, runtime.tracked)
    var source_ptr = Pointer(to=source)
    def compute_opaque(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Opaque:
        return Opaque(source_ptr[].get(ctx.tracked) * 10)

    var owned = Selector[Opaque].computed_always(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Opaque](compute_opaque)
    )
    var first = owned.read(runtime)
    assert_equal(first.get().value, 10)
    assert_equal(owned.revision(), 1)
    var same = owned.read(runtime)
    assert_true(first.ptr_eq(same))
    owned.invalidate(runtime)
    var second = owned.read(runtime)
    assert_equal(second.get().value, 10)
    assert_false(first.ptr_eq(second))
    assert_equal(owned.revision(), 2)

    var bias = UInt32(5)
    var bias_ptr = Pointer(to=bias)
    var adhoc = Selector[Opaque].new(runtime)
    def ad_hoc_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr, var bias_ptr} -> Opaque:
        return Opaque(source_ptr[].get(ctx.tracked) + bias_ptr[])

    var result = adhoc.get_or_compute(
        runtime, bias, DynFn1Mut1Raises[NoneType, SelectorRuntime, Opaque](ad_hoc_compute)
    )
    assert_equal(result.get().value, 6)
    bias_ptr[] = 6
    var changed_key = adhoc.get_or_compute(
        runtime, bias_ptr[], DynFn1Mut1Raises[NoneType, SelectorRuntime, Opaque](ad_hoc_compute)
    )
    assert_equal(changed_key.get().value, 7)

    var by_mod = Selector[Opaque].new(runtime)
    def just_source(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Opaque:
        return Opaque(source_ptr[].get(ctx.tracked))
    var mod1 = by_mod.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Opaque](just_source),
        DynFn2Raises[Opaque, Opaque, Bool](opaque_mod_equal),
    )
    assert_true(source.set(3, runtime.tracked))
    var mod2 = by_mod.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Opaque](just_source),
        DynFn2Raises[Opaque, Opaque, Bool](opaque_mod_equal),
    )
    assert_true(mod1.ptr_eq(mod2))
    assert_equal(by_mod.cutoffs(), 1)


def test_adhoc_key_switch_equal_value_invalidates_old_observer() raises:
    var runtime = SelectorRuntime()
    var left = Tracked[UInt32](2, runtime.tracked)
    var other = Tracked[UInt32](4, runtime.tracked)
    var left_ptr = Pointer(to=left)
    var other_ptr = Pointer(to=other)
    var cache = Selector[Bool].new(runtime)
    def even_other(unit: NoneType, mut ctx: SelectorRuntime) raises {var other_ptr} -> Bool:
        return other_ptr[].get(ctx.tracked) % 2 == 0

    var cache_ptr = Pointer(to=cache)
    def outer_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var cache_ptr, var left_ptr} -> Bool:
        def even_left(u: NoneType, mut inner_ctx: SelectorRuntime) raises {var left_ptr} -> Bool:
            return left_ptr[].get(inner_ctx.tracked) % 2 == 0
        return cache_ptr[].get_or_compute_eq(
            ctx,
            "k1",
            DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](even_left),
        ).get()

    var outer_source = Selector[Bool].computed(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](outer_compute),
    )
    assert_true(outer_source.read(runtime).get())
    assert_equal(cache.revision(), 1)
    var switched = cache.get_or_compute_eq(
        runtime,
        "k2",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](even_other),
    )
    assert_true(switched.get())
    assert_equal(cache.revision(), 2)
    assert_true(outer_source.is_dirty(runtime))
    assert_true(left.set(3, runtime.tracked))
    assert_true(outer_source.is_dirty(runtime))


def test_pre_revalidated_equal_adhoc_output_cuts_off_outer_observer() raises:
    var runtime = SelectorRuntime()
    var input = Tracked[UInt32](2, runtime.tracked)
    var input_ptr = Pointer(to=input)
    var parity = Selector[Bool].new(runtime)
    var parity_for_outer = parity.clone()
    var outer_ptr = Pointer(to=parity_for_outer)
    def outer_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var outer_ptr, var input_ptr} -> Bool:
        def even(unit: NoneType, mut inner_ctx: SelectorRuntime) raises {var input_ptr} -> Bool:
            return input_ptr[].get(inner_ctx.tracked) % 2 == 0
        return outer_ptr[].get_eq(
            ctx, DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](even)
        ).get()
    var outer = Selector[Bool].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](outer_compute)
    )
    assert_true(outer.read(runtime).get())
    assert_true(input.set(4, runtime.tracked))
    def even_again(unit: NoneType, mut ctx: SelectorRuntime) raises {var input_ptr} -> Bool:
        return input_ptr[].get(ctx.tracked) % 2 == 0
    var same = parity.get_eq(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Bool](even_again)
    )
    assert_true(same.get())
    assert_true(parity.ptr_eq(parity_for_outer))
    assert_false(outer.is_dirty(runtime))
    assert_equal(outer.evaluations(), 1)
    assert_true(input.set(6, runtime.tracked))
    assert_true(outer.is_dirty(runtime))


def test_computed_eq_error_restores_state_and_keeps_previous_value() raises:
    var runtime = SelectorRuntime()
    var fail_compare = Tracked[Bool](False, runtime.tracked)
    var fail_ptr = Pointer(to=fail_compare)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 7
    var tracked_ptr = Pointer(to=runtime.tracked)
    def compare(a: Int, b: Int) raises {var fail_ptr, var tracked_ptr} -> Bool:
        if fail_ptr[].get(tracked_ptr[]):
            raise Error("eq boom")
        return a == b
    var selector = Selector[Int].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute),
        DynFn2Raises[Int, Int, Bool](compare),
    )
    var first = selector.read(runtime)
    selector.invalidate(runtime)
    assert_true(fail_compare.set(True, runtime.tracked))
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_true(selector.is_dirty(runtime))
    assert_true(first.ptr_eq(selector.peek().value()))
    assert_equal(selector.peek().value().get(), 7)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_true(fail_compare.set(False, runtime.tracked))
    assert_equal(selector.read(runtime).get(), 7)


def test_dead_tracked_token_never_stamps_verified_epoch() raises:
    var runtime = SelectorRuntime()
    var cell = Tracked[UInt32](1, runtime.tracked)
    var token = cell.token()
    cell^.release(runtime.tracked)
    var count = Int(0)
    var count_ptr = Pointer(to=count)
    def compute(unit: NoneType, mut ctx: SelectorRuntime) {var token, var count_ptr} -> Int:
        token.record(ctx.tracked)
        count_ptr[] += 1
        return count_ptr[]
    var child = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute)
    )
    assert_equal(child.read(runtime).get(), 1)
    assert_equal(child.read(runtime).get(), 2)
    assert_equal(child.evaluations(), 2)


def test_mode_mismatch_raises_cleanly() raises:
    var runtime = SelectorRuntime()
    var adhoc = Selector[UInt32].new(runtime)
    var failed = False
    try:
        var _ = adhoc.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    failed = False
    try:
        var _ = adhoc.revalidate(runtime)
    except e:
        failed = True
    assert_true(failed)
    def one(unit: NoneType, mut ctx: SelectorRuntime) -> UInt32:
        return 1
    var _ = adhoc.get(runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](one))
    failed = False
    try:
        var _ = adhoc.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    var owned = Selector[UInt32].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](one)
    )
    failed = False
    try:
        var _ = owned.get(runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, UInt32](one))
    except e:
        failed = True
    assert_true(failed)


def test_outer_selectors_invalidate_on_inner_adhoc_key_switch_without_tracked_writes() raises:
    var runtime = SelectorRuntime()
    var inner = Selector[Int].new(runtime)
    var inner_for_outer = inner.clone()
    var inner_ptr = Pointer(to=inner_for_outer)
    def ten(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 10
    def ninety_nine(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 99

    def outer_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var inner_ptr} -> Int:
        return inner_ptr[].get_or_compute_eq(
            ctx,
            "k1",
            DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](ten),
        ).get() + 1

    var outer = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](outer_compute)
    )
    assert_equal(outer.read(runtime).get(), 11)
    var inner_for_observer = inner.clone()
    var observer_ptr = Pointer(to=inner_for_observer)
    def observer_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var observer_ptr} -> Int:
        return observer_ptr[].get_or_compute_eq(
            ctx,
            "k1",
            DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](ten),
        ).get() + 2
    var observer = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](observer_compute)
    )
    assert_equal(observer.read(runtime).get(), 12)
    assert_false(outer.is_dirty(runtime))
    assert_false(observer.is_dirty(runtime))
    assert_equal(inner.revision(), 1)

    var switched = inner.get_or_compute_eq(
        runtime,
        "k2",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](ten),
    )
    assert_equal(switched.get(), 10)
    assert_equal(inner.revision(), 2)
    assert_true(outer.is_dirty(runtime))
    assert_true(observer.is_dirty(runtime))
    assert_equal(outer.read(runtime).get(), 11)
    assert_equal(observer.read(runtime).get(), 12)
    assert_equal(outer.evaluations(), 2)
    assert_equal(observer.evaluations(), 2)
    assert_true(inner.ptr_eq(inner_for_outer))
    assert_true(inner.ptr_eq(inner_for_observer))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
