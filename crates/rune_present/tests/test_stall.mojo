# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/stall_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.encoded_types import FrameOutcome, FrameSkip
from rune_present.stall import *

comptime BASE: Int = 1_000_000_000_000


def at_us(us: Int) -> Int:
    return BASE + us * 1000


def ms(n: Int) -> Int:
    return n * 1_000_000


def drawn(seq: Int, us: Int) -> EncodedAttempt:
    return EncodedAttempt(seq, at_us(us), FrameOutcome.Drawn, Optional[FrameSkip](), Optional[Int](), Optional[Int](), Optional[Int]())


def drawn_pose(seq: Int, us: Int, fid: Int, dseq: Int, x: Float32) -> EncodedAttempt:
    return EncodedAttempt(seq, at_us(us), FrameOutcome.Drawn, Optional[FrameSkip](), Optional[Int](fid), Optional[Int](dseq), Optional[Int](f32_bits(x)))


def other(seq: Int, us: Int, o: FrameOutcome, s: Optional[FrameSkip]) -> EncodedAttempt:
    return EncodedAttempt(seq, at_us(us), o, s, Optional[Int](), Optional[Int](), Optional[Int]())


def close(a: Float64, e: Float64, tol: Float64) raises:
    assert_true(abs(a - e) <= tol)


def pos(us: Int) -> PresentFeedback:
    return PresentFeedback.Positive(at_us(us))


def win(start_us: Int, cb: Int, ss: Optional[Float64], es: Optional[Float64], eb: Int, ea: Optional[Int]) -> StallTrialWindow:
    return StallTrialWindow(at_us(start_us), ms(50), cb, ss, es, eb, ea)


def sample(f: Int, t: Float64, x: Float32) -> WorkerSample:
    return WorkerSample(f, t, f32_bits(x))


def test_pre_pause_queued_drawables_and_66_67ms_gap() raises:
    var w = win(100_000, 50_400_000, Optional[Float64](0.100), Optional[Float64](0.150), 2, Optional[Int](5))
    var samples = List[WorkerSample]()
    samples.append(sample(1, 0.099, 10.0))
    samples.append(sample(2, 0.100, 20.0))
    samples.append(sample(3, 0.116, 20.0))
    samples.append(sample(4, 0.133, 35.5))
    samples.append(sample(5, 0.149, 52.0))
    samples.append(sample(6, 0.150, 70.0))
    var attempts = List[EncodedAttempt]()
    attempts.append(drawn(1, 80_000))
    attempts.append(drawn(2, 95_000))
    attempts.append(drawn(3, 152_000))
    var fb = FeedbackMap()
    fb.insert(1, pos(105_000))
    fb.insert(2, pos(121_670))
    fb.insert(3, pos(188_340))
    var s = analyze_stall_trial(w, samples, attempts, fb)
    assert_false(s.unresolved_stage1)
    close(s.nominal_window_ms, 50.0, 1e-6)
    close(s.actual_callback_ms, 50.4, 1e-6)
    assert_equal(s.worker_samples, 4)
    assert_equal(s.worker_distinct_x, 3)
    assert_equal(s.worker_evictions, 3)
    assert_equal(s.drawn, 0)
    assert_true(s.feedback_availability == FeedbackAvailability.Available)
    assert_equal(s.pre_entry_positive_presents, 2)
    assert_equal(s.post_entry_positive_presents, 0)
    assert_false(s.has_unknown_between_positives)
    close(s.largest_positive_gap_ms.value(), 66.67, 1e-2)
    close(s.first_fresh_present_ms.value(), 88.34, 1e-2)


def test_helper_sleep_control_arm() raises:
    var w = win(200_000, 40_000, Optional[Float64](0.200), Optional[Float64](0.250), 0, Optional[Int](0))
    var attempts = List[EncodedAttempt]()
    attempts.append(drawn(10, 185_000))
    attempts.append(drawn(11, 202_000))
    attempts.append(drawn(12, 219_000))
    attempts.append(drawn(13, 236_000))
    attempts.append(drawn(14, 252_000))
    var fb = FeedbackMap()
    fb.insert(10, pos(210_000))
    fb.insert(11, pos(226_670))
    fb.insert(12, pos(243_340))
    fb.insert(13, pos(260_010))
    fb.insert(14, pos(276_680))
    var s = analyze_stall_trial(w, List[WorkerSample](), attempts, fb)
    assert_false(s.unresolved_stage1)
    assert_equal(s.drawn, 3)
    assert_equal(s.pre_entry_positive_presents, 1)
    assert_equal(s.post_entry_positive_presents, 2)
    assert_equal(s.drawn_none_reported, 0)
    assert_equal(s.drawn_unreported, 0)
    assert_false(s.has_unknown_between_positives)
    close(s.largest_positive_gap_ms.value(), 16.67, 1e-2)
    close(s.first_fresh_present_ms.value(), 26.67, 1e-2)
    close(s.actual_callback_ms, 0.04, 1e-6)


def test_late_sleep_return_clamps_to_exact_50ms_window() raises:
    var w = win(100_000, 68_500_000, Optional[Float64](0.100), Optional[Float64](0.150), 1, Optional[Int](1))
    var attempts = List[EncodedAttempt]()
    attempts.append(drawn(1, 70_000))
    attempts.append(drawn(2, 90_000))
    attempts.append(drawn(3, 150_000))
    attempts.append(drawn(4, 155_000))
    var fb = FeedbackMap()
    fb.insert(1, pos(80_000))
    fb.insert(2, pos(100_000))
    fb.insert(3, pos(150_000))
    fb.insert(4, pos(240_000))
    var s = analyze_stall_trial(w, List[WorkerSample](), attempts, fb)
    assert_false(s.unresolved_stage1)
    close(s.nominal_window_ms, 50.0, 1e-6)
    close(s.actual_callback_ms, 68.5, 1e-6)
    assert_equal(s.drawn, 0)
    assert_equal(s.pre_entry_positive_presents, 1)
    assert_equal(s.post_entry_positive_presents, 0)
    close(s.largest_positive_gap_ms.value(), 50.0, 1e-6)
    close(s.first_fresh_present_ms.value(), 50.0, 1e-6)


def test_separates_skipped_reasons_unknown_intermediates_and_unavailable_feedback() raises:
    var w = win(50_000, ms(50), Optional[Float64](0.050), Optional[Float64](0.100), 0, Optional[Int](0))
    var attempts = List[EncodedAttempt]()
    attempts.append(drawn(1, 40_000))
    attempts.append(other(2, 55_000, FrameOutcome.Unchanged, Optional[FrameSkip]()))
    attempts.append(other(3, 60_000, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Timeout)))
    attempts.append(other(4, 65_000, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Covered)))
    attempts.append(other(5, 70_000, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Surface)))
    attempts.append(other(6, 72_000, FrameOutcome.Skipped, Optional[FrameSkip]()))
    attempts.append(drawn(7, 75_000))
    attempts.append(drawn(8, 85_000))
    attempts.append(drawn(9, 105_000))
    var empty = FeedbackMap()
    empty.insert(7, PresentFeedback.Unreported())
    var u = analyze_stall_trial(w, List[WorkerSample](), attempts, empty)
    assert_true(u.feedback_availability == FeedbackAvailability.Unavailable)
    assert_equal(u.drawn, 2)
    assert_equal(u.unchanged, 1)
    assert_equal(u.skipped_timeout, 1)
    assert_equal(u.skipped_covered, 1)
    assert_equal(u.skipped_surface, 1)
    assert_equal(u.skipped_other, 1)
    assert_equal(u.skipped_total(), 4)
    assert_equal(u.drawn_unreported, 2)
    assert_equal(u.drawn_none_reported, 0)
    assert_false(Bool(u.largest_positive_gap_ms))
    assert_false(Bool(u.first_fresh_present_ms))
    assert_false(u.has_unknown_between_positives)

    var mixed_fb = FeedbackMap()
    mixed_fb.insert(1, pos(60_000))
    mixed_fb.insert(7, PresentFeedback.NoneReported())
    mixed_fb.insert(9, pos(120_000))
    var m = analyze_stall_trial(w, List[WorkerSample](), attempts, mixed_fb)
    assert_true(m.feedback_availability == FeedbackAvailability.Available)
    assert_equal(m.drawn_none_reported, 1)
    assert_equal(m.drawn_unreported, 1)
    close(m.largest_positive_gap_ms.value(), 60.0, 1e-6)
    assert_true(m.has_unknown_between_positives)
    close(m.first_fresh_present_ms.value(), 70.0, 1e-6)

    var so = List[EncodedAttempt]()
    so.append(drawn(1, 40_000))
    so.append(other(2, 60_000, FrameOutcome.Skipped, Optional[FrameSkip](FrameSkip.Timeout)))
    so.append(drawn(3, 105_000))
    var sfb = FeedbackMap()
    sfb.insert(1, pos(60_000))
    sfb.insert(3, pos(110_000))
    var c = analyze_stall_trial(w, List[WorkerSample](), so, sfb)
    assert_false(c.has_unknown_between_positives)
    close(c.largest_positive_gap_ms.value(), 50.0, 1e-6)


def make_trial(cb_ms: Int, drawn_n: Int, gap: Optional[Float64], unknown: Bool, fresh: Optional[Float64]) -> TrialStageSummary:
    var w = StallTrialWindow(BASE, ms(50), ms(cb_ms), Optional[Float64](0.0), Optional[Float64](0.05), 0, Optional[Int](1))
    var t = analyze_stall_trial(w, List[WorkerSample](), List[EncodedAttempt](), FeedbackMap())
    t.drawn = drawn_n
    t.worker_samples = 4
    t.worker_distinct_x = 3
    t.feedback_availability = FeedbackAvailability.Available
    t.largest_positive_gap_ms = gap
    t.has_unknown_between_positives = unknown
    t.first_fresh_present_ms = fresh
    return t


def test_summarize_arm_medians_ranges_clean_gaps() raises:
    var trials = List[TrialStageSummary]()
    trials.append(make_trial(52, 0, Optional[Float64](66.67), False, Optional[Float64](90.0)))
    trials.append(make_trial(50, 1, Optional[Float64](200.0), True, Optional[Float64](80.0)))
    trials.append(make_trial(54, 0, Optional[Float64](50.0), False, Optional[Float64](84.0)))
    trials.append(make_trial(51, 2, Optional[Float64](83.33), False, Optional[Float64](88.0)))
    var arm = summarize_arm(trials)
    assert_equal(arm.trials, 4)
    assert_equal(arm.unresolved_stage1, 0)
    assert_equal(arm.resolved_stage1_trials(), 4)
    assert_equal(arm.total_worker_samples, 16)
    assert_equal(arm.total_worker_distinct_x, 12)
    assert_equal(arm.total_worker_evictions, 4)
    assert_equal(arm.total_drawn, 3)
    assert_true(arm.drawn_range.value().lo == 0 and arm.drawn_range.value().hi == 2)
    assert_equal(arm.unknown_gap_trials, 1)
    assert_equal(arm.clean_gap_trials, 3)
    close(arm.actual_callback_ms_median.value(), 51.5, 1e-6)
    assert_true(arm.actual_callback_ms_range.value().lo == 50.0 and arm.actual_callback_ms_range.value().hi == 54.0)
    close(arm.largest_gap_ms_median.value(), 75.0, 1e-6)
    assert_true(arm.largest_gap_ms_range.value().lo == 50.0 and arm.largest_gap_ms_range.value().hi == 200.0)
    close(arm.clean_gap_ms_median.value(), 66.67, 1e-6)
    assert_true(arm.clean_gap_ms_range.value().lo == 50.0 and arm.clean_gap_ms_range.value().hi == 83.33)
    close(arm.first_fresh_present_ms_median.value(), 86.0, 1e-6)
    assert_true(arm.first_fresh_present_ms_range.value().lo == 80.0 and arm.first_fresh_present_ms_range.value().hi == 90.0)
    var e = summarize_arm(List[TrialStageSummary]())
    assert_equal(e.trials, 0)
    assert_equal(e.resolved_stage1_trials(), 0)
    assert_false(Bool(e.drawn_range))
    assert_false(Bool(e.clean_gap_ms_median))
    assert_true(e.feedback_availability == FeedbackAvailability.Unavailable)


def test_unresolved_stage1_window_is_tracked_separately_from_verified_zero() raises:
    var samples = List[WorkerSample]()
    samples.append(sample(1, 0.120, 42.0))
    var none = Optional[Float64]()
    var missing = win(100_000, ms(50), none, none, 1, Optional[Int]())
    var none_att = List[EncodedAttempt]()
    var s_missing = analyze_stall_trial(missing, samples, none_att, FeedbackMap())
    assert_true(s_missing.unresolved_stage1)
    assert_equal(s_missing.worker_samples, 0)
    assert_equal(s_missing.worker_distinct_x, 0)
    assert_equal(s_missing.worker_evictions, 0)
    var ma = win(100_000, ms(50), Optional[Float64](0.100), Optional[Float64](0.150), 1, Optional[Int]())
    assert_true(analyze_stall_trial(ma, samples, none_att, FeedbackMap()).unresolved_stage1)
    var eb = win(100_000, ms(50), Optional[Float64](0.150), Optional[Float64](0.150), 1, Optional[Int](1))
    assert_true(analyze_stall_trial(eb, samples, none_att, FeedbackMap()).unresolved_stage1)
    var nb = win(100_000, ms(50), Optional[Float64](nan_f()), Optional[Float64](0.150), 1, Optional[Int](1))
    assert_true(analyze_stall_trial(nb, samples, none_att, FeedbackMap()).unresolved_stage1)
    var vz = win(100_000, ms(50), Optional[Float64](0.200), Optional[Float64](0.250), 1, Optional[Int](1))
    var s_zero = analyze_stall_trial(vz, samples, none_att, FeedbackMap())
    assert_false(s_zero.unresolved_stage1)
    assert_equal(s_zero.worker_samples, 0)
    var rh = win(100_000, ms(50), Optional[Float64](0.100), Optional[Float64](0.150), 1, Optional[Int](3))
    var s_hit = analyze_stall_trial(rh, samples, none_att, FeedbackMap())
    assert_false(s_hit.unresolved_stage1)
    assert_equal(s_hit.worker_samples, 1)
    assert_equal(s_hit.worker_evictions, 2)
    var l = List[TrialStageSummary]()
    l.append(s_missing)
    l.append(s_zero)
    l.append(s_hit)
    var arm = summarize_arm(l)
    assert_equal(arm.trials, 3)
    assert_equal(arm.unresolved_stage1, 1)
    assert_equal(arm.resolved_stage1_trials(), 2)
    assert_equal(arm.total_worker_samples, 1)
    assert_equal(arm.total_worker_distinct_x, 1)
    assert_equal(arm.total_worker_evictions, 2)
    var l2 = List[TrialStageSummary]()
    l2.append(s_missing)
    var all_un = summarize_arm(l2)
    assert_equal(all_un.trials, 1)
    assert_equal(all_un.unresolved_stage1, 1)
    assert_equal(all_un.resolved_stage1_trials(), 0)


def nan_f() -> Float64:
    from std.math import nan
    return nan[DType.float64]()


def test_post_entry_changed_positive_presents() raises:
    var w = win(100_000, ms(50), Optional[Float64](), Optional[Float64](), 0, Optional[Int]())
    var at = List[EncodedAttempt]()
    at.append(drawn_pose(1, 80_000, 1, 1, -0.0))
    at.append(drawn_pose(2, 95_000, 2, 2, 20.0))
    at.append(drawn_pose(3, 100_000, 3, 3, 0.0))
    at.append(drawn_pose(4, 110_000, 4, 4, 35.0))
    at.append(drawn_pose(5, 118_000, 5, 5, 35.0))
    at.append(drawn_pose(6, 125_000, 6, 6, 50.0))
    at.append(drawn_pose(7, 132_000, 7, 7, 65.0))
    at.append(drawn_pose(8, 140_000, 8, 8, 80.0))
    at.append(drawn_pose(9, 150_000, 9, 9, 95.0))
    var fb = FeedbackMap()
    fb.insert(1, pos(90_000))
    fb.insert(2, pos(105_000))
    fb.insert(3, pos(112_000))
    fb.insert(4, pos(120_000))
    fb.insert(5, pos(128_000))
    fb.insert(6, PresentFeedback.NoneReported())
    fb.insert(7, pos(142_000))
    fb.insert(8, pos(150_000))
    fb.insert(9, pos(149_000))
    var s = analyze_stall_trial(w, List[WorkerSample](), at, fb)
    assert_equal(s.pre_entry_positive_presents, 1)
    assert_equal(s.post_entry_positive_presents, 5)
    assert_equal(s.post_entry_changed_positive_presents, 2)

    var za = List[EncodedAttempt]()
    za.append(drawn_pose(1, 90_000, 1, 1, -0.0))
    za.append(drawn_pose(2, 105_000, 2, 2, 0.0))
    var zf = FeedbackMap()
    zf.insert(1, pos(95_000))
    zf.insert(2, pos(115_000))
    assert_equal(analyze_stall_trial(w, List[WorkerSample](), za, zf).post_entry_changed_positive_presents, 0)

    var np = List[EncodedAttempt]()
    np.append(drawn_pose(1, 105_000, 1, 1, 25.0))
    var nf = FeedbackMap()
    nf.insert(1, pos(115_000))
    var s_np = analyze_stall_trial(w, List[WorkerSample](), np, nf)
    assert_equal(s_np.post_entry_positive_presents, 1)
    assert_equal(s_np.post_entry_changed_positive_presents, 0)
    var l = List[TrialStageSummary]()
    l.append(s)
    l.append(s_np)
    assert_equal(summarize_arm(l).total_post_entry_changed_positive_presents, 2)


def test_prequeued_drawable_presenting_at_or_after_start_does_not_set_baseline() raises:
    var w = win(100_000, ms(50), Optional[Float64](), Optional[Float64](), 0, Optional[Int]())
    var a1 = List[EncodedAttempt]()
    a1.append(drawn_pose(1, 90_000, 1, 1, 10.0))
    a1.append(drawn_pose(2, 95_000, 2, 2, 20.0))
    a1.append(drawn_pose(3, 105_000, 3, 3, 35.0))
    var f1 = FeedbackMap()
    f1.insert(1, pos(100_000))
    f1.insert(2, pos(104_000))
    f1.insert(3, pos(115_000))
    var s1 = analyze_stall_trial(w, List[WorkerSample](), a1, f1)
    assert_equal(s1.pre_entry_positive_presents, 2)
    assert_equal(s1.post_entry_positive_presents, 1)
    assert_equal(s1.post_entry_changed_positive_presents, 0)
    var a2 = List[EncodedAttempt]()
    a2.append(drawn_pose(1, 80_000, 1, 1, 10.0))
    a2.append(drawn_pose(2, 95_000, 2, 2, 20.0))
    a2.append(drawn_pose(3, 105_000, 3, 3, 10.0))
    a2.append(drawn_pose(4, 112_000, 4, 4, 20.0))
    var f2 = FeedbackMap()
    f2.insert(1, pos(90_000))
    f2.insert(2, pos(104_000))
    f2.insert(3, pos(114_000))
    f2.insert(4, pos(122_000))
    var s2 = analyze_stall_trial(w, List[WorkerSample](), a2, f2)
    assert_equal(s2.pre_entry_positive_presents, 1)
    assert_equal(s2.post_entry_positive_presents, 2)
    assert_equal(s2.post_entry_changed_positive_presents, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
