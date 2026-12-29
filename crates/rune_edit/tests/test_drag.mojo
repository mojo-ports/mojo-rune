# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/drag_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.budget import chars
from rune_edit.drag import (
    delete_drag_source,
    drag_selection_to,
    extract_drag_slice,
    insert_text_at,
)
from rune_edit.single_line import TextEdit


def test_extract_move_and_undo_are_atomic() raises:
    var edit = TextEdit("abcd")
    edit.set_selection(1, 3)
    var slice = extract_drag_slice(edit)
    assert_true(slice)
    assert_equal(slice.value().plain, "bc")
    assert_true(drag_selection_to(edit, 4))
    assert_equal(edit.text, "adbc")
    assert_equal(edit.selected(), "bc")
    assert_equal(edit.history_len(), (1, 0))
    assert_equal(len(edit.undo_stack[0].changes), 2)
    edit.undo()
    assert_equal(edit.text, "abcd")


def test_copy_secure_and_interior_drop_rules() raises:
    var edit = TextEdit("abc def")
    edit.set_selection(0, 3)
    assert_false(drag_selection_to(edit, 2, copy=True))
    assert_false(drag_selection_to(edit, 7, secure=True))
    assert_true(drag_selection_to(edit, 7, copy=True))
    assert_equal(edit.text, "abc defabc")
    assert_equal(edit.selected(), "abc")

    var sealed = extract_drag_slice(edit, secure=True)
    assert_false(sealed)


def test_budget_checked_and_external_drop_source_verified() raises:
    var edit = TextEdit("abc").with_input_budget(chars(3))
    edit.set_selection(0, 1)
    assert_false(drag_selection_to(edit, 3, copy=True))

    var external = TextEdit("abc")
    assert_true(insert_text_at(external, 3, "x"))
    assert_equal(external.text, "abcx")
    assert_true(delete_drag_source(external, 3, 4))
    assert_equal(external.text, "abc")
    assert_false(delete_drag_source(external, 3, 4))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
