# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/multi_caret_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.multi_caret import Caret, MultiCaretEdit


def test_carets_clamp_sort_and_merge_overlapping_selections() raises:
    var edit = MultiCaretEdit("abcdef")
    edit.set_carets(
        List[Caret](
            [Caret(5, 2), Caret(1, 3), Caret.at(6), Caret.at(6), Caret.at(99)]
        )
    )
    var carets = edit.carets()
    assert_true(carets[0] == Caret(5, 1))
    assert_true(carets[1] == Caret.at(6))
    assert_equal(len(carets), 2)
    assert_true(edit.has_extra_carets())
    assert_equal(edit.selected_all(), "bcde")


def test_abutting_selection_stays_disjoint_after_primary_merge() raises:
    var edit = MultiCaretEdit("abcdefghij")
    var carets = List[Caret]()
    carets.append(Caret(4, 4))
    carets.append(Caret(0, 2))
    carets.append(Caret(2, 4))
    edit.set_carets(carets)
    assert_equal(edit.primary.range(), (2, 4))
    assert_equal(len(edit.secondary), 1)
    assert_true(edit.secondary[0] == Caret(0, 2))


def test_insert_all_replaces_each_selection_in_one_undo_step() raises:
    var edit = MultiCaretEdit("alpha beta")
    edit.set_carets(List[Caret]([Caret(6, 10), Caret(0, 5)]))
    assert_equal(edit.selected_all(), "alpha\nbeta")
    edit.insert_all("x")
    assert_equal(edit.text, "x x")
    assert_true(edit.primary == Caret.at(3))
    assert_true(edit.carets()[1] == Caret.at(1))
    assert_equal(edit.history_len(), (1, 0))
    assert_equal(len(edit.undo_stack[0].changes), 2)

    edit.undo()
    assert_equal(edit.text, "alpha beta")
    assert_true(edit.primary == Caret(6, 10))
    assert_equal(edit.history_len(), (0, 1))
    edit.redo()
    assert_equal(edit.text, "x x")
    assert_true(edit.primary == Caret.at(3))


def test_multi_caret_history_stores_disjoint_changes() raises:
    var edit = MultiCaretEdit("alpha beta gamma")
    edit.set_carets(List[Caret]([Caret(0, 5), Caret(11, 16)]))
    edit.insert_all("X")
    assert_equal(edit.text, "X beta X")
    assert_equal(len(edit.undo_stack), 1)
    assert_equal(len(edit.undo_stack[0].changes), 2)
    edit.undo()
    assert_equal(edit.text, "alpha beta gamma")
    assert_true(edit.primary == Caret(0, 5))
    assert_true(edit.carets()[1] == Caret(11, 16))
    edit.redo()
    assert_equal(edit.text, "X beta X")


def test_multiple_carets_delete_extended_graphemes_and_merge() raises:
    var edit = MultiCaretEdit("a👨‍👩‍👧‍👦b")
    edit.set_carets(
        List[Caret]([Caret.at(edit.text.byte_length()), Caret.at(26)])
    )
    edit.backspace_all()
    assert_equal(edit.text, "a")
    assert_equal(len(edit.carets()), 1)
    assert_true(edit.primary == Caret.at(1))


def test_horizontal_motion_moves_or_extends_all_carets() raises:
    var edit = MultiCaretEdit("ab cd")
    edit.set_carets(List[Caret]([Caret.at(1), Caret.at(4)]))
    edit.move_horizontal(True, True)
    assert_true(edit.primary == Caret(1, 2))
    assert_true(edit.carets()[1] == Caret(4, 5))
    edit.move_horizontal(False)
    assert_true(edit.primary == Caret.at(1))
    assert_true(edit.carets()[1] == Caret.at(4))
    assert_false(edit.add_caret(4))


def test_switch_remove_and_restore_carets() raises:
    var edit = MultiCaretEdit("abcdef")
    edit.set_carets(List[Caret]([Caret.at(1), Caret.at(3), Caret.at(5)]))
    var saved = edit.snapshot_carets()
    assert_true(edit.switch_primary(1))
    assert_true(edit.primary == Caret.at(3))
    assert_true(edit.remove_collapsed_caret_at(3))
    assert_true(edit.primary == Caret.at(5))
    assert_equal(len(edit.secondary), 1)
    edit.restore_carets(saved)
    assert_true(edit.primary == Caret.at(1))
    assert_true(edit.carets()[1] == Caret.at(3))
    assert_true(edit.carets()[2] == Caret.at(5))
    assert_true(edit.remove_collapsed_caret_at(3))
    assert_equal(len(edit.secondary), 1)


def test_vertical_caret_add_skips_empty_lines_and_keeps_scalar_column() raises:
    var edit = MultiCaretEdit("alpha\n\n\nomega")
    edit.set_carets(List[Caret]([Caret.at(3)]))
    assert_true(edit.add_caret_below())
    assert_true(edit.primary == Caret.at(11))
    assert_true(edit.carets()[1] == Caret.at(3))
    assert_false(edit.add_caret_below())
    assert_false(edit.add_caret_above())

    var upward = MultiCaretEdit("alpha\n\n\nomega")
    upward.set_carets(List[Caret]([Caret.at(11)]))
    assert_true(upward.add_caret_above())
    assert_true(upward.primary == Caret.at(3))

    var unicode = MultiCaretEdit("aé🦀z\nxé🦀w")
    unicode.set_carets(List[Caret]([Caret.at(3)]))
    assert_true(unicode.add_caret_below())
    assert_true(unicode.primary == Caret.at(12))

    var crlf = MultiCaretEdit("ab\r\ncdef\r\ngh")
    crlf.set_carets(List[Caret]([Caret.at(1)]))
    assert_true(crlf.add_caret_below())
    assert_true(crlf.primary == Caret.at(5))
    assert_true(crlf.add_caret_below())
    assert_true(crlf.primary == Caret.at(11))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
