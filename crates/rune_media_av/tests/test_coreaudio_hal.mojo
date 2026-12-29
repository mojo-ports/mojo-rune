# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/coreaudio_hal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_objc.runtime.mod import calloc, free, poke

from rune_media_av.audio.coreaudio_hal import (
    CoreAudioOutputTiming,
    K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT,
    _total_channels,
    find_device_id_by_uid,
    read_output_device_timing,
)


def _buffer_list(channels: List[UInt32]) -> Int:
    """A calloc'd `AudioBufferList` with one `AudioBuffer` per entry of `channels`."""
    var n = len(channels)
    var storage = calloc(1, 8 + n * 16)
    poke[UInt32](storage, UInt32(n))
    for i in range(n):
        poke[UInt32](storage + 8 + i * 16, channels[i])
    return storage


def test_zero_timing_is_all_zero() raises:
    var t = CoreAudioOutputTiming.zero()
    assert_equal(t.nominal_sample_rate, 0)
    assert_equal(t.buffer_frame_size, 0)
    assert_equal(t.safety_offset_frames, 0)
    assert_equal(t.device_latency_frames, 0)
    assert_equal(t.stream_latency_frames, 0)
    assert_true(t == CoreAudioOutputTiming(0, 0, 0, 0, 0))


def test_total_channels_sums_buffers() raises:
    var list = _buffer_list([2, 6])
    assert_equal(Int(_total_channels(list, 8 + 2 * 16)), 8)
    free(list)


def test_total_channels_zero_for_short_or_truncated_lists() raises:
    var list = _buffer_list([2, 6])
    # Shorter than the header.
    assert_equal(Int(_total_channels(list, 4)), 0)
    # Declares two buffers but only room for one.
    assert_equal(Int(_total_channels(list, 8 + 16)), 0)
    free(list)


def test_total_channels_saturates_to_u16_max() raises:
    var list = _buffer_list([0xFFFF_FFFF, 0xFFFF_FFFF])
    assert_equal(Int(_total_channels(list, 8 + 2 * 16)), 65535)
    free(list)


def test_output_device_timing_for_invalid_device_is_zero() raises:
    # Device 0 is never a valid AudioDeviceID, so every property read fails and the timing is zero.
    assert_true(read_output_device_timing(0) == CoreAudioOutputTiming.zero())


def test_find_device_id_by_uid_unknown_uid_is_none() raises:
    assert_false(Bool(find_device_id_by_uid("rune-test-no-such-device-uid", K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
