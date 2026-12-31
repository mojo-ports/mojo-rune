# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/input/ring_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true

from rune_media_av.audio.input.ring import (
    MAX_INPUT_BUFFER_SAMPLES,
    SampleRing,
    chunk_rms_peak,
    decode_f32_le_into,
)


def _floats(*vals: Float32) -> List[Float32]:
    var out = List[Float32]()
    for v in vals:
        out.append(v)
    return out^


def _bytes(*vals: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(v)
    return out^


def _assert_samples(actual: List[Float32], expected: List[Float32]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(actual[i], expected[i])


def test_ring_fifo_and_wraparound_preserve_order() raises:
    var ring = SampleRing(6, UInt16(1))
    assert_equal(ring.capacity(), 6)
    assert_equal(ring.push_drop_oldest(_floats(1.0, 2.0, 3.0, 4.0)), UInt64(0))
    assert_equal(ring.size(), 4)

    var out = List[Float32](length=2, fill=Float32(0.0))
    assert_equal(ring.try_read(out), 2)
    _assert_samples(out, _floats(1.0, 2.0))
    assert_equal(ring.size(), 2)

    # Push 4 more so the write wraps past index 6 back to 0.
    assert_equal(ring.push_drop_oldest(_floats(5.0, 6.0, 7.0, 8.0)), UInt64(0))
    assert_equal(ring.size(), 6)

    var all = List[Float32](length=8, fill=Float32(0.0))
    assert_equal(ring.try_read(all), 6)
    _assert_samples(
        _floats(all[0], all[1], all[2], all[3], all[4], all[5]),
        _floats(3.0, 4.0, 5.0, 6.0, 7.0, 8.0),
    )
    assert_equal(ring.size(), 0)
    assert_equal(ring.dropped_count(), UInt64(0))


def test_ring_drops_oldest_frames_under_backpressure() raises:
    var ring = SampleRing(4, UInt16(1))
    assert_equal(ring.push_drop_oldest(_floats(1.0, 2.0, 3.0)), UInt64(0))
    # Pushing 3 more exceeds capacity 4 by 2: oldest 2 samples (1.0, 2.0) drop.
    assert_equal(ring.push_drop_oldest(_floats(4.0, 5.0, 6.0)), UInt64(2))
    assert_equal(ring.dropped_count(), UInt64(2))
    assert_equal(ring.size(), 4)

    var out = List[Float32](length=4, fill=Float32(0.0))
    assert_equal(ring.try_read(out), 4)
    _assert_samples(out, _floats(3.0, 4.0, 5.0, 6.0))


def test_ring_push_larger_than_capacity_keeps_newest_tail() raises:
    var ring = SampleRing(4, UInt16(1))
    assert_equal(ring.push_drop_oldest(_floats(10.0, 20.0)), UInt64(0))
    # Existing 2 + 6 incoming with capacity 4 -> 4 dropped, keeping [3.0, 4.0, 5.0, 6.0].
    assert_equal(
        ring.push_drop_oldest(_floats(1.0, 2.0, 3.0, 4.0, 5.0, 6.0)), UInt64(4)
    )
    assert_equal(ring.dropped_count(), UInt64(4))
    var out = List[Float32](length=4, fill=Float32(0.0))
    assert_equal(ring.try_read(out), 4)
    _assert_samples(out, _floats(3.0, 4.0, 5.0, 6.0))


def test_ring_maintains_stereo_frame_alignment_and_bounds_capacity() raises:
    # Odd requested size rounds up to whole stereo frames.
    var ring = SampleRing(5, UInt16(2))
    assert_equal(ring.capacity(), 6)

    # Trailing half-frame (5th sample) is ignored.
    assert_equal(
        ring.push_drop_oldest(_floats(1.0, -1.0, 2.0, -2.0, 99.0)), UInt64(0)
    )
    assert_equal(ring.size(), 4)

    # Reading into a 1-sample buffer returns 0 rather than splitting a stereo frame.
    var tiny = List[Float32](length=1, fill=Float32(0.0))
    assert_equal(ring.try_read(tiny), 0)

    # Reading into a 3-sample buffer reads 1 complete frame (2 samples).
    var odd = List[Float32](length=3, fill=Float32(0.0))
    assert_equal(ring.try_read(odd), 2)
    _assert_samples(_floats(odd[0], odd[1]), _floats(1.0, -1.0))

    # Huge requested capacity is strictly bounded.
    var bounded = SampleRing(1 << 40, UInt16(2))
    assert_true(bounded.capacity() <= MAX_INPUT_BUFFER_SAMPLES)
    assert_equal(bounded.capacity() % 2, 0)


def test_chunk_rms_peak_handles_silence_signal_clipping_and_non_finite() raises:
    var empty = List[Float32]()
    var r0 = chunk_rms_peak(empty)
    assert_equal(r0[0], Float32(0.0))
    assert_equal(r0[1], Float32(0.0))

    var r1 = chunk_rms_peak(_floats(0.0, 0.0, 0.0))
    assert_equal(r1[0], Float32(0.0))
    assert_equal(r1[1], Float32(0.0))

    var r2 = chunk_rms_peak(_floats(0.5, -0.5, 0.5, -0.5))
    assert_true(abs(r2[0] - 0.5) < 1e-5)
    assert_true(abs(r2[1] - 0.5) < 1e-5)

    var r3 = chunk_rms_peak(_floats(2.0, -2.0))
    assert_equal(r3[0], Float32(1.0))
    assert_equal(r3[1], Float32(1.0))

    var r4 = chunk_rms_peak(
        _floats(nan[DType.float32](), inf[DType.float32](), 0.5, 0.5)
    )
    assert_true(r4[0] > 0.0 and r4[0] < 0.5)
    assert_true(abs(r4[1] - 0.5) < 1e-5)


def test_decode_f32_le_into_handles_unaligned_and_trailing_bytes() raises:
    # Leading byte stands in for the odd alignment offset; the decoder is handed the slice after it.
    # 0.25f32 = 0x3E800000 and -0.75f32 = 0xBF400000, both little-endian.
    var bytes = _bytes(
        0xAA, 0x00, 0x00, 0x80, 0x3E, 0x00, 0x00, 0x40, 0xBF, 0x01, 0x02
    )
    var slice = List[UInt8]()
    for i in range(1, len(bytes)):
        slice.append(bytes[i])
    var out = List[Float32](length=1, fill=Float32(99.0))
    decode_f32_le_into(slice, out)
    _assert_samples(out, _floats(0.25, -0.75))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
