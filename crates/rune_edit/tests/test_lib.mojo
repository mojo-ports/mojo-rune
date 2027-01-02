# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/tests.rs
# (caret_and_backspace_step_over_whole_emoji, and the single-line typing clauses of
# history_groups_typing_and_restores_unicode_selection). Rust key(Key::Text(s)) is key_text(s),
# and Cmd+Z / Cmd+Shift+Z are undo() / redo().
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Also ported, as partial tests: history_deletion_cut_and_ime_are_atomic (no cut clause), paste_keeps_single_line_fields
# (plain field only), shift_enter (no mods or secure clause), typing_selection_and_submit (no Alt+Backspace, display).
# Not ported yet (no threads or unwinding needed, but the plain TextEdit in single_line.mojo lacks
# the API): secure/hidden multiline cases, Cmd chords and KeyEvent.is_command, cut outcomes,
# Arc-shared history, multi-line paste into TextEdit, RichEdit marks/blocks/HTML cases and
# word_moves_stop_where_chromium_stops. They are listed under Step 46.11 in the wiki.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.single_line import Key, TextEdit


def test_caret_and_backspace_step_over_whole_emoji() raises:
    var family = "👨\u200d👩\u200d👧"
    var flag = "🇯🇵"
    var wave = "👋🏽"
    var text = "a" + family + flag + wave
    var e = TextEdit(text)
    _ = e.key(Key.Home)
    var stops: List[Int] = [e.focus]
    for _ in range(5):
        _ = e.key(Key.Right)
        stops.append(e.focus)
    var fl = family.byte_length()
    var gl = flag.byte_length()
    var ends: List[Int] = [0, 1, 1 + fl, 1 + fl + gl, text.byte_length(), text.byte_length()]
    assert_equal(stops, ends)
    var wants: List[String] = ["a" + family + flag, "a" + family, "a"]
    for want in wants:
        _ = e.key(Key.Backspace)
        assert_equal(e.text, want)


def test_history_groups_typing_and_restores_unicode_selection() raises:
    var e = TextEdit("")
    var parts: List[String] = ["h", "é", "🙂"]
    for s in parts:
        e.key_text(s)
    e.undo()
    assert_equal(e.text, "")
    assert_equal(e.anchor, 0)
    assert_equal(e.focus, 0)
    e.redo()
    assert_equal(e.text, "hé🙂")
    assert_equal(e.anchor, 7)
    assert_equal(e.focus, 7)
    _ = e.key(Key.Left)
    _ = e.key(Key.Left, shift=True)
    assert_equal(e.anchor, 3)
    assert_equal(e.focus, 1)


def test_history_deletion_and_ime_are_atomic() raises:
    # Partial: the Cmd+X cut clause needs Key::Command and EditOutcome.copy, which single_line.mojo
    # lacks, so the selection (3, 1) is set directly before the IME steps.
    var e = TextEdit("hé🙂")
    _ = e.key(Key.Backspace)
    e.undo()
    assert_equal(e.text, "hé🙂")
    assert_equal(e.anchor, 7)
    assert_equal(e.focus, 7)
    _ = e.key(Key.Home)
    _ = e.key(Key.Delete)
    e.undo()
    assert_equal(e.text, "hé🙂")
    assert_equal(e.anchor, 0)
    assert_equal(e.focus, 0)
    e.set_selection(3, 1)
    e.ime_preedit("に")
    e.ime_preedit("日本")
    e.ime_commit("日本")
    assert_equal(e.text, "h日本🙂")
    e.undo()
    assert_equal(e.text, "hé🙂")
    assert_equal(e.anchor, 3)
    assert_equal(e.focus, 1)
    assert_true(not e.preedit_text())
    e.redo()
    assert_equal(e.text, "h日本🙂")
    e.ime_preedit("x")
    e.undo()
    assert_equal(e.text, "h日本🙂")
    assert_true(not e.preedit_text())


def test_paste_and_ime_commit_keep_single_line_fields_on_one_line() raises:
    # The plain TextEdit is always single-line (the secure and multi-line fields are not ported).
    var e = TextEdit("")
    e.paste("a\tb\r\nc\u2028d")
    assert_equal(e.text, "a\tbcd")
    e.ime_commit("x\ny")
    assert_equal(e.text, "a\tbcdxy")


def test_enter_submits_and_line_breaks_are_dropped_in_single_line_field() raises:
    # Partial: the Shift+Enter and secure-field clauses need KeyEvent mods and secure().
    var e = TextEdit("ab")
    assert_true(e.key(Key.Enter).submit)
    assert_true(e.key(Key.Enter, shift=True).submit)
    e.key_text("\n")
    e.key_text("\r\nc")
    assert_equal(e.text, "abc")


def test_typing_selection_and_submit() raises:
    # Partial: the Alt+Backspace word delete and display() clauses are skipped (not in TextEdit).
    var e = TextEdit("")
    e.key_text("héllo world")
    assert_equal(e.text, "héllo world")
    e.set_caret(e.text.byte_length() - 5)
    _ = e.key(Key.Right)
    _ = e.key(Key.Left)
    _ = e.key(Key.End)
    _ = e.key(Key.Left)
    _ = e.key(Key.Left, shift=True)
    assert_equal(e.selected(), "l")
    e.key_text("0")
    assert_equal(e.text, "héllo wor0d")
    e.ime_preedit("に")
    assert_equal(e.preedit_text().value(), "に")
    e.ime_commit("日")
    assert_equal(e.text, "héllo wor0日d")
    assert_true(e.key(Key.Enter).submit)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
