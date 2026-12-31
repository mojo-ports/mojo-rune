# Rune-port tests for RichEdit secondary carets (46.10 integration). Not a direct port of one
# upstream file: upstream multi_caret_tests.rs drives TextEdit::add_caret, Ctrl/Cmd navigation
# and rich paste. These cases cover the layout-free core that RichEdit now owns: set_carets,
# add_caret, insert_all, backspace_all and delete_all as one undo step with rebased carets.
# Not covered: multi-caret navigation and copy/cut, add_next_occurrence, IME with carets, and
# input-budget fitting per caret.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.rich_document import RichEdit


def test_insert_all_replaces_every_caret_and_rebases_later_carets() raises:
    var e = RichEdit(String("abc def"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((3, 3))
    carets.append((7, 7))
    e.set_carets(carets)
    assert_true(e.has_extra_carets())
    e.insert_all(String("X"))
    assert_true(e.text == String("abcX defX"))
    var all = e.carets()
    assert_equal(len(all), 2)
    assert_equal(all[0][0], 4)
    assert_equal(all[1][0], 9)
    assert_equal(e.history_len()[0], 1)


def test_backspace_all_deletes_grapheme_before_each_caret() raises:
    var e = RichEdit(String("abc def"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((3, 3))
    carets.append((7, 7))
    e.set_carets(carets)
    e.backspace_all()
    assert_true(e.text == String("ab de"))
    var all = e.carets()
    assert_equal(all[0][0], 2)
    assert_equal(all[1][0], 5)


def test_delete_all_deletes_grapheme_after_each_caret() raises:
    var e = RichEdit(String("abc def"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((0, 0))
    carets.append((4, 4))
    e.set_carets(carets)
    e.delete_all()
    assert_true(e.text == String("bc ef"))
    var all = e.carets()
    assert_equal(all[0][0], 0)
    assert_equal(all[1][0], 3)


def test_overlapping_selections_merge_into_one_edit() raises:
    var e = RichEdit(String("abcdef"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((0, 3))
    carets.append((1, 2))
    e.set_carets(carets)
    e.delete_all()
    assert_true(e.text == String("def"))
    assert_false(e.has_extra_carets())


def test_undo_restores_text_and_secondary_carets() raises:
    var e = RichEdit(String("abc def"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((3, 3))
    carets.append((7, 7))
    e.set_carets(carets)
    e.insert_all(String("X"))
    e.undo()
    assert_true(e.text == String("abc def"))
    assert_equal(len(e.carets()), 2)
    assert_equal(e.carets()[1][0], 7)


def test_set_carets_dedupes_and_add_caret_ignores_existing() raises:
    var e = RichEdit(String("abcdef"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((2, 2))
    carets.append((2, 2))
    carets.append((4, 4))
    e.set_carets(carets)
    assert_equal(len(e.carets()), 2)
    e.add_caret(4)
    assert_equal(len(e.carets()), 2)
    e.add_caret(1)
    assert_equal(len(e.carets()), 3)


def test_navigation_collapses_secondary_carets() raises:
    var e = RichEdit(String("abcdef"))
    var carets = List[Tuple[Int, Int]]()
    carets.append((2, 2))
    carets.append((4, 4))
    e.set_carets(carets)
    e.set_caret(0)
    assert_false(e.has_extra_carets())


def test_secure_fields_keep_only_the_primary_caret() raises:
    var e = RichEdit(String("secret"))
    e.set_secure(True)
    var carets = List[Tuple[Int, Int]]()
    carets.append((1, 1))
    carets.append((3, 3))
    e.set_carets(carets)
    assert_false(e.has_extra_carets())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
