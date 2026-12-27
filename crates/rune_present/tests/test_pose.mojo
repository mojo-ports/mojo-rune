# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pose/telemetry.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_present.pose_telemetry import *


def test_arms_committed_no_armed_subreasons_and_merge_subcounters_stay_monotonic() raises:
    var base = PoseTelemetry()
    base.record_wheel_frame()
    base.record_rejected(PoseRejectReason.NoArmedLayer)
    var extra = PoseTelemetry()
    extra.record_arm_committed()
    extra.record_arm_committed()
    extra.record_no_armed_subreason(PoseNoArmedReason.NotCaptured)
    extra.record_no_armed_subreason(PoseNoArmedReason.NotYetCommitted)
    extra.record_no_armed_subreason(PoseNoArmedReason.NotYetCommitted)
    var before = base.copy()
    base.merge_subcounters(extra)
    assert_equal(base.arms_committed, 2)
    assert_equal(base.no_armed_subreason_count(PoseNoArmedReason.NotCaptured), 1)
    assert_equal(base.no_armed_subreason_count(PoseNoArmedReason.NotYetCommitted), 2)
    assert_equal(base.rejected_total, 1)
    assert_true(base.is_monotonic_from(before))
    var delta = base.checked_delta_since(before)
    assert_true(Bool(delta))
    assert_equal(delta.value().arms_committed, 2)
    assert_equal(delta.value().no_armed_subreason_count(PoseNoArmedReason.NotYetCommitted), 2)


def test_enum_tables_match_discriminants() raises:
    var r = PoseRejectReason.all()
    assert_equal(len(r), PoseRejectReason.COUNT)
    for i in range(len(r)):
        assert_equal(r[i].idx(), i)
    assert_equal(PoseRejectReason.WheelHandlerOrModifier.as_str(), "wheel_handler_or_modifier")
    assert_equal(PoseDirtySubreason.all()[10].as_str(), "other")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
