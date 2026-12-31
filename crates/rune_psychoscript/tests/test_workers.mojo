# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/workers/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_psychoscript.workers.budget import Budget, CompletionLimits
from rune_psychoscript.workers.generation import (
    Lifecycle, step_lifecycle, RP_KEEP_ALL, RP_KEEP_ONLY, RP_DROP_ONLY,
    RP_CLEAR_ALL_AND_CLOSE, EV_BEGIN_STAGING, EV_COMMIT, EV_ABORT_STAGING, EV_CLOSE,
    LC_UNBOUND, LC_STARTING, LC_ACTIVE, LC_RELOADING, LC_CLOSED,
)


def test_budget_entry_limit_rejects_then_release_frees_slot() raises:
    var b = Budget(CompletionLimits(2, 1000))
    assert_true(b.try_reserve(0) is None)
    assert_true(b.try_reserve(0) is None)
    var full = b.try_reserve(0)
    assert_true(full is not None)
    assert_true(full.value().is_entries)
    assert_equal(full.value().limit, 2)
    b.release(0)
    assert_true(b.try_reserve(0) is None)


def test_budget_byte_limit_checked_before_entries() raises:
    var b = Budget(CompletionLimits(1, 100))
    assert_true(b.try_reserve(60) is None)
    var over = b.try_reserve(60)
    assert_true(over is not None)
    assert_false(over.value().is_entries)
    assert_equal(over.value().requested, 60)
    assert_equal(over.value().used, 60)
    assert_equal(over.value().limit, 100)
    assert_equal(b.usage().entries, 1)
    assert_equal(b.usage().bytes, 60)
    b.release(60)
    assert_equal(b.usage().entries, 0)
    assert_equal(b.usage().bytes, 0)


def test_budget_zero_entries_rejects_everything() raises:
    var b = Budget(CompletionLimits(0, 100))
    var r = b.try_reserve(0)
    assert_true(r is not None)
    assert_true(r.value().is_entries)
    assert_equal(r.value().limit, 0)


def test_lifecycle_first_stage_commit_accepts_only_live_generation() raises:
    var s = Lifecycle()
    assert_equal(s.state, LC_UNBOUND)
    assert_true(s.accepts(0))
    var p = step_lifecycle(s, EV_BEGIN_STAGING, 5)
    assert_equal(p.kind, RP_KEEP_ONLY)
    assert_equal(s.state, LC_STARTING)
    assert_true(s.accepts(5))
    assert_false(s.accepts(0))
    p = step_lifecycle(s, EV_COMMIT, 5)
    assert_equal(p.kind, RP_KEEP_ONLY)
    assert_equal(s.state, LC_ACTIVE)
    assert_equal(s.current_generation(), 5)
    assert_false(s.accepts(4))


def test_lifecycle_reload_keeps_live_until_abort_or_commit() raises:
    var s = Lifecycle()
    _ = step_lifecycle(s, EV_BEGIN_STAGING, 1)
    _ = step_lifecycle(s, EV_COMMIT, 1)
    var p = step_lifecycle(s, EV_BEGIN_STAGING, 2)
    assert_equal(p.kind, RP_KEEP_ALL)
    assert_equal(s.state, LC_RELOADING)
    assert_true(s.accepts(1))
    assert_true(s.accepts(2))
    p = step_lifecycle(s, EV_ABORT_STAGING, 2)
    assert_equal(p.kind, RP_DROP_ONLY)
    assert_equal(p.generation, 2)
    assert_equal(s.state, LC_ACTIVE)
    assert_true(s.accepts(1))
    assert_false(s.accepts(2))


def test_lifecycle_restaging_different_generation_drops_old_staging() raises:
    var s = Lifecycle()
    _ = step_lifecycle(s, EV_BEGIN_STAGING, 3)
    var p = step_lifecycle(s, EV_BEGIN_STAGING, 4)
    assert_equal(p.kind, RP_DROP_ONLY)
    assert_equal(p.generation, 3)
    assert_equal(s.state, LC_STARTING)
    assert_true(s.accepts(4))
    p = step_lifecycle(s, EV_BEGIN_STAGING, 4)
    assert_equal(p.kind, RP_KEEP_ALL)


def test_lifecycle_abort_of_first_stage_returns_to_unbound() raises:
    var s = Lifecycle()
    _ = step_lifecycle(s, EV_BEGIN_STAGING, 7)
    var p = step_lifecycle(s, EV_ABORT_STAGING, 7)
    assert_equal(p.kind, RP_DROP_ONLY)
    assert_equal(s.state, LC_UNBOUND)
    assert_true(s.accepts(0))


def test_lifecycle_unrelated_abort_keeps_everything() raises:
    var s = Lifecycle()
    _ = step_lifecycle(s, EV_BEGIN_STAGING, 7)
    var p = step_lifecycle(s, EV_ABORT_STAGING, 8)
    assert_equal(p.kind, RP_KEEP_ALL)
    assert_equal(s.state, LC_STARTING)


def test_lifecycle_close_is_terminal() raises:
    var s = Lifecycle()
    _ = step_lifecycle(s, EV_BEGIN_STAGING, 1)
    _ = step_lifecycle(s, EV_COMMIT, 1)
    var p = step_lifecycle(s, EV_CLOSE, 0)
    assert_equal(p.kind, RP_CLEAR_ALL_AND_CLOSE)
    assert_equal(s.state, LC_CLOSED)
    assert_false(s.accepts(1))
    p = step_lifecycle(s, EV_COMMIT, 2)
    assert_equal(p.kind, RP_CLEAR_ALL_AND_CLOSE)
    assert_equal(s.state, LC_CLOSED)
    assert_false(s.accepts(2))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
