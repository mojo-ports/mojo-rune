# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/residency/heap_tests.rs
# (indexed_min_heap_matches_btreemap_under_random_ops_and_skips). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Random differential test for IndexedMinHeap (part 72.1 remainder).

The Rust test compares the heap with a BTreeMap under 5000 seeded xorshift operations (push, key
update, remove, pop, and pop-with-skip-mask). The model here is a pair of parallel lists; the
smallest key is found by a linear scan, which is the same ordering as BTreeMap's first entry.
"""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_port_rt.`fn` import Fn2
from rune_image.shared_types_72_1 import IndexedMinHeap, LruKey, NO_HEAP

comptime SLOTS: Int = 64


def next_rand(mut state: UInt64) -> UInt64:
    """Rust `next_rand` (xorshift64 with shifts 13, 7, 17)."""
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def record_pos(pos_of: ArcPointer[List[UInt32]], slot: UInt32, pos: UInt32):
    """Rust `set_pos` closure: stores the heap position of `slot` (`NO_HEAP` on removal)."""
    pos_of[][Int(slot)] = pos


def setter(pos_of: ArcPointer[List[UInt32]]) -> Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]]:
    return Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)


def new_pos_table() -> ArcPointer[List[UInt32]]:
    var t = List[UInt32]()
    for _ in range(SLOTS):
        t.append(NO_HEAP)
    return ArcPointer[List[UInt32]](t^)


def model_index(keys: List[LruKey], key: LruKey) -> Int:
    for i in range(len(keys)):
        if keys[i] == key:
            return i
    return -1


def model_del(mut keys: List[LruKey], mut slots: List[UInt32], key: LruKey) raises:
    var i = model_index(keys, key)
    assert_true(i >= 0)
    _ = keys.pop(i)
    _ = slots.pop(i)


def model_min(keys: List[LruKey]) -> Int:
    var best = -1
    for i in range(len(keys)):
        if best < 0 or keys[i].lt(keys[best]):
            best = i
    return best


def assert_heap_invariants(
    heap: IndexedMinHeap,
    pos_of: ArcPointer[List[UInt32]],
    model_keys: List[LruKey],
    model_slots: List[UInt32],
) raises:
    """Rust `assert_heap_invariants`: sizes, back-indices, heap order, membership and the minimum."""
    assert_equal(len(heap.entries), len(model_keys))
    var in_heap = List[Bool]()
    for _ in range(SLOTS):
        in_heap.append(False)
    for idx in range(len(heap.entries)):
        var e = heap.entries[idx]
        assert_equal(pos_of[][Int(e.slot)], UInt32(idx))
        var m = model_index(model_keys, e.key)
        assert_true(m >= 0)
        assert_equal(model_slots[m], e.slot)
        if idx > 0:
            var parent = (idx - 1) // 2
            assert_false(e.key.lt(heap.entries[parent].key))
        in_heap[Int(e.slot)] = True
    for s in range(SLOTS):
        if not in_heap[s]:
            assert_equal(pos_of[][s], NO_HEAP)
    var best = model_min(model_keys)
    if best < 0:
        assert_false(heap.peek_slot().__bool__())
        return
    assert_equal(heap.peek_slot().value(), model_slots[best])


def test_indexed_min_heap_matches_model_under_random_ops_and_skips() raises:
    var pos_of = new_pos_table()
    var heap = IndexedMinHeap()
    var keys = List[LruKey]()
    var mslots = List[UInt32]()
    var has = List[Bool]()
    var slot_keys = List[LruKey]()
    for _ in range(SLOTS):
        has.append(False)
        slot_keys.append(LruKey(0, 0, 0))
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    var clock: UInt64 = 1

    for _ in range(5000):
        var op = next_rand(seed) % 10
        var slot = UInt32(next_rand(seed) % UInt64(SLOTS))
        var si = Int(slot)
        if op < 3:
            clock += 1
            var key = LruKey(clock, UInt64(slot), 7)
            if has[si]:
                model_del(keys, mslots, slot_keys[si])
                keys.append(key)
                mslots.append(slot)
                heap.update_key(pos_of[][si], key, setter(pos_of))
            else:
                keys.append(key)
                mslots.append(slot)
                heap.push(key, slot, setter(pos_of))
                has[si] = True
            slot_keys[si] = key
        elif op < 5:
            if has[si]:
                var touch = next_rand(seed) % (clock + 5)
                var key = LruKey(touch, UInt64(slot), 7)
                model_del(keys, mslots, slot_keys[si])
                keys.append(key)
                mslots.append(slot)
                slot_keys[si] = key
                heap.update_key(pos_of[][si], key, setter(pos_of))
        elif op < 7:
            if has[si]:
                model_del(keys, mslots, slot_keys[si])
                has[si] = False
                heap.remove(pos_of[][si], setter(pos_of))
                assert_equal(pos_of[][si], NO_HEAP)
        elif op < 9:
            var got = heap.pop(setter(pos_of))
            var best = model_min(keys)
            if best < 0:
                assert_false(got.__bool__())
            else:
                assert_true(got.__bool__())
                var e = got.value()
                var want_key = keys[best]
                var want_slot = mslots[best]
                assert_true(e.key == want_key)
                assert_equal(e.slot, want_slot)
                model_del(keys, mslots, want_key)
                has[Int(e.slot)] = False
                assert_equal(pos_of[][Int(e.slot)], NO_HEAP)
        else:
            var skip_mask = next_rand(seed)
            # Rust `model.iter().find(..)`: the smallest key whose slot bit is not set in the mask.
            var want_found = False
            var want_key = LruKey(0, 0, 0)
            var want_slot: UInt32 = 0
            for i in range(len(keys)):
                if ((skip_mask >> UInt64(mslots[i])) & 1) != 0:
                    continue
                if not want_found or keys[i].lt(want_key):
                    want_found = True
                    want_key = keys[i]
                    want_slot = mslots[i]
            var skipped_keys = List[LruKey]()
            var skipped_slots = List[UInt32]()
            var got_found = False
            var got_key = LruKey(0, 0, 0)
            var got_slot: UInt32 = 0
            while True:
                var p = heap.pop(setter(pos_of))
                if not p.__bool__():
                    break
                var e = p.value()
                if ((skip_mask >> UInt64(e.slot)) & 1) != 0:
                    skipped_keys.append(e.key)
                    skipped_slots.append(e.slot)
                else:
                    got_found = True
                    got_key = e.key
                    got_slot = e.slot
                    break
            for i in range(len(skipped_keys)):
                heap.push(skipped_keys[i], skipped_slots[i], setter(pos_of))
            assert_equal(got_found, want_found)
            if want_found:
                assert_true(got_key == want_key)
                assert_equal(got_slot, want_slot)
                model_del(keys, mslots, got_key)
                has[Int(got_slot)] = False
                assert_equal(pos_of[][Int(got_slot)], NO_HEAP)
        assert_heap_invariants(heap, pos_of, keys, mslots)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
