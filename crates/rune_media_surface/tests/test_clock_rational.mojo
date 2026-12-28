# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/clock/rational_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_media_surface.clock.rational import (
    AudioPosition,
    FrameIndex,
    FrameRate,
    RationalTime,
    frames_to_duration,
)


def test_frame_rate_presets_and_reduction() raises:
    assert_equal(FrameRate.NTSC_23_976.num(), 24000)
    assert_equal(FrameRate.NTSC_23_976.den(), 1001)
    assert_equal(FrameRate.NTSC_29_97.num(), 30000)
    assert_equal(FrameRate.NTSC_29_97.den(), 1001)
    assert_equal(FrameRate.NTSC_59_94.num(), 60000)
    assert_equal(FrameRate.NTSC_59_94.den(), 1001)
    assert_true(FrameRate.FPS_24 == FrameRate.from_integer(24).value())
    assert_true(FrameRate.FPS_30 == FrameRate.from_integer(30).value())
    assert_true(FrameRate.FPS_60 == FrameRate.from_integer(60).value())

    assert_false(FrameRate.new(0, 1))
    assert_false(FrameRate.new(24, 0))
    assert_false(FrameRate.from_integer(0))

    assert_true(FrameRate.new(48, 2).value() == FrameRate.FPS_24)
    assert_true(FrameRate.new(48000, 2002).value() == FrameRate.NTSC_23_976)
    assert_true(FrameRate.new(60000, 2002).value() == FrameRate.NTSC_29_97)

    assert_true(FrameRate.NTSC_23_976 < FrameRate.FPS_24)
    assert_true(FrameRate.FPS_24 < FrameRate.FPS_25)
    assert_true(FrameRate.NTSC_29_97 < FrameRate.FPS_30)
    assert_true(FrameRate.FPS_30 < FrameRate.NTSC_59_94)
    assert_true(FrameRate.NTSC_59_94 < FrameRate.FPS_60)

    assert_equal(FrameRate.NTSC_23_976.to_string(), "24000/1001 fps")
    assert_equal(FrameRate.FPS_60.to_string(), "60 fps")


def test_rational_time_reduction_ordering_and_overflow_safety() raises:
    assert_false(RationalTime.new(5, 0))
    assert_true(RationalTime.new(0, 999).value() == RationalTime.ZERO)
    assert_true(RationalTime.new(-6, 4).value() == RationalTime.new(-3, 2).value())

    # Extreme Int128.min edge cases must reduce cleanly without panic.
    var neg_one = RationalTime.new(Int128.min, UInt128(1) << 127).value()
    assert_true(neg_one == RationalTime.from_secs(-1))
    var min_int = RationalTime.new(Int128.min, 1).value()
    assert_true(min_int.is_negative())
    assert_false(min_int.checked_neg())

    # Wide 256-bit cross-multiplication ordering with values that would overflow Int128.
    var big_a = RationalTime.new((Int128(1) << 100) + 1, UInt128(1) << 100).value()
    var big_b = RationalTime.new((Int128(1) << 100) + 2, UInt128(1) << 100).value()
    assert_true(big_a < big_b)
    assert_true(big_b.checked_neg().value() < big_a.checked_neg().value())

    # Exact arithmetic.
    var one_third = RationalTime.new(1, 3).value()
    var one_sixth = RationalTime.new(1, 6).value()
    assert_true(one_third.checked_add(one_sixth).value() == RationalTime.new(1, 2).value())
    assert_true(one_third.checked_sub(one_sixth).value() == RationalTime.new(1, 6).value())
    assert_true(one_sixth.abs_diff(one_third).value() == RationalTime.new(1, 6).value())

    # Extreme frame conversion clamps rather than overflowing.
    var max_time = RationalTime.new(Int128.max, 1).value()
    assert_true(FrameRate.FPS_60.frame_at_time(max_time) == FrameIndex(Int64.max))
    assert_true(FrameRate.FPS_60.frame_at_time(min_int) == FrameIndex(Int64.min))
    # Duration::MAX = u64::MAX seconds + 999_999_999 ns.
    var duration_max = UInt128(0xFFFFFFFFFFFFFFFF) * 1000000000 + 999999999
    assert_true(FrameRate.FPS_60.frame_at_duration(duration_max) == FrameIndex(Int64.max))
    assert_true(
        FrameRate.FPS_60.frame_at_audio_samples(0xFFFFFFFFFFFFFFFF, 1).value()
        == FrameIndex(Int64.max)
    )
    assert_false(FrameRate.FPS_60.frame_at_audio_samples(100, 0))


def test_rational_frame_boundaries_exact_for_ntsc_and_integer_rates() raises:
    var rates = [
        FrameRate.NTSC_23_976,
        FrameRate.NTSC_29_97,
        FrameRate.NTSC_59_94,
        FrameRate.FPS_24,
        FrameRate.FPS_30,
        FrameRate.FPS_60,
    ]
    var indices: List[Int64] = [-5, -1, 0, 1, 2, 23, 24, 29, 30, 1000, 14385, 17982]

    for rate in rates:
        for idx in indices:
            var frame = FrameIndex(idx)
            var exact = rate.frame_time(frame)
            assert_true(rate.frame_at_time(exact) == frame)

            # Stepping back by 1 nanosecond before the exact boundary selects frame - 1.
            var just_before = exact.checked_sub(RationalTime.from_nanos(1)).value()
            assert_true(rate.frame_at_time(just_before) == frame.prev())

            # Non-negative ceiling Duration also recovers the exact integer frame.
            if idx >= 0:
                var ceil_dur = exact.to_duration_ceil().value()
                assert_true(rate.frame_at_duration(ceil_dur) == frame)
            else:
                assert_false(exact.to_duration_floor())


def test_audio_position_accessors_and_rational_conversion() raises:
    # Latency Duration::from_millis(10) = 10_000_000 ns; duration 600 s = 600_000_000_000 ns.
    var pos = AudioPosition.new_raw(28800000, 28800480, 48000, 480, 10000000)
    assert_equal(pos.heard_frames(), 28800000)
    assert_equal(pos.accepted_frames(), 28800480)
    assert_equal(pos.queued_frames(), 480)
    assert_equal(pos.latency(), 10000000)
    assert_equal(pos.duration(), 600000000000)
    assert_true(RationalTime.from_audio_position(pos) == RationalTime.from_secs(600))
    assert_equal(frames_to_duration(0, 48000), 0)
    assert_equal(frames_to_duration(100, 0), 0)
    assert_equal(frames_to_duration(480, 48000), 10000000)

    var zero_rate = AudioPosition.new_raw(100, 100, 0, 0, 0)
    assert_true(RationalTime.from_audio_position(zero_rate) == RationalTime.ZERO)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
