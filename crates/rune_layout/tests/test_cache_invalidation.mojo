# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/cache_invalidation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cache invalidation tests (upstream cache_invalidation.rs, 5 tests; step 60.2). Ported: 1 of 5.

Ported: `negative_parent_size_recomputes_child_boxes_and_nan_baseline_keeps_content_size`. The
upstream leaf closure that returns its own `LayoutOutput` (overflow rect and a NaN first baseline)
is an erased `LeafLayout` passed down to the store; it counts its calls through an `ArcPointer`
cell. `def_leaf`'s 10x10 measure is not needed: every leaf it would size has a definite size.
Not ported, with reasons:
- `compact_cache_disambiguates_known_vs_negative_avail_non_finite_and_signed_parent_sizes`: needs the
  standalone `CompactCache` / `CacheOverflowPool` / `NO_OVERFLOW` API with `pool.live_count()`
  (upstream cache/pool.rs); the port's `LayoutCache` keeps finals per slot and has no cold-final pool.
- `pre_mutated_slot_without_ancestors_propagates_dirty_on_next_commit_in_flex_and_uniform_grid`,
  `unrelated_hidden_subtree_and_subtree_layout_preserve_sibling_uniform_grid_incremental_fast_path`,
  `subtree_layout_partial_flatten_avoids_sibling_grid_and_invalidates_ancestor_and_nested`: need
  `last_computed_nodes`, `compute_subtree_layout`, partial commits and the uniform-grid incremental
  fast path driven by the store (steps 60.11, 60.12, 60.16).
"""
from std.memory import ArcPointer, bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, Sz, Rc, ASz, AvailableSpace, asz_max_content
from rune_layout.length import Len
from rune_layout.types import FlexDirection, LayoutOutput
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafLayout
from rune_layout.solver import compute_layout


struct Calls(Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def run_parent(mut store: LayoutStore, parent: SlotId) -> Int:
    var calls = ArcPointer(Calls())

    def leaf(c: LeafCall) {var calls} -> Optional[LayoutOutput]:
        if c.has_ctx and c.ctx == 1:
            calls[].n += 1
            return LayoutOutput.from_sizes_and_baselines(
                Sz(20.0, 10.0), Rc(0.0, 85.0, 0.0, 42.0), Opt.of(bitcast[DType.float32](UInt32(0xFFC0_0007)))
            )
        return None

    store.set_leaf_layout(LeafLayout(leaf))
    compute_layout(store, parent, asz_max_content())
    store.clear_leaf_layout()
    return calls[].n


def test_negative_parent_size_recomputes_child_boxes_and_nan_baseline_keeps_content_size() raises:
    # `positive -> negative -> positive` `parent_size` must never leave stale child boxes from the
    # negative pass behind a cached final entry from the first positive pass.
    var st = LayoutStore()
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_size(Len.percent(1.0), Len.length(40.0))
    var child_s = LayoutStyle.rune_base(FlexDirection.Row)
    child_s.set_size(Len.percent(0.5), Len.length(20.0))

    st.begin_commit()
    var cm = st.begin_children()
    var cr = st.sync_node(2, 1, child_s^, False, 0, False, cm, False)
    var child = cr.slot
    var rm = st.begin_children()
    st.push_child(child)
    var root = st.sync_node(1, 0, root_s^, False, 0, False, rm, cr.changed).slot
    st.end_commit(root)

    compute_layout(st, root, ASz(AvailableSpace.definite(100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 50.0)
    assert_true(st.has_cached_layout(root))

    compute_layout(st, root, ASz(AvailableSpace.definite(-100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 0.0)
    assert_false(st.has_cached_layout(root))

    compute_layout(st, root, ASz(AvailableSpace.definite(100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 50.0)

    # `Some(NaN)` first baseline from a leaf keeps `content_size()` overflow metadata and yields
    # `None` on both cold and warm passes, so the parent's `first_baseline` matches.
    var bst = LayoutStore()
    var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
    var item_s = LayoutStyle.rune_base(FlexDirection.Row)
    item_s.set_size(Len.length(20.0), Len.length(10.0))

    bst.begin_commit()
    var m1 = bst.begin_children()
    var r1 = bst.sync_node(11, 1, item_s.copy(), True, 1, False, m1, False)
    var leaf = r1.slot
    var m2 = bst.begin_children()
    var r2 = bst.sync_node(12, 2, item_s^, False, 0, False, m2, False)
    var sib = r2.slot
    var pm = bst.begin_children()
    bst.push_child(leaf)
    bst.push_child(sib)
    var parent = bst.sync_node(10, 0, parent_s^, False, 0, False, pm, r1.changed or r2.changed).slot
    bst.end_commit(parent)

    assert_true(run_parent(bst, parent) >= 1)
    assert_true(bst.has_cached_layout(leaf))
    var cs = bst.content_size(leaf)
    assert_equal(cs.width, 85.0)
    assert_equal(cs.height, 42.0)
    assert_false(bst.first_baseline(leaf).s)
    var cold_parent_bl = bst.first_baseline(parent)
    assert_true(cold_parent_bl.s)
    assert_equal(cold_parent_bl.v, 10.0)

    var anc = List[SlotId]()
    anc.append(parent)
    bst.mark_dirty_and_ancestors(sib, anc)
    assert_equal(run_parent(bst, parent), 0, "leaf must hit cache on warm pass")
    var warm = bst.first_baseline(parent)
    assert_true(warm.s == cold_parent_bl.s and warm.v == cold_parent_bl.v, "cold vs warm baseline parity")
    var cs2 = bst.content_size(leaf)
    assert_equal(cs2.width, 85.0)
    assert_equal(cs2.height, 42.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
