# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/typing_tests.rs
# (armed_marks_count_only_at_the_selection_they_were_armed_at is checked through RichEdit
# behaviour, since the Rust Typing enum is private; the caret-moved-through-fields test).
# Rust set_selection and set_caret both drop a pending typing style; RichEdit now does the same.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.mark_ops import has_mark, set_mark, toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_ITALIC, Mark
from rune_edit.rich_document import RichEdit


def test_armed_marks_count_only_at_the_selection_they_were_armed_at() raises:
    var e = RichEdit(String("abcdef")).rich_on()
    e.set_selection(3, 3)
    set_mark(e, Mark(MARK_BOLD))
    assert_true(has_mark(e, Mark(MARK_BOLD)))
    e.set_selection(4, 4)
    assert_false(has_mark(e, Mark(MARK_BOLD)))
    e.insert(String("x"))
    assert_equal(len(e.marks), 0, "a stale style is dropped when the caret moves elsewhere")

    e.set_selection(3, 3)
    assert_false(has_mark(e, Mark(MARK_BOLD)), "moving back does not revive the dropped style")
    e.insert(String("y"))
    assert_equal(len(e.marks), 0)

    e.set_selection(2, 2)
    set_mark(e, Mark(MARK_BOLD))
    e.insert(String("z"))
    assert_equal(len(e.marks), 1, "typed text uses the style up")
    assert_equal(e.marks[0].start, 2)
    assert_equal(e.marks[0].end, 3)


def test_a_caret_moved_through_the_public_fields_and_back_still_types_the_armed_style() raises:
    var e = RichEdit(String("ab")).rich_on()
    toggle_mark(e, Mark(MARK_BOLD))
    e.anchor = 0
    e.focus = 0
    assert_false(has_mark(e, Mark(MARK_BOLD)), "armed at the end, so not at the start")
    e.anchor = 2
    e.focus = 2
    e.insert(String("c"))
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 2)
    assert_equal(e.marks[0].end, 3)
    assert_equal(e.marks[0].mark.kind, MARK_BOLD)

    e.set_caret(3)
    toggle_mark(e, Mark(MARK_ITALIC))
    e.set_caret(3)
    e.insert(String("d"))
    assert_equal(len(e.marks), 1, "placing the caret, even where it was, disarms")
    assert_equal(e.marks[0].start, 2)
    assert_equal(e.marks[0].end, 4)
    assert_equal(e.marks[0].mark.kind, MARK_BOLD)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
