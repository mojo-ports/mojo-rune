# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/rich_tests.rs
# (soft_breaks_can_be_set_on_a_rebuilt_draft, and the soft-break lines of
# clear_history_drops_undo_and_redo_while_keeping_formatting_and_selection).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported here: the to_html assertions (serializer part 46.7) and the marks in
# clear_history (marks arrive in 46.4).
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.blocks import BlockStore
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MarkRange
from rune_edit.rich_document import RichEdit
from rune_edit.soft_breaks import canonical_soft_breaks, is_canonical_soft_breaks, soft_break_valid


def bullets(n: Int) -> List[Block]:
    var out = List[Block]()
    for _ in range(n):
        out.append(Block(BlockKind.Bullet, 0))
    return out^


def test_soft_breaks_on_rebuilt_draft_drop_line_zero_duplicates_and_out_of_range() raises:
    var lines = List[Int]()
    lines.append(5)
    lines.append(1)
    lines.append(0)
    lines.append(1)
    var e = RichEdit.from_parts(String("one\ntwo\nthree"), List[MarkRange](), bullets(3)).with_soft_breaks(lines)
    assert_equal(len(e.soft_breaks), 1)
    assert_equal(e.soft_breaks[0], 1)
    var replacement = List[Int]()
    replacement.append(2)
    e.set_soft_breaks(replacement)
    assert_equal(len(e.soft_breaks), 1)
    assert_equal(e.soft_breaks[0], 2)


def test_soft_break_on_a_rule_or_after_one_is_dropped() raises:
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Rule, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    var lines = List[Int]()
    lines.append(1)
    lines.append(2)
    var e = RichEdit.from_parts(String("\nb\nc"), List[MarkRange](), blocks).with_soft_breaks(lines)
    assert_equal(len(e.soft_breaks), 1)
    assert_equal(e.soft_breaks[0], 2)


def test_replace_text_drops_soft_breaks_and_blocks() raises:
    var lines = List[Int]()
    lines.append(1)
    var e = RichEdit.from_parts(String("one\ntwo"), List[MarkRange](), bullets(2)).with_soft_breaks(lines)
    assert_equal(len(e.soft_breaks), 1)
    e.replace_text(String("fresh"))
    assert_equal(len(e.soft_breaks), 0)
    assert_equal(len(e.blocks_dense()), 1)
    assert_true(e.blocks_dense()[0] == Block(BlockKind.Paragraph, 0))


def test_canonical_soft_breaks_sorts_dedups_and_filters() raises:
    var store = BlockStore()
    store.set_dense(bullets(3))
    var raw = List[Int]()
    raw.append(2)
    raw.append(1)
    raw.append(0)
    raw.append(1)
    raw.append(7)
    assert_true(not is_canonical_soft_breaks(raw, 3, store))
    var canon = canonical_soft_breaks(raw, 3, store)
    assert_equal(len(canon), 2)
    assert_equal(canon[0], 1)
    assert_equal(canon[1], 2)
    assert_true(is_canonical_soft_breaks(canon, 3, store))


def test_soft_break_rule_rule_neighbour_is_invalid() raises:
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Paragraph, 0))
    blocks.append(Block(BlockKind.Rule, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    blocks.append(Block(BlockKind.Paragraph, 0))
    var store = BlockStore()
    store.set_dense(blocks)
    assert_true(not soft_break_valid(1, 4, store))
    assert_true(not soft_break_valid(2, 4, store))
    assert_true(soft_break_valid(3, 4, store))
    assert_true(not soft_break_valid(0, 4, store))
    assert_true(not soft_break_valid(4, 4, store))
    var raw = List[Int]()
    raw.append(1)
    raw.append(2)
    raw.append(3)
    var canon = canonical_soft_breaks(raw, 4, store)
    assert_equal(len(canon), 1)
    assert_equal(canon[0], 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
