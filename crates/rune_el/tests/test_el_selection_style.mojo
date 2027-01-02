# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/selection_style.rs and a11y/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream has no tests for these files; these pin the documented behaviour."""
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_core.color import Color
from rune_a11y.roles import Action
from rune_el.a11y.mod import A11yTextAction, A11yTextActions, explicit_actions, text_actions
from rune_el.el.selection_style import CaretStyle, SelectionStyle


def test_text_actions_mask() raises:
    var e = A11yTextActions.EMPTY()
    assert_false(e.is_set())
    var a = A11yTextActions.from_slice(text_actions())
    assert_true(a.is_set() and a.allows_edit())
    assert_true(a.contains(Action.SetValue) and not a.contains(Action.Click))
    var sel = List[Action]()
    sel.append(Action.SetTextSelection)
    var b = A11yTextActions.from_slice(sel)
    assert_true(b.is_set() and not b.allows_edit())
    assert_equal(len(explicit_actions()), 2)


def test_text_action_kind() raises:
    assert_true(A11yTextAction.SetValue(String("x")).action() == Action.SetValue)
    assert_true(A11yTextAction.SetTextSelection(3, 1).action() == Action.SetTextSelection)
    assert_true(A11yTextAction.ReplaceSelectedText(String("y")).action() == Action.ReplaceSelectedText)


def test_selection_style_pick() raises:
    var s = SelectionStyle(Color.BLACK()).ink(Color.WHITE()).inactive(Color.WHITE(), Optional[Color](None))
    var act = s.pick(True)
    assert_true(act[0] == Color.BLACK() and act[1].value() == Color.WHITE())
    var ina = s.pick(False)
    assert_true(ina[0] == Color.WHITE() and not ina[1])
    var c = SelectionStyle.chromium()
    assert_true(c.pick(True)[1].value() == Color.WHITE())
    assert_true(c.pick(False)[1])


def test_caret_style_builders_and_sanitize() raises:
    var pill = CaretStyle().with_width(2.5).with_inset(1.5).with_radius(1.25).with_pulse_period(1.2)
    assert_true(pill == CaretStyle(2.5, 1.5, 1.25, True, 1.2))
    assert_true(CaretStyle().is_default())
    assert_false(pill.is_default())
    var nan = Float32(0.0) / Float32(0.0)
    var s = CaretStyle(nan, -1.0, 1000.0, True, 0.0).sanitized()
    assert_equal(s.width, 1.5)
    assert_equal(s.inset, 0.0)
    assert_equal(s.radius, 64.0)
    assert_false(s.has_pulse)
    var p = CaretStyle(100.0, 5000.0, 2.0, True, 0.001).sanitized()
    assert_equal(p.width, 64.0)
    assert_equal(p.inset, 1024.0)
    assert_equal(p.pulse, 0.1)
    assert_equal(CaretStyle(1.5, 0.0, 0.0, True, 999.0).sanitized().pulse, 120.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
