# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/index_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sort helper test (index_tests.rs `sparse_sort_helpers_preserve_order_duplicates_and_key_ties`, whole test).
The Rust test calls `sparse::sort_*` directly; here they are the functions of rune_motion.sparse_sort."""
from std.testing import assert_equal, TestSuite
from rune_motion.sparse_sort import sort_u32, sort_slots_by_order, sort_slots_by_u64_keys


def _u32(vals: List[Int]) -> List[UInt32]:
    var out = List[UInt32]()
    for v in vals:
        out.append(UInt32(v))
    return out^


def _u64(vals: List[Int]) -> List[UInt64]:
    var out = List[UInt64]()
    for v in vals:
        out.append(UInt64(v))
    return out^


def _eq(got: List[UInt32], want: List[Int]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(Int(got[i]), want[i])


def test_sparse_sort_helpers_preserve_order_duplicates_and_key_ties() raises:
    var empty = List[UInt32]()
    sort_u32(empty)
    assert_equal(len(empty), 0)
    var one = _u32([7])
    sort_u32(one)
    _eq(one, [7])
    var sorted_u32 = _u32([1, 2, 2, 5])
    sort_u32(sorted_u32)
    _eq(sorted_u32, [1, 2, 2, 5])
    var unsorted_u32 = _u32([5, 1, 2, 1])
    sort_u32(unsorted_u32)
    _eq(unsorted_u32, [1, 1, 2, 5])

    # Identity bijection: both sorted fast path and unsorted identity-skip path.
    var id_order = _u32([0, 1, 2, 3, 4])
    var id_sorted = _u32([0, 2, 2, 4])
    sort_slots_by_order(id_sorted, id_order, id_order)
    _eq(id_sorted, [0, 2, 2, 4])
    var id_unsorted = _u32([4, 1, 3, 1, 0])
    sort_slots_by_order(id_unsorted, id_order, id_order)
    _eq(id_unsorted, [0, 1, 1, 3, 4])

    # Non-identity bijection: order = [3, 0, 4, 1, 2].
    var order = _u32([3, 0, 4, 1, 2])
    var order_pos = _u32([1, 3, 4, 0, 2])
    sort_slots_by_order(empty, order_pos, order)
    var single_slot = _u32([2])
    sort_slots_by_order(single_slot, order_pos, order)
    _eq(single_slot, [2])
    var perm_sorted = _u32([3, 0, 0, 4, 2])
    sort_slots_by_order(perm_sorted, order_pos, order)
    _eq(perm_sorted, [3, 0, 0, 4, 2])
    var perm_unsorted = _u32([2, 4, 1, 3, 0, 4])
    sort_slots_by_order(perm_unsorted, order_pos, order)
    _eq(perm_unsorted, [3, 0, 4, 4, 1, 2])

    # `sort_slots_by_u64_keys` breaks equal-key ties by ascending slot index (inline and heap sizes).
    var keys_small = _u64([10, 5, 10, 5, 20])
    var tie_inline = _u32([3, 1, 2, 0, 0, 4])
    sort_slots_by_u64_keys(tie_inline, keys_small)
    _eq(tie_inline, [1, 3, 0, 0, 2, 4])
    var sorted_inline = _u32([1, 3, 0, 0, 2, 4])
    sort_slots_by_u64_keys(sorted_inline, keys_small)
    _eq(sorted_inline, [1, 3, 0, 0, 2, 4])

    var keys_big = List[UInt64]()
    for i in range(48):
        keys_big.append(UInt64(i // 4))
    var heap_slots = List[UInt32]()
    for i in range(47, -1, -1):
        heap_slots.append(UInt32(i))
    sort_slots_by_u64_keys(heap_slots, keys_big)
    var expected_heap = List[Int]()
    for i in range(48):
        expected_heap.append(i)
    _eq(heap_slots, expected_heap)
    sort_slots_by_u64_keys(heap_slots, keys_big)
    _eq(heap_slots, expected_heap)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
