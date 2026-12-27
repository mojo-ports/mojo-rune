# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/animated.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A single animated value you own directly. Same math as the store, no ids.

Deviations: `animate_to` takes an `Anim`; `release` takes a `Curve`; the 16-lane arrays are a
`Lanes` plus a `List[Layer]`.
"""
from std.math import isfinite, inf
from rune_motion.curve import Anim, Blend, Curve, Velocity, layer_start
from rune_motion.layer import Eps, Kind, Layer, proportional_tween
from rune_motion.props import PropClass
from rune_motion.value import Animatable, Lanes, MAX_LANES


struct Animated[T: Animatable](Copyable):
    """One retargetable value of type `T`."""
    var _target: Lanes
    var origin: Lanes
    var layers: List[Layer]
    var curve: Curve
    var blend: Blend
    var _velocity: Velocity
    var eps: Eps
    var rest_within: Optional[Float32]

    def __init__(out self, value: Self.T):
        """At rest at `value`. Settle thresholds default to `PropClass.Other`."""
        var init = value.write_lanes()
        self._target = init
        self.origin = init
        self.layers = List[Layer]()
        for _ in range(MAX_LANES):
            self.layers.append(Layer())
        self.curve = Curve.Instant()
        self.blend = Blend.Auto
        self._velocity = Velocity.Inherit()
        self.eps = PropClass.Other.eps(2.0)
        self.rest_within = Optional[Float32]()

    def with_class(var self, cls: PropClass) -> Self:
        self.eps = cls.eps(2.0)
        return self^

    def set(mut self, value: Self.T):
        var init = value.write_lanes()
        self._target = init
        self.origin = init
        for i in range(MAX_LANES):
            self.layers[i] = Layer()
        self.curve = Curve.Instant()
        self.blend = Blend.Auto
        self._velocity = Velocity.Inherit()
        self.rest_within = Optional[Float32]()

    def animate_to(mut self, target: Self.T, anim: Anim, now: Float64):
        """Animates to `target` from the exact state at `now`. Delay and additive blending need the store."""
        debug_assert(anim.delay == 0.0, "Animated doesn't schedule delays; use AnimationStore")
        var tg = target.write_lanes()
        var velocity = Optional[Float32]()
        var impulse = False
        match anim.velocity:
            case Velocity.Inherit():
                pass
            case Velocity.Zero():
                velocity = Optional[Float32](Float32(0.0))
            case Velocity.Uniform(u):
                velocity = Optional[Float32](u)
                impulse = True
        var same = True
        for i in range(Self.T.LANES):
            if tg[i] != self._target[i]:
                same = False
        if (not impulse) and (not anim.curve.is_decay()) and same:
            return
        var blend = anim.resolved_blend()
        self.curve = anim.curve.copy()
        self.blend = anim.blend
        match anim.velocity:
            case Velocity.Zero():
                self._velocity = Velocity.Zero()
            case _:
                self._velocity = Velocity.Inherit()
        self.rest_within = anim.sanitized_rest_within()
        var eps = self.eps
        if self.rest_within:
            eps = Eps.from_pos(self.rest_within.value())
        for i in range(Self.T.LANES):
            var s = self.layers[i].sample(now)
            self.restart_lane(i, self._target[i] + s[0], velocity.or_else(s[1]), tg[i], anim.curve, blend, now, eps)

    def restart_lane(
        mut self, i: Int, x: Float32, v: Float32, target: Float32, curve: Curve, blend: Blend, now: Float64, eps: Eps
    ):
        """One layer per lane: every curve replaces the previous layer from exact (x, v)."""
        match curve:
            case Curve.Decay(d):
                self.origin[i] = x
                self._target[i] = x + v / d.k()
                self.layers[i] = Layer.decay(d.k(), now, v, eps)
                return
            case Curve.Tween(duration, easing):
                if blend == Blend.Proportional:
                    var rest = False
                    match self.layers[i].kind:
                        case Kind.Rest:
                            rest = True
                        case _:
                            pass
                    var in_flight = (not rest) and self.layers[i].end > now
                    var pt = proportional_tween(duration, in_flight, self.origin[i], self._target[i], x, target)
                    self._target[i] = target
                    self.origin[i] = pt[1]
                    self.layers[i] = Layer.tween(pt[0], easing, now, x - target, v)
                    return
            case Curve.Instant():
                self.origin[i] = target
                self._target[i] = target
                self.layers[i] = Layer()
                return
            case _:
                pass
        self.origin[i] = x
        self._target[i] = target
        self.layers[i] = layer_start(curve, now, x - target, v, eps)

    def shift(mut self, delta: Float64):
        """Moves the animation onto a clock reading `delta` more, at the same place."""
        if not isfinite(delta):
            return
        for i in range(MAX_LANES):
            self.layers[i].t0 += delta
            self.layers[i].end += delta

    def retarget(mut self, target: Self.T, now: Float64):
        """Retargets on the animation policy last used."""
        var anim = Anim(self.curve.copy())
        anim.blend = self.blend
        anim.velocity = self._velocity
        anim.rest_within = self.rest_within
        self.animate_to(target, anim, now)

    def release(mut self, velocity: Self.T, target: Self.T, curve: Curve, now: Float64):
        """Gesture handoff: continue from the current position with `velocity` on `curve`."""
        var v = velocity.write_lanes()
        var tg = target.write_lanes()
        self.curve = curve.copy()
        self.blend = Blend.Auto
        self._velocity = Velocity.Inherit()
        self.rest_within = Optional[Float32]()
        var eps = self.eps
        for i in range(Self.T.LANES):
            var x = self._target[i] + self.layers[i].sample(now)[0]
            self.restart_lane(i, x, v[i], tg[i], curve, Blend.Merge, now, eps)

    def sample(self, now: Float64) -> Self.T:
        var out = Lanes(0)
        for i in range(Self.T.LANES):
            out[i] = self._target[i] + self.layers[i].sample(now)[0]
        return Self.T.read_lanes(out)

    def velocity(self, now: Float64) -> Self.T:
        var out = Lanes(0)
        for i in range(Self.T.LANES):
            out[i] = self.layers[i].sample(now)[1]
        return Self.T.read_lanes(out)

    def target(self) -> Self.T:
        return Self.T.read_lanes(self._target)

    def settle_time(self) -> Float64:
        var m = -inf[DType.float64]()
        for i in range(Self.T.LANES):
            var rest = False
            match self.layers[i].kind:
                case Kind.Rest:
                    rest = True
                case _:
                    pass
            if not rest:
                m = max(m, self.layers[i].end)
        return m

    def is_settled(self, now: Float64) -> Bool:
        return now >= self.settle_time()
