# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/input_scope.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.input_scope import InputScope, PlatformActivation
from rune_time.clock import Instant


def test_input_and_activation_scopes_return_previous_values_for_restore() raises:
    var scope = InputScope()
    assert_false(scope.current())
    assert_false(scope.last_input())
    assert_true(scope.activation() == PlatformActivation.Unknown)

    var first = Instant(100)
    var previous = scope.scope(Optional[Instant](first))
    assert_false(previous)
    assert_equal(scope.current().value().nanos, 100)

    var second = Instant(200)
    previous = scope.scope(Optional[Instant](second))
    assert_equal(previous.value().nanos, 100)
    assert_equal(scope.current().value().nanos, 200)
    _ = scope.scope(previous)
    assert_equal(scope.current().value().nanos, 100)

    var old_activation = scope.scope_activation(PlatformActivation.Activating)
    assert_true(old_activation == PlatformActivation.Unknown)
    old_activation = scope.scope_activation(PlatformActivation.Ordinary)
    assert_true(old_activation == PlatformActivation.Activating)
    _ = scope.scope_activation(old_activation)
    assert_true(scope.activation() == PlatformActivation.Activating)


def test_arrived_now_records_last_time_and_returns_previous_scope() raises:
    var scope = InputScope()
    scope.record_last(Instant(10))
    _ = scope.scope(Optional[Instant](Instant(20)))

    var previous = scope.arrived_now()
    assert_true(previous)
    assert_equal(previous.value().nanos, 20)
    assert_true(scope.current())
    assert_true(scope.last_input())
    assert_equal(scope.current().value().nanos, scope.last_input().value().nanos)
    assert_true(scope.current().value().nanos > 20)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
