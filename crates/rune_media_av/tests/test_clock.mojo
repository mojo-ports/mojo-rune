# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/clock/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_media_av.clock.barrier import ReadinessKind, SeekReceipt, TokenResolution
from rune_media_av.clock.mod import ClockMode, FrameClock
from rune_media_surface.clock.rational import AudioPosition, FrameIndex, FrameRate, RationalTime


def ge(a: RationalTime, b: RationalTime) -> Bool:
    return not (a < b)


@fieldwise_init
struct Decoded(Copyable, ImplicitlyCopyable):
    """Deterministic synthetic decoder key: frame index plus exact rational timestamp."""

    var frame: Int64
    var num: Int128
    var den: UInt128


def decode(r: SeekReceipt) -> Decoded:
    return Decoded(r.frame().get(), r.presentation_time().num(), r.presentation_time().den())


def test_realtime_ten_minutes_ntsc_23_976_audio_slaved_drift_free() raises:
    var rate = FrameRate.NTSC_23_976
    var frame_dur = rate.frame_duration_rational()
    var sample_rate: UInt32 = 48000
    var total_samples = UInt64(600) * UInt64(sample_rate)
    var quantum: UInt64 = 1024

    var clock = FrameClock.realtime(rate)
    var prev_frame: Int64 = 0

    var samples: UInt64 = 0
    while samples <= total_samples:
        var step = clock.sync_audio_samples(samples, sample_rate)
        assert_true(step.frame.get() >= prev_frame)
        assert_true(ge(step.av_offset, RationalTime.ZERO))
        assert_true(step.av_offset < frame_dur)
        assert_equal(step.dropped_frames, UInt64(0))
        prev_frame = step.frame.get()
        samples += quantum

    # Exact 10-minute mark: floor(600 * 24000 / 1001) = 14385.
    var end = clock.sync_audio_samples(total_samples, sample_rate)
    assert_equal(end.frame.get(), 14385)
    assert_true(ge(end.av_offset, RationalTime.ZERO))
    assert_true(end.av_offset < frame_dur)
    assert_equal(clock.total_dropped_frames(), UInt64(0))


def test_realtime_ten_minutes_ntsc_29_97_audio_slaved_drift_free() raises:
    var rate = FrameRate.NTSC_29_97
    var frame_dur = rate.frame_duration_rational()
    var sample_rate: UInt32 = 48000
    var total_samples = UInt64(600) * UInt64(sample_rate)
    var quantum: UInt64 = 512

    var clock = FrameClock.realtime(rate)
    var samples: UInt64 = 0
    while samples <= total_samples:
        var step = clock.sync_audio_samples(samples, sample_rate)
        assert_true(ge(step.av_offset, RationalTime.ZERO))
        assert_true(step.av_offset < frame_dur)
        assert_equal(step.dropped_frames, UInt64(0))
        samples += quantum

    # Exact 10-minute mark: floor(600 * 30000 / 1001) = 17982.
    var end = clock.sync_audio_samples(total_samples, sample_rate)
    assert_equal(end.frame.get(), 17982)
    assert_true(ge(end.av_offset, RationalTime.ZERO))
    assert_true(end.av_offset < frame_dur)
    assert_equal(clock.total_dropped_frames(), UInt64(0))


def check_drops_under_load(rate: FrameRate, expected_end_frame: Int64) raises:
    var frame_dur = rate.frame_duration_rational()
    var clock = FrameClock.realtime(rate)

    # First tick at 0s presents frame 0 with 0 drops.
    var first = clock.sync_audio_duration(UInt128(0))
    assert_equal(first.frame.get(), 0)
    assert_true(first.frame_changed)
    assert_equal(first.dropped_frames, UInt64(0))

    # Repeat poll inside frame 0 keeps the frame without dropping.
    var repeat = clock.sync_audio_duration(UInt128(8_000_000))
    assert_equal(repeat.frame.get(), 0)
    assert_false(repeat.frame_changed)
    assert_equal(repeat.dropped_frames, UInt64(0))

    # Simulate 10 minutes with heavy stalls (every 500 ms we jump 250 ms, dropping frames).
    var expected_total_dropped: UInt64 = 0
    var prev = FrameIndex.ZERO
    var elapsed_ms: UInt64 = 0
    var stall_countdown: Int = 0
    while elapsed_ms < 600000:
        var advance_ms: UInt64
        if stall_countdown == 0:
            stall_countdown = 19
            advance_ms = 250
        else:
            stall_countdown -= 1
            advance_ms = 16
        elapsed_ms = min(elapsed_ms + advance_ms, UInt64(600000))
        var step = clock.sync_audio_duration(UInt128(elapsed_ms) * UInt128(1000000))

        var expected_drop: UInt64 = 0
        if step.frame.get() > prev.get() + 1:
            expected_drop = UInt64(step.frame.diff(prev) - 1)
        assert_equal(step.dropped_frames, expected_drop)
        expected_total_dropped += expected_drop
        assert_equal(step.total_dropped_frames, expected_total_dropped)
        assert_true(ge(step.av_offset, RationalTime.ZERO))
        assert_true(step.av_offset < frame_dur)
        prev = step.frame

    # Despite hundreds of dropped video frames, minute 10 lands on the exact target frame.
    assert_true(expected_total_dropped > 100)
    assert_equal(clock.current_frame().get(), expected_end_frame)
    assert_equal(clock.total_dropped_frames(), expected_total_dropped)


def test_realtime_drops_video_frames_under_load_without_drifting_audio() raises:
    check_drops_under_load(FrameRate.NTSC_23_976, 14385)
    check_drops_under_load(FrameRate.NTSC_29_97, 17982)


def test_realtime_syncs_directly_from_audio_position_and_anchors() raises:
    var rate = FrameRate.NTSC_23_976
    var clock = FrameClock.realtime(rate)

    # 48 kHz AudioPosition at exactly 10 minutes (28_800_000 heard frames).
    var pos = AudioPosition.new_raw(28800000, 28800000, 48000, 0, UInt128(10000000))
    var step = clock.sync_audio_position(pos)
    assert_equal(step.frame.get(), 14385)
    assert_true(step.audio_time == RationalTime.from_secs(600))
    assert_true(step.av_offset < rate.frame_duration_rational())

    # Enter stepped mode at current frame, seek to 500, then resume realtime anchored at t=10s.
    var receipt = clock.enter_stepped_at_current()
    assert_equal(receipt.frame().get(), 14385)
    var seek500 = clock.seek_frame(FrameIndex(500))
    assert_equal(seek500.frame().get(), 500)

    clock.enter_realtime_from_current(RationalTime.from_secs(10))
    var resumed = clock.sync_audio(RationalTime.from_secs(610))
    assert_equal(resumed.frame.get(), 500 + 14385)
    assert_true(ge(resumed.av_offset, RationalTime.ZERO))
    assert_true(resumed.av_offset < rate.frame_duration_rational())


def test_stepped_zero_to_n_to_zero_round_trip_is_bit_identical() raises:
    var rates: List[FrameRate] = [
        FrameRate.NTSC_23_976,
        FrameRate.NTSC_29_97,
        FrameRate.FPS_24,
        FrameRate.FPS_30,
        FrameRate.FPS_60,
    ]
    var n = 1500

    for rate in rates:
        var clock = FrameClock.stepped(rate)

        var forward = List[Decoded]()
        var initial = clock.receipt().value()
        forward.append(decode(initial))

        for step_idx in range(1, n + 1):
            var receipt = clock.step_next()
            assert_equal(receipt.frame().get(), Int64(step_idx))
            assert_true(clock.presentation_time() == receipt.presentation_time())
            forward.append(decode(receipt))

        # Step backward N -> 0 and confirm every frame index, rational timestamp, and decoded
        # frame matches the forward pass identically.
        for step_idx in range(n - 1, -1, -1):
            var receipt = clock.step_prev()
            assert_equal(receipt.frame().get(), Int64(step_idx))
            var got = decode(receipt)
            var want = forward[step_idx]
            assert_equal(got.frame, want.frame)
            assert_true(got.num == want.num)
            assert_true(got.den == want.den)

        assert_equal(clock.current_frame().get(), 0)
        assert_true(clock.presentation_time() == RationalTime.ZERO)


def test_stepped_barrier_waits_for_decoders_images_and_fonts() raises:
    var clock = FrameClock.stepped(FrameRate.NTSC_23_976)
    var receipt = clock.seek_frame(FrameIndex(42))
    assert_equal(receipt.frame().get(), 42)
    assert_true(receipt.presentation_time() == FrameRate.NTSC_23_976.frame_time(FrameIndex(42)))
    # An empty barrier with zero pending resources is ready.
    assert_true(clock.is_stepped_frame_ready())

    var kinds: List[ReadinessKind] = [
        ReadinessKind.VideoDecoder,
        ReadinessKind.VideoDecoder,
        ReadinessKind.Image,
        ReadinessKind.Font,
    ]
    var tokens = clock.register_readiness_many(kinds)
    assert_equal(len(tokens), 4)
    var dec_a = tokens[0]
    var dec_b = tokens[1]
    var img = tokens[2]
    var font = tokens[3]

    assert_false(clock.is_stepped_frame_ready())
    var barrier = clock.barrier().value().copy()
    assert_equal(barrier.total_count(), 4)
    assert_equal(barrier.pending_count(), 4)
    assert_equal(barrier.pending_by_kind(ReadinessKind.VideoDecoder), 2)
    assert_equal(barrier.pending_by_kind(ReadinessKind.Image), 1)
    assert_equal(barrier.pending_by_kind(ReadinessKind.Font), 1)

    assert_equal(clock.mark_ready(dec_a).to_string(), "Applied(Pending(remaining=3))")
    # Duplicate completion is idempotent and does not decrement pending count again.
    assert_equal(clock.mark_ready(dec_a).to_string(), "Duplicate(Pending(remaining=3))")
    assert_equal(clock.mark_ready(img).to_string(), "Applied(Pending(remaining=2))")
    assert_equal(clock.mark_ready(dec_b).to_string(), "Applied(Pending(remaining=1))")
    assert_false(clock.is_stepped_frame_ready())

    # Final font settles: barrier resolves to Ready.
    assert_equal(clock.mark_ready(font).to_string(), "Applied(Ready)")
    assert_true(clock.is_stepped_frame_ready())
    assert_equal(clock.barrier_status().value().to_string(), "Ready")


def test_stepped_barrier_rejects_stale_tokens_after_new_seek_or_rate_change() raises:
    var clock = FrameClock.stepped(FrameRate.NTSC_29_97)
    var r10 = clock.seek_frame(FrameIndex(10))
    var stale_dec = clock.register_readiness(ReadinessKind.VideoDecoder)
    var stale_img = clock.register_readiness(ReadinessKind.Image)
    assert_equal(stale_dec.generation(), r10.generation())

    # Scrub forward to frame 11 before frame 10 finishes.
    var r11 = clock.step_next()
    assert_equal(r11.frame().get(), 11)
    assert_true(r11.generation() > r10.generation())
    var live_dec = clock.register_readiness(ReadinessKind.VideoDecoder)
    var live_font = clock.register_readiness(ReadinessKind.Font)

    # Late completions from frame 10 are ignored as stale.
    assert_true(clock.mark_ready(stale_dec).is_stale())
    assert_equal(clock.mark_failed(stale_img, "cancelled").to_string(), "Stale")
    assert_equal(clock.barrier_status().value().to_string(), "Pending(remaining=2)")

    # Changing frame rate supersedes the active barrier too.
    clock.set_rate(FrameRate.FPS_24)
    assert_equal(clock.current_frame().get(), 11)
    assert_equal(clock.mark_ready(live_dec).to_string(), "Stale")
    assert_equal(clock.mark_ready(live_font).to_string(), "Stale")


def test_stepped_barrier_records_failures_without_hanging() raises:
    var clock = FrameClock.stepped(FrameRate.FPS_24)
    var receipt = clock.seek_frame(FrameIndex(7))
    assert_equal(receipt.frame().get(), 7)

    var img = clock.register_readiness(ReadinessKind.Image)
    var font = clock.register_readiness(ReadinessKind.Font)

    var first = clock.mark_failed(img, "corrupt PNG header")
    assert_equal(first.to_string(), "Applied(Failed(failed=1, remaining=1))")
    assert_false(clock.is_stepped_frame_ready())
    assert_false(clock.barrier().value().is_finished())

    var second = clock.mark_ready(font)
    assert_equal(second.to_string(), "Applied(Failed(failed=1, remaining=0))")
    assert_false(clock.is_stepped_frame_ready())
    assert_true(clock.barrier().value().is_finished())

    var failures = clock.barrier().value().failures()
    assert_equal(len(failures), 1)
    assert_true(failures[0].token() == img)
    assert_equal(failures[0].reason(), "corrupt PNG header")


def test_mode_guards_and_error_reporting() raises:
    var rt = FrameClock.realtime(FrameRate.FPS_30)
    assert_true(rt.mode() == ClockMode.Realtime)
    assert_true(not rt.barrier())
    assert_true(not rt.receipt())
    assert_false(rt.is_stepped_frame_ready())

    with assert_raises(
        contains="frame clock is in realtime mode, but operation requires stepped mode"
    ):
        _ = rt.seek_frame(FrameIndex(1))
    with assert_raises(
        contains="frame clock is in realtime mode, but operation requires stepped mode"
    ):
        _ = rt.register_readiness(ReadinessKind.VideoDecoder)
    with assert_raises(contains="audio sample rate must be non-zero"):
        _ = rt.sync_audio_samples(100, 0)

    var stepped = FrameClock.stepped(FrameRate.FPS_30)
    assert_true(stepped.mode() == ClockMode.Stepped)
    with assert_raises(
        contains="frame clock is in stepped mode, but operation requires realtime mode"
    ):
        _ = stepped.sync_audio(RationalTime.from_secs(1))
    with assert_raises(
        contains="frame clock is in stepped mode, but operation requires realtime mode"
    ):
        _ = stepped.sync_audio_duration(UInt128(1000000000))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
