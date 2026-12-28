# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/hold.rs
# Upstream has no inline tests for the re-export; these cover the `step` rules and `HoldFacts`.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_host.window.state.hold import (
    FrameHoldState,
    FrameHoldEvent,
    FrameHoldEffect,
    HoldFacts,
    MAX_FRAME_HOLD_NS,
    merge_hold_duration,
    step,
)

comptime T0: Int = 10_000_000_000


def test_merge_zero_is_a_no_op() raises:
    assert_false(merge_hold_duration(None, 0))
    assert_equal(merge_hold_duration(Optional[Int](5), 0).value(), 5)


def test_merge_keeps_the_shortest_and_clamps() raises:
    assert_equal(merge_hold_duration(None, 2 * MAX_FRAME_HOLD_NS).value(), MAX_FRAME_HOLD_NS)
    assert_equal(merge_hold_duration(Optional[Int](100), 50).value(), 50)
    assert_equal(merge_hold_duration(Optional[Int](30), 50).value(), 30)


def test_can_hold_needs_idle_or_already_holding() raises:
    var f = HoldFacts()
    f.drawable = True
    assert_false(f.can_hold())
    f.idle = True
    assert_true(f.can_hold())
    f.paced = True
    assert_false(f.can_hold())


def test_arm_with_hold_defers_the_redraw() raises:
    var s = FrameHoldState()
    var eff = step(s, FrameHoldEvent.arm(Optional[Int](100), True, T0))
    assert_equal(len(eff), 0)
    assert_true(s.is_holding())
    assert_equal(s.deadline().value(), T0 + 100)


def test_arm_without_hold_requests_redraw() raises:
    var s = FrameHoldState()
    var eff = step(s, FrameHoldEvent.arm(Optional[Int](100), False, T0))
    assert_equal(len(eff), 1)
    assert_true(eff.items[0] == FrameHoldEffect.RequestRedraw)
    assert_false(s.is_holding())


def test_arm_zero_requests_redraw() raises:
    var s = FrameHoldState()
    var eff = step(s, FrameHoldEvent.arm(Optional[Int](0), True, T0))
    assert_equal(len(eff), 1)
    assert_false(s.is_holding())


def test_arm_clamps_the_hold_to_the_safety_bound() raises:
    var s = FrameHoldState()
    _ = step(s, FrameHoldEvent.arm(Optional[Int](Int.max), True, T0))
    assert_equal(s.deadline().value(), T0 + MAX_FRAME_HOLD_NS)


def test_tick_before_deadline_keeps_holding() raises:
    var s = FrameHoldState()
    _ = step(s, FrameHoldEvent.arm(Optional[Int](100), True, T0))
    var eff = step(s, FrameHoldEvent.tick(T0 + 99))
    assert_equal(len(eff), 0)
    assert_true(s.is_holding())


def test_tick_at_deadline_releases_with_redraw() raises:
    var s = FrameHoldState()
    _ = step(s, FrameHoldEvent.arm(Optional[Int](100), True, T0))
    var eff = step(s, FrameHoldEvent.tick(T0 + 100))
    assert_equal(len(eff), 1)
    assert_false(s.is_holding())


def test_release_while_holding_redraws_and_idle_release_is_silent() raises:
    var s = FrameHoldState()
    assert_equal(len(step(s, FrameHoldEvent.release())), 0)
    _ = step(s, FrameHoldEvent.arm(Optional[Int](100), True, T0))
    assert_equal(len(step(s, FrameHoldEvent.release())), 1)
    assert_false(s.is_holding())


def test_reset_clears_without_redraw() raises:
    var s = FrameHoldState()
    _ = step(s, FrameHoldEvent.arm(Optional[Int](100), True, T0))
    assert_equal(len(step(s, FrameHoldEvent.reset())), 0)
    assert_false(s.is_holding())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
