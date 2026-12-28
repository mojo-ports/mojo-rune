# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.budget import BudgetScope, InputBudget, LengthUnit, utf16_user
from rune_edit.single_line import Key
from rune_edit.multi_line import MultiLineEdit


def test_user_input_normalizes_only_crlf() raises:
    var edit = MultiLineEdit("")
    edit.paste("a\r\nb\rc\u2028d\u2029")
    edit.commit_composed("\r\n")
    edit.key_text("\x01")
    edit.key_text("\r")
    edit.buffer.insert("\r\n")
    assert_equal(edit.buffer.text, "a\nb\rc\u2028d\u2029\n\r\r\n")


def test_default_return_submits_and_shift_or_alt_inserts_newline() raises:
    var edit = MultiLineEdit("ab")
    edit.buffer.set_selection(2, 1)
    assert_true(edit.key(Key.Enter).submit)
    assert_equal(edit.buffer.selected(), "b")
    assert_false(edit.key(Key.Enter, shift=True).submit)
    assert_equal(edit.buffer.text, "a\n")
    assert_equal(edit.buffer.focus, 2)
    assert_false(edit.enter(alt=True).submit)
    assert_equal(edit.buffer.text, "a\n\n")


def test_document_return_inserts_and_primary_return_submits() raises:
    var edit = MultiLineEdit("ab", return_inserts_newline=True)
    edit.buffer.set_caret(1)
    assert_false(edit.key(Key.Enter).submit)
    assert_equal(edit.buffer.text, "a\nb")
    assert_true(edit.enter(primary=True).submit)
    assert_false(edit.enter(shift=True, primary=True).submit)
    assert_equal(edit.buffer.text, "a\nb")


def test_layout_free_line_navigation() raises:
    var edit = MultiLineEdit("é\r\n👩‍🔬\n")
    edit.buffer.set_caret(3)  # Between CR and LF.
    _ = edit.key(Key.End)
    assert_equal(edit.buffer.focus, 2)
    _ = edit.key(Key.Home, shift=True)
    assert_equal(edit.buffer.selected(), "é")
    edit.move_vertical(down=True, shift=True)
    assert_equal(edit.buffer.selected(), "\r\n👩‍🔬\n")
    edit.move_vertical(down=False)
    assert_equal(edit.buffer.focus, 0)
    assert_equal(edit.buffer.selected(), "")
    assert_true(edit.key(Key.Escape).blur)


def test_multiline_user_budget_applies_after_crlf_normalization() raises:
    var edit = MultiLineEdit("a").with_input_budget(utf16_user(3))
    edit.paste("é\r\n👩x")
    assert_equal(edit.buffer.text, "aé\n")
    edit.buffer.insert("programmatic")
    assert_equal(edit.buffer.text, "aé\nprogrammatic")

    var all_edits = MultiLineEdit("a").with_input_budget(
        InputBudget(3, LengthUnit.Chars, BudgetScope.AllEdits)
    )
    _ = all_edits.enter(shift=True)
    assert_equal(all_edits.buffer.text, "a\n")
    all_edits.buffer.insert("xy")
    assert_equal(all_edits.buffer.text, "a\nx")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
