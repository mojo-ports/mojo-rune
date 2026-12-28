# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/life.rs
# Upstream has no tests for life.rs; these cover the transitions and the `closes` / `fail_create`
# decisions as written there.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_host.window.state.sight import Cover, Sight
from rune_host.window.state.life import Life


def test_default_is_unopened() raises:
    var l = Life()
    assert_true(l == Life.unopened())
    assert_false(l.shown())
    assert_false(l.finished())


def test_show_then_hide_then_reopen_stamp() raises:
    var l = Life()
    assert_true(l.show())
    assert_true(l.uncovered())
    l.hide(42)
    assert_false(l.shown())
    assert_equal(Int(l.hidden_stamp().value()), 42)
    assert_true(l.show())
    assert_true(l.uncovered())


def test_hide_keeps_unshown_window() raises:
    var l = Life()
    l.hide(7)
    assert_true(l == Life.unopened())


def test_cover_on_off_and_return_value() raises:
    var l = Life()
    assert_false(l.cover(Cover.Windows, True))  # off screen: nothing to cover
    assert_true(l.show())
    assert_false(l.cover(Cover.Windows, True))
    assert_true(l.covered())
    assert_true(l.covered_by(Cover.Windows))
    assert_true(l.cover(Cover.Windows, False))
    assert_true(l.uncovered())


def test_show_preserving_system_cover_keeps_system() raises:
    var l = Life.shown_with(Sight.seen().step(Cover.System, True))
    assert_true(l.show_preserving_system_cover())
    assert_true(l.covered_by(Cover.System))
    assert_false(l.covered_by(Cover.Windows))
    # Any other shown window comes back uncovered.
    var m = Life.shown_with(Sight.seen().step(Cover.Windows, True))
    assert_true(m.show_preserving_system_cover())
    assert_true(m.uncovered())


def test_finished_stays_closed() raises:
    var l = Life()
    l.finish()
    assert_true(l.finished())
    assert_false(l.show())
    assert_false(l.show_preserving_system_cover())
    l.hide(1)
    assert_true(l.finished())


def test_fail_create_finishes_only_without_keep_running_or_shown() raises:
    var a = Life()
    assert_true(a.fail_create(False, False))
    assert_true(a.finished())
    var b = Life()
    assert_false(b.fail_create(True, False))
    assert_false(b.finished())
    var c = Life.hidden_at(3)
    assert_false(c.fail_create(False, True))
    assert_false(c.finished())


def test_closes_decision_table() raises:
    assert_true(Life.shown_with(Sight.seen()).closes(True, True))
    assert_true(Life.hidden_at(1).closes(False, True) and not Life.hidden_at(1).closes(True, True))
    assert_true(Life.unopened().closes(False, True))
    assert_false(Life.unopened().closes(True, True))
    assert_false(Life.unopened().closes(False, False))
    assert_false(Life.finished_life().closes(False, True))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
