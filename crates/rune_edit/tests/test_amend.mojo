# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/amend_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_edit.amend import amend_text
from rune_edit.single_line import TextEdit


def test_amend_joins_open_typing_undo_step() raises:
    var edit = TextEdit("")
    edit.insert_typed("i")
    amend_text(edit, "İ")
    assert_equal(edit.text, "İ")
    assert_equal(edit.focus, 2)
    assert_equal(edit.history_len(), (1, 0))
    assert_equal(len(edit.undo_stack[0].changes), 2)
    edit.undo()
    assert_equal(edit.text, "")


def test_amend_remaps_caret_by_character_inside_changed_span() raises:
    var edit = TextEdit("abcd")
    edit.set_caret(2)
    amend_text(edit, "aWXYZd")
    assert_equal(edit.text, "aWXYZd")
    assert_equal(edit.focus, 2)
    edit.undo()
    assert_equal(edit.text, "abcd")
    assert_equal(edit.focus, 2)


def test_standalone_amend_is_undoable_and_unchanged_is_noop() raises:
    var edit = TextEdit("draft")
    edit.set_selection(1, 3)
    amend_text(edit, "draft!")
    assert_equal(edit.focus, 3)
    assert_equal(edit.history_len(), (1, 0))
    amend_text(edit, "draft!")
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "draft")
    assert_equal(edit.anchor, 1)
    assert_equal(edit.focus, 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
