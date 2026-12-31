# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/slot.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Slot metadata bit budget and box helpers (upstream slot.rs `default_style_flags_and_bit_budget`, subset).

Status of step 60.9 (upstream slot.rs inline tests, 2 total): 9 subset tests here pass (checked 9 of 9).
0 of 2 upstream tests pass whole. Not ported, with reasons:
- `default_style_flags_and_bit_budget` (part): needs `LayoutStyle::compute_style_flags`, not in
  style.mojo (outside this part's Owns). solver.mojo `compute_style_cache_flags` covers only the
  width, height and cache-ignore bits, not STYLE_SIMPLE_BOX, so the simple-box asserts cannot be ported.
- `style_flags_stay_synced_across_mutations_aborts_and_compaction`: needs LayoutStore
  begin_commit, sync_node, begin_children, push_child, set_style_and_mark_ancestors,
  restore_style_after_subtree, begin_partial_commit, abort_full_commit, abort_partial_commit
  and compact_slots_with_remap (60.11 to 60.16); not in store/mod.mojo.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.store.slot import (
    CACHE_IGNORE_PW,
    CACHE_IGNORE_PH,
    CACHE_MAY_CLAMP_PW,
    STYLE_SIMPLE_BOX,
    DEFAULT_STYLE_FLAGS,
    DEFAULT_STYLE_FLAGS_U8,
    CHILD_LEN_MASK,
    STYLE_FLAGS_MASK,
    HAS_CTX_BIT,
    MUTATED_BIT,
    COMMIT_DIRTY_BIT,
    HIDDEN_CLEARED_BIT,
    SlotMeta,
    encode_style_flags,
    finite_inset_side,
    box_bit_eq,
    ceil_quarter_octave,
)
from std.memory import bitcast
from rune_layout.types import BoxLayout


def test_bit_budget_constants() raises:
    assert_equal(CHILD_LEN_MASK, UInt32((1 << 22) - 1))
    assert_equal(STYLE_FLAGS_MASK, UInt32(0x03C0_0000))
    assert_equal(DEFAULT_STYLE_FLAGS_U8, UInt8(11))
    assert_equal(DEFAULT_STYLE_FLAGS, UInt32(11) << 22)


def test_empty_meta_and_flags() raises:
    var e = SlotMeta.empty()
    assert_equal(e.style_flags(), DEFAULT_STYLE_FLAGS)
    assert_true(e.is_simple_box())
    assert_true(e.ignores_parent_height())
    assert_equal(e.cache_flags(), CACHE_IGNORE_PW | CACHE_IGNORE_PH)
    assert_equal(e.child_len(), UInt32(0))
    assert_false(e.has_context())


def test_encode_style_flags() raises:
    assert_equal(encode_style_flags(UInt8(11)), DEFAULT_STYLE_FLAGS)
    assert_equal(encode_style_flags(UInt8(CACHE_MAY_CLAMP_PW)), UInt32(4) << 22)
    assert_equal(encode_style_flags(UInt8(0xFF)), STYLE_FLAGS_MASK)


def test_child_len_ignores_flag_bits() raises:
    var m = SlotMeta(7, UInt32(1234) | HAS_CTX_BIT | MUTATED_BIT | DEFAULT_STYLE_FLAGS)
    assert_equal(m.child_len(), UInt32(1234))
    assert_true(m.has_context())
    assert_true(m.has_mutated())
    assert_true(m.is_simple_box())


def test_dirty_bits_and_hidden_clear() raises:
    var m = SlotMeta(0, COMMIT_DIRTY_BIT | HIDDEN_CLEARED_BIT)
    assert_true(m.is_commit_dirty())
    assert_true(m.is_hidden_cleared())
    m.clear_hidden_cleared()
    assert_false(m.is_hidden_cleared())
    assert_true(m.is_commit_dirty())


def test_set_style_flags_keeps_other_bits() raises:
    var m = SlotMeta(0, UInt32(5) | HAS_CTX_BIT | DEFAULT_STYLE_FLAGS)
    m.set_style_flags(encode_style_flags(UInt8(CACHE_MAY_CLAMP_PW)))
    assert_equal(m.style_flags(), UInt32(4) << 22)
    assert_equal(m.child_len(), UInt32(5))
    assert_true(m.has_context())


def test_finite_inset_side() raises:
    assert_equal(finite_inset_side(3.0, 2.0), Float32(5.0))
    assert_equal(finite_inset_side(-3.0, 2.0), Float32(2.0))
    assert_equal(finite_inset_side(bitcast[DType.float32](UInt32(0x7FC00000)), 2.0), Float32(2.0))
    assert_equal(finite_inset_side(Float32.max_finite, Float32.max_finite), Float32.max_finite)


def test_box_bit_eq() raises:
    var a = BoxLayout(1.0, 2.0, 3.0, 4.0, 0.0, 0.0, 0.0, 0.0)
    var b = a
    assert_true(box_bit_eq(a, b))
    b.inset_r = -0.0
    assert_false(box_bit_eq(a, b))
    var n = BoxLayout(bitcast[DType.float32](UInt32(0x7FC00000)), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    assert_true(box_bit_eq(n, n))


def test_ceil_quarter_octave() raises:
    assert_equal(ceil_quarter_octave(3), 3)
    assert_equal(ceil_quarter_octave(4), 4)
    assert_equal(ceil_quarter_octave(5), 5)
    assert_equal(ceil_quarter_octave(9), 10)
    assert_equal(ceil_quarter_octave(33), 40)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
