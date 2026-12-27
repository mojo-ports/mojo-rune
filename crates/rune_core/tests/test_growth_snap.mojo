# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/snap_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: mojo run --Werror --fp-mode contract=off -I core -I motion core/test_growth_snap.mojo
from std.testing import assert_true, assert_equal, TestSuite
from std.math import isnan, nan
from rune_core.growth import *
from rune_core.growth_testutil import *
from rune_motion.spring import Spring


def test_spring_none_unfeathered_snaps_in_one_step() raises:
    var t = GrowTrack.settled(0.0)
    t.retarget(240.0)
    t.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), False, False)
    assert_true(t.h == 240.0 and t.exact_h() == 240.0 and t.v == 0.0 and t.mask == 0.0)
    assert_true(not t.moving())

    t.retarget(0.0)
    t.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), True, False)
    assert_true(t.h == 0.0 and t.exact_h() == 0.0 and t.v == 0.0 and t.mask == 0.0)
    assert_true(not t.moving())

    var mid = GrowTrack.settled(20.0)
    mid.whole = True
    mid.duration = 0.25
    mid.mask = 12.0
    mid.retarget(180.0)
    var scaled = edge_NO_MASK()
    scaled.duration = 2.0
    mid.step_by(1e-7, Spring.NONE(), scaled, False, False)
    assert_true(mid.h == 180.0 and mid.exact_h() == 180.0 and mid.v == 0.0 and mid.mask == 0.0)
    assert_true(not mid.moving())

    var rest = GrowTrack.settled(100.0)
    rest.mask = 12.0
    assert_true(rest.moving())
    rest.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), False, False)
    assert_true(rest.h == 100.0 and rest.v == 0.0 and rest.mask == 0.0)
    assert_true(not rest.moving())

    var rest_keep = GrowTrack.settled(100.0)
    rest_keep.mask = 12.0
    rest_keep.step_by(SUBSTEP, GROWTH(), edge_NO_MASK(), False, False)
    assert_true(rest_keep.mask > 0.0 and rest_keep.moving())


def test_spring_none_preserves_streaming_feathered_fold_and_real_springs() raises:
    var capped = GrowTrack.settled(0.0)
    capped.retarget(240.0)
    capped.step_by(SUBSTEP, GROWTH(), edge_NO_MASK(), False, False)
    assert_true(capped.h < 5.0 and capped.moving(), "expected capped ramp")

    var feathered = GrowTrack.settled(0.0)
    feathered.retarget(240.0)
    feathered.step_by(SUBSTEP, Spring.NONE(), edge_FEATHER(), False, False)
    assert_true(feathered.h < 5.0 and feathered.moving(), "expected feathered ramp")

    var paced = GrowTrack.settled(0.0)
    paced.set_kind(True, False, None)
    paced.retarget(240.0)
    paced.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), False, False)
    assert_true(paced.h < 240.0 and paced.moving(), "expected paced stream")

    var raw_stream = GrowTrack.settled(0.0)
    raw_stream.streaming = True
    raw_stream.retarget(240.0)
    raw_stream.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), False, False)
    assert_true(raw_stream.h < 5.0 and raw_stream.moving(), "expected streaming ramp")

    var fold = GrowTrack.settled(40.0)
    fold.set_kind(False, False, fold_kind(Spring(0.18, 0.0), infinity32()))
    fold.retarget(240.0)
    fold.step_by(SUBSTEP, Spring.NONE(), edge_NO_MASK(), False, False)
    assert_true(fold.h > 40.0 and fold.h < 240.0 and fold.moving(), "expected fold glide")


def assert_track_bits_eq(a: GrowTrack, b: GrowTrack, label: String) raises:
    assert_true(same_f(a.h, b.h), label + ": h")
    assert_true(same_f(a.v, b.v), label + ": v")
    assert_true(same_f(a.target, b.target), label + ": target")
    assert_true(same_f(a.age, b.age), label + ": age")
    assert_true(same_f(a.mask, b.mask), label + ": mask")
    assert_true(same_f(a.a, b.a), label + ": a")
    assert_true(same_f(a.rate, b.rate), label + ": rate")
    assert_true(same_f(a.raw_rate, b.raw_rate), label + ": raw_rate")
    assert_true(same_f(a.rest_age, b.rest_age), label + ": rest_age")
    assert_true(bits64(a.h_exact) == bits64(b.h_exact), label + ": h_exact")
    assert_true(same_f(a.restore, b.restore), label + ": restore")
    assert_true(Bool(a.rested_at) == Bool(b.rested_at), label + ": rested_at")
    assert_true(same_opt(a.give, b.give), label + ": give")
    assert_true(same_opt(a.lift_cap, b.lift_cap), label + ": lift_cap")
    assert_true(pace_eq(a.pace, b.pace) and stage_eq(a.stage, b.stage) and lift_eq(a.lift, b.lift) and motion_eq(a.motion, b.motion), label + ": enums")
    assert_true(a.streaming == b.streaming and a.whole == b.whole and a.linear_edge == b.linear_edge and a.was_moving == b.was_moving, label + ": flags")


def mutated(which: Int) -> GrowTrack:
    var t = GrowTrack.settled(32.0)
    var nan32 = nan[DType.float32]()
    if which == 0:
        t.v = -0.0
    elif which == 1:
        t.a = -0.0
    elif which == 2:
        t.mask = -0.0
    elif which == 3:
        t.raw_rate = -0.0
    elif which == 4:
        t.rate = -0.0
    elif which == 5:
        t.rest_age = -0.0
    elif which == 6:
        t.age = -0.1
    elif which == 7:
        t.age = nan32
    elif which == 8:
        t.target = nan32
    elif which == 9:
        t.h = nan32
    elif which == 10:
        t.h_exact = 32.0 + 1e-12
    elif which == 11:
        t.target = 32.0 + 1e-5
    elif which == 12:
        t.set_exact_h(1e-5)
        t.target = 32.0
    elif which == 13:
        t.rested_at = Optional[Float64](1.0)
    elif which == 14:
        t.begin_pace()
    elif which == 15:
        t.stage = Stage.StopAt(32.0)
    elif which == 16:
        t.lift = Lift.Easing(1.0, 0.0)
    else:
        t.lift_cap = Optional[Float32](2.0)
    return t^


def test_is_fully_idle_and_exp_guard_preserve_bit_exact_step_by() raises:
    var hs: List[Float32] = [0.0, 1e-5, 32.0]
    for i in range(3):
        var t = GrowTrack.settled(hs[i])
        assert_true(t.is_fully_idle(), "settled must be fully idle")
        var before = t.copy()
        t.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
        assert_track_bits_eq(t, before, "settled noop")

    var neg_zero_h = GrowTrack.settled(0.0)
    neg_zero_h.h = -0.0
    neg_zero_h.target = -0.0
    neg_zero_h.h_exact = -0.0
    assert_true(neg_zero_h.is_fully_idle())
    var mixed_zero = GrowTrack.settled(0.0)
    mixed_zero.target = -0.0
    assert_true(not mixed_zero.is_fully_idle())
    mixed_zero.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(bits(mixed_zero.h) == bits(Float32(-0.0)))

    for w in range(18):
        var t = mutated(w)
        assert_true(not t.is_fully_idle(), "must not report idle")

    var shut_fold = GrowTrack.settled(32.0)
    shut_fold.motion = Motion.Fold(GROWTH(), None, infinity32(), True)
    shut_fold.lift = Lift.Riding(60.0)
    assert_true(shut_fold.is_fully_idle())
    var before_shut = shut_fold.copy()
    shut_fold.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_track_bits_eq(shut_fold, before_shut, "shut fold idle")

    var dec = GrowTrack.settled(32.0)
    dec.streaming = True
    dec.raw_rate = 120.0
    dec.rate = 45.0
    assert_true(not dec.is_fully_idle())
    var exp_raw: Float32 = 120.0
    var exp_rate: Float32 = 45.0
    for _ in range(8):
        dec.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
        exp_raw *= exp(-SUBSTEP / PACE_TAU_RATE)
        exp_rate += (exp_raw - exp_rate) * (1.0 - exp(-SUBSTEP / PACE_TAU_SMOOTH))
        assert_true(bits(dec.raw_rate) == bits(exp_raw))
        assert_true(bits(dec.rate) == bits(exp_rate))
    for _ in range(16):
        dec.step_by(100.0, GROWTH(), edge_FEATHER(), False, False)
    assert_true(bits(dec.raw_rate) == 0 and bits(dec.rate) == 0)
    assert_true(dec.is_fully_idle(), "decayed rates must return to idle")

    var nz_rate = GrowTrack.settled(32.0)
    nz_rate.streaming = True
    nz_rate.raw_rate = -0.0
    nz_rate.rate = -0.0
    nz_rate.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(bits(nz_rate.raw_rate) == bits(Float32(-0.0)))
    assert_true(bits(nz_rate.rate) == bits(Float32(0.0)))

    var nan_rate = GrowTrack.settled(32.0)
    nan_rate.streaming = True
    nan_rate.raw_rate = nan[DType.float32]()
    nan_rate.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
    assert_true(isnan(nan_rate.raw_rate) and isnan(nan_rate.rate))

    var neg_shrink_t = GrowTrack.settled(32.0)
    var neg_edge = edge_FEATHER()
    neg_edge.shrink = -10.0
    neg_shrink_t.step_by(SUBSTEP, GROWTH(), neg_edge, False, False)
    assert_true(bits(neg_shrink_t.mask) == bits(Float32(10.0) * SUBSTEP))

    var rt = GrowTrack.settled(32.0)
    rt.retarget(64.0)
    assert_true(not rt.is_fully_idle())
    for _ in range(480):
        rt.step_by(SUBSTEP, GROWTH(), edge_FEATHER(), False, False)
        if not rt.moving():
            break
    assert_true(rt.is_fully_idle())
    assert_equal(rt.h, 64.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
