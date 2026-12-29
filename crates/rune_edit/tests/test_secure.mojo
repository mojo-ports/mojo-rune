# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secure_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.secure import SecureInput
from rune_edit.ime import Clause, ImeEvent
from rune_edit.single_line import Key


def test_hidden_display_masks_length_and_multiline_shape() raises:
    var single = SecureInput("abc")
    assert_equal(single.masked_display(), "•••")
    assert_equal(single.display(), "•••")
    assert_false("abc" in single.__repr__())
    var visibility = single.toggle_visibility()
    assert_true(visibility.is_revealed())
    assert_equal(single.display(), "abc")
    visibility = single.toggle_visibility()
    assert_false(visibility.is_revealed())
    assert_equal(single.display(), "•••")

    var multi = SecureInput("a\nb\nc", multiline=True)
    assert_equal(multi.masked_display(), "••••••••••••")
    multi.clear()
    assert_equal(multi.masked_display(), "")
    assert_false(multi.visibility().is_revealed())


def test_selection_insert_and_grapheme_safe_deletion() raises:
    var input = SecureInput("a👩‍🔬b")
    input.set_selection(12, 12)
    assert_equal(input.expose_secret(), "a👩‍🔬b")
    assert_true(input.backspace())
    assert_equal(input.expose_secret(), "ab")
    assert_equal(input.focus, 1)

    assert_true(input.insert("ö"))
    assert_equal(input.expose_secret(), "aöb")
    input.set_selection(1, 3)
    assert_true(input.delete_forward())
    assert_equal(input.expose_secret(), "ab")

    var forward = SecureInput("a👩‍🔬b")
    forward.set_selection(1, 1)
    assert_true(forward.delete_forward())
    assert_equal(forward.expose_secret(), "ab")


def test_secure_input_normalizes_line_breaks_by_field_kind() raises:
    var single = SecureInput("")
    assert_true(single.insert("a\r\nb\u2028c\u2029d"))
    assert_equal(single.expose_secret(), "abcd")

    var multi = SecureInput("", multiline=True)
    assert_true(multi.insert("a\r\nb\rc"))
    assert_equal(multi.expose_secret(), "a\nb\nc")


def test_secure_key_routes_selection_and_move_out() raises:
    var input = SecureInput("a👩‍🔬b")
    input.set_caret(1)
    _ = input.key(Key.Delete)
    assert_equal(input.expose_secret(), "ab")
    assert_equal(input.focus, 1)
    input.set_revealed(True)
    var moved = input.take_secret()
    assert_equal(moved.expose_secret(), "ab")
    assert_equal(input.expose_secret(), "")
    assert_false(input.revealed)

    var single = SecureInput("x")
    var enter = single.key(Key.Enter)
    assert_true(enter.submit)
    var escape = single.key(Key.Escape)
    assert_true(escape.blur)

    var multi = SecureInput("a", multiline=True)
    multi.set_caret(1)
    _ = multi.key(Key.Enter)
    assert_equal(multi.expose_secret(), "a\n")


def test_secure_input_ignores_ime_and_exposes_no_context() raises:
    var input = SecureInput("private")
    input.set_selection(0, 7)
    _ = input.ime(ImeEvent.preedit("日本語", None, List[Clause]()))
    assert_true(input.expose_secret() == "private")
    assert_equal(input.range(), (0, 7))
    assert_false(Bool(input.ime_text()))
    _ = input.ime(ImeEvent.commit("replacement"))
    assert_true(input.expose_secret() == "private")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
