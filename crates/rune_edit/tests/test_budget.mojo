# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/budget_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.budget import BudgetScope, EditOrigin, InputBudget, LengthUnit, chars, fit_prefix, utf16, utf16_user


def test_budget_measures_chars_and_utf16_units() raises:
    assert_equal(chars(4).measure("aé👩‍🔬"), 5)
    assert_equal(utf16(4).measure("aé👩‍🔬"), 7)
    assert_equal(utf16(4).max(), 4)


def test_user_scope_and_all_edits_scope() raises:
    var user = utf16_user(5)
    var all = InputBudget(5, LengthUnit.Chars, BudgetScope.AllEdits)
    assert_true(user.applies_to(EditOrigin.User))
    assert_false(user.applies_to(EditOrigin.Programmatic))
    assert_true(all.applies_to(EditOrigin.Programmatic))


def test_fit_prefix_keeps_extended_graphemes_whole() raises:
    assert_equal(fit_prefix("a👩‍🔬b", 3, LengthUnit.Chars), "a")
    assert_equal(fit_prefix("a👩‍🔬b", 4, LengthUnit.Chars), "a👩‍🔬")
    assert_equal(fit_prefix("🇨🇭x", 1, LengthUnit.Chars), "")
    assert_equal(fit_prefix("🇨🇭x", 2, LengthUnit.Chars), "🇨🇭")
    assert_equal(fit_prefix("a👩‍🔬b", 5, LengthUnit.Utf16), "a")
    assert_equal(fit_prefix("a👩‍🔬b", 6, LengthUnit.Utf16), "a👩‍🔬")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
