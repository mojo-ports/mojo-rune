# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/rest.rs
# Upstream has no inline tests; these cover the transition table and deadlines of rest.rs.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_host.window.state.rest import (
    Rest,
    RestState,
    RestEvent,
    RestEffect,
    REST_AFTER_NS,
    PRESSED_AFTER_NS,
    SUSTAINED_TRIM_AFTER_NS,
    step,
    step_with_delay,
    after_draw_events,
    quantize_due,
    compute_rest_deadline,
    should_poll_on_idle_rest,
)

comptime T0: Int = 10_000_000_000  # an arbitrary epoch point, 10 s in


def one_effect(eff: Effects[RestEffect]) raises -> RestEffect:
    assert_equal(len(eff), 1)
    return eff.items[0]


def test_drew_from_rested_arms_idle_and_soft_deadlines() raises:
    var s = Rest()
    var eff = step(s, RestEvent.drew(T0, False))
    assert_equal(len(eff), 0)
    assert_true(s.state == RestState.Drawing)
    assert_equal(s.due, T0 + REST_AFTER_NS)
    assert_equal(s.soft_due, T0 + SUSTAINED_TRIM_AFTER_NS)


def test_low_memory_draw_shortens_the_idle_delay() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, True))
    assert_equal(s.due, T0 + PRESSED_AFTER_NS)


def test_drew_keeps_soft_deadline_while_drawing() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var soft = s.soft_due
    _ = step(s, RestEvent.drew(T0 + 5_000_000_000, False))
    assert_equal(s.soft_due, soft)
    assert_equal(s.due, T0 + 5_000_000_000 + REST_AFTER_NS)


def test_woke_before_due_does_nothing() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var eff = step(s, RestEvent.woke(T0 + REST_AFTER_NS - 1))
    assert_equal(len(eff), 0)
    assert_true(s.state == RestState.Drawing)


def test_woke_at_due_gives_back_unused_and_idles() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var eff = step(s, RestEvent.woke(T0 + REST_AFTER_NS))
    assert_true(one_effect(eff) == RestEffect.GiveBackUnused)
    assert_true(s.state == RestState.Idle)


def test_idle_ignores_ambient_draws() raises:
    var s = Rest(RestState.Idle, 0, 0)
    var eff = step(s, RestEvent.ambient_drew(T0, True))
    assert_equal(len(eff), 0)
    assert_true(s.state == RestState.Idle)


def test_ambient_draw_from_rested_arms_the_deadline() raises:
    var s = Rest()
    _ = step(s, RestEvent.ambient_drew(T0, False))
    assert_true(s.state == RestState.Drawing)
    assert_equal(s.due, T0 + REST_AFTER_NS)


def test_ambient_low_memory_tightens_an_active_deadline() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    _ = step(s, RestEvent.ambient_drew(T0 + 1_000_000, True))
    assert_equal(s.due, T0 + 1_000_000 + PRESSED_AFTER_NS)


def test_sustained_trim_fires_at_soft_due_without_idling() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var soft = s.soft_due
    var eff = step(s, RestEvent.check_sustained_trim(soft))
    assert_true(one_effect(eff) == RestEffect.TrimUnused)
    assert_true(s.state == RestState.Drawing)
    assert_equal(s.soft_due, soft + SUSTAINED_TRIM_AFTER_NS)


def test_after_draw_events_emit_trim_when_due() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var at = T0 + SUSTAINED_TRIM_AFTER_NS
    var events = after_draw_events(at, False)
    assert_equal(len(events), 2)
    var first = step(s, events[0])
    assert_equal(len(first), 0)
    var second = step(s, events[1])
    assert_true(one_effect(second) == RestEffect.TrimUnused)


def test_unseen_gives_back_everything_once() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    var eff = step(s, RestEvent.unseen())
    assert_true(one_effect(eff) == RestEffect.GiveBackAll)
    assert_true(s.state == RestState.Rested)
    var again = step(s, RestEvent.unseen())
    assert_equal(len(again), 0)


def test_unseen_from_idle_gives_back_everything() raises:
    var s = Rest(RestState.Idle, 0, 0)
    var eff = step(s, RestEvent.unseen())
    assert_true(one_effect(eff) == RestEffect.GiveBackAll)
    assert_true(s.state == RestState.Rested)


def test_zero_rest_after_gives_back_on_the_same_wake() raises:
    var s = Rest()
    _ = step_with_delay(s, RestEvent.drew(T0, False), 0)
    assert_equal(s.due, T0)
    var eff = step_with_delay(s, RestEvent.woke(T0), 0)
    assert_true(one_effect(eff) == RestEffect.GiveBackUnused)


def test_wake_deadline_rules() raises:
    var s = Rest()
    _ = step(s, RestEvent.drew(T0, False))
    assert_false(Bool(s.wake_deadline(True, False, T0)))
    assert_equal(s.wake_deadline(False, True, T0).value(), s.due)
    # Far from due and unsettled: rounds up to the whole-second grid anchored at soft_due.
    var q = s.wake_deadline(False, False, T0).value()
    assert_true(q >= s.due and q < s.due + 1_000_000_000)
    var rested = Rest()
    assert_false(Bool(rested.deadline()))
    assert_equal(s.deadline().value(), s.due)


def test_quantize_due_rounds_up_within_one_second() raises:
    var anchor = T0
    var due = T0 + 1_500_000_000
    var q = quantize_due(due, anchor)
    assert_true(q >= due and q < due + 1_000_000_000)
    assert_equal(q, T0 + 2_000_000_000)
    # At or before the anchor: floors to the grid below.
    var below = quantize_due(T0 - 1_500_000_000, anchor)
    assert_true(below >= T0 - 1_500_000_000 and below < T0 - 1_500_000_000 + 1_000_000_000)


def test_compute_rest_deadline_never_panics_on_overflow() raises:
    var near_max = 9_223_372_036_854_775_800
    assert_equal(compute_rest_deadline(near_max, REST_AFTER_NS), near_max)


def test_poll_on_idle_rest_is_macos_or_oversized() raises:
    assert_true(should_poll_on_idle_rest(True, False))
    assert_true(should_poll_on_idle_rest(False, True))
    assert_false(should_poll_on_idle_rest(False, False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
