# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/curve.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What a value animates on, and how a new animation meets the one already running.

Deviations: `Layer.start` is the free function `layer_start` (layer.mojo is a leaf module);
`AnimExt` builder methods are methods on `Anim` (convert with `Anim.from_curve/from_spring`);
`Anim.reduce_for` / `eps_for(PropClass)` depend on props.rs, so `eps_for` takes the class's
`Eps` directly and `reduce_for` is not ported.
"""
from std.math import log, exp, isfinite, isnan
from rune_motion.easing import Easing
from rune_motion.spring import Spring, SpringPair
from rune_motion.layer import Layer, Eps


@fieldwise_init
struct Decay(Copyable, ImplicitlyCopyable):
    """Exponential velocity decay `v(t) = v0 e^{-k t}`; rest at `x0 + v0/k`."""
    var rate: Float32

    @staticmethod
    def IOS_NORMAL() -> Decay:
        return Decay(2.002002)

    @staticmethod
    def IOS_FAST() -> Decay:
        return Decay(10.050336)

    @staticmethod
    def per_ms(r: Float32) -> Decay:
        debug_assert(r > 0.0 and r < 1.0, "deceleration rate must be in (0, 1)")
        return Decay(-1000.0 * log(r))

    def sanitized_rate(self) -> Float64:
        if isfinite(self.rate):
            return Float64(max(self.rate, Float32(1e-3)))
        return Float64(Decay.IOS_NORMAL().rate)

    def k(self) -> Float32:
        return Float32(self.sanitized_rate())

    def settling_duration(self, v0: Float64, vel_eps: Float64, max_secs: Float64) -> Float64:
        if (not isfinite(v0)) or (not isfinite(vel_eps)) or vel_eps <= 0.0 or abs(v0) <= vel_eps:
            return 0.0
        var k = self.sanitized_rate()
        var dur = log(abs(v0) / vel_eps) / k
        if isfinite(dur):
            return min(max(dur, 0.0), max(max_secs, 0.0))
        return 0.0

    def sample_from(self, origin: Float64, v0: Float64, dt: Float64) -> Tuple[Float64, Float64]:
        var k = self.sanitized_rate()
        var factor = exp(-k * max(dt, 0.0))
        return (origin + (v0 / k) * (1.0 - factor), v0 * factor)


union Curve(Copyable):
    case Spring(Spring)
    case Tween(Float32, Easing)  # duration, easing
    case Decay(Decay)
    case Instant()
    case Hermite(Float32, Float32)  # duration, end_velocity (internal; built by Keyframes)

    @staticmethod
    def tween(duration: Float32, easing: Easing) -> Curve:
        return Curve.Tween(duration, easing.copy())

    @staticmethod
    def linear(duration: Float32) -> Curve:
        return Curve.Tween(duration, Easing.Linear())

    @staticmethod
    def ease_in_out(duration: Float32) -> Curve:
        return Curve.Tween(duration, Easing.ease_in_out())

    @staticmethod
    def from_spring(s: Spring) -> Curve:
        """`Spring.NONE` is `Curve.Instant`."""
        if s == Spring.NONE():
            return Curve.Instant()
        return Curve.Spring(s)

    @staticmethod
    def tween_proportional(duration: Float32, easing: Easing) -> Anim:
        """CSS-style tween: Blend.Proportional + Velocity.Zero."""
        var a = Anim.new(Curve.Tween(duration, easing.copy()))
        a.blend = Blend.Proportional
        a.velocity = Velocity.Zero()
        return a^

    def logical_duration(self) -> Float32:
        """When the animation logically completes; non-finite or non-positive gives 0."""
        var duration: Float32
        match self:
            case Curve.Spring(s):
                duration = s.duration
            case Curve.Tween(d, _):
                duration = d
            case Curve.Hermite(d, _):
                duration = d
            case Curve.Decay(d):
                duration = 1.0 / d.k()
            case Curve.Instant():
                duration = 0.0
        if isfinite(duration) and duration > 0.0:
            return duration
        return 0.0

    def is_decay(self) -> Bool:
        match self:
            case Curve.Decay(_):
                return True
            case _:
                return False

    def is_instant(self) -> Bool:
        match self:
            case Curve.Instant():
                return True
            case Curve.Spring(s):
                return s == Spring.NONE() or (not isfinite(s.duration)) or s.duration <= 0.0
            case Curve.Tween(d, _):
                return (not isfinite(d)) or d <= 0.0
            case Curve.Hermite(d, _):
                return (not isfinite(d)) or d <= 0.0
            case Curve.Decay(_):
                return False

    def default_blend(self) -> Blend:
        match self:
            case Curve.Tween(_, _):
                return Blend.Additive
            case _:
                return Blend.Merge


enum Blend(Copyable, ImplicitlyCopyable):
    """How a new animation combines with what is already moving on the same value."""
    case Auto  # springs, decay and keyframes merge; tweens add
    case Merge
    case Additive
    case Proportional


union Velocity(Copyable, ImplicitlyCopyable):
    """Starting velocity for a new segment."""
    case Inherit()
    case Zero()
    case Uniform(Float32)


def sanitize_rest_within(pos: Float32) -> Optional[Float32]:
    """Only positive finite thresholds survive."""
    if isfinite(pos) and pos > 0.0:
        return Optional[Float32](pos)
    return Optional[Float32]()


struct Anim(Copyable):
    """A curve plus how and when to apply it: what `animate` takes."""
    var curve: Curve
    var delay: Float32
    var blend: Blend
    var velocity: Velocity
    var token: UInt64
    var preserve_reduced_easing: Bool
    var rest_within: Optional[Float32]

    def __init__(out self, var curve: Curve):
        self.curve = curve^
        self.delay = 0.0
        self.blend = Blend.Auto
        self.velocity = Velocity.Inherit()
        self.token = 0
        self.preserve_reduced_easing = False
        self.rest_within = Optional[Float32]()

    @staticmethod
    def new(var curve: Curve) -> Anim:
        return Anim(curve^)

    @staticmethod
    def INSTANT() -> Anim:
        return Anim(Curve.Instant())

    @staticmethod
    def from_curve(c: Curve) -> Anim:
        return Anim(c.copy())

    @staticmethod
    def from_spring(s: Spring) -> Anim:
        return Anim(Curve.from_spring(s))

    @staticmethod
    def from_spring_pair(p: SpringPair) -> Anim:
        """A pair used where no direction is known animates on `enter`."""
        return Anim(Curve.from_spring(p.enter))

    def is_instant(self) -> Bool:
        return (self.delay <= 0.0 or isnan(self.delay)) and self.curve.is_instant()

    def resolved_blend(self) -> Blend:
        match self.blend:
            case Blend.Auto:
                return self.curve.default_blend()
            case b:
                return b

    def sanitized_rest_within(self) -> Optional[Float32]:
        if self.rest_within:
            return sanitize_rest_within(self.rest_within.value())
        return Optional[Float32]()

    def eps_for(self, class_eps: Eps) -> Eps:
        """`class_eps` is `PropClass.eps(pixel_scale)`."""
        var rw = self.sanitized_rest_within()
        if rw:
            return Eps.from_pos(rw.value())
        return class_eps

    # AnimExt builders (consume a copy, return a new Anim).
    def with_delay(self, seconds: Float32) -> Anim:
        var a = self.copy()
        a.delay = seconds
        return a^

    def with_blend(self, blend: Blend) -> Anim:
        var a = self.copy()
        a.blend = blend
        return a^

    def additive(self) -> Anim:
        return self.with_blend(Blend.Additive)

    def merge(self) -> Anim:
        return self.with_blend(Blend.Merge)

    def proportional(self) -> Anim:
        return self.with_blend(Blend.Proportional)

    def with_velocity(self, velocity: Velocity) -> Anim:
        var a = self.copy()
        a.velocity = velocity
        return a^

    def completion(self, token: UInt64) -> Anim:
        var a = self.copy()
        a.token = token
        return a^

    def with_preserve_reduced_easing(self) -> Anim:
        var a = self.copy()
        a.preserve_reduced_easing = True
        return a^

    def with_rest_within(self, pos: Float32) -> Anim:
        var a = self.copy()
        a.rest_within = sanitize_rest_within(pos)
        return a^


def layer_start(curve: Curve, t0: Float64, offset: Float32, velocity: Float32, eps: Eps) -> Layer:
    """`Layer::start`: a layer for `curve` starting at `t0` with `offset` and `velocity`."""
    match curve:
        case Curve.Spring(s):
            return Layer.spring(s.omega(), s.zeta(), t0, offset, velocity, eps)
        case Curve.Tween(d, e):
            return Layer.tween(d, e, t0, offset, velocity)
        case Curve.Decay(d):
            return Layer.decay(d.k(), t0, velocity, eps)
        case Curve.Hermite(d, ev):
            return Layer.hermite(d, t0, offset, velocity, ev)
        case Curve.Instant():
            return Layer()
