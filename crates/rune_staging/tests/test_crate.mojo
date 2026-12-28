# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# src/tests.rs has 18 tests. Every one starts with `let Some((device, queue)) = gpu() else { return }`,
# so 17 need rune_gpu Device/Queue and Staging::new with real writes. They stay as one-line
# markers below; the GPU-free ones are ported here:
#   - row_math_saturates_and_unpad_stops_at_the_data: ported as-is (the only GPU-free upstream test).
#   - The "analog" tests run the same chunk-reuse and batch shapes through the size-only Staging
#     stand-in (see lib.mojo). They are not upstream tests and do not count toward the 19.
#
# Markers (need rune_gpu Device/Queue; move to real GPU tests when the rune_gpu port lands):
# - large_chunks_up_to_keep_bytes_are_reused (texture rows path, see analog below)
# - stage_picks_smallest_fitting_free_chunk
# - mixed_size_return_displaces_smaller_free_chunk_for_steady_1mib_reuse
# - one_shot_oversized_retains_zero_bytes_and_preserves_lost_counter
# - recurring_oversized_1080x2400_reuses_10mib_chunks_serial_and_pipelined
# - oversized_pool_bounds_and_2x_slack_limit
# - intermittent_oversized_every_5_flushes_stays_pooled_without_thrash
# - oversized_evicts_after_idle_flushes_and_on_trim_oversized
# - write_texture_rect_writes_unaligned_subrects_without_clobbering_neighbors
# - texture_writes_out_of_range_or_without_a_block_size_stage_nothing
# - grow_buffer_past_the_largest_power_of_two_saturates
# - trim_oversized_trims_normal_free_chunks_to_idle_floor_keeping_smallest
# - write_texture_rect_aligns_buffer_offsets_to_512_bytes
# - copy_texture_rows_preserves_fifo_order_between_staged_writes
# - copy_only_record_clears_busy_and_tracks_dropped_encoder_loss
# - grow_buffer_shrink_if_oversized_recreates_at_4x_hysteresis
# - single_arc_handle_and_trim_drop_in_flight_after_staging_teardown (size_of part: Arc handle, not ported)
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.lib import Staging
from rune_staging.batch import BufferWrite
from rune_staging.trim import CopyRecord
from rune_staging.rows import padded_row_bytes, unpad_rows

comptime MIB: UInt64 = 1 << 20


def _total(log: List[CopyRecord]) -> UInt64:
    var t: UInt64 = 0
    for c in log:
        t += c.size
    return t


def _frame(mut st: Staging, mut log: List[CopyRecord]):
    """`flush_and_wait` stand-in: record the pending writes, submit them, then run the GPU
    completion callbacks (a `device.poll`)."""
    st.flush(log)
    st.submit()
    st.complete()


def test_row_math_saturates_and_unpad_stops_at_the_data() raises:
    var align: UInt32 = 256
    var max_stride = UInt32(0xFFFFFFFF) // align * align
    assert_equal(padded_row_bytes(UInt32(0xFFFFFFFF), 4), max_stride)
    assert_equal(padded_row_bytes(UInt32(0xFFFFFFFF) // 4 + 1, 4), max_stride)
    assert_equal(padded_row_bytes(64, 4), 256)
    var data = List[UInt8]()
    for v in [1, 2, 3, 4, 9, 9, 9, 9, 5, 6]:
        data.append(UInt8(v))
    var out = unpad_rows(data, 4, 3, 8)
    assert_equal(len(out), 4)
    assert_equal(out[0], 1)
    assert_equal(out[3], 4)
    var whole = unpad_rows(data, 4, UInt32(0xFFFFFFFF), UInt32(0xFFFFFFFF))
    assert_equal(len(whole), 4)


def test_analog_large_chunks_up_to_keep_bytes_are_reused() raises:
    # 1 MiB and 2 MiB writes, four frames each: one chunk, reused.
    var st1 = Staging()
    for _ in range(4):
        st1.write_buffer(1, 0, MIB)
        var log = List[CopyRecord]()
        _frame(st1, log)
    assert_equal(st1.stats().chunks, 1)
    var st2 = Staging()
    for _ in range(4):
        st2.write_buffer(1, 0, 2 * MIB)
        var log = List[CopyRecord]()
        _frame(st2, log)
    assert_equal(st2.stats().chunks, 1)
    # 4 MiB exceeds KEEP_BYTES: the first write is one-shot, the second allocates again.
    var st4 = Staging()
    for _ in range(2):
        st4.write_buffer(1, 0, 4 * MIB)
        var log = List[CopyRecord]()
        _frame(st4, log)
    assert_equal(st4.stats().chunks, 2)
    var kept_normal: UInt64 = 0
    for c in st4.state.free:
        kept_normal += c.size
    assert_equal(kept_normal, 0, "no normal chunk is kept for a 4 MiB write")


def test_analog_stage_picks_smallest_fitting_free_chunk() raises:
    var st = Staging()
    var log = List[CopyRecord]()
    st.write_buffer(1, 0, MIB)
    _frame(st, log)
    # One 1 MiB chunk and one 128 KiB chunk, both returned.
    st.write_buffer(1, 0, MIB)
    st.write_buffer(1, 0, 4096)
    _frame(st, log)
    assert_equal(st.stats().chunks, 2)
    # Small first, then large: small takes the 128 KiB chunk, large reuses the 1 MiB chunk.
    st.write_buffer(1, 0, 4096)
    st.write_buffer(1, 0, MIB)
    _frame(st, log)
    assert_equal(st.stats().chunks, 2)


def test_analog_batch_coalesces_contiguous_writes() raises:
    var st = Staging()
    var writes = List[BufferWrite]()
    writes.append(BufferWrite(7, 0, 4096))
    writes.append(BufferWrite(7, 4096, 4096))
    writes.append(BufferWrite(7, 8192, 0))
    st.write_batch(writes)
    assert_true(st.is_pending())
    var log = List[CopyRecord]()
    st.flush(log)
    assert_equal(len(log), 1, "two contiguous writes record as one copy")
    assert_equal(log[0].dst, 7)
    assert_equal(log[0].dst_offset, 0)
    assert_equal(log[0].size, 8192)
    assert_equal(st.stats().writes, 2, "the zero-sized write stages nothing")


def test_analog_submit_is_fifo_and_drains_pending() raises:
    var st = Staging()
    st.write_buffer(1, 0, 4096)
    st.write_buffer(2, 0, 4096)
    st.submit()
    assert_equal(st.stats().submits, 1)
    assert_true(not st.is_pending())
    var sub = st.submitted()
    assert_equal(len(sub), 2)
    assert_equal(sub[0].dst, 1)
    assert_equal(sub[1].dst, 2)
    st.submit()
    assert_equal(st.stats().submits, 1, "nothing pending: no second submit")


def test_analog_max_pending_auto_submits_before_staging() raises:
    # Five 4 MiB writes: the fifth would exceed MAX_PENDING (16 MiB), so the first four submit
    # first and the fifth stays pending.
    var st = Staging()
    for _ in range(5):
        st.write_buffer(1, 0, 4 * MIB)
    assert_equal(st.stats().submits, 1)
    assert_equal(len(st.submitted()), 4)
    assert_true(st.is_pending())


def test_analog_flush_with_nothing_pending_clears_busy() raises:
    var st = Staging()
    st.write_buffer(1, 0, 4096)
    var log = List[CopyRecord]()
    st.flush(log)
    st.complete()
    st.flush(log)
    assert_true(not st.busy())
    assert_equal(_total(log), 4096)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
