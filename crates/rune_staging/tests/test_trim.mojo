# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/trim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# trim.rs has no upstream test file. These tests run the trim logic on StagingState directly
# (chunks are size-only), mirroring the GPU-free shape of the trim cases in src/tests.rs.
#
# Deferred (need rune_gpu Device/Queue and Staging::new, not ported yet; the Rust tests return
# early without a GPU). They move to tests/test_crate.mojo in slice 5:
# - trim_oversized_trims_normal_free_chunks_to_idle_floor_keeping_smallest (src/tests.rs, cases 1-4 with real writes)
# - oversized_evicts_after_idle_flushes_and_on_trim_oversized (src/tests.rs)
# - trim_oversized_drops_final_idle_chunk_when_shared_textures_enabled (src/tests.rs)
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.ring import Chunk
from rune_staging.oversized import State as OversizedState
from rune_staging.trim import StagingState, ReturnedQueue, StagingAtomics, KeepGen

comptime CHUNK_128K: UInt64 = 128 << 10
comptime CHUNK_256K: UInt64 = 256 << 10
comptime CHUNK_2M: UInt64 = 2 << 20
comptime CHUNK_8M: UInt64 = 8 << 20


def sizes(chunks: List[Chunk]) -> List[UInt64]:
    var out = List[UInt64]()
    for c in chunks:
        out.append(c.size)
    return out^


def kept_bytes(chunks: List[Chunk]) -> UInt64:
    var total: UInt64 = 0
    for c in chunks:
        total += c.size
    return total


def test_trim_oversized_keeps_smallest_idle_chunk_only() raises:
    # Case 2 analog: 128 KiB + 256 KiB + 256 KiB free trims to the single smallest chunk.
    var st = StagingState()
    st.free.append(Chunk(CHUNK_256K, True))
    st.free.append(Chunk(CHUNK_256K, True))
    st.free.append(Chunk(CHUNK_128K, True))
    st.trim_oversized()
    assert_equal(len(st.free), 1)
    assert_equal(kept_bytes(st.free), CHUNK_128K)


def test_trim_oversized_drops_stale_2m_keeps_returning_128k() raises:
    # Case 1 analog: a 2 MiB chunk sits in free while a 128 KiB chunk waits in returned.
    var st = StagingState()
    st.free.append(Chunk(CHUNK_2M, True))
    _ = st.returned.push(st.atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    st.trim_oversized()
    assert_equal(kept_bytes(st.free), CHUNK_128K)
    assert_true(st.returned.is_empty())
    assert_equal(st.atomics.returned_chunks, 0)
    assert_equal(st.atomics.returned_bytes, 0)


def test_trim_oversized_returned_fifo_2m_then_128k_keeps_128k() raises:
    # Case 4 analog: returned holds [2 MiB, 128 KiB] in FIFO order, free is empty.
    var st = StagingState()
    _ = st.returned.push(st.atomics, Chunk(CHUNK_2M, True), CHUNK_2M, None)
    _ = st.returned.push(st.atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    st.trim_oversized()
    assert_equal(sizes(st.free)[0], CHUNK_128K)
    assert_equal(len(st.free), 1)


def test_trim_oversized_for_shared_textures_drops_idle_chunks() raises:
    var st = StagingState()
    st.free.append(Chunk(CHUNK_128K, True))
    _ = st.returned.push(st.atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    st.trim_oversized_for(True)
    assert_equal(len(st.free), 0)
    assert_equal(len(st.returned_scratch), 0)
    assert_equal(st.atomics.returned_chunks, 0)


def test_trim_oversized_evicts_pooled_oversized_and_invalidates_gen() raises:
    var st = StagingState()
    st.oversized = OversizedState.Pooled()
    st.oversized_free.append(Chunk(CHUNK_8M, True))
    var gen_before = st.atomics.oversized_gen
    st.trim_oversized()
    assert_equal(len(st.oversized_free), 0)
    assert_true(not st.oversized.is_active())
    assert_equal(st.atomics.oversized_gen, gen_before + 1)
    assert_true(not st.atomics.oversized_active)


def test_trim_frees_free_and_returned_chunks() raises:
    var st = StagingState()
    st.free.append(Chunk(CHUNK_128K, True))
    st.free.append(Chunk(CHUNK_2M, True))
    _ = st.returned.push(st.atomics, Chunk(CHUNK_256K, True), CHUNK_256K, None)
    st.trim()
    assert_equal(len(st.free), 0)
    assert_true(st.returned.is_empty())
    assert_equal(st.atomics.returned_bytes, 0)
    assert_equal(st.atomics.returned_chunks, 0)


def test_residency_sums_each_pool() raises:
    var st = StagingState()
    var active = Chunk(CHUNK_128K, True)
    active.used = 100
    st.active.append(active)
    st.free.append(Chunk(CHUNK_256K, True))
    st.oversized_free.append(Chunk(1 << 20, True))
    st.atomics.returned_bytes = 64 << 10
    st.atomics.returned_chunks = 1
    st.atomics.in_flight_bytes = 32 << 10
    st.atomics.in_flight_chunks = 1
    var r = st.residency()
    assert_equal(r.allocated_bytes, CHUNK_128K + CHUNK_256K + (1 << 20) + (64 << 10) + (32 << 10))
    assert_equal(r.used_bytes, 100 + (32 << 10))
    assert_equal(r.pinned_bytes, CHUNK_128K)
    assert_equal(r.evictable_bytes, CHUNK_256K + (1 << 20) + (64 << 10))
    assert_equal(r.in_flight_bytes, 32 << 10)
    assert_equal(r.allocations, 5)


def test_returned_queue_fifo_take_and_counters() raises:
    var atomics = StagingAtomics()
    var q = ReturnedQueue()
    _ = q.push(atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    _ = q.push(atomics, Chunk(CHUNK_256K, True), CHUNK_256K, None)
    assert_equal(atomics.returned_chunks, 2)
    var out = List[Chunk]()
    q.take(atomics, out)
    assert_equal(len(out), 2)
    assert_equal(out[0].size, CHUNK_128K)
    assert_equal(out[1].size, CHUNK_256K)
    assert_equal(atomics.returned_chunks, 0)
    assert_equal(atomics.returned_bytes, 0)


def test_push_rejects_stale_generation_and_closed_queue() raises:
    var atomics = StagingAtomics()
    var q = ReturnedQueue()
    var stale = KeepGen.Oversized(atomics.oversized_gen)
    q.invalidate_oversized(atomics)
    var back = q.push(atomics, Chunk(CHUNK_2M, True), CHUNK_2M, Optional(stale))
    assert_true(back.__bool__())
    assert_equal(atomics.returned_chunks, 0)
    var dropped = q.close(atomics)
    assert_equal(len(dropped), 0)
    var back2 = q.push(atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    assert_true(back2.__bool__())


def test_close_returns_queued_chunks_and_releases_counters() raises:
    var atomics = StagingAtomics()
    var q = ReturnedQueue()
    _ = q.push(atomics, Chunk(CHUNK_128K, True), CHUNK_128K, None)
    var queued = q.close(atomics)
    assert_equal(len(queued), 1)
    assert_equal(atomics.returned_chunks, 0)
    assert_equal(atomics.returned_bytes, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
