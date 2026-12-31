# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/slot.rs `#[cfg(test)]`.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream slot.rs inline tests not covered by test_store_slot.mojo.

- `default_style_flags_and_bit_budget`: the cache-bit asserts are ported in
  `test_default_style_cache_bits`; the STYLE_SIMPLE_BOX asserts are in `test_store_slot_meta.mojo`.
  `test_default_style_cache_bits` also checks that the store's own mask derivation agrees with the
  solver's `compute_style_cache_flags` on the same styles.
- `style_flags_stay_synced_across_mutations_aborts_and_compaction`: the mutation, abort and
  compaction sequence is `test_mutations_aborts_compaction`. Every step asserts the per-slot sync
  check `LayoutStore.slot_meta_synced()` (upstream `meta.style_flags == encode(compute_style_flags)`).
  The end of that test shows the check fails when a style is written without its meta.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.length import Len
from rune_layout.solver import compute_style_cache_flags
from rune_layout.store import LayoutStore, SlotId
from rune_layout.store.simple_box import style_flags_mask, style_simple_box_flag
from rune_layout.store.slot import (
    CACHE_IGNORE_PW,
    CACHE_IGNORE_PH,
    CACHE_MAY_CLAMP_PW,
    CHILD_LEN_MASK,
    DEFAULT_STYLE_FLAGS,
    SlotMeta,
    encode_style_flags,
)
from rune_layout.style import LayoutStyle
from rune_layout.testkit import px, pct


def _add_leaf(mut st: LayoutStore, key: UInt64, idx: UInt32, s: LayoutStyle) -> SlotId:
    var mark = st.begin_children()
    return st.sync_node(key, idx, s.copy(), False, 0, False, mark, False).slot


def test_default_style_cache_bits() raises:
    # Layout rule: upstream asserts `size_of::<SlotMeta>() == 8` and `CHILD_LEN_MASK == 4_194_303`. Value form:
    # the two UInt32 words carry child_start and len_and_flags unchanged, and child_len() reads only the
    # 22 child-length bits, so the style flags and dirty bits above them do not leak into it.
    assert_equal(CHILD_LEN_MASK, UInt32(4_194_303))
    var full = SlotMeta(UInt32(7), UInt32(0xFFFF_FFFF))
    assert_equal(full.child_start, UInt32(7))
    assert_equal(full.len_and_flags, UInt32(0xFFFF_FFFF))
    assert_equal(full.child_len(), CHILD_LEN_MASK)
    assert_equal(SlotMeta.empty().child_len(), UInt32(0))
    assert_equal(compute_style_cache_flags(LayoutStyle()), CACHE_IGNORE_PW | CACHE_IGNORE_PH)
    var pct_w = LayoutStyle()
    pct_w.set_width(pct(0.5))
    pct_w.set_max_width(px(200.0))
    pct_w.set_margin_top(8.0)
    var f = compute_style_cache_flags(pct_w)
    assert_true((f & CACHE_MAY_CLAMP_PW) != 0)
    assert_equal(f & CACHE_IGNORE_PW, UInt8(0))
    assert_true((f & CACHE_IGNORE_PH) != 0)
    var pct_h = LayoutStyle()
    pct_h.set_max_height(pct(0.5))
    assert_equal(compute_style_cache_flags(pct_h) & CACHE_IGNORE_PH, UInt8(0))
    var len_h = LayoutStyle()
    len_h.set_max_height(px(50.0))
    assert_true((compute_style_cache_flags(len_h) & CACHE_IGNORE_PH) != 0)

    # The store's mask derivation (SlotMeta style bits) agrees with the solver's cache bits.
    var styles = List[LayoutStyle]()
    styles.append(LayoutStyle())
    var mw = LayoutStyle()
    mw.set_width(pct(0.5))
    mw.set_max_width(px(200.0))
    mw.set_margin_top(8.0)
    styles.append(mw^)
    var mh = LayoutStyle()
    mh.set_max_height(pct(0.5))
    styles.append(mh^)
    var ab = LayoutStyle()
    ab.set_position_absolute()
    ab.set_height(pct(0.5))
    styles.append(ab^)
    for s in styles:
        var want = compute_style_cache_flags(s) | style_simple_box_flag(s)
        assert_equal(style_flags_mask(s), want)
    assert_equal(encode_style_flags(style_flags_mask(LayoutStyle())), DEFAULT_STYLE_FLAGS)


def test_mutations_aborts_compaction() raises:
    var st = LayoutStore()
    var pct_w = LayoutStyle()
    pct_w.set_width(pct(1.0))
    pct_w.set_margin_top(4.0)
    var abs_pct_h = LayoutStyle()
    abs_pct_h.set_position_absolute()
    abs_pct_h.set_height(pct(0.5))
    var bordered = LayoutStyle()
    bordered.set_border(0.0, 0.0, 0.0, 1.0)

    st.begin_commit()
    var a = _add_leaf(st, 1, 0, LayoutStyle())
    var b = _add_leaf(st, 2, 1, pct_w.copy())
    var c = _add_leaf(st, 3, 2, abs_pct_h.copy())
    var m = st.begin_children()
    st.push_child(a)
    st.push_child(b)
    st.push_child(c)
    var _root = st.sync_node(4, 3, LayoutStyle(), False, 0, False, m, False).slot
    st.finish_flatten()
    assert_equal(st.style(b).size().width.is_percent(), True)
    assert_equal(st.style(c).position().is_out_of_flow(), True)
    assert_true(st.slot_meta_synced(), "initial commit")

    # Direct set_style_and_mark_ancestors and restore_style_after_subtree.
    st.set_style_and_mark_ancestors(a, abs_pct_h.copy(), [])
    assert_equal(st.style(a).position().is_out_of_flow(), True)
    assert_true(st.slot_meta_synced(), "set_style_and_mark_ancestors")
    st.restore_style_after_subtree(a, bordered.copy())
    assert_false(st.style(a).position().is_out_of_flow())
    assert_true(st.slot_meta_synced(), "restore_style_after_subtree")

    # Full commit abort (both sync_node and direct set_style_and_mark_ancestors).
    st.begin_commit()
    var _x = _add_leaf(st, 1, 0, LayoutStyle())
    var _y = _add_leaf(st, 5, 4, pct_w.copy())
    st.set_style_and_mark_ancestors(b, abs_pct_h.copy(), [])
    st.abort_full_commit()
    assert_false(st.style(b).position().is_out_of_flow())
    assert_true(st.slot_meta_synced(), "abort_full_commit")

    # Partial commit abort (sync_node + unjournaled direct set_style_and_mark_ancestors).
    var scope = List[SlotId]()
    scope.append(a)
    scope.append(b)
    st.begin_partial_commit(scope)
    var _z = _add_leaf(st, 1, 0, LayoutStyle())
    st.set_style_and_mark_ancestors(b, bordered.copy(), [])
    st.abort_partial_commit()
    assert_equal(st.style(b).size().width.is_percent(), True)
    assert_true(st.slot_meta_synced(), "abort_partial_commit")

    # Compaction with holes.
    st.begin_commit()
    var _w = _add_leaf(st, 3, 0, abs_pct_h.copy())
    st.finish_flatten()
    var _moves = st.compact_slots_with_remap()
    assert_true(st.slot_meta_synced(), "compact_slots_with_remap")

    # The check has teeth: a style written without its meta is reported.
    st.begin_commit()
    var _v = _add_leaf(st, 6, 0, LayoutStyle())
    st.finish_flatten()
    assert_true(st.slot_meta_synced(), "before desync")
    var abs_box = LayoutStyle()
    abs_box.set_position_absolute()
    st.styles[_v.idx()] = abs_box^
    assert_false(st.slot_meta_synced())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
