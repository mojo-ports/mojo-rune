# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/rich_tests.rs
# (pill_edge_cases_words_lines_bidi_and_direct_text_mutation, backward word motion and the
# Alt+Backspace clause). TextEdit::new("").rich() maps onto RichEdit(""). Alt+arrow and
# Alt+Backspace map onto key(Key.Left/Right/Backspace, alt=True). Not ported: the forward
# steps past the comma (their expected offset is platform-dependent in the Rust test), the
# line and bidi clauses (vertical motion needs the layout navigator, which RichEdit does not own).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true

from rune_edit.rich_document import RichEdit
from rune_edit.single_line import Key


def test_pill_edge_cases_word_motion_and_word_delete() raises:
    var e = RichEdit(String("")).rich_on()
    e.insert_pill(String("u:1"), String("@maya"))
    e.insert_pill(String("u:2"), String("@noah"))
    e.insert(String(", "))
    e.insert_pill(String("u:3"), String("@Maya Lin"))
    assert_true(e.text == String("@maya@noah, @Maya Lin"))
    _ = e.key(Key.Left, False, True)
    assert_equal(e.range(), (12, 12))
    _ = e.key(Key.Left, False, True)
    assert_equal(e.range(), (10, 10))
    _ = e.key(Key.Left, False, True)
    assert_equal(e.range(), (5, 5))
    _ = e.key(Key.Left, False, True)
    assert_equal(e.range(), (0, 0))
    _ = e.key(Key.Right, False, True)
    assert_equal(e.range(), (5, 5))
    _ = e.key(Key.Right, False, True)
    assert_equal(e.range(), (10, 10))
    e.set_caret(10)
    _ = e.key(Key.Backspace, False, True)
    assert_true(e.text == String("@maya, @Maya Lin"))
    var p = e.pills()
    assert_equal(len(p), 2)
    assert_equal(p[0][0], 0)
    assert_equal(p[0][1], 5)
    assert_true(p[0][2] == String("u:1"))
    assert_equal(p[1][0], 7)
    assert_equal(p[1][1], 16)
    assert_true(p[1][2] == String("u:3"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
