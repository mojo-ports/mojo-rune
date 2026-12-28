# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/recorder/meter_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported: 3 of 3 upstream tests (raw_level_starts_silent..., raw_level_clamps..., raw_level_tracks_push_db...).
# Not ported: none.
from std.math import isfinite, log10
from std.testing import TestSuite, assert_true

from rune_media_av.recorder.meter import FLOOR_DB, Level, Meter


def filled(n: Int, v: Float32) -> List[Float32]:
    return List[Float32](length=n, fill=v)


def near(got: Float32, want: Float64, tolerance: Float64) raises:
    assert_true(abs(Float64(got) - want) <= tolerance)


def test_raw_level_starts_silent_and_drops_immediately_without_release_tail() raises:
    var m = Meter()
    assert_true(m.raw_level() == Level.silent())
    assert_true(m.level() == Level.silent())

    # 0 dBFS: unsmoothed reads full scale on the first 10 ms block while smoothed is still rising.
    m.push_samples(filled(480, 1.0), 48000)
    assert_true(m.raw_level() == Level.new(0.0, 0.0))
    assert_true(m.raw_level().meter() == 1.0)
    assert_true(m.level().rms_db() < -4.0)

    # Settle near 0 dBFS, then push one 10 ms silent chunk: raw drops straight to the floor.
    for _ in range(20):
        m.push_samples(filled(480, 1.0), 48000)
    m.push_samples(filled(480, 0.0), 48000)
    assert_true(m.raw_level() == Level.silent())
    assert_true(m.raw_level().meter() == 0.0)
    assert_true(m.level().rms_db() > -5.0)

    # -6 dBFS DC block followed by a single silent block behaves identically.
    var mid = Meter()
    for _ in range(20):
        mid.push_samples(filled(480, 0.5), 48000)
    var expected_mid = 10.0 * log10(0.25)
    near(mid.raw_level().peak_db(), expected_mid, 0.01)
    near(mid.raw_level().rms_db(), expected_mid, 0.01)
    var before_drop = mid.level().rms_db()
    mid.push_samples(filled(480, 0.0), 48000)
    assert_true(mid.raw_level() == Level.silent())
    assert_true(mid.level().rms_db() < before_drop and mid.level().rms_db() > -10.0)

    # Reset via a fresh meter returns both raw and smoothed readings to silence.
    mid = Meter()
    assert_true(mid.raw_level() == Level.silent())
    assert_true(mid.level() == Level.silent())


def test_raw_level_clamps_bounds_and_ignores_empty_or_invalid_blocks() raises:
    var m = Meter()
    m.push_samples(List[Float32](), 48000)
    assert_true(m.raw_level() == Level.silent())

    # Above full scale clamps to 0 dBFS.
    m.push_samples([Float32(2.0), Float32(-2.0)], 48000)
    assert_true(m.raw_level() == Level.new(0.0, 0.0))
    assert_true(m.raw_level().meter() == 1.0)

    # Empty chunks, zero sample rate, and non-positive or non-finite dt change nothing.
    var before_raw = m.raw_level()
    var before_smoothed = m.level()
    m.push_samples(List[Float32](), 48000)
    m.push_samples(filled(16, 0.0), 0)
    var bad_dts: List[Float64] = [
        Float64(0.0) / Float64(0.0),
        Float64(1.0) / Float64(0.0),
        -Float64(1.0) / Float64(0.0),
        0.0,
        -0.01,
    ]
    for bad_dt in bad_dts:
        m.push(0.0, 0.0, bad_dt)
    assert_true(m.raw_level() == before_raw)
    assert_true(m.level() == before_smoothed)

    # Signals below FLOOR_DB clamp to FLOOR_DB.
    m.push_samples(filled(16, 1e-12), 48000)
    assert_true(m.raw_level() == Level.silent())
    assert_true(m.raw_level().rms_db() == FLOOR_DB)

    # Non-finite samples never poison the meter, and valid blocks recover immediately.
    var nan = Float32(0.0) / Float32(0.0)
    var inf = Float32(1.0) / Float32(0.0)
    m.push_samples([nan, inf, -inf], 48000)
    assert_true(m.raw_level() == Level.silent())
    assert_true(isfinite(m.level().rms_db()) and isfinite(m.level().peak_db()))

    var nan64 = Float64(0.0) / Float64(0.0)
    m.push(nan64, Float64(1.0) / Float64(0.0), 0.01)
    assert_true(m.raw_level() == Level.silent())
    m.push(-0.5, -0.25, 0.01)
    near(m.raw_level().peak_db(), 20.0 * log10(0.5), 0.01)
    assert_true(m.raw_level().rms_db() == FLOOR_DB)

    m.push_samples([Float32(0.5), nan], 48000)
    near(m.raw_level().peak_db(), 20.0 * log10(0.5), 0.01)
    near(m.raw_level().rms_db(), 10.0 * log10(0.125), 0.01)


def test_raw_level_tracks_push_db_without_smoothing() raises:
    var m = Meter()
    m.push_db(-6.0, -9.0, 0.033)
    near(m.raw_level().peak_db(), -6.0, 0.01)
    near(m.raw_level().rms_db(), -9.0, 0.01)
    assert_true(m.raw_level().rms_db() > m.level().rms_db())

    m.push_db(FLOOR_DB, FLOOR_DB, 0.033)
    assert_true(m.raw_level() == Level.silent())
    assert_true(m.level().rms_db() > -20.0)

    var nan = Float32(0.0) / Float32(0.0)
    var inf = Float32(1.0) / Float32(0.0)
    m.push_db(nan, inf, 0.033)
    assert_true(m.raw_level() == Level.silent())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
