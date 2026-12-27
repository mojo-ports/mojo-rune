# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/{cadence_tests,nested_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: mojo run --Werror --fp-mode contract=off -I core -I motion core/test_growth_cadence.mojo
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.growth import *
from rune_core.growth_testutil import *
from rune_motion.spring import Spring


def EDGE() -> StreamEdge:
    var e = edge_FEATHER()
    e.mask_max = 14.0
    e.line_lag = False
    e.shrink = 240.0
    return e^


def line(mut row: GrowTrack, frame_: Int, prose: Bool):
    var height = row.target + 22.0
    row.observe_text(Float64(frame_) / 120.0, height, Optional[Float32](6.0) if prose else None)
    row.retarget(height)


def frame(mut row: GrowTrack):
    var e = EDGE()
    for _ in range(2):
        row.step(GROWTH(), e, False)


def test_spaced_lines_keep_the_ordinary_climb() raises:
    var ordinary = GrowTrack.settled(0.0)
    ordinary.set_kind(True, False, None)
    var text = ordinary.copy()
    for k in range(500):
        if k % 65 == 0:
            line(ordinary, k, False)
            line(text, k, True)
        frame(ordinary)
        frame(text)
        assert_equal(text.h, ordinary.h)
        assert_equal(text.text_lead(), 0.0)


def burst_run(period: Int, prose: Bool) raises -> Float32:
    var row = GrowTrack.settled(0.0)
    row.set_kind(True, False, None)
    var heights = List[Float32]()
    var previous: Float32 = 0.0
    var lead: Float32 = 0.0
    for k in range(480):
        if k < 360 and k % period == 0:
            line(row, k, prose)
        if k == 360:
            row.set_kind(False, False, None)
        frame(row)
        var extra = row.text_lead()
        var bottom = row.h + extra
        assert_true(bottom >= previous - 0.001 and bottom <= row.target + 0.001)
        assert_true(extra <= 6.0)
        lead = fmax(lead, extra)
        previous = bottom
        heights.append(row.h)
    if prose:
        assert_true(lead > 2.0)
    assert_equal(row.h, row.target)
    assert_true(not row.moving())
    var sum: Float32 = 0.0
    # heights[90..350].windows(13).map(|w| (w[12] - 2.0 * w[6] + w[0]).abs()).sum()
    for i in range(90, 350 - 12):
        sum += abs(heights[i + 12] - 2.0 * heights[i + 6] + heights[i])
    return sum


def test_bursts_share_velocity_and_stop_within_the_available_space() raises:
    var periods: List[Int] = [9, 14]
    for i in range(2):
        var ordinary = burst_run(periods[i], False)
        var followed = burst_run(periods[i], True)
        assert_true(followed < ordinary * 0.85, "followed vs ordinary")


def test_an_idle_gap_then_a_rewrap_cannot_replay_the_burst() raises:
    var row = GrowTrack.settled(0.0)
    row.set_kind(True, False, None)
    for k in range(240):
        if k < 90 and k % 10 == 0:
            line(row, k, True)
        frame(row)
    assert_true(not row.moving())
    var settled = row.h
    row.advance_rest(12.0)
    line(row, 1680, True)
    frame(row)
    assert_true(row.h >= settled and row.h < settled + 0.5)
    row.observe_text(14.1, 96.0, None)
    row.retarget(96.0)
    row.set_kind(False, False, None)
    for _ in range(240):
        frame(row)
    assert_true(not row.moving())
    assert_equal(row.h, 96.0)
    assert_equal(row.text_lead(), 0.0)


def test_a_card_or_successor_does_not_take_back_visible_text() raises:
    var e = EDGE()
    for s in range(2):
        var successor = s == 1
        var row = GrowTrack.settled(0.0)
        row.set_kind(True, False, None)
        for k in range(112):
            if k % 10 == 0:
                line(row, k, True)
            frame(row)
        assert_true(row.text_lead() > 5.0)
        var bottom = row.h + row.text_lead()
        var end = row.target
        if successor:
            row.set_kind(False, False, None)
        else:
            row.observe_text(1.0, end + 90.0, None)
            row.retarget(end + 90.0)
        for _ in range(180):
            var next = row.h + row.text_lead()
            assert_true(next >= bottom - 0.001)
            if row.h >= end:
                assert_equal(row.text_lead(), 0.0)
            row.step_by(SUBSTEP, GROWTH(), e, False, successor)
            bottom = next


def test_slow_lines_after_a_burst_do_not_keep_the_fast_feather() raises:
    var row = GrowTrack.settled(0.0)
    row.set_kind(True, False, None)
    var peak: Float32 = 0.0
    for k in range(420):
        if (k < 120 and k % 10 == 0) or (k >= 120 and k % 48 == 0):
            line(row, k, True)
        frame(row)
        if k > 270:
            peak = fmax(peak, row.text_lead())
    assert_equal(peak, 0.0)


# ---- nested_tests.rs

def test_a_nested_resize_keeps_the_visible_part_of_a_lifted_fold_on_its_path() raises:
    var FOLD = Spring(0.18, 0.0)
    var opening = GrowTrack.settled(40.0)
    opening.set_kind(False, False, fold_kind(FOLD, infinity32()))
    opening.retarget(1040.0)
    opening.ride_up_within(1200.0, 320.0, 200.0)
    var closing = GrowTrack.settled(640.0)
    closing.set_kind(False, False, fold_kind(FOLD, infinity32()))
    closing.retarget(120.0)
    _ = closing.hide_above(100.0)
    for c in range(2):
        var original = opening.copy() if c == 0 else closing.copy()
        var shifted = original.copy()
        for tick in range(120):
            if tick == 14:
                shifted.shift_nested_height(32.0)
            elif tick == 34:
                shifted.shift_nested_height(-32.0)
            var delta: Float32 = 32.0 if (tick >= 14 and tick < 34) else Float32(0.0)
            assert_true(abs(shifted.h - delta - original.h) < 0.001, "height")
            assert_true(abs(shifted.lift_amount() - original.lift_amount()) < 0.001, "lift")
            original.step(GROWTH(), edge_FEATHER(), False)
            original.step(GROWTH(), edge_FEATHER(), False)
            shifted.step(GROWTH(), edge_FEATHER(), False)
            shifted.step(GROWTH(), edge_FEATHER(), False)


def test_a_shrinking_child_moves_the_held_folds_clip_limit_with_the_spring() raises:
    var fold = GrowTrack.settled(240.0)
    fold.set_kind(False, False, fold_kind(GROWTH(), 200.0))
    fold.shift_nested_height(-80.0)
    fold.retarget(30.0)
    assert_equal(fold.h + 80.0, 200.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
