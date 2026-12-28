# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/looping_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of the 30 upstream looping tests. Rust `Option` results are `Optional`; `Rust LoopSpec { x, ..s }`
is a helper that copies and sets one field; Rust `Copy` specs are `.copy()`. Equality on optional results
goes through the `_o*_eq` helpers below (Mojo has no derived `==` on these types)."""
from std.testing import assert_true, TestSuite
from std.math import nan, inf
from rune_motion.clock import ManualClock
from rune_motion.cycle import Cycle, CYCLE_DISPLAY_RATE
from rune_motion.easing import Easing
from rune_motion.looping import LoopKind, LoopSpec, LoopTrack, V2, easing_eq, loop_kind_eq, loop_spec_eq
from rune_motion.sequence import Beat, Sequence, ShadowBeat, ShadowSequence

comptime PI32: Float32 = 3.1415927
comptime FRAC_PI_2_32: Float32 = 1.5707964
comptime TAU_32: Float32 = 6.2831855


def _st(a: Float32, b: Float32) -> Tuple[Float32, Float32]:
    return (a, b)


def _c(a: Float64, b: Float64, tol: Float64) -> Bool:
    return abs(a - b) < tol


def _beat_same(a: Beat, b: Beat) -> Bool:
    return (
        a.at == b.at and a.opacity == b.opacity and a.scale == b.scale and a.translate[0] == b.translate[0]
        and a.translate[1] == b.translate[1] and a.rotate == b.rotate and easing_eq(a.easing, b.easing)
    )


def _sbeat_same(a: ShadowBeat, b: ShadowBeat) -> Bool:
    return (
        a.at == b.at and a.x == b.x and a.y == b.y and a.blur == b.blur and a.spread == b.spread
        and a.alpha == b.alpha and easing_eq(a.easing, b.easing)
    )


def _of32(a: Optional[Float32], b: Optional[Float32]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    return a.value().copy() == b.value().copy()


def _of64(a: Optional[Float64], b: Optional[Float64]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    return a.value().copy() == b.value().copy()


def _ov2(a: Optional[V2], b: Optional[V2]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    var x = a.value().copy()
    var y = b.value().copy()
    return x[0] == y[0] and x[1] == y[1]


def _obeat(a: Optional[Beat], b: Optional[Beat]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    return _beat_same(a.value().copy(), b.value().copy())


def _osbeat(a: Optional[Tuple[ShadowBeat, Float32]], b: Optional[Tuple[ShadowBeat, Float32]]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    var x = a.value().copy()
    var y = b.value().copy()
    return _sbeat_same(x[0], y[0]) and x[1] == y[1]


def _omotion(a: Optional[Tuple[V2, Float32]], b: Optional[Tuple[V2, Float32]]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    var x = a.value().copy()
    var y = b.value().copy()
    return x[0][0] == y[0][0] and x[0][1] == y[0][1] and x[1] == y[1]


def _some32(v: Float32) -> Optional[Float32]:
    return Optional[Float32](v)


def _some64(v: Float64) -> Optional[Float64]:
    return Optional[Float64](v)


def _somev2(x: Float32, y: Float32) -> Optional[V2]:
    return Optional[V2](V2(x, y))


def _some_motion(x: Float32, y: Float32, turn: Float32) -> Optional[Tuple[V2, Float32]]:
    return Optional[Tuple[V2, Float32]]((V2(x, y), turn))


def _delayed(s: LoopSpec, d: Float64) -> LoopSpec:
    var r = s.copy()
    r.delay = d
    return r^


def _snap_eq(track: LoopTrack, a: Float64, b: Float64) -> Bool:
    """Reduced-motion pose at two times, compared field by field (Rust's `pose` closure)."""
    return (
        track.sample_at(a, a, True) == track.sample_at(b, b, True)
        and _of32(track.scale(a, True), track.scale(b, True))
        and _ov2(track.offset(a, True), track.offset(b, True))
        and _obeat(track.pose(a, True), track.pose(b, True))
        and _osbeat(track.shadow_pose(a, True), track.shadow_pose(b, True))
    )


def _sequence_beats_flourish() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.4).with_scale(0.8).with_translate(-4.0, 2.0).with_rotate(-0.5))
    b.append(
        Beat(0.4).with_opacity(0.6).with_scale(1.2).with_translate(8.0, -6.0).with_rotate(PI32).with_easing(Easing.Linear())
    )
    return b^


def _is_slide_eased_default(k: LoopKind) -> Bool:
    match k:
        case LoopKind.SlideEased(f, to, e):
            return f[0] == -1.0 and f[1] == 0.0 and to[0] == 3.0 and to[1] == 0.0 and easing_eq(e, Easing.ease_in_out())
        case _:
            return False


def _shake() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0))
    b.append(Beat(0.1).with_translate(-4.0, 0.0).with_rotate(0.2).with_easing(Easing.Linear()))
    b.append(Beat(0.2).with_easing(Easing.Linear()))
    return b^


def _fade() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.0))
    b.append(Beat(0.2))
    return b^


def _two_fade_beats() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.0))
    b.append(Beat(0.5).with_opacity(1.0))
    return b^


def _repeat_beats() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.4).with_scale(0.8))
    b.append(Beat(0.5).with_opacity(1.0).with_scale(1.0).with_easing(Easing.Linear()))
    b.append(Beat(1.0).with_opacity(0.4).with_scale(0.8).with_easing(Easing.Linear()))
    return b^


def _fast_beats() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.4).with_scale(0.8))
    b.append(Beat(0.25).with_opacity(1.0).with_scale(1.0).with_easing(Easing.Linear()))
    b.append(Beat(0.5).with_opacity(0.4).with_scale(0.8).with_easing(Easing.Linear()))
    return b^


def _pulse_beats() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_scale(0.8))
    b.append(Beat(0.5).with_scale(1.0).with_easing(Easing.Linear()))
    b.append(Beat(1.0).with_scale(0.8).with_easing(Easing.Linear()))
    return b^


def _ring() -> List[ShadowBeat]:
    var r = List[ShadowBeat]()
    r.append(ShadowBeat(0.0).with_offset(0.0, 1.0).with_blur(2.0).with_spread(0.0).with_alpha(0.6))
    r.append(ShadowBeat(1.0).with_offset(0.0, 1.0).with_blur(12.0).with_spread(10.0).with_alpha(0.0).with_easing(Easing.Linear()))
    return r^


def _shadows_two() -> List[ShadowBeat]:
    var r = List[ShadowBeat]()
    r.append(ShadowBeat(0.0))
    r.append(ShadowBeat(1.0))
    return r^


def _shadows_blur() -> List[ShadowBeat]:
    var r = List[ShadowBeat]()
    r.append(ShadowBeat(0.0).with_blur(2.0))
    r.append(ShadowBeat(1.0).with_blur(10.0).with_easing(Easing.Linear()))
    return r^


def _beats_scale_two() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_scale(0.8))
    b.append(Beat(1.0).with_scale(1.2))
    return b^


def _beats_opacity_two() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.2))
    b.append(Beat(1.0).with_opacity(1.0))
    return b^


def _beats_essential_two() -> List[Beat]:
    var b = List[Beat]()
    b.append(Beat(0.0).with_opacity(0.2).with_scale(0.8))
    b.append(Beat(1.0).with_opacity(1.0).with_scale(1.2).with_easing(Easing.Linear()))
    return b^


def _cycle_a() -> Cycle:
    var st = List[Tuple[Float32, Float32]]()
    st.append(_st(0.0, 0.2))
    st.append(_st(1.0, 1.0))
    return Cycle(1.0, 0.0, st^, 0.5, 30.0)


def test_sequence_delays_interpolates_holds_and_finishes_without_restarting() raises:
    var beats = List[Beat]()
    beats.append(Beat(0.0).with_opacity(0.0).with_scale(0.8))
    beats.append(Beat(0.3).with_easing(Easing.Linear()))
    beats.append(Beat(0.6).with_opacity(0.5).with_scale(1.1).with_easing(Easing.Linear()))
    beats.append(Beat(0.9).with_easing(Easing.Linear()))
    var spec = LoopSpec.sequence(Sequence(beats^).with_delay(0.2))
    var track = LoopTrack(spec.copy(), 4.0)
    assert_true(_of64(track.pending_start(4.0), _some64(4.2)))
    assert_true(not track.active(4.1))
    var pose = track.pose(4.35, False).value().copy()
    assert_true(abs(pose.opacity - 0.5) < 1e-5 and abs(pose.scale - 0.9) < 1e-5)
    track.retime(spec.copy(), 4.35)
    assert_true(_obeat(track.pose(4.35, False), Optional[Beat](pose.copy())))
    assert_true(track.active(4.35))
    assert_true(not track.active(5.2))
    assert_true(track.pose(5.2, False).value().copy().opacity == 1.0)
    assert_true(track.pose(4.35, True).value().copy().scale == 1.0)
    track.finish()
    assert_true(not track.active(4.35))
    assert_true(not track.pending_start(4.0))
    assert_true(track.pose(4.35, False).value().copy().scale == 1.0)


def test_a_finished_sequence_stays_done_when_enabled_again() raises:
    var spec = LoopSpec.sequence(Sequence(_two_fade_beats()).with_delay(0.2))
    var t = LoopTrack(spec.copy(), 0.0)
    t.finish()
    assert_true(not t.active(0.3), "a finished sequence asks for no frames")
    assert_true(not t.pending_start(0.3), "pending")
    assert_true(t.pose(0.3, False).value().copy().opacity == 1.0, "and holds its last pose")
    t.advance(1.0)
    assert_true(t.pose(0.3, False).value().copy().opacity == 1.0, "a sequence keeps its place")
    t.enabled(False, 1.0)
    assert_true(not t.active(10.0), "cooled to rest")
    t.enabled(True, 2.0)
    assert_true(not t.pending_start(2.0), "enabling again doesn't wait on a delay")
    assert_true(not t.active(2.1), "and asks for no frames")
    assert_true(t.pose(2.1, False).value().copy().opacity == 1.0, "holding its last pose")
    assert_true(t.pose(0.3, False).value().copy().opacity == 1.0, "it never replays")


def test_a_sequence_that_ran_out_while_cooled_rests_instead_of_replaying() raises:
    var spec = LoopSpec.sequence(Sequence(_two_fade_beats()).with_delay(0.2))
    var t = LoopTrack(spec.copy(), 0.0)
    assert_true(t.active(0.5), "playing until 0.7")
    t.enabled(False, 0.5)
    assert_true(not t.active(0.5), "cooled to rest")
    t.enabled(True, 2.0)
    assert_true(not t.pending_start(2.0), "the delay is not paid again")
    assert_true(not t.active(2.1))
    assert_true(t.pose(2.1, False).value().copy().opacity == 1.0, "it rests where it ran out")


def test_enabling_a_cooled_sequence_carries_on_from_its_presented_phase() raises:
    var beats = List[Beat]()
    beats.append(Beat(0.0).with_opacity(0.0).with_easing(Easing.Linear()))
    beats.append(Beat(1.0).with_opacity(1.0).with_easing(Easing.Linear()))
    var spec = LoopSpec.sequence(Sequence(beats^).with_delay(0.2))
    var t = LoopTrack(spec.copy(), 0.0)
    var cooled = t.phase(0.7)
    assert_true(_c(cooled, 0.5, 1e-9), "mid-run, half way")
    t.enabled(False, 0.7)
    assert_true(not t.active(0.7), "cooled to rest")
    t.enabled(True, 0.9)
    assert_true(t.active(0.9), "it warms back up and asks for frames")
    assert_true(not t.pending_start(0.9), "it does not wait out the delay again")
    assert_true(_c(t.phase(0.9), 0.7, 1e-9), "it carries on from where it had reached")
    assert_true(
        abs(t.pose(0.9, False).value().copy().opacity - 0.7) < 1e-5,
        "presenting the pose its phase reached, not its first pose",
    )
    assert_true(not t.active(1.3), "and still ends where its own clock does")
    assert_true(t.pose(1.3, False).value().copy().opacity == 1.0)


def test_enabling_leaves_a_looping_tracks_phase_alone() raises:
    var specs = List[LoopSpec]()
    specs.append(LoopSpec.opacity(1.0, 0.0, 0.2, 0.8))
    specs.append(LoopSpec.rotation(0.9))
    specs.append(LoopSpec.slide(2.0, V2(-1.0, 0.0), V2(3.0, 0.0)))
    for k in range(len(specs)):
        var spec = specs[k].copy()
        var cooled = LoopTrack(spec.copy(), 0.0)
        var plain = LoopTrack(spec.copy(), 0.0)
        cooled.enabled(False, 0.4)
        assert_true(cooled.active(0.41), "cooling keeps its settle frames")
        cooled.enabled(True, 1.1)
        for i in range(50):
            var now = 1.1 + Float64(i) * 0.037
            assert_true(cooled.phase(now) == plain.phase(now), "keeps its phase")
            assert_true(cooled.active(now) == plain.active(now))
            assert_true(_of64(cooled.pending_start(now), plain.pending_start(now)))
        assert_true(_c(Float64(cooled.sample(5.0, False)), Float64(plain.sample(5.0, False)), 1e-6))
        var a = cooled.offset(5.0, False)
        var b = plain.offset(5.0, False)
        if a:
            assert_true(b.__bool__(), "the same spec asks for the same offsets")
            assert_true(abs(a.value().copy()[0] - b.value().copy()[0]) < 1e-6, "its amplitude warms back to full")
        else:
            assert_true(not b, "the same spec asks for the same offsets")


def test_a_delayed_loop_shifts_and_advances_its_start() raises:
    var t = LoopTrack(LoopSpec.opacity(1.0, 2.0, 0.0, 1.0), 3.0)
    assert_true(_of64(t.pending_start(3.0), _some64(5.0)))
    t.shift(0.5)
    assert_true(_of64(t.pending_start(3.0), _some64(5.5)), "a clock shift moves the start with it")
    t.advance(0.25)
    assert_true(_of64(t.pending_start(3.0), _some64(5.25)), "time the clock didn't see starts it sooner")
    assert_true(not t.active(5.0))
    assert_true(t.active(5.25))


def test_cycle_preserves_wall_phase_stops_still_and_cadence() raises:
    var st = List[Tuple[Float32, Float32]]()
    st.append(_st(0.0, 0.2))
    st.append(_st(0.2, 1.0))
    st.append(_st(0.7, 0.1))
    st.append(_st(1.0, 0.2))
    var c = Cycle(1.7, 0.3, st^, 0.4, 30.0)
    var track = LoopTrack(LoopSpec.cycle(c.copy()), 4.0)
    for i in range(200):
        var wall = Float64(i) * 0.037
        assert_true(track.sample_at(4.0, wall, False) == c.sample(wall))
        assert_true(track.sample_at(4.0, wall, True) == c.still)
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 30.0)))


def test_delay_has_one_wake_and_no_active_frames() raises:
    var track = LoopTrack(LoopSpec.opacity(1.0, 2.0, 0.0, 1.0), 3.0)
    assert_true(_of64(track.pending_start(3.0), _some64(5.0)))
    assert_true(not track.active(4.999))
    assert_true(track.sample(4.999, False) == 0.0)
    assert_true(not track.pending_start(5.0))
    assert_true(track.active(5.0))
    assert_true(track.phase(5.0) == 0.0)


def test_phase_continuity_and_clock_sampling() raises:
    var t = LoopTrack(LoopSpec.rotation(0.9), 4.0)
    for i in range(200):
        var now = 4.0 + Float64(i) * 0.037
        var before = t.phase(now)
        t.retime(LoopSpec.rotation(0.2 + Float64(i % 9) * 0.1), now)
        assert_true(abs(before - t.phase(now)) < 1e-12)
        assert_true(t.sample(now, False) == t.sample(now, False))
    assert_true(t.sample(100.0, True) == 0.0)


def test_slide_sweeps_wraps_holds_midpoint_reduced_and_cools_to_rest() raises:
    var t = LoopTrack(LoopSpec.slide(2.0, V2(-1.0, 0.0), V2(3.0, 0.0)), 0.0)
    assert_true(_ov2(t.offset(0.0, False), _somev2(-1.0, 0.0)))
    assert_true(_ov2(t.offset(1.0, False), _somev2(1.0, 0.0)))
    assert_true(_ov2(t.offset(2.0, False), t.offset(0.0, False)))
    var prev = t.offset(0.0, False).value().copy()[0]
    for i in range(1, 200):
        var x = t.offset(Float64(i) * 0.01, False).value().copy()[0]
        assert_true(x >= prev, "a sweep only moves forward within a period")
        prev = x
    assert_true(_ov2(t.offset(0.37, True), _somev2(1.0, 0.0)))
    assert_true(t.sample(0.37, False) == 1.0, "a slide never changes opacity")
    assert_true(not LoopTrack(LoopSpec.rotation(1.0), 0.0).offset(0.5, False))
    t.enabled(False, 1.0)
    assert_true(t.active(1.01))
    assert_true(not t.active(10.0))
    assert_true(_ov2(t.offset(10.0, False), _somev2(0.0, 0.0)))


def test_a_linear_slide_sweeps_at_a_constant_speed_and_holds_its_midpoint_reduced() raises:
    var spec = LoopSpec.slide(2.0, V2(-1.0, 0.0), V2(3.0, 0.0)).with_easing(Easing.Linear())
    var t = LoopTrack(spec.copy(), 0.0)
    var xs = List[Float32]()
    for i in range(240):
        xs.append(t.offset(Float64(i) / 120.0, False).value().copy()[0])
    assert_true(xs[0] == -1.0)
    var step = Float32(4.0) / Float32(240.0)
    for i in range(239):
        assert_true(abs(xs[i + 1] - xs[i] - step) < 1e-4, "constant step")
    assert_true(_ov2(t.offset(2.0, False), _somev2(-1.0, 0.0)), "wraps after a period")
    assert_true(_ov2(t.offset(0.37, True), _somev2(1.0, 0.0)), "reduced motion holds the midpoint")
    assert_true(t.sample(0.37, False) == 1.0)
    # The default stays ease-in-out, and naming it is the same spec.
    var eased = LoopSpec.slide(2.0, V2(-1.0, 0.0), V2(3.0, 0.0))
    var named = eased.copy().with_easing(Easing.Linear()).with_easing(Easing.ease_in_out())
    var ok = _is_slide_eased_default(named.kind)
    assert_true(ok, "named default easing is SlideEased(ease_in_out)")
    var e = LoopTrack(eased.copy(), 0.0)
    var es = List[Float32]()
    for i in range(121):
        es.append(e.offset(Float64(i) / 120.0, False).value().copy()[0])
    var s0 = es[1] - es[0]
    var s60 = es[61] - es[60]
    assert_true(s60 > s0 * 4.0, "ease-in-out starts slow")
    assert_true(loop_spec_eq(LoopSpec.rotation(1.0).with_easing(Easing.Linear()), LoopSpec.rotation(1.0)),
        "only slides take a curve")


def test_cooling_keeps_phase_and_settles() raises:
    var t = LoopTrack(LoopSpec.opacity(1.0, 0.0, 0.15, 0.65), 0.0)
    var before = t.sample(0.3, False)
    t.enabled(False, 0.3)
    assert_true(t.sample(0.3, False) == before)
    assert_true(t.active(0.31))
    assert_true(not t.active(10.0))
    assert_true(t.sample(10.0, False) == 0.15)


def test_clock_pause_scale_step_and_seek_match_reference() raises:
    var spec = LoopSpec.rotation(0.9)
    var t = LoopTrack(spec.copy(), 0.0)
    var clock = ManualClock.new(120.0)
    for _ in range(17):
        _ = clock.step()
    var first = t.sample(clock.now(), False)
    clock.pause()
    for _ in range(40):
        _ = clock.step()
    assert_true(t.sample(clock.now(), False) == first)
    clock.resume()
    clock.set_scale(0.25)
    _ = clock.step()
    var reference = Float32((17.0 / 120.0 + 0.25 / 120.0) / 0.9) * TAU_32
    assert_true(abs(t.sample(clock.now(), False) - reference) < 1e-6)
    clock.seek(0.45)
    assert_true(abs(t.sample(clock.now(), False) - PI32) < 1e-6)


def test_repeating_sequence_wraps_holds_first_pose_reduced_cools_and_retimes_smoothly() raises:
    var spec = LoopSpec.sequence(Sequence(_repeat_beats()).with_delay(0.2).repeating())
    var t = LoopTrack(spec.copy(), 1.0)
    assert_true(not t.is_finite())
    assert_true(_of64(t.pending_start(1.0), _some64(1.2)))
    assert_true(not t.active(1.1))
    assert_true(t.active(1.2))
    # Wraps across multiple periods.
    var p1 = t.pose(1.45, False).value().copy()
    var p2 = t.pose(2.45, False).value().copy()
    assert_true(abs(p1.opacity - 0.7) < 1e-5 and abs(p1.scale - 0.9) < 1e-5)
    assert_true(abs(p2.opacity - p1.opacity) < 1e-5 and abs(p2.scale - p1.scale) < 1e-5)
    assert_true(t.active(5.0), "repeating sequence stays active past its period")
    # Reduced motion holds the calm first pose.
    var red = t.pose(1.45, True).value().copy()
    assert_true(red.opacity == 0.4 and red.scale == 0.8)
    assert_true(t.sample(1.45, True) == 0.4)
    # finish() leaves periodic loops alone; advance() moves their rhythm.
    t.finish()
    assert_true(t.active(1.45))
    t.advance(0.25)
    var peak = t.pose(1.45, False).value().copy()
    assert_true(abs(peak.opacity - 1.0) < 1e-5 and abs(peak.scale - 1.0) < 1e-5)
    # Retiming preserves presented phase.
    var before = t.phase(1.6)
    t.retime(LoopSpec.sequence(Sequence(_fast_beats()).repeating()), 1.6)
    assert_true(_c(t.phase(1.6), before, 1e-9))
    # Cooling via enabled(false) eases opacity and scale smoothly toward neutral (1.0, 1.0).
    var at_cool = t.pose(2.0, False)
    t.enabled(False, 2.0)
    assert_true(_obeat(t.pose(2.0, False), at_cool), "cooling keeps the pose")
    assert_true(t.active(2.01), "cooling keeps settle frames")
    assert_true(not t.active(10.0), "settled cooled track stops asking for frames")
    var rested = t.pose(10.0, False).value().copy()
    assert_true(abs(rested.opacity - 1.0) < 1e-5 and abs(rested.scale - 1.0) < 1e-5)


def test_finite_slide_plays_n_periods_and_rests_at_end_pose() raises:
    var linear = LoopSpec.slide(0.5, V2(0.0, 0.0), V2(2.0, 0.0)).with_easing(Easing.Linear())
    # n = 0 rests immediately at `to` with no active frames and no pending wake.
    var zero = LoopTrack.with_times(_delayed(linear, 0.2), 0, 1.0)
    assert_true(zero.is_finite())
    assert_true(Bool(zero.times) and zero.times.value().copy() == 0)
    assert_true(not zero.active(1.0))
    assert_true(not zero.pending_start(1.0))
    assert_true(zero.phase(1.0) == 1.0)
    assert_true(_ov2(zero.offset(1.0, False), _somev2(2.0, 0.0)))
    assert_true(_ov2(zero.offset(1.0, True), _somev2(2.0, 0.0)))

    # n = 1 with delay waits, sweeps once, and rests at `to`.
    var once = LoopTrack.with_times(_delayed(linear, 0.1), 1, 2.0)
    assert_true(_of64(once.pending_start(2.0), _some64(2.1)))
    assert_true(not once.active(2.05))
    assert_true(_ov2(once.offset(2.05, False), _somev2(0.0, 0.0)))
    assert_true(once.active(2.1))
    assert_true(abs(once.offset(2.35, False).value().copy()[0] - 1.0) < 1e-5)
    assert_true(once.active(2.59))
    assert_true(not once.active(2.6), "inactive once total duration elapses")
    assert_true(once.phase(2.6) == 1.0)
    assert_true(_ov2(once.offset(2.6, False), _somev2(2.0, 0.0)))
    assert_true(_ov2(once.offset(2.2, True), _somev2(2.0, 0.0)), "reduced motion lands at end pose")
    # advance() leaves finite slides alone; finish() lands them early.
    var early = LoopTrack.with_times(linear.copy(), 2, 0.0)
    early.advance(0.4)
    assert_true(early.phase(0.25) == 0.5)
    early.finish()
    assert_true(not early.active(0.25))
    assert_true(_ov2(early.offset(0.25, False), _somev2(2.0, 0.0)))

    # n = 2 wraps after the first period and rests at `to` after the second.
    var twice = LoopTrack.with_times(linear.copy(), 2, 0.0)
    assert_true(abs(twice.offset(0.25, False).value().copy()[0] - 1.0) < 1e-5)
    assert_true(twice.active(0.5))
    assert_true(twice.phase(0.5) == 0.0, "wraps at period 1")
    assert_true(abs(twice.offset(0.75, False).value().copy()[0] - 1.0) < 1e-5)
    assert_true(not twice.active(1.0), "stops after 2 periods")
    assert_true(twice.phase(1.0) == 1.0)
    assert_true(_ov2(twice.offset(1.0, False), _somev2(2.0, 0.0)))

    # Default eased slide works identically and retime_with_times restarts on change.
    var eased = LoopSpec.slide(0.5, V2(-1.0, 0.0), V2(3.0, 0.0))
    var track = LoopTrack.with_times(eased.copy(), 1, 0.0)
    assert_true(abs(track.offset(0.25, False).value().copy()[0] - 1.0) < 1e-5)
    assert_true(not track.active(0.5))
    assert_true(_ov2(track.offset(0.5, False), _somev2(3.0, 0.0)))
    # Unchanged (spec, times) is a no-op.
    track.retime_with_times(eased.copy(), Optional[UInt32](UInt32(1)), 1.0)
    assert_true(not track.active(1.0))
    # Changing times restarts from now.
    track.retime_with_times(eased.copy(), Optional[UInt32](UInt32(2)), 1.0)
    assert_true(track.active(1.25))
    assert_true(not track.active(2.0))
    # Switching back to infinite resumes periodic wrapping.
    track.retime_with_times(eased.copy(), Optional[UInt32](), 2.0)
    assert_true(not track.is_finite())
    assert_true(not track.times)
    assert_true(track.active(10.0))

    # Non-slide loop kinds ignore `times`.
    var spin = LoopTrack.with_times(LoopSpec.rotation(1.0), 2, 0.0)
    assert_true(not spin.is_finite())
    assert_true(not spin.times)
    assert_true(spin.active(10.0))
    _ = once.offset(3.0, False)


def test_a_sequence_blends_translate_and_rotate_and_only_moving_ones_report_motion() raises:
    var track = LoopTrack(LoopSpec.sequence(Sequence(_shake())), 0.0)
    var m = track.motion(0.05, False).value().copy()
    assert_true(abs(m[0][0] + 2.0) < 1e-5 and m[0][1] == 0.0 and abs(m[1] - 0.1) < 1e-5)
    assert_true(_omotion(track.motion(0.5, False), _some_motion(0.0, 0.0, 0.0)))
    assert_true(not LoopTrack(LoopSpec.sequence(Sequence(_fade())), 0.0).motion(0.1, False))
    # A one-shot sequence the element dropped lets go of its motion at once.
    var dropped = track.copy()
    dropped.enabled(False, 0.05)
    assert_true(not dropped.motion(0.05, False))
    # So does a repeating one: the element's own springs take it home, not a cooling tail.
    var looping = LoopTrack(LoopSpec.sequence(Sequence(_shake()).repeating()), 0.0)
    assert_true(looping.motion(0.15, False))
    looping.enabled(False, 0.1)
    assert_true(not looping.motion(0.15, False))
    looping.enabled(True, 0.2)
    assert_true(looping.motion(0.25, False))


def test_releasing_sequence_returns_to_neutral_rest_when_not_playing_and_leaves_default_unchanged() raises:
    var flourish = _sequence_beats_flourish()
    var held = Sequence(_sequence_beats_flourish()).with_delay(0.2)
    var released = Sequence(_sequence_beats_flourish()).with_delay(0.2).release()
    # Default one-shot still rests at its last beat; release rests at neutral.
    assert_true(_beat_same(held.rest(), flourish[1]))
    var rest = released.rest()
    assert_true(rest.opacity == 1.0 and rest.scale == 1.0 and rest.translate[0] == 0.0 and rest.translate[1] == 0.0)
    assert_true(rest.rotate == 0.0)
    assert_true(released.moves())

    var spec = LoopSpec.sequence(released.copy())
    var track = LoopTrack(spec.copy(), 1.0)
    assert_true(track.is_finite())
    # Before delay (CSS animation-fill-mode: none): neutral rest pose, asleep with one wake.
    assert_true(_of64(track.pending_start(1.0), _some64(1.2)))
    assert_true(not track.active(1.1))
    assert_true(_obeat(track.pose(1.1, False), Optional[Beat](rest.copy())))
    assert_true(track.sample(1.1, False) == 1.0)
    assert_true(_omotion(track.motion(1.1, False), _some_motion(0.0, 0.0, 0.0)))
    # At start and mid-play: active and sampling beats.
    assert_true(track.active(1.2))
    assert_true(_obeat(track.pose(1.2, False), Optional[Beat](flourish[0].copy())))
    var mid = track.pose(1.4, False).value().copy()
    assert_true(abs(mid.opacity - 0.5) < 1e-5 and abs(mid.scale - 1.0) < 1e-5)
    assert_true(abs(mid.translate[0] - 2.0) < 1e-5 and abs(mid.translate[1] + 2.0) < 1e-5)
    assert_true(abs(mid.rotate - (PI32 - 0.5) * 0.5) < 1e-5)
    # Unchanged spec does not restart.
    track.retime(spec.copy(), 1.4)
    assert_true(_obeat(track.pose(1.4, False), Optional[Beat](mid.copy())))
    # At and after end: inactive, phase rests at 1.0, pose returns to neutral.
    assert_true(not track.active(1.6))
    assert_true(not track.pending_start(1.6))
    assert_true(track.phase(1.6) == 1.0)
    assert_true(_obeat(track.pose(1.6, False), Optional[Beat](rest.copy())))
    assert_true(track.sample(1.6, False) == 1.0)
    assert_true(_omotion(track.motion(1.6, False), _some_motion(0.0, 0.0, 0.0)))
    # Reduce Motion rests immediately at neutral at any time.
    assert_true(_obeat(track.pose(1.4, True), Optional[Beat](rest.copy())))
    assert_true(track.sample(1.4, True) == 1.0)
    assert_true(_omotion(track.motion(1.4, True), _some_motion(0.0, 0.0, 0.0)))
    # finish() lands immediately at neutral and stays done when re-enabled.
    var settled = LoopTrack(spec.copy(), 1.0)
    settled.finish()
    assert_true(not settled.active(1.4))
    assert_true(not settled.pending_start(1.0))
    assert_true(_obeat(settled.pose(1.4, False), Optional[Beat](rest.copy())))
    settled.enabled(False, 1.4)
    settled.enabled(True, 1.5)
    assert_true(not settled.active(1.5))
    assert_true(_obeat(settled.pose(1.5, False), Optional[Beat](rest.copy())))
    # Cooling mid-play lets go, re-enabling before end resumes and still releases on end.
    var cooled = LoopTrack(spec.copy(), 1.0)
    cooled.enabled(False, 1.3)
    assert_true(not cooled.active(1.3))
    assert_true(_obeat(cooled.pose(1.3, False), Optional[Beat](rest.copy())))
    assert_true(not cooled.motion(1.3, False))
    cooled.enabled(True, 1.4)
    assert_true(cooled.active(1.4))
    assert_true(abs(cooled.pose(1.4, False).value().copy().opacity - 0.5) < 1e-5)
    assert_true(not cooled.active(1.6))
    assert_true(_obeat(cooled.pose(1.6, False), Optional[Beat](rest.copy())))
    # Switching between hold and release restarts the finite track.
    track.retime(LoopSpec.sequence(held.copy()), 2.0)
    assert_true(_of64(track.pending_start(2.0), _some64(2.2)))
    assert_true(_obeat(track.pose(3.0, False), Optional[Beat](flourish[1].copy())))


def test_rotation_fps_paces_interval_normalizes_preserves_phase_and_keeps_default() raises:
    # Default rotation stays at display rate with no independent timer.
    var plain = LoopSpec.rotation(1.0)
    assert_true(loop_kind_eq(plain.kind, LoopKind.Rotation()))
    assert_true(not LoopTrack(plain.copy(), 0.0).frame_interval())

    # Paced rotation carries its rate and reports the timer interval.
    var paced = LoopSpec.rotation(1.0).with_fps(24.0)
    assert_true(loop_kind_eq(paced.kind, LoopKind.RotationPaced(24.0)))
    var track = LoopTrack(paced.copy(), 0.0)
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 24.0)))
    assert_true(not track.is_finite())
    assert_true(not track.offset(0.25, False))
    assert_true(not track.motion(0.25, False))
    assert_true(not track.pose(0.25, False))
    assert_true(abs(track.sample(0.25, False) - FRAC_PI_2_32) < 1e-6)
    assert_true(track.sample(0.25, True) == 0.0, "reduced motion holds 0 rad")

    # Small positive values clamp to 1.0 Hz; DISPLAY_RATE, <= 0, and non-finite return to display rate.
    assert_true(loop_kind_eq(LoopSpec.rotation(1.0).with_fps(0.25).kind, LoopKind.RotationPaced(1.0)))
    assert_true(_of64(LoopTrack(LoopSpec.rotation(1.0).with_fps(0.25), 0.0).frame_interval(), _some64(1.0)))
    var raws = List[Float32]()
    raws.append(CYCLE_DISPLAY_RATE)
    raws.append(-12.0)
    raws.append(nan[DType.float32]())
    raws.append(inf[DType.float32]())
    raws.append(-inf[DType.float32]())
    for k in range(len(raws)):
        var raw = raws[k]
        assert_true(loop_spec_eq(paced.copy().with_fps(raw), plain), "raw returns to continuous rotation")
        var literal = LoopSpec(1.0, 0.0, LoopKind.RotationPaced(raw))
        assert_true(not LoopTrack(literal^, 0.0).frame_interval(), "literal normalizes")
    var small_literal = LoopSpec(1.0, 0.0, LoopKind.RotationPaced(0.25))
    assert_true(_of64(LoopTrack(small_literal^, 0.0).frame_interval(), _some64(1.0)))

    # Retiming between paced, continuous, and other periods/rates preserves presented phase.
    var before = track.phase(0.37)
    track.retime(LoopSpec.rotation(0.5).with_fps(12.0), 0.37)
    assert_true(_c(track.phase(0.37), before, 1e-12))
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 12.0)))
    before = track.phase(0.61)
    track.retime(LoopSpec.rotation(0.5), 0.61)
    assert_true(_c(track.phase(0.61), before, 1e-12))
    assert_true(not track.frame_interval())

    # Delayed paced rotation waits on pending_start, and with_times ignores times.
    var dt_track = LoopTrack.with_times(_delayed(paced, 0.5), 2, 1.0)
    assert_true(not dt_track.is_finite())
    assert_true(not dt_track.times)
    assert_true(_of64(dt_track.pending_start(1.0), _some64(1.5)))
    assert_true(not dt_track.active(1.4))
    assert_true(dt_track.active(1.5))
    assert_true(_of64(dt_track.frame_interval(), _some64(1.0 / 24.0)))

    # Opacity cycles also accept `.fps(..)`; other loop kinds keep theirs unchanged.
    var paced_cycle = LoopSpec.cycle(_cycle_a()).with_fps(24.0)
    assert_true(_of64(LoopTrack(paced_cycle.copy(), 0.0).frame_interval(), _some64(1.0 / 24.0)))
    assert_true(not LoopTrack(paced_cycle.copy().with_fps(CYCLE_DISPLAY_RATE), 0.0).frame_interval())
    var slide = LoopSpec.slide(1.0, V2(-1.0, 0.0), V2(2.0, 0.0))
    assert_true(_of64(LoopTrack(slide.copy().with_fps(24.0), 0.0).frame_interval(), _some64(1.0 / 24.0)))
    var fade = LoopSpec.opacity(1.0, 0.0, 0.2, 1.0)
    assert_true(loop_spec_eq(fade.copy().with_fps(24.0), fade))


def test_scale_loop_pulses_paces_cools_and_respects_reduced_motion() raises:
    var spec = LoopSpec.scale(1.0, 0.0, 0.8, 1.2)
    var track = LoopTrack(spec.copy(), 0.0)
    assert_true(not track.is_finite())
    assert_true(not track.frame_interval())
    assert_true(abs(track.scale(0.0, False).value().copy() - 0.8) < 1e-5)
    assert_true(abs(track.scale(0.5, False).value().copy() - 1.2) < 1e-5)
    assert_true(abs(track.scale(1.0, False).value().copy() - 0.8) < 1e-5)
    assert_true(abs(track.scale(0.5, True).value().copy() - 0.8) < 1e-5)
    var paced = spec.copy().with_fps(20.0)
    assert_true(loop_kind_eq(paced.kind, LoopKind.ScalePaced(0.8, 1.2, 20.0)))
    assert_true(_of64(LoopTrack(paced.copy(), 0.0).frame_interval(), _some64(1.0 / 20.0)))
    assert_true(loop_spec_eq(paced.copy().with_fps(CYCLE_DISPLAY_RATE), spec))
    track.retime(LoopSpec.scale(2.0, 0.0, 0.8, 1.2), 0.5)
    assert_true(abs(track.scale(0.5, False).value().copy() - 1.2) < 1e-4)
    track.enabled(False, 0.5)
    assert_true(abs(track.scale(2.0, False).value().copy() - 1.0) < 1e-3)


def test_shadow_sequence_repeating_release_hold_fps_and_reduced_motion() raises:
    var seq = ShadowSequence(_ring()).repeating().with_fps(24.0)
    var spec = LoopSpec.shadow(seq^)
    var track = LoopTrack(spec.copy(), 0.0)
    assert_true(not track.is_finite())
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 24.0)))
    var mid_pair = track.shadow_pose(0.5, False).value().copy()
    var mid = mid_pair[0].copy()
    assert_true(abs(mid.blur - 7.0) < 1e-4)
    assert_true(abs(mid.spread - 5.0) < 1e-4)
    assert_true(abs(mid.alpha - 0.3) < 1e-4)
    assert_true(mid_pair[1] == 1.0)
    var red_pair = track.shadow_pose(0.5, True).value().copy()
    assert_true(_sbeat_same(red_pair[0], _ring()[0]))
    assert_true(red_pair[1] == 1.0)
    track.enabled(False, 0.5)
    var w_cool = track.shadow_pose(2.0, False).value().copy()[1]
    assert_true(w_cool < 1e-3)

    var paced_seq = LoopSpec.sequence(Sequence(_pulse_beats()).repeating()).with_fps(30.0)
    assert_true(_of64(LoopTrack(paced_seq.copy(), 0.0).frame_interval(), _some64(1.0 / 30.0)))
    assert_true(not LoopTrack(paced_seq.copy().with_fps(0.0), 0.0).frame_interval())

    var hold = LoopTrack(LoopSpec.shadow(ShadowSequence(_ring())), 0.0)
    assert_true(hold.is_finite())
    assert_true(_sbeat_same(hold.shadow_pose(2.0, False).value().copy()[0], _ring()[1]))
    assert_true(_sbeat_same(hold.shadow_pose(0.5, True).value().copy()[0], _ring()[1]))

    var rel = LoopTrack(LoopSpec.shadow(ShadowSequence(_ring()).with_delay(0.2).release()), 0.0)
    assert_true(rel.is_finite())
    assert_true(not rel.shadow_pose(0.1, False))
    assert_true(rel.shadow_pose(0.7, False))
    assert_true(not rel.shadow_pose(1.5, False))
    assert_true(not rel.shadow_pose(0.7, True))


def test_slide_fps_paces_normalizes_preserves_easing_phase_and_times() raises:
    var plain = LoopSpec.slide(2.0, V2(0.0, 0.0), V2(-0.5, 0.0))
    assert_true(not LoopTrack(plain.copy(), 0.0).frame_interval())
    var eased = plain.copy().with_easing(Easing.Linear())
    assert_true(not LoopTrack(eased.copy(), 0.0).frame_interval())

    # Chaining `.fps()` and `.easing()` produces identical specs in either order.
    var paced_a = plain.copy().with_easing(Easing.Linear()).with_fps(30.0)
    var paced_b = plain.copy().with_fps(30.0).with_easing(Easing.Linear())
    assert_true(loop_spec_eq(paced_a.copy(), paced_b))
    assert_true(
        loop_kind_eq(
            paced_a.kind, LoopKind.SlidePaced(V2(0.0, 0.0), V2(-0.5, 0.0), Easing.Linear(), 30.0)
        )
    )
    var track = LoopTrack(paced_a.copy(), 0.0)
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 30.0)))
    assert_true(track.sample(0.5, False) == 1.0)
    assert_true(_ov2(track.offset(1.0, False), _somev2(-0.25, 0.0)))
    assert_true(_ov2(track.offset(2.0, False), _somev2(0.0, 0.0)))
    assert_true(_ov2(track.offset(0.3, True), _somev2(-0.25, 0.0)))

    # Sub-1 Hz clamps to 1.0 Hz; DISPLAY_RATE, <= 0, and non-finite return to unpaced variants.
    assert_true(_of64(LoopTrack(plain.copy().with_fps(0.25), 0.0).frame_interval(), _some64(1.0)))
    var raws = List[Float32]()
    raws.append(CYCLE_DISPLAY_RATE)
    raws.append(-15.0)
    raws.append(nan[DType.float32]())
    raws.append(inf[DType.float32]())
    raws.append(-inf[DType.float32]())
    for k in range(len(raws)):
        var raw = raws[k]
        assert_true(loop_spec_eq(plain.copy().with_fps(30.0).with_fps(raw), plain), "plain raw")
        assert_true(loop_spec_eq(eased.copy().with_fps(30.0).with_fps(raw), eased), "eased raw")
        var lit = LoopSpec(
            2.0, 0.0, LoopKind.SlidePaced(V2(0.0, 0.0), V2(-0.5, 0.0), Easing.Linear(), raw)
        )
        assert_true(not LoopTrack(lit^, 0.0).frame_interval(), "literal")
    var small_lit = LoopSpec(2.0, 0.0, LoopKind.SlidePaced(V2(0.0, 0.0), V2(-0.5, 0.0), Easing.Linear(), 0.1))
    assert_true(_of64(LoopTrack(small_lit^, 0.0).frame_interval(), _some64(1.0)))

    # Retiming between paced and continuous preserves phase with no jump.
    var before = track.phase(0.73)
    track.retime(
        LoopSpec.slide(4.0, V2(0.0, 0.0), V2(-0.5, 0.0)).with_easing(Easing.Linear()).with_fps(60.0), 0.73
    )
    assert_true(_c(track.phase(0.73), before, 1e-12))
    assert_true(_of64(track.frame_interval(), _some64(1.0 / 60.0)))
    before = track.phase(1.1)
    track.retime(eased.copy(), 1.1)
    assert_true(_c(track.phase(1.1), before, 1e-12))
    assert_true(not track.frame_interval())

    # Finite paced slide respects `with_times` and rests at `to`.
    var fin = LoopTrack.with_times(paced_a.copy(), 2, 0.0)
    assert_true(fin.is_finite())
    assert_true(Bool(fin.times) and fin.times.value().copy() == 2)
    assert_true(_of64(fin.frame_interval(), _some64(1.0 / 30.0)))
    assert_true(fin.active(3.5))
    assert_true(not fin.active(4.0))
    assert_true(_ov2(fin.offset(4.0, False), _somev2(-0.5, 0.0)))


def _flat(*vals: Float32) -> List[Float32]:
    var r = List[Float32]()
    for v in vals:
        r.append(v)
    return r^


def test_slide_piecewise_dwell_remaining_handles_lead_mid_wrap_delay_retime_and_cooling() raises:
    var lead = _flat(0.0, 0.0, 0.20, 0.0, 1.0, 1.0)
    var spec = LoopSpec.slide(10.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(lead.copy()))
    var track = LoopTrack(spec.copy(), 0.0)

    # Leading dwell [0.0, 0.20) wakes at 0.20 * period, then returns None on the ramp.
    var end = Float64(Float32(0.20)) * 10.0
    assert_true(_c(track.dwell_remaining(0.0).value().copy(), end, 1e-9))
    assert_true(_c(track.dwell_remaining(0.75).value().copy(), end - 0.75, 1e-9))
    assert_true(not track.dwell_remaining(end))
    assert_true(not track.dwell_remaining(end - 1e-12), "sub-epsilon guard prevents busy wake")
    assert_true(not track.dwell_remaining(5.0))
    assert_true(not track.dwell_remaining(nan[DType.float64]()))
    # Wraps cleanly back into the second cycle's dwell.
    assert_true(_c(track.dwell_remaining(10.0).value().copy(), end, 1e-9))

    # Works identically when paced via `.fps()`.
    var paced = LoopTrack(spec.copy().with_fps(30.0), 0.0)
    assert_true(_c(paced.dwell_remaining(0.0).value().copy(), end, 1e-9))
    assert_true(not paced.dwell_remaining(end))

    # Mid-cycle flat shelf [0.4, 0.6].
    var mid_pts = _flat(0.0, 0.0, 0.4, 0.5, 0.6, 0.5, 1.0, 1.0)
    var mid = LoopTrack(LoopSpec.slide(5.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(mid_pts^)), 0.0)
    assert_true(not mid.dwell_remaining(1.0))
    var mid_start = Float64(Float32(0.4)) * 5.0
    var mid_end = Float64(Float32(0.6)) * 5.0
    assert_true(_c(mid.dwell_remaining(mid_start).value().copy(), mid_end - mid_start, 1e-9))
    assert_true(_c(mid.dwell_remaining(2.5).value().copy(), mid_end - 2.5, 1e-9))
    assert_true(not mid.dwell_remaining(mid_end))

    # Continuous wrap-around flat dwell: [0.8, 1.0] (y=0) wraps into [0.0, 0.2] (y=0).
    var wrap_cont = _flat(0.0, 0.0, 0.2, 0.0, 0.5, 1.0, 0.8, 0.0, 1.0, 0.0)
    var wrap_spec = LoopSpec.slide(10.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(wrap_cont.copy()))
    var wrap = LoopTrack(wrap_spec.copy(), 0.0)
    var expected_wrap = (1.0 - 0.85 + Float64(Float32(0.2))) * 10.0
    assert_true(_c(wrap.dwell_remaining(8.5).value().copy(), expected_wrap, 1e-7))

    # Finite wrap extends across iteration 0 -> 1, then clamps at the end of the final iteration.
    var fin_wrap = LoopTrack.with_times(wrap_spec.copy(), 2, 0.0)
    assert_true(_c(fin_wrap.dwell_remaining(8.5).value().copy(), expected_wrap, 1e-7))
    assert_true(_c(fin_wrap.dwell_remaining(18.5).value().copy(), 1.5, 1e-7))
    assert_true(not fin_wrap.dwell_remaining(20.0))

    # Jumping wrap: [0.8, 1.0] holds y=1.0, wrapping to y=0.0 at 1.0 must wake at 1.0.
    var wrap_jump = _flat(0.0, 0.0, 0.2, 0.0, 0.8, 1.0, 1.0, 1.0)
    var jump = LoopTrack(LoopSpec.slide(10.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(wrap_jump^)), 0.0)
    assert_true(_c(jump.dwell_remaining(8.5).value().copy(), 1.5, 1e-7))

    # Delay returns None before `since` (`pending_start` owns that wait), then dwells at `since`.
    var delayed = LoopTrack(_delayed(spec.copy(), 1.5), 0.0)
    assert_true(_of64(delayed.pending_start(0.0), _some64(1.5)))
    assert_true(not delayed.dwell_remaining(0.0))
    assert_true(_c(delayed.dwell_remaining(1.5).value().copy(), end, 1e-9))

    # Retime (`phase0`), shift, and advance all preserve accurate remaining dwell.
    track.retime(LoopSpec.slide(20.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(lead.copy())), 1.0)
    var expected_retimed = (Float64(Float32(0.20)) - 0.1) * 20.0
    assert_true(_c(track.dwell_remaining(1.0).value().copy(), expected_retimed, 1e-7))
    track.shift(5.0)
    assert_true(_c(track.dwell_remaining(6.0).value().copy(), expected_retimed, 1e-7))
    track.advance(0.5)
    assert_true(_c(track.dwell_remaining(6.0).value().copy(), expected_retimed - 0.5, 1e-7))

    # Cooling amplitude envelope does not sleep across the flat segment.
    var cooling = LoopTrack(spec.copy(), 0.0)
    cooling.enabled(False, 0.5)
    assert_true(not cooling.dwell_remaining(0.55))

    # Entirely flat curve sleeps one period at a time without spinning or returning infinity.
    var all_flat = _flat(0.0, 0.5, 1.0, 0.5)
    var flat = LoopTrack(LoopSpec.slide(4.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Piecewise(all_flat^)), 0.0)
    assert_true(_c(flat.dwell_remaining(0.0).value().copy(), 4.0, 1e-9))
    assert_true(_c(flat.dwell_remaining(1.0).value().copy(), 3.0, 1e-9))


def test_essential_builder_defaults_off_and_survives_fps_and_easing() raises:
    var specs = List[LoopSpec]()
    specs.append(LoopSpec.sequence(Sequence(_beats_opacity_two())))
    specs.append(LoopSpec.shadow(ShadowSequence(_shadows_two())))
    specs.append(LoopSpec.cycle(Cycle(1.0, 0.0, _cycle_stops(), 0.5, 30.0)))
    specs.append(LoopSpec.opacity(1.0, 0.0, 0.2, 1.0))
    specs.append(LoopSpec.scale(1.0, 0.0, 0.9, 1.1))
    specs.append(LoopSpec.rotation(1.0))
    specs.append(LoopSpec.conic_angle(1.0))
    specs.append(LoopSpec.dash_phase(1.0))
    specs.append(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)))
    for k in range(len(specs)):
        var spec = specs[k].copy()
        assert_true(not spec.essential, "defaults to held under reduced motion")
        assert_true(spec.held(True) and not spec.held(False))
        var on = spec.copy().with_essential(True)
        assert_true(on.essential and not on.held(True) and not on.held(False))
        assert_true(not loop_spec_eq(on.copy(), spec), "the flag is part of the spec a commit compares")
        assert_true(loop_spec_eq(on.copy().with_essential(False), spec))
        # Pacing and easing rewrite `kind` only, in either order.
        assert_true(on.copy().with_fps(24.0).essential)
        assert_true(on.copy().with_fps(CYCLE_DISPLAY_RATE).essential)
        assert_true(on.copy().with_easing(Easing.Linear()).essential)
        assert_true(loop_spec_eq(spec.copy().with_fps(24.0).with_essential(True), on.copy().with_fps(24.0)))
        assert_true(
            loop_spec_eq(spec.copy().with_easing(Easing.Linear()).with_essential(True), on.copy().with_easing(Easing.Linear()))
        )
        assert_true(not LoopTrack(on.copy(), 0.0).held(True) and LoopTrack(spec.copy(), 0.0).held(True))


def _cycle_stops() -> List[Tuple[Float32, Float32]]:
    var st = List[Tuple[Float32, Float32]]()
    st.append(_st(0.0, 0.2))
    st.append(_st(1.0, 1.0))
    return st^


def test_essential_tracks_sample_as_if_motion_were_not_reduced() raises:
    var st = List[Tuple[Float32, Float32]]()
    st.append(_st(0.0, 0.2))
    st.append(_st(0.5, 1.0))
    st.append(_st(1.0, 0.2))
    var cycle = Cycle(1.0, 0.0, st^, 0.5, 30.0)
    var specs = List[LoopSpec]()
    specs.append(LoopSpec.cycle(cycle.copy()))
    specs.append(LoopSpec.opacity(1.0, 0.0, 0.2, 1.0))
    specs.append(LoopSpec.rotation(1.0).with_fps(30.0))
    specs.append(LoopSpec.conic_angle(1.0).with_fps(30.0))
    specs.append(LoopSpec.dash_phase(1.0).with_fps(30.0))
    specs.append(LoopSpec.scale(1.0, 0.0, 0.9, 1.1))
    specs.append(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)).with_easing(Easing.Linear()))
    specs.append(LoopSpec.sequence(Sequence(_beats_essential_two()).repeating()))
    specs.append(LoopSpec.sequence(Sequence(_beats_essential_two())))
    specs.append(LoopSpec.shadow(ShadowSequence(_shadows_blur()).repeating()))
    for k in range(len(specs)):
        var spec = specs[k].copy()
        var held = LoopTrack(spec.copy(), 0.0)
        var kept = LoopTrack(spec.copy().with_essential(True), 0.0)
        var now = 0.3
        # An essential track ignores the window's flag; a held one differs from its running self.
        assert_true(kept.sample_at(now, now, True) == kept.sample_at(now, now, False), "essential sample")
        assert_true(_of32(kept.scale(now, True), kept.scale(now, False)))
        assert_true(_ov2(kept.offset(now, True), kept.offset(now, False)))
        assert_true(_obeat(kept.pose(now, True), kept.pose(now, False)))
        assert_true(_osbeat(kept.shadow_pose(now, True), kept.shadow_pose(now, False)))
        assert_true(kept.sample_at(now, now, False) == held.sample_at(now, now, False))
        var moved = (
            held.sample_at(now, now, True) != held.sample_at(now, now, False)
            or not _of32(held.scale(now, True), held.scale(now, False))
            or not _ov2(held.offset(now, True), held.offset(now, False))
            or not _obeat(held.pose(now, True), held.pose(now, False))
            or not _osbeat(held.shadow_pose(now, True), held.shadow_pose(now, False))
        )
        assert_true(moved, "a held track holds its calm pose")
        assert_true(not kept.held_still(now, True) and not held.held_still(now, False))


def test_held_still_waits_for_the_cooling_envelope_on_kinds_that_use_it() raises:
    var cycle = Cycle(1.0, 0.0, _cycle_stops(), 0.5, 30.0)
    var specs = List[LoopSpec]()
    var enveloped = List[Bool]()
    specs.append(LoopSpec.cycle(cycle.copy()))
    enveloped.append(False)
    specs.append(LoopSpec.rotation(1.0))
    enveloped.append(False)
    specs.append(LoopSpec.rotation(1.0).with_fps(30.0))
    enveloped.append(False)
    specs.append(LoopSpec.conic_angle(1.0))
    enveloped.append(False)
    specs.append(LoopSpec.conic_angle(1.0).with_fps(30.0))
    enveloped.append(False)
    specs.append(LoopSpec.dash_phase(1.0))
    enveloped.append(False)
    specs.append(LoopSpec.dash_phase(1.0).with_fps(30.0))
    enveloped.append(False)
    specs.append(LoopSpec.opacity(1.0, 0.0, 0.2, 1.0))
    enveloped.append(False)
    # One-shots hold their end pose (or let go) whatever the envelope does.
    specs.append(LoopSpec.sequence(Sequence(_beats_scale_two())))
    enveloped.append(False)
    specs.append(LoopSpec.sequence(Sequence(_beats_scale_two()).release()))
    enveloped.append(False)
    specs.append(LoopSpec.shadow(ShadowSequence(_shadows_two())))
    enveloped.append(False)
    specs.append(LoopSpec.shadow(ShadowSequence(_shadows_two()).release()))
    enveloped.append(False)
    specs.append(LoopSpec.scale(1.0, 0.0, 0.9, 1.1))
    enveloped.append(True)
    specs.append(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)))
    enveloped.append(True)
    specs.append(LoopSpec.sequence(Sequence(_beats_scale_two()).repeating()))
    enveloped.append(True)
    specs.append(LoopSpec.shadow(ShadowSequence(_shadows_two()).repeating()))
    enveloped.append(True)
    for k in range(len(specs)):
        var spec = specs[k].copy()
        var env = enveloped[k]
        var track = LoopTrack(spec.copy(), 0.0)
        assert_true(track.held_still(1.0, True), "settled")
        track.enabled(False, 1.0)
        assert_true(track.held_still(1.05, True) == (not env), "cooling")
        if env:
            # The held pose is what moves while it cools, so a step can't skip the node.
            assert_true(not _snap_eq(track, 1.02, 1.08), "the held pose cools")
        else:
            assert_true(_snap_eq(track, 1.02, 1.08), "the held pose ignores the envelope")
            assert_true(_snap_eq(track, 1.02, 9.0))
        assert_true(track.held_still(9.0, True), "cooled")
        assert_true(not track.held_still(9.0, False))
        assert_true(not LoopTrack(spec.copy().with_essential(True), 0.0).held_still(9.0, True))


def test_reduced_motion_lands_a_finite_slide_unless_it_is_essential() raises:
    var spec = LoopSpec.slide(1.0, V2(0.0, 0.0), V2(2.0, 0.0)).with_easing(Easing.Linear())
    var held = LoopTrack.with_times(spec.copy(), 2, 0.0)
    var kept = LoopTrack.with_times(spec.copy().with_essential(True), 2, 0.0)
    assert_true(_ov2(held.offset(0.25, True), _somev2(2.0, 0.0)), "a held finite slide rests at its end pose")
    assert_true(_ov2(kept.offset(0.25, True), _somev2(0.5, 0.0)), "an essential one plays out")
    assert_true(kept.active(1.5) and not kept.active(2.0))
    var landed = kept.copy()
    landed.finish()
    assert_true(_ov2(landed.offset(0.25, True), _somev2(2.0, 0.0)), "an explicit settle still lands it")


def test_set_enabled_snap_lands_amplitude_immediately_without_cooling_tail() raises:
    var track = LoopTrack(LoopSpec.scale(1.0, 0.0, 0.8, 1.2), 0.0)
    assert_true(track.active(0.25))
    track.set_enabled(False, 0.25, True)
    assert_true(not track.active(0.25), "snapped disable must settle amplitude to 0 immediately")
    assert_true(_of32(track.scale(0.25, False), _some32(1.0)))
    track.set_enabled(True, 0.30, True)
    assert_true(track.active(0.30), "snapped re-enable must restore amplitude to 1 immediately")


def test_conic_angle_and_dash_phase_pacing_retime_and_finite_times() raises:
    var conic = LoopSpec.conic_angle(2.0)
    assert_true(loop_kind_eq(conic.kind, LoopKind.ConicAngle()))
    assert_true(loop_kind_eq(conic.copy().with_fps(24.0).kind, LoopKind.ConicAnglePaced(24.0)))
    assert_true(loop_spec_eq(conic.copy().with_fps(24.0).with_fps(CYCLE_DISPLAY_RATE), conic))
    assert_true(_of64(LoopTrack(conic.copy().with_fps(24.0), 0.0).frame_interval(), _some64(1.0 / 24.0)))

    var conic_track = LoopTrack(conic.copy(), 0.0)
    assert_true(abs(conic_track.sample(0.5, False) - FRAC_PI_2_32) < 1e-6)
    assert_true(conic_track.sample(0.5, True) == 0.0, "reduced motion holds conic rest angle")
    var before = conic_track.sample(0.5, False)
    conic_track.retime(LoopSpec.conic_angle(4.0).with_fps(20.0), 0.5)
    assert_true(abs(conic_track.sample(0.5, False) - before) < 1e-6, "retime preserves conic phase")

    var finite_conic = LoopTrack.with_times(LoopSpec.conic_angle(1.0), 2, 0.0)
    assert_true(finite_conic.is_finite())
    assert_true(Bool(finite_conic.times) and finite_conic.times.value().copy() == 2)
    assert_true(finite_conic.active(1.5))
    assert_true(abs(finite_conic.sample(1.5, False) - PI32) < 1e-6)
    assert_true(not finite_conic.active(2.0))
    assert_true(abs(finite_conic.sample(2.0, False) - TAU_32) < 1e-6)

    var dash = LoopSpec.dash_phase(0.8)
    assert_true(loop_kind_eq(dash.kind, LoopKind.DashPhase()))
    assert_true(loop_kind_eq(dash.copy().with_fps(30.0).kind, LoopKind.DashPhasePaced(30.0)))
    assert_true(loop_spec_eq(dash.copy().with_fps(30.0).with_fps(CYCLE_DISPLAY_RATE), dash))
    assert_true(_of64(LoopTrack(dash.copy().with_fps(30.0), 0.0).frame_interval(), _some64(1.0 / 30.0)))

    var dash_track = LoopTrack(dash.copy(), 0.0)
    assert_true(abs(dash_track.sample(0.2, False) - 0.25) < 1e-6)
    assert_true(dash_track.sample(0.2, True) == 0.0, "reduced motion holds dash rest phase")
    var dash_before = dash_track.sample(0.2, False)
    dash_track.retime(LoopSpec.dash_phase(1.6), 0.2)
    assert_true(abs(dash_track.sample(0.2, False) - dash_before) < 1e-6, "retime preserves dash phase")

    var finite_dash = LoopTrack.with_times(LoopSpec.dash_phase(0.5), 2, 0.0)
    assert_true(finite_dash.is_finite())
    assert_true(finite_dash.active(0.75))
    assert_true(abs(finite_dash.sample(0.75, False) - 0.5) < 1e-6)
    assert_true(not finite_dash.active(1.0))
    assert_true(abs(finite_dash.sample(1.0, False) - 1.0) < 1e-6)


def test_finite_follow_clock_advances_and_retime_with_times_at_uses_start() raises:
    var base = LoopSpec.slide(4.0, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Linear())
    var wall = base.copy().with_follow_clock(True)
    assert_true(not base.follow_clock)
    assert_true(wall.follow_clock)

    # Default finite track ignores advance(); follow_clock(true) advances its timeline.
    var keep = LoopTrack.with_times(base.copy(), 1, 0.0)
    var synced = LoopTrack.with_times(wall.copy(), 1, 0.0)
    keep.advance(0.75)
    synced.advance(0.75)
    assert_true(_c(keep.phase(1.25), 0.3125, 1e-9))
    assert_true(_c(synced.phase(1.25), 0.5, 1e-9))
    assert_true(not synced.active(3.25), "reaches end after 4.0 s total elapsed (3.25 + 0.75)")

    # Delayed follow_clock finite track also starts sooner after advance().
    var delayed = LoopTrack.with_times(_delayed(wall.copy(), 2.0), 1, 0.0)
    delayed.advance(0.75)
    assert_true(_of64(delayed.pending_start(1.0), _some64(1.25)))
    assert_true(_c(delayed.phase(3.25), 0.5, 1e-9))

    # retime_with_times_at starts restarted finite tracks at `start` (frame presented time),
    # not `now` (pre-step time), avoiding double-counting frame `dt`.
    var track = LoopTrack.with_times(wall.copy(), 1, 0.0)
    var shrunk = LoopSpec.slide(2.5, V2(0.0, 0.0), V2(-1.0, 0.0)).with_easing(Easing.Linear()).with_follow_clock(True)
    track.retime_with_times_at(shrunk.copy(), Optional[UInt32](UInt32(1)), 1.0, 1.5)
    assert_true(track.phase(1.5) == 0.0, "at presented frame time start=1.5, elapsed must be 0")
    assert_true(_c(track.phase(2.0), 0.2, 1e-9))
    assert_true(not track.active(4.0), "finishes cleanly at start + 2.5 = 4.0")


def test_rotation_method_samples_continuous_paced_reduced_essential_and_disabled_tracks() raises:
    # Continuous rotation: quarter turn and half turn.
    var continuous = LoopTrack(LoopSpec.rotation(2.0), 0.0)
    assert_true(_of32(continuous.rotation(0.0, False), _some32(0.0)))
    assert_true(abs(continuous.rotation(0.5, False).value().copy() - FRAC_PI_2_32) < 1e-6)
    assert_true(abs(continuous.rotation(1.0, False).value().copy() - PI32) < 1e-6)
    assert_true(_of32(continuous.rotation(0.5, True), _some32(0.0)), "reduced motion holds 0.0 rad")

    # Paced (.fps(24.0)) rotation samples identically via rotation() and honors .essential(true).
    var paced_spec = LoopSpec.rotation(2.0).with_fps(24.0)
    var paced = LoopTrack(paced_spec.copy(), 0.0)
    assert_true(abs(paced.rotation(0.5, False).value().copy() - FRAC_PI_2_32) < 1e-6)
    assert_true(_of32(paced.rotation(0.5, True), _some32(0.0)))

    var essential = LoopTrack(paced_spec.copy().with_essential(True), 0.0)
    assert_true(abs(essential.rotation(0.5, True).value().copy() - FRAC_PI_2_32) < 1e-6)
    assert_true(abs(essential.rotation(1.0, True).value().copy() - PI32) < 1e-6)

    # Dropping the loop (amplitude target <= 0.0) returns None immediately so commit can spring home.
    continuous.set_enabled(False, 0.5, False)
    assert_true(not continuous.rotation(0.5, False))

    # Non-rotation loop kinds return None.
    assert_true(not LoopTrack(LoopSpec.opacity(1.0, 0.0, 0.2, 1.0), 0.0).rotation(0.25, False))
    assert_true(not LoopTrack(LoopSpec.scale(1.0, 0.0, 0.8, 1.2), 0.0).rotation(0.25, False))
    assert_true(not LoopTrack(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)), 0.0).rotation(0.25, False))
    assert_true(not LoopTrack(LoopSpec.conic_angle(1.0), 0.0).rotation(0.25, False))
    assert_true(not LoopTrack(LoopSpec.dash_phase(1.0), 0.0).rotation(0.25, False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
