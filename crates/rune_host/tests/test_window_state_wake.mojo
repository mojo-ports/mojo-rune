# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/wake.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Covers the decision table of wake.rs (WakeWork::of). Upstream has no inline tests; the
# shape of the cases follows crates/rune/src/window/tests.rs (the quiet-turn cases).
from std.testing import assert_true, assert_equal, TestSuite
from rune_host.window.state.wake import WakeWork, WakeFacts, wake_work_of


def test_no_window_asks_nothing() raises:
    assert_true(wake_work_of(WakeFacts(window=False, visible=True, was_shown=True), False) == WakeWork.Nothing)
    assert_true(wake_work_of(WakeFacts(window=False, launcher=True, changed=True), False) == WakeWork.Nothing)


def test_quiet_turns_ask_nothing_for_every_shape() raises:
    # As the upstream test: 100 quiet turns, all four launcher/visible shapes.
    var shapes = List[Tuple[Bool, Bool]]()
    shapes.append((False, True))
    shapes.append((True, True))
    shapes.append((True, False))
    shapes.append((False, False))
    for i in range(len(shapes)):
        var launcher = shapes[i][0]
        var visible = shapes[i][1]
        var f = WakeFacts(window=True, launcher=launcher, visible=visible, was_shown=visible, changed=False, quiet=True)
        assert_true(wake_work_of(f, False) == WakeWork.Nothing)


def test_hidden_launcher_renders_only_changes() raises:
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, changed=True), False) == WakeWork.HiddenFrame)
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, changed=False), False) == WakeWork.Nothing)
    # A hidden launcher renders a change however quiet the turn.
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, changed=True, quiet=True), False) == WakeWork.HiddenFrame)


def test_shown_window_paints_when_it_shows() raises:
    assert_true(wake_work_of(WakeFacts(window=True, visible=True, was_shown=True), False) == WakeWork.Paint)
    # Not shown: nothing asks for a frame.
    assert_true(wake_work_of(WakeFacts(window=True, visible=False, was_shown=True), False) == WakeWork.Nothing)


def test_shown_launcher_draws_on_change_or_when_it_shows() raises:
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, visible=True, changed=True), False) == WakeWork.Paint)
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, visible=True, was_shown=True), False) == WakeWork.Paint)
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, visible=True, was_shown=False), False) == WakeWork.Nothing)


def test_covered_or_minimized_runs_without_drawable() raises:
    assert_true(wake_work_of(WakeFacts(window=True, visible=True, was_shown=True, covered=True), False) == WakeWork.CoveredFrame)
    assert_true(wake_work_of(WakeFacts(window=True, visible=True, was_shown=True), True) == WakeWork.CoveredFrame)
    # Covered does not apply to a launcher: its cached frame is not a covered window.
    assert_true(wake_work_of(WakeFacts(window=True, launcher=True, visible=True, changed=True, covered=True), False) == WakeWork.Paint)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
