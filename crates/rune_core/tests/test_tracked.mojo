# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked_tests.rs (portable subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Excluded upstream (thread rule, Selector, panic, Drop-order): tracked_drop_at_thread_exit...,
# tracked_operations_during_tls_teardown..., tracked_create_drop_10k_cycles..., tracked_untouched_drop...,
# tracked_slot_reuse_aba..., tracked_ids_are_unique... (Tracked::default/from/clone), tracked_cross_thread_drop...,
# tracked_cross_thread_writes..., tracked_token_works_with_derived_cache, derived_get_eq_reuses_rc...
# (Selector and panic), tracked_partial_eq... (no `==` on Tracked), and the Drop-order and nested
# parts of tracked_set_equality_cutoff... (Rust Drop of the replaced value and CheckOnDrop/Nested).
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
