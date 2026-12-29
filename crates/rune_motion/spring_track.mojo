# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/spring.rs (SpringTrack)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Closed-form single-lane spring track with velocity-preserving mid-motion retargeting.

Precomputes the damping coefficients once on retarget (Layer.spring) and samples in closed form."""

from std.math import isfinite
from rune_motion.layer import Eps, Kind, Layer
from rune_motion.spring import Spring


def _is_rest(k: Kind) -> Bool:
    match k:
        case Kind.Rest:
            return True
        case _:
            return False


struct SpringTrack(Movable):
    var target: Float32
    var layer: Layer

    def __init__(out self, target: Float32, var layer: Layer):
        self.target = target
        self.layer = layer^

    @staticmethod
    def at_rest(value: Float32) -> SpringTrack:
        """Creates a settled track resting at `value` (non-finite inputs normalize to 0)."""
        return SpringTrack(value if isfinite(value) else Float32(0.0), Layer())

    def is_moving(self, now_s: Float64) -> Bool:
        return (not _is_rest(self.layer.kind)) and isfinite(now_s) and now_s < self.layer.end

    def sample(self, now_s: Float64) -> Tuple[Float32, Float32, Bool]:
        """`(position, velocity, still_moving)` at monotonic timestamp `now_s`."""
        if not self.is_moving(now_s):
            return (self.target, Float32(0.0), False)
        var s = self.layer.sample(now_s)
        var pos = self.target + s[0]
        var vel = s[1]
        if isfinite(pos) and isfinite(vel):
            return (pos, vel, True)
        return (self.target, Float32(0.0), False)

    def sample_and_settle(mut self, now_s: Float64) -> Tuple[Float32, Float32, Bool]:
        """Evaluates and collapses settled segments to rest so dormant tracks carry zero work."""
        var r = self.sample(now_s)
        if not r[2]:
            self.target = r[0]
            self.layer = Layer()
        return r

    def retarget(mut self, now_s: Float64, target: Float32, spring: Optional[Spring], eps: Float32):
        """Retargets to `target` from the exact (x, v) sampled at `now_s`."""
        var goal = target if isfinite(target) else Float32(0.0)
        if spring:
            var sp = spring.value()
            if (not (sp == Spring.NONE())) and isfinite(now_s) and isfinite(eps) and eps > 0.0:
                var x0v0 = self.sample(now_s)
                var x0 = x0v0[0]
                var v0 = x0v0[1]
                if abs(x0 - goal) > eps or abs(v0) > eps * 10.0:
                    var layer = Layer.spring(
                        sp.omega(), sp.zeta(), now_s, x0 - goal, v0, Eps(eps, eps * 10.0)
                    )
                    # Round the settlement duration through Float32, as Spring.settling_duration_from does.
                    var span = layer.end - now_s
                    if span < 0.0:
                        span = 0.0
                    var dur = Float64(Float32(span))
                    if (not _is_rest(layer.kind)) and isfinite(dur) and dur > 0.0:
                        layer.end = now_s + dur
                        self.target = goal
                        self.layer = layer^
                        return
        self.target = goal
        self.layer = Layer()
