# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: mojo run --Werror -I core -I motion core/test_growth.mojo
from std.testing import assert_true, assert_equal, TestSuite
from std.math import isfinite, isnan, inf, nan, round, sqrt
from rune_core.growth import *
from rune_motion.spring import Spring


def FOLD() -> Spring:
    return Spring(0.18, 0.0)


def step_frame(mut t: GrowTrack, fps: Float32, edge: StreamEdge, carrying_tail: Bool, superseded: Bool):
    """`for dt in substeps(1.0 / fps) { t.step_by(dt, GROWTH, edge, carrying_tail, superseded) }`."""
    var ss = substeps(1.0 / fps)
    while True:
        var o = ss.next()
        if not o:
            break
        t.step_by(o.value(), GROWTH(), edge, carrying_tail, superseded)


def fold_kind(spring: Spring, limit: Float32) -> Optional[GlideLimit]:
    return Optional[GlideLimit](GlideLimit(FoldGlide(spring, None), limit))


def run_curve(fps: Float32, dist: Float32, mut ts: List[Float32], mut hs: List[Float32]):
    var t = GrowTrack.settled(0.0)
    t.retarget(dist)
    var acc: Float32 = 0.0
    var dt = 1.0 / fps
    var n = Int(2.0 * fps)
    for k in range(1, n + 1):
        acc += dt
        while acc >= SUBSTEP - 1e-6:
            t.step(GROWTH(), edge_FEATHER(), False)
            acc -= SUBSTEP
        ts.append(Float32(k) * dt)
        hs.append(t.h)


def test_same_curve_at_30_60_120_fps() raises:
    var at = List[Float32]()
    var ah = List[Float32]()
    run_curve(30.0, 457.0, at, ah)
    var ct = List[Float32]()
    var ch = List[Float32]()
    run_curve(120.0, 457.0, ct, ch)
    for i in range(len(at)):
        var found = False
        for j in range(len(ct)):
            if abs(ct[j] - at[i]) < 1e-3:
                assert_true(abs(ah[i] - ch[j]) < 0.5, "curves differ")
                found = True
                break
        assert_true(found)


def test_monotone_and_capped() raises:
    var ts = List[Float32]()
    var hs = List[Float32]()
    run_curve(120.0, 900.0, ts, hs)
    var prev: Float32 = 0.0
    for i in range(len(hs)):
        var h = hs[i]
        assert_true(h >= prev - 1e-4)
        assert_true(h - prev <= CAP_MAX_LONG / 120.0 + 0.01)
        prev = h
    assert_true(abs(hs[len(hs) - 1] - 900.0) < 0.5)


def test_a_whole_row_glides_on_the_spring_alone() raises:
    var t = GrowTrack.settled(0.0)
    t.whole = True
    t.retarget(900.0)
    var prev: Float32 = 0.0
    var speeds = List[Float32]()
    for _ in range(180):
        for _ in range(2):
            t.step(GROWTH(), edge_FEATHER(), True)
        assert_true(t.h >= prev - 1e-4 and t.h <= 900.0, "monotone, no overshoot")
        speeds.append(t.h - prev)
        prev = t.h
    var sum_to: Float32 = 0.0
    for i in range(Int(Float32(0.6) * 120.0)):
        sum_to += speeds[i]
    assert_true(sum_to > 0.98 * 900.0, "past the capped speed")
    assert_true(not t.moving(), "settled within 1.5 s")
    var peak = 0
    var peakv: Float32 = 0.0
    for i in range(len(speeds)):
        if speeds[i] > peakv:
            peak = i
            peakv = speeds[i]
    for i in range(peak):
        assert_true(speeds[i + 1] >= speeds[i] - 1e-3, "rises")
    for i in range(peak, len(speeds) - 1):
        assert_true(speeds[i + 1] <= speeds[i] + SETTLE, "falls")


def jerk(dist: Float32) raises -> Float32:
    var t = GrowTrack.settled(0.0)
    t.whole = True
    t.retarget(dist)
    var prev: Float32 = 0.0
    var step: Float32 = 0.0
    var most: Float32 = 0.0
    for _ in range(360):
        t.step(GROWTH(), edge_FEATHER(), False)
        t.step(GROWTH(), edge_FEATHER(), False)
        most = fmax(most, abs(t.h - prev - step))
        var ns = t.h - prev
        prev = t.h
        step = ns
    assert_true(not t.moving(), "settles")
    return most


def test_a_far_whole_glide_opens_no_harder_than_its_reach() raises:
    var omega: Float32 = 6.2831855 / GROWTH().duration
    var most = WHOLE_REACH * omega * omega / (120.0 * 120.0)
    assert_true(jerk(WHOLE_REACH / 2.0) < 0.6 * most, "a short glide keeps the spring's duration")
    var dists: List[Float32] = [WHOLE_REACH, 900.0, 3600.0]
    for i in range(len(dists)):
        assert_true(jerk(dists[i]) <= most, "far glide")


def test_eases_into_target() raises:
    for s in range(2):
        var t = GrowTrack.settled(0.0)
        t.streaming = s == 1
        t.retarget(300.0)
        var speeds = List[Float32]()
        var prev: Float32 = 0.0
        for _ in range(120):
            for _ in range(4):
                t.step(GROWTH(), edge_FEATHER(), False)
            speeds.append(t.h - prev)
            prev = t.h
        for i in range(len(speeds) - 1):
            assert_true(not (speeds[i] >= 0.5 and speeds[i + 1] <= 0.15 * speeds[i]), "stop-dead")


struct FoldRun(Movable):
    var t: GrowTrack
    var hs: List[Float32]

    def __init__(out self, var t: GrowTrack, var hs: List[Float32]):
        self.t = t^
        self.hs = hs^


def fold_run(from_: Float32, to: Float32, secs: Float32) -> FoldRun:
    """A `fold_glide` row stepped at 120 Hz on a slow stack spring and a slow commit floor."""
    var t = GrowTrack.settled(from_)
    t.whole = True
    t.duration = 1.0
    t.set_kind(False, True, fold_kind(FOLD(), 900.0))
    t.retarget(to)
    var hs = List[Float32]()
    hs.append(t.h)
    for _ in range(Int(secs * 120.0)):
        t.step(GROWTH(), edge_FEATHER(), False)
        t.step(GROWTH(), edge_FEATHER(), False)
        hs.append(t.h)
    return FoldRun(t^, hs^)


def at_secs(hs: List[Float32], secs: Float32) -> Float32:
    return hs[Int(round(secs * 120.0))]


def test_a_fold_glides_on_its_own_spring_however_far() raises:
    var froms: List[Float32] = [40.0, 640.0, 40.0]
    var tos: List[Float32] = [640.0, 40.0, 900.0]
    for c in range(3):
        var from_ = froms[c]
        var to = tos[c]
        var r = fold_run(from_, to, 0.5)
        var left = abs(at_secs(r.hs, FOLD().duration) - to)
        assert_true(left < 0.02 * abs(to - from_), "left at 0.18 s")
        assert_true(not r.t.moving(), "settles within 0.5 s")
        for i in range(len(r.hs) - 1):
            assert_true((r.hs[i + 1] - r.hs[i]) * (to - from_) >= -1e-3, "monotone")
        for i in range(len(r.hs)):
            assert_true(r.hs[i] >= fmin(from_, to) - 1e-3 and r.hs[i] <= fmax(from_, to) + 1e-3, "no overshoot")


def test_a_fold_lands_rather_than_creeping_its_last_sixteenth() raises:
    var froms: List[Float32] = [640.0, 40.0, 3040.0, 41.0, 40.0]
    var tos: List[Float32] = [40.0, 640.0, 40.0, 40.0, 60.0]
    for c in range(5):
        var to = tos[c]
        var t = GrowTrack.settled(froms[c])
        t.whole = True
        t.set_kind(False, True, fold_kind(FOLD(), 900.0))
        t.retarget(to)
        var creeping = 0
        for _ in range(60):
            t.step(GROWTH(), edge_FEATHER(), False)
            t.step(GROWTH(), edge_FEATHER(), False)
            if t.h != to and abs(t.h - to) < SETTLE:
                creeping += 1
        assert_true(creeping <= 2, "creeping frames")
        assert_true(not t.moving() and t.h == to)


def test_a_fold_past_the_window_moves_only_what_shows() raises:
    var r = fold_run(3040.0, 40.0, 0.5)
    assert_equal(r.hs[0], 900.0)
    assert_true(at_secs(r.hs, FOLD().duration) < 40.0 + 18.0)
    assert_true(not r.t.moving() and r.t.h == 40.0)
    var r2 = fold_run(40.0, 3040.0, 0.5)
    assert_true(not r2.t.moving() and r2.t.h == 3040.0)
    var jump = -1
    for i in range(len(r2.hs)):
        if r2.hs[i] > 900.0:
            jump = i
            break
    assert_true(jump > 0)
    assert_true(r2.hs[jump - 1] > 898.0 and r2.hs[jump] == 3040.0)
    assert_true(at_secs(r2.hs, FOLD().duration) > 900.0 - 18.0)
    var vis = fold_run(40.0, 900.0, 0.5)
    var settled = -1
    for i in range(len(vis.hs)):
        if vis.hs[i] == 900.0:
            settled = i
            break
    assert_true(settled >= 0 and jump <= settled + 1, "hidden tail delayed handoff")


def test_a_glide_handed_to_a_whole_row_mid_way_carries_on() raises:
    var t = GrowTrack.settled(40.0)
    t.whole = True
    t.set_kind(False, True, fold_kind(FOLD(), 200.0))
    t.retarget(640.0)
    for _ in range(10):
        t.step(GROWTH(), edge_FEATHER(), False)
    t.set_kind(False, True, None)
    var prev = t.h
    while t.moving():
        t.step(GROWTH(), edge_FEATHER(), False)
        assert_true(t.h - prev < 20.0, "step too large")
        prev = t.h
    assert_true(abs(t.h - 640.0) < 0.01)


def test_a_fold_feathers_its_moving_edge_both_ways() raises:
    var froms: List[Float32] = [40.0, 640.0]
    var tos: List[Float32] = [640.0, 40.0]
    for c in range(2):
        var t = GrowTrack.settled(froms[c])
        t.whole = True
        t.set_kind(False, True, Optional[GlideLimit](GlideLimit(FoldGlide(FOLD(), Optional[Float32](20.0)), infinity32())))
        t.retarget(tos[c])
        var masks = List[Float32]()
        for _ in range(120):
            t.step(GROWTH(), edge_FEATHER(), False)
            t.step(GROWTH(), edge_FEATHER(), False)
            masks.append(t.mask)
        var peak: Float32 = 0.0
        for i in range(len(masks)):
            peak = fmax(peak, masks[i])
        assert_true(abs(peak - 20.0) < 1e-3, "feathers to its own depth")
        assert_true(masks[0] < 6.0, "softens as the spring picks up")
        for i in range(len(masks) - 1):
            assert_true(abs(masks[i + 1] - masks[i]) < 6.0, "no jump in depth")
        assert_equal(masks[len(masks) - 1], 0.0)


def test_a_fold_reversed_mid_glide_keeps_its_velocity() raises:
    var t = GrowTrack.settled(640.0)
    t.whole = True
    t.set_kind(False, True, fold_kind(FOLD(), 900.0))
    t.retarget(40.0)
    for _ in range(12):
        t.step(GROWTH(), edge_FEATHER(), False)
    var h = t.h
    var v = t.v
    assert_true(v < 0.0 and h < 640.0 and h > 40.0)
    t.retarget(640.0)
    assert_equal(t.h, h)
    t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(t.h < h, "carries on shutting for a moment")
    var masks = List[Float32]()
    masks.append(t.mask)
    for _ in range(120):
        t.step(GROWTH(), edge_FEATHER(), False)
        masks.append(t.mask)
    for i in range(len(masks) - 1):
        assert_true(abs(masks[i + 1] - masks[i]) < 3.0, "feather holds through the turn")
    assert_equal(masks[len(masks) - 1], 0.0)
    assert_true(not t.moving() and t.h == 640.0)


def cut_fold() -> GrowTrack:
    var t = GrowTrack.settled(640.0)
    t.set_kind(False, False, fold_kind(FOLD(), 900.0))
    t.retarget(120.0)
    _ = t.hide_above(12.0)
    return t^


def test_a_fold_reopened_by_what_it_was_cut_by_still_feathers() raises:
    var riding = cut_fold()
    assert_true(riding.lift.kind == LiftKind.Riding)
    riding.step(GROWTH(), edge_FEATHER(), False)
    assert_equal(riding.mask, 0.0)
    var t = cut_fold()
    t.retarget(640.0)
    assert_true(t.lift.kind == LiftKind.Easing and t.lift.a == 640.0 and t.lift.b == -1.0, "pinned by the numbers")
    assert_equal(t.lift_amount(), 12.0)
    t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(t.mask > 2.4, "the moving edge softens at once")


def test_a_paused_stream_picks_up_without_a_sluggish_quarter_second() raises:
    var t = GrowTrack.settled(0.0)
    t.set_kind(True, False, None)
    for _ in range(240):
        t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(not t.moving())
    t.retarget(5.0)
    for _ in range(24):
        t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(t.h > 0.6, "0.1 s after a pause it has climbed")


def test_a_paused_streams_feather_collapses_in_a_tenth_of_a_second() raises:
    var t = GrowTrack.settled(100.0)
    t.mask = edge_FEATHER().mask_max
    for _ in range(24):
        t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(t.mask <= 14.0, "already thinning")
    for _ in range(24):
        t.step(GROWTH(), edge_FEATHER(), False)
    assert_equal(t.mask, 0.0)


def test_retarget_keeps_velocity() raises:
    var t = GrowTrack.settled(0.0)
    t.retarget(100.0)
    for _ in range(24):
        t.step(GROWTH(), edge_FEATHER(), False)
    var h = t.h
    var v = t.v
    t.retarget(200.0)
    t.step(GROWTH(), edge_FEATHER(), False)
    assert_true(abs(t.v - v) < abs(v) * 0.5 + 60.0)
    assert_true(t.h > h)


def test_a_linear_edge_feathers_at_once_while_others_ramp() raises:
    var ramped = GrowTrack.settled(0.0)
    var linear = GrowTrack.settled(0.0)
    linear.linear_edge = True
    ramped.retarget(200.0)
    ramped.step(GROWTH(), edge_FEATHER(), False)
    linear.retarget(200.0)
    linear.step(GROWTH(), edge_FEATHER(), False)
    assert_equal(linear.mask, edge_FEATHER().mask_max)
    assert_true(ramped.mask <= CAP_MASK_GROW * SUBSTEP + 1e-4, "the default edge ramps")


def test_streaming_feather_top_never_moves_upward() raises:
    var t = GrowTrack.settled(0.0)
    t.linear_edge = True
    t.set_kind(True, False, None)
    var edge = edge_FEATHER()
    edge.mask_max = 32.0
    edge.floor = 22.0
    edge.shrink = 110.0
    edge.trail = 16.0
    edge.accel = 1100.0
    var best_opaque: Float32 = 0.0
    var targets: List[Float32] = [22.4, 44.8, 67.2, 112.2, 132.2]
    for i in range(len(targets)):
        t.retarget(targets[i])
        for _ in range(80):
            t.step(GROWTH(), edge, False)
            var opaque_top = t.h - t.mask
            assert_true(opaque_top + 1e-3 >= best_opaque, "feather top moved upward (flash)")
            best_opaque = fmax(best_opaque, opaque_top)


def test_streaming_block_jump_stays_jerk_bounded() raises:
    var t = GrowTrack.settled(0.0)
    t.linear_edge = True
    t.set_kind(True, False, None)
    var edge = edge_FEATHER()
    edge.mask_max = 32.0
    edge.floor = 22.0
    edge.shrink = 110.0
    edge.trail = 18.0
    edge.accel = 1000.0
    t.retarget(22.4)
    for _ in range(48):
        t.step(GROWTH(), edge, False)
    t.retarget(67.4)
    var max_step_60: Float32 = 0.0
    for _ in range(40):
        var prev = t.h
        for _ in range(4):
            t.step(GROWTH(), edge, False)
        max_step_60 = fmax(max_step_60, t.h - prev)
    assert_true(max_step_60 < 4.5, "code card mount lurched too hard")


def test_streaming_c2_zero_overshoot_and_exact_pause_landing() raises:
    var t = GrowTrack.settled(0.0)
    t.set_kind(True, False, None)
    var edge = edge_FEATHER()
    t.retarget(22.4)
    for _ in range(720):
        t.step(GROWTH(), edge, False)
        assert_true(t.h <= t.target + 1e-4, "overshoot during pause")
    assert_true(abs(t.target - t.h) < 0.05, "paused 1-line reply stalled short")
    assert_true(t.mask <= 0.01, "paused reply kept stale feather")
    for k in range(2, 13):
        t.retarget(Float32(k) * 22.4)
        for _ in range(11):
            t.step(GROWTH(), edge, False)
            assert_true(t.h <= t.target + 1e-4, "overshoot during burst")
    t.set_kind(False, False, None)
    var frames_60 = 0
    while t.moving() and frames_60 < 60:
        for _ in range(4):
            t.step(GROWTH(), edge, False)
        frames_60 += 1
    assert_true(not t.moving(), "must settle within 1 s after burst")
    assert_true(frames_60 <= 12, "landing too slow after burst")
    assert_equal(t.h, t.target)
    assert_equal(t.mask, 0.0)


def test_ride_up_within_keeps_lift_zero_through_spare_and_reaches_end_at_stage() raises:
    var t = GrowTrack.settled(40.0)
    t.set_kind(False, False, fold_kind(FOLD(), 900.0))
    t.retarget(460.0)
    t.ride_up_within(600.0, 320.0, 420.0)
    assert_true(Bool(t.stop_at()) and t.stop_at().value() == 460.0)
    var hs: List[Float32] = [40.0, 200.0, 459.0, 460.0]
    for i in range(len(hs)):
        t.h = hs[i]
        assert_equal(t.lift_amount(), 0.0)

    var t2 = GrowTrack.settled(40.0)
    t2.set_kind(False, False, fold_kind(FOLD(), 900.0))
    t2.retarget(1040.0)
    t2.ride_up_within(1200.0, 320.0, 200.0)
    assert_true(Bool(t2.stop_at()) and t2.stop_at().value() == 560.0)
    var hs2: List[Float32] = [40.0, 140.0, 240.0]
    for i in range(len(hs2)):
        t2.h = hs2[i]
        assert_equal(t2.lift_amount(), 0.0)
    t2.h = 400.0
    assert_true(abs(t2.lift_amount() - 240.0) < 1e-3, "halfway through sweep")
    t2.h = 560.0
    assert_true(abs(t2.lift_amount() - 480.0) < 1e-3, "at stage")

    var a = GrowTrack.settled(640.0)
    a.set_kind(False, False, fold_kind(FOLD(), 900.0))
    a.retarget(120.0)
    _ = a.hide_above(100.0)
    a.retarget(640.0)
    var b = a.copy()
    a.ride_up(300.0)
    b.ride_up_within(300.0, infinity32(), 250.0)
    assert_equal(a.stop_at().value(), b.stop_at().value())
    assert_true(abs(a.lift_amount() - b.lift_amount()) < 1e-4)


def test_has_lift_and_ride_to_landing_keep_screen_step_under_one_point() raises:
    var edge = edge_FEATHER()
    var t = GrowTrack.settled(54.0)
    assert_true(not t.has_lift())
    t.set_kind(False, False, fold_kind(FOLD(), infinity32()))
    t.retarget(300.0)
    t.ride_up_within(300.0, 320.0, 100.0)
    assert_true(not t.has_lift())

    var tall = GrowTrack.settled(54.0)
    tall.set_kind(False, False, fold_kind(FOLD(), infinity32()))
    tall.retarget(7028.0)
    tall.ride_up_within(7028.0, 110.0, 0.0)
    assert_equal(tall.lift_amount(), 0.0)
    assert_true(tall.has_lift())
    var prev_screen_shift = tall.h + tall.lift_amount()
    var prev_step: Float32 = 0.0
    var frames = 0
    var landed = False
    while tall.moving() and frames < 120:
        var was_staged = tall.staged()
        step_frame(tall, 120.0, edge, False, False)
        var shift = tall.h + tall.lift_amount()
        var step = shift - prev_screen_shift
        assert_true(step >= -1e-3, "screen shift reversed")
        if was_staged and not tall.staged():
            landed = True
            assert_true(abs(step - prev_step) < 1.5, "landed with screen-velocity jump")
        prev_step = step
        prev_screen_shift = shift
        frames += 1
    assert_true(landed, "staged RideTo handoff must clear stage and run landing check")
    assert_true(not tall.staged(), "settled RideTo must clear stage")
    assert_true(not tall.moving() and not tall.has_lift())
    assert_equal(tall.h, 7028.0)
    assert_true(abs(tall.restore - 6864.0) < 2.0, "restore handed off")


def custom_edge() -> StreamEdge:
    var e = edge_FEATHER()
    e.mask_max = 24.0
    e.shrink = 240.0
    e.line_lag = False
    e.trail = 18.0
    e.accel = 1100.0
    return e^


def test_stream_edge_trail_and_accel_keep_continuous_feather_and_smooth_landing() raises:
    var custom = custom_edge()
    var t = GrowTrack.settled(48.0)
    t.set_kind(True, False, None)
    var prev_v: Float32 = 0.0
    var max_dv: Float32 = 0.0
    var masks = List[Float32]()
    var stalls = 0
    for wrap in range(1, 9):
        t.retarget(48.0 + Float32(wrap) * 22.4)
        for f in range(14):
            var h0 = t.h
            step_frame(t, 120.0, custom, False, False)
            var v = (t.h - h0) * 120.0
            if wrap >= 2 and v < 1.0:
                stalls += 1
            if t.h - 48.0 >= 24.0:
                masks.append(t.mask)
            if wrap > 1 or f > 0:
                max_dv = fmax(max_dv, abs(v - prev_v))
            prev_v = v
    assert_equal(stalls, 0)
    var min_mid_mask = inf[DType.float32]()
    for i in range(len(masks)):
        min_mid_mask = fmin(min_mid_mask, masks[i])
    assert_true(min_mid_mask >= 14.0, "bottom feather must stay deep mid-stream")

    t.set_kind(False, False, None)
    var sup = t.copy()
    var v_at_end = prev_v
    var max_land_v: Float32 = 0.0
    var max_land_dv: Float32 = 0.0
    var land_frames = 0
    for _ in range(120):
        if not t.moving():
            break
        var h0 = t.h
        step_frame(t, 120.0, custom, False, False)
        assert_true(not t.superseded(), "last row must keep superseded == false")
        var v = (t.h - h0) * 120.0
        max_land_v = fmax(max_land_v, v)
        max_land_dv = fmax(max_land_dv, abs(v - prev_v))
        prev_v = v
        land_frames += 1
    assert_true(not t.moving() and abs(t.h - t.target) < 1e-3 and t.mask == 0.0)
    assert_true(max_land_v <= v_at_end + 12.0, "landing must not kick velocity")
    assert_true(max_land_dv < 24.0, "landing deceleration must stay smooth")

    var sup_frames = 0
    for _ in range(120):
        if not sup.moving():
            break
        step_frame(sup, 120.0, custom, True, True)
        if sup.moving():
            assert_true(sup.superseded(), "superseded row must report superseded() while climbing")
        sup_frames += 1
    assert_true(not sup.moving() and not sup.superseded() and abs(sup.h - sup.target) < 1e-3)
    assert_true(sup_frames < land_frames, "superseded row must hand off faster")


def test_on_screen_ride_to_settles_cleanly_without_stalling_staged() raises:
    for wf in range(2):
        var g = GrowTrack.settled(54.0)
        if wf == 1:
            g.set_kind(False, False, fold_kind(FOLD(), infinity32()))
        g.retarget(201.0)
        g.ride_up_within(201.0, 320.0, 100.0)
        assert_true(g.staged())
        var frames = 0
        while g.moving() and frames < 240:
            step_frame(g, 120.0, edge_FEATHER(), False, False)
            frames += 1
        assert_true(not g.moving(), "RideTo must finish within 2 s")
        assert_true(not g.staged(), "settled RideTo must clear stage")
        assert_true(abs(g.h - 201.0) <= 1e-4)
        assert_equal(g.v, 0.0)
        assert_equal(g.lift_amount(), 0.0)


def test_short_one_line_streaming_pause_reveals_promptly_without_stalling() raises:
    var edges: List[StreamEdge] = [edge_FEATHER(), custom_edge()]
    var targets: List[Float32] = [18.0, 19.0, 20.0]
    for ei in range(2):
        for ti in range(3):
            var target = targets[ti]
            var t = GrowTrack.settled(0.0)
            t.set_kind(True, False, None)
            t.retarget(target)
            var h_300ms: Float32 = 0.0
            var settled_ms = -1
            for frame in range(1, 121):
                step_frame(t, 120.0, edges[ei], False, False)
                assert_true(t.h <= target + 1e-4, "overshoot")
                if frame == 36:
                    h_300ms = t.h
                if settled_ms < 0 and not t.moving():
                    settled_ms = Int(round(Float32(frame) * 1000.0 / 120.0))
            assert_true(h_300ms >= target * 0.90, "1-line block stalled")
            assert_true(settled_ms >= 0, "1-line paused block must settle well within 1.0 s")
            assert_true(settled_ms <= 550, "1-line block took too long to settle")
            assert_equal(t.h, target)
            assert_equal(t.mask, 0.0)


def climb_speed_at(rem: Float32, rate: Float32) -> Float32:
    var t = GrowTrack.settled(0.0)
    t.set_kind(True, False, None)
    t.target = 1000.0
    var edge = edge_FEATHER()
    for _ in range(120):
        var ss = substeps(1.0 / 120.0)
        while True:
            var o = ss.next()
            if not o:
                break
            t.rate = rate
            t.raw_rate = rate
            t.h = 1000.0 - rem
            t.climb(o.value(), edge, False)
    return t.v


def test_a_steady_climb_passes_the_cushion_edge_without_chattering() raises:
    var rates: List[Float32] = [45.0, 60.0, 90.0, 100.0]
    for ri in range(len(rates)):
        var rate = rates[ri]
        var step: Float32 = 0.1
        var rem = step
        var prev = climb_speed_at(rem, rate)
        while rem < 40.0:
            rem += step
            var v = climb_speed_at(rem, rate)
            assert_true(v >= prev - 0.3, "climb speed reverses")
            assert_true(v - prev < 3.0, "climb speed jumps")
            prev = v
        assert_true(prev > rate, "the climb still climbs at rem=40 pt")


def test_rest_age_counts_only_rest_and_decays_streaming_rate_across_pauses() raises:
    var t = GrowTrack.settled(20.0)
    t.set_kind(True, False, None)
    var target: Float32 = 20.0
    for k in range(70):
        if k % 6 == 0:
            target += 18.0
            t.retarget(target)
        step_frame(t, 120.0, edge_FEATHER(), False, False)
    assert_true(t.age > PACE_RESTART_AFTER, "active climb accumulated age")
    assert_equal(t.rest_age, 0.0)
    while t.moving():
        step_frame(t, 120.0, edge_FEATHER(), False, False)
    var ss = substeps(0.025)
    while True:
        var o = ss.next()
        if not o:
            break
        t.step_by(o.value(), GROWTH(), edge_FEATHER(), False, False)
    assert_true(t.rest_age > 0.0 and t.rest_age < PACE_RESTART_AFTER)
    var rate_before_short = t.rate
    t.retarget(t.target + 20.0)
    assert_true(t.pace.climbing and t.pace.restart == 0.0, "brief pause must not false-trigger restart")
    assert_equal(t.rest_age, 0.0)
    while t.moving():
        step_frame(t, 120.0, edge_FEATHER(), False, False)
    for _ in range(72):
        step_frame(t, 120.0, edge_FEATHER(), False, False)
    assert_true(t.rest_age > PACE_RESTART_AFTER)
    assert_true(t.raw_rate < rate_before_short * 0.25 and t.rate < rate_before_short * 0.4, "stale rate must decay")
    t.retarget(t.target + 20.0)
    assert_true(t.pace.climbing and t.pace.restart > 0.0, "pause exceeding RESTART_AFTER must arm restart")


def test_mount_boost_smoothsteps_and_shrinking_rewrap_ramps_accel_with_j_brake() raises:
    assert_true(abs(mount_boost(0.0, 2.5) - 2.5) < 1e-6)
    assert_true(abs(mount_boost(24.0, 2.5) - 2.5) < 1e-6)
    assert_true(abs(mount_boost(36.0, 2.5) - 1.25) < 1e-6)
    assert_true(abs(mount_boost(48.0, 2.5)) < 1e-6)
    assert_true(abs(mount_boost(80.0, 2.5)) < 1e-6)
    var diff_40 = abs(mount_boost(39.99, 2.5) - mount_boost(40.01, 2.5))
    assert_true(diff_40 < 0.01, "mount_boost stepped across 40 pt")

    var t = GrowTrack.settled(40.0)
    t.set_kind(True, False, None)
    t.retarget(160.0)
    for _ in range(6):
        t.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    var a_before = t.a
    assert_true(a_before > 50.0, "expected positive climbing acceleration")
    t.retarget(t.h - 24.0)
    t.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    var max_drop = PACE_J_BRAKE * SUBSTEP + 1e-3
    assert_true(t.a > 0.0 and (a_before - t.a) <= max_drop, "shrinking rewrap snapped acceleration")


def test_stage_eps_uses_settle_when_aim_equals_target_without_final_frame_pop() raises:
    var fold = Spring(0.20, 0.0)
    for k in range(2):
        var g = GrowTrack.settled(394.5)
        g.set_kind(False, False, fold_kind(fold, infinity32()))
        g.retarget(395.0)
        g.stage = Stage.StopAt(395.0) if k == 0 else Stage.RideTo(395.0)
        g.lift = Lift.NoLift()
        g.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
        assert_true(g.staged() and g.h < 394.9, "must wait for SETTLE instead of snapping at rem=0.5")
    var offscreen = GrowTrack.settled(299.5)
    offscreen.set_kind(False, False, fold_kind(fold, 300.0))
    offscreen.retarget(395.0)
    assert_true(offscreen.stage.kind == StageKind.StopAt and offscreen.stage.at == 300.0)
    offscreen.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(offscreen.staged() and offscreen.h < 300.0, "StopAt(300) handed off with half a point visible")

    var g = GrowTrack.settled(138.0)
    g.set_kind(False, False, fold_kind(fold, infinity32()))
    g.retarget(395.0)
    g.ride_up(257.0)
    assert_true(g.staged())
    var prev_h = g.h
    var have_tail = False
    var prev_tail_dh: Float32 = 0.0
    var frames = 0
    while g.moving() and frames < 120:
        step_frame(g, 60.0, edge_FEATHER(), False, False)
        var dh = g.h - prev_h
        if prev_h > 380.0:
            if have_tail:
                assert_true(dh <= prev_tail_dh + SETTLE, "fold landing popped")
            prev_tail_dh = dh
            have_tail = True
        prev_h = g.h
        frames += 1
    assert_true(have_tail, "must observe settling tail frames above 380 pt")
    assert_true(not g.moving() and not g.staged(), "fold must settle cleanly within 2 s")
    assert_true(abs(g.h - 395.0) <= 1e-4 and g.v == 0.0)


def test_large_coordinate_staged_fold_converges_without_f32_stall() raises:
    var slow = Spring(1.0, 0.0)
    for c in range(3):
        var g = GrowTrack.settled(65000.0)
        g.set_kind(False, False, fold_kind(slow, infinity32()))
        g.retarget(65002.0)
        if c == 0:
            g.stage = Stage.StopAt(65002.0)
            g.lift = Lift.NoLift()
        elif c == 1:
            g.stage = Stage.RideTo(65002.0)
            g.lift = Lift.NoLift()
        else:
            g.stage = Stage.RideTo(65002.0)
            g.lift = Lift.Easing(65002.0, -1.0)
        var frames = 0
        while g.moving() and frames < 240:
            step_frame(g, 60.0, edge_FEATHER(), False, False)
            frames += 1
        assert_true(frames > 15, "must animate smoothly instead of snapping")
        assert_true(not g.moving() and not g.staged(), "stalled")
        assert_true(abs(g.h - 65002.0) <= 1e-4 and g.v == 0.0)


def test_lower_edge_finishes_the_visible_fraction_before_cutting_the_hidden_tail() raises:
    var r = fold_run(300.0, 1311.0, 1.0)
    assert_equal(r.t.h, 1311.0)
    var last_visible: Float32 = 0.0
    for i in range(len(r.hs) - 1, -1, -1):
        if r.hs[i] < 900.0:
            last_visible = r.hs[i]
            break
    assert_true(900.0 - last_visible < 0.1, "landed early")
    for i in range(len(r.hs)):
        assert_true(r.hs[i] <= 900.0 or r.hs[i] == 1311.0)


def test_non_finite_targets_zero_or_negative_dt_and_negative_catch_up() raises:
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var bad_edge: List[Float32] = [-1.0, -0.01, 0.0, nan32, inf32, -inf32]
    for ci in range(len(bad_edge)):
        for di in range(len(bad_edge)):
            var edge = edge_FEATHER()
            edge.catch_up = bad_edge[ci]
            edge.duration = bad_edge[di]
            var t = GrowTrack.settled(0.0)
            t.streaming = True
            t.retarget(20.0)
            t.step_by(SUBSTEP, GROWTH(), edge, False, False)
            assert_true(isfinite(t.h) and isfinite(t.v) and isfinite(t.target) and isfinite(t.age) and isfinite(t.mask), "non-finite state")
            assert_true(t.h >= 0.0 and t.h <= 20.0)

    var t = GrowTrack.settled(10.0)
    t.retarget(100.0)
    t.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    var s_h = t.h
    var s_v = t.v
    var s_target = t.target
    var s_age = t.age
    var s_mask = t.mask
    var s_exact = t.exact_h()
    var dts: List[Float32] = [0.0, -0.0, -SUBSTEP, -1.0, nan32, inf32, -inf32]
    for i in range(len(dts)):
        var ss = substeps(dts[i])
        assert_true(not ss.next(), "substeps count")
        t.step_by(dts[i], GROWTH(), edge_FEATHER(), False, False)
        assert_true(t.h == s_h and t.v == s_v and t.target == s_target and t.age == s_age and t.mask == s_mask and t.exact_h() == s_exact)
        assert_true(not isnan(t.v))
    t.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(t.h > s_h and isfinite(t.v) and t.v > 0.0)

    var bads: List[Float32] = [nan32, inf32, -inf32]
    for i in range(3):
        var s = GrowTrack.settled(bads[i])
        assert_true(s.h == 0.0 and s.target == 0.0 and s.exact_h() == 0.0)
        assert_true(not s.moving())

    var fold = GrowTrack.settled(640.0)
    fold.set_kind(False, False, fold_kind(FOLD(), infinity32()))
    fold.retarget(120.0)
    assert_equal(fold.hide_above(12.0), 12.0)
    var f_h = fold.h
    var f_target = fold.target
    var f_lift = fold.lift_amount()
    var f_moving = fold.moving()
    for i in range(3):
        fold.retarget(bads[i])
        assert_true(fold.h == f_h and fold.target == f_target and fold.lift_amount() == f_lift and fold.moving() == f_moving)
        assert_true(fold.motion.fold and fold.motion.shut and fold.motion.limit == inf32)
    fold.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(fold.motion.fold and fold.motion.limit == inf32)
    assert_true(isfinite(fold.h) and isfinite(fold.v) and fold.h < f_h)

    var corrupt = GrowTrack.settled(10.0)
    corrupt.h = nan32
    corrupt.v = nan32
    corrupt.target = inf32
    corrupt.age = nan32
    corrupt.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(corrupt.h == 0.0 and corrupt.v == 0.0 and corrupt.target == 0.0 and corrupt.age == 0.0)
    assert_true(isfinite(corrupt.exact_h()) and not corrupt.moving())

    var keep_h = GrowTrack.settled(40.0)
    keep_h.target = -inf32
    keep_h.age = -2.0
    keep_h.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(keep_h.h == 40.0 and keep_h.target == 40.0 and keep_h.age == 0.0)

    var bad_exact = GrowTrack.settled(40.0)
    bad_exact.h = 10.0
    bad_exact.h_exact = nan[DType.float64]()
    bad_exact.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(bad_exact.h == 40.0 and bad_exact.exact_h() == 40.0)

    var huge_dur = GrowTrack.settled(0.0)
    huge_dur.streaming = True
    huge_dur.duration = Float32.max_finite
    huge_dur.retarget(20.0)
    var he = edge_FEATHER()
    he.duration = 2.0
    huge_dur.step_by(SUBSTEP, GROWTH(), he, False, False)
    assert_true(isfinite(huge_dur.h) and isfinite(huge_dur.v) and huge_dur.h > 0.0)


def test_span_scaled_spring_durations_out_of_range_never_panic() raises:
    var whole = GrowTrack.settled(0.0)
    whole.whole = True
    whole.duration = 6000.0
    whole.retarget(1200.0)
    assert_equal(whole.span, 1200.0)
    whole.step(GROWTH(), edge_FEATHER(), False)
    assert_true(isfinite(whole.h) and isfinite(whole.v) and isfinite(whole.mask))

    var fold_ride = GrowTrack.settled(0.0)
    fold_ride.set_kind(False, False, fold_kind(FOLD(), infinity32()))
    fold_ride.retarget(1.0e12)
    fold_ride.ride_up_within(1.0e12, 1.0e12, 0.0)
    fold_ride.step(GROWTH(), edge_FEATHER(), False)
    assert_true(isfinite(fold_ride.h) and isfinite(fold_ride.v) and fold_ride.h > 0.0 and fold_ride.h <= 1.0e12)

    var bad_spans: List[Float32] = [Float32.max_finite, inf[DType.float32](), nan[DType.float32](), -10.0]
    for i in range(len(bad_spans)):
        whole.span = bad_spans[i]
        whole.step(GROWTH(), edge_FEATHER(), False)
        assert_true(isfinite(whole.h) and isfinite(whole.v) and isfinite(whole.mask))
        fold_ride.span = bad_spans[i]
        fold_ride.step(GROWTH(), edge_FEATHER(), False)
        assert_true(isfinite(fold_ride.h) and isfinite(fold_ride.v) and isfinite(fold_ride.mask))
    assert_true(fold_ride.stage.kind == StageKind.RideTo)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
