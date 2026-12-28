# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/sight.rs
# Upstream has no inline tests; these cover the `step` rules and the `covered`/`has` reads.
from std.testing import assert_true, assert_false, TestSuite
from rune_host.window.state.sight import Cover, Sight


def test_new_sight_is_seen() raises:
    var s = Sight.seen()
    assert_false(s.covered())
    assert_false(s.has(Cover.System))


def test_system_cover_on_and_off() raises:
    var s = Sight.seen().step(Cover.System, True)
    assert_true(s.covered())
    assert_true(s.has(Cover.System))
    assert_false(s.has(Cover.Surface))
    var back = s.step(Cover.System, False)
    assert_false(back.covered())


def test_covers_combine_as_a_set() raises:
    var s = Sight.seen().step(Cover.System, True).step(Cover.Windows, True)
    assert_true(s.has(Cover.System))
    assert_true(s.has(Cover.Windows))
    # Stopping one keeps the other.
    var only_windows = s.step(Cover.System, False)
    assert_true(only_windows.covered())
    assert_false(only_windows.has(Cover.System))
    assert_true(only_windows.has(Cover.Windows))


def test_surface_guess_is_superseded_by_a_notification() raises:
    var guessed = Sight.seen().step(Cover.Surface, True)
    assert_true(guessed.has(Cover.Surface))
    # A system notification, either way, clears the guess.
    var notified = guessed.step(Cover.System, False)
    assert_false(notified.has(Cover.Surface))
    assert_false(notified.covered())
    var covered_then_guess = Sight.seen().step(Cover.System, True).step(Cover.Surface, True)
    var stopped = covered_then_guess.step(Cover.System, False)
    assert_false(stopped.has(Cover.Surface))
    assert_false(stopped.covered())


def test_surface_stop_clears_only_itself() raises:
    var s = Sight.seen().step(Cover.Windows, True).step(Cover.Surface, True)
    var s2 = s.step(Cover.Surface, False)
    assert_false(s2.has(Cover.Surface))
    assert_true(s2.has(Cover.Windows))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
