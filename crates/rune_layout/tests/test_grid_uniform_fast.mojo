# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/grid/uniform_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Uniform-grid dirty-state tests (upstream uniform_fast_tests.rs).

Status: 1 of 7 upstream tests ported: `dirty_state_bloom_mask_collisions_and_overflow`. The parity
tests (2 to 4) need the solver's cached uniform path (S8c) and dirty marking (S12). The rollback
tests (5 to 7) need the partial and full commit journals (S9, S13, S14)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.store.uniform import (
    MAX_UNIFORM_GRID_DIRTY,
    UniformDirtyEvent,
    UniformDirtyState,
    UniformDirtyTag,
)


def _expect_slice(state: UniformDirtyState, expected: List[UInt32]) raises:
    """Asserts `dirty_slice()` is `Some(expected)`."""
    var got = state.dirty_slice()
    assert_true(Bool(got))
    var v = got.value().copy()
    assert_equal(len(v), len(expected))
    for i in range(len(expected)):
        assert_equal(v[i], expected[i])


def _expect_none(state: UniformDirtyState) raises:
    assert_false(Bool(state.dirty_slice()))


def test_dirty_state_bloom_mask_collisions_and_overflow() raises:
    var state = UniformDirtyState()
    assert_true(state.all_children_validated())
    _expect_slice(state, List[UInt32]())

    # Mod-64 colliding ordinals (0, 64, 128) must all be retained and deduplicated accurately.
    state.step(UniformDirtyEvent.mark_child(0))
    state.step(UniformDirtyEvent.mark_child(64))
    state.step(UniformDirtyEvent.mark_child(0))
    state.step(UniformDirtyEvent.mark_child(128))
    state.step(UniformDirtyEvent.mark_child(64))
    _expect_slice(state, [UInt32(0), UInt32(64), UInt32(128)])
    assert_false(state.all_children_validated())
    assert_true(state.tag == UniformDirtyTag.Dirty)
    assert_equal(state.len, 3)
    assert_false(state.validated)
    assert_equal(state.mask, UInt64(1))

    # Duplicate MarkChild must clear `validated` so a re-mutated cell is re-checked.
    state.mark_validated()
    assert_true(state.all_children_validated())
    state.step(UniformDirtyEvent.mark_child(64))
    assert_false(state.all_children_validated())
    _expect_slice(state, [UInt32(0), UInt32(64), UInt32(128)])

    # Filling to MAX_UNIFORM_GRID_DIRTY (64) keeps Dirty; duplicates do not overflow; 65th does.
    var full = UniformDirtyState()
    for i in range(MAX_UNIFORM_GRID_DIRTY):
        full.step(UniformDirtyEvent.mark_child(UInt32(i)))
    assert_equal(len(full.dirty_slice().value()), MAX_UNIFORM_GRID_DIRTY)
    for i in range(MAX_UNIFORM_GRID_DIRTY):
        full.step(UniformDirtyEvent.mark_child(UInt32(i)))
    assert_equal(len(full.dirty_slice().value()), MAX_UNIFORM_GRID_DIRTY)
    full.step(UniformDirtyEvent.mark_child(64))
    assert_true(full.tag == UniformDirtyTag.Overflow)
    assert_false(full.all_children_validated())
    _expect_none(full)

    # Prevalidated drops to Overflow on MarkChild (never Dirty) and on Overflow.
    var pre = UniformDirtyState.prevalidated_state()
    assert_true(pre.is_prevalidated())
    assert_true(pre.all_children_validated())
    _expect_none(pre)
    pre.step(UniformDirtyEvent.mark_child(5))
    assert_true(pre.tag == UniformDirtyTag.Overflow)
    pre.mark_validated()
    assert_true(pre.tag == UniformDirtyTag.Prevalidated)
    pre.step(UniformDirtyEvent.overflow())
    assert_true(pre.tag == UniformDirtyTag.Overflow)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
