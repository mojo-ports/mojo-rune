# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked/deps.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, TestSuite
from rune_core.tracked.deps import (
    DepStore,
    DepsCheck,
    InlineHold,
    RecordedDep,
    all_deps_hold,
    check_deps_inline,
    dedup_deps,
)


def test_dedup_preserves_first_read_order_and_latest_revision() raises:
    var deps = List[RecordedDep]()
    deps.append(RecordedDep(9, 2))
    deps.append(RecordedDep(4, 7))
    deps.append(RecordedDep(9, 5))
    deps.append(RecordedDep(4, 3))
    deps.append(RecordedDep(12, 1))

    dedup_deps(deps)

    assert_equal(len(deps), 3)
    assert_equal(deps[0].id(), 9)
    assert_equal(deps[0].rev(), 5)
    assert_equal(deps[1].id(), 4)
    assert_equal(deps[1].rev(), 7)
    assert_equal(deps[2].id(), 12)
    assert_equal(deps[2].rev(), 1)


def test_holds_observes_revision_clear_and_release() raises:
    var store = DepStore()
    store.register(4, 7)
    var dep = RecordedDep(4, 7)
    assert_true(dep.holds(store))

    store.set_revision(4, 8)
    assert_true(not dep.holds(store))
    store.clear(4)
    assert_true(not dep.holds(store))

    store.register(4, 7)
    assert_true(dep.holds(store))
    store.release(4)
    assert_true(not dep.holds(store))


def test_inline_check_stamps_clean_nodes_and_short_circuits() raises:
    var store = DepStore()
    store.register(9, 2)
    store.register(4, 7)
    var deps = List[RecordedDep]()
    deps.append(RecordedDep(9, 2))
    deps.append(RecordedDep(4, 7))
    var epoch = (UInt64(3), UInt64(11))

    match check_deps_inline(deps, store, epoch):
        case DepsCheck.Hold():
            pass
        case _:
            assert_true(False)
    assert_true(deps[0].is_verified_at(store, epoch))
    assert_true(deps[1].is_verified_at(store, epoch))
    assert_true(all_deps_hold(deps, store))

    store.set_revision(9, 3)
    match check_deps_inline(deps, store, epoch):
        case DepsCheck.Missed(id, rev):
            assert_equal(id, 9)
            assert_equal(rev, 2)
        case _:
            assert_true(False)


def test_inline_check_recurses_through_computed_dependencies() raises:
    var store = DepStore()
    store.register(1, 4)
    store.register(2, 9)
    var inputs = List[Tuple[UInt64, UInt64]]()
    inputs.append((UInt64(1), UInt64(4)))
    store.set_dependencies(2, inputs)

    var deps = List[RecordedDep]()
    deps.append(RecordedDep(2, 9))
    var epoch = (UInt64(3), UInt64(5))
    match check_deps_inline(deps, store, epoch):
        case DepsCheck.Hold():
            pass
        case _:
            assert_true(False)
    assert_true(store.is_verified_at(1, epoch))
    assert_true(store.is_verified_at(2, epoch))

    store.set_revision(1, 5)
    match check_deps_inline(deps, store, (UInt64(4), UInt64(5))):
        case DepsCheck.NeedsPull():
            pass
        case _:
            assert_true(False)


def test_inline_check_reports_needs_pull() raises:
    var store = DepStore()
    store.register(22, 1)
    store.mark_needs_pull(22)
    var deps = List[RecordedDep]()
    deps.append(RecordedDep(22, 1))

    match check_deps_inline(deps, store, (UInt64(1), UInt64(1))):
        case DepsCheck.NeedsPull():
            pass
        case _:
            assert_true(False)


def test_selector_owner_can_stamp_a_pull_validated_node() raises:
    var store = DepStore()
    store.register(51, 4)
    var epoch = (UInt64(8), UInt64(13))
    store.mark_verified_at(51, epoch)
    var dep = RecordedDep(51, 4)
    assert_true(dep.is_verified_at(store, epoch))
    assert_true(not dep.is_verified_at(store, (UInt64(8), UInt64(14))))


def test_inline_check_depth_limit_falls_back_to_pull() raises:
    var store = DepStore()
    store.register(1, 1)
    var dep = RecordedDep(1, 1)
    match dep.try_holds_inline(store, (UInt64(1), UInt64(1)), 0):
        case InlineHold.NeedsPull:
            pass
        case _:
            assert_true(False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
