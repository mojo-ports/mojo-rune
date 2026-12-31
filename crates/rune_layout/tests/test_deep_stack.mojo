# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/deep_stack.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deep-tree layout tests (upstream deep_stack.rs, 2 tests in 3 functions) for step 60.3.

Ported: the tree shapes, layout values and assertions of both upstream tests (10k-deep flex tree;
2k-deep mixed grid/block/absolute/hidden tree and 2k-deep absolute chain).
The recursive layout path needs more stack than the 8 MiB main thread (the flex tree segfaults on
the main thread at depth 1000; the mixed tree needs about 64 MiB). Each test body therefore runs
on a worker thread created with a large pthread stack (`spawn_with_stack`); the joined result
carries any assertion failure, which is re-raised on the main thread.
Not ported, with reasons:
- The `ThreadId` assertion inside the 10k-deep measure closure: no closure measure in this port.
- The measure closure is replaced by `set_measure_size` (the leaf has a fixed size, so the
  closure is only called for its context count, which is not asserted here).
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import ASz, AvailableSpace, asz_max_content
from rune_layout.length import Len, LenRect, GridTrack
from rune_layout.types import FlexDirection, Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_thread.job import spawn_with_stack


comptime _STACK_BYTES = 1024 * 1024 * 1024


def _ten_thousand_deep_flex_body() raises:
    comptime DEPTH = 10_000
    var st = LayoutStore()
    st.begin_commit()
    var m0 = st.begin_children()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_size(Len.length(10.0), Len.length(5.0))
    var cur = st.sync_node(UInt64(0), UInt32(0), leaf_s^, True, UInt64(1), False, m0, False).slot
    st.set_measure_size(UInt64(1), 10.0, 5.0)
    for d in range(1, DEPTH + 1):
        var m = st.begin_children()
        st.push_child(cur)
        var direction = FlexDirection.Row if d % 2 == 0 else FlexDirection.Column
        var s = LayoutStyle.rune_base(direction)
        if d == DEPTH:
            s.set_padding_all(2.0)
        cur = st.sync_node(UInt64(d), UInt32(d), s^, False, UInt64(0), False, m, False).slot
    st.finish_flatten()

    compute_layout(st, cur, asz_max_content())

    var rl = st.box_layout(cur)
    assert_equal(rl.w, 14.0)
    assert_equal(rl.h, 9.0)


def _nested_grid_block_absolute_hidden_body() raises:
    comptime DEPTH = 2_000
    var st = LayoutStore()
    st.begin_commit()
    var m0 = st.begin_children()
    var leaf = LayoutStyle.rune_base(FlexDirection.Row)
    leaf.set_size(Len.length(20.0), Len.length(10.0))
    var cur = st.sync_node(UInt64(0), UInt32(0), leaf^, False, UInt64(0), False, m0, False).slot
    for d in range(1, DEPTH + 1):
        var m = st.begin_children()
        st.push_child(cur)
        var s = LayoutStyle.rune_base(FlexDirection.Column)
        var phase = d % 3
        if phase == 0:
            var tracks = List[GridTrack]()
            tracks.append(GridTrack.auto())
            s.set_grid_column_tracks(tracks)
        elif phase == 1:
            s.set_display(Display.Block)
        else:
            s.set_size(Len.length(20.0), Len.length(10.0))
        cur = st.sync_node(UInt64(d), UInt32(d), s^, False, UInt64(0), False, m, False).slot
    st.finish_flatten()
    compute_layout(st, cur, asz_max_content())
    var rl = st.box_layout(cur)
    assert_equal(rl.w, 20.0)
    assert_equal(rl.h, 10.0)

    # Hide the entire 2,000-deep tree; the hidden subtree clear must not overflow.
    var hidden_root = st.style(cur)
    hidden_root.set_hidden(True)
    st.set_style_and_mark_ancestors(cur, hidden_root^)
    compute_layout(st, cur, asz_max_content())
    assert_equal(st.box_layout(cur).w, 0.0)


def _nested_absolute_chain_body() raises:
    comptime DEPTH = 2_000
    var st = LayoutStore()
    st.begin_commit()
    var m0 = st.begin_children()
    var cur_s = LayoutStyle.rune_base(FlexDirection.Row)
    cur_s.set_size(Len.length(10.0), Len.length(10.0))
    cur_s.set_absolute_inset(LenRect(Len.length(1.0), Len.auto(), Len.length(1.0), Len.auto()))
    var cur = st.sync_node(UInt64(0), UInt32(0), cur_s^, False, UInt64(0), False, m0, False).slot
    for d in range(1, DEPTH + 1):
        var m = st.begin_children()
        st.push_child(cur)
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_size(Len.length(50.0), Len.length(50.0))
        if d < DEPTH:
            s.set_absolute_inset(LenRect(Len.length(0.0), Len.auto(), Len.length(0.0), Len.auto()))
        cur = st.sync_node(UInt64(d), UInt32(d), s^, False, UInt64(0), False, m, False).slot
    st.finish_flatten()
    compute_layout(st, cur, asz_max_content())
    assert_equal(st.box_layout(cur).w, 50.0)


def test_ten_thousand_deep_flex_tree() raises:
    def job() raises -> Int:
        _ten_thousand_deep_flex_body()
        return 0

    var r = spawn_with_stack(_STACK_BYTES, job).join()
    if not r.ok:
        raise Error(r.error)


def test_deep_nested_grid_and_block_and_absolute_and_hidden() raises:
    def job() raises -> Int:
        _nested_grid_block_absolute_hidden_body()
        return 0

    var r = spawn_with_stack(_STACK_BYTES, job).join()
    if not r.ok:
        raise Error(r.error)


def test_deep_nested_absolute_chain() raises:
    def job() raises -> Int:
        _nested_absolute_chain_body()
        return 0

    var r = spawn_with_stack(_STACK_BYTES, job).join()
    if not r.ok:
        raise Error(r.error)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
