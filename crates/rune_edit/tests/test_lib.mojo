# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/tests.rs
# (caret_and_backspace_step_over_whole_emoji, and the single-line typing clauses of
# history_groups_typing_and_restores_unicode_selection). Rust key(Key::Text(s)) is key_text(s),
# and Cmd+Z / Cmd+Shift+Z are undo() / redo().
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Also ported, as partial tests: history_deletion_cut_and_ime_are_atomic (no cut clause), paste_keeps_single_line_fields
# (plain field only), shift_enter (no mods or secure clause), typing_selection_and_submit (no Alt+Backspace, display).
# Also ported (TextEdit.key_event): cut outcome in history_deletion_cut_and_ime_are_atomic, command_chords_type_nothing,
# altgr_text_still_types, alt_chords_type_nothing_off_macos, option_text_still_types, shift-enter submit.
# Also ported: is_command_matches_any_character_and_both_forms_of_cmd_space (KeyEvent.is_command).
# Not ported yet (no threads or unwinding needed, but the plain TextEdit in single_line.mojo lacks
# the API): secure/hidden multiline cases, Cmd chords with modifiers, cut outcomes,
# Arc-shared history, multi-line paste into TextEdit, RichEdit marks/blocks/HTML cases and
# word_moves_stop_where_chromium_stops. They are listed under Step 46.11 in the wiki.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.keys import KeyEvent, KeyPlatform, Mods, Key as CoreKey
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
    var cut = e.key_event(KeyEvent(CoreKey.Command(ord("x")), Mods()), KeyPlatform.Mac)
    assert_equal(cut.copied.value(), "é")
    e.undo()
    assert_equal(e.anchor, 3)
    assert_equal(e.focus, 1)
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


def test_is_command_matches_any_character_and_both_forms_of_cmd_space() raises:
    var cmd = Mods()
    cmd.cmd = True
    var cmd_shift = Mods()
    cmd_shift.cmd = True
    cmd_shift.shift = True
    assert_true(KeyEvent(CoreKey.Command(ord(",")), cmd).is_command(ord(",")))
    assert_true(KeyEvent(CoreKey.Command(ord("1")), cmd).is_command(ord("1")))
    assert_true(KeyEvent(CoreKey.Command(ord("k")), cmd).is_command(ord("K")))
    assert_true(KeyEvent(CoreKey.Command(ord("z")), cmd_shift).is_command(ord("z")))
    assert_true(not KeyEvent(CoreKey.Command(ord("k")), cmd).is_command(ord("j")))
    assert_true(KeyEvent(CoreKey.Text(String(" ")), cmd).is_command(32))
    assert_true(KeyEvent(CoreKey.Command(32), cmd).is_command(32))
    assert_true(not KeyEvent(CoreKey.Text(String(" ")), Mods()).is_command(32))
    assert_true(not KeyEvent(CoreKey.Text(String("k")), Mods()).is_command(ord("k")))


def _chord(s: String, mods: Mods) -> KeyEvent:
    return KeyEvent(CoreKey.Text(s), mods)


def test_command_chords_type_nothing() raises:
    var e = TextEdit("pw")
    e.set_secure(True)
    var m = Mods()
    m.cmd = True
    m.shift = True
    m.logo = True
    _ = e.key_event(_chord(" ", m))
    var c = Mods()
    c.ctrl = True
    _ = e.key_event(_chord("a", c))
    assert_equal(e.text, "pw")
    var plain = TextEdit("")
    var m2 = Mods()
    m2.cmd = True
    m2.logo = True
    _ = plain.key_event(_chord(" ", m2))
    var m3 = Mods()
    m3.ctrl = True
    m3.cmd = True
    _ = plain.key_event(_chord("a", m3))
    assert_equal(plain.text, "")


def test_altgr_text_still_types() raises:
    var e = TextEdit("")
    var m = Mods()
    m.ctrl = True
    m.cmd = True
    m.alt = True
    _ = e.key_event(_chord("€", m), KeyPlatform.Linux)
    assert_equal(e.text, "€")


def test_alt_chords_type_nothing_off_macos() raises:
    var e = TextEdit("")
    var m = Mods()
    m.alt = True
    _ = e.key_event(_chord("d", m), KeyPlatform.Linux)
    m.shift = True
    _ = e.key_event(_chord("D", m), KeyPlatform.Linux)
    assert_equal(e.text, "")


def test_option_text_still_types_on_macos() raises:
    var e = TextEdit("")
    e.set_secure(True)
    var m = Mods()
    m.alt = True
    _ = e.key_event(_chord("é", m), KeyPlatform.Mac)
    m.shift = True
    _ = e.key_event(_chord("ø", m), KeyPlatform.Mac)
    assert_equal(e.text, "éø")


def test_shift_enter_submits_via_key_event() raises:
    var m = Mods()
    m.shift = True
    var e = TextEdit("ab")
    e.set_single_line(True)
    assert_true(e.key_event(KeyEvent(CoreKey.Enter(), m), KeyPlatform.Linux).submit)
    _ = e.key_event(_chord("\n", Mods()), KeyPlatform.Linux)
    _ = e.key_event(_chord("\r\nc", Mods()), KeyPlatform.Linux)
    assert_equal(e.text, "abc")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
