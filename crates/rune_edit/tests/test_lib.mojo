# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/tests.rs
# (caret_and_backspace_step_over_whole_emoji, and the single-line typing clauses of
# history_groups_typing_and_restores_unicode_selection). Rust key(Key::Text(s)) is key_text(s),
# and Cmd+Z / Cmd+Shift+Z are undo() / redo().
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Not ported yet (no threads or unwinding needed, but the plain TextEdit in single_line.mojo lacks
# the API): secure/hidden multiline cases, Cmd chords and KeyEvent.is_command, cut outcomes,
# Arc-shared history, multi-line paste into TextEdit, RichEdit marks/blocks/HTML cases and
# word_moves_stop_where_chromium_stops. They are listed under Step 46.11 in the wiki.
from std.testing import TestSuite, assert_equal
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
