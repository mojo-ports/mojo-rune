# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/multi_caret_tests.rs
# (section 2: single mutating span preserves last_edit) and history_tests.rs (last_edit after
# undo and redo). Plain TextEdit only; rich-document last_edit is not covered here.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.budget import EditOrigin, chars
from rune_edit.single_line import ReplaceSpan, TextEdit, text_fingerprint


def _has_edit(edit: TextEdit) -> Bool:
    return edit.last_edit().__bool__()


def test_insert_records_single_range_edit() raises:
    var edit = TextEdit("foo bar")
    edit.set_caret(3)
    var rev0 = edit.content_revision()
    var h0 = text_fingerprint(edit.text)
    edit.insert_user("X")
    assert_equal(edit.content_revision(), rev0 + 1)
    var le = edit.last_edit().value()
    assert_equal(le.prev_rev, rev0)
    assert_equal(le.new_rev, rev0 + 1)
    assert_true(le.prev_hash == h0)
    assert_true(le.new_hash == text_fingerprint(edit.text))
    assert_equal(le.at, 3)
    assert_equal(le.removed, 0)
    assert_equal(le.inserted, 1)


def test_replace_then_undo_redo_keep_coordinates() raises:
    var edit = TextEdit("hello world")
    edit.set_selection(0, 5)
    edit.insert_user("HEY")
    assert_equal(edit.text, "HEY world")
    var le = edit.last_edit().value()
    assert_equal((le.at, le.removed, le.inserted), (0, 5, 3))

    edit.undo()
    assert_equal(edit.text, "hello world")
    var undone = edit.last_edit().value()
    assert_equal((undone.at, undone.removed, undone.inserted), (0, 3, 5))
    assert_true(undone.new_hash == text_fingerprint("hello world"))

    edit.redo()
    assert_equal(edit.text, "HEY world")
    var redone = edit.last_edit().value()
    assert_equal((redone.at, redone.removed, redone.inserted), (0, 5, 3))


def test_replace_text_clears_last_edit() raises:
    var edit = TextEdit("abc")
    edit.set_caret(1)
    edit.insert_user("Z")
    assert_true(_has_edit(edit))
    edit.replace_text("fresh")
    assert_false(_has_edit(edit))


def test_multi_replace_single_changed_span_keeps_coordinates() raises:
    var single = TextEdit("foo bar foo")
    var rev0 = single.content_revision()
    var h0 = text_fingerprint(single.text)
    var spans = List[ReplaceSpan]()
    spans.append(ReplaceSpan(True, 0, 3, "foo"))
    spans.append(ReplaceSpan(False, 8, 11, "foo"))
    single.apply_multi_replace(spans^, EditOrigin.Programmatic)
    assert_equal(single.content_revision(), rev0)
    assert_false(_has_edit(single))

    var changed = List[ReplaceSpan]()
    changed.append(ReplaceSpan(True, 0, 3, "foo"))
    changed.append(ReplaceSpan(False, 8, 11, "baz"))
    single.apply_multi_replace(changed^, EditOrigin.Programmatic)
    assert_equal(single.content_revision(), rev0 + 1)
    assert_equal(single.text, "foo bar baz")
    var le = single.last_edit().value()
    assert_equal(le.prev_rev, rev0)
    assert_equal(le.new_rev, rev0 + 1)
    assert_true(le.prev_hash == h0)
    assert_true(le.new_hash == text_fingerprint(single.text))
    assert_equal((le.at, le.removed, le.inserted), (8, 3, 3))


def test_multi_replace_unchanged_span_keeps_previous_last_edit() raises:
    var edit = TextEdit("abcdef")
    edit.set_caret(0)
    edit.insert_user("1")
    var before = edit.last_edit().value()
    var rev = edit.content_revision()
    var noop = List[ReplaceSpan]()
    noop.append(ReplaceSpan(True, 1, 4, "abc"))
    edit.apply_multi_replace(noop^, EditOrigin.Programmatic)
    assert_equal(edit.content_revision(), rev)
    var after = edit.last_edit().value()
    assert_equal((after.prev_rev, after.new_rev), (before.prev_rev, before.new_rev))


def test_multi_replace_multi_hunk_clears_last_edit_and_undoes() raises:
    var edit = TextEdit("aa bb cc")
    edit.set_carets(
        [(0, 2), (3, 5)]
    )
    edit.insert_user("x")
    assert_equal(edit.text, "x x cc")
    # Multi-caret _replace_all records last_edit only for a single entry.
    assert_false(_has_edit(edit))
    edit.undo()
    assert_equal(edit.text, "aa bb cc")

    var spans = List[ReplaceSpan]()
    spans.append(ReplaceSpan(True, 0, 2, "A"))
    spans.append(ReplaceSpan(False, 6, 8, "C"))
    edit.apply_multi_replace(spans^, EditOrigin.Programmatic)
    assert_equal(edit.text, "A bb C")
    assert_false(_has_edit(edit))
    assert_equal(edit.carets()[0], (1, 1))
    edit.undo()
    assert_equal(edit.text, "aa bb cc")
    assert_false(_has_edit(edit))


def test_multi_replace_budget_splits_room_across_spans() raises:
    var edit = TextEdit("ab cd")
    edit.set_input_budget(chars(4))
    var spans = List[ReplaceSpan]()
    spans.append(ReplaceSpan(True, 0, 2, "wxyz"))
    spans.append(ReplaceSpan(False, 3, 5, "uvwxyz"))
    edit.apply_multi_replace(spans^, EditOrigin.User)
    # Retained " " (1 byte) leaves room 3, split as 3 // 2 = 1 byte per span.
    assert_equal(edit.text, "w u")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
