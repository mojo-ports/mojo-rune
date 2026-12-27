# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/playback_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan, isfinite
from std.hash import hash
from std.memory import bitcast
from rune_motion.playback import *

comptime NaN = nan[DType.float64]()
comptime INF = inf[DType.float64]()
comptime FMAX64: Float64 = 1.7976931348623157e308
comptime FMAX32: Float32 = 3.4028235e38


def near(a: Float64, b: Float64, tol: Float64 = 1e-9) -> Bool:
    return abs(a - b) < tol


def A() -> AnimPlayback:
    return AnimPlayback.AUTO()


def test_playback_builders_normalize_and_hash_canonically() raises:
    assert_true(AnimPlayback() == A())
    assert_true(A().is_auto())
    assert_true(not AnimPlayback.play().is_auto())
    assert_true(AnimPlayback.play().is_playing())
    assert_true(AnimPlayback.paused().is_paused())
    assert_equal(AnimPlayback.progress(-0.5).explicit_progress().value(), 0.0)
    assert_equal(AnimPlayback.progress(1.5).explicit_progress().value(), 1.0)
    assert_equal(AnimPlayback.progress(nan[DType.float32]()).explicit_progress().value(), 0.0)
    assert_equal(AnimPlayback.progress(inf[DType.float32]()).explicit_progress().value(), 1.0)
    assert_equal(AnimPlayback.progress(-inf[DType.float32]()).explicit_progress().value(), 0.0)
    assert_equal(AnimPlayback.progress(-0.0).explicit_progress().value(), 0.0)
    assert_equal(AnimPlayback.seconds(-1.0).explicit_seconds().value(), 0.0)
    assert_equal(AnimPlayback.seconds(nan[DType.float32]()).explicit_seconds().value(), 0.0)
    assert_equal(AnimPlayback.seconds(0.75).explicit_seconds().value(), 0.75)
    assert_equal(hash(AnimPlayback.seconds(-0.0)), hash(AnimPlayback.seconds(0.0)))
    assert_equal(hash(AnimPlayback.progress(-0.0)), hash(AnimPlayback.progress(0.0)))
    assert_equal(AnimPlayback.play().speed(nan[DType.float32]()).speed_factor(), 1.0)
    assert_equal(bitcast[DType.uint32](AnimPlayback.play().speed(-0.0).speed_factor()), UInt32(0))
    assert_equal(AnimPlayback.play().speed(2.0).reverse().speed_factor(), -2.0)
    assert_equal(AnimPlayback.play().speed(0.0).reverse().speed_factor(), -1.0)
    assert_equal(AnimPlayback.play().speed(2.5).reversed(True).speed_factor(), -2.5)
    assert_equal(AnimPlayback.play().speed(-2.5).reversed(False).speed_factor(), 2.5)
    assert_equal(hash(AnimPlayback.play().speed(-0.0)), hash(AnimPlayback.play().speed(0.0)))
    assert_true(AnimPlayback.play().resolve_loop(False) == AnimLoop.Once)
    assert_true(AnimPlayback.play().resolve_loop(True) == AnimLoop.Loop)
    assert_true(AnimPlayback.play().once().resolve_loop(True) == AnimLoop.Once)
    assert_true(AnimPlayback.play().looping().resolve_loop(False) == AnimLoop.Loop)
    assert_true(AnimPlayback.play().ping_pong().resolve_loop(False) == AnimLoop.PingPong)


def test_once_forward_and_mid_flight_reverse_and_pause_resume() raises:
    var clock = PlaybackClock.new()
    var dur = 1.0
    var s0 = clock.advance(AnimPlayback.play().once(), dur, False, 10.0, False)
    assert_true(near(s0.sample_t, 0.0) and s0.advancing and s0.velocity == 1.0)
    var s1 = clock.advance(AnimPlayback.play().once(), dur, False, 10.4, False)
    assert_true(near(s1.sample_t, 0.4) and s1.advancing)
    var s2 = clock.advance(AnimPlayback.paused(), dur, False, 10.5, False)
    assert_true(near(s2.sample_t, 0.5) and not s2.advancing)
    var s3 = clock.advance(AnimPlayback.paused(), dur, False, 15.0, False)
    assert_true(near(s3.sample_t, 0.5) and not s3.advancing)
    var rev = AnimPlayback.play().once().speed(-2.0)
    var s4 = clock.advance(rev, dur, False, 15.0, False)
    assert_true(near(s4.sample_t, 0.5) and s4.advancing and s4.velocity == -2.0)
    var s5 = clock.advance(rev, dur, False, 15.1, False)
    assert_true(near(s5.sample_t, 0.3) and s5.advancing)
    var s6 = clock.advance(rev, dur, False, 15.3, False)
    assert_true(near(s6.sample_t, 0.0) and not s6.advancing)
    var s7 = clock.advance(AnimPlayback.play().once().restart(1), dur, False, 16.0, False)
    assert_true(near(s7.sample_t, 0.0) and s7.advancing)
    var s8 = clock.advance(AnimPlayback.play().once().restart(1), dur, False, 17.5, False)
    assert_true(near(s8.sample_t, 1.0) and not s8.advancing and s8.hold_end)
    var s9 = clock.advance(AnimPlayback.play().once().reverse().restart(1), dur, False, 17.5, False)
    assert_true(near(s9.sample_t, 1.0) and s9.advancing and s9.hold_end)
    var s10 = clock.advance(AnimPlayback.play().once().reverse().restart(1), dur, False, 17.75, False)
    assert_true(near(s10.sample_t, 0.75) and s10.advancing)


def test_loop_and_ping_pong_forward_and_reverse() raises:
    var dur = 1.0
    var c = PlaybackClock.new()
    var lp = AnimPlayback.play().looping().speed(2.0)
    assert_true(near(c.advance(lp, dur, False, 0.0, False).sample_t, 0.0))
    assert_true(near(c.advance(lp, dur, False, 0.3, False).sample_t, 0.6))
    var wrap = c.advance(lp, dur, False, 0.7, False)
    assert_true(near(wrap.sample_t, 0.4) and wrap.advancing)
    var cr = PlaybackClock.new()
    var rev_lp = AnimPlayback.play().looping().reverse()
    var r0 = cr.advance(rev_lp, dur, False, 0.0, False)
    assert_true(near(r0.sample_t, 1.0) and r0.hold_end)
    assert_true(near(cr.advance(rev_lp, dur, False, 0.25, False).sample_t, 0.75))
    assert_true(near(cr.advance(rev_lp, dur, False, 1.25, False).sample_t, 0.75))
    var pp = PlaybackClock.new()
    var mode = AnimPlayback.play().ping_pong()
    assert_true(near(pp.advance(mode, dur, False, 0.0, False).sample_t, 0.0))
    assert_true(near(pp.advance(mode, dur, False, 0.5, False).sample_t, 0.5))
    var apex = pp.advance(mode, dur, False, 1.0, False)
    assert_true(near(apex.sample_t, 1.0) and apex.hold_end and apex.velocity == -1.0)
    var back = pp.advance(mode, dur, False, 1.5, False)
    assert_true(near(back.sample_t, 0.5) and back.velocity == -1.0)
    var trough = pp.advance(mode, dur, False, 2.0, False)
    assert_true(near(trough.sample_t, 0.0) and trough.velocity == 1.0)
    assert_true(near(pp.advance(mode, dur, False, 2.25, False).sample_t, 0.25))
    var peeked = pp.peek(mode, dur, False, 2.75, False)
    assert_true(near(peeked.sample_t, 0.75))
    assert_true(near(pp.position(), 0.25))


def test_reduced_motion_pauses_automatic_play_but_honors_explicit_seeks() raises:
    var dur = 0.8
    var c = PlaybackClock.new()
    var p = c.advance(AnimPlayback.play(), dur, False, 1.0, True)
    assert_equal(p.sample_t, 0.0)
    assert_true(not p.advancing)
    var sf = c.advance(AnimPlayback.play().once().snap_on_reduced_motion(True), dur, False, 1.5, True)
    assert_true(near(sf.sample_t, 0.8) and not sf.advancing and sf.hold_end)
    var sr = c.advance(AnimPlayback.play().once().reverse().snap_on_reduced_motion(True), dur, False, 2.0, True)
    assert_equal(sr.sample_t, 0.0)
    assert_true(not sr.advancing)
    var sl = c.advance(AnimPlayback.play().looping().snap_on_reduced_motion(True), dur, False, 2.5, True)
    assert_equal(sl.sample_t, 0.0)
    assert_true(not sl.advancing)
    var sp = c.advance(AnimPlayback.progress(0.5), dur, False, 3.0, True)
    assert_true(near(sp.sample_t, 0.4) and not sp.advancing)
    var ss = c.advance(AnimPlayback.seconds(0.25), dur, False, 3.5, True)
    assert_true(near(ss.sample_t, 0.25) and not ss.advancing)


def test_transitions_from_auto_and_explicit_seek_and_zero_speed_or_duration() raises:
    var dur = 1.0
    var c = PlaybackClock.new()
    var a0 = c.advance(A(), dur, False, 5.0, False)
    assert_true(near(a0.sample_t, 0.0) and a0.advancing)
    var a1 = c.advance(A(), dur, False, 5.3, False)
    assert_true(near(a1.sample_t, 0.3))
    var p = c.advance(AnimPlayback.paused(), dur, False, 5.4, False)
    assert_true(near(p.sample_t, 0.4) and not p.advancing)
    var r = c.advance(AnimPlayback.play().once().reverse(), dur, False, 5.6, False)
    assert_true(near(r.sample_t, 0.4) and r.advancing)
    var r2 = c.advance(AnimPlayback.play().once().reverse(), dur, False, 5.8, False)
    assert_true(near(r2.sample_t, 0.2))
    var s = PlaybackClock.new()
    var sk = s.advance(AnimPlayback.progress(0.6), dur, False, 1.0, False)
    assert_true(near(sk.sample_t, 0.6, 1e-6) and not sk.advancing)
    var go = s.advance(AnimPlayback.play().once(), dur, False, 2.0, False)
    assert_true(near(go.sample_t, 0.6, 1e-6) and go.advancing)
    var go2 = s.advance(AnimPlayback.play().once(), dur, False, 2.2, False)
    assert_true(near(go2.sample_t, 0.8, 1e-6))
    var z = s.advance(AnimPlayback.play().speed(0.0), dur, False, 3.0, False)
    assert_true(not z.advancing and z.velocity == 0.0)
    var zc = PlaybackClock.new()
    var zd = zc.advance(AnimPlayback.play().looping(), 0.0, True, 1.0, False)
    assert_true(zd.sample_t == 0.0 and not zd.advancing)
    var zs = zc.advance(AnimPlayback.seconds(0.5), 0.0, False, 2.0, False)
    assert_true(near(zs.sample_t, 0.5) and not zs.advancing)


def in_unit(x: Float64) -> Bool:
    return isfinite(x) and x >= 0.0 and x <= 1.0


def test_non_finite_timestamps_and_overflowing_wrap_stay_finite() raises:
    var lp_clock = PlaybackClock.new()
    var lp = AnimPlayback.play().looping().speed(FMAX32)
    assert_equal(lp_clock.advance(lp, 1.0, False, 0.0, False).sample_t, 0.0)
    var bads: List[Float64] = [NaN, INF, -INF]
    for i in range(3):
        var s = lp_clock.advance(lp, 1.0, False, bads[i], False)
        assert_true(in_unit(s.sample_t))
    assert_true(in_unit(lp_clock.advance(lp, 1.0, False, FMAX64, False).sample_t))

    var pp = PlaybackClock.new()
    var mode = AnimPlayback.play().ping_pong()
    assert_equal(pp.advance(mode, FMAX64, False, 0.0, False).sample_t, 0.0)
    var p1 = pp.advance(mode, FMAX64, False, 0.5, False)
    assert_true(near(p1.sample_t, 0.5, 1e-12))
    var p2 = pp.advance(mode.speed(FMAX32), FMAX64, False, FMAX64, False)
    assert_true(isfinite(p2.sample_t) and p2.sample_t >= 0.0 and p2.sample_t <= FMAX64)

    var refl = PlaybackClock.new()
    assert_equal(refl.advance(mode, 1e308, False, 0.0, False).sample_t, 0.0)
    var reflected = refl.advance(mode, 1e308, False, 1.25e308, False)
    assert_true(abs(reflected.sample_t - 7.5e307) <= 1e294)
    assert_equal(reflected.velocity, -1.0)

    var prev = PlaybackClock.new()
    var pr0 = prev.advance(mode.reverse(), FMAX64, False, 0.0, False)
    assert_true(isfinite(pr0.sample_t) and pr0.sample_t >= 0.0 and pr0.sample_t <= FMAX64)
    var pr1 = prev.advance(mode.reverse().speed(FMAX32), FMAX64, False, FMAX64, False)
    assert_true(isfinite(pr1.sample_t) and pr1.sample_t >= 0.0 and pr1.sample_t <= FMAX64)

    var pp_fast = PlaybackClock.new()
    var fast_pp = mode.speed(FMAX32)
    _ = pp_fast.advance(fast_pp, 1.0, False, 0.0, False)
    assert_true(in_unit(pp_fast.advance(fast_pp, 1.0, False, FMAX64, False).sample_t))

    var pbs = [AnimPlayback.play().looping(), AnimPlayback.play().ping_pong(), AnimPlayback.play().once(), A(), A()]
    var indefs = [False, False, False, False, True]
    for i in range(5):
        var c = PlaybackClock.new()
        _ = c.advance(pbs[i], 1.0, indefs[i], -FMAX64, False)
        var s = c.advance(pbs[i], 1.0, indefs[i], FMAX64, False)
        assert_true(isfinite(s.sample_t))


def test_pause_preserves_indefinite_auto_sample_time() raises:
    var clock = PlaybackClock.new()
    var moving = clock.advance(A(), 3.0, True, 4.25, False)
    assert_true(moving.sample_t == 4.25 and moving.advancing and not moving.hold_end)
    var paused = clock.advance(AnimPlayback.paused(), 3.0, True, 4.25, False)
    assert_true(paused.sample_t == moving.sample_t and not paused.advancing and paused.velocity == 0.0)
    assert_true(not paused.hold_end)
    assert_equal(rem_euclid(paused.sample_t, 2.0) / 2.0, 0.125)
    assert_equal(rem_euclid(paused.sample_t, 3.0), 1.25)
    var held = clock.advance(AnimPlayback.paused(), 3.0, True, 10.0, False)
    assert_true(held.sample_t == 4.25 and not held.advancing and not held.hold_end)
    var nan_held = clock.advance(AnimPlayback.paused(), 3.0, True, NaN, False)
    assert_true(nan_held.sample_t == 4.25 and not nan_held.advancing)
    var play_clock = clock
    var rp = play_clock.advance(AnimPlayback.play().looping(), 3.0, True, 10.0, False)
    assert_true(rp.sample_t == 1.25 and rp.advancing and rp.velocity == 1.0 and not rp.hold_end)
    var sp = play_clock.advance(AnimPlayback.play().looping(), 3.0, True, 10.5, False)
    assert_true(sp.sample_t == 1.75 and sp.advancing and sp.velocity == 1.0)
    var ra = clock.advance(A(), 3.0, True, 10.0, False)
    assert_true(ra.sample_t == 10.0 and ra.advancing and ra.velocity == 1.0 and not ra.hold_end)
    var sa = clock.advance(A(), 3.0, True, 10.5, False)
    assert_true(sa.sample_t == 10.5 and sa.advancing and sa.velocity == 1.0)
    var np = clock.advance(AnimPlayback.paused(), 3.0, True, NaN, False)
    assert_true(np.sample_t == 10.5 and not np.advancing)


def test_pause_indefinite_auto_edge_cases_and_finite_behavior() raises:
    var catch = PlaybackClock.new()
    assert_equal(catch.advance(A(), 3.0, True, 1.0, False).sample_t, 1.0)
    var p1 = catch.advance(AnimPlayback.paused(), 3.0, True, 4.25, False)
    assert_true(p1.sample_t == 4.25 and not p1.advancing)
    var r = catch.advance(A(), 3.0, True, 10.0, False)
    assert_true(r.sample_t == 10.0 and r.advancing)
    var p2 = catch.advance(AnimPlayback.paused(), 3.0, True, 10.5, False)
    assert_true(p2.sample_t == 10.5 and not p2.advancing)

    var exact = PlaybackClock.new()
    var m = exact.advance(A(), 3.0, True, 3.0, False)
    var pe = exact.advance(AnimPlayback.paused(), 3.0, True, 3.0, False)
    assert_true(pe.sample_t == m.sample_t and pe.sample_t == 3.0 and not pe.advancing and not pe.hold_end)
    _ = exact.advance(AnimPlayback.progress(1.0), 3.0, True, 4.0, False)
    var p_end = exact.advance(AnimPlayback.paused(), 3.0, True, 5.0, False)
    assert_true(p_end.sample_t == 3.0 and p_end.hold_end)

    var pbs = [AnimPlayback.play().once(), AnimPlayback.play().ping_pong(), AnimPlayback.play().looping(), AnimPlayback.play().speed(0.0)]
    for i in range(4):
        var c = PlaybackClock.new()
        _ = c.advance(A(), 3.0, True, 4.25, False)
        _ = c.advance(AnimPlayback.paused(), 3.0, True, 4.25, False)
        var s = c.advance(pbs[i], 3.0, True, 10.0, False)
        assert_equal(s.sample_t, 1.25)
        assert_equal(s.advancing, pbs[i].speed_factor() != 0.0)
        assert_true(not s.hold_end)
    var rev_r = PlaybackClock.new()
    _ = rev_r.advance(A(), 3.0, True, 4.25, False)
    var rr = rev_r.advance(AnimPlayback.play().once().reverse().restart(1), 3.0, True, 4.25, False)
    assert_true(rr.sample_t == 3.0 and rr.advancing and rr.hold_end)

    var init_p = PlaybackClock.new()
    var ip = init_p.advance(AnimPlayback.paused(), 3.0, True, 4.25, False)
    assert_true(ip.sample_t == 0.0 and not ip.advancing)

    var rm = PlaybackClock.new()
    _ = rm.advance(A(), 3.0, True, 4.25, False)
    assert_equal(rm.advance(AnimPlayback.paused(), 3.0, True, 4.25, False).sample_t, 4.25)
    var rm_on = rm.advance(A(), 3.0, True, 10.0, True)
    assert_true(rm_on.sample_t == 0.0 and not rm_on.advancing)
    var rm_off = rm.advance(A(), 3.0, True, 12.0, False)
    assert_true(rm_off.sample_t == 12.0 and rm_off.advancing)

    var zd = PlaybackClock.new()
    assert_equal(zd.advance(A(), 0.0, True, 4.25, False).sample_t, 4.25)
    var zdp = zd.advance(AnimPlayback.paused(), 0.0, True, 4.25, False)
    assert_true(zdp.sample_t == 4.25 and not zdp.advancing and not zdp.hold_end)

    var bw = PlaybackClock.new()
    _ = bw.advance(A(), 3.0, True, 4.25, False)
    var bwp = bw.advance(AnimPlayback.paused(), 3.0, True, 2.0, False)
    assert_true(bwp.sample_t == 4.25 and not bwp.advancing)

    var ls = PlaybackClock.new()
    assert_equal(ls.advance(A(), 3.0, True, -5.0, False).sample_t, 0.0)
    assert_equal(ls.advance(A(), 3.0, True, 2.0, False).sample_t, 2.0)
    assert_equal(ls.peek(AnimPlayback.paused(), 3.0, True, 5.0, False).sample_t, 5.0)
    assert_equal(ls.advance(A(), 3.0, True, 1.0, False).sample_t, 1.0)

    var ov = PlaybackClock.new()
    assert_equal(ov.advance(A(), 3.0, True, FMAX64, False).sample_t, FMAX64)
    var ovp = ov.advance(AnimPlayback.paused(), 3.0, True, FMAX64, False)
    assert_true(ovp.sample_t == FMAX64 and not ovp.advancing)
    var ov_play = ov.advance(AnimPlayback.play().looping(), 3.0, True, FMAX64, False)
    assert_true(isfinite(ov_play.sample_t) and ov_play.sample_t >= 0.0 and ov_play.sample_t <= 3.0)

    var fin_play = PlaybackClock.new()
    _ = fin_play.advance(AnimPlayback.play().once(), 3.0, False, 0.0, False)
    var fp = fin_play.advance(AnimPlayback.paused(), 3.0, False, 4.25, False)
    assert_true(fp.sample_t == 3.0 and not fp.advancing and fp.hold_end)

    var fin_auto = PlaybackClock.new()
    _ = fin_auto.advance(A(), 3.0, False, 0.0, False)
    var fm = fin_auto.advance(A(), 3.0, False, 4.25, False)
    assert_true(fm.sample_t == 4.25 and not fm.advancing)
    var fap = fin_auto.advance(AnimPlayback.paused(), 3.0, False, 4.25, False)
    assert_true(fap.sample_t == 4.25 and not fap.advancing and not fap.hold_end)
    var fah = fin_auto.advance(AnimPlayback.paused(), 3.0, False, 10.0, False)
    assert_true(fah.sample_t == 4.25 and not fah.advancing)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
