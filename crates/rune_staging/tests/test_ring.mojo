# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/ring_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported in this slice: transition table, limits and predicates, small-flush hysteresis, and
# the SmallActive direct-function test (`small_active_preserves_warm_small_chunks_over_larger_active_and_late_returns`).
# The last one runs without a GPU because Chunk is size-only in this port (see ring.mojo header).
#
# Deferred (need rune_gpu Device/Queue/Staging, not ported yet; the Rust test returns early without a GPU):
# - active_small_flushes_trim_normal_ring_after_hysteresis, periodic_4hz_ticks_at_165hz_never_thrash_staging_ring,
#   intermittent_1mib_every_5_flushes_reuses_without_thrash, active_small_flushes_drop_reused_2mib_chunk_and_preserve_lost_guard,
#   late_burst_return_after_small_active_drops_immediately_without_parking_in_returned,
#   texture_alignment_padding_does_not_falsely_reset_small_flush_counter, startup_1mib_burst_settles_to_small_active_and_128k_idle_trim,
#   trim_oversized_drops_in_flight_above_idle_and_stays_small_active, multi_mib_sustained_burst_scales_up_and_returns_to_256k_once_quiet,
#   push_returned_rechecks_generation_under_returned_lock, promoting_to_512k_consolidates_stepping_stones_without_alternating_frame_churn,
#   trim_oversized_drops_final_idle_chunk_when_shared_textures_enabled, small_active_retains_three_512k_chunks_for_triple_buffering_and_trims_to_idle.
# - returned_queue_take_reuses_buffer_capacity_across_drains: ReturnedQueue is a Mutex-guarded queue (thread rule) and needs a Device.
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.ring import (
    State, Event, Effect, Chunk, step, insert_free, trim_active_free,
    ACTIVE_SMALL_FLUSH_BYTES, ACTIVE_SMALL_FLUSHES, ACTIVE_SMALL_KEEP_BYTES,
    SMALL_ACTIVE_CHUNK_MAX, IDLE_KEEP_CHUNKS, IDLE_KEEP_BYTES, CHUNK,
    KEEP_BYTES, KEEP_CHUNK_MAX,
)


def same_state(a: State, b: State) -> Bool:
    match a:
        case State.Burst():
            return b.keep_bytes() == KEEP_BYTES and b.keep_chunk_max() == KEEP_CHUNK_MAX and not b.prefer_smallest()
        case State.QuietCounting(x):
            match b:
                case State.QuietCounting(y):
                    return x == y
                case _:
                    return False
        case State.SmallActive():
            return b.prefer_smallest()


def same_effect(a: Optional[Effect], b: Optional[Effect]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    return a.value() == b.value()


def check(
    start: State, event: Event, want_state: State, want_effect: Optional[Effect], label: String
) raises:
    var st = start
    var got = step(st, event)
    assert_true(same_state(st, want_state), label + ": state")
    assert_true(same_effect(got, want_effect), label + ": effect")


def total(v: List[Chunk]) -> UInt64:
    var s: UInt64 = 0
    for c in v:
        s += c.size
    return s


def test_normal_ring_state_machine_transition_table() raises:
    var small = ACTIVE_SMALL_FLUSH_BYTES
    var large = ACTIVE_SMALL_FLUSH_BYTES + 4
    var last = ACTIVE_SMALL_FLUSHES - 1
    # Burst
    check(State.Burst(), Event.Flush(0), State.QuietCounting(1), None, "burst flush 0")
    check(State.Burst(), Event.Flush(small), State.QuietCounting(1), None, "burst flush small")
    check(State.Burst(), Event.Flush(large), State.Burst(), None, "burst flush large")
    check(State.Burst(), Event.LargeWrite(), State.Burst(), None, "burst large write")
    check(State.Burst(), Event.TrimAll(), State.SmallActive(), Effect.InvalidateAboveIdle, "burst trim all")
    check(State.Burst(), Event.SoftTrim(), State.SmallActive(), Effect.InvalidateAboveIdle, "burst soft trim")
    # QuietCounting
    check(State.QuietCounting(1), Event.Flush(small), State.QuietCounting(2), None, "quiet 1 flush")
    check(State.QuietCounting(last), Event.Flush(small), State.SmallActive(), Effect.TrimToSmallActive, "quiet last flush")
    check(State.QuietCounting(last), Event.Flush(large), State.Burst(), None, "quiet last large")
    check(State.QuietCounting(last), Event.LargeWrite(), State.Burst(), None, "quiet last large write")
    check(State.QuietCounting(last), Event.TrimAll(), State.SmallActive(), Effect.InvalidateAboveIdle, "quiet trim all")
    check(State.QuietCounting(last), Event.SoftTrim(), State.SmallActive(), Effect.InvalidateAboveIdle, "quiet soft trim")
    # SmallActive
    check(State.SmallActive(), Event.Flush(0), State.SmallActive(), None, "small flush 0")
    check(State.SmallActive(), Event.Flush(small), State.SmallActive(), None, "small flush small")
    check(State.SmallActive(), Event.Flush(large), State.Burst(), None, "small flush large")
    check(State.SmallActive(), Event.LargeWrite(), State.Burst(), None, "small large write")
    check(State.SmallActive(), Event.TrimAll(), State.SmallActive(), Effect.InvalidateAboveIdle, "small trim all")
    check(State.SmallActive(), Event.SoftTrim(), State.SmallActive(), Effect.InvalidateAboveIdle, "small soft trim")


def test_normal_ring_state_limits_and_predicates() raises:
    assert_equal(ACTIVE_SMALL_FLUSHES, UInt32(600))
    assert_equal(ACTIVE_SMALL_FLUSH_BYTES, UInt64(512 << 10))
    assert_equal(ACTIVE_SMALL_KEEP_BYTES, UInt64(3 * (512 << 10)))
    assert_equal(SMALL_ACTIVE_CHUNK_MAX, UInt64(512 << 10))
    assert_equal(IDLE_KEEP_CHUNKS, 1)
    assert_equal(IDLE_KEEP_BYTES, CHUNK)
    assert_equal(State.Burst().keep_bytes(), KEEP_BYTES)
    assert_equal(State.Burst().keep_chunk_max(), KEEP_CHUNK_MAX)
    assert_true(not State.Burst().prefer_smallest())
    assert_equal(State.QuietCounting(ACTIVE_SMALL_FLUSHES - 1).keep_bytes(), KEEP_BYTES)
    assert_equal(State.QuietCounting(ACTIVE_SMALL_FLUSHES - 1).keep_chunk_max(), KEEP_CHUNK_MAX)
    assert_true(not State.QuietCounting(ACTIVE_SMALL_FLUSHES - 1).prefer_smallest())
    assert_equal(State.SmallActive().keep_bytes(), ACTIVE_SMALL_KEEP_BYTES)
    assert_equal(State.SmallActive().keep_chunk_max(), SMALL_ACTIVE_CHUNK_MAX)
    assert_true(State.SmallActive().prefer_smallest())


def test_small_flush_hysteresis_requires_full_600_consecutive_flushes() raises:
    var st = State.Burst()
    for f in range(1, Int(ACTIVE_SMALL_FLUSHES)):
        var effect = step(st, Event.Flush(ACTIVE_SMALL_FLUSH_BYTES))
        assert_true(not effect, "flush " + String(f) + " must not trim early")
        assert_true(same_state(st, State.QuietCounting(UInt32(f))), "flush " + String(f) + " count")
    var effect = step(st, Event.Flush(ACTIVE_SMALL_FLUSH_BYTES))
    assert_true(same_effect(effect, Effect.TrimToSmallActive), "600th flush trims")
    assert_true(same_state(st, State.SmallActive()), "600th flush settles")


def test_small_active_preserves_warm_small_chunks_over_larger_active_and_late_returns() raises:
    var retired = List[Chunk]()

    # 1. trim_active_free: free = [128 KiB], active = [1 MiB] keeps the warm 128 KiB and yields 1 MiB.
    var free = List[Chunk]()
    free.append(Chunk.dummy(CHUNK))
    var active = List[Chunk]()
    active.append(Chunk.dummy(1 << 20))
    trim_active_free(free, active, ACTIVE_SMALL_KEEP_BYTES, SMALL_ACTIVE_CHUNK_MAX, retired)
    assert_equal(len(retired), 0)
    assert_equal(len(free), 1)
    assert_equal(free[0].size, CHUNK)
    assert_true(not active[0].recyclable, "larger 1 MiB active chunk must yield to warm 128 KiB chunk")

    # 2. A 1 MiB chunk exceeds SMALL_ACTIVE_CHUNK_MAX, so both free and active drop it.
    var free_1m = List[Chunk]()
    free_1m.append(Chunk.dummy(1 << 20))
    var active_1m = List[Chunk]()
    active_1m.append(Chunk.dummy(1 << 20))
    trim_active_free(free_1m, active_1m, ACTIVE_SMALL_KEEP_BYTES, SMALL_ACTIVE_CHUNK_MAX, retired)
    assert_equal(len(free_1m), 0)
    assert_true(not active_1m[0].recyclable, "1 MiB active chunk exceeds SMALL_ACTIVE_CHUNK_MAX")
    assert_equal(len(retired), 1)
    retired.clear()

    # 3. insert_free in SmallActive: a full [256 KiB x 6] rejects 1 MiB, 2 MiB and a duplicate 256 KiB.
    var full = List[Chunk]()
    for _ in range(6):
        full.append(Chunk.dummy(256 << 10))
    insert_free(full, Chunk.dummy(1 << 20), State.SmallActive(), retired)
    insert_free(full, Chunk.dummy(2 << 20), State.SmallActive(), retired)
    insert_free(full, Chunk.dummy(256 << 10), State.SmallActive(), retired)
    assert_equal(len(retired), 3)
    assert_equal(len(full), 6)
    for c in full:
        assert_equal(c.size, UInt64(256 << 10))
    retired.clear()
    # A 512 KiB promotion evicts 5 excess 256 KiB chunks, preserving 1 companion.
    insert_free(full, Chunk.dummy(512 << 10), State.SmallActive(), retired)
    assert_equal(len(retired), 5)
    assert_equal(len(full), 2)
    assert_equal(total(full), UInt64((512 << 10) + (256 << 10)))
    retired.clear()
    # A smaller 128 KiB return evicts a larger 512 KiB chunk once full at 3 x 512 KiB.
    var triple = List[Chunk]()
    for _ in range(3):
        triple.append(Chunk.dummy(512 << 10))
    insert_free(triple, Chunk.dummy(CHUNK), State.SmallActive(), retired)
    assert_equal(len(retired), 1)
    assert_equal(retired[0].size, UInt64(512 << 10))
    assert_equal(total(triple), UInt64(2 * (512 << 10)) + CHUNK)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
