# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/cull_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream `cleared_run_interval_algebra` (cull_tests.rs), the pure-helper part of 60.12.

The other five cull tests need the `CulledColumnCache` struct and the `LayoutStore` cull methods, so they
are not ported here."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.store.cull import Run, keep_two_largest, runs_contain, insert_cleared_run, remove_cleared_index, first_overflow_row_y


def _pair(a_lo: UInt32, a_hi: UInt32, b_lo: UInt32, b_hi: UInt32) -> List[Run]:
    var out = List[Run]()
    out.append(Run(a_lo, a_hi))
    out.append(Run(b_lo, b_hi))
    return out^


def _assert_runs(runs: List[Run], a_lo: UInt32, a_hi: UInt32, b_lo: UInt32, b_hi: UInt32) raises:
    assert_equal(runs[0].lo, a_lo)
    assert_equal(runs[0].hi, a_hi)
    assert_equal(runs[1].lo, b_lo)
    assert_equal(runs[1].hi, b_hi)


def test_cleared_run_interval_algebra() raises:
    var runs = _pair(0, 0, 0, 0)
    assert_true(runs_contain(runs, 5, 5))
    assert_false(runs_contain(runs, 0, 1))

    insert_cleared_run(runs, 1, 50)
    _assert_runs(runs, 1, 50, 0, 0)
    insert_cleared_run(runs, 60, 100)
    _assert_runs(runs, 1, 50, 60, 100)
    assert_true(runs_contain(runs, 10, 40))
    assert_true(runs_contain(runs, 60, 100))
    assert_false(runs_contain(runs, 49, 61))

    # Adjacent and overlapping inserts merge into one interval.
    insert_cleared_run(runs, 50, 60)
    _assert_runs(runs, 1, 100, 0, 0)
    insert_cleared_run(runs, 95, 120)
    _assert_runs(runs, 1, 120, 0, 0)

    # Removing an interior index splits; a second split retains the two largest runs.
    remove_cleared_index(runs, 50)
    _assert_runs(runs, 1, 50, 51, 120)
    remove_cleared_index(runs, 10)
    _assert_runs(runs, 11, 50, 51, 120)
    remove_cleared_index(runs, 11)
    _assert_runs(runs, 12, 50, 51, 120)
    remove_cleared_index(runs, 119)
    _assert_runs(runs, 12, 50, 51, 119)

    # Inserting a third disjoint interval drops the smallest.
    insert_cleared_run(runs, 200, 210)
    _assert_runs(runs, 12, 50, 51, 119)
    insert_cleared_run(runs, 200, 400)
    _assert_runs(runs, 51, 119, 200, 400)

    var items = List[Run]()
    items.append(Run(0, 0))
    items.append(Run(0, 0))
    items.append(Run(0, 0))
    var kept = keep_two_largest(items, 0)
    _assert_runs(kept, 0, 0, 0, 0)

    # `first_overflow_row_y` crossing `border_top` for both scroll and non-scroll containers.
    # Rows at y = 0, 10, 20, 30 (ch = 10, border_top = 25): first with (y - 25) + 10 > 0 is y = 20.
    var a = first_overflow_row_y(0.0, 0.0, 0.0, 10.0, 4, 0.0, 30.0, 25.0, 10.0, True)
    assert_true(a.__bool__())
    assert_equal(a.value(), 20.0)
    var b = first_overflow_row_y(0.0, 0.0, 0.0, 10.0, 4, 0.0, 30.0, 25.0, 10.0, False)
    assert_true(b.__bool__())
    assert_equal(b.value(), 0.0)
    var c = first_overflow_row_y(0.0, 0.0, 0.0, 10.0, 2, 0.0, 10.0, 25.0, 10.0, True)
    assert_false(c.__bool__())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
