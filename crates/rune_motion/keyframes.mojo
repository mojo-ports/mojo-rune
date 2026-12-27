# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/keyframes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SwiftUI `KeyframeAnimator`-style keyframe tracks: linear, cubic (Catmull-Rom, C1), spring and move.

Deviations: scalar (`Float32`, one lane) instead of generic `Animatable`; `AnimationStore.play_keyframes`
is split into `Keyframes.plan` (the pure scheduling math: one segment per `store.schedule` call) and
`sample_plan` (a single-lane replay of the scheduled merges, standing in for the store). The Reduce
Motion branch is store-coupled and not ported. Builder names that clash with fields use `with_`.
"""
from std.math import isfinite
from rune_motion.easing import Easing
from rune_motion.spring import Spring
from rune_motion.curve import Curve, layer_start
from rune_motion.layer import Layer, Eps, Kind

comptime MAX_SCHEDULED_KEYFRAMES = 4096


union Keyframe(Copyable):
    case Linear(Float32, Float32, Easing)  # value, duration, easing
    case Spring(Float32, Float32, Spring)  # value, duration, spring
    case Cubic(Float32, Float32)  # value, duration
    case Move(Float32)  # value

    def value(self) -> Float32:
        match self:
            case Keyframe.Linear(v, _, _):
                return v
            case Keyframe.Spring(v, _, _):
                return v
            case Keyframe.Cubic(v, _):
                return v
            case Keyframe.Move(v):
                return v

    def duration(self) -> Float32:
        var d: Float32
        match self:
            case Keyframe.Linear(_, dur, _):
                d = dur
            case Keyframe.Spring(_, dur, _):
                d = dur
            case Keyframe.Cubic(_, dur):
                d = dur
            case Keyframe.Move(_):
                return 0.0
        return d if (isfinite(d) and d > 0.0) else Float32(0.0)

    def is_cubic(self) -> Bool:
        match self:
            case Keyframe.Cubic(_, _):
                return True
            case _:
                return False


struct Segment(Copyable):
    """One `store.schedule(.., at, target, curve, Blend::Merge, vel)` call."""
    var at: Float64
    var target: Float32
    var curve: Curve
    var vel: Optional[Float32]

    def __init__(out self, at: Float64, target: Float32, var curve: Curve, vel: Optional[Float32]):
        self.at = at
        self.target = target
        self.curve = curve^
        self.vel = vel


struct Keyframes(Copyable):
    """An ordered keyframe track for one property."""
    var frames: List[Keyframe]
    var delay: Float32
    var repeat: UInt32

    def __init__(out self):
        self.frames = List[Keyframe]()
        self.delay = 0.0
        self.repeat = 1

    def linear(var self, value: Float32, duration: Float32) -> Keyframes:
        self.frames.append(Keyframe.Linear(value, duration, Easing.Linear()))
        return self^

    def eased(var self, value: Float32, duration: Float32, easing: Easing) -> Keyframes:
        self.frames.append(Keyframe.Linear(value, duration, easing.copy()))
        return self^

    def spring(var self, value: Float32, spring: Spring) -> Keyframes:
        """A spring keyframe lasting the spring's own duration."""
        self.frames.append(Keyframe.Spring(value, spring.duration, spring))
        return self^

    def spring_for(var self, value: Float32, duration: Float32, spring: Spring) -> Keyframes:
        self.frames.append(Keyframe.Spring(value, duration, spring))
        return self^

    def cubic(var self, value: Float32, duration: Float32) -> Keyframes:
        self.frames.append(Keyframe.Cubic(value, duration))
        return self^

    def move_to(var self, value: Float32) -> Keyframes:
        self.frames.append(Keyframe.Move(value))
        return self^

    def with_delay(var self, seconds: Float32) -> Keyframes:
        self.delay = seconds
        return self^

    def with_repeat(var self, times: UInt32) -> Keyframes:
        self.repeat = max(times, UInt32(1))
        return self^

    def duration(self) -> Float32:
        """One pass, in seconds."""
        var total = Float32(0.0)
        for i in range(len(self.frames)):
            total += self.frames[i].duration()
        return total

    def is_empty(self) -> Bool:
        return len(self.frames) == 0

    def plan(self, init: Float32, start_time: Float64) -> List[Segment]:
        """The segments `play_keyframes` schedules for one lane starting at `init` at `start_time`.

        Caps at 4,096 segments per call (truncating longer tracks and repeat expansion).
        """
        var out = List[Segment]()
        var nframes = min(len(self.frames), MAX_SCHEDULED_KEYFRAMES)
        if nframes == 0:
            return out^
        var max_reps = UInt32(MAX_SCHEDULED_KEYFRAMES // nframes)
        var reps = min(max(self.repeat, UInt32(1)), max_reps)
        var delay = max(self.delay, Float32(0.0)) if isfinite(self.delay) else Float32(0.0)
        var at = start_time + Float64(delay)
        var prev = init
        for rep in range(Int(reps)):
            for k in range(nframes):
                ref frame = self.frames[k]
                var v = frame.value()
                var dur = frame.duration()
                # Catmull-Rom: next keyframe's value and duration when this and the next are cubic.
                # Wrap only across non-final repeats so the final pass ends at velocity 0.
                var has_next = False
                var next_v = Float32(0.0)
                var next_d = Float32(0.0)
                if frame.is_cubic():
                    var ni = -1
                    if k + 1 < nframes:
                        ni = k + 1
                    elif UInt32(rep + 1) < reps:
                        ni = 0
                    if ni >= 0 and self.frames[ni].is_cubic():
                        has_next = True
                        next_v = self.frames[ni].value()
                        next_d = self.frames[ni].duration()
                match frame:
                    case Keyframe.Linear(_, _, e):
                        out.append(Segment(at, v, Curve.Tween(dur, e.copy()), Optional[Float32](Float32(0.0))))
                    case Keyframe.Spring(_, _, s):
                        out.append(Segment(at, v, Curve.Spring(s), Optional[Float32]()))
                    case Keyframe.Move(_):
                        out.append(Segment(at, v, Curve.Instant(), Optional[Float32]()))
                    case Keyframe.Cubic(_, _):
                        var m = Float32(0.0)
                        if has_next:
                            m = (next_v - prev) / max(dur + next_d, Float32(1e-6))
                        out.append(Segment(at, v, Curve.Hermite(dur, m), Optional[Float32]()))
                at += Float64(dur)
                prev = v
        return out^


def sample_plan(segs: List[Segment], init: Float32, t: Float64, eps: Eps) -> Tuple[Float32, Float32]:
    """Single-lane replay of the merged segments up to time `t`: `(value, velocity)`.

    Stands in for the animation store: each due segment starts from the exact `(x, v)` of the
    previous layer sampled at the segment's own start; a finished layer rests at `(target, 0)`.
    """
    var layer = Layer()
    var target = init
    for i in range(len(segs)):
        ref s = segs[i]
        if s.at > t:
            break
        var xv = layer.sample(s.at)
        var x = target + xv[0]
        var v = xv[1]
        if s.vel:
            v = s.vel.value()
        layer = layer_start(s.curve, s.at, x - s.target, v, eps)
        target = s.target
    if t >= layer.end:
        return (target, Float32(0.0))
    var r = layer.sample(t)
    return (target + r[0], r[1])
