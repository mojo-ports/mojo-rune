# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/fast_paths_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.fast_paths import *


def test_remount_interval_differences_include_cross_boundary_reasons_once() raises:
    var before = RemountBlockerCounts()
    before.cross_boundary = 9
    before.cross_boundary_reasons.layout_read = 9
    var after = before
    after.cross_boundary += 3
    after.cross_boundary_reasons.layout_read += 1
    after.cross_boundary_reasons.shadow_check += 2
    var delta = after.checked_delta_since(before).value()
    assert_equal(delta.cross_boundary_reasons.layout_read, 1)
    assert_equal(delta.cross_boundary_reasons.shadow_check, 2)
    assert_equal(delta.cross_boundary, 3)
    assert_equal(delta.total(), 3)
    after.cross_boundary_reasons.layout_read = 8
    after.cross_boundary_reasons.shadow_check = 4
    assert_false(after.is_monotonic_from(before))
    assert_false(Bool(after.checked_delta_since(before)))


def test_pacing_snapshot_monotonicity_and_delta_preserve_drain_gauges_and_diff_counters() raises:
    var before = PacingFastPathSnapshot().with_producer(7)
    before.hw_period_us = 8_333
    before.effective_period_us = 8_333
    before.drain_floor_us = 16_666
    before.drain_plateau_us = 16_666
    before.drain_last_pre_skip_lag_us = 25_000
    before.drain_last_post_skip_lag_us = 16_666
    before.drain_probes_improved = 2
    before.drain_probes_unchanged = 3
    before.drain_probes_inconclusive = 1
    before.drain_floor_latches = 1
    var after = before
    after.drain_floor_us = 8_333
    after.drain_plateau_us = 0
    after.drain_last_pre_skip_lag_us = 16_666
    after.drain_last_post_skip_lag_us = 100
    after.drain_probes_improved += 3
    after.drain_probes_unchanged += 1
    after.drain_probes_inconclusive += 2
    after.drain_floor_latches += 1
    assert_true(after.is_monotonic_from(before))
    var d = after.checked_delta_since(before).value()
    assert_equal(d.drain_floor_us, 8_333)
    assert_equal(d.drain_plateau_us, 0)
    assert_equal(d.drain_last_pre_skip_lag_us, 16_666)
    assert_equal(d.drain_last_post_skip_lag_us, 100)
    assert_equal(d.drain_probes_improved, 3)
    assert_equal(d.drain_probes_unchanged, 1)
    assert_equal(d.drain_probes_inconclusive, 2)
    assert_equal(d.drain_floor_latches, 1)
    for k in range(4):
        var bad = after
        if k == 0:
            bad.drain_probes_improved -= 4
        elif k == 1:
            bad.drain_probes_unchanged -= 2
        elif k == 2:
            bad.drain_probes_inconclusive -= 3
        else:
            bad.drain_floor_latches -= 2
        assert_false(bad.is_monotonic_from(before))
        assert_false(Bool(bad.checked_delta_since(before)))


def test_pacing_snapshot_tracks_watchdog_phase_shifts_and_signed_tick_gauges() raises:
    var before = PacingFastPathSnapshot().with_producer(11)
    before.watchdog_rebuilds = 1
    before.ca_target_phase_shifts = 4
    before.last_tick_age_us = 950
    before.last_raw_lead_us = 1_500
    before.last_tick_interval_us = 16_667
    var after = before
    after.watchdog_rebuilds += 2
    after.ca_target_phase_shifts += 5
    after.last_tick_age_us = 210
    after.last_raw_lead_us = -700
    after.last_tick_interval_us = 8_333
    assert_true(after.is_monotonic_from(before))
    var d = after.checked_delta_since(before).value()
    assert_equal(d.watchdog_rebuilds, 2)
    assert_equal(d.ca_target_phase_shifts, 5)
    assert_equal(d.last_tick_age_us, 210)
    assert_equal(d.last_raw_lead_us, -700)
    assert_equal(d.last_tick_interval_us, 8_333)
    for k in range(2):
        var bad = after
        if k == 0:
            bad.watchdog_rebuilds -= 3
        else:
            bad.ca_target_phase_shifts -= 6
        assert_false(bad.is_monotonic_from(before))
        assert_false(Bool(bad.checked_delta_since(before)))


def test_paint_keep_pose_spatial_upload_and_frame_bundle() raises:
    # Own tests (no upstream test covers these).
    var pk = PaintKeepFastPathSnapshot().with_producer(5)
    pk.record_miss(3)
    pk.record_miss(3)
    pk.record_miss(18)
    assert_equal(pk.misses, 3)
    assert_equal(pk.miss_reasons[3], 2)
    var pk2 = pk.copy()
    pk2.record_miss(0)
    var dpk = pk2.checked_delta_since(pk).value().copy()
    assert_equal(dpk.misses, 1)
    assert_equal(dpk.miss_reasons[0], 1)
    assert_equal(dpk.producer_id, 0)
    assert_false(Bool(pk.checked_delta_since(PaintKeepFastPathSnapshot().with_producer(6))))
    assert_equal(paint_keep_miss_reason_str(18), "keep_disabled")
    var up = UploadFastPathSnapshot().with_producer(1, 2)
    up.write_calls = 10
    up.patched_calls = 3
    up.prefix_hits = 2
    up.prefix_fallbacks = 1
    assert_equal(up.no_candidate_calls(), 4)
    var up2 = up
    up2.write_calls += 5
    var du = up2.checked_delta_since(up).value()
    assert_equal(du.write_calls, 5)
    assert_equal(du.device_epoch, 0)
    var rm = RemountFastPathSnapshot(9, 4, RemountBlockerCounts())
    assert_equal(rm.classified_total(), 4)
    var ff = FrameFastPaths(1, 2, rm, Optional[UploadFastPathSnapshot](up)).with_spatial(Optional[SpatialFastPathSnapshot](SpatialFastPathSnapshot()))
    assert_true(Bool(ff.spatial))
    assert_false(Bool(ff.pacing))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
