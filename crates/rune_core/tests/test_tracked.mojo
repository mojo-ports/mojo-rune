# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked_tests.rs (portable subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Excluded upstream (thread rule, Selector, panic, Drop-order): tracked_drop_at_thread_exit...,
# tracked_operations_during_tls_teardown..., tracked_create_drop_10k_cycles..., tracked_untouched_drop...,
# tracked_slot_reuse_aba..., tracked_ids_are_unique... (Tracked::default/from/clone), tracked_cross_thread_drop...,
# tracked_cross_thread_writes..., tracked_token_works_with_derived_cache, derived_get_eq_reuses_rc...
# (Selector and panic), tracked_partial_eq... (no `==` on Tracked), and the Drop-order and nested
# parts of tracked_set_equality_cutoff... (Rust Drop of the replaced value and CheckOnDrop/Nested).
from std.collections import List
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.tracked.mod import (
    TrackedState,
    Tracked,
    Reads,
    all_hold_generational,
)
from rune_core.tracked.slab import bucket_of, next_dead_generation, RETIRED_GEN


def test_versions_and_reads_track_writes_and_drops() raises:
    var st = TrackedState()
    var value = Tracked[Int](10, st)
    assert_equal(value.version(st), 0)

    var first = Reads()
    st.begin()
    var seen = value.get(st)
    st.end_frame_into(first)
    assert_equal(seen, 10)
    assert_true(not first.changed(st))

    _ = value.set(20, st)
    assert_equal(value.version(st), 1)
    assert_true(first.changed(st))

    var after_write = Reads()
    st.begin()
    _ = value.get(st)
    st.end_frame_into(after_write)
    assert_true(not after_write.changed(st))

    value.touch(st)
    assert_equal(value.version(st), 2)
    assert_true(after_write.changed(st))

    var before_drop = Reads()
    st.begin()
    _ = value.get(st)
    st.end_frame_into(before_drop)
    assert_true(not before_drop.changed(st))
    var tok = value.token()
    value^.release(st)
    assert_equal(tok.version(st), 3)
    assert_true(before_drop.changed(st))


def test_all_hold_generational_checks_batches_and_detects_single_change() raises:
    var st = TrackedState()
    var none = List[Tuple[UInt64, UInt64]]()
    assert_true(all_hold_generational(st, none))

    var a = Tracked[Int](1, st)
    var b = Tracked[Int](2, st)
    var snap = List[Tuple[UInt64, UInt64]]()
    snap.append((a.key.pack(), a.version(st)))
    snap.append((b.key.pack(), b.version(st)))
    assert_true(all_hold_generational(st, snap))

    _ = a.set(3, st)
    assert_true(not all_hold_generational(st, snap))

    var updated = List[Tuple[UInt64, UInt64]]()
    updated.append((a.key.pack(), a.version(st)))
    updated.append((b.key.pack(), b.version(st)))
    assert_true(all_hold_generational(st, updated))


def test_token_is_copy_pure_and_tracks_writes_touch_and_drop() raises:
    var st = TrackedState()
    var value = Tracked[Int](42, st)
    var other = Tracked[Int](99, st)

    # token(), get_id() and version() never record a read.
    var tok = value.token()
    var copied = tok
    assert_equal(tok.get_id(), value.get_id())
    assert_equal(tok.version(st), 0)
    assert_true(tok.get_id() != other.get_id())

    # record() outside a recording scope is a safe no-op.
    tok.record(st)

    var pure = Reads()
    st.begin()
    _ = tok.version(st)
    st.end_frame_into(pure)
    assert_true(not pure.changed(st), "token/id/version must not record a dependency")

    _ = value.set(43, st)
    assert_equal(tok.version(st), 1)

    var reads = Reads()
    st.begin()
    tok.record(st)
    st.end_frame_into(reads)
    assert_true(not reads.changed(st))

    _ = value.set(44, st)
    assert_true(reads.changed(st))
    assert_equal(tok.version(st), 2)

    var after_write = Reads()
    st.begin()
    copied.record(st)
    st.end_frame_into(after_write)
    assert_true(not after_write.changed(st))
    value.touch(st)
    assert_true(after_write.changed(st))
    assert_equal(tok.version(st), 3)

    var before_drop = Reads()
    st.begin()
    tok.record(st)
    st.end_frame_into(before_drop)
    assert_true(not before_drop.changed(st))
    value^.release(st)
    assert_equal(tok.version(st), 4)
    assert_true(before_drop.changed(st))

    # A lingering token for a dropped cell never holds.
    var after_drop = Reads()
    st.begin()
    tok.record(st)
    st.end_frame_into(after_drop)
    assert_true(after_drop.changed(st), "lingering token for a dropped cell must not hold")
    var stale = List[Tuple[UInt64, UInt64]]()
    stale.append((tok.key.pack(), tok.version(st)))
    assert_true(not all_hold_generational(st, stale))
    tok.record(st)


def test_set_equality_cutoff_does_not_record_read() raises:
    var st = TrackedState()
    var count = Tracked[Int](5, st)
    var r1 = Reads()
    st.begin()
    _ = count.get(st)
    st.end_frame_into(r1)
    assert_true(not r1.changed(st))

    # An equal set returns False, does not bump the version and does not invalidate reads.
    assert_true(not count.set(5, st), "equal value must return false")
    assert_equal(count.version(st), 0)
    assert_true(not r1.changed(st), "equal set must not invalidate reads")

    # A distinct set returns True; its comparison must not record a read of the cell.
    var r2 = Reads()
    st.begin()
    var changed = count.set(6, st)
    st.end_frame_into(r2)
    assert_true(changed, "distinct value must return true")
    assert_equal(count.untracked(), 6)
    assert_equal(count.version(st), 1)
    assert_true(r1.changed(st))
    assert_true(not r2.changed(st), "Tracked.set must not record a read")


struct NoEq(Movable):
    var v: UInt32

    def __init__(out self, v: UInt32):
        self.v = v


def test_non_equatable_value_is_usable_and_writes_bump() raises:
    # Upstream: "Non-PartialEq types remain fully usable" (tracked_set_equality_cutoff...).
    var st = TrackedState()
    var opaque = Tracked[NoEq](NoEq(1), st)
    opaque.get_mut(st).v = 2
    assert_equal(opaque.version(st), 1)
    assert_equal(opaque.untracked().v, 2)


def test_slot_bucket_mapping_and_generation_retirement_are_exact() raises:
    var b0 = bucket_of(0)
    assert_equal(b0[0], 0)
    assert_equal(b0[1], 0)
    var b255 = bucket_of(255)
    assert_equal(b255[0], 0)
    assert_equal(b255[1], 255)
    var b256 = bucket_of(256)
    assert_equal(b256[0], 1)
    assert_equal(b256[1], 0)
    var b767 = bucket_of(767)
    assert_equal(b767[0], 1)
    assert_equal(b767[1], 511)
    var b768 = bucket_of(768)
    assert_equal(b768[0], 2)
    assert_equal(b768[1], 0)
    var bmax = bucket_of(0xFFFFFFFF)
    assert_equal(bmax[0], 24)
    assert_equal(bmax[1], 255)

    var d1 = next_dead_generation(1)
    assert_equal(d1[0], 2)
    assert_true(d1[1])
    var d3 = next_dead_generation(3)
    assert_equal(d3[0], 4)
    assert_true(d3[1])
    var dm4 = next_dead_generation(0xFFFFFFFB)
    assert_equal(dm4[0], 0xFFFFFFFC)
    assert_true(dm4[1])
    # The slot retires before its generation can wrap.
    var dm2 = next_dead_generation(0xFFFFFFFD)
    assert_equal(dm2[0], RETIRED_GEN)
    assert_true(not dm2[1])
    var dmax = next_dead_generation(0xFFFFFFFF)
    assert_equal(dmax[0], RETIRED_GEN)
    assert_true(not dmax[1])


def test_id_is_u64_and_crosses_u32_max_without_panicking() raises:
    var st = TrackedState()
    var cell = Tracked[Int](1, st)
    var tok = cell.token()
    assert_equal(cell.get_id(), tok.get_id())

    # Ids advance strictly across the u32 boundary.
    var boundary = UInt64(0xFFFFFFFF)
    st.slab.next_id = boundary - 1
    assert_equal(st.slab.alloc_id(), boundary - 1)
    assert_equal(st.slab.alloc_id(), boundary)
    assert_equal(st.slab.alloc_id(), boundary + 1)
    assert_equal(st.slab.alloc_id(), boundary + 2)
    assert_equal(st.slab.next_id, boundary + 3)


def test_tracked_read_comparison_records_both_operands_with_explicit_state() raises:
    var st = TrackedState()
    var left = Tracked[UInt32](1, st)
    var right = Tracked[UInt32](1, st)
    var unrelated = Tracked[UInt32](99, st)

    var equal_reads = Reads()
    st.begin()
    var same = left.get(st) == right.get(st)
    st.end_frame_into(equal_reads)
    assert_true(same)
    assert_true(not equal_reads.changed(st))
    assert_true(unrelated.set(100, st))
    assert_true(not equal_reads.changed(st))
    assert_true(left.set(2, st))
    assert_true(equal_reads.changed(st))

    var unequal_reads = Reads()
    st.begin()
    var unequal = left.get(st) != right.get(st)
    st.end_frame_into(unequal_reads)
    assert_true(unequal)
    assert_true(not unequal_reads.changed(st))
    assert_true(right.set(2, st))
    assert_true(unequal_reads.changed(st))


def test_tracked_clone_is_independent_and_ids_remain_unique_on_recycled_slots() raises:
    var st = TrackedState()
    var source = Tracked[UInt32](7, st)
    var source_id = source.get_id()
    var source_slot = source.key.slot
    var clone_reads = Reads()
    st.begin()
    var cloned = source.clone(st)
    st.end_frame_into(clone_reads)
    assert_equal(cloned.untracked(), 7)
    assert_true(cloned.get_id() != source_id)
    assert_equal(cloned.version(st), 0)
    assert_true(not clone_reads.changed(st))

    assert_true(source.set(8, st))
    assert_true(clone_reads.changed(st))
    assert_equal(cloned.untracked(), 7)
    var clone_id = cloned.get_id()
    source^.release(st)
    var replacement = Tracked[UInt32](9, st)
    assert_true(replacement.get_id() != source_id)
    assert_true(replacement.get_id() != clone_id)
    assert_true(replacement.key.slot == source_slot)
    cloned^.release(st)
    replacement^.release(st)


def test_create_drop_churn_reuses_slots_and_keeps_ids_monotonic() raises:
    var st = TrackedState()
    var seed = Tracked[UInt32](0, st)
    var first_slot = seed.key.slot
    var previous_id = seed.get_id()
    var previous_token = seed.token()
    seed^.release(st)

    for i in range(10_000):
        var cell = Tracked[UInt32](UInt32(i), st)
        assert_true(cell.key.slot == first_slot)
        assert_equal(cell.version(st), 0)
        var token = cell.token()
        assert_true(cell.get_id() > previous_id)
        assert_true(token.get_id() != previous_token.get_id())
        assert_true(cell.set(UInt32(i) + 1, st))
        assert_equal(cell.version(st), 1)
        previous_id = cell.get_id()
        previous_token = token
        cell^.release(st)

    var seen_slots = List[UInt32]()
    for round in range(1_000):
        var batch = List[Tracked[UInt32]]()
        for j in range(16):
            var cell = Tracked[UInt32](UInt32(round * 16 + j), st)
            batch.append(cell^)
        for i in range(len(batch)):
            var slot = batch[i].key.slot
            var found = False
            for seen in seen_slots:
                if seen == slot:
                    found = True
            if not found:
                seen_slots.append(slot)
        while len(batch) > 0:
            var cell = batch.pop()
            cell^.release(st)
    assert_equal(len(seen_slots), 16)
    assert_true(st.slab.allocated_slot_buckets() <= 8)


def test_untouched_drop_and_high_slot_reuse_stay_bounded() raises:
    var st = TrackedState()
    var seed = Tracked[UInt32](0, st)
    var first_slot = seed.key.slot
    seed^.release(st)
    for i in range(10_000):
        var cell = Tracked[UInt32](UInt32(i), st)
        assert_true(cell.key.slot == first_slot)
        assert_equal(cell.version(st), 0)
        cell^.release(st)

    var held = List[Tracked[UInt32]]()
    for i in range(2048):
        var cell = Tracked[UInt32](UInt32(i), st)
        held.append(cell^)
    var high = Tracked[UInt32](0, st)
    var high_slot = high.key.slot
    assert_true(high_slot >= 2048)
    assert_true(high.set(42, st))
    assert_equal(high.version(st), 1)
    high^.release(st)
    var reused = Tracked[UInt32](7, st)
    assert_true(reused.key.slot == high_slot)
    assert_equal(reused.version(st), 0)
    reused^.release(st)
    while len(held) > 0:
        var cell = held.pop()
        cell^.release(st)


def test_recycled_slot_aba_invalidates_snapshots_and_tokens() raises:
    var st = TrackedState()
    var first = Tracked[UInt32](10, st)
    var slot = first.key.slot
    var first_id = first.get_id()
    var stale_token = first.token()
    var reads_zero = Reads()
    st.begin()
    var _ = first.get(st)
    st.end_frame_into(reads_zero)

    assert_true(first.set(20, st))
    assert_true(first.set(30, st))
    assert_equal(first.version(st), 2)
    var reads_two = Reads()
    st.begin()
    var _ = first.get(st)
    st.end_frame_into(reads_two)
    first^.release(st)
    assert_equal(stale_token.version(st), 3)
    assert_true(reads_zero.changed(st))
    assert_true(reads_two.changed(st))

    var second = Tracked[UInt32](100, st)
    assert_true(second.key.slot == slot)
    assert_true(second.get_id() != first_id)
    assert_equal(stale_token.version(st), 0xFFFFFFFFFFFFFFFF)
    assert_equal(second.version(st), 0)
    var reads_second = Reads()
    st.begin()
    var _ = second.get(st)
    st.end_frame_into(reads_second)
    assert_true(not reads_second.changed(st))
    assert_true(second.set(200, st))
    assert_true(second.set(300, st))
    assert_true(reads_two.changed(st))
    assert_true(reads_second.changed(st))

    st.begin()
    var first_scope = Tracked[UInt32](1, st)
    var scope_slot = first_scope.key.slot
    var scope_id = first_scope.get_id()
    var _ = first_scope.get(st)
    first_scope^.release(st)
    var second_scope = Tracked[UInt32](2, st)
    assert_true(second_scope.key.slot == scope_slot)
    assert_true(second_scope.get_id() != scope_id)
    var _ = second_scope.get(st)
    var generations = st.end_generational()
    assert_equal(len(generations), 2)
    assert_true(not all_hold_generational(st, generations))
    second_scope^.release(st)
    second^.release(st)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
