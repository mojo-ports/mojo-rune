# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/document.rs and
# crates/rune-edit/src/rich_tests.rs (plain_edit_leaves_rich_keys_alone..., first assertion block).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Covered here: constructor state, rich flag, allow_color mask bits, pristine tag, replace and clear,
# and from_parts (rich flag, caret, block padding, Color mark enabling the mask bit).
# Not yet ported (need later parts): from_html rich constructors, the key-driven assertions in
# rich_tests.rs, and paste_html.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MARK_COLOR, Mark, MarkRange
from rune_edit.rich_document import COLOR_MARK_BIT, DEFAULT_ALLOWED_MARKS, RichEdit


def test_new_is_plain_caret_at_end_and_pristine() raises:
    var edit = RichEdit("hello")
    assert_false(edit.is_rich())
    assert_equal(edit.anchor, 5)
    assert_equal(edit.focus, 5)
    assert_true(edit.is_pristine())
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS)


def test_empty_text_is_never_pristine() raises:
    var edit = RichEdit("")
    assert_false(edit.is_pristine())


def test_rich_builder_turns_flag_on() raises:
    var edit = RichEdit("a").rich_on()
    assert_true(edit.is_rich())


def test_default_mask_excludes_color_and_allow_color_toggles_it() raises:
    var edit = RichEdit("a")
    assert_equal(DEFAULT_ALLOWED_MARKS & COLOR_MARK_BIT, 0)
    edit.allow_color(True)
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS | COLOR_MARK_BIT)
    edit.allow_color(False)
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS)


def test_allow_color_false_on_default_mask_is_a_no_op() raises:
    var edit = RichEdit("a")
    edit.allow_color(False)
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS)


def test_edit_clears_pristine_and_replace_restores_it() raises:
    var edit = RichEdit("draft").rich_on()
    edit.mark_edited()
    assert_false(edit.is_pristine())
    edit.replace_text(String("fresh"))
    assert_true(edit.is_pristine())
    assert_true(edit.is_rich())
    assert_equal(edit.anchor, 5)
    assert_equal(edit.focus, 5)


def test_replace_keeps_mask_and_clear_empties() raises:
    var edit = RichEdit("x").rich_on()
    edit.allow_color(True)
    edit.clear()
    assert_equal(edit.text, "")
    assert_equal(edit.anchor, 0)
    assert_false(edit.is_pristine())
    assert_true(edit.is_rich())
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS | COLOR_MARK_BIT)


def test_from_parts_is_rich_caret_at_end_and_pads_blocks() raises:
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Heading, 2))
    var edit = RichEdit.from_parts(String("a\nb\nc"), List[MarkRange](), blocks)
    assert_true(edit.is_rich())
    assert_equal(edit.anchor, 5)
    assert_equal(edit.focus, 5)
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS)
    var dense = edit.blocks_dense()
    assert_equal(len(dense), 3)
    assert_true(dense[0].kind == BlockKind.Heading)
    assert_equal(dense[0].level, 2)
    assert_true(dense[2].kind == BlockKind.Paragraph)


def test_from_parts_color_mark_turns_color_on() raises:
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 1, Mark(MARK_COLOR, String("#d93025"))))
    var edit = RichEdit.from_parts(String("ab"), marks^, List[Block]())
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS | COLOR_MARK_BIT)
    assert_equal(len(edit.marks), 1)


def test_from_parts_without_color_keeps_color_off() raises:
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 1, Mark(MARK_COLOR, String("#d93025"))))
    var edit = RichEdit.from_parts(String("ab"), List[MarkRange](), List[Block]())
    assert_equal(edit.effective_allowed_marks(), DEFAULT_ALLOWED_MARKS)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
