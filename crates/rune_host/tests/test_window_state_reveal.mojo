# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/reveal.rs
# Upstream has no tests for reveal.rs; these cover the effect lists and classifiers as written.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from std.sys import CompilationTarget
from rune_core.machine import Effects
from rune_host.window.state.sight import Cover, Sight
from rune_host.window.state.life import Life
from rune_host.window.state.reveal import (
    Reveal,
    Found,
    FoundKind,
    RevealEffect,
    RevealEffectKind,
    ResumeAction,
    ResumeKind,
    effects_of,
    found_for_window,
    resume_action,
    create_visible,
    macos_reveal_draws_synchronously,
)


def _check(e: Effects[RevealEffect], expected: List[RevealEffect]) raises:
    assert_equal(len(e), len(expected))
    for i in range(len(expected)):
        assert_true(e.items[i] == expected[i])


def _k(kind: RevealEffectKind) -> RevealEffect:
    return RevealEffect(kind)


def test_missing_show_creates_and_cached_does_nothing() raises:
    var show = List[RevealEffect]()
    show.append(_k(RevealEffectKind.ReadSystem))
    show.append(_k(RevealEffectKind.Create))
    _check(effects_of(Reveal.Show, Found(FoundKind.Missing)), show)
    _check(effects_of(Reveal.Cached, Found(FoundKind.Missing)), List[RevealEffect]())


def test_hidden_show_orders_in_without_focus() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ReadSystem))
    want.append(_k(RevealEffectKind.Build))
    want.append(_k(RevealEffectKind.Place))
    want.append(RevealEffect(RevealEffectKind.OrderIn, False))
    want.append(_k(RevealEffectKind.Settle))
    want.append(RevealEffect(RevealEffectKind.Shown, True))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.Redraw))
    _check(effects_of(Reveal.Show, Found(FoundKind.Hidden)), want)


def test_hidden_cached_applies_frame_and_takes_focus() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ApplyFrame))
    want.append(_k(RevealEffectKind.Place))
    want.append(RevealEffect(RevealEffectKind.OrderIn, True))
    want.append(RevealEffect(RevealEffectKind.Shown, True))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.RedrawIfMoving))
    _check(effects_of(Reveal.Cached, Found(FoundKind.Hidden)), want)


def test_shown_uncovered_open_focuses_and_redraws() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ReadSystem))
    want.append(_k(RevealEffectKind.Place))
    want.append(RevealEffect(RevealEffectKind.Shown, True))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.Focus))
    want.append(_k(RevealEffectKind.Redraw))
    _check(effects_of(Reveal.Open, Found(FoundKind.Shown, False, False)), want)


def test_shown_covered_settles_first() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ReadSystem))
    want.append(_k(RevealEffectKind.Place))
    want.append(_k(RevealEffectKind.Settle))
    want.append(RevealEffect(RevealEffectKind.Shown, True))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.Redraw))
    _check(effects_of(Reveal.Show, Found(FoundKind.Shown, False, True)), want)


def test_shown_suspended_keeps_system_cover() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ReadSystem))
    want.append(_k(RevealEffectKind.Place))
    want.append(_k(RevealEffectKind.KeepSystemCover))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.Focus))
    _check(effects_of(Reveal.Open, Found(FoundKind.ShownSuspended)), want)


def test_minimised_open_restores() raises:
    var want = List[RevealEffect]()
    want.append(_k(RevealEffectKind.ReadSystem))
    want.append(_k(RevealEffectKind.Build))
    want.append(_k(RevealEffectKind.Place))
    want.append(_k(RevealEffectKind.Unminimize))
    want.append(_k(RevealEffectKind.Settle))
    want.append(RevealEffect(RevealEffectKind.Shown, True))
    want.append(_k(RevealEffectKind.CancelTimerFrame))
    want.append(_k(RevealEffectKind.Number))
    want.append(_k(RevealEffectKind.Focus))
    want.append(_k(RevealEffectKind.Redraw))
    _check(effects_of(Reveal.Open, Found(FoundKind.Shown, True, False)), want)


def test_minimised_show_stays_minimised_off_macos() raises:
    # Shown{live} is false only off macOS: a minimised window that doesn't restore doesn't draw.
    var live = not CompilationTarget.is_macos()
    var e = effects_of(Reveal.Show, Found(FoundKind.Shown, True, False))
    assert_true(e.items[len(e) - 4] == RevealEffect(RevealEffectKind.Shown, not live))


def test_found_for_window_classifies() raises:
    var shown = Life.shown_with(Sight.seen())
    assert_true(found_for_window(shown, True, False, False) == Found(FoundKind.Hidden, minimized=True))
    var sus = Life.shown_with(Sight.seen().step(Cover.System, True))
    assert_true(found_for_window(sus, False, True, True) == Found(FoundKind.ShownSuspended))
    assert_true(found_for_window(sus, False, True, False) == Found(FoundKind.Shown, covered=True))
    assert_true(found_for_window(shown, False, True, False) == Found(FoundKind.Shown))
    assert_true(found_for_window(Life.hidden_at(3), False, True, False) == Found(FoundKind.Hidden))
    assert_true(found_for_window(Life.unopened(), True, True, False) == Found(FoundKind.Hidden, minimized=True))


def test_resume_action_table() raises:
    assert_true(resume_action(True, True, True, False) == ResumeAction(ResumeKind.Launcher, True))
    assert_true(resume_action(True, True, False, False) == ResumeAction(ResumeKind.Launcher, False))
    assert_true(resume_action(False, True, True, True) == ResumeAction(ResumeKind.Open))
    assert_true(resume_action(False, True, False, False) == ResumeAction(ResumeKind.Open))
    assert_true(resume_action(False, True, False, True) == ResumeAction(ResumeKind.Defer))
    assert_true(resume_action(False, False, True, False) == ResumeAction(ResumeKind.Defer))


def test_create_visible_table() raises:
    assert_false(create_visible(True, True, True))
    assert_true(create_visible(False, True, False))
    assert_true(create_visible(False, False, True))
    assert_false(create_visible(False, False, False))


def test_macos_sync_redraw_gating() raises:
    assert_true(macos_reveal_draws_synchronously(False, True, False))
    assert_true(macos_reveal_draws_synchronously(False, False, True))
    assert_false(macos_reveal_draws_synchronously(False, False, False))
    assert_false(macos_reveal_draws_synchronously(True, True, False))
    assert_true(macos_reveal_draws_synchronously(True, False, True))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
