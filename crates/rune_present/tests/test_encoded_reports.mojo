# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/encoded/reports.rs and encoded/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Own tests: the Rust crate has no unit tests for encoded/reports.rs or encoded/input.rs. These cover the
# app-hook frame log, the seq numbering, and the input-to-encode latency state machine.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.scope_state import Timing
from rune_present.scope import host_new
from rune_present.encoded_reports import FrameReports
from rune_present.encoded_input import InputLatency
from rune_present.encoded_types import FrameSkip, FrameOutcome


def test_drawn_and_skipped_frames_reach_the_hook_log_in_seq_order() raises:
    var t = Timing()
    var reports = FrameReports.new(t, True, Optional[String](String("main")))
    var saved = reports.begin_attempt(False, False, 0)
    _ = reports.drawn(t, Optional[Int](1000), Optional[Int](), 500, 0.0)
    reports.end_attempt(saved)
    reports.skipped(t, FrameSkip.Timeout)
    assert_equal(len(reports.r.hook_frames), 2)
    var f0 = reports.r.hook_frames[0].copy()
    var f1 = reports.r.hook_frames[1].copy()
    assert_equal(f0.seq, 0)
    assert_true(f0.outcome == FrameOutcome.Drawn)
    assert_equal(f0.at, 1000)
    assert_equal(f0.window, "main")
    assert_true(f0.encode_ms.value() > 0.0)
    assert_equal(f1.seq, 1)
    assert_true(f1.outcome == FrameOutcome.Skipped)
    assert_true(f1.skipped.value() == FrameSkip.Timeout)
    assert_equal(reports.next_seq().value(), 2)


def test_input_latency_pairs_latched_input_with_the_frame_that_encodes_it() raises:
    var t = Timing()
    var reports = FrameReports.new(t, True, Optional[String](String("main")))
    t.now = 100
    reports.note_input_dispatch(t, 100)
    var saved = reports.begin_attempt(False, False, 0)
    reports.latch_input()
    _ = reports.drawn(t, Optional[Int](1000), Optional[Int](), 500, 0.0)
    reports.end_attempt(saved)
    assert_equal(reports.r.hook_frames[0].input_to_frame.value(), 900)


def test_input_latency_state_machine_keeps_post_latch_arrivals_for_the_next_frame() raises:
    var lat = InputLatency()
    lat.on_input(10)
    lat.on_runtime_latch()
    lat.on_input(20)
    # The frame that encodes the latched input gets 10 -> 50.
    assert_equal(lat.on_drawn(50).value(), 40)
    # The post-latch arrival pairs with the next latched frame: 20 -> 70.
    lat.on_runtime_latch()
    assert_equal(lat.on_drawn(70).value(), 50)
    # Nothing pending: no pairing.
    assert_false(Bool(lat.on_drawn(80)))


def test_skipped_input_is_retired_only_when_tracked() raises:
    var lat = InputLatency()
    assert_false(lat.on_skipped())
    lat.on_input(5)
    assert_true(lat.on_skipped())
    assert_false(lat.on_skipped())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
