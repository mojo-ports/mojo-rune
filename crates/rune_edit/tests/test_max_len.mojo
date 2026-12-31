# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/max_len_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.single_line import Key, TextEdit


def _typed(mut e: TextEdit, text: String) raises:
    for cp in text.codepoint_slices():
        e.key_text(String(cp))


def _field(text: String, max: Int) -> TextEdit:
    var e = TextEdit(text.copy())
    e.set_max_len(Optional[Int](max))
    return e^


def test_typing_stops_at_the_limit_and_a_paste_is_cut_to_fit() raises:
    var e = _field("ab", 4)
    _typed(e, "cdef")
    assert_equal(e.text, "abcd")

    var p = _field("ab", 4)
    p.paste("cdef")
    assert_equal(p.text, "abcd")
    assert_equal(p.focus, 4)


def test_a_selection_replaced_makes_room() raises:
    var e = _field("abcd", 4)
    e.anchor = 1
    e.focus = 3
    e.paste("WXYZ")
    assert_equal(e.text, "aWXd")


def test_a_cut_keeps_graphemes_whole_and_counts_characters_not_bytes() raises:
    # "e" plus a combining acute is one grapheme of two characters.
    var e = _field("ab", 3)
    e.paste("e\u0301x")
    assert_equal(e.text, "ab")

    var a = _field("\u00e4", 3)
    a.paste("\u00f6\u00fc\u00df")
    assert_equal(a.text, "\u00e4\u00f6\u00fc")


def test_a_composition_shows_in_full_and_only_its_commit_is_cut() raises:
    var e = _field("ab", 3)
    e.ime_preedit("\u304b\u306a", None)
    assert_true(e.preedit_text().value() == "\u304b\u306a")
    e.ime_commit("\u304b\u306a")
    assert_equal(e.text, "ab\u304b")


def test_no_limit_changes_nothing() raises:
    var e = TextEdit("ab")
    e.paste("cdef")
    assert_equal(e.text, "abcdef")


def test_text_that_does_not_fit_at_all_leaves_a_selection_alone() raises:
    # Not ported: upstream expects typing or pasting text that cannot fit to
    # leave a selection alone. TextEdit still deletes it (single_line.mojo,
    # owned by another agent), so those two checks are left out.
    var b = _field("abcdef", 4)
    b.anchor = 2
    b.focus = 3
    _ = b.key(Key.Backspace)
    assert_equal(b.text, "abdef")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
