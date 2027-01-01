# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/hidden_subtree.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hidden-subtree invalidation tests.

Step 60.5 (upstream hidden_subtree.rs, 5 tests). Ported: 2 of 5.
Ported: `hide_parent_relayout_skips_box_written_and_unhide_restores` (flex column, row and wrap roots;
the upstream css-grid and block-layout variants are feature-gated and not ported) and
`restore_prev_boxes_and_nested_hidden_preserve_invariants`.
Not ported: `subtree_solve_reparent_and_partial_commit_invalidate_hidden_cleared` (its first partial-commit abort
leaves a box written: `has_any_box_written()` is true after the abort and a clean relayout, upstream asserts false;
see the note on the store abort path before porting it).
Not ported: `displaced_slot_recycle_warm_splice_under_hidden_ancestor_is_cleared` (needs `rekey_and_reuse_batch`,
`snapshot_parked_slot`, `splice_parked_subtree`, none in the Mojo store yet) and
`partial_commit_abort_clears_hidden_flag_after_descendant_solve_and_parked_release` (needs the closure form of
`stage_park_slots`, which the Mojo store does not take yet).
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import asz_max_content
from rune_layout.types import FlexDirection, FlexWrap, BoxLayout
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, SyncResult
from rune_layout.store.slot import box_bit_eq
from rune_layout.solver import compute_layout
from rune_layout.subtree import compute_subtree_layout
from rune_layout.testkit import px


def _fixed(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _approx(a: Float32, b: Float32) raises:
    assert_true(abs(a - b) <= 1e-2, String("expected ", b, ", got ", a))


def _one(a: SlotId) -> List[SlotId]:
    var l = List[SlotId]()
    l.append(a)
    return l^


def _two(a: SlotId, b: SlotId) -> List[SlotId]:
    var l = List[SlotId]()
    l.append(a)
    l.append(b)
    return l^


def _three(a: SlotId, b: SlotId, c: SlotId) -> List[SlotId]:
    var l = List[SlotId]()
    l.append(a)
    l.append(b)
    l.append(c)
    return l^


def _sync_leaf(mut st: LayoutStore, key: UInt64, ni: UInt32, var style: LayoutStyle) -> SyncResult:
    var m = st.begin_children()
    return st.sync_node(key, ni, style^, False, 0, False, m, False)


def _sync_branch(
    mut st: LayoutStore,
    key: UInt64,
    ni: UInt32,
    var style: LayoutStyle,
    children: List[SlotId],
    children_dirty: Bool,
) -> SyncResult:
    var m = st.begin_children()
    for i in range(len(children)):
        st.push_child(children[i])
    return st.sync_node(key, ni, style^, False, 0, False, m, children_dirty)


def _check_hide_relayout_mutate_unhide(root_style: LayoutStyle) raises:
    var st = LayoutStore()
    var gc_s = _fixed(FlexDirection.Row, 40.0, 20.0)
    var mid_s = _fixed(FlexDirection.Row, 120.0, 60.0)
    var panel_s = _fixed(FlexDirection.Row, 120.0, 60.0)
    var sib_s = _fixed(FlexDirection.Row, 20.0, 10.0)

    st.begin_commit()
    var gc = _sync_leaf(st, 4, 3, gc_s.copy()).slot
    var mid = _sync_branch(st, 3, 2, mid_s.copy(), _one(gc), True).slot
    var panel = _sync_branch(st, 2, 1, panel_s.copy(), _one(mid), True).slot
    var sib = _sync_leaf(st, 5, 4, sib_s.copy()).slot
    var root = _sync_branch(st, 1, 0, root_style.copy(), _two(panel, sib), True).slot
    st.finish_flatten()

    compute_layout(st, root, asz_max_content())
    _approx(st.box_layout(gc).w, 40.0)
    assert_true(st.has_cached_layout(mid))
    assert_true(st.has_cached_layout(gc))

    # Hide `panel`: boxes transition from non-zero to ZERO, so is_box_written is true once.
    st.clear_box_written()
    var hidden_s = panel_s.copy()
    hidden_s.set_hidden(True)
    st.set_style_and_mark_ancestors(panel, hidden_s.copy(), _one(root))
    compute_layout(st, root, asz_max_content())
    for slot in [panel, mid, gc]:
        assert_true(box_bit_eq(st.box_layout(slot), BoxLayout.zero()))
        assert_true(st.is_box_written(slot))
    assert_false(st.has_cached_layout(mid))
    assert_false(st.has_cached_layout(gc))

    # Parent relayout after resizing a visible sibling keeps hidden nodes box-clean.
    st.clear_box_written()
    sib_s.set_width(px(80.0))
    st.set_style_and_mark_ancestors(sib, sib_s.copy(), _one(root))
    compute_layout(st, root, asz_max_content())
    for slot in [panel, mid, gc]:
        assert_true(box_bit_eq(st.box_layout(slot), BoxLayout.zero()))
        assert_false(st.is_box_written(slot))
    assert_true(st.is_box_written(sib))

    # Clean parent relayout with unchanged sizes leaves has_any_box_written() false.
    st.clear_box_written()
    st.clear_slot_cache(root)
    compute_layout(st, root, asz_max_content())
    assert_false(st.has_any_box_written())

    # Mutate a descendant while hidden via sync_node, then relayout parent.
    st.clear_box_written()
    var gc_wide = _fixed(FlexDirection.Row, 90.0, 30.0)
    st.begin_commit()
    var r_gc2 = _sync_leaf(st, 4, 3, gc_wide.copy())
    assert_equal(r_gc2.slot.idx(), gc.idx())
    assert_true(r_gc2.changed)
    var r_mid2 = _sync_branch(st, 3, 2, mid_s.copy(), _one(r_gc2.slot), r_gc2.changed)
    var r_panel2 = _sync_branch(st, 2, 1, hidden_s.copy(), _one(r_mid2.slot), r_mid2.changed)
    var r_sib2 = _sync_leaf(st, 5, 4, sib_s.copy())
    var r_root2 = _sync_branch(
        st, 1, 0, root_style.copy(), _two(r_panel2.slot, r_sib2.slot), r_panel2.changed or r_sib2.changed
    )
    st.finish_flatten()
    assert_equal(r_root2.slot.idx(), root.idx())
    compute_layout(st, root, asz_max_content())
    for slot in [panel, mid, gc]:
        assert_true(box_bit_eq(st.box_layout(slot), BoxLayout.zero()))
        assert_false(st.is_box_written(slot))

    # Subsequent commit reusing the hidden subtree keeps is_box_written false across relayout.
    st.clear_box_written()
    st.begin_commit()
    st.reuse_slot(gc, 3)
    st.reuse_slot(mid, 2)
    st.reuse_slot(panel, 1)
    sib_s.set_width(px(60.0))
    var r_sib3 = _sync_leaf(st, 5, 4, sib_s.copy())
    var r_root3 = _sync_branch(st, 1, 0, root_style.copy(), _two(panel, r_sib3.slot), r_sib3.changed)
    st.finish_flatten()
    assert_equal(r_root3.slot.idx(), root.idx())
    compute_layout(st, root, asz_max_content())
    for slot in [panel, mid, gc]:
        assert_false(st.is_box_written(slot))

    # Unhide `panel`: mutated descendant geometry restores accurately.
    st.clear_box_written()
    st.begin_commit()
    var r_gc4 = _sync_leaf(st, 4, 3, gc_wide.copy())
    var r_mid4 = _sync_branch(st, 3, 2, mid_s.copy(), _one(r_gc4.slot), r_gc4.changed)
    var r_panel4 = _sync_branch(st, 2, 1, panel_s.copy(), _one(r_mid4.slot), r_mid4.changed)
    var r_sib4 = _sync_leaf(st, 5, 4, sib_s.copy())
    var r_root4 = _sync_branch(
        st, 1, 0, root_style.copy(), _two(r_panel4.slot, r_sib4.slot), r_panel4.changed or r_sib4.changed
    )
    st.finish_flatten()
    assert_equal(r_root4.slot.idx(), root.idx())
    compute_layout(st, root, asz_max_content())
    _approx(st.box_layout(gc).w, 90.0)
    _approx(st.box_layout(gc).h, 30.0)
    assert_true(st.is_box_written(gc))


def test_hide_parent_relayout_skips_box_written_and_unhide_restores() raises:
    _check_hide_relayout_mutate_unhide(_fixed(FlexDirection.Column, 400.0, 200.0))
    _check_hide_relayout_mutate_unhide(_fixed(FlexDirection.Row, 400.0, 200.0))
    var wrap = _fixed(FlexDirection.Row, 400.0, 200.0)
    wrap.set_flex_wrap(FlexWrap.Wrap)
    _check_hide_relayout_mutate_unhide(wrap)


def test_restore_prev_boxes_and_nested_hidden_preserve_invariants() raises:
    var st = LayoutStore()
    var gc_s = _fixed(FlexDirection.Row, 40.0, 20.0)
    var inner_s = _fixed(FlexDirection.Row, 60.0, 30.0)
    var mid_s = _fixed(FlexDirection.Row, 100.0, 50.0)
    var outer_s = _fixed(FlexDirection.Row, 120.0, 60.0)
    var root_s = _fixed(FlexDirection.Column, 300.0, 200.0)

    st.begin_commit()
    var gc = _sync_leaf(st, 5, 4, gc_s.copy()).slot
    var inner = _sync_branch(st, 4, 3, inner_s.copy(), _one(gc), True).slot
    var mid = _sync_branch(st, 3, 2, mid_s.copy(), _one(inner), True).slot
    var outer = _sync_branch(st, 2, 1, outer_s.copy(), _one(mid), True).slot
    var root = _sync_branch(st, 1, 0, root_s.copy(), _one(outer), True).slot
    st.finish_flatten()

    compute_layout(st, root, asz_max_content())
    _approx(st.box_layout(gc).w, 40.0)

    # Hide `outer`, then roll back boxes via restore_prev_boxes; re-solving zeroes `gc` again.
    var outer_hidden = outer_s.copy()
    outer_hidden.set_hidden(True)
    st.clear_box_written()
    st.set_style_and_mark_ancestors(outer, outer_hidden.copy(), _one(root))
    compute_layout(st, root, asz_max_content())
    assert_true(box_bit_eq(st.box_layout(gc), BoxLayout.zero()))
    st.restore_prev_boxes()
    _approx(st.box_layout(gc).w, 40.0)
    st.clear_slot_cache(root)
    compute_layout(st, root, asz_max_content())
    assert_true(box_bit_eq(st.box_layout(gc), BoxLayout.zero()))

    # Nested hidden: hide `inner`, unhide `outer`, re-hide `outer` without dirtying inner/gc.
    var inner_hidden = inner_s.copy()
    inner_hidden.set_hidden(True)
    st.set_style_and_mark_ancestors(inner, inner_hidden.copy(), _three(mid, outer, root))
    st.clear_slot_cache(root)
    compute_layout(st, root, asz_max_content())
    assert_true(box_bit_eq(st.box_layout(gc), BoxLayout.zero()))

    st.clear_box_written()
    st.set_style_and_mark_ancestors(outer, outer_s.copy(), _one(root))
    compute_layout(st, root, asz_max_content())
    _approx(st.box_layout(mid).w, 100.0)
    assert_true(box_bit_eq(st.box_layout(inner), BoxLayout.zero()))
    assert_true(box_bit_eq(st.box_layout(gc), BoxLayout.zero()))
    assert_false(st.is_box_written(inner))
    assert_false(st.is_box_written(gc))

    st.clear_box_written()
    st.set_style_and_mark_ancestors(outer, outer_hidden.copy(), _one(root))
    compute_layout(st, root, asz_max_content())
    assert_true(box_bit_eq(st.box_layout(mid), BoxLayout.zero()))
    assert_false(st.has_cached_layout(mid))
    assert_true(box_bit_eq(st.box_layout(gc), BoxLayout.zero()))
    assert_false(st.is_box_written(inner))
    assert_false(st.is_box_written(gc))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
