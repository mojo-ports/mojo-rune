# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/looping.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Clock-driven periodic and finite motion. Visibility is a renderer decision, not a second clock.

Deviations: `Phase` is `(done, since)` fields; spec equality is structural helpers (`loop_spec_eq`);
builder names that clash with fields use `with_` (`with_essential`, `with_follow_clock`, `with_easing`,
`with_fps`); `[f32; 2]` is `SIMD[float32, 2]`; `TAU` is `TAU32`. `pose`/`motion` return `Optional`.
Step 58: `shadow_pose` returns `Optional[...]()` directly and `dwell_remaining` falls through to its piecewise check instead of returning early (Mojo 1.3 cannot copy `Optional[Tuple[ShadowBeat, Float32]]`, and a dead initial value warned under --Werror). No behaviour change.
"""
from std.math import isfinite, isnan, inf, floor
from rune_motion.animated import Animated
from rune_motion.curve import Anim, Curve
from rune_motion.cycle import Cycle, CYCLE_DISPLAY_RATE
from rune_motion.easing import Easing
from rune_motion.playback import rem_euclid
from rune_motion.props import PropClass
from rune_motion.sequence import Beat, Sequence, SequenceMode, ShadowBeat, ShadowSequence, normalize_sequence_fps
from rune_motion.spring import Spring
from rune_motion.value import F32

comptime V2 = SIMD[DType.float32, 2]
comptime TAU32: Float32 = 6.2831855


def easing_eq(a: Easing, b: Easing) -> Bool:
    match a:
        case Easing.Linear():
            return b.is_linear()
        case Easing.Bezier(x):
            match b:
                case Easing.Bezier(y):
                    return x.x1 == y.x1 and x.y1 == y.y1 and x.x2 == y.x2 and x.y2 == y.y2
                case _:
                    return False
        case Easing.Steps(n, p):
            match b:
                case Easing.Steps(m, q):
                    return n == m and p == q
                case _:
                    return False
        case Easing.Piecewise(s):
            match b:
                case Easing.Piecewise(t):
                    if len(s) != len(t):
                        return False
                    for i in range(len(s)):
                        if s[i] != t[i]:
                            return False
                    return True
                case _:
                    return False


def _beat_eq(a: Beat, b: Beat) -> Bool:
    return (
        a.at == b.at and a.opacity == b.opacity and a.scale == b.scale and a.translate == b.translate
        and a.rotate == b.rotate and easing_eq(a.easing, b.easing)
    )


def _sbeat_eq(a: ShadowBeat, b: ShadowBeat) -> Bool:
    return (
        a.at == b.at and a.x == b.x and a.y == b.y and a.blur == b.blur and a.spread == b.spread
        and a.alpha == b.alpha and easing_eq(a.easing, b.easing)
    )


def _seq_eq(a: Sequence, b: Sequence) -> Bool:
    if len(a.frames) != len(b.frames) or a.delay != b.delay or a.mode != b.mode or a.fps != b.fps:
        return False
    for i in range(len(a.frames)):
        if not _beat_eq(a.frames[i], b.frames[i]):
            return False
    return True


def _sseq_eq(a: ShadowSequence, b: ShadowSequence) -> Bool:
    if len(a.frames) != len(b.frames) or a.delay != b.delay or a.mode != b.mode or a.fps != b.fps:
        return False
    for i in range(len(a.frames)):
        if not _sbeat_eq(a.frames[i], b.frames[i]):
            return False
    return True


def _cycle_eq(a: Cycle, b: Cycle) -> Bool:
    if a.period != b.period or a.phase != b.phase or a.still != b.still or a.fps != b.fps:
        return False
    if len(a.stops) != len(b.stops):
        return False
    for i in range(len(a.stops)):
        if a.stops[i][0] != b.stops[i][0] or a.stops[i][1] != b.stops[i][1]:
            return False
    return True


union LoopKind(Copyable):
    case Opacity(Float32, Float32)  # low, high
    case OpacityCycle(Cycle)
    case Scale(Float32, Float32)
    case ScalePaced(Float32, Float32, Float32)  # low, high, fps
    case Sequence(Sequence)
    case Shadow(ShadowSequence)
    case Rotation()
    case RotationPaced(Float32)
    case ConicAngle()
    case ConicAnglePaced(Float32)
    case DashPhase()
    case DashPhasePaced(Float32)
    case Slide(V2, V2)  # from, to
    case SlideEased(V2, V2, Easing)
    case SlidePaced(V2, V2, Easing, Float32)

    def is_slide(self) -> Bool:
        match self:
            case LoopKind.Slide(_, _):
                return True
            case LoopKind.SlideEased(_, _, _):
                return True
            case LoopKind.SlidePaced(_, _, _, _):
                return True
            case _:
                return False

    def supports_times(self) -> Bool:
        if self.is_slide():
            return True
        match self:
            case LoopKind.ConicAngle():
                return True
            case LoopKind.ConicAnglePaced(_):
                return True
            case LoopKind.DashPhase():
                return True
            case LoopKind.DashPhasePaced(_):
                return True
            case _:
                return False


def loop_kind_eq(a: LoopKind, b: LoopKind) -> Bool:
    match a:
        case LoopKind.Opacity(l, h):
            match b:
                case LoopKind.Opacity(l2, h2):
                    return l == l2 and h == h2
                case _:
                    return False
        case LoopKind.OpacityCycle(c):
            match b:
                case LoopKind.OpacityCycle(c2):
                    return _cycle_eq(c, c2)
                case _:
                    return False
        case LoopKind.Scale(l, h):
            match b:
                case LoopKind.Scale(l2, h2):
                    return l == l2 and h == h2
                case _:
                    return False
        case LoopKind.ScalePaced(l, h, f):
            match b:
                case LoopKind.ScalePaced(l2, h2, f2):
                    return l == l2 and h == h2 and f == f2
                case _:
                    return False
        case LoopKind.Sequence(s):
            match b:
                case LoopKind.Sequence(s2):
                    return _seq_eq(s, s2)
                case _:
                    return False
        case LoopKind.Shadow(s):
            match b:
                case LoopKind.Shadow(s2):
                    return _sseq_eq(s, s2)
                case _:
                    return False
        case LoopKind.Rotation():
            match b:
                case LoopKind.Rotation():
                    return True
                case _:
                    return False
        case LoopKind.RotationPaced(f):
            match b:
                case LoopKind.RotationPaced(f2):
                    return f == f2
                case _:
                    return False
        case LoopKind.ConicAngle():
            match b:
                case LoopKind.ConicAngle():
                    return True
                case _:
                    return False
        case LoopKind.ConicAnglePaced(f):
            match b:
                case LoopKind.ConicAnglePaced(f2):
                    return f == f2
                case _:
                    return False
        case LoopKind.DashPhase():
            match b:
                case LoopKind.DashPhase():
                    return True
                case _:
                    return False
        case LoopKind.DashPhasePaced(f):
            match b:
                case LoopKind.DashPhasePaced(f2):
                    return f == f2
                case _:
                    return False
        case LoopKind.Slide(a1, a2):
            match b:
                case LoopKind.Slide(b1, b2):
                    return a1 == b1 and a2 == b2
                case _:
                    return False
        case LoopKind.SlideEased(a1, a2, e):
            match b:
                case LoopKind.SlideEased(b1, b2, e2):
                    return a1 == b1 and a2 == b2 and easing_eq(e, e2)
                case _:
                    return False
        case LoopKind.SlidePaced(a1, a2, e, f):
            match b:
                case LoopKind.SlidePaced(b1, b2, e2, f2):
                    return a1 == b1 and a2 == b2 and easing_eq(e, e2) and f == f2
                case _:
                    return False


def normalize_fps(fps: Float32) -> Float32:
    if isfinite(fps) and fps > 0.0:
        return Float32(1.0) if fps < 1.0 else fps
    return CYCLE_DISPLAY_RATE


def is_default_slide_easing(e: Easing) -> Bool:
    return easing_eq(e, Easing.ease_in_out())


struct LoopSpec(Copyable):
    var period: Float64
    var delay: Float64
    var kind: LoopKind
    var essential: Bool
    var follow_clock: Bool

    def __init__(out self, period: Float64, delay: Float64, var kind: LoopKind):
        self.period = period
        self.delay = delay
        self.kind = kind^
        self.essential = False
        self.follow_clock = False

    @staticmethod
    def sequence(var frames: Sequence) -> LoopSpec:
        var p = frames.duration()
        var d = frames.delay
        return LoopSpec(p, d, LoopKind.Sequence(frames^))

    @staticmethod
    def shadow(var frames: ShadowSequence) -> LoopSpec:
        var p = frames.duration()
        var d = frames.delay
        return LoopSpec(p, d, LoopKind.Shadow(frames^))

    @staticmethod
    def cycle(var cycle: Cycle) -> LoopSpec:
        var p = Float64(cycle.period)
        return LoopSpec(p, 0.0, LoopKind.OpacityCycle(cycle^))

    @staticmethod
    def opacity(period: Float64, delay: Float64, low: Float32, high: Float32) -> LoopSpec:
        return LoopSpec(period, delay, LoopKind.Opacity(low, high))

    @staticmethod
    def scale(period: Float64, delay: Float64, low: Float32, high: Float32) -> LoopSpec:
        return LoopSpec(period, delay, LoopKind.Scale(low, high))

    @staticmethod
    def rotation(period: Float64) -> LoopSpec:
        return LoopSpec(period, 0.0, LoopKind.Rotation())

    @staticmethod
    def conic_angle(period: Float64) -> LoopSpec:
        return LoopSpec(period, 0.0, LoopKind.ConicAngle())

    @staticmethod
    def dash_phase(period: Float64) -> LoopSpec:
        return LoopSpec(period, 0.0, LoopKind.DashPhase())

    @staticmethod
    def slide(period: Float64, from_: V2, to: V2) -> LoopSpec:
        return LoopSpec(period, 0.0, LoopKind.Slide(from_, to))

    def with_essential(var self, on: Bool) -> LoopSpec:
        self.essential = on
        return self^

    def with_follow_clock(var self, on: Bool) -> LoopSpec:
        self.follow_clock = on
        return self^

    def held(self, reduced_motion: Bool) -> Bool:
        return reduced_motion and not self.essential

    def with_easing(var self, var easing: Easing) -> LoopSpec:
        var k = self.kind.copy()
        match k:
            case LoopKind.Slide(f, t):
                self.kind = LoopKind.SlideEased(f, t, easing^)
            case LoopKind.SlideEased(f, t, _):
                self.kind = LoopKind.SlideEased(f, t, easing^)
            case LoopKind.SlidePaced(f, t, _, fps):
                self.kind = LoopKind.SlidePaced(f, t, easing^, fps)
            case _:
                pass
        return self^

    def with_fps(var self, fps: Float32) -> LoopSpec:
        var hz = normalize_fps(fps)
        var disp = hz == CYCLE_DISPLAY_RATE
        var k = self.kind.copy()
        match k:
            case LoopKind.Rotation():
                self.kind = LoopKind.Rotation() if disp else LoopKind.RotationPaced(hz)
            case LoopKind.RotationPaced(_):
                self.kind = LoopKind.Rotation() if disp else LoopKind.RotationPaced(hz)
            case LoopKind.ConicAngle():
                self.kind = LoopKind.ConicAngle() if disp else LoopKind.ConicAnglePaced(hz)
            case LoopKind.ConicAnglePaced(_):
                self.kind = LoopKind.ConicAngle() if disp else LoopKind.ConicAnglePaced(hz)
            case LoopKind.DashPhase():
                self.kind = LoopKind.DashPhase() if disp else LoopKind.DashPhasePaced(hz)
            case LoopKind.DashPhasePaced(_):
                self.kind = LoopKind.DashPhase() if disp else LoopKind.DashPhasePaced(hz)
            case LoopKind.OpacityCycle(c):
                var c2 = c.copy()
                c2.fps = hz
                self.kind = LoopKind.OpacityCycle(c2^)
            case LoopKind.Scale(l, h):
                self.kind = LoopKind.Scale(l, h) if disp else LoopKind.ScalePaced(l, h, hz)
            case LoopKind.ScalePaced(l, h, _):
                self.kind = LoopKind.Scale(l, h) if disp else LoopKind.ScalePaced(l, h, hz)
            case LoopKind.Sequence(s):
                var s2 = s.copy()
                s2.fps = hz
                self.kind = LoopKind.Sequence(s2^)
            case LoopKind.Shadow(s):
                var s2 = s.copy()
                s2.fps = hz
                self.kind = LoopKind.Shadow(s2^)
            case LoopKind.Slide(f, t):
                if not disp:
                    self.kind = LoopKind.SlidePaced(f, t, Easing.ease_in_out(), hz)
            case LoopKind.SlideEased(f, t, e):
                if not disp:
                    self.kind = LoopKind.SlidePaced(f, t, e.copy(), hz)
            case LoopKind.SlidePaced(f, t, e, _):
                if disp:
                    if is_default_slide_easing(e):
                        self.kind = LoopKind.Slide(f, t)
                    else:
                        self.kind = LoopKind.SlideEased(f, t, e.copy())
                else:
                    self.kind = LoopKind.SlidePaced(f, t, e.copy(), hz)
            case _:
                pass
        return self^


def loop_spec_eq(a: LoopSpec, b: LoopSpec) -> Bool:
    return (
        a.period == b.period and a.delay == b.delay and a.essential == b.essential
        and a.follow_clock == b.follow_clock and loop_kind_eq(a.kind, b.kind)
    )


def playing_since(now: Float64, delay: Float64) -> Float64:
    var n = now if isfinite(now) else Float64(0.0)
    var since = n + delay
    return since if isfinite(since) else n


struct LoopTrack(Copyable):
    var spec: LoopSpec
    var times: Optional[UInt32]
    var done: Bool  # Phase::Done
    var since: Float64  # Phase::Playing { since }
    var phase0: Float64
    var amplitude: Animated[F32]

    def __init__(out self, var spec: LoopSpec, now: Float64):
        debug_assert(isfinite(spec.period) and spec.period > 0.0, "loop period")
        debug_assert(isfinite(spec.delay) and spec.delay >= 0.0, "loop delay")
        self.since = playing_since(now, spec.delay)
        self.spec = spec^
        self.times = Optional[UInt32]()
        self.done = False
        self.phase0 = 0.0
        self.amplitude = Animated[F32](F32(1.0)).with_class(PropClass.Opacity)

    @staticmethod
    def with_times(var spec: LoopSpec, times: UInt32, now: Float64) -> LoopTrack:
        var supports = spec.kind.supports_times()
        var delay = spec.delay
        var t = LoopTrack(spec^, now)
        if supports:
            t.times = Optional[UInt32](times)
            if times == 0:
                t.done = True
        _ = delay
        return t^

    def held(self, reduced_motion: Bool) -> Bool:
        return self.spec.held(reduced_motion)

    def held_still(self, now: Float64, reduced_motion: Bool) -> Bool:
        var ignores = False
        match self.spec.kind:
            case LoopKind.OpacityCycle(_):
                ignores = True
            case LoopKind.Rotation():
                ignores = True
            case LoopKind.RotationPaced(_):
                ignores = True
            case LoopKind.ConicAngle():
                ignores = True
            case LoopKind.ConicAnglePaced(_):
                ignores = True
            case LoopKind.DashPhase():
                ignores = True
            case LoopKind.DashPhasePaced(_):
                ignores = True
            case LoopKind.Opacity(_, _):
                ignores = True
            case LoopKind.Sequence(f):
                ignores = not f.is_repeating()
            case LoopKind.Shadow(f):
                ignores = not f.is_repeating()
            case _:
                pass
        return self.held(reduced_motion) and (ignores or not isfinite(now) or self.amplitude.is_settled(now))

    def is_finite(self) -> Bool:
        match self.spec.kind:
            case LoopKind.Sequence(f):
                if not f.is_repeating():
                    return True
            case LoopKind.Shadow(f):
                if not f.is_repeating():
                    return True
            case _:
                pass
        return self.spec.kind.supports_times() and Bool(self.times)

    def total_duration(self) -> Float64:
        if self.times and self.spec.kind.supports_times():
            return self.spec.period * Float64(self.times.value())
        return self.spec.period

    def phase(self, now: Float64) -> Float64:
        if self.done:
            return 1.0
        if not isfinite(now):
            if self.is_finite():
                return 1.0 if now > 0.0 else 0.0
            return self.phase0
        if self.is_finite():
            if self.spec.kind.supports_times():
                var n = self.times.or_else(UInt32(0))
                if n == 0:
                    return 1.0
                var elapsed = now - self.since
                if elapsed <= 0.0:
                    return 0.0
                var total = self.spec.period * Float64(n)
                if elapsed >= total:
                    return 1.0
                var cycles = elapsed / self.spec.period
                return rem_euclid(cycles, 1.0) if isfinite(cycles) else Float64(0.0)
            var frac = (now - self.since) / self.spec.period
            if isnan(frac):
                return 0.0
            return min(max(frac, 0.0), 1.0)
        var total = self.phase0 + max(now - self.since, 0.0) / self.spec.period
        return rem_euclid(total, 1.0) if isfinite(total) else self.phase0

    def retime(mut self, var spec: LoopSpec, now: Float64):
        var t = self.times
        self.retime_with_times(spec^, t, now)

    def retime_with_times(mut self, var spec: LoopSpec, times: Optional[UInt32], now: Float64):
        self.retime_with_times_at(spec^, times, now, now)

    def retime_with_times_at(mut self, var spec: LoopSpec, times: Optional[UInt32], now: Float64, start: Float64):
        debug_assert(isfinite(spec.period) and spec.period > 0.0, "loop period")
        var tm = times if spec.kind.supports_times() else Optional[UInt32]()
        var same_times = (Bool(self.times) == Bool(tm)) and (not self.times or self.times.value() == tm.value())
        if loop_spec_eq(self.spec, spec) and same_times:
            return
        var new_finite = Bool(tm)
        match spec.kind:
            case LoopKind.Sequence(f):
                if not f.is_repeating():
                    new_finite = True
            case LoopKind.Shadow(f):
                if not f.is_repeating():
                    new_finite = True
            case _:
                pass
        if self.is_finite() or new_finite:
            if tm:
                self = LoopTrack.with_times(spec^, tm.value(), start)
            else:
                self = LoopTrack(spec^, start)
            return
        self.phase0 = self.phase(now)
        if isfinite(now) and not self.done:
            self.since = max(now, self.since)
        self.spec = spec^
        self.times = Optional[UInt32]()

    def is_enabled(self) -> Bool:
        return self.amplitude.target().v > 0.0

    def enabled(mut self, enabled: Bool, now: Float64):
        self.set_enabled(enabled, now, False)

    def set_enabled(mut self, enabled: Bool, now: Float64, snap: Bool):
        var target = Float32(1.0) if enabled else Float32(0.0)
        if snap or not isfinite(now):
            self.amplitude.set(F32(target))
        else:
            self.amplitude.animate_to(F32(target), Anim(Curve.Spring(Spring(0.18, 0.0))), now)

    def shift(mut self, delta: Float64):
        if not isfinite(delta):
            return
        if not self.done:
            self.since += delta
        self.amplitude.shift(delta)

    def advance(mut self, dt: Float64):
        if not isfinite(dt):
            return
        if (not self.is_finite() or self.spec.follow_clock) and not self.done:
            self.since -= dt

    def finish(mut self):
        if self.is_finite():
            self.done = True

    def active(self, now: Float64) -> Bool:
        if not isfinite(now):
            return False
        if self.done:
            return False
        if self.is_finite():
            return self.amplitude.target().v > 0.0 and now >= self.since and now < self.since + self.total_duration()
        return (self.amplitude.target().v > 0.0 and now >= self.since) or not self.amplitude.is_settled(now)

    def pending_start(self, now: Float64) -> Optional[Float64]:
        if not isfinite(now):
            return Optional[Float64]()
        if (not self.done) and self.amplitude.target().v > 0.0 and now < self.since:
            return Optional[Float64](self.since)
        return Optional[Float64]()

    def dwell_remaining(self, now: Float64) -> Optional[Float64]:
        var none = Optional[Float64]()
        var easing = Easing.Linear()
        match self.spec.kind:
            case LoopKind.SlideEased(_, _, e):
                easing = e.copy()
            case LoopKind.SlidePaced(_, _, e, _):
                easing = e.copy()
            case _:
                pass
        match easing:
            case Easing.Piecewise(_):
                pass
            case _:
                return none
        if not isfinite(now) or not self.active(now) or not self.amplitude.is_settled(now):
            return none
        if self.done:
            return none
        if now < self.since:
            return none
        var p = self.phase(now)
        if not isfinite(p) or not (p >= 0.0 and p < 1.0):
            return none
        var endo = easing.flat_segment_end(p)
        if not endo:
            return none
        var end = endo.value()
        var rem_phase = end - p
        if end >= 1.0:
            var can_wrap: Bool
            if self.times:
                var total = self.spec.period * Float64(self.times.value())
                var after_wrap = (now - self.since) + rem_phase * self.spec.period
                can_wrap = after_wrap < total - self.spec.period * 1e-9
            else:
                can_wrap = True
            if can_wrap and easing.eval(Float32(p)) == easing.eval(0.0):
                var he = easing.flat_segment_end(0.0)
                if he and he.value() < 1.0:
                    rem_phase += he.value()
        var rem = rem_phase * self.spec.period
        if self.times:
            var left = self.spec.period * Float64(self.times.value()) - (now - self.since)
            rem = min(rem, left)
        var eps = max(self.spec.period * 1e-12, 1e-9)
        if isfinite(rem) and rem > eps:
            return Optional[Float64](rem)
        return none

    def frame_interval(self) -> Optional[Float64]:
        var hz: Float32
        match self.spec.kind:
            case LoopKind.OpacityCycle(c):
                return c.frame_interval()
            case LoopKind.RotationPaced(f):
                hz = normalize_fps(f)
            case LoopKind.ConicAnglePaced(f):
                hz = normalize_fps(f)
            case LoopKind.DashPhasePaced(f):
                hz = normalize_fps(f)
            case LoopKind.ScalePaced(_, _, f):
                hz = normalize_fps(f)
            case LoopKind.SlidePaced(_, _, _, f):
                hz = normalize_fps(f)
            case LoopKind.Sequence(s):
                hz = normalize_sequence_fps(s.fps)
            case LoopKind.Shadow(s):
                hz = normalize_sequence_fps(s.fps)
            case _:
                return Optional[Float64]()
        if hz != CYCLE_DISPLAY_RATE:
            return Optional[Float64](1.0 / Float64(hz))
        return Optional[Float64]()

    def sample(self, now: Float64, reduced: Bool) -> Float32:
        return self.sample_at(now, now, reduced)

    def sample_at(self, now: Float64, wall: Float64, reduced_in: Bool) -> Float32:
        var reduced = self.held(reduced_in)
        var phase = Float32(0.0) if reduced else Float32(self.phase(now))
        match self.spec.kind:
            case LoopKind.Sequence(_):
                return self.pose(now, reduced).value().opacity
            case LoopKind.OpacityCycle(c):
                return c.still if reduced else c.sample(wall)
            case LoopKind.Rotation():
                return phase * TAU32
            case LoopKind.RotationPaced(_):
                return phase * TAU32
            case LoopKind.ConicAngle():
                return phase * TAU32
            case LoopKind.ConicAnglePaced(_):
                return phase * TAU32
            case LoopKind.DashPhase():
                return phase
            case LoopKind.DashPhasePaced(_):
                return phase
            case LoopKind.Opacity(low, high):
                var tri = phase * 2.0 if phase < 0.5 else (1.0 - phase) * 2.0
                return low + (high - low) * Easing.ease_in_out().eval(tri) * self.amplitude.sample(now).v
            case _:
                return 1.0

    def scale(self, now: Float64, reduced_in: Bool) -> Optional[Float32]:
        var reduced = self.held(reduced_in)
        var low = Float32(0.0)
        var high = Float32(0.0)
        var is_scale = False
        match self.spec.kind:
            case LoopKind.Scale(l, h):
                low = l
                high = h
                is_scale = True
            case LoopKind.ScalePaced(l, h, _):
                low = l
                high = h
                is_scale = True
            case LoopKind.Sequence(_):
                var p = self.pose(now, reduced)
                if p:
                    return Optional[Float32](p.value().scale)
                return Optional[Float32]()
            case _:
                pass
        if not is_scale:
            return Optional[Float32]()
        var phase = Float32(0.0) if reduced else Float32(self.phase(now))
        var tri = phase * 2.0 if phase < 0.5 else (1.0 - phase) * 2.0
        var raw = max(low + (high - low) * Easing.ease_in_out().eval(tri), Float32(0.0))
        var a = self.amplitude.sample(now).v
        return Optional[Float32](max(1.0 + (raw - 1.0) * a, Float32(0.0)))

    def shadow_pose(self, now: Float64, reduced_in: Bool) -> Optional[Tuple[ShadowBeat, Float32]]:
        match self.spec.kind:
            case LoopKind.Shadow(frames):
                var reduced = self.held(reduced_in)
                match frames.mode:
                    case SequenceMode.Repeating:
                        var at = Float64(0.0) if reduced else self.phase(now) * frames.duration()
                        var a = min(max(self.amplitude.sample(now).v, Float32(0.0)), Float32(1.0))
                        return Optional[Tuple[ShadowBeat, Float32]]((frames.sample(at), a))
                    case SequenceMode.Release:
                        if reduced or not self.active(now):
                            return Optional[Tuple[ShadowBeat, Float32]]()
                    case _:
                        pass
                var at = frames.duration() if (reduced or self.done) else self.phase(now) * frames.duration()
                return Optional[Tuple[ShadowBeat, Float32]]((frames.sample(at), Float32(1.0)))
            case _:
                return Optional[Tuple[ShadowBeat, Float32]]()

    def offset(self, now: Float64, reduced_in: Bool) -> Optional[V2]:
        var from_: V2
        var to: V2
        var easing = Easing.ease_in_out()
        match self.spec.kind:
            case LoopKind.Slide(f, t):
                from_ = f
                to = t
            case LoopKind.SlideEased(f, t, e):
                from_ = f
                to = t
                easing = e.copy()
            case LoopKind.SlidePaced(f, t, e, _):
                from_ = f
                to = t
                easing = e.copy()
            case _:
                return Optional[V2]()
        var reduced = self.held(reduced_in)
        var t: Float32
        if reduced:
            t = easing.eval(1.0) if Bool(self.times) else Float32(0.5)
        else:
            t = easing.eval(Float32(self.phase(now)))
        var a = self.amplitude.sample(now).v
        return Optional[V2](V2((from_[0] + (to[0] - from_[0]) * t) * a, (from_[1] + (to[1] - from_[1]) * t) * a))

    def motion(self, now: Float64, reduced: Bool) -> Optional[Tuple[V2, Float32]]:
        var none = Optional[Tuple[V2, Float32]]()
        match self.spec.kind:
            case LoopKind.Sequence(frames):
                if (not frames.moves()) or self.amplitude.target().v <= 0.0:
                    return none
                var p = self.pose(now, reduced)
                if p:
                    return Optional[Tuple[V2, Float32]]((p.value().translate, p.value().rotate))
                return none
            case _:
                return none

    def rotation(self, now: Float64, reduced: Bool) -> Optional[Float32]:
        var ok = False
        match self.spec.kind:
            case LoopKind.Rotation():
                ok = True
            case LoopKind.RotationPaced(_):
                ok = True
            case _:
                pass
        if (not ok) or self.amplitude.target().v <= 0.0:
            return Optional[Float32]()
        return Optional[Float32](self.sample(now, reduced))

    def pose(self, now: Float64, reduced_in: Bool) -> Optional[Beat]:
        match self.spec.kind:
            case LoopKind.Sequence(frames):
                var reduced = self.held(reduced_in)
                match frames.mode:
                    case SequenceMode.Repeating:
                        var at = Float64(0.0) if reduced else self.phase(now) * frames.duration()
                        var p = frames.sample(at)
                        var a = self.amplitude.sample(now).v
                        if a < 1.0:
                            p.opacity = 1.0 + (p.opacity - 1.0) * a
                            p.scale = max(1.0 + (p.scale - 1.0) * a, Float32(0.0))
                            p.translate = p.translate * a
                            p.rotate *= a
                        return Optional[Beat](p^)
                    case SequenceMode.Release:
                        if reduced or not self.active(now):
                            return Optional[Beat](frames.rest())
                    case _:
                        pass
                var at = frames.duration() if (reduced or self.done) else self.phase(now) * frames.duration()
                return Optional[Beat](frames.sample(at))
            case _:
                return Optional[Beat]()
