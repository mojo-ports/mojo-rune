# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods.rs (minimize)
# Upstream has no inline tests for this state machine; these cover the transitions of `step`.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_host.window.state.minimize import (
    Minimize,
    MinimizeKind,
    MinimizeEvent,
    MinimizeEffect,
    step,
)


def test_ask_latches_in_the_field() raises:
    var m = Minimize()
    assert_false(m.latched())
    var eff = step(m, MinimizeEvent.Asked)
    assert_equal(len(eff), 0)
    assert_true(m.latched())
    assert_true(m.waiting_for_shell())


def test_shell_takes_the_ask_and_minimizes_once() raises:
    var m = Minimize(MinimizeKind.Asked, False)
    var eff = step(m, MinimizeEvent.Taken)
    assert_equal(len(eff), 1)
    assert_true(eff.items[0] == MinimizeEffect.Minimize)
    assert_false(m.latched())
    assert_equal(len(step(m, MinimizeEvent.Taken)), 0)


def test_show_holds_the_ask_across_the_hidden_shell() raises:
    var m = Minimize(MinimizeKind.Asked, False)
    _ = step(m, MinimizeEvent.HeldForShow)
    assert_true(m.latched())
    # The ask is out of the shell's hands while held.
    assert_false(m.waiting_for_shell())
    assert_equal(len(step(m, MinimizeEvent.Taken)), 0)
    _ = step(m, MinimizeEvent.Returned)
    assert_true(m.waiting_for_shell())
    assert_equal(len(step(m, MinimizeEvent.Taken)), 1)
    assert_false(m.latched())


def test_ask_during_the_hidden_shell_is_taken_first() raises:
    var m = Minimize(MinimizeKind.Held, False)
    _ = step(m, MinimizeEvent.Asked)
    assert_true(m.waiting_for_shell())
    var eff = step(m, MinimizeEvent.Taken)
    assert_equal(len(eff), 1)
    # The held ask is still due after the show.
    assert_true(m.latched())
    _ = step(m, MinimizeEvent.Returned)
    assert_equal(len(step(m, MinimizeEvent.Taken)), 1)


def test_lost_takes_what_waits_back_out() raises:
    var m = Minimize(MinimizeKind.Asked, False)
    _ = step(m, MinimizeEvent.Lost)
    assert_false(m.latched())


def test_apply_reports_whether_this_shell_minimizes() raises:
    var m = Minimize(MinimizeKind.Asked, False)
    assert_false(m.apply(MinimizeEvent.HeldForShow))
    assert_false(m.apply(MinimizeEvent.Returned))
    assert_true(m.apply(MinimizeEvent.Taken))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
