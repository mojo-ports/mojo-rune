# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
