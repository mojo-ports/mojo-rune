# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.budget import (
    InputBudget,
    LengthUnit,
    BudgetScope,
    chars,
    utf16_user,
)
from rune_edit.single_line import Key, TextEdit


def test_single_line_strips_only_line_breaks() raises:
    var edit = TextEdit("")
    edit.paste("a\tb\x00\x07\x0b\x0c\x1b\x7f\u0085c\r\nd\re\nf\u2028g\u2029h")
    assert_equal(edit.text, "a\tb\x00\x07\x0b\x0c\x1b\x7f\u0085cdefgh")

    var ime = TextEdit("")
    ime.commit_composed("a\tb\x07\r\nc\u2029d")
    assert_equal(ime.text, "a\tb\x07cd")

    var typed = TextEdit("")
    _ = typed.key(Key.Tab)
    typed.key_text("\x1b")
    typed.key_text("\x01")
    typed.key_text("\n")
    typed.key_text("\r")
    assert_equal(typed.text, "")
    typed.key_text("a\tb")
    typed.key_text("\t")
    assert_equal(typed.text, "a\tb\t")


def test_empty_commit_preserves_selection_and_empty_paste_replaces_it() raises:
    var edit = TextEdit("aé")
    edit.set_selection(99, 2)
    assert_equal(edit.anchor, 3)
    assert_equal(edit.focus, 1)
    assert_equal(edit.selected(), "é")
    edit.commit_composed("\n")
    assert_equal(edit.selected(), "é")
    edit.paste("\n")
    assert_equal(edit.text, "a")
    assert_equal(edit.anchor, 1)
    assert_equal(edit.focus, 1)


def test_backspace_removes_scalar_except_emoji_and_crlf() raises:
    var edit = TextEdit("é👩‍🔬🇨🇭1️⃣\r\n")
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "é👩‍🔬🇨🇭1️⃣")
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "é👩‍🔬🇨🇭")
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "é👩‍🔬")
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "é")
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "e")


def test_movement_and_forward_delete_use_grapheme_boundaries() raises:
    var edit = TextEdit("é👩‍🔬x")
    _ = edit.key(Key.Home)
    _ = edit.key(Key.Right, shift=True)
    assert_equal(edit.selected(), "é")
    _ = edit.key(Key.Right)
    assert_equal(edit.focus, 3)
    _ = edit.key(Key.Delete)
    assert_equal(edit.text, "éx")
    _ = edit.key(Key.Left)
    assert_equal(edit.focus, 0)


def test_enter_submits_and_escape_blurs() raises:
    var edit = TextEdit("text")
    var enter = edit.key(Key.Enter, shift=True)
    assert_true(enter.submit)
    assert_false(enter.blur)
    var escape = edit.key(Key.Escape)
    assert_false(escape.submit)
    assert_true(escape.blur)
    assert_equal(edit.text, "text")


def test_input_budget_limits_whole_graphemes_after_selection_replacement() raises:
    var edit = TextEdit("ab").with_input_budget(chars(3))
    edit.set_selection(0, 1)
    edit.paste("é👩‍🔬x")
    assert_equal(edit.text, "éb")
    assert_equal(edit.focus, 2)

    var room = TextEdit("a").with_input_budget(
        InputBudget(4, LengthUnit.Chars, BudgetScope.AllEdits)
    )
    room.paste("👩‍🔬x")
    assert_equal(room.text, "a👩‍🔬")


def test_user_only_budget_keeps_programmatic_insert_unrestricted() raises:
    var edit = TextEdit("").with_input_budget(utf16_user(3))
    edit.insert("👩")
    assert_equal(edit.text, "👩")
    edit.paste("a👩")
    assert_equal(edit.text, "👩a")


def test_legacy_max_len_sets_and_clears_scalar_budget() raises:
    var edit = TextEdit("")
    edit.set_max_len(Optional[Int](2))
    edit.paste("aéx")
    assert_equal(edit.text, "aé")
    assert_equal(edit.max_len().value(), 2)
    edit.set_input_budget(None)
    edit.insert("x")
    assert_equal(edit.text, "aéx")


def test_basic_undo_redo_restore_text_and_selection_and_branching_clears_redo() raises:
    var edit = TextEdit("ab")
    edit.set_caret(1)
    edit.paste("X")
    assert_equal(edit.text, "aXb")
    assert_equal(edit.history_len(), (1, 0))

    edit.undo()
    assert_equal(edit.text, "ab")
    assert_equal(edit.anchor, 1)
    assert_equal(edit.focus, 1)
    assert_equal(edit.history_len(), (0, 1))

    edit.redo()
    assert_equal(edit.text, "aXb")
    assert_equal(edit.anchor, 2)
    assert_equal(edit.history_len(), (1, 0))

    edit.undo()
    edit.insert("y")
    assert_equal(edit.text, "ayb")
    assert_equal(edit.history_len(), (1, 0))
    edit.redo()
    assert_equal(edit.text, "ayb")

    edit.clear_history()
    assert_equal(edit.history_len(), (0, 0))
    edit.undo()
    assert_equal(edit.text, "ayb")


def test_history_capacity_keeps_the_newest_128_steps() raises:
    var edit = TextEdit("")
    for _ in range(130):
        edit.insert("x")
    assert_equal(edit.history_capacity(), 128)
    assert_equal(edit.history_len(), (128, 0))
    for _ in range(128):
        edit.undo()
    assert_equal(edit.text, "xx")
    assert_equal(edit.history_len(), (0, 128))


def test_adjacent_composed_text_joins_one_undo_step_until_selection_moves() raises:
    var edit = TextEdit("ab")
    edit.set_caret(1)
    edit.commit_composed("x")
    edit.commit_composed("y")
    assert_equal(edit.text, "axyb")
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "ab")
    assert_equal(edit.anchor, 1)

    edit.commit_composed("z")
    _ = edit.key(Key.Left)
    edit.commit_composed("!")
    assert_equal(edit.history_len(), (2, 0))


def test_adjacent_deletes_and_following_typing_join_one_undo_step() raises:
    var edit = TextEdit("abcd")
    edit.set_caret(4)
    _ = edit.key(Key.Backspace)
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "ab")
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "abcd")

    edit.set_caret(4)
    _ = edit.key(Key.Backspace)
    edit.commit_composed("x")
    assert_equal(edit.text, "abcx")
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "abcd")


def test_history_keeps_only_changed_ranges_across_a_joined_typing_run() raises:
    var edit = TextEdit("prefix and an unchanged suffix")
    edit.set_caret(6)
    edit.insert_typed("x")
    edit.insert_typed("y")
    assert_equal(len(edit.undo_stack), 1)
    assert_equal(len(edit.undo_stack[0].changes), 2)
    assert_equal(edit.undo_stack[0].changes[0].removed, "")
    assert_equal(edit.undo_stack[0].changes[0].inserted, "x")
    assert_equal(edit.undo_stack[0].changes[1].removed, "")
    assert_equal(edit.undo_stack[0].changes[1].inserted, "y")
    edit.undo()
    assert_equal(edit.text, "prefix and an unchanged suffix")
    edit.redo()
    assert_equal(edit.text, "prefixxy and an unchanged suffix")


def test_history_byte_limit_keeps_newest_large_step() raises:
    var large = String(capacity_bytes=600_000)
    for _ in range(600_000):
        large += "x"
    var other = String(capacity_bytes=600_000)
    for _ in range(600_000):
        other += "y"
    var edit = TextEdit("")
    edit.insert(large.copy())
    edit.set_selection(0, 600_000)
    edit.insert(other)
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text.byte_length(), 600_000)


def test_replace_text_moves_caret_and_discards_history() raises:
    var edit = TextEdit("old")
    edit.insert("!")
    edit.replace_text("new")
    assert_equal(edit.text, "new")
    assert_equal(edit.anchor, 3)
    assert_equal(edit.focus, 3)
    assert_equal(edit.history_len(), (0, 0))
    edit.undo()
    assert_equal(edit.text, "new")


def test_ime_preedit_does_not_mutate_text_and_commit_replaces_selection() raises:
    var edit = TextEdit("aé")
    edit.set_selection(1, 3)
    edit.ime_preedit("か", Optional[Tuple[Int, Int]]((99, 0)))
    assert_equal(edit.text, "aé")
    assert_equal(edit.selected(), "é")
    assert_equal(edit.preedit_text().value(), "か")
    assert_equal(edit.preedit_cursor().value(), (0, 3))

    edit.ime_commit("文")
    assert_equal(edit.text, "a文")
    assert_equal(edit.preedit_text(), None)
    edit.undo()
    assert_equal(edit.text, "aé")
    assert_equal(edit.selected(), "é")


def test_ime_cancel_and_undo_cancel_preedit_without_editing_text() raises:
    var edit = TextEdit("a")
    edit.set_caret(1)
    edit.insert("b")
    edit.ime_preedit("x")
    edit.undo()
    assert_equal(edit.text, "ab")
    assert_equal(edit.preedit_text(), None)
    edit.undo()
    assert_equal(edit.text, "a")

    edit.ime_preedit("y")
    edit.cancel_composition()
    assert_equal(edit.text, "a")
    assert_equal(edit.preedit_text(), None)


def test_text_edit_multi_caret_typing_undo_redo_restores_carets() raises:
    var edit = TextEdit("alpha beta")
    edit.set_carets(List[Tuple[Int, Int]]([(5, 5), (10, 10)]))
    edit.insert_typed("X")
    assert_equal(edit.text, "alphaX betaX")
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(6, 6), (12, 12)]))
    edit.insert_typed("Y")
    assert_equal(edit.text, "alphaXY betaXY")
    assert_equal(edit.history_len(), (1, 0))
    assert_equal(len(edit.undo_stack[0].changes), 4)

    edit.undo()
    assert_equal(edit.text, "alpha beta")
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(5, 5), (10, 10)]))
    edit.redo()
    assert_equal(edit.text, "alphaXY betaXY")
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(7, 7), (14, 14)]))


def test_text_edit_multi_caret_delete_and_budget_apply_to_every_caret() raises:
    var edit = TextEdit("ab cd")
    edit.set_carets(List[Tuple[Int, Int]]([(2, 2), (5, 5)]))
    _ = edit.key(Key.Backspace)
    assert_equal(edit.text, "a c")
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(1, 1), (3, 3)]))
    edit.undo()
    assert_equal(edit.text, "ab cd")
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(2, 2), (5, 5)]))

    var limited = TextEdit("a b").with_input_budget(chars(5))
    limited.set_carets(List[Tuple[Int, Int]]([(1, 1), (3, 3)]))
    limited.insert_user("xy")
    assert_equal(limited.text, "ax bx")


def test_text_edit_multi_caret_normalization_motion_and_restore() raises:
    var edit = TextEdit("abcdefgh")
    edit.set_carets(List[Tuple[Int, Int]]([(4, 2), (1, 3), (7, 7), (7, 7)]))
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(4, 1), (7, 7)]))
    var saved = edit.snapshot_carets()
    assert_true(edit.switch_primary(1))
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(7, 7), (4, 1)]))
    edit.restore_carets(saved)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(4, 1), (7, 7)]))
    _ = edit.key(Key.Right)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(4, 4), (8, 8)]))
    edit.set_caret(3)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(3, 3)]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
