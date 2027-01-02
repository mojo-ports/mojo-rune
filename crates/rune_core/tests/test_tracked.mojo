# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked_tests.rs (portable subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Excluded upstream (thread rule, Selector, panic, Drop-order): tracked_operations_during_tls_teardown...,
# tracked_slot_reuse_aba... (Selector and generational-scope parts only), tracked_ids_are_unique...
# (Tracked::default and from; clone and new are ported),
# tracked_cross_thread_writes... (Selector and Send/Sync parts only; the write, touch and
# invalidation checks are ported), derived_get_eq_reuses_rc...
# (Selector and panic), tracked_partial_eq... (no `==` on Tracked), and the Drop-order and nested
# parts of tracked_set_equality_cutoff... (Rust Drop of the replaced value and CheckOnDrop/Nested).
# tracked_cross_thread_drop_invalidates_and_bounds_producer_consumer runs on rune_thread threads.
# Upstream shares global atomic slot versions and keeps reads and LOCAL_FREE per thread; this port
# has one caller-owned TrackedState, so the threads share it behind a Mutex (thread rule) and the
# test checks the same observable results: a drop on another thread invalidates reads and tokens,
# and a two-thread producer-consumer handoff recycles slots with unique ids.
from std.memory.alloc import unsafe_alloc
from std.testing import assert_true, assert_equal, TestSuite
from std.collections import Dict
from rune_thread.job import spawn_job
from rune_thread.key import ThreadKey
from rune_thread.sync import Condvar, Mutex
from rune_core.tracked.mod import (
    TrackedState,
    Tracked,
    Reads,
    all_hold_generational,
)
from rune_core.tracked.slab import bucket_of, next_dead_generation, RETIRED_GEN
from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.mod import Selector
from rune_port_rt.dyn_fn import DynFn1Mut1Raises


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


def test_slot_reuse_aba_invalidates_stale_reads_and_tokens() raises:
    # Upstream: tracked_slot_reuse_aba_invalidates_stale_reads_tokens_and_derived, single-thread
    # part only (slot reuse, id and token distinctness, stale reads and tokens). The Selector and
    # generational-scope parts are not ported here.
    var st = TrackedState()
    var a = Tracked[UInt32](10, st)
    var slot_a = a.key.slot
    var id_a = a.get_id()
    var tok_a = a.token()
    var reads_v0 = Reads()
    st.begin()
    _ = a.get(st)
    st.end_frame_into(reads_v0)

    _ = a.set(20, st)
    _ = a.set(30, st)
    assert_equal(a.version(st), 2)
    var reads_v2 = Reads()
    st.begin()
    _ = a.get(st)
    st.end_frame_into(reads_v2)

    a^.release(st)
    assert_equal(tok_a.version(st), 3, "drop advances lingering token version past last write")
    assert_true(reads_v0.changed(st))
    assert_true(reads_v2.changed(st))

    # Immediate allocation reuses the freed slot with a fresh, never-reused id.
    var b = Tracked[UInt32](100, st)
    assert_equal(b.key.slot, slot_a, "expected immediate local slab slot reuse")
    assert_equal(tok_a.version(st), UInt64(0xFFFFFFFFFFFFFFFF), "recycled slot reports the u64 max sentinel")
    assert_true(b.get_id() != id_a, "Tracked id must never be reused on slot recycling")
    var tok_b = b.token()
    assert_true(tok_a.get_id() != tok_b.get_id(), "TrackedToken id must never be reused")
    assert_true(tok_a.key != tok_b.key, "recycled slot must have a distinct token key")
    assert_equal(b.version(st), 0)

    assert_true(reads_v0.changed(st), "ABA at v0 must invalidate stale reads")
    assert_true(reads_v2.changed(st), "ABA before writes must invalidate stale reads")
    var reads_b0 = Reads()
    st.begin()
    _ = b.get(st)
    st.end_frame_into(reads_b0)
    assert_true(not reads_b0.changed(st))
    _ = b.set(200, st)
    _ = b.set(300, st)
    assert_equal(b.version(st), 2)
    assert_true(reads_v2.changed(st), "ABA with matching slot and write count must still invalidate")
    assert_true(reads_b0.changed(st))

    var reads_b2 = Reads()
    st.begin()
    tok_b.record(st)
    st.end_frame_into(reads_b2)
    assert_true(not reads_b2.changed(st))
    var stale_tok_reads = Reads()
    st.begin()
    tok_a.record(st)
    st.end_frame_into(stale_tok_reads)
    assert_true(stale_tok_reads.changed(st), "lingering token must not alias recycled slot")
    b^.release(st)


def test_ids_are_unique_across_constructors_even_when_slots_recycle() raises:
    # Upstream: tracked_ids_are_unique_across_all_constructors_even_when_slots_recycle. Mojo has no
    # Default or From constructors for Tracked, so new and clone stand in for them.
    var st = TrackedState()
    var a = Tracked[UInt32](1, st)
    var slot = a.key.slot
    var id_new = a.get_id()
    var tok_new = a.token()
    var c = a.clone(st)
    var id_clone = c.get_id()
    c^.release(st)
    a^.release(st)

    var b = Tracked[UInt32](0, st)
    assert_equal(b.key.slot, slot, "new() reuses the freed slab slot")
    var id_reuse = b.get_id()
    var tok_reuse = b.token()
    b^.release(st)

    var d = Tracked[UInt32](9, st)
    assert_equal(d.key.slot, slot, "a second new() reuses the freed slab slot")
    var id_again = d.get_id()
    var tok_again = d.token()

    var ids = Dict[UInt64, Bool]()
    ids[id_new] = True
    ids[id_clone] = True
    ids[id_reuse] = True
    ids[id_again] = True
    assert_equal(len(ids), 4, "all constructors must issue distinct never-reused ids")
    assert_true(tok_new.get_id() != tok_reuse.get_id())
    assert_true(tok_reuse.get_id() != tok_again.get_id())
    d^.release(st)


def test_create_drop_10k_cycles_bounds_slots_and_ids() raises:
    # Upstream: tracked_create_drop_10k_cycles_bounds_tls_versions_and_reuses_slots. The upstream
    # thread only isolates thread-local state; with an explicit TrackedState the body runs here.
    var st = TrackedState()
    var seed = Tracked[UInt32](0, st)
    var first_slot = seed.key.slot
    var prev_id = seed.get_id()
    var prev_tok = seed.token()
    seed^.release(st)

    for i in range(10000):
        var cell = Tracked[UInt32](UInt32(i), st)
        assert_equal(cell.key.slot, first_slot, "single-cell churn reuses local slab slot")
        assert_equal(cell.version(st), 0, "recycled slot starts at version 0")
        var id = cell.get_id()
        var tok = cell.token()
        assert_true(id > prev_id, "Tracked id must stay strictly monotonic and never reuse")
        assert_equal(tok.get_id(), id)
        assert_true(tok.get_id() != prev_tok.get_id(), "token id must never reuse across drop")
        assert_true(tok.key != prev_tok.key, "each reuse mints a distinct generation token")
        assert_true(cell.set(UInt32(i) + 1, st), "a distinct value must bump the cell")
        assert_equal(cell.version(st), 1)
        prev_id = id
        prev_tok = tok
        cell^.release(st)

    var batch_slots = Dict[UInt32, Bool]()
    for round in range(1000):
        var batch = List[Tracked[UInt32]]()
        for j in range(16):
            batch.append(Tracked[UInt32](UInt32(round * 16 + j), st))
        for idx in range(len(batch)):
            batch_slots[batch[idx].key.slot] = True
            batch[idx].touch(st)
        while len(batch) > 0:
            var c = batch.pop()
            c^.release(st)
    assert_equal(len(batch_slots), 16, "16-cell batch churn reuses the same 16 slab slots")
    assert_true(
        st.slab.allocated_slot_buckets() <= 8,
        "global slot buckets stay bounded by peak live cells",
    )


def test_untouched_drop_and_high_slot_stay_bounded() raises:
    # Upstream: tracked_untouched_drop_and_high_slot_stay_bounded. Thread removed as in the test
    # above; the body needs only a fresh TrackedState.
    var st = TrackedState()
    var seed = Tracked[UInt32](0, st)
    var first_slot = seed.key.slot
    seed^.release(st)
    for i in range(10000):
        var cell = Tracked[UInt32](UInt32(i), st)
        assert_equal(cell.key.slot, first_slot)
        assert_equal(cell.version(st), 0)
        cell^.release(st)

    var held = List[Tracked[UInt32]]()
    var high = Tracked[UInt32](0, st)
    while high.key.slot < UInt32(2048):
        held.append(high^)
        high = Tracked[UInt32](0, st)
    var high_slot = high.key.slot
    assert_equal(high.version(st), 0)
    assert_true(high.set(42, st))
    assert_equal(high.version(st), 1)
    high^.release(st)

    var reused = Tracked[UInt32](7, st)
    assert_equal(reused.key.slot, high_slot)
    assert_equal(reused.version(st), 0)
    reused^.release(st)
    while len(held) > 0:
        var c = held.pop()
        c^.release(st)


struct _Handoff(Movable):
    """Shared by the test thread and one worker. Every field after `cv` is guarded by `m`."""

    var m: Mutex
    var cv: Condvar
    var st: TrackedState
    var queue: List[Tracked[UInt32]]  # bounded to one item (upstream sync_channel(1))
    var closed: Bool
    var dropped: Bool
    var release_exit: Bool

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.st = TrackedState()
        self.queue = List[Tracked[UInt32]]()
        self.closed = False
        self.dropped = False
        self.release_exit = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.st = move.st^
        self.queue = move.queue^
        self.closed = move.closed
        self.dropped = move.dropped
        self.release_exit = move.release_exit


def _handoff_at(addr: Int) -> Pointer[_Handoff, MutUntrackedOrigin]:
    return Pointer[_Handoff, MutUntrackedOrigin](unsafe_from_address=addr)


def test_cross_thread_drop_invalidates_and_bounds_producer_consumer() raises:
    var sh = unsafe_alloc[_Handoff](1)
    sh.unsafe_write(_Handoff())
    var addr = Int(sh)

    sh[].m.lock()
    var cell = Tracked[UInt32](10, sh[].st)
    _ = cell.set(11, sh[].st)
    _ = cell.set(12, sh[].st)
    var tok = cell.token()
    var reads = Reads()
    sh[].st.begin()
    _ = cell.get(sh[].st)
    sh[].st.end_frame_into(reads)
    assert_true(not reads.changed(sh[].st))
    sh[].queue.append(cell^)
    sh[].m.unlock()

    # Drop on a different thread, which stays alive until the post-drop version is inspected.
    def dropper() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        var c = h[].queue.pop()
        c^.release(h[].st)
        h[].dropped = True
        h[].cv.notify_all()
        while not h[].release_exit:
            h[].cv.wait(h[].m)
        h[].m.unlock()
        return 0

    var drop_thread = spawn_job(dropper)
    sh[].m.lock()
    while not sh[].dropped:
        sh[].cv.wait(sh[].m)
    assert_true(reads.changed(sh[].st), "cross-thread drop must invalidate recorded reads")
    assert_equal(tok.version(sh[].st), 3, "cross-thread drop advances the version past local writes")
    var after_drop = Reads()
    sh[].st.begin()
    tok.record(sh[].st)
    sh[].st.end_frame_into(after_drop)
    assert_true(after_drop.changed(sh[].st), "lingering token after cross-thread drop must not hold")
    sh[].release_exit = True
    sh[].cv.notify_all()
    sh[].m.unlock()
    var r = drop_thread^.join()
    assert_true(r.ok, r.error)

    # Producer-consumer handoff across two threads stays bounded: slots recycle.
    def consumer() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        while True:
            while len(h[].queue) == 0 and not h[].closed:
                h[].cv.wait(h[].m)
            if len(h[].queue) == 0:
                break
            var item = h[].queue.pop()
            item^.release(h[].st)
            h[].cv.notify_all()
        h[].m.unlock()
        return 0

    var consume_thread = spawn_job(consumer)
    comptime HANDOFFS = 2000
    var seen_slots = Dict[UInt32, Bool]()
    var seen_ids = Dict[UInt64, Bool]()
    for i in range(HANDOFFS):
        sh[].m.lock()
        while len(sh[].queue) >= 1:
            sh[].cv.wait(sh[].m)
        var item = Tracked[UInt32](UInt32(i), sh[].st)
        seen_slots[item.key.slot] = True
        seen_ids[item.get_id()] = True
        sh[].queue.append(item^)
        sh[].cv.notify_all()
        sh[].m.unlock()
    sh[].m.lock()
    sh[].closed = True
    sh[].cv.notify_all()
    sh[].m.unlock()
    var rc = consume_thread^.join()
    assert_true(rc.ok, rc.error)
    assert_equal(len(seen_ids), HANDOFFS, "every Tracked id must be unique")
    assert_true(
        len(seen_slots) < HANDOFFS // 2,
        "producer-consumer handoff must recycle slots across threads",
    )
    sh.unsafe_deinit_pointee()
    sh.unsafe_free()


def _read_front(sh: Pointer[_Handoff, MutUntrackedOrigin], mut reads: Reads):
    """Records a read of the single queued cell. Caller holds `m`."""
    sh[].st.begin()
    var c = sh[].queue.pop()
    _ = c.get(sh[].st)
    sh[].queue.append(c^)
    sh[].st.end_frame_into(reads)


def test_cross_thread_writes_invalidate_reads_and_tokens() raises:
    var sh = unsafe_alloc[_Handoff](1)
    sh.unsafe_write(_Handoff())
    var addr = Int(sh)

    sh[].m.lock()
    sh[].queue.append(Tracked[UInt32](10, sh[].st))
    var tok = sh[].queue[0].token()
    var reads0 = Reads()
    _read_front(sh, reads0)
    assert_true(not reads0.changed(sh[].st))
    sh[].m.unlock()

    # Cross-thread distinct set bumps the version and invalidates readers and the token.
    def set20() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        var c = h[].queue.pop()
        _ = c.set(20, h[].st)
        h[].queue.append(c^)
        h[].m.unlock()
        return 0

    var t1 = spawn_job(set20)
    var r1 = t1^.join()
    assert_true(r1.ok, r1.error)
    sh[].m.lock()
    assert_equal(tok.version(sh[].st), 1)
    assert_true(reads0.changed(sh[].st), "cross-thread set must invalidate Reads")
    var reads1 = Reads()
    _read_front(sh, reads1)
    sh[].m.unlock()

    # Equal cross-thread set does not bump the version or invalidate readers.
    def set20_again() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        var c = h[].queue.pop()
        var changed = c.set(20, h[].st)
        h[].queue.append(c^)
        h[].m.unlock()
        assert_true(not changed, "equal cross-thread set must report no change")
        return 0

    var t2 = spawn_job(set20_again)
    var r2 = t2^.join()
    assert_true(r2.ok, r2.error)
    sh[].m.lock()
    assert_equal(tok.version(sh[].st), 1)
    assert_true(not reads1.changed(sh[].st), "equal cross-thread set must not invalidate")
    sh[].m.unlock()

    # Distinct cross-thread set again invalidates all readers.
    def set30() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        var c = h[].queue.pop()
        var changed = c.set(30, h[].st)
        h[].queue.append(c^)
        h[].m.unlock()
        assert_true(changed, "distinct cross-thread set must report a change")
        return 0

    var t3 = spawn_job(set30)
    var r3 = t3^.join()
    assert_true(r3.ok, r3.error)
    sh[].m.lock()
    assert_equal(tok.version(sh[].st), 2)
    assert_true(reads1.changed(sh[].st), "cross-thread set must invalidate Reads")
    var reads2 = Reads()
    _read_front(sh, reads2)
    sh[].m.unlock()

    # Four threads each touch 64 times under the shared lock: no increment is lost.
    def touch() raises {var addr} -> Int:
        var h = _handoff_at(addr)
        for _ in range(64):
            h[].m.lock()
            var c = h[].queue.pop()
            c.touch(h[].st)
            h[].queue.append(c^)
            h[].m.unlock()
        return 0

    var t4 = spawn_job(touch)
    var t5 = spawn_job(touch)
    var t6 = spawn_job(touch)
    var t7 = spawn_job(touch)
    var r4 = t4^.join()
    var r5 = t5^.join()
    var r6 = t6^.join()
    var r7 = t7^.join()
    assert_true(r4.ok and r5.ok and r6.ok and r7.ok, "touch worker failed")
    sh[].m.lock()
    assert_equal(tok.version(sh[].st), 2 + 4 * 64, "concurrent touches must lose no increments")
    assert_true(reads2.changed(sh[].st), "cross-thread touch must invalidate Reads")
    sh[].m.unlock()

    var tail = sh[].queue.pop()
    tail^.release(sh[].st)
    sh.unsafe_deinit_pointee()
    sh.unsafe_free()


struct _ExitCell(Movable):
    """Value held in a ThreadKey. Its destructor releases the Tracked on the exiting thread,
    under the shared lock (upstream: a thread-local dropped at thread exit)."""

    var addr: Int
    var cell: Tracked[UInt32]

    def __init__(out self, addr: Int, var cell: Tracked[UInt32]):
        self.addr = addr
        self.cell = cell^

    def __init__(out self, *, deinit move: Self):
        self.addr = move.addr
        self.cell = move.cell^

    def __deinit__(deinit self):
        var h = _handoff_at(self.addr)
        h[].m.lock()
        self.cell^.release(h[].st)
        h[].m.unlock()


def test_thread_exit_drop_through_threadkey_invalidates_reads() raises:
    var sh = unsafe_alloc[_Handoff](1)
    sh.unsafe_write(_Handoff())
    var addr = Int(sh)
    var kp = unsafe_alloc[ThreadKey[_ExitCell]](1)
    kp.unsafe_write(ThreadKey[_ExitCell]())
    var kaddr = Int(kp)

    sh[].m.lock()
    sh[].queue.append(Tracked[UInt32](5, sh[].st))
    var tok = sh[].queue[0].token()
    var reads = Reads()
    _read_front(sh, reads)
    assert_true(not reads.changed(sh[].st))
    sh[].m.unlock()

    # The worker moves the cell into its ThreadKey slot and exits; the destructor releases it.
    def exiter() raises {var addr, var kaddr} -> Int:
        var h = _handoff_at(addr)
        h[].m.lock()
        var c = h[].queue.pop()
        h[].m.unlock()
        var k = Pointer[ThreadKey[_ExitCell], MutUntrackedOrigin](unsafe_from_address=kaddr)
        k[].set(_ExitCell(addr, c^))
        return 0

    var t = spawn_job(exiter)
    var r = t^.join()
    assert_true(r.ok, r.error)

    sh[].m.lock()
    assert_true(reads.changed(sh[].st), "thread-exit drop must invalidate recorded reads")
    assert_equal(tok.version(sh[].st), 1, "thread-exit drop advances the version once")
    sh[].m.unlock()
    kp.unsafe_deinit_pointee()
    kp.unsafe_free()
    sh.unsafe_deinit_pointee()
    sh.unsafe_free()


def test_token_works_with_derived_cache() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](10, runtime.tracked)
    var tok = source.token()
    var src_ptr = Pointer(to=source)
    var cache = Selector[Int].new(runtime)

    def compute_from_source(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var tok, var src_ptr} -> Int:
        tok.record(ctx.tracked)
        return src_ptr[].untracked() * 2

    var first = cache.get(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute_from_source)
    )
    assert_equal(first.get(), 20)
    var evals = cache.evaluations()

    # Unchanged token: the cache must hit without recomputing.
    var second = cache.get(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute_from_source)
    )
    assert_equal(second.get(), 20)
    assert_equal(cache.evaluations(), evals, "unchanged token should hit Selector cache")

    _ = source.set(15, runtime.tracked)
    var third = cache.get(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute_from_source)
    )
    assert_equal(third.get(), 30)

    # Dropped cell: the lingering token records a dead cell, so later gets recompute.
    source^.release(runtime.tracked)

    def compute_constant_99(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var tok} -> Int:
        tok.record(ctx.tracked)
        return 99

    var fourth = cache.get(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute_constant_99)
    )
    assert_equal(fourth.get(), 99)

    def compute_constant_100(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var tok} -> Int:
        tok.record(ctx.tracked)
        return 100

    var fifth = cache.get(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](compute_constant_100)
    )
    assert_equal(fifth.get(), 100, "dropped cell must never stay cached")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
