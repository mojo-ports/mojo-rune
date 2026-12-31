"""Step 57.24 selector read buffer reuse tests adapted to explicit SelectorRuntime."""

from std.collections import List
from std.memory import ArcPointer
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.selector.inner import PullDep, SelectorRuntime
from rune_core.selector.mod import Selector
from rune_core.tracked.mod import MAX_POOLED_FRAME_CAP, CellKey, Tracked
from rune_port_rt.dyn_fn import DynFn1Mut1Raises
from rune_port_rt.dyn_fn import DynFn2Raises


def selector_buffer_stats[T: Copyable & Deinitable](
    mut selector: Selector[T],
) -> Tuple[
    Pointer[CellKey, MutAnyOrigin], Int, Pointer[PullDep, MutAnyOrigin], Int
]:
    ref inner = selector.handle.strong.get().inner[]
    ref entry = inner.entry.value()
    return (
        Pointer[CellKey, MutAnyOrigin](to=entry.reads.keys[0][0]),
        entry.reads.keys.capacity(),
        Pointer[PullDep, MutAnyOrigin](to=entry.dependencies[0]),
        entry.dependencies.capacity(),
    )


def selector_read_stats[T: Copyable & Deinitable](
    mut selector: Selector[T],
) -> Tuple[Pointer[Tuple[CellKey, UInt64], MutAnyOrigin], Int, Int]:
    ref inner = selector.handle.strong.get().inner[]
    ref entry = inner.entry.value()
    return (
        Pointer[Tuple[CellKey, UInt64], MutAnyOrigin](to=entry.reads.keys[0]),
        entry.reads.keys.capacity(),
        len(entry.reads.keys),
    )


@fieldwise_init
struct FlakyEq(Copyable):
    var value: Int
    var panics: Bool


def test_raising_eq_keeps_previous_reads_and_caps_oversized_buffers() raises:
    var runtime = SelectorRuntime()
    var a = Tracked[Int](1, runtime.tracked)
    var b = Tracked[Int](2, runtime.tracked)
    var c = Tracked[Int](3, runtime.tracked)
    var extra = Tracked[Int](0, runtime.tracked)
    var mode = Tracked[Int](0, runtime.tracked)
    var a_ptr = Pointer(to=a)
    var b_ptr = Pointer(to=b)
    var c_ptr = Pointer(to=c)
    var mode_ptr = Pointer(to=mode)
    var extra_ptr = Pointer(to=extra)
    var runtime_ptr = Pointer(to=runtime)

    def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {
        var a_ptr, var b_ptr, var c_ptr, var mode_ptr
    } -> FlakyEq:
        var current_mode = mode_ptr[].get(ctx.tracked)
        if current_mode == 0 or current_mode == 2:
            return FlakyEq(a_ptr[].get(ctx.tracked), False)
        return FlakyEq(
            a_ptr[].get(ctx.tracked) + b_ptr[].get(ctx.tracked) + c_ptr[].get(ctx.tracked),
            True,
        )

    def compare(a: FlakyEq, b: FlakyEq) raises {
        var extra_ptr, var runtime_ptr
    } -> Bool:
        var _ = extra_ptr[].get(runtime_ptr[].tracked)
        if a.panics or b.panics:
            raise Error("eq boom")
        return a.value == b.value

    var selector = Selector[FlakyEq].computed_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, FlakyEq](compute),
        DynFn2Raises[FlakyEq, FlakyEq, Bool](compare),
    )
    var first = selector.read(runtime)
    assert_equal(first.get().value, 1)
    var before = selector_read_stats(selector)
    assert_equal(before[2], 2)

    assert_true(mode.set(1, runtime.tracked))
    var failed = False
    try:
        var _ = selector.read(runtime)
    except e:
        failed = True
    assert_true(failed)
    assert_equal(runtime.tracked.depth, 0)
    assert_equal(len(runtime.dependency_frames), 0)
    assert_equal(len(runtime.active_selector_ids), 0)
    assert_true(selector.is_dirty(runtime))
    assert_equal(selector.dep_count(), 2)
    assert_equal(selector.peek().value().get().value, 1)
    var after_failure = selector_read_stats(selector)
    assert_true(after_failure[0] == before[0])
    assert_equal(after_failure[1], before[1])
    assert_equal(after_failure[2], before[2])

    assert_true(mode.set(2, runtime.tracked))
    var same = selector.read(runtime)
    assert_true(first.ptr_eq(same))
    assert_equal(selector.cutoffs(), 1)
    assert_true(extra.set(1, runtime.tracked))
    assert_false(selector.is_dirty(runtime))

    var wide_flag = Tracked[Bool](True, runtime.tracked)
    var wide_flag_ptr = Pointer(to=wide_flag)
    var cells = List[Tracked[Int]]()
    for i in range(80):
        cells.append(Tracked[Int](i, runtime.tracked))
    var cells_owner = ArcPointer[List[Tracked[Int]]](cells^)
    def wide_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {
        var wide_flag_ptr, var cells_owner
    } -> Int:
        var count = 2
        if wide_flag_ptr[].get(ctx.tracked):
            count = len(cells_owner[])
        var total = Int(0)
        for i in range(count):
            total += cells_owner[][i].get(ctx.tracked)
        return total

    var wide = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](wide_compute)
    )
    var _ = wide.read(runtime)
    assert_true(selector_read_stats(wide)[1] > MAX_POOLED_FRAME_CAP)
    assert_true(wide_flag.set(False, runtime.tracked))
    var _ = wide.read(runtime)
    var after_narrow = selector_read_stats(wide)
    assert_true(after_narrow[1] <= MAX_POOLED_FRAME_CAP)
    assert_equal(after_narrow[2], 3)


@fieldwise_init
struct MutatingEq(Copyable):
    var value: Int
    var mutate: Bool
    var equal_result: Bool


def test_eq_mutation_marks_selector_dirty_after_either_equality_result() raises:
    for i in range(2):
        var equal_result = i == 0
        var runtime = SelectorRuntime()
        var input = Tracked[Int](1, runtime.tracked)
        var mutate = ArcPointer[Bool](False)
        var input_ptr = Pointer(to=input)
        var runtime_ptr = Pointer(to=runtime)
        def compute(unit: NoneType, mut ctx: SelectorRuntime) raises {
            var input_ptr, var mutate, equal_result
        } -> MutatingEq:
            var should_mutate = mutate[]
            mutate[] = False
            return MutatingEq(input_ptr[].get(ctx.tracked), should_mutate, equal_result)

        def compare(a: MutatingEq, b: MutatingEq) raises {
            var input_ptr, var runtime_ptr
        } -> Bool:
            if b.mutate:
                var _ = input_ptr[].set(99, runtime_ptr[].tracked)
                return b.equal_result
            return a.value == b.value

        var selector = Selector[MutatingEq].computed_with_eq(
            runtime,
            DynFn1Mut1Raises[NoneType, SelectorRuntime, MutatingEq](compute),
            DynFn2Raises[MutatingEq, MutatingEq, Bool](compare),
        )
        var first = selector.read(runtime)
        assert_equal(first.get().value, 1)
        assert_true(input.set(2, runtime.tracked))
        mutate[] = True
        var middle = selector.read(runtime)
        assert_equal(middle.get().value, 1 if equal_result else 2)
        assert_true(selector.is_dirty(runtime))
        var updated = selector.read(runtime)
        assert_equal(updated.get().value, 99)
        assert_false(selector.is_dirty(runtime))


def test_recompute_and_equal_cutoff_reuse_read_and_dependency_buffers() raises:
    var runtime = SelectorRuntime()
    var a = Tracked[Int](1, runtime.tracked)
    var b = Tracked[Int](10, runtime.tracked)
    var c = Tracked[Int](11, runtime.tracked)
    var use_c = Tracked[Bool](False, runtime.tracked)
    var u1 = Tracked[Int](100, runtime.tracked)
    var u2 = Tracked[Int](100, runtime.tracked)

    var a_ptr = Pointer(to=a)
    var b_ptr = Pointer(to=b)
    var c_ptr = Pointer(to=c)
    var flag_ptr = Pointer(to=use_c)
    var u1_ptr = Pointer(to=u1)
    var u2_ptr = Pointer(to=u2)

    def up1_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var u1_ptr} -> Int:
        return u1_ptr[].get(ctx.tracked)

    def up2_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var u2_ptr} -> Int:
        return u2_ptr[].get(ctx.tracked)

    var up1 = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](up1_compute)
    )
    var up2 = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](up2_compute)
    )
    var up1_owner = ArcPointer[Selector[Int]](up1^)
    var up2_owner = ArcPointer[Selector[Int]](up2^)

    def branch_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var a_ptr, var b_ptr, var c_ptr, var flag_ptr, var up1_owner, var up2_owner} -> Int:
        if flag_ptr[].get(ctx.tracked):
            var av = a_ptr[].get(ctx.tracked)
            var cv = c_ptr[].get(ctx.tracked)
            var shared = up2_owner[].read(ctx)
            return av + cv + shared.get()
        var av = a_ptr[].get(ctx.tracked)
        var bv = b_ptr[].get(ctx.tracked)
        var shared = up1_owner[].read(ctx)
        return av + bv + shared.get()

    var branch = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](branch_compute)
    )
    var first = branch.read(runtime)
    assert_equal(first.get(), 111)
    var initial = selector_buffer_stats(branch)
    assert_true(branch.dep_count() >= 3)

    assert_true(a.set(2, runtime.tracked))
    var unequal = branch.read(runtime)
    assert_equal(unequal.get(), 112)
    var after_unequal = selector_buffer_stats(branch)
    assert_true(after_unequal[0] == initial[0])
    assert_true(after_unequal[2] == initial[2])
    assert_equal(branch.revision(), 2)
    assert_equal(branch.cutoffs(), 0)

    assert_true(a.set(3, runtime.tracked))
    assert_true(b.set(9, runtime.tracked))
    var same = branch.read(runtime)
    assert_true(unequal.ptr_eq(same))
    var after_cutoff = selector_buffer_stats(branch)
    assert_true(after_cutoff[0] == initial[0])
    assert_true(after_cutoff[2] == initial[2])
    assert_equal(branch.revision(), 2)
    assert_equal(branch.cutoffs(), 1)

    assert_true(a.set(1, runtime.tracked))
    assert_true(flag_ptr[].set(True, runtime.tracked))
    var switched = branch.read(runtime)
    assert_true(unequal.ptr_eq(switched))
    var after_switch = selector_buffer_stats(branch)
    assert_true(after_switch[0] == initial[0])
    assert_true(after_switch[2] == initial[2])
    assert_equal(branch.cutoffs(), 2)

    assert_true(b.set(999, runtime.tracked))
    var dirty_after_dropped_branch = branch.is_dirty(runtime)
    assert_false(dirty_after_dropped_branch)
    assert_true(c.set(25, runtime.tracked))
    assert_true(branch.is_dirty(runtime))
    assert_equal(branch.read(runtime).get(), 126)
    assert_equal(branch.revision(), 3)
    assert_equal(branch.evaluations(), 5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
