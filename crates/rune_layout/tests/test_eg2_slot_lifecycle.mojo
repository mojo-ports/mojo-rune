# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/eg2_slot_lifecycle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Slot lifecycle tests for `LayoutStore` (upstream eg2_slot_lifecycle.rs, 11 tests). All 11 are ported:
none of them uses threads, unwinding or GPU.

Mapping notes:
- Upstream `finish_flatten` also retires the slots that the commit did not visit. Here
  `finish_flatten` only ends the flatten phase, so these tests call `finish` (= `end_commit`) where the
  upstream test calls `finish_flatten`.
- Upstream `LayoutEngine` is not ported; the tests use `LayoutStore`.
- Upstream closures passed to `compact_*` / `trim_*` become return values: the remap table, and the
  `(old, new)` pairs for `compact_slots_with_remap`.
- Upstream `box_written_slots()` is `box_written_words()` here (the store's field has that name).
- Upstream `bit_eq` is `box_bit_eq` (rune_layout.store.slot).
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.math import abs
from rune_layout.geom import asz_max_content
from rune_layout.types import FlexDirection, BoxLayout
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, NO_SLOT
from rune_layout.store.slot import box_bit_eq
from rune_layout.solver import compute_layout
from rune_layout.testkit import fixed_style


def _sync(mut st: LayoutStore, key: UInt64, node_idx: UInt32, var style: LayoutStyle) -> Tuple[SlotId, Bool]:
    """A childless `sync_node` (upstream `begin_children` + `sync_node(.., None, false, m, false)`)."""
    var m = st.begin_children()
    var r = st.sync_node(key, node_idx, style^, False, UInt64(0), False, m, False)
    return (r.slot, r.changed)


def _sync_kids(
    mut st: LayoutStore, key: UInt64, node_idx: UInt32, var style: LayoutStyle, kids: List[SlotId], children_dirty: Bool
) -> SlotId:
    var m = st.begin_children()
    for k in kids:
        st.push_child(k)
    var r = st.sync_node(key, node_idx, style^, False, UInt64(0), False, m, children_dirty)
    return r.slot


def _key_slot(st: LayoutStore, key: UInt64) -> UInt32:
    """The slot bound to `key`, or `NO_SLOT` (upstream `slot_of_key(key) == None`)."""
    var r = st.slot_of_key(key)
    if r:
        return r.value().id
    return NO_SLOT


def _node(st: LayoutStore, key: UInt64) -> Int:
    """`mounted_node_index(key)`, or -1 for None."""
    var r = st.mounted_node_index(key)
    if r:
        return r.value()
    return -1


def _finish(mut st: LayoutStore):
    """Upstream `finish_flatten`: ends the commit and retires every unvisited slot."""
    var root = SlotId(NO_SLOT)
    st.end_commit(root)


def _fixed(w: Float32, h: Float32) -> LayoutStyle:
    return fixed_style(w, h)


def test_alloc_slot_for_key_reuses_existing_and_supports_key_zero_and_sparse() raises:
    var st = LayoutStore()
    assert_equal(st.slot_len(), 0)
    assert_equal(_key_slot(st, 0), NO_SLOT)
    assert_equal(_key_slot(st, 10), NO_SLOT)

    var s0 = st.alloc_slot_for_key(0).id
    var s1 = st.alloc_slot_for_key(10).id
    var s2 = st.alloc_slot_for_key(1_000_000).id
    assert_true(s0 != s1)
    assert_true(s1 != s2)
    assert_true(s0 != s2)
    assert_equal(st.slot_len(), 3)
    assert_equal(st.live_count(), 3)
    assert_equal(st.resident_count(), 3)

    assert_equal(st.alloc_slot_for_key(0).id, s0)
    assert_equal(st.alloc_slot_for_key(10).id, s1)
    assert_equal(st.alloc_slot_for_key(1_000_000).id, s2)
    assert_equal(_key_slot(st, 0), s0)
    assert_equal(_key_slot(st, 10), s1)
    assert_equal(_key_slot(st, 1_000_000), s2)
    assert_equal(_key_slot(st, 99), NO_SLOT)


def test_alloc_slot_for_key_recycles_freed_slot_and_preserves_commit_invariants() raises:
    var st = LayoutStore()
    var s1 = st.alloc_slot_for_key(1).id
    var s2 = st.alloc_slot_for_key(2).id
    var s3 = st.alloc_slot_for_key(3).id
    assert_equal(st.slot_len(), 3)

    # Drop key 2 via a normal commit so its slot enters the free list.
    st.begin_commit()
    var r1 = _sync(st, 1, 0, _fixed(20.0, 10.0))
    assert_equal(r1[0].id, s1)
    assert_true(r1[1])
    var r3 = _sync(st, 3, 1, _fixed(30.0, 10.0))
    assert_equal(r3[0].id, s3)
    _finish(st)

    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_equal(st.live_count(), 2)

    # Allocating key 4 reuses freed slot `s2` without growing `slot_len`.
    var s4 = st.alloc_slot_for_key(4).id
    assert_equal(s4, s2)
    assert_equal(st.slot_len(), 3)
    assert_equal(_key_slot(st, 4), s2)
    assert_equal(st.live_count(), 3)


def test_exiting_slot_survives_commits_trim_and_compaction_with_box_intact() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _sync(st, 1, 0, _fixed(10.0, 10.0))[0]
    var s2 = _sync(st, 2, 1, _fixed(25.0, 15.0))[0]
    var s3 = _sync(st, 3, 2, _fixed(42.0, 18.0))[0]
    var root = _sync_kids(st, 100, 3, _fixed(200.0, 100.0), [s1, s2, s3], True)
    _finish(st)
    compute_layout(st, root, asz_max_content())
    var saved_box = st.box_layout(s3)
    assert_true(abs(saved_box.w - 42.0) < 1e-3)

    # Out-of-bounds mark is a no-op.
    st.mark_slot_exiting(SlotId(999))
    assert_false(st.is_slot_exiting(SlotId(999)))

    # Mark s3 exiting (idempotent on repeat call) and drop s2.
    st.mark_slot_exiting(s3)
    st.mark_slot_exiting(s3)
    assert_true(st.is_slot_exiting(s3))
    assert_equal(st.exiting_count(), 1)
    assert_equal(st.live_count(), 3)
    assert_equal(st.resident_count(), 4)
    assert_false(Bool(st.mounted_style(3, s3)))
    assert_equal(_node(st, 3), -1)
    assert_false(st.has_cached_layout(s3))
    assert_true(box_bit_eq(st.box_layout(s3), saved_box))

    # Drop s2 and root in the next commit; s3 remains EXITING (never freed as UNMOUNTED).
    st.begin_commit()
    var s1_again = _sync(st, 1, 0, _fixed(10.0, 10.0))[0]
    assert_equal(s1_again.id, s1.id)
    _finish(st)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_true(st.is_slot_exiting(s3))
    assert_equal(st.live_count(), 1)
    assert_equal(st.resident_count(), 2)

    # Marking a freed slot exiting must remain a no-op.
    st.mark_slot_exiting(s2)
    assert_false(st.is_slot_exiting(s2))
    assert_equal(st.exiting_count(), 1)

    # `trim_in_place` must not truncate the trailing EXITING slot.
    st.trim_in_place(True)
    assert_true(st.is_slot_exiting(s3))
    assert_equal(_key_slot(st, 3), s3.id)

    # Compaction keeps both mounted `s1` (at 0) and exiting `s3` (moved from 2 -> 1).
    var moves = st.compact_slots_with_remap()
    assert_equal(len(moves), 1)
    assert_equal(moves[0][0], s3.id)
    assert_equal(moves[0][1], 1)
    assert_equal(st.slot_len(), 2)
    assert_equal(_key_slot(st, 1), 0)
    assert_equal(_key_slot(st, 3), 1)
    assert_true(st.is_slot_exiting(SlotId(1)))
    assert_false(st.is_slot_exiting(s3))
    assert_equal(st.exiting_count(), 1)
    assert_equal(st.live_count(), 1)
    assert_true(box_bit_eq(st.box_layout(SlotId(1)), saved_box))

    # Re-syncing the exiting key restores it to mounted and clears exiting state.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    var resurrected = _sync(st, 3, 1, LayoutStyle())
    assert_equal(resurrected[0].id, 1)
    assert_true(resurrected[1])
    _finish(st)
    assert_false(st.is_slot_exiting(SlotId(1)))
    assert_equal(st.exiting_count(), 0)
    assert_equal(st.live_count(), 2)


def test_partial_commit_abort_restores_exiting_state_and_alloc() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _sync(st, 1, 0, _fixed(12.0, 12.0))[0]
    _finish(st)

    var dirty = List[SlotId]()
    dirty.append(s1)
    st.begin_partial_commit(dirty)
    st.mark_slot_exiting(s1)
    var s2 = st.alloc_slot_for_key(2)
    assert_equal(s2.id, 1)
    assert_true(st.is_slot_exiting(s1))
    assert_equal(st.exiting_count(), 1)
    st.abort_partial_commit()

    assert_false(st.is_slot_exiting(s1))
    assert_equal(st.exiting_count(), 0)
    assert_equal(_key_slot(st, 1), s1.id)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_equal(st.slot_len(), 1)
    assert_equal(st.live_count(), 1)


def test_compact_slots_with_remap_reports_exact_moves_and_empty_noop() raises:
    var st = LayoutStore()
    var moves0 = st.compact_slots_with_remap()
    assert_equal(len(moves0), 0)

    # Allocate keys 1..=5 at slots 0..=4, then drop keys 2 and 4.
    var orig = List[UInt32]()
    st.begin_commit()
    for i in range(5):
        var r = _sync(st, UInt64(i + 1), UInt32(i), _fixed(10.0, 10.0))
        orig.append(r[0].id)
    _finish(st)

    st.begin_commit()
    var keep = List[UInt64]()
    keep.append(1)
    keep.append(3)
    keep.append(5)
    for ni in range(len(keep)):
        _ = _sync(st, keep[ni], UInt32(ni), _fixed(10.0, 10.0))
    _finish(st)

    var moves = st.compact_slots_with_remap()
    assert_equal(len(moves), 2)
    assert_equal(moves[0][0], orig[2])
    assert_equal(moves[0][1], 1)
    assert_equal(moves[1][0], orig[4])
    assert_equal(moves[1][1], 2)
    assert_equal(st.slot_len(), 3)
    assert_equal(_key_slot(st, 1), 0)
    assert_equal(_key_slot(st, 3), 1)
    assert_equal(_key_slot(st, 5), 2)

    # Second compaction emits zero moves when already dense in key order.
    var moves2 = st.compact_slots_with_remap()
    assert_equal(len(moves2), 0)


def test_release_exiting_slots_frees_exiting_and_ignores_non_exiting_or_empty() raises:
    var st = LayoutStore()
    # Empty list on an empty store is a no-op.
    st.release_exiting_slots(List[Tuple[UInt64, SlotId]]())
    assert_equal(st.exiting_count(), 0)
    assert_equal(st.resident_count(), 0)

    st.begin_commit()
    var s0 = _sync(st, 0, 0, _fixed(10.0, 10.0))[0]
    var s1 = _sync(st, 1, 1, _fixed(10.0, 10.0))[0]
    var s2 = _sync(st, 2, 2, _fixed(10.0, 10.0))[0]
    var s3 = _sync(st, 3, 3, _fixed(10.0, 10.0))[0]
    _finish(st)

    st.mark_slot_exiting(s0)
    st.mark_slot_exiting(s2)
    assert_equal(st.exiting_count(), 2)
    assert_equal(st.live_count(), 2)
    assert_equal(st.resident_count(), 4)

    # Empty list when exiting slots exist leaves everything untouched.
    st.release_exiting_slots(List[Tuple[UInt64, SlotId]]())
    assert_equal(st.exiting_count(), 2)

    # Live slot, mismatched key, out-of-bounds slot, and duplicates are safely ignored.
    var items = List[Tuple[UInt64, SlotId]]()
    items.append((UInt64(1), s1))
    items.append((UInt64(999), s2))
    items.append((UInt64(2), SlotId(999)))
    items.append((UInt64(0), s0))
    items.append((UInt64(2), s2))
    items.append((UInt64(2), s2))
    items.append((UInt64(0), s0))
    st.release_exiting_slots(items)
    assert_equal(st.exiting_count(), 0)
    assert_equal(st.live_count(), 2)
    assert_equal(st.resident_count(), 2)
    assert_equal(_key_slot(st, 0), NO_SLOT)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_equal(_key_slot(st, 1), s1.id)
    assert_equal(_key_slot(st, 3), s3.id)
    assert_false(st.is_slot_exiting(s0))
    assert_false(st.is_slot_exiting(s2))

    # Re-allocating new keys recycles the released slots without growing `slot_len`.
    var r1 = st.alloc_slot_for_key(10).id
    var r2 = st.alloc_slot_for_key(11).id
    assert_equal(st.slot_len(), 4)
    assert_true(r1 != r2)
    assert_true(r1 == s0.id or r1 == s2.id)
    assert_true(r2 == s0.id or r2 == s2.id)
    assert_equal(st.live_count(), 4)


def test_alloc_slot_for_key_under_partial_flattening_abort_and_commit() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _sync(st, 1, 0, _fixed(10.0, 10.0))[0]
    var s2 = _sync(st, 2, 1, _fixed(10.0, 10.0))[0]
    var s3 = _sync(st, 3, 2, _fixed(10.0, 10.0))[0]
    _finish(st)

    # Free s2 so the partial commit exercises both recycled and newly appended slots.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    _ = _sync(st, 3, 2, _fixed(10.0, 10.0))
    _finish(st)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_equal(st.live_count(), 2)

    # Abort rolls back both recycled and fresh allocations.
    var dirty = List[SlotId]()
    dirty.append(s1)
    st.begin_partial_commit(dirty)
    var a20 = st.alloc_slot_for_key(20)
    var a21 = st.alloc_slot_for_key(21)
    assert_equal(a20.id, s2.id)
    assert_equal(a21.id, 3)
    assert_equal(_node(st, 20), Int(a20.id))
    assert_equal(_node(st, 21), Int(a21.id))
    st.abort_partial_commit()
    assert_equal(_key_slot(st, 20), NO_SLOT)
    assert_equal(_key_slot(st, 21), NO_SLOT)
    assert_equal(st.slot_len(), 3)
    assert_equal(st.live_count(), 2)
    assert_equal(_key_slot(st, 1), s1.id)
    assert_equal(_key_slot(st, 3), s3.id)

    # Commit flushes deferred live slots so the next full commit sweeps them without asserting.
    st.begin_partial_commit(dirty)
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    var c30 = st.alloc_slot_for_key(30)
    var c31 = st.alloc_slot_for_key(31)
    var c32 = st.alloc_slot_for_key(32)
    assert_equal(c30.id, s2.id)
    st.mark_slot_exiting(c32)
    st.finish_partial_commit()
    assert_equal(st.live_count(), 4)
    assert_equal(st.exiting_count(), 1)
    assert_equal(_key_slot(st, 30), c30.id)
    assert_equal(_key_slot(st, 31), c31.id)

    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    _finish(st)
    assert_equal(_key_slot(st, 1), s1.id)
    assert_equal(_key_slot(st, 30), NO_SLOT)
    assert_equal(_key_slot(st, 31), NO_SLOT)
    assert_true(st.is_slot_exiting(c32))
    assert_equal(st.live_count(), 1)
    assert_equal(st.exiting_count(), 1)


def test_compact_and_trim_with_remap_table_fire_without_parked_and_preserve_exiting() raises:
    var st = LayoutStore()
    var dummy = SlotId(NO_SLOT)
    var empty_table = st.compact_with_remap_table(dummy, True)
    assert_equal(len(empty_table), 0)

    st.begin_commit()
    var s1 = _sync(st, 1, 10, _fixed(10.0, 10.0))[0]
    var s2 = _sync(st, 2, 11, _fixed(10.0, 10.0))[0]
    var s3 = _sync(st, 3, 12, _fixed(33.0, 14.0))[0]
    var s4 = _sync(st, 4, 13, _fixed(10.0, 10.0))[0]
    _finish(st)
    st.mark_slot_exiting(s3)

    st.begin_commit()
    _ = _sync(st, 1, 10, _fixed(10.0, 10.0))
    _ = _sync(st, 4, 13, _fixed(10.0, 10.0))
    _finish(st)
    assert_equal(st.parked_count(), 0)
    assert_equal(st.staged_parked_count(), 0)
    assert_equal(_key_slot(st, 2), NO_SLOT)

    # Compact with `remap_mounted_node_idx = true` and zero parked slots.
    var root = s4
    var table = st.compact_with_remap_table(root, True)
    assert_equal(len(table), 4)
    assert_equal(st.slot_len(), 3)
    assert_equal(table[Int(s1.id)], 0)
    assert_equal(table[Int(s2.id)], NO_SLOT)
    assert_equal(table[Int(s3.id)], 1)
    assert_equal(table[Int(s4.id)], 2)
    assert_equal(root.id, 2)
    assert_true(st.is_slot_exiting(SlotId(1)))
    assert_equal(st.exiting_count(), 1)
    assert_equal(_node(st, 1), 0)
    assert_equal(_node(st, 4), 2)
    assert_equal(_node(st, 3), -1)

    # Compact with `remap_mounted_node_idx = false` keeps the legacy `node_idx`.
    st.set_node_idx(SlotId(0), 42)
    var table2 = st.compact_with_remap_table(dummy, False)
    assert_equal(len(table2), 3)
    assert_equal(_node(st, 1), 42)

    # Inflate then drop to trigger `trim_with_remap_table` compaction with 0 parked slots.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    for k in range(100, 300):
        _ = _sync(st, UInt64(k), UInt32(k), _fixed(5.0, 5.0))
    _finish(st)

    st.begin_commit()
    _ = _sync(st, 1, 77, _fixed(10.0, 10.0))
    _finish(st)

    var trim_root = SlotId(NO_SLOT)
    var trim_table = st.trim_with_remap_table(True, trim_root, True)
    var has_dropped = False
    for v in trim_table:
        if v == NO_SLOT:
            has_dropped = True
    assert_true(has_dropped)
    assert_equal(st.slot_len(), 2)
    assert_equal(_node(st, 1), 0)
    assert_true(st.is_slot_exiting(SlotId(1)))

    # Dropping all remaining slots and trimming notifies truncation to 0.
    st.begin_commit()
    _finish(st)
    var release = List[Tuple[UInt64, SlotId]]()
    release.append((UInt64(3), SlotId(1)))
    st.release_exiting_slots(release)
    assert_equal(st.resident_count(), 0)
    var old_len = st.slot_len()
    assert_true(old_len > 0)
    var trim_root2 = SlotId(NO_SLOT)
    var table3 = st.trim_with_remap_table(True, trim_root2, True)
    assert_equal(len(table3), old_len)
    for v in table3:
        assert_equal(v, NO_SLOT)
    assert_equal(st.slot_len(), 0)


def test_stage_unvisited_retire_abort_and_commit_semantics() raises:
    var st = LayoutStore()
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    _ = _sync(st, 2, 1, _fixed(20.0, 20.0))
    _ = _sync(st, 3, 2, _fixed(30.0, 30.0))
    var s4 = _sync(st, 4, 3, _fixed(40.0, 40.0))[0]
    _finish(st)

    # Free s3 and mark s4 exiting.
    st.mark_slot_exiting(s4)
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    _ = _sync(st, 2, 1, _fixed(20.0, 20.0))
    _finish(st)
    assert_equal(_key_slot(st, 3), NO_SLOT)
    assert_equal(st.slot_len(), 4)
    assert_equal(st.exiting_count(), 1)
    assert_equal(st.live_count(), 2)

    # Start full commit: keep s1, omit s2, recycle s3 for key 5, append key 6, resurrect s4,
    # and mark s1 exiting, then stage and abort.
    st.begin_commit()
    var s1 = _key_slot(st, 1)
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    var s5 = st.alloc_slot_for_key(5)
    var s6 = st.alloc_slot_for_key(6)
    assert_equal(s5.id, 2)
    assert_equal(s6.id, 4)
    _ = _sync(st, 4, 3, _fixed(40.0, 40.0))
    assert_equal(st.exiting_count(), 0)
    st.mark_slot_exiting(SlotId(s1))
    assert_equal(st.exiting_count(), 1)

    st.stage_unvisited_retire()
    # Staged retirement has not freed s2 yet.
    assert_equal(_key_slot(st, 2), 1)

    st.abort_full_commit()
    assert_equal(_key_slot(st, 5), NO_SLOT)
    assert_equal(_key_slot(st, 6), NO_SLOT)
    assert_equal(st.slot_len(), 4)
    assert_equal(_node(st, 1), Int(s1))
    assert_equal(_node(st, 2), 1)
    assert_true(st.is_slot_exiting(s4))
    assert_equal(st.exiting_count(), 1)
    assert_equal(st.live_count(), 2)
    assert_equal(st.resident_count(), 3)

    # Resurrecting an exiting slot and re-marking it exiting before abort must not free it.
    st.begin_commit()
    _ = _sync(st, 4, 3, _fixed(40.0, 40.0))
    st.mark_slot_exiting(s4)
    st.abort_full_commit()
    assert_true(st.is_slot_exiting(s4))
    assert_equal(_key_slot(st, 4), s4.id)
    assert_equal(st.exiting_count(), 1)
    assert_equal(st.live_count(), 2)

    # Now stage and commit retirement of s2; matches `finish_flatten` semantics.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    st.stage_unvisited_retire()
    assert_equal(_key_slot(st, 2), 1)
    st.commit_staged_retire()
    assert_equal(_key_slot(st, 1), s1)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_true(st.is_slot_exiting(s4))
    assert_equal(st.live_count(), 1)
    assert_equal(st.resident_count(), 2)

    # Duplicate finish remains an idempotent no-op.
    _finish(st)
    assert_equal(st.live_count(), 1)
    assert_equal(st.resident_count(), 2)


def test_reuse_and_unpark_slots_identity_preserve_slot_indices() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _sync(st, 1, 0, _fixed(10.0, 10.0))[0]
    _ = _sync(st, 2, 1, _fixed(20.0, 20.0))
    var s3 = _sync(st, 3, 2, _fixed(30.0, 30.0))[0]
    var s4 = _sync(st, 4, 3, _fixed(40.0, 40.0))[0]
    _finish(st)

    # Drop key 2 (leaving a hole at slot 1) and park keys 3 and 4.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    var park = List[SlotId]()
    park.append(s3)
    park.append(s4)
    st.stage_park_slots(park)
    _finish(st)
    st.commit_staged_park_slots(park)
    assert_equal(_key_slot(st, 2), NO_SLOT)
    assert_equal(st.parked_count(), 2)

    # Unpark in reverse order with identity indices (slot 1 remains free).
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(10.0, 10.0))
    var empty = List[SlotId]()
    st.unpark_slots_identity(empty)
    var unpark = List[SlotId]()
    unpark.append(s4)
    unpark.append(s3)
    st.unpark_slots_identity(unpark)
    _finish(st)
    assert_equal(st.parked_count(), 0)
    assert_equal(_node(st, 3), Int(s3.id))
    assert_equal(_node(st, 4), Int(s4.id))

    # Reuse in arbitrary sparse order with identity indices.
    st.begin_commit()
    var none = List[SlotId]()
    st.reuse_slots_identity(none)
    var reuse = List[SlotId]()
    reuse.append(s4)
    reuse.append(s1)
    reuse.append(s3)
    st.reuse_slots_identity(reuse)
    _finish(st)
    assert_equal(_node(st, 1), Int(s1.id))
    assert_equal(_node(st, 3), Int(s3.id))
    assert_equal(_node(st, 4), Int(s4.id))


def test_abort_full_commit_and_restore_and_clear_prev_boxes_restore_geometry() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _sync(st, 1, 0, _fixed(10.0, 10.0))[0]
    var s2 = _sync(st, 2, 1, _fixed(20.0, 20.0))[0]
    var root = _sync_kids(st, 100, 2, LayoutStyle.rune_base(FlexDirection.Row), [s1, s2], False)
    _finish(st)
    compute_layout(st, root, asz_max_content())
    st.clear_box_written()
    var b_root = st.box_layout(root)
    var b1 = st.box_layout(s1)
    var b2 = st.box_layout(s2)

    # Standalone relayout rollback via `restore_and_clear_prev_boxes`.
    var anc = List[SlotId]()
    anc.append(root)
    st.set_style_and_mark_ancestors(s1, _fixed(77.0, 33.0), anc)
    compute_layout(st, root, asz_max_content())
    assert_false(box_bit_eq(st.box_layout(s1), b1))
    assert_true(st.is_box_written(s1))
    var words = st.box_written_words()
    var w = words[Int(s1.id) >> 6]
    assert_true((w & (UInt64(1) << UInt64(Int(s1.id) & 63))) != 0)
    st.restore_and_clear_prev_boxes()
    assert_true(box_bit_eq(st.box_layout(s1), b1))
    assert_true(box_bit_eq(st.box_layout(root), b_root))
    assert_false(st.has_any_box_written())
    for ww in st.box_written_words():
        assert_equal(ww, 0)

    # Full-commit abort with no appended tail slots restores mutated boxes and clears staged retire.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(99.0, 50.0))
    var kids2 = List[SlotId]()
    kids2.append(s1)
    _ = _sync_kids(st, 100, 2, LayoutStyle.rune_base(FlexDirection.Row), kids2, False)
    st.stage_unvisited_retire()
    var staged = st.staged_retire_slots()
    assert_equal(len(staged), 1)
    assert_equal(staged[0], s2.id)
    compute_layout(st, root, asz_max_content())
    assert_false(box_bit_eq(st.box_layout(s1), b1))
    st.abort_full_commit()
    assert_equal(len(st.staged_retire_slots()), 0)
    assert_true(box_bit_eq(st.box_layout(s1), b1))
    assert_true(box_bit_eq(st.box_layout(s2), b2))
    assert_true(box_bit_eq(st.box_layout(root), b_root))
    assert_false(st.has_any_box_written())

    # Full-commit abort with an appended tail slot truncates the tail and restores pre-existing boxes.
    st.begin_commit()
    _ = _sync(st, 1, 0, _fixed(44.0, 22.0))
    var s3 = _sync(st, 3, 3, _fixed(5.0, 5.0))[0]
    var kids3 = List[SlotId]()
    kids3.append(s1)
    kids3.append(s3)
    _ = _sync_kids(st, 100, 2, LayoutStyle.rune_base(FlexDirection.Row), kids3, False)
    st.stage_unvisited_retire()
    var staged3 = st.staged_retire_slots()
    assert_equal(len(staged3), 1)
    assert_equal(staged3[0], s2.id)
    compute_layout(st, root, asz_max_content())
    assert_false(box_bit_eq(st.box_layout(s1), b1))
    st.abort_full_commit()
    assert_equal(st.slot_len(), 3)
    assert_equal(len(st.staged_retire_slots()), 0)
    assert_true(box_bit_eq(st.box_layout(s1), b1))
    assert_true(box_bit_eq(st.box_layout(s2), b2))
    assert_true(box_bit_eq(st.box_layout(root), b_root))
    assert_false(st.has_any_box_written())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
