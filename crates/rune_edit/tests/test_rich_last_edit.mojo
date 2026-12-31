# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secure_tests.rs
# (prev_edit and last_edit chain) and history_tests.rs (last_edit after undo and redo), applied
# to RichEdit. Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.rich_document import RichEdit
from rune_edit.single_line import text_fingerprint


def test_replace_range_records_single_splice() raises:
    var edit = RichEdit("foo bar")
    var rev0 = edit.content_revision()
    var h0 = text_fingerprint(edit.text)
    edit.replace_range(3, 3, "X")
    assert_equal(edit.text, "fooX bar")
    assert_equal(edit.content_revision(), rev0 + 1)
    var le = edit.last_edit().value()
    assert_equal((le.prev_rev, le.new_rev), (rev0, rev0 + 1))
    assert_true(le.prev_hash == h0)
    assert_true(le.new_hash == text_fingerprint(edit.text))
    assert_equal((le.at, le.removed, le.inserted), (3, 0, 1))
    assert_false(edit.prev_edit().__bool__())


def test_prev_edit_chains_consecutive_splices() raises:
    var edit = RichEdit("abc")
    edit.replace_range(1, 1, "X")
    var first = edit.last_edit().value()
    edit.replace_range(0, 2, "")
    var second = edit.last_edit().value()
    assert_true(edit.prev_edit().__bool__())
    var prev = edit.prev_edit().value()
    assert_true(prev.new_hash == first.new_hash and prev.new_rev == first.new_rev)
    assert_true(second.prev_hash == first.new_hash)


def test_undo_redo_keep_coordinates() raises:
    var edit = RichEdit("hello world")
    edit.set_selection(0, 5)
    edit.insert("HEY")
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


def test_attribute_only_change_keeps_revision() raises:
    var edit = RichEdit("hello")
    edit.set_selection(0, 5)
    edit.replace_range(0, 5, "hello")
    assert_equal(edit.content_revision(), 0)
    assert_false(edit.last_edit().__bool__())


def test_replace_text_clears_last_edit() raises:
    var edit = RichEdit("abc")
    edit.replace_range(1, 1, "Z")
    assert_true(edit.last_edit().__bool__())
    var rev = edit.content_revision()
    edit.replace_text("fresh")
    assert_equal(edit.content_revision(), rev + 1)
    assert_false(edit.last_edit().__bool__())
    assert_false(edit.prev_edit().__bool__())


def test_secure_bumps_revision_without_coordinates() raises:
    var edit = RichEdit("secret")
    edit.set_secure(True)
    var rev0 = edit.content_revision()
    edit.replace_range(0, 0, "x")
    assert_equal(edit.content_revision(), rev0 + 1)
    assert_false(edit.last_edit().__bool__())
    assert_false(edit.prev_edit().__bool__())


def test_multi_caret_change_clears_last_edit() raises:
    var edit = RichEdit("ab cd")
    edit.set_carets([(0, 0), (3, 3)])
    edit.insert("X")
    assert_equal(edit.text, "Xab Xcd")
    assert_false(edit.last_edit().__bool__())
    assert_false(edit.prev_edit().__bool__())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
