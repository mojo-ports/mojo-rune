# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/spring_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for word-chunked Fx::write (fx.mojo), SpringTrack (spring_track.mojo), and Decay sampling
helpers, plus Curve/Anim is_instant (spring_tests.rs, 4 upstream tests).

Deviations: `Easing::EASE_OUT` is `Easing.ease_out()`; `Anim::from(Spring)` is `Anim.from_spring`;
`Anim::delay` is `with_delay`; `Option<Spring>` is `Optional[Spring]`."""
from std.math import exp, nan
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.curve import Anim, Curve, Decay
from rune_motion.easing import Easing
from rune_motion.fx import Fx
from rune_motion.spring import Spring
from rune_motion.spring_track import SpringTrack


def fx_bytes(bytes: List[UInt8]) -> UInt64:
    var h = Fx()
    h.write(bytes)
    return h.finish()


def test_fx_write_chunks_and_tails_distinguish_lengths_and_positions() raises:
    # 0..=24 zero-filled slices must all hash distinctly (length framing breaks the Fx(0) fixed point).
    var hashes = List[UInt64]()
    for n in range(25):
        var buf = List[UInt8](length=n, fill=0)
        var h = fx_bytes(buf)
        for prev in hashes:
            assert_true(prev != h)
        hashes.append(h)
    # Tail-padded and aligned words sharing identical prefixes must never collide.
    var short: List[UInt8] = [0x41]
    var padded_80: List[UInt8] = [0x41, 0x80, 0, 0, 0, 0, 0, 0]
    var padded_00: List[UInt8] = [0x41, 0, 0, 0, 0, 0, 0, 0]
    assert_true(fx_bytes(short) != fx_bytes(padded_80))
    assert_true(fx_bytes(short) != fx_bytes(padded_00))
    assert_true(fx_bytes(padded_80) != fx_bytes(padded_00))

    # Single-bit flips in full 8-byte chunks and in every tail byte must change the hash.
    var base = List[UInt8](capacity=23)
    for i in range(23):
        base.append(UInt8(i))
    var base_hash = fx_bytes(base)
    for i in range(len(base)):
        var flipped = base.copy()
        flipped[i] = flipped[i] ^ 1
        assert_true(fx_bytes(flipped) != base_hash)


def test_spring_track_matches_spring_sample_and_preserves_retarget_velocity() raises:
    var sp = Spring(0.4, 0.2)
    var track = SpringTrack.at_rest(0.0)
    var r0 = track.sample(0.0)
    assert_equal(r0[0], Float32(0.0))
    assert_equal(r0[1], Float32(0.0))
    assert_false(r0[2])

    track.retarget(1.0, 100.0, Optional[Spring](sp), 0.05)
    assert_true(track.is_moving(1.0))
    var expected_dur = Float64(sp.settling_duration_from(0.0, 0.0, 100.0, 0.05))
    assert_true(track.is_moving(1.0 + expected_dur - 1e-6))
    assert_false(track.is_moving(1.0 + expected_dur))

    var mid = track.sample(1.1)
    assert_true(mid[2])
    var rf = sp.sample(0.0, 0.0, 100.0, 0.1)
    assert_true(abs(mid[0] - rf[0]) < 1e-4)
    assert_true(abs(mid[1] - rf[1]) < 1e-3)

    # Mid-flight retarget keeps exact (x_mid, v_mid) at t = 1.1.
    track.retarget(1.1, 20.0, Optional[Spring](sp), 0.05)
    var after = track.sample(1.1)
    assert_true(after[2])
    assert_true(abs(after[0] - mid[0]) < 1e-4)
    assert_true(abs(after[1] - mid[1]) < 1e-3)

    # Collapses to rest once past settle time.
    var done = track.sample_and_settle(10.0)
    assert_equal(done[0], Float32(20.0))
    assert_equal(done[1], Float32(0.0))
    assert_false(done[2])
    assert_false(track.is_moving(1.2))


def test_decay_helpers_match_analytic_exponential_coast() raises:
    var d = Decay.IOS_NORMAL()
    var dur = d.settling_duration(1000.0, 1.0, 120.0)
    assert_true(dur > 3.0 and dur < 4.0)
    assert_equal(d.settling_duration(0.5, 1.0, 120.0), 0.0)
    assert_equal(d.settling_duration(nan[DType.float64](), 1.0, 120.0), 0.0)

    var p0 = d.sample_from(10.0, 500.0, 0.0)
    assert_true(abs(p0[0] - 10.0) < 1e-9)
    assert_true(abs(p0[1] - 500.0) < 1e-9)

    var p1 = d.sample_from(10.0, 500.0, 0.5)
    var k = d.sanitized_rate()
    var expected_pos = 10.0 + (500.0 / k) * (1.0 - exp(-k * 0.5))
    var expected_vel = 500.0 * exp(-k * 0.5)
    assert_true(abs(p1[0] - expected_pos) < 1e-9)
    assert_true(abs(p1[1] - expected_vel) < 1e-9)


def test_curve_and_anim_is_instant_covers_none_instant_and_zero_duration() raises:
    assert_true(Curve.Instant().is_instant())
    assert_true(Curve.Spring(Spring.NONE()).is_instant())
    assert_true(Curve.tween(0.0, Easing.ease_out()).is_instant())
    assert_true(Curve.tween(-0.1, Easing.ease_out()).is_instant())
    assert_true(Curve.tween(nan[DType.float32](), Easing.ease_out()).is_instant())
    assert_false(Curve.Spring(Spring(0.2, 0.0)).is_instant())
    assert_false(Curve.tween(0.2, Easing.ease_out()).is_instant())

    assert_true(Anim.INSTANT().is_instant())
    assert_true(Anim.from_spring(Spring.NONE()).is_instant())
    assert_false(Anim.INSTANT().with_delay(0.1).is_instant())
    assert_true(Anim.INSTANT().with_delay(nan[DType.float32]()).is_instant())
    assert_false(Anim.from_spring(Spring(0.2, 0.0)).is_instant())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
