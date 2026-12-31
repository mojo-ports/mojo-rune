# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/batch/scroll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the scroll-only batch application (`apply_scroll_batch`)."""

from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_runtime.a11y.batch.scroll import (
    AkNode,
    IdNode,
    ScrollBatch,
    ScrollLongField,
    ScrollScroller,
    ScrollSticky,
    ScrollTree,
    OptRect,
    OptAffine,
    apply_scroll_batch,
)
from rune_runtime.shared_types_90_2 import LocalAffine, LocalRect


def _node(children: List[UInt64], x: Float64) -> AkNode:
    var n = AkNode()
    n.children = children.copy()
    n.set_bounds(LocalRect(x, 0.0, 10.0, 10.0))
    return n^


def test_unknown_scroller_is_skipped() raises:
    var tree = ScrollTree()
    var scrollers = List[ScrollScroller]()
    scrollers.append(ScrollScroller(7, _node(List[UInt64](), 1.0), 0, False, List[IdNode](), 3))
    var batch = ScrollBatch(7, 1, scrollers^, List[ScrollSticky](), List[ScrollLongField]())
    var out = List[IdNode]()
    var ch = apply_scroll_batch(batch^, tree, out, True)
    assert_equal(len(tree.nodes), 0)
    assert_equal(len(out), 0)
    assert_false(ch.structure)


def test_scroller_bounds_change_marks_moved_and_emits() raises:
    var tree = ScrollTree()
    _ = tree.upsert(7, _node(List[UInt64](), 1.0), 1, 1, False)
    var scrollers = List[ScrollScroller]()
    scrollers.append(ScrollScroller(7, _node(List[UInt64](), 5.0), 0, False, List[IdNode](), 9))
    var batch = ScrollBatch(7, 2, scrollers^, List[ScrollSticky](), List[ScrollLongField]())
    var out = List[IdNode]()
    var ch = apply_scroll_batch(batch^, tree, out, True)
    assert_true(ch.moved)
    assert_equal(len(out), 1)
    assert_equal(out[0].id, 7)
    assert_equal(tree.nodes[7].print, 9)
    assert_equal(tree.nodes[7].pass_no, 1)


def test_scroller_unchanged_only_sets_print() raises:
    var tree = ScrollTree()
    _ = tree.upsert(7, _node(List[UInt64](), 1.0), 1, 1, False)
    var scrollers = List[ScrollScroller]()
    scrollers.append(ScrollScroller(7, _node(List[UInt64](), 1.0), 0, False, List[IdNode](), 4))
    var batch = ScrollBatch(7, 2, scrollers^, List[ScrollSticky](), List[ScrollLongField]())
    var out = List[IdNode]()
    var ch = apply_scroll_batch(batch^, tree, out, True)
    assert_false(ch.moved)
    assert_equal(len(out), 0)
    assert_equal(tree.nodes[7].print, 4)


def test_sticky_bounds_only_without_text() raises:
    var tree = ScrollTree()
    _ = tree.upsert(3, _node(List[UInt64](), 0.0), 1, 1, False)
    var sticky = List[ScrollSticky]()
    sticky.append(
        ScrollSticky(
            3,
            _node(List[UInt64](), 0.0),
            OptRect(True, LocalRect(2.0, 2.0, 10.0, 10.0)),
            OptAffine(False, LocalAffine(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)),
            0,
            False,
            False,
            False,
            List[IdNode](),
            6,
            False,
        )
    )
    var batch = ScrollBatch(3, 2, List[ScrollScroller](), sticky^, List[ScrollLongField]())
    var out = List[IdNode]()
    var ch = apply_scroll_batch(batch^, tree, out, True)
    assert_true(ch.moved)
    assert_equal(tree.nodes[3].node.bounds.x, 2.0)
    assert_equal(tree.nodes[3].print, 6)


def test_long_field_removes_stale_children() raises:
    var tree = ScrollTree()
    var box_kids = List[UInt64]()
    box_kids.append(20)
    box_kids.append(21)
    _ = tree.upsert(10, _node(box_kids, 0.0), 1, 1, False)
    _ = tree.upsert(20, _node(List[UInt64](), 0.0), 1, 1, True)
    _ = tree.upsert(21, _node(List[UInt64](), 0.0), 1, 1, True)
    var kept = List[IdNode]()
    var box = AkNode()
    box.children.append(20)
    kept.append(IdNode(10, box^))
    kept.append(IdNode(20, _node(List[UInt64](), 0.0)))
    var longs = List[ScrollLongField]()
    longs.append(ScrollLongField(10, 5, kept^))
    var batch = ScrollBatch(10, 2, List[ScrollScroller](), List[ScrollSticky](), longs^)
    var out = List[IdNode]()
    var ch = apply_scroll_batch(batch^, tree, out, False)
    assert_true(ch.structure)
    assert_false(tree.contains(21))
    assert_true(tree.contains(20))
    assert_equal(len(out), 0)


def test_collect_false_leaves_out_delta_empty() raises:
    var tree = ScrollTree()
    _ = tree.upsert(7, _node(List[UInt64](), 1.0), 1, 1, False)
    var scrollers = List[ScrollScroller]()
    scrollers.append(ScrollScroller(7, _node(List[UInt64](), 5.0), 0, False, List[IdNode](), 9))
    var batch = ScrollBatch(7, 2, scrollers^, List[ScrollSticky](), List[ScrollLongField]())
    var out = List[IdNode]()
    _ = apply_scroll_batch(batch^, tree, out, False)
    assert_equal(len(out), 0)
    assert_equal(tree.nodes[7].node.bounds.x, 5.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
