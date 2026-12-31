# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/{partial,trim}.rs (60.10 shared types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Construction checks for the 60.10 undo journals and capacity checks for `shrink_vec`.

Upstream has no inline tests for these types; the checks cover the empty-state contract and the three
`shrink_vec` branches (idle empty, idle trim to length, active trim to the cap)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.store.shared_types_60_10 import FullCommitUndo, PartialCommitLog, shrink_vec
from rune_layout.store.tables import UNMOUNTED, detailed_grid_info_bytes, key_map_usable_cap, remap_key_map
from rune_layout.store.uniform import UniformGridCache
from rune_layout.types import DetailedGridInfo
from rune_layout.geom import Line


def test_key_map_usable_cap_steps() raises:
    assert_equal(key_map_usable_cap(0), 0)
    assert_equal(key_map_usable_cap(1), 3)
    assert_equal(key_map_usable_cap(3), 3)
    assert_equal(key_map_usable_cap(4), 7)
    assert_equal(key_map_usable_cap(7), 7)
    # cap 8 -> 8 * 8 / 7 = 9 -> 16 buckets -> (16 / 8) * 7 = 14
    assert_equal(key_map_usable_cap(8), 14)


def test_remap_key_map_rekeys_and_drops_unmounted() raises:
    var m = Dict[UInt64, Int]()
    m[0] = 100
    m[1] = 101
    m[2] = 102
    m[9] = 109  # past the end of the remap table: dropped
    var table = List[UInt32]()
    table.append(UNMOUNTED)  # slot 0 unmounted: dropped
    table.append(5)  # slot 1 moves to 5
    table.append(2)  # slot 2 moves to 2
    remap_key_map(m, table)
    assert_equal(len(m), 2)
    assert_equal(m[5], 101)
    assert_equal(m[2], 102)


def test_detailed_grid_info_bytes_counts_capacity() raises:
    var info = DetailedGridInfo()
    var empty_bytes = detailed_grid_info_bytes(info)
    assert_true(empty_bytes >= 0)
    info.columns.positions.reserve(10)
    info.columns.positions.append(Line[Float32](0.0, 1.0))
    assert_true(detailed_grid_info_bytes(info) >= empty_bytes + 10 * 8)


def test_full_commit_undo_starts_empty() raises:
    var f = FullCommitUndo()
    assert_equal(f.saved_meta_len, 0)
    assert_equal(f.saved_curr_children_len, 0)
    assert_false(f.saved_adopted_parked)
    assert_false(f.saved_has_custom_node_idx)
    assert_equal(len(f.state_undo), 0)
    assert_equal(len(f.slot_undo), 0)
    assert_equal(len(f.grid_info_undo), 0)
    assert_equal(len(f.popped_child_frees), 0)


def test_uniform_grid_undo_journals_record_absence() raises:
    var f = FullCommitUndo()
    var p = PartialCommitLog()
    assert_equal(len(f.uniform_grid_undo), 0)
    assert_equal(len(p.uniform_grid_undo), 0)
    # An entry with no prior cache (key was absent before the change) keeps the key and a None value.
    f.uniform_grid_undo.append((UInt64(7), Optional[UniformGridCache]()))
    p.uniform_grid_undo.append((UInt64(9), Optional[UniformGridCache]()))
    assert_equal(len(f.uniform_grid_undo), 1)
    assert_equal(f.uniform_grid_undo[0][0], UInt64(7))
    assert_false(Bool(f.uniform_grid_undo[0][1]))
    assert_equal(p.uniform_grid_undo[0][0], UInt64(9))
    assert_false(Bool(p.uniform_grid_undo[0][1]))


def test_partial_commit_log_starts_empty() raises:
    var p = PartialCommitLog()
    assert_equal(p.saved_commit_gen, 0)
    assert_false(p.commit_gen_wrapped)
    assert_false(Bool(p.saved_reclaim_floor))
    assert_false(Bool(p.saved_zero_key_slot))
    assert_equal(len(p.scope), 0)
    assert_equal(len(p.cache_undo), 0)
    assert_equal(len(p.born_slots), 0)
    assert_true(len(p.reused_free_slots) == 0)


def test_shrink_vec_idle_empty_drops_buffer() raises:
    var v = List[Int]()
    v.reserve(100)
    assert_true(v.capacity() >= 100)
    shrink_vec(v, True, 32)
    assert_equal(len(v), 0)
    assert_equal(v.capacity(), 0)


def test_shrink_vec_idle_trims_to_length() raises:
    var v = List[Int]()
    v.reserve(100)
    v.append(7)
    v.append(8)
    v.append(9)
    shrink_vec(v, True, 32)
    assert_equal(len(v), 3)
    assert_equal(v[0], 7)
    assert_equal(v[2], 9)
    assert_true(v.capacity() >= 3)
    assert_true(v.capacity() < 100)


def test_shrink_vec_active_caps_capacity_and_keeps_elements() raises:
    var v = List[Int]()
    v.reserve(100)
    for i in range(3):
        v.append(i)
    shrink_vec(v, False, 32)
    assert_equal(len(v), 3)
    assert_equal(v[1], 1)
    assert_true(v.capacity() >= 32)
    assert_true(v.capacity() < 100)


def test_full_commit_undo_begin_records_counts_and_empties_journals() raises:
    var f = FullCommitUndo()
    f.popped_child_frees.append((UInt8(1), UInt32(2)))
    f.state_undo.append((UInt32(3), UInt8(4)))
    f.begin(10, 5, 2, 7, True, True)
    assert_equal(f.saved_meta_len, 10)
    assert_equal(f.saved_curr_children_len, 5)
    assert_equal(f.saved_dead_children, 2)
    assert_equal(f.saved_mutated_slots_len, 7)
    assert_true(f.saved_adopted_parked)
    assert_true(f.saved_has_custom_node_idx)
    assert_equal(len(f.popped_child_frees), 0)
    assert_equal(len(f.state_undo), 0)


def test_full_commit_undo_clear_zeroes_counts() raises:
    var f = FullCommitUndo()
    f.begin(10, 5, 2, 7, True, True)
    f.parent_undo.append((UInt32(1), UInt32(2)))
    f.clear()
    assert_equal(f.saved_meta_len, 0)
    assert_equal(f.saved_mutated_slots_len, 0)
    assert_false(f.saved_adopted_parked)
    assert_false(f.saved_has_custom_node_idx)
    assert_equal(len(f.parent_undo), 0)


def test_full_commit_undo_heap_bytes_counts_capacity() raises:
    var f = FullCommitUndo()
    assert_equal(f.heap_bytes(), 0)
    f.parent_undo.reserve(100)
    assert_true(f.heap_bytes() >= 100 * 8)


def test_full_commit_undo_trim_idle_drops_empty_buffers() raises:
    var f = FullCommitUndo()
    f.parent_undo.reserve(100)
    f.trim(True)
    assert_equal(f.parent_undo.capacity(), 0)
    assert_equal(f.heap_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
