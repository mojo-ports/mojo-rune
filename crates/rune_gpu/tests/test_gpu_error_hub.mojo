# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/error_hub.rs (tests module)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, assert_raises, TestSuite

from rune_gpu.gpu_error_hub import ErrorHub
from rune_gpu.gpu_types import DeviceLostReason, ErrorFilter


def test_scope_nesting_filters_and_uncaptured_fallback() raises:
    var hub = ErrorHub()
    hub.on_uncaptured_error(1)
    var outer_oom = hub.push_error_scope(ErrorFilter.OutOfMemory)
    var inner_val = hub.push_error_scope(ErrorFilter.Validation)
    hub.report_validation("first validation")
    hub.report_validation("second validation ignored by inner scope")
    hub.report_oom("oom captured by outer")
    hub.report_internal("uncaptured internal")
    var val_err = hub.pop_error_scope(inner_val)
    assert_true(Bool(val_err))
    assert_true("first validation" in val_err.value().display())
    var oom_err = hub.pop_error_scope(outer_oom)
    assert_true(Bool(oom_err))
    assert_true("oom captured by outer" in oom_err.value().display())
    assert_equal(len(hub.take_uncaptured()), 1)
    assert_equal(hub.error_gen(), 4)


def test_destroy_defers_lost_callback_until_poll() raises:
    var hub = ErrorHub()
    hub.set_device_lost_callback(7)
    hub.destroy()
    assert_false(hub.is_lost())
    assert_true(hub.is_destroyed_or_lost())
    assert_equal(len(hub.lost_log), 0)
    assert_true(hub.fire_pending_destroy_on_poll())
    assert_true(hub.is_lost())
    assert_equal(len(hub.lost_log), 1)
    assert_true(hub.lost_log[0].reason == DeviceLostReason.Destroyed)
    assert_equal(hub.lost_log[0].token, 7)
    assert_false(hub.fire_pending_destroy_on_poll())
    assert_equal(len(hub.lost_log), 1)
    hub.set_device_lost_callback(8)
    assert_equal(len(hub.lost_log), 2)
    assert_true(hub.lost_log[1].reason == DeviceLostReason.Destroyed)


def test_scopes_are_isolated_per_thread() raises:
    var hub = ErrorHub()
    var main_scope = hub.push_error_scope(ErrorFilter.Validation)
    hub.on_uncaptured_error(1)
    hub.current_thread = 1  # the worker thread
    hub.report_validation("from worker thread")
    hub.current_thread = 0
    assert_false(Bool(hub.pop_error_scope(main_scope)))
    assert_equal(len(hub.take_uncaptured()), 1)


def test_out_of_order_scope_pop_panics() raises:
    var hub = ErrorHub()
    var outer = hub.push_error_scope(ErrorFilter.Validation)
    _ = hub.push_error_scope(ErrorFilter.OutOfMemory)
    with assert_raises(contains="strict LIFO order"):
        _ = hub.pop_error_scope(outer)


def test_out_of_order_scope_drop_panics() raises:
    var hub = ErrorHub()
    var outer = hub.push_error_scope(ErrorFilter.Validation)
    _ = hub.push_error_scope(ErrorFilter.OutOfMemory)
    with assert_raises(contains="strict LIFO order"):
        _ = hub.pop_scope_id(outer, True)


def test_out_of_order_pop_unwind_cleans_up_both_scopes_without_zombie_leak() raises:
    var hub = ErrorHub()
    hub.on_uncaptured_error(1)
    var outer = hub.push_error_scope(ErrorFilter.Validation)
    var inner = hub.push_error_scope(ErrorFilter.OutOfMemory)
    var panicked = False
    try:
        _ = hub.pop_error_scope(outer)
    except:
        panicked = True
        var ids = List[UInt64]()
        ids.append(outer)
        ids.append(inner)
        hub.unwind_scopes(ids)
    assert_true(panicked)
    assert_equal(len(hub.scopes), 0)
    assert_false(Bool(hub.pop_latest_for_current_thread()))
    hub.report_validation("validation after unwind")
    hub.report_oom("oom after unwind")
    assert_equal(len(hub.take_uncaptured()), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
