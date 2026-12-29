# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/memo/snapshot/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream tests for `memo/snapshot`, ported onto the explicit `SnapshotStore`.

Not ported (reason: unwinding): the second upstream test also catches a panic inside the inner
commit (`catch_unwind`) and checks that the outer scope is restored. Mojo 1.3 has no unwinding,
and the scope pop is explicit (`leave`), so only the nested-commit half is checked below.
"""
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_el.memo.snapshot.mod import SnapshotStore, enter, leave, snapshot_bool, snapshot_int


def test_first_seen_and_previous_values_are_stable_for_every_pass_of_one_commit() raises:
    var store = SnapshotStore()
    var seen = False
    var count = 9
    enter(store)
    for _ in range(4):
        assert_false(snapshot_bool(store, "item", seen))
        assert_equal(snapshot_int(store, "item", count), 9)  # types have separate histories
        seen = True
        count = 8
    leave(store)

    enter(store)
    assert_true(snapshot_bool(store, "item", seen))
    assert_equal(snapshot_int(store, "item", count), 8)
    assert_equal(snapshot_int(store, "other", 12), 12)
    leave(store)


def test_nested_commits_restore_the_outer_scope() raises:
    var store = SnapshotStore()
    enter(store)
    assert_equal(snapshot_int(store, "item", 9), 9)
    enter(store)
    assert_equal(snapshot_int(store, "item", 8), 8)
    leave(store)
    assert_equal(snapshot_int(store, "item", 7), 9)
    leave(store)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
