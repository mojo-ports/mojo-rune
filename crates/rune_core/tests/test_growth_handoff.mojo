# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/handoff_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: mojo run --Werror -I core -I motion core/test_growth_handoff.mojo
from std.testing import assert_true, assert_equal, TestSuite
from std.math import isnan, nan
from rune_core.growth import *
from rune_core.growth_testutil import *
from rune_motion.spring import Spring


def FOLD() -> Spring:
    return Spring(0.20, 0.0)


def fk(limit: Float32) -> Optional[GlideLimit]:
    return fold_kind(FOLD(), limit)


def test_ride_to_streaming_handoff_never_diverges_lift() raises:
    var fpss: List[Float32] = [60.0, 120.0]
    for fi in range(2):
        var fps = fpss[fi]
        for keep in range(2):
            var keep_glide = keep == 1
            var g = GrowTrack.settled(28.0)
            g.set_kind(False, False, fk(infinity32()))
            g.retarget(2500.0)
            g.ride_up_within(2472.0, 320.0, 560.0)
            var stage = g.stop_at().value()
            assert_true(abs(stage - 908.0) < 1e-4, "expected stage=908")
            var flipped = False
            var max_frames = Int(fps * 3.0)
            for _ in range(max_frames):
                if not flipped and g.h >= 620.0:
                    assert_true(g.staged(), "expected active RideTo")
                    g.set_kind(True, False, fk(infinity32()) if keep_glide else None)
                    assert_true(g.staged() and not g.paced(), "streaming must wait for RideTo to land")
                    flipped = True
                step_frame(g, fps, edge_FEATHER(), False, False)
                var lift = g.lift_amount()
                var ceiling = fmax(g.target - stage, 0.0)
                assert_true(lift >= 0.0 and lift <= ceiling + 1e-3, "lift exceeded ceiling")
                assert_true(g.h + lift <= g.target + 1e-2, "h + lift > target")
                if not g.moving():
                    break
            assert_true(flipped, "expected track to cross h >= 620 pt before landing")
            assert_true(not g.moving() and not g.staged(), "RideTo must settle cleanly")
            assert_true(abs(g.h - 2500.0) <= 1e-4)
            assert_equal(g.lift_amount(), 0.0)
            assert_equal(g.mask, 0.0)
            assert_true(g.streaming and g.paced(), "deferred streaming must activate Pace::Climbing on landing")
            assert_true(not g.motion.fold)

    var growing = GrowTrack.settled(28.0)
    growing.set_kind(False, False, fk(infinity32()))
    growing.retarget(2500.0)
    growing.ride_up_within(2472.0, 320.0, 560.0)
    var stage = growing.stop_at().value()
    var flipped = False
    var grew = False
    for _ in range(360):
        if not flipped and growing.h >= 620.0:
            growing.set_kind(True, False, None)
            flipped = True
        if flipped and not grew and growing.h >= 720.0:
            var before = growing.lift_amount()
            growing.retarget(2522.0)
            assert_true(Bool(growing.stop_at()) and growing.stop_at().value() == stage, "growing retarget must preserve active RideTo stage")
            assert_true(abs(growing.lift_amount() - before) < 1e-2, "lift jumped on retarget")
            grew = True
        step_frame(growing, 120.0, edge_FEATHER(), False, False)
        assert_true(growing.lift_amount() <= fmax(growing.target - stage, 0.0) + 1e-3)
        if not growing.moving():
            break
    assert_true(grew and not growing.moving() and not growing.staged() and growing.paced())
    assert_true(abs(growing.h - 2522.0) <= 1e-4 and growing.lift_amount() == 0.0)

    var shrinking = GrowTrack.settled(28.0)
    shrinking.set_kind(False, False, fk(infinity32()))
    shrinking.retarget(2500.0)
    shrinking.ride_up_within(2472.0, 320.0, 560.0)
    while shrinking.h < 620.0:
        step_frame(shrinking, 120.0, edge_FEATHER(), False, False)
    shrinking.set_kind(True, False, None)
    var lift_at_shrink = shrinking.lift_amount()
    shrinking.retarget(500.0)
    assert_true(not shrinking.staged() and shrinking.paced() and not shrinking.motion.fold)
    assert_true(abs(shrinking.lift_amount() - lift_at_shrink) < 1e-2)
    var peak_h = shrinking.h
    var prev_lift = lift_at_shrink
    for _ in range(360):
        step_frame(shrinking, 120.0, edge_FEATHER(), False, False)
        peak_h = fmax(peak_h, shrinking.h)
        var lift = shrinking.lift_amount()
        assert_true(lift <= lift_at_shrink + 1e-3, "braking overshoot pushed lift above start")
        assert_true(lift <= prev_lift + 1e-3, "lift must decay monotonically across braking overshoot")
        prev_lift = lift
        if not shrinking.moving():
            break
    assert_true(peak_h > 635.0, "expected brake_rewrap momentum overshoot past 635 pt")
    assert_true(not shrinking.moving() and abs(shrinking.h - 500.0) <= 1e-4 and shrinking.lift_amount() == 0.0)

    for c in range(2):
        var target: Float32 = 201.0 if c == 0 else Float32(2500.0)
        var limit: Float32 = infinity32() if c == 0 else Float32(900.0)
        var ride = c == 0
        var g = GrowTrack.settled(28.0)
        g.set_kind(False, False, fk(limit))
        g.retarget(target)
        if ride:
            g.ride_up_within(target - 28.0, 320.0, 100.0)
        var trigger: Float32 = 100.0 if ride else Float32(400.0)
        while g.h < trigger:
            step_frame(g, 120.0, edge_FEATHER(), False, False)
        g.set_kind(True, False, None)
        assert_true(g.staged() and not g.paced())
        for _ in range(360):
            step_frame(g, 120.0, edge_FEATHER(), False, False)
            if not g.moving():
                break
        assert_true(not g.moving() and not g.staged() and g.paced() and not g.motion.fold)
        assert_true(abs(g.h - target) <= 1e-4 and g.lift_amount() == 0.0)


def test_deferred_stage_preserves_spare_lift_start_across_tiny_slope_and_aim_retargets() raises:
    var tiny = GrowTrack.settled(28.0)
    tiny.set_kind(False, False, fk(infinity32()))
    tiny.retarget(910.0)
    tiny.ride_up_within(882.0, 320.0, 560.0)
    tiny.set_exact_h(400.0)
    tiny.set_kind(True, False, None)
    tiny.retarget(2500.0)
    var hs: List[Float64] = [400.0, 500.0, 588.0]
    for i in range(3):
        tiny.set_exact_h(hs[i])
        assert_equal(tiny.lift_amount(), 0.0)
    tiny.set_exact_h(908.0)
    assert_true(abs(tiny.lift_amount() - 1592.0) < 1e-2)

    var aim = GrowTrack.settled(28.0)
    aim.set_kind(False, False, fk(infinity32()))
    aim.retarget(2500.0)
    aim.ride_up_within(2472.0, 320.0, 560.0)
    aim.set_exact_h(400.0)
    aim.set_kind(True, False, None)
    aim.retarget(908.0)
    assert_true(aim.lift.kind == LiftKind.Plain)
    assert_true(Bool(aim.stage_lift_start) and aim.stage_lift_start.value() == 588.0)
    aim.set_exact_h(500.0)
    aim.retarget(2500.0)
    var hs2: List[Float64] = [500.0, 588.0]
    for i in range(2):
        aim.set_exact_h(hs2[i])
        assert_equal(aim.lift_amount(), 0.0)
    aim.set_exact_h(908.0)
    assert_true(abs(aim.lift_amount() - 1592.0) < 1e-2)

    aim.set_exact_h(500.0)
    aim.shift_nested_height(50.0)
    assert_true(Bool(aim.stage_lift_start) and aim.stage_lift_start.value() == 638.0)
    aim.retarget(2600.0)
    aim.set_exact_h(600.0)
    assert_equal(aim.lift_amount(), 0.0)
    aim.set_exact_h(958.0)
    assert_true(abs(aim.lift_amount() - 1642.0) < 1e-2)

    aim.set_exact_h(700.0)
    var before = aim.lift_amount()
    assert_true(before > 100.0)
    aim.retarget(2650.0)
    assert_true(abs(aim.lift_amount() - before) < 1e-2, "lift jumped")
    aim.set_exact_h(958.0)
    assert_true(abs(aim.lift_amount() - 1692.0) < 1e-2)


def test_streaming_climbing_to_fold_collapse_uses_fold_spring_not_brake_rewrap() raises:
    var limits: List[Float32] = [600.0, 900.0, infinity32()]
    var maxs: List[Float32] = [0.40, 0.45, 0.50]
    for c in range(3):
        var limit = limits[c]
        var max_secs = maxs[c]
        var g = GrowTrack.settled(2500.0)
        g.set_kind(True, False, None)
        g.rate = 180.0
        g.raw_rate = 220.0
        g.a = 900.0
        g.rest_age = 0.12
        g.rested_at = Optional[Float64](4.5)
        assert_true(g.paced())
        g.set_kind(False, False, fk(limit))
        g.retarget(28.0)
        assert_true(not g.pace.climbing, "collapse must reset Pace::Climbing")
        assert_true(g.rate == 0.0 and g.raw_rate == 0.0 and g.a == 0.0 and g.rest_age == 0.0 and not g.rested_at)
        var frames = 0
        while g.moving() and frames < 240:
            if frames == 6:
                var v_before = g.v
                assert_true(v_before < -100.0, "expected brisk closing velocity")
                g.set_kind(False, False, fk(limit))
                assert_equal(g.v, v_before)
            step_frame(g, 120.0, edge_FEATHER(), False, False)
            frames += 1
        var secs = Float32(frames) / 120.0
        assert_true(not g.moving() and secs < max_secs, "expected fold spring to settle quickly")
        assert_true(abs(g.h - 28.0) <= 1e-4)

    var rev = GrowTrack.settled(2500.0)
    rev.set_kind(True, False, None)
    rev.retarget(28.0)
    rev.set_kind(False, False, fk(900.0))
    rev.step(GROWTH(), edge_FEATHER(), False)
    assert_true(not rev.pace.climbing)
    var frames = 0
    while rev.moving() and frames < 240:
        step_frame(rev, 120.0, edge_FEATHER(), False, False)
        frames += 1
    assert_true(not rev.moving() and Float32(frames) / 120.0 < 0.50, "reversed order took too long")


def test_set_stage_free_reinterpolates_non_converging_lift_to_target() raises:
    var g = GrowTrack.settled(28.0)
    g.retarget(2500.0)
    g.ride_up_within(2472.0, 320.0, 560.0)
    g.set_exact_h(620.0)
    var before = g.lift_amount()
    assert_true(before > 100.0)
    g.set_stage_free()
    assert_true(g.stage.kind == StageKind.Free)
    assert_true(abs(g.lift_amount() - before) < 1e-3, "lift jumped")
    assert_true(g.lift.kind == LiftKind.Easing, "expected easing lift")
    assert_true(abs(g.lift.a + g.lift.b * g.target) < 1e-3, "expected 0 at target")

    var spare = GrowTrack.settled(28.0)
    spare.retarget(2500.0)
    spare.ride_up_within(2472.0, 320.0, 560.0)
    spare.set_exact_h(400.0)
    spare.set_stage_free()
    assert_true(spare.lift.kind == LiftKind.Plain)

    var tiny = GrowTrack.settled(28.0)
    tiny.target = 620.0
    tiny.set_exact_h(620.0 - 5e-5)
    tiny.stage = Stage.RideTo(908.0)
    tiny.lift = Lift.Easing(-2925.3, 4.975)
    tiny.set_stage_free()
    assert_true(tiny.stage.kind == StageKind.Free and tiny.lift.kind == LiftKind.Plain)

    var ok = GrowTrack.settled(300.0)
    ok.target = 640.0
    ok.stage = Stage.StopAt(500.0)
    ok.lift = Lift.Easing(640.0, -1.0)
    ok.set_stage_free()
    assert_true(lift_eq(ok.lift, Lift.Easing(640.0, -1.0)))

    var riding = GrowTrack.settled(300.0)
    riding.stage = Stage.StopAt(500.0)
    riding.lift = Lift.Riding(640.0)
    riding.set_stage_free()
    assert_true(lift_eq(riding.lift, Lift.Riding(640.0)))

    var free = GrowTrack.settled(300.0)
    free.lift = Lift.Easing(-100.0, 2.0)
    free.set_stage_free()
    assert_true(lift_eq(free.lift, Lift.Easing(-100.0, 2.0)))

    var bad = GrowTrack.settled(300.0)
    bad.target = 640.0
    bad.stage = Stage.RideTo(500.0)
    bad.lift = Lift.Easing(nan[DType.float32](), 1.0)
    bad.set_stage_free()
    assert_true(bad.lift.kind == LiftKind.Plain)


def test_spare_only_opening_growing_past_aim_releases_stage_without_lift_jump() raises:
    var g = GrowTrack.settled(28.0)
    g.set_kind(False, False, fk(900.0))
    g.retarget(400.0)
    g.ride_up_within(400.0 - 28.0, 320.0, 560.0)
    assert_true(stage_eq(g.stage, Stage.RideTo(400.0)))
    assert_true(Bool(g.stage_lift_start) and g.stage_lift_start.value() == 400.0)
    g.set_exact_h(200.0)
    assert_equal(g.lift_amount(), 0.0)
    g.set_kind(True, False, None)
    assert_true(stage_eq(g.stage, Stage.RideTo(400.0)))
    g.retarget(2500.0)
    assert_true(g.stage.kind == StageKind.Free)
    assert_true(not g.stage_lift_start)
    assert_true(g.lift_amount() <= 1e-4, "lift must not jump on zero-length ramp")
    assert_true(g.paced())
    assert_equal(g.target, 2500.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
